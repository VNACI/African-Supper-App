"""Automated tests for apps.messaging (Sprint 4 / Epic 4).

Covers: Conversation canonical-ordering/uniqueness, REST endpoints
(conversations, messages, attachments, edit/delete/reply/forward/
reactions/mark-read/search), permission + privacy/blocking
enforcement, and the WebSocket consumer (auth, join/leave, typing,
send_message, mark_read) via channels.testing.WebsocketCommunicator.
"""

import io

from asgiref.sync import async_to_sync
from django.contrib.auth import get_user_model
from django.core.cache import cache
from django.core.files.uploadedfile import SimpleUploadedFile
from django.urls import reverse
from django.utils import timezone
from PIL import Image
from rest_framework import status
from rest_framework.test import APITestCase

from apps.groups.models import Group, GroupVoiceParticipant, GroupVoiceRoom, Membership
from apps.profiles.models import BlockedUser, PrivacyLevel

from .models import Conversation, Message, MessageReaction, MessageStatus

User = get_user_model()


def _make_user(phone, **extra):
    return User.objects.create_user(phone_number=phone, password="Correct-Horse-42!", **extra)


def _png_bytes():
    buf = io.BytesIO()
    Image.new("RGB", (10, 10), color="blue").save(buf, format="PNG")
    buf.seek(0)
    return buf


class MessagingTestCase(APITestCase):
    def setUp(self):
        super().setUp()
        cache.clear()
        self.addCleanup(cache.clear)


# ---------------------------------------------------------------------------
# Conversation model behavior
# ---------------------------------------------------------------------------
class ConversationModelTests(MessagingTestCase):
    def setUp(self):
        super().setUp()
        self.u1 = _make_user("+23276300001")
        self.u2 = _make_user("+23276300002")

    def test_get_or_create_direct_is_canonically_ordered_and_idempotent(self):
        c1 = Conversation.get_or_create_direct(self.u1.id, self.u2.id)
        c2 = Conversation.get_or_create_direct(self.u2.id, self.u1.id)
        self.assertEqual(c1.id, c2.id)
        self.assertEqual(Conversation.objects.count(), 1)
        lo, hi = sorted([str(self.u1.id), str(self.u2.id)])
        self.assertEqual(str(c1.user_a_id), lo)
        self.assertEqual(str(c1.user_b_id), hi)

    def test_other_user_id(self):
        conv = Conversation.get_or_create_direct(self.u1.id, self.u2.id)
        self.assertEqual(str(conv.other_user_id(self.u1.id)), str(self.u2.id))
        self.assertEqual(str(conv.other_user_id(self.u2.id)), str(self.u1.id))

    def test_cannot_create_conversation_with_self(self):
        from django.db import IntegrityError, transaction

        with self.assertRaises(IntegrityError):
            with transaction.atomic():
                Conversation.objects.create(user_a=self.u1, user_b=self.u1)


