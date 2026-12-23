"""WebSocket consumer for real-time 1:1 messaging.

Design: **one WebSocket connection per authenticated user** (not one
per conversation) at `ws/messaging/`. The client dynamically joins/
leaves per-conversation channel-layer groups via `join_conversation`/
`leave_conversation` actions - this lets a single socket cover "I'm
online" presence + typing indicators + live message delivery across
however many conversations the user has open/visible (e.g. the
conversation list screen wants live previews for ALL conversations,
while the open chat screen additionally wants typing indicators for
just the one it's showing).

Client -> server actions (JSON `{"action": "...", ...}`):
  - `join_conversation`    {"conversation_id": "..."}
  - `leave_conversation`   {"conversation_id": "..."}
  - `typing`               {"conversation_id": "...", "is_typing": true}
  - `send_message`         {"conversation_id": "...", "body": "...", "reply_to": "..."?}
                            (text-only; attachments always go through the
                            REST multipart endpoint, then arrive here via
                            the `chat.message` broadcast like any other send)
  - `mark_read`            {"conversation_id": "...", "message_ids": ["..."]}

Server -> client events (JSON `{"type": "...", "payload": {...}}`),
mirroring the `type` values used in realtime.py's group_send calls:
  - `chat.message`, `chat.message_edited`, `chat.message_deleted`,
    `chat.reaction`, `chat.status`, `chat.presence`, `chat.typing`,
    `chat.error`
"""

from __future__ import annotations

import asyncio

from channels.db import database_sync_to_async
from channels.generic.websocket import AsyncJsonWebsocketConsumer
from django.db import transaction
from django.utils import timezone


