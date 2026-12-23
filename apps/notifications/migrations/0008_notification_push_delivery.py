from django.db import migrations, models
from django.utils import timezone


def mark_existing_notifications_delivered(apps, schema_editor):
    Notification = apps.get_model("notifications", "Notification")
    Notification.objects.filter(push_sent_at__isnull=True).update(push_sent_at=timezone.now())


class Migration(migrations.Migration):
    dependencies = [
        ("notifications", "0007_birthdaypreference"),
    ]

    operations = [
        migrations.AddField(
            model_name="notification",
            name="push_sent_at",
            field=models.DateTimeField(blank=True, null=True),
        ),
        migrations.AddField(
            model_name="notification",
            name="push_attempts",
            field=models.PositiveSmallIntegerField(default=0),
        ),
        migrations.AddField(
            model_name="notification",
            name="push_next_attempt_at",
            field=models.DateTimeField(blank=True, null=True),
        ),
        migrations.RunPython(mark_existing_notifications_delivered, migrations.RunPython.noop),
        migrations.AddIndex(
            model_name="notification",
            index=models.Index(
                fields=["push_sent_at", "push_next_attempt_at"], name="notification_push_queue_idx"
            ),
        ),
    ]
