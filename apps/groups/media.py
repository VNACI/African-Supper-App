import logging

from django.db import transaction
from django.db.models.signals import post_delete
from django.dispatch import receiver
from django.http import FileResponse
from rest_framework.exceptions import NotFound

from .models import (
    Group,
    GroupAnnouncement,
    GroupEvent,
    GroupLibraryFile,
    GroupMessage,
    GroupTask,
)

logger = logging.getLogger(__name__)


def delete_file(field):
    if not field:
        return
    try:
        field.storage.delete(field.name)
    except Exception:
        logger.warning("Could not delete a group media object.")


@receiver(post_delete, sender=Group)
@receiver(post_delete, sender=GroupMessage)
def purge_group_file(sender, instance, **kwargs):
    fields = [instance.avatar, instance.cover] if sender is Group else [instance.voice_file]
    for field in fields:
        transaction.on_commit(lambda field=field: delete_file(field))


@receiver(post_delete, sender=GroupAnnouncement)
@receiver(post_delete, sender=GroupEvent)
@receiver(post_delete, sender=GroupLibraryFile)
@receiver(post_delete, sender=GroupTask)
def purge_collaboration_file(sender, instance, **kwargs):
    fields = []
    if sender is GroupAnnouncement:
        fields = [instance.image, instance.document]
    elif sender is GroupEvent:
        fields = [instance.cover, instance.attachment]
    elif sender is GroupLibraryFile:
        fields = [instance.file]
    elif sender is GroupTask:
        fields = [instance.attachment]
    for field in fields:
        transaction.on_commit(lambda field=field: delete_file(field))


def private_group_file(field, content_type, filename):
    if not field:
        raise NotFound()
    try:
        response = FileResponse(field.open("rb"), content_type=content_type, filename=filename)
    except FileNotFoundError:
        raise NotFound() from None
    response["Cache-Control"] = "private, no-store"
    response["X-Content-Type-Options"] = "nosniff"
    return response
