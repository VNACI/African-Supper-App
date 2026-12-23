from django.conf import settings
from django.db import models

from apps.core.models import BaseModel


class Notification(BaseModel):
    user = models.ForeignKey(settings.AUTH_USER_MODEL, on_delete=models.CASCADE)
    kind = models.CharField(max_length=32)
    actor = models.ForeignKey(
        settings.AUTH_USER_MODEL, on_delete=models.SET_NULL, null=True, blank=True, related_name="+"
    )
    text = models.CharField(max_length=300)
    read_at = models.DateTimeField(null=True, blank=True)
    target_type = models.CharField(max_length=20, blank=True)
    target_id = models.UUIDField(null=True, blank=True)

    class Meta:
        indexes = [
            models.Index(fields=["user", "read_at"], name="notification_user_read_idx"),
            models.Index(fields=["user", "target_type", "target_id"], name="notification_target_idx"),
        ]


class Reminder(BaseModel):
    user = models.ForeignKey(settings.AUTH_USER_MODEL, on_delete=models.CASCADE)
    title = models.CharField(max_length=200)
    due_at = models.DateTimeField()
    delivered_at = models.DateTimeField(null=True, blank=True)

    target_type = models.CharField(
        max_length=20,
        blank=True,
        choices=[
            ("", "None"),
            ("chat", "Chat"),
            ("message", "Message"),
            ("group", "Group"),
            ("group_message", "Group message"),
            ("listing", "Listing"),
        ],
    )
    target_id = models.UUIDField(null=True, blank=True)
    completed_at = models.DateTimeField(null=True, blank=True)


class PushDelivery(BaseModel):
    reminder = models.ForeignKey(Reminder, on_delete=models.CASCADE)
    device = models.ForeignKey("authentication.Device", on_delete=models.CASCADE)
    scheduled_for = models.DateTimeField()
    sent_at = models.DateTimeField(null=True, blank=True)
    attempts = models.PositiveSmallIntegerField(default=0)
    next_attempt_at = models.DateTimeField()

    class Meta:
        constraints = [
            models.UniqueConstraint(
                fields=["reminder", "device", "scheduled_for"], name="unique_reminder_push"
            )
        ]


class SharedReminder(BaseModel):
    owner = models.ForeignKey(settings.AUTH_USER_MODEL, on_delete=models.CASCADE)
    title = models.CharField(max_length=200)
    due_at = models.DateTimeField()
    target_type = models.CharField(max_length=10, choices=[("chat", "Chat"), ("group", "Group")])
    target_id = models.UUIDField()
    cancelled = models.BooleanField(default=False)


class ReminderInvitation(BaseModel):
    shared = models.ForeignKey(SharedReminder, on_delete=models.CASCADE, related_name="invitations")
    user = models.ForeignKey(settings.AUTH_USER_MODEL, on_delete=models.CASCADE)
    status = models.CharField(
        max_length=10,
        default="pending",
        choices=[("pending", "Pending"), ("accepted", "Accepted"), ("declined", "Declined")],
    )
    reminder = models.OneToOneField(Reminder, on_delete=models.SET_NULL, null=True, blank=True)

    class Meta:
        constraints = [models.UniqueConstraint(fields=["shared", "user"], name="unique_reminder_invitation")]


class BirthdayPreference(BaseModel):
    user = models.OneToOneField(settings.AUTH_USER_MODEL, on_delete=models.CASCADE)
    month = models.PositiveSmallIntegerField()
    day = models.PositiveSmallIntegerField()
    remind_me = models.BooleanField(default=True)
    share_in_groups = models.BooleanField(default=False)

    class Meta:
        indexes = [models.Index(fields=["month", "day"], name="birthday_calendar_idx")]
        constraints = [
            models.CheckConstraint(condition=models.Q(month__range=(1, 12)), name="birthday_valid_month"),
            models.CheckConstraint(condition=models.Q(day__range=(1, 31)), name="birthday_valid_day"),
        ]


class NotificationPushDelivery(BaseModel):
    """Idempotent FCM delivery queue for every private inbox notification."""

    notification = models.ForeignKey(Notification, on_delete=models.CASCADE)
    device = models.ForeignKey("authentication.Device", on_delete=models.CASCADE)
    sent_at = models.DateTimeField(null=True, blank=True)
    attempts = models.PositiveSmallIntegerField(default=0)
    next_attempt_at = models.DateTimeField()

    class Meta:
        constraints = [
            models.UniqueConstraint(fields=["notification", "device"], name="unique_notification_push")
        ]


class AppReleaseState(models.Model):
    """Persistent cursor for stable public app releases."""

    key = models.CharField(max_length=32, primary_key=True)
    build = models.PositiveIntegerField()
    tag = models.CharField(max_length=100)
    updated_at = models.DateTimeField(auto_now=True)
