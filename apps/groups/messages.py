"""Forward group messages without exposing source IDs or source storage."""

from pathlib import PurePosixPath
from tempfile import SpooledTemporaryFile

from django.core.files import File
from django.db.models import Q
from django.shortcuts import get_object_or_404
from rest_framework.exceptions import PermissionDenied, ValidationError

from apps.core.access import blocked_ids
from apps.messaging.history import visible_messages
from apps.messaging.models import Attachment, Conversation, Message, MessageStatus, MessageType
from apps.messaging.permissions import (
    conversation_is_blocked,
    ensure_can_message,
    ensure_conversation_participant,
)
from apps.messaging.realtime import broadcast_new_message
from apps.messaging.serializers import MessageSerializer
from apps.notifications.models import Notification
from apps.notifications.realtime import invalidate_inboxes


def visible_group_messages(group, user):
    return filter_visible_group_messages(group.messages.all(), user)


def filter_visible_group_messages(messages, user):
    return messages.filter(author__is_active=True).exclude(author_id__in=blocked_ids(user))


def direct_forward_source(user, message_id):
    message = get_object_or_404(
        visible_messages(
            Message.objects.filter(is_deleted=False, sender__is_active=True).select_related(
                "conversation", "attachment"
            ),
            user.pk,
        ),
        pk=message_id,
    )
    ensure_conversation_participant(message.conversation, user.pk)
    if conversation_is_blocked(message.conversation):
        raise PermissionDenied()
    if message.message_type not in {MessageType.TEXT, MessageType.VOICE_NOTE}:
        raise ValidationError("Choose a text or voice message to forward to a group.")
    attachment = getattr(message, "attachment", None)
    if message.message_type == MessageType.VOICE_NOTE and not attachment:
        raise ValidationError("This recording is unavailable.")
    return message.body, attachment


def copy_recording(source, target, content_type):
    try:
        # S3 responses stream forward only; the destination uploader needs a seekable file.
        with source.open("rb") as data, SpooledTemporaryFile(max_size=1024 * 1024) as buffer:
            while chunk := data.read(64 * 1024):
                buffer.write(chunk)
            size = buffer.tell()
            buffer.seek(0)
            name = PurePosixPath(source.name).name
            content = File(buffer, name=name)
            content.content_type = content_type
            target.save(name, content, save=False)
            return size
    except FileNotFoundError:
        raise ValidationError("This recording is unavailable.") from None


def forward_to_person(request, original, recipient):
    ensure_can_message(request.user.id, recipient)
    conversation = Conversation.get_or_create_direct(request.user.id, recipient)
    message = Message.objects.create(
        conversation=conversation,
        sender=request.user,
        message_type=MessageType.VOICE_NOTE if original.voice_file else MessageType.TEXT,
        body=original.body,
        forwarded_from_group=True,
    )
    if original.voice_file:
        attachment = Attachment(
            message=message,
            file_name="Voice message",
            content_type=original.voice_content_type,
            duration_seconds=original.duration_seconds,
            file_size=0,
        )
        attachment.file_size = copy_recording(
            original.voice_file, attachment.file, original.voice_content_type
        )
        attachment.save()
    MessageStatus.objects.create(message=message, recipient_id=recipient)
    Conversation.objects.filter(pk=conversation.pk).update(last_message_at=message.created_at)
    payload = MessageSerializer(message, context={"request": request}).data
    broadcast_new_message(conversation, payload, exclude_user_id=None)
    return payload


def notify_group_members(message):
    recipients = list(
        message.group.memberships.filter(accepted=True, user__is_active=True)
        .filter(Q(muted=False) | Q(user_id=message.birthday_for_id))
        .exclude(user_id=message.author_id)
        .exclude(user_id__in=blocked_ids(message.author))
        .values_list("user_id", flat=True)
    )
    Notification.objects.bulk_create(
        Notification(
            user_id=recipient,
            kind="mention" if recipient == message.birthday_for_id else "group_chat",
            target_type="group_message",
            target_id=message.pk,
            text=(
                "You were mentioned in a birthday wish."
                if recipient == message.birthday_for_id
                else "You have a new group message."
            ),
        )
        for recipient in recipients
    )
    invalidate_inboxes(recipients)


def notify_group_activity(group, actor, kind, text, *, recipients=None):
    members = group.memberships.filter(accepted=True, muted=False, user__is_active=True)
    if recipients is not None:
        members = members.filter(user_id__in=recipients)
    blocked = blocked_ids(actor)
    recipient_ids = list(
        members.exclude(user_id=actor.pk).exclude(user_id__in=blocked).values_list("user_id", flat=True)
    )
    if not recipient_ids:
        return
    Notification.objects.bulk_create(
        Notification(
            user_id=recipient_id,
            actor=actor,
            kind=kind,
            text=text,
            target_type="group",
            target_id=group.pk,
        )
        for recipient_id in recipient_ids
    )
    invalidate_inboxes(recipient_ids)