# ---------------------------------------------------------------------------
# Conversations REST endpoints
# ---------------------------------------------------------------------------
class ConversationEndpointTests(MessagingTestCase):
    def setUp(self):
        super().setUp()
        self.u1 = _make_user("+23276300010")
        self.u2 = _make_user("+23276300011")
        self.stranger = _make_user("+23276300012")
        self.client.force_authenticate(self.u1)

    def test_open_conversation_creates_it(self):
        response = self.client.post(
            reverse("messaging:conversation-list-create"), {"user_id": str(self.u2.id)}
        )
        self.assertEqual(response.status_code, status.HTTP_201_CREATED)
        self.assertEqual(Conversation.objects.count(), 1)
        self.assertEqual(response.data["other_participant"]["user_id"], str(self.u2.id))

    def test_open_conversation_missing_user_id(self):
        response = self.client.post(reverse("messaging:conversation-list-create"), {})
        self.assertEqual(response.status_code, status.HTTP_400_BAD_REQUEST)

    def test_cannot_message_self(self):
        response = self.client.post(
            reverse("messaging:conversation-list-create"), {"user_id": str(self.u1.id)}
        )
        self.assertEqual(response.status_code, status.HTTP_403_FORBIDDEN)

    def test_list_conversations_only_shows_own(self):
        conv = Conversation.get_or_create_direct(self.u1.id, self.u2.id)
        Conversation.get_or_create_direct(self.u2.id, self.stranger.id)
        response = self.client.get(reverse("messaging:conversation-list-create"))
        self.assertEqual(response.status_code, status.HTTP_200_OK)
        ids = [c["id"] for c in response.data]
        self.assertEqual(ids, [str(conv.id)])

    def test_blocked_user_cannot_open_conversation(self):
        BlockedUser.objects.create(blocker=self.u2, blocked=self.u1)
        response = self.client.post(
            reverse("messaging:conversation-list-create"), {"user_id": str(self.u2.id)}
        )
        self.assertEqual(response.status_code, status.HTTP_403_FORBIDDEN)

    def test_nobody_message_permission_blocks_conversation(self):
        self.u2.profile.message_permission = PrivacyLevel.NOBODY
        self.u2.profile.save(update_fields=["message_permission"])
        response = self.client.post(
            reverse("messaging:conversation-list-create"), {"user_id": str(self.u2.id)}
        )
        self.assertEqual(response.status_code, status.HTTP_403_FORBIDDEN)

    def test_non_participant_cannot_view_conversation_detail(self):
        conv = Conversation.get_or_create_direct(self.u2.id, self.stranger.id)
        response = self.client.get(reverse("messaging:conversation-detail", args=[conv.id]))
        self.assertEqual(response.status_code, status.HTTP_403_FORBIDDEN)


