from datetime import timedelta

from django.conf import settings
from django.core.management.base import BaseCommand
from django.db import transaction
from django.db.models import Q
from django.utils import timezone

from apps.authentication.models import Device
from apps.notifications.models import Notification


def send_notification(device, notification, app):
    import firebase_admin
    from firebase_admin import messaging

    body = (
        "A business you follow has posted a new listing. Open Echo to view it."
        if notification.kind == "business_listing"
        else "You have a new notification. Open Echo to view it."
    )
    messaging.send(
        messaging.Message(
            token=device.push_token,
            notification=messaging.Notification(title="Echo", body=body),
            android=messaging.AndroidConfig(
                ttl=timedelta(hours=12),
                collapse_key=str(notification.id),
                notification=messaging.AndroidNotification(tag=str(notification.id)),
            ),
        ),
        app=app,
    )


class Command(BaseCommand):
    help = "Deliver queued generic inbox push notifications. Run every minute."

    def handle(self, *args, **options):
        if not settings.PUSH_NOTIFICATIONS_ENABLED:
            self.stdout.write("Notification push disabled")
            return

        import firebase_admin

        try:
            app = firebase_admin.get_app()
        except ValueError:
            app = firebase_admin.initialize_app(options={"httpTimeout": 10})

        now = timezone.now()
        ids = list(
            Notification.objects.filter(
                push_sent_at__isnull=True,
                push_attempts__lt=5,
            )
            .filter(Q(push_next_attempt_at__isnull=True) | Q(push_next_attempt_at__lte=now))
            .order_by("created_at")
            .values_list("id", flat=True)[:100]
        )
        for ident in ids:
            with transaction.atomic():
                item = Notification.objects.select_for_update().filter(pk=ident).first()
                if (
                    item is None
                    or item.push_sent_at
                    or item.push_attempts >= 5
                    or (item.push_next_attempt_at and item.push_next_attempt_at > timezone.now())
                ):
                    continue
                tokens = list(
                    Device.objects.filter(user_id=item.user_id, is_revoked=False)
                    .exclude(push_token="")
                    .values_list("push_token", flat=True)
                )
                if not tokens:
                    item.push_sent_at = timezone.now()
                    item.save(update_fields=["push_sent_at"])
                    continue

                delivered = False
                for token in tokens:
                    device = Device(user_id=item.user_id, push_token=token)
                    try:
                        send_notification(device, item, app)
                    except Exception:
                        # Never log FCM tokens, credentials, payloads, or provider errors.
                        continue
                    delivered = True

                item.push_attempts += 1
                if delivered:
                    item.push_sent_at = timezone.now()
                    item.push_next_attempt_at = None
                else:
                    item.push_next_attempt_at = timezone.now() + timedelta(
                        minutes=2 ** item.push_attempts
                    )
                item.save(update_fields=["push_attempts", "push_sent_at", "push_next_attempt_at"])

        self.stdout.write("Notification push queue processed")
