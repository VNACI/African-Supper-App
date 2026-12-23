from django.apps import AppConfig


class NotificationsConfig(AppConfig):
    default_auto_field = "django.db.models.BigAutoField"
    name = "apps.notifications"

    def ready(self):
        from django.db.models.signals import post_save

        from .models import Notification

        post_save.connect(notify_inbox, sender=Notification, dispatch_uid="echo_inbox_changed")


def notify_inbox(sender, instance, created=False, raw=False, **kwargs):
    if raw:
        return

    from .realtime import invalidate_inbox

    invalidate_inbox(instance.user_id)

    if created:
        from django.conf import settings
        from django.db import transaction

        if not getattr(
            settings, "PUSH_NOTIFICATIONS_ENABLED", getattr(settings, "REMINDER_PUSH_ENABLED", False)
        ):
            return

        notification_id = instance.pk
        user_id = instance.user_id

        def enqueue():
            from django.utils import timezone

            from apps.authentication.models import Device
            from apps.notifications.models import NotificationPushDelivery

            now = timezone.now()
            devices = Device.objects.filter(user_id=user_id, is_revoked=False).exclude(push_token="")
            NotificationPushDelivery.objects.bulk_create(
                [
                    NotificationPushDelivery(
                        notification_id=notification_id,
                        device_id=device.pk,
                        next_attempt_at=now,
                    )
                    for device in devices
                ],
                ignore_conflicts=True,
            )

        transaction.on_commit(enqueue)