# ---------------------------------------------------------------------------
# Messages: send (text), list/pagination, edit, delete, reply, search
# ---------------------------------------------------------------------------
class MessageEndpointTests(MessagingTestCase):
    def setUp(self):
        super().setUp()
        self.u1 = _make_user("+23276300020")
        self.u2 = _make_user("+23276300021")
        self.conv = Conversation.get_or_create_direct(self.u1.id, self.u2.id)
        self.client.force_authenticate(self.u1)

    def _send(self, body="Hello 👋", **extra):
        payload = {"body": body, **extra}
        return self.client.post(reverse("messaging:message-list-create", args=[self.conv.id]), payload)

    def test_send_text_message(self):
        response = self._send()
        self.assertEqual(response.status_code, status.HTTP_201_CREATED)
        self.assertEqual(response.data["body"], "Hello 👋")
        self.assertTrue(response.data["is_mine"])
        self.assertEqual(response.data["status"], "sent")
        self.conv.refresh_from_db()
        self.assertIsNotNone(self.conv.last_message_at)
        self.assertEqual(MessageStatus.objects.filter(recipient=self.u2).count(), 1)

    def test_send_text_message_requires_body(self):
        response = self._send(body="")
        self.assertEqual(response.status_code, status.HTTP_400_BAD_REQUEST)

    def test_recipient_does_not_see_status_field_on_received_message(self):
        self._send()
        self.client.force_authenticate(self.u2)
        response = self.client.get(reverse("messaging:message-list-create", args=[self.conv.id]))
        self.assertIsNone(response.data["results"][0]["status"])
        self.assertFalse(response.data["results"][0]["is_mine"])

    def test_list_messages_oldest_to_newest(self):
        self._send("first")
        self._send("second")
        response = self.client.get(reverse("messaging:message-list-create", args=[self.conv.id]))
        bodies = [m["body"] for m in response.data["results"]]
        self.assertEqual(bodies, ["first", "second"])

    def test_non_participant_cannot_send_or_list_messages(self):
        stranger = _make_user("+23276300022")
        self.client.force_authenticate(stranger)
        response = self.client.get(reverse("messaging:message-list-create", args=[self.conv.id]))
        self.assertEqual(response.status_code, status.HTTP_403_FORBIDDEN)

    def test_edit_own_text_message(self):
        sent = self._send("typo hre").data
        response = self.client.patch(
            reverse("messaging:message-detail", args=[sent["id"]]), {"body": "typo here"}
        )
        self.assertEqual(response.status_code, status.HTTP_200_OK)
        self.assertEqual(response.data["body"], "typo here")
        self.assertIsNotNone(response.data["edited_at"])

    def test_cannot_edit_others_message(self):
        sent = self._send("mine").data
        self.client.force_authenticate(self.u2)
        response = self.client.patch(
            reverse("messaging:message-detail", args=[sent["id"]]), {"body": "hacked"}
        )
        self.assertEqual(response.status_code, status.HTTP_403_FORBIDDEN)

    def test_delete_for_everyone_by_sender(self):
        sent = self._send("oops").data
        response = self.client.delete(reverse("messaging:message-detail", args=[sent["id"]]))
        self.assertEqual(response.status_code, status.HTTP_204_NO_CONTENT)
        message = Message.objects.get(id=sent["id"])
        self.assertTrue(message.is_deleted)
        self.assertEqual(message.body, "")

    def test_recipient_cannot_delete_for_everyone(self):
        sent = self._send("oops").data
        self.client.force_authenticate(self.u2)
        response = self.client.delete(reverse("messaging:message-detail", args=[sent["id"]]))
        self.assertEqual(response.status_code, status.HTTP_403_FORBIDDEN)

    def test_delete_for_me_only_hides_from_requester_but_not_other_party(self):
        sent = self._send("visible?").data
        self.client.force_authenticate(self.u2)
        response = self.client.delete(reverse("messaging:message-detail", args=[sent["id"]]) + "?for_me=true")
        self.assertEqual(response.status_code, status.HTTP_204_NO_CONTENT)

        list_for_u2 = self.client.get(reverse("messaging:message-list-create", args=[self.conv.id]))
        self.assertEqual(list_for_u2.data["results"], [])

        self.client.force_authenticate(self.u1)
        list_for_u1 = self.client.get(reverse("messaging:message-list-create", args=[self.conv.id]))
        self.assertEqual(len(list_for_u1.data["results"]), 1)

    def test_reply_endpoint_sets_reply_to(self):
        original = self._send("original").data
        response = self.client.post(
            reverse("messaging:message-reply", args=[original["id"]]), {"body": "a reply"}
        )
        self.assertEqual(response.status_code, status.HTTP_201_CREATED)
        self.assertEqual(response.data["reply_to"]["id"], original["id"])
        self.assertEqual(response.data["reply_to"]["body"], "original")

    def test_forward_to_multiple_recipients_with_partial_failure(self):
        original = self._send("forward me").data
        good_recipient = _make_user("+23276300023")
        blocked_recipient = _make_user("+23276300024")
        BlockedUser.objects.create(blocker=blocked_recipient, blocked=self.u1)

        response = self.client.post(
            reverse("messaging:message-forward", args=[original["id"]]),
            {"recipient_user_ids": [str(good_recipient.id), str(blocked_recipient.id)]},
        )
        self.assertEqual(response.status_code, status.HTTP_201_CREATED)
        self.assertEqual(len(response.data["forwarded"]), 1)
        self.assertEqual(len(response.data["errors"]), 1)
        self.assertEqual(str(response.data["forwarded"][0]["forwarded_from"]), original["id"])

    def test_search_requires_min_length(self):
        response = self.client.get(reverse("messaging:message-search"), {"q": "a"})
        self.assertEqual(response.status_code, status.HTTP_400_BAD_REQUEST)

    def test_search_finds_own_messages_only(self):
        self._send("find the secret word banana here")
        stranger_conv_partner = _make_user("+23276300025")
        other_conv = Conversation.get_or_create_direct(self.u2.id, stranger_conv_partner.id)
        Message.objects.create(conversation=other_conv, sender=self.u2, body="banana over here too")

        response = self.client.get(reverse("messaging:message-search"), {"q": "banana"})
        self.assertEqual(response.status_code, status.HTTP_200_OK)
        self.assertEqual(len(response.data), 1)
        self.assertIn("banana", response.data[0]["body"])

    def test_mark_read_updates_status_and_returns_ids(self):
        sent = self._send("read me").data
        self.client.force_authenticate(self.u2)
        response = self.client.post(reverse("messaging:mark-read", args=[self.conv.id]))
        self.assertEqual(response.status_code, status.HTTP_200_OK)
        self.assertEqual(response.data["marked_read"], [sent["id"]])
        self.assertTrue(MessageStatus.objects.get(message_id=sent["id"]).read_at is not None)

    def test_read_receipts_affect_only_selected_incoming_messages(self):
        older = self._send("older").data
        seen = self._send("shown on screen").data
        self.client.force_authenticate(self.u2)
        own = self._send("outgoing").data
        url = reverse("messaging:mark-read", args=[self.conv.id])
        ids = [seen["id"], own["id"]]

        first = self.client.post(url, {"message_ids": ids}, format="json")
        repeat = self.client.post(url, {"message_ids": ids}, format="json")
        self.assertEqual(first.data["marked_read"], [seen["id"]])
        self.assertEqual(repeat.data["marked_read"], [])
        self.assertIsNone(MessageStatus.objects.get(message_id=older["id"]).read_at)
        self.assertIsNone(MessageStatus.objects.get(message_id=own["id"]).read_at)

    def test_clear_chat_hides_history_only_for_the_user_who_cleared_it(self):
        older = self._send("older private text").data
        conversation = reverse("messaging:conversation-detail", args=[self.conv.id])
        conversations = reverse("messaging:conversation-list-create")
        messages = reverse("messaging:message-list-create", args=[self.conv.id])
        self.client.force_authenticate(self.u2)

        self.assertEqual(self.client.delete(conversation).status_code, status.HTTP_204_NO_CONTENT)
        self.assertEqual(self.client.get(conversations).data, [])
        self.assertEqual(self.client.get(messages).data["results"], [])
        self.assertEqual(
            self.client.patch(
                reverse("messaging:message-detail", args=[older["id"]]), {"body": "Hidden message"}
            ).status_code,
            status.HTTP_404_NOT_FOUND,
        )
        self.assertEqual(
            self.client.post(reverse("messaging:mark-read", args=[self.conv.id])).data["marked_read"], []
        )

        self.client.force_authenticate(self.u1)
        self.assertEqual(self.client.get(messages).data["results"][0]["id"], older["id"])
        new = self._send("new message", reply_to=older["id"]).data
        self.client.force_authenticate(self.u2)
        self.assertEqual(self.client.get(conversations).data[0]["id"], str(self.conv.id))
        results = self.client.get(messages).data["results"]
        self.assertEqual([message["id"] for message in results], [new["id"]])
        self.assertEqual(results[0]["reply_to"], {"id": older["id"], "deleted": True})

    def test_chat_avatar_follows_profile_photo_visibility(self):
        profile = self.u2.profile
        profile.avatar = "avatars/example.png"
        profile.profile_visibility = PrivacyLevel.NOBODY
        profile.save(update_fields=["avatar", "profile_visibility"])
        url = reverse("messaging:conversation-detail", args=[self.conv.id])

        self.assertIsNone(self.client.get(url).data["other_participant"]["avatar_url"])
        profile.profile_visibility = PrivacyLevel.EVERYONE
        profile.save(update_fields=["profile_visibility"])
        self.assertIn(
            f"/profiles/{self.u2.id}/avatar/", self.client.get(url).data["other_participant"]["avatar_url"]
        )


