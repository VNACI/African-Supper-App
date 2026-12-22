from django.conf import settings
from django.core.management.base import BaseCommand
from django.db import transaction
from django.utils import timezone

from apps.authentication.models import Device
from apps.notifications.models import Notification, PushDelivery, Reminder


class Command(BaseCommand):
    help = "Deliver due reminders to the private in-app inbox. Run every minute."

    def handle(self, *args, **options):
        count = 0
        with transaction.atomic():
            for r in (
                Reminder.objects.select_for_update()
                .filter(
                    completed_at__isnull=True,
                    delivered_at__isnull=True,
                    due_at__lte=timezone.now(),
                    user__is_active=True,
                )
                .order_by("due_at")[:500]
            ):
                Notification.objects.create(
                    user=r.user, kind="reminder", text=r.title, target_type="reminder", target_id=r.pk
                )
                if (
                    getattr(settings, "REMINDER_PUSH_ENABLED", False)
                    and not getattr(settings, "PUSH_NOTIFICATIONS_ENABLED", False)
                ):
                    for device in Device.objects.filter(user=r.user, is_revoked=False).exclude(push_token=""):
                        PushDelivery.objects.get_or_create(
                            reminder=r,
                            device=device,
                            scheduled_for=r.due_at,
                            defaults={"next_attempt_at": timezone.now()},
                        )
                r.delivered_at = timezone.now()
                r.save(update_fields=["delivered_at"])
                count += 1
        self.stdout.write(f"Delivered {count} reminders")
