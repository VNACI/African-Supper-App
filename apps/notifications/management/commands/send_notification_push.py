from datetime import timedelta

from django.conf import settings
from django.core.management.base import BaseCommand
from django.db import transaction
from django.utils import timezone

from apps.notifications.models import NotificationPushDelivery


def send(device, notification):
    import firebase_admin
    from firebase_admin import messaging

    try:
        app = firebase_admin.get_app()
    except ValueError:
        app = firebase_admin.initialize_app(options={"httpTimeout": 10})

    # Deliberately omit message text, actor identity and private target details.
    data = {"notification_id": str(notification.pk)}
    if notification.target_type:
        data["target_type"] = notification.target_type
    if notification.target_id:
        data["target_id"] = str(notification.target_id)

    messaging.send(
        messaging.Message(
            token=device.push_token,
            notification=messaging.Notification(
                title="Echo",
                body="You have a new notification. Open Echo to view it.",
            ),
            data=data,
            android=messaging.AndroidConfig(
                ttl=timedelta(hours=1),
                collapse_key=f"echo-{notification.user_id}",
                notification=messaging.AndroidNotification(
                    tag=f"echo-{notification.pk}",
                    click_action="FLUTTER_NOTIFICATION_CLICK",
                ),
            ),
        ),
        app=app,
    )


class Command(BaseCommand):
    help = "Deliver generic FCM alerts for new Echo inbox notifications."

    def handle(self, *args, **options):
        if not getattr(
            settings, "PUSH_NOTIFICATIONS_ENABLED", getattr(settings, "REMINDER_PUSH_ENABLED", False)
        ):
            self.stdout.write("Echo notification push disabled")
            return

        ids = list(
            NotificationPushDelivery.objects.filter(
                sent_at__isnull=True,
                attempts__lt=5,
                next_attempt_at__lte=timezone.now(),
                device__is_revoked=False,
                device__user__is_active=True,
            )
            .order_by("next_attempt_at")
            .values_list("id", flat=True)[:100]
        )
        for ident in ids:
            with transaction.atomic():
                item = (
                    NotificationPushDelivery.objects.select_for_update()
                    .select_related("device__user", "notification")
                    .get(pk=ident)
                )
                if item.sent_at or item.next_attempt_at > timezone.now():
                    continue
                device = item.device
                if device.is_revoked or not device.user.is_active or not device.push_token:
                    item.delete()
                    continue

                item.attempts += 1
                try:
                    send(device, item.notification)
                except Exception as error:
                    # Clear permanently invalid registrations without logging tokens.
                    if error.__class__.__name__ in {"UnregisteredError", "InvalidArgumentError"}:
                        device.push_token = ""
                        device.save(update_fields=["push_token"])
                        item.delete()
                        continue
                    item.next_attempt_at = timezone.now() + timedelta(minutes=2**item.attempts)
                else:
                    item.sent_at = timezone.now()
                item.save(update_fields=["attempts", "next_attempt_at", "sent_at"])

        self.stdout.write("Echo notification push queue processed")