# ---------------------------------------------------------------------------
# Attachments
# ---------------------------------------------------------------------------
class AttachmentEndpointTests(MessagingTestCase):
    def setUp(self):
        super().setUp()
        self.u1 = _make_user("+23276300030")
        self.u2 = _make_user("+23276300031")
        self.conv = Conversation.get_or_create_direct(self.u1.id, self.u2.id)
        self.client.force_authenticate(self.u1)

    def test_upload_image_attachment_generates_thumbnail(self):
        image = SimpleUploadedFile("photo.png", _png_bytes().read(), content_type="image/png")
        response = self.client.post(
            reverse("messaging:message-attachment-upload", args=[self.conv.id]),
            {"message_type": "image", "file": image, "body": "check this out"},
            format="multipart",
        )
        self.assertEqual(response.status_code, status.HTTP_201_CREATED)
        self.assertEqual(response.data["message_type"], "image")
        self.assertIsNotNone(response.data["attachment"]["thumbnail_url"])
        self.assertEqual(response.data["attachment"]["width"], 10)
        self.assertEqual(response.data["attachment"]["height"], 10)

    def test_resume_headers_are_available_only_to_authorized_participants(self):
        image = SimpleUploadedFile("photo.png", _png_bytes().read(), content_type="image/png")
        message = self.client.post(
            reverse("messaging:message-attachment-upload", args=[self.conv.id]),
            {"message_type": "image", "file": image},
            format="multipart",
        ).data
        url = message["attachment"]["file_url"]
        self.client.force_authenticate(self.u2)
        metadata = self.client.head(url)
        self.assertEqual(metadata.status_code, 200)
        self.assertEqual(metadata["Accept-Ranges"], "bytes")
        self.assertEqual(int(metadata["Content-Length"]), message["attachment"]["file_size"])

        response = self.client.get(url, headers={"Range": "bytes=0-3", "If-Range": metadata["ETag"]})
        self.assertEqual(response.status_code, 206)
        self.assertEqual(response["Content-Length"], "4")
        self.assertTrue(response["Content-Range"].startswith("bytes 0-3/"))
        self.assertEqual(response["Cache-Control"], "private, no-store")

        async def downloaded_part():
            return b"".join([chunk async for chunk in response.streaming_content])

        self.assertEqual(len(async_to_sync(downloaded_part)()), 4)
        invalid = self.client.get(url, headers={"Range": "bytes=999999999-"})
        self.assertEqual(invalid.status_code, 416)
        self.client.force_authenticate(_make_user("+23276300039"))
        self.assertGreaterEqual(self.client.head(url).status_code, 400)
        self.assertGreaterEqual(self.client.get(url, headers={"Range": "bytes=0-3"}).status_code, 400)

    def test_blocked_chat_cannot_download_old_photo_or_thumbnail(self):
        image = SimpleUploadedFile("photo.png", _png_bytes().read(), content_type="image/png")
        message = self.client.post(
            reverse("messaging:message-attachment-upload", args=[self.conv.id]),
            {"message_type": "image", "file": image},
            format="multipart",
        ).data
        url = message["attachment"]["file_url"]
        thumbnail = message["attachment"]["thumbnail_url"]
        self.client.force_authenticate(self.u2)
        before = self.client.get(url)
        self.assertEqual(before.status_code, 200)
        self.assertTrue(b"".join(before.streaming_content))
        from apps.profiles.models import BlockedUser

        BlockedUser.objects.create(blocker=self.u1, blocked=self.u2)
        self.assertEqual(self.client.get(url).status_code, 404)
        self.assertEqual(self.client.get(thumbnail).status_code, 404)

    def test_upload_rejects_disallowed_content_type(self):
        bad_file = SimpleUploadedFile(
            "virus.exe", b"not-really-an-image", content_type="application/x-msdownload"
        )
        response = self.client.post(
            reverse("messaging:message-attachment-upload", args=[self.conv.id]),
            {"message_type": "image", "file": bad_file},
            format="multipart",
        )
        self.assertEqual(response.status_code, status.HTTP_400_BAD_REQUEST)

    def test_upload_rejects_oversized_file(self):
        # Voice-note cap is 10MB; simulate an oversized declared size by
        # monkeypatching is impractical here, so instead assert the
        # validator function directly enforces the documented limit.
        from .utils import AttachmentValidationError, validate_attachment

        with self.assertRaises(AttachmentValidationError):
            validate_attachment("voice_note", "audio/mpeg", 11 * 1024 * 1024)

    def test_upload_requires_file(self):
        response = self.client.post(
            reverse("messaging:message-attachment-upload", args=[self.conv.id]),
            {"message_type": "document"},
            format="multipart",
        )
        self.assertEqual(response.status_code, status.HTTP_400_BAD_REQUEST)