class MessagingConsumer(AsyncJsonWebsocketConsumer):
    async def connect(self):
        user = self.scope.get("user")
        if user is None or not getattr(user, "is_authenticated", False):
            await self.close(code=4001)
            return

        self.user = user
        self.joined_conversations: set[str] = set()
        self.joined_voice_rooms: set[str] = set()
        await self.accept()
        self.auth_watchdog = asyncio.create_task(self._watch_session())
        await self.broadcast_presence_to_partners(True)

    async def _session_valid(self):
        from .middleware import _get_user_from_token

        user = await _get_user_from_token(self.scope.get("access_token"))
        return getattr(user, "is_authenticated", False)

    async def _watch_session(self):
        while True:
            await asyncio.sleep(15)
            if not await self._session_valid():
                await self.close(code=4001)
                return

    async def disconnect(self, close_code):
        if getattr(self, "auth_watchdog", None):
            self.auth_watchdog.cancel()
        user = getattr(self, "user", None)
        if user is None or not getattr(user, "is_authenticated", False):
            return
        for conversation_id in list(getattr(self, "joined_conversations", set())):
            await self.channel_layer.group_discard(f"conversation.{conversation_id}", self.channel_name)
        for room_id in list(getattr(self, "joined_voice_rooms", set())):
            await self.channel_layer.group_send(
                f"group_voice_room.{room_id}",
                {
                    "type": "group.voice.participant",
                    "payload": {"room_id": room_id, "user_id": str(user.id), "state": "left"},
                    "sender_channel": self.channel_name,
                },
            )
            await self.channel_layer.group_discard(f"group_voice_room.{room_id}", self.channel_name)
            await self._mark_voice_participant_left(room_id)
        await self.broadcast_presence_to_partners(False)

    async def receive_json(self, content, **kwargs):
        if not await self._session_valid():
            await self.close(code=4001)
            return
        if not isinstance(content, dict):
            await self.send_json({"type": "chat.error", "payload": {"detail": "Expected an object."}})
            return
        if not await self._allow_frame():
            await self.send_json({"type": "chat.error", "payload": {"detail": "Rate limit exceeded."}})
            return
        action = content.get("action")
        handler = {
            "join_conversation": self._handle_join,
            "leave_conversation": self._handle_leave,
            "typing": self._handle_typing,
            "send_message": self._handle_send_message,
            "mark_read": self._handle_mark_read,
            "join_group_voice_room": self._handle_join_group_voice_room,
            "leave_group_voice_room": self._handle_leave_group_voice_room,
            "group_voice_signal": self._handle_group_voice_signal,
        }.get(action)
        if handler is None:
            await self.send_json({"type": "chat.error", "payload": {"detail": f"Unknown action '{action}'."}})
            return
        try:
            await handler(content)
        except PermissionError as exc:
            await self.send_json({"type": "chat.error", "payload": {"detail": str(exc)}})
        except Exception:  # defensive: never let one bad frame kill the socket
            await self.send_json({"type": "chat.error", "payload": {"detail": "Unexpected error."}})

    # -- action handlers ---------------------------------------------------

    async def _handle_join(self, content):
        conversation_id = content.get("conversation_id")
        await self._ensure_participant(conversation_id)
        await self.channel_layer.group_add(f"conversation.{conversation_id}", self.channel_name)
        self.joined_conversations.add(conversation_id)
        await self.send_json({"type": "chat.joined", "payload": {"conversation_id": conversation_id}})

    async def _handle_leave(self, content):
        conversation_id = content.get("conversation_id")
        await self.channel_layer.group_discard(f"conversation.{conversation_id}", self.channel_name)
        self.joined_conversations.discard(conversation_id)

    async def _handle_typing(self, content):
        conversation_id = content.get("conversation_id")
        is_typing = bool(content.get("is_typing"))
        await self._ensure_participant(conversation_id)
        await self.channel_layer.group_send(
            f"conversation.{conversation_id}",
            {
                "type": "chat.typing",
                "payload": {
                    "conversation_id": conversation_id,
                    "user_id": str(self.user.id),
                    "is_typing": is_typing,
                },
                "sender_channel": self.channel_name,
            },
        )

    async def _handle_send_message(self, content):
        conversation_id = content.get("conversation_id")
        body = content.get("body") or ""
        if not isinstance(body, str) or len(body) > 4000:
            raise PermissionError("Invalid message body.")
        body = body.strip()
        if not body:
            await self.send_json({"type": "chat.error", "payload": {"detail": "body must not be empty."}})
            return
        reply_to_id = content.get("reply_to")

        payload = await self._create_text_message(conversation_id, body, reply_to_id)
        if payload is None:
            await self.send_json({"type": "chat.error", "payload": {"detail": "Unable to send message."}})
            return
        await self.channel_layer.group_send(
            f"conversation.{conversation_id}",
            {"type": "chat.message", "message_id": payload["id"]},
        )

    async def _handle_join_group_voice_room(self, content):
        room_id = content.get("room_id")
        group_id = await self._ensure_group_voice_participant(room_id)
        await self.channel_layer.group_add(f"group_voice_room.{room_id}", self.channel_name)
        self.joined_voice_rooms.add(str(room_id))
        await self.channel_layer.group_send(
            f"group_voice_room.{room_id}",
            {
                "type": "group.voice.participant",
                "payload": {"room_id": str(room_id), "user_id": str(self.user.id), "state": "joined"},
                "sender_channel": self.channel_name,
            },
        )
        await self.send_json(
            {
                "type": "group.voice.joined",
                "payload": {"room_id": str(room_id), "group_id": str(group_id)},
            }
        )

    async def _handle_leave_group_voice_room(self, content):
        room_id = str(content.get("room_id") or "")
        if room_id not in self.joined_voice_rooms:
            return
        await self.channel_layer.group_send(
            f"group_voice_room.{room_id}",
            {
                "type": "group.voice.participant",
                "payload": {"room_id": room_id, "user_id": str(self.user.id), "state": "left"},
                "sender_channel": self.channel_name,
            },
        )
        await self.channel_layer.group_discard(f"group_voice_room.{room_id}", self.channel_name)
        await self._mark_voice_participant_left(room_id)
        self.joined_voice_rooms.discard(room_id)

    @database_sync_to_async
    def _mark_voice_participant_left(self, room_id):
        from django.utils import timezone

        from apps.groups.models import GroupVoiceParticipant

        GroupVoiceParticipant.objects.filter(room_id=room_id, user=self.user, left_at__isnull=True).update(
            left_at=timezone.now(), updated_at=timezone.now()
        )

    async def _handle_group_voice_signal(self, content):
        room_id = str(content.get("room_id") or "")
        signal_type = content.get("signal_type")
        signal = content.get("signal")
        if room_id not in self.joined_voice_rooms:
            raise PermissionError("Join this voice room before sending a signal.")
        if signal_type not in {"offer", "answer", "ice_candidate"}:
            raise PermissionError("Unsupported voice signal.")
        target_user_id = content.get("target_user_id")
        if not isinstance(target_user_id, str) or not await self._voice_signal_target_allowed(
            room_id, target_user_id
        ):
            raise PermissionError("Voice signal target is not an active room participant.")
        if not isinstance(signal, dict) or len(str(signal)) > 24000:
            raise PermissionError("Invalid voice signal.")
        await self.channel_layer.group_send(
            f"group_voice_room.{room_id}",
            {
                "type": "group.voice.signal",
                "payload": {
                    "room_id": room_id,
                    "sender_id": str(self.user.id),
                    "target_user_id": target_user_id,
                    "signal_type": signal_type,
                    "signal": signal,
                },
                "sender_channel": self.channel_name,
            },
        )

    async def _ensure_group_voice_participant(self, room_id):
        return await self._voice_room_group_id(room_id)

    @database_sync_to_async
    def _voice_room_group_id(self, room_id):
        from apps.groups.models import GroupVoiceParticipant, GroupVoiceRoom, Membership
        from apps.groups.template_registry import LEGACY_TEMPLATE_ALIASES, get_group_template

        try:
            room = GroupVoiceRoom.objects.select_related("group").get(
                pk=room_id, status=GroupVoiceRoom.Status.ACTIVE
            )
        except (GroupVoiceRoom.DoesNotExist, ValueError, TypeError):
            raise PermissionError("Voice room is unavailable.")
        if not Membership.objects.filter(group=room.group, user=self.user, accepted=True).exists():
            raise PermissionError("You are not a member of this group.")
        if room.group.group_type not in LEGACY_TEMPLATE_ALIASES:
            template = get_group_template(room.group.group_type)
            enabled = set(room.group.enabled_sections)
            if not template or not enabled.intersection({"audio_rooms", "voice_discussions"}):
                raise PermissionError("Voice rooms are not enabled for this group.")
        if not GroupVoiceParticipant.objects.filter(room=room, user=self.user, left_at__isnull=True).exists():
            raise PermissionError("Join the voice room before connecting.")
        return room.group_id

    @database_sync_to_async
    def _voice_signal_target_allowed(self, room_id, target_user_id):
        from uuid import UUID

        from apps.groups.models import GroupVoiceParticipant

        try:
            target_id = UUID(target_user_id)
        except (TypeError, ValueError):
            return False
        return (
            GroupVoiceParticipant.objects.filter(
                room_id=room_id, user_id=target_id, left_at__isnull=True
            ).exists()
            and target_id != self.user.id
        )

    async def group_voice_signal(self, event):
        if await self._session_valid() and event.get("sender_channel") != self.channel_name:
            payload = event.get("payload", {})
            room_id = str(payload.get("room_id") or "")
            if room_id in self.joined_voice_rooms and payload.get("target_user_id") == str(self.user.id):
                await self.send_json({"type": "group.voice.signal", "payload": payload})

    async def group_voice_participant(self, event):
        if await self._session_valid() and event.get("sender_channel") != self.channel_name:
            room_id = str(event.get("payload", {}).get("room_id") or "")
            if room_id in self.joined_voice_rooms:
                await self.send_json({"type": "group.voice.participant", "payload": event["payload"]})

    async def _handle_mark_read(self, content):
        conversation_id = content.get("conversation_id")
        message_ids = content.get("message_ids") or []
        if not isinstance(message_ids, list) or len(message_ids) > 100:
            raise PermissionError("At most 100 message IDs allowed.")
        await self._ensure_participant(conversation_id)
        updated = await self._mark_messages_read(conversation_id, message_ids)
        if updated:
            await self.channel_layer.group_send(
                f"conversation.{conversation_id}",
                {
                    "type": "chat.status",
                    "payload": {"message_ids": updated, "status": "read", "user_id": str(self.user.id)},
                },
            )

    # -- group_send event -> client dispatch -------------------------------
    # Channels calls a method named after `type` with dots replaced by
    # underscores for each event received on a joined group.

    async def _send_message_event(self, event):
        if not await self._session_valid():
            await self.close(code=4001)
            return
        payload = await self._serialize_message(event["message_id"])
        if payload is not None:
            await self.send_json({"type": event["type"], "payload": payload})

    async def chat_message(self, event):
        await self._send_message_event(event)

    async def chat_message_edited(self, event):
        await self._send_message_event(event)

    async def chat_message_deleted(self, event):
        if (
            await self._session_valid()
            and await self._serialize_message(event["payload"]["message_id"]) is not None
        ):
            await self.send_json(event)

    async def chat_reaction(self, event):
        await self._send_message_event(event)

    async def chat_status(self, event):
        if not await self._session_valid():
            await self.close(code=4001)
            return
        payload = event.get("payload", {})
        if payload.get("user_id") == str(self.user.id):
            return
        ids = payload.get("message_ids", [])
        visible = await self._visible_sent_status_ids(ids)
        if visible:
            await self.send_json({"type": "chat.status", "payload": {**payload, "message_ids": visible}})

    @database_sync_to_async
    def _visible_sent_status_ids(self, ids):
        from .history import visible_messages
        from .models import Message
        from .permissions import conversation_is_blocked

        messages = visible_messages(
            Message.objects.filter(id__in=ids, sender_id=self.user.id, is_deleted=False), self.user.id
        ).select_related("conversation")
        visible = []
        blocked = {}
        for message in messages:
            conversation_id = message.conversation_id
            if conversation_id not in blocked:
                blocked[conversation_id] = conversation_is_blocked(message.conversation)
            if not blocked[conversation_id]:
                visible.append(str(message.id))
        return visible

    async def chat_presence(self, event):
        if await self._session_valid() and await self._can_see_presence(event["payload"]["user_id"]):
            await self.send_json(event)

    async def chat_typing(self, event):
        # Don't echo a typing event back to the sender's own socket.
        if not await self._session_valid():
            await self.close(code=4001)
            return
        try:
            await self._ensure_participant(event["payload"]["conversation_id"])
        except PermissionError:
            return
        if event.get("sender_channel") == self.channel_name:
            return
        await self.send_json({"type": event["type"], "payload": event["payload"]})

    # -- DB helpers (sync -> async) ------------------------------------------

    @database_sync_to_async
    def _ensure_participant(self, conversation_id):
        from .models import Conversation
        from .permissions import ensure_conversation_participant

        try:
            conversation = Conversation.objects.get(id=conversation_id)
        except Conversation.DoesNotExist:
            raise PermissionError("Conversation not found.")
        try:
            ensure_conversation_participant(conversation, self.user.id)
        except Exception:
            raise PermissionError("Not a participant in this conversation.")
        from .permissions import is_blocked_either_direction

        if is_blocked_either_direction(self.user.id, conversation.other_user_id(self.user.id)):
            raise PermissionError("Conversation unavailable.")
        return conversation

    @database_sync_to_async
    def _set_online(self, is_online: bool):
        from django.db.models import Q

        from apps.profiles.models import Profile

        from .models import Conversation

        Profile.objects.filter(user_id=self.user.id).update(
            is_online=is_online,
            last_seen_at=timezone.now(),
        )
        conversation_ids = list(
            Conversation.objects.filter(Q(user_a_id=self.user.id) | Q(user_b_id=self.user.id)).values_list(
                "id", flat=True
            )
        )
        return conversation_ids

    async def broadcast_presence_to_partners(self, is_online: bool):
        conversation_ids = await self._set_online(is_online)
        for conversation_id in conversation_ids:
            await self.channel_layer.group_send(
                f"conversation.{conversation_id}",
                {
                    "type": "chat.presence",
                    "payload": {"user_id": str(self.user.id), "is_online": is_online},
                },
            )

    @database_sync_to_async
    @transaction.atomic
    def _create_text_message(self, conversation_id, body, reply_to_id):
        from apps.profiles.models import Profile

        from .models import Conversation, Message, MessageStatus, MessageType
        from .permissions import can_message, ensure_conversation_participant, is_blocked_either_direction
        from .serializers import MessageSerializer

        try:
            conversation = Conversation.objects.get(id=conversation_id)
        except Conversation.DoesNotExist:
            return None
        try:
            ensure_conversation_participant(conversation, self.user.id)
        except Exception:
            return None

        other_id = conversation.other_user_id(self.user.id)
        if is_blocked_either_direction(self.user.id, other_id):
            return None
        try:
            other_profile = Profile.objects.get(user_id=other_id)
        except Profile.DoesNotExist:
            return None
        if not can_message(self.user.id, other_profile):
            return None

        reply_to = None
        if reply_to_id:
            from .history import visible_messages

            reply_to = (
                visible_messages(conversation.messages.all(), self.user.id).filter(pk=reply_to_id).first()
            )
            if reply_to is None:
                return None

        message = Message.objects.create(
            conversation=conversation,
            sender=self.user,
            message_type=MessageType.TEXT,
            body=body,
            reply_to=reply_to,
        )
        MessageStatus.objects.create(message=message, recipient_id=other_id)
        conversation.last_message_at = message.created_at
        conversation.save(update_fields=["last_message_at"])

        return MessageSerializer(message, context={"request": None}).data

    @database_sync_to_async
    def _mark_messages_read(self, conversation_id, message_ids):
        from .history import mark_read
        from .models import Conversation
        from .permissions import ensure_conversation_participant

        conversation = Conversation.objects.filter(id=conversation_id).first()
        if not conversation:
            return []
        ensure_conversation_participant(conversation, self.user.id)
        return mark_read(conversation, self.user.id, message_ids)

    @database_sync_to_async
    def _allow_frame(self):
        import time

        from django.core.cache import cache

        key = f"ws-rate:{self.user.id}:{int(time.time()) // 60}"
        cache.add(key, 0, 70)
        return cache.incr(key) <= 120

    @database_sync_to_async
    def _can_see_presence(self, user_id):
        from apps.profiles.models import Profile
        from apps.profiles.permissions import can_view_status

        profile = Profile.objects.filter(user_id=user_id).first()
        return bool(profile and can_view_status(self.user.id, profile))

    @database_sync_to_async
    def _serialize_message(self, message_id):
        from types import SimpleNamespace

        from .history import visible_messages
        from .models import Message
        from .permissions import ensure_conversation_participant, is_blocked_either_direction
        from .serializers import MessageSerializer

        message = (
            visible_messages(Message.objects.select_related("conversation"), self.user.id)
            .filter(pk=message_id)
            .first()
        )
        if not message:
            return None
        ensure_conversation_participant(message.conversation, self.user.id)
        if is_blocked_either_direction(self.user.id, message.conversation.other_user_id(self.user.id)):
            return None
        request = SimpleNamespace(user=self.user, build_absolute_uri=lambda url: url)
        return MessageSerializer(message, context={"request": request}).data