# ---------------------------------------------------------------------------
# Reactions
# ---------------------------------------------------------------------------
class ReactionEndpointTests(MessagingTestCase):
    def setUp(self):
        super().setUp()
        self.u1 = _make_user("+23276300040")
        self.u2 = _make_user("+23276300041")
        self.conv = Conversation.get_or_create_direct(self.u1.id, self.u2.id)
        self.message = Message.objects.create(conversation=self.conv, sender=self.u1, body="react to this")
        self.client.force_authenticate(self.u2)

    def test_add_reaction(self):
        response = self.client.post(
            reverse("messaging:message-reactions", args=[self.message.id]), {"emoji": "👍"}
        )
        self.assertEqual(response.status_code, status.HTTP_200_OK)
        self.assertEqual(response.data["reactions"], [{"emoji": "👍", "count": 1, "reacted_by_me": True}])

    def test_reacting_again_replaces_not_stacks(self):
        self.client.post(reverse("messaging:message-reactions", args=[self.message.id]), {"emoji": "👍"})
        response = self.client.post(
            reverse("messaging:message-reactions", args=[self.message.id]), {"emoji": "❤️"}
        )
        self.assertEqual(response.data["reactions"], [{"emoji": "❤️", "count": 1, "reacted_by_me": True}])
        self.assertEqual(MessageReaction.objects.filter(message=self.message).count(), 1)

    def test_remove_reaction(self):
        self.client.post(reverse("messaging:message-reactions", args=[self.message.id]), {"emoji": "👍"})
        response = self.client.delete(reverse("messaging:message-reactions", args=[self.message.id]))
        self.assertEqual(response.status_code, status.HTTP_200_OK)
        self.assertEqual(response.data["reactions"], [])


# ---------------------------------------------------------------------------
# WebSocket consumer
# ---------------------------------------------------------------------------
from channels.testing import WebsocketCommunicator  # noqa: E402
from django.test import TransactionTestCase  # noqa: E402

from config.asgi import application  # noqa: E402


def _ws_path(token):
    return f"/ws/messaging/?token={token}"


def _access_token_for(user):
    return __import__(
        "apps.authentication.services", fromlist=["issue_tokens_for_device"]
    ).issue_tokens_for_device(user=user, device_id="fixture", platform="web")[0]


class MessagingConsumerTests(TransactionTestCase):
    """Uses TransactionTestCase (not APITestCase/TestCase) because the
    consumer's @database_sync_to_async DB calls run in a separate
    thread's connection, which is incompatible with TestCase's
    transaction-wrapped test isolation."""

    def setUp(self):
        cache.clear()
        self.u1 = _make_user("+23276300050")
        self.u2 = _make_user("+23276300051")
        self.conv = Conversation.get_or_create_direct(self.u1.id, self.u2.id)
        self.group = Group.objects.create(
            owner=self.u1,
            name="Voice test group",
            group_type="community",
            enabled_sections=["audio_rooms"],
        )
        Membership.objects.create(group=self.group, user=self.u1, accepted=True)
        Membership.objects.create(group=self.group, user=self.u2, accepted=True)
        self.room = GroupVoiceRoom.objects.create(
            group=self.group,
            creator=self.u1,
            title="Test room",
            started_at=timezone.now(),
        )
        GroupVoiceParticipant.objects.create(room=self.room, user=self.u1, joined_at=timezone.now())
        GroupVoiceParticipant.objects.create(room=self.room, user=self.u2, joined_at=timezone.now())

    def tearDown(self):
        cache.clear()

    async def test_connect_rejects_missing_or_invalid_token(self):
        communicator = WebsocketCommunicator(application, "/ws/messaging/?token=garbage")
        connected, _ = await communicator.connect()
        self.assertFalse(connected)
        await communicator.disconnect()

    async def test_connect_accepts_valid_token(self):
        token = await self._token(self.u1)
        communicator = WebsocketCommunicator(application, _ws_path(token))
        connected, _ = await communicator.connect()
        self.assertTrue(connected)
        await communicator.disconnect()

    async def test_join_conversation_and_send_message_delivers_to_other_participant(self):
        token1 = await self._token(self.u1)
        token2 = await self._token(self.u2)

        comm1 = WebsocketCommunicator(application, _ws_path(token1))
        comm2 = WebsocketCommunicator(application, _ws_path(token2))
        connected1, _ = await comm1.connect()
        connected2, _ = await comm2.connect()
        self.assertTrue(connected1)
        self.assertTrue(connected2)

        await comm1.send_json_to({"action": "join_conversation", "conversation_id": str(self.conv.id)})
        joined = await comm1.receive_json_from()
        self.assertEqual(joined["type"], "chat.joined")

        await comm2.send_json_to({"action": "join_conversation", "conversation_id": str(self.conv.id)})
        await comm2.receive_json_from()  # chat.joined ack

        await comm1.send_json_to(
            {"action": "send_message", "conversation_id": str(self.conv.id), "body": "hi over ws"}
        )
        event = await comm2.receive_json_from(timeout=5)
        self.assertEqual(event["type"], "chat.message")
        self.assertEqual(event["payload"]["body"], "hi over ws")

        message_count = await self._count_messages()
        self.assertEqual(message_count, 1)

        await comm1.disconnect()
        await comm2.disconnect()

    async def test_typing_indicator_not_echoed_to_sender(self):
        token1 = await self._token(self.u1)
        token2 = await self._token(self.u2)
        comm1 = WebsocketCommunicator(application, _ws_path(token1))
        comm2 = WebsocketCommunicator(application, _ws_path(token2))
        await comm1.connect()
        await comm2.connect()

        await comm1.send_json_to({"action": "join_conversation", "conversation_id": str(self.conv.id)})
        await comm1.receive_json_from()
        await comm2.send_json_to({"action": "join_conversation", "conversation_id": str(self.conv.id)})
        await comm2.receive_json_from()

        await comm1.send_json_to(
            {"action": "typing", "conversation_id": str(self.conv.id), "is_typing": True}
        )
        # comm2 (the other participant) should receive it.
        event = await comm2.receive_json_from(timeout=5)
        self.assertEqual(event["type"], "chat.typing")
        self.assertTrue(event["payload"]["is_typing"])
        # comm1 (the sender) should NOT receive its own typing event.
        self.assertTrue(await comm1.receive_nothing(timeout=1))

        await comm1.disconnect()
        await comm2.disconnect()

    async def test_join_conversation_rejects_non_participant(self):
        stranger = await self._make_user_async("+23276300052")
        token = await self._token(stranger)
        communicator = WebsocketCommunicator(application, _ws_path(token))
        await communicator.connect()
        await communicator.send_json_to({"action": "join_conversation", "conversation_id": str(self.conv.id)})
        event = await communicator.receive_json_from()
        self.assertEqual(event["type"], "chat.error")
        await communicator.disconnect()

    async def test_group_voice_signals_are_targeted_and_disconnect_cleans_presence(self):
        token1 = await self._token(self.u1)
        token2 = await self._token(self.u2)
        comm1 = WebsocketCommunicator(application, _ws_path(token1))
        comm2 = WebsocketCommunicator(application, _ws_path(token2))
        await comm1.connect()
        await comm2.connect()

        await comm1.send_json_to({"action": "join_group_voice_room", "room_id": str(self.room.id)})
        self.assertEqual((await comm1.receive_json_from())["type"], "group.voice.joined")
        await comm2.send_json_to({"action": "join_group_voice_room", "room_id": str(self.room.id)})
        self.assertEqual((await comm1.receive_json_from())["type"], "group.voice.participant")
        self.assertEqual((await comm2.receive_json_from())["type"], "group.voice.joined")

        await comm1.send_json_to(
            {
                "action": "group_voice_signal",
                "room_id": str(self.room.id),
                "target_user_id": str(self.u2.id),
                "signal_type": "offer",
                "signal": {"sdp": "test-offer", "type": "offer"},
            }
        )
        signal = await comm2.receive_json_from(timeout=5)
        self.assertEqual(signal["type"], "group.voice.signal")
        self.assertEqual(signal["payload"]["sender_id"], str(self.u1.id))
        self.assertTrue(await comm1.receive_nothing(timeout=0.2))

        await comm1.disconnect()
        departed = await comm2.receive_json_from(timeout=5)
        self.assertEqual(departed["type"], "group.voice.participant")
        self.assertEqual(departed["payload"]["state"], "left")
        left_at = await self._participant_left_at(self.room.id, self.u1.id)
        self.assertIsNotNone(left_at)
        await comm2.disconnect()

    async def test_group_voice_room_rejects_non_members_and_invalid_signal_targets(self):
        outsider = await self._make_user_async("+23276300053")
        outsider_token = await self._token(outsider)
        stranger = WebsocketCommunicator(application, _ws_path(outsider_token))
        await stranger.connect()
        await stranger.send_json_to({"action": "join_group_voice_room", "room_id": str(self.room.id)})
        rejected = await stranger.receive_json_from(timeout=5)
        self.assertEqual(rejected["type"], "chat.error")
        await stranger.disconnect()

        token = await self._token(self.u1)
        member = WebsocketCommunicator(application, _ws_path(token))
        await member.connect()
        await member.send_json_to({"action": "join_group_voice_room", "room_id": str(self.room.id)})
        await member.receive_json_from()
        await member.send_json_to(
            {
                "action": "group_voice_signal",
                "room_id": str(self.room.id),
                "target_user_id": str(outsider.id),
                "signal_type": "offer",
                "signal": {"sdp": "test-offer", "type": "offer"},
            }
        )
        rejected_signal = await member.receive_json_from(timeout=5)
        self.assertEqual(rejected_signal["type"], "chat.error")
        await member.disconnect()

    # -- async DB helpers ---------------------------------------------------
    from channels.db import database_sync_to_async as _dsta

    @staticmethod
    async def _token(user):
        from channels.db import database_sync_to_async

        return await database_sync_to_async(_access_token_for)(user)

    @staticmethod
    async def _make_user_async(phone):
        from channels.db import database_sync_to_async

        return await database_sync_to_async(_make_user)(phone)

    @staticmethod
    async def _count_messages():
        from channels.db import database_sync_to_async

        return await database_sync_to_async(Message.objects.count)()

    @staticmethod
    async def _participant_left_at(room_id, user_id):
        from channels.db import database_sync_to_async

        from apps.groups.models import GroupVoiceParticipant

        return await database_sync_to_async(
            lambda: GroupVoiceParticipant.objects.get(room_id=room_id, user_id=user_id).left_at
        )()


class PrivateMediaFlowTests(MessagingTestCase):
    def setUp(self):
        super().setUp()
        self.sender = _make_user("+23276300901")
        self.recipient = _make_user("+23276300902")
        self.outsider = _make_user("+23276300903")
        self.conv = Conversation.get_or_create_direct(self.sender.id, self.recipient.id)
        self.client.force_authenticate(self.sender)

    def upload(self, kind, content, mime):
        return self.client.post(
            reverse("messaging:message-attachment-upload", args=[self.conv.id]),
            {"message_type": kind, "file": SimpleUploadedFile("upload", content, content_type=mime)},
            format="multipart",
        )

    def test_photo_access_and_deletion(self):
        response = self.upload("image", _png_bytes().getvalue(), "image/png")
        self.assertEqual(response.status_code, 201)
        self.assertEqual(response.data["attachment"]["content_type"], "image/jpeg")
        url = response.data["attachment"]["file_url"]
        self.client.force_authenticate(self.recipient)
        downloaded = self.client.get(url)
        self.assertEqual(downloaded.status_code, 200)
        self.assertEqual(downloaded["Cache-Control"], "private, no-store")
        content = b"".join(downloaded.streaming_content)
        with Image.open(io.BytesIO(content)) as photo:
            self.assertEqual(photo.format, "JPEG")
        self.client.force_authenticate(self.outsider)
        self.assertEqual(self.client.get(url).status_code, 403)
        self.client.force_authenticate(None)
        self.assertEqual(self.client.get(url).status_code, 401)
        message = Message.objects.get(pk=response.data["id"])
        message.is_deleted = True
        message.save(update_fields=["is_deleted"])
        self.client.force_authenticate(self.recipient)
        self.assertEqual(self.client.get(url).status_code, 404)

    def test_recorded_voice_roundtrip(self):
        from apps.core.test_media import wave_bytes

        voice = wave_bytes(2)
        response = self.upload("voice_note", voice, "audio/wav")
        self.assertEqual(response.status_code, 201)
        self.assertEqual(response.data["attachment"]["duration_seconds"], 2)
        self.client.force_authenticate(self.recipient)
        downloaded = self.client.get(response.data["attachment"]["file_url"])
        self.assertEqual(b"".join(downloaded.streaming_content), voice)

    def test_forged_voice_rejected(self):
        self.assertEqual(self.upload("voice_note", b"not audio", "audio/wav").status_code, 400)
        self.assertFalse(Message.objects.filter(conversation=self.conv).exists())
