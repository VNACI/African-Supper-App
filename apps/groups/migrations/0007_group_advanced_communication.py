import uuid

from django.conf import settings
from django.db import migrations, models
import django.db.models.deletion


class Migration(migrations.Migration):
    dependencies = [
        ("groups", "0006_group_template_choices"),
        migrations.swappable_dependency(settings.AUTH_USER_MODEL),
    ]

    operations = [
        migrations.CreateModel(
            name="GroupIntroduction",
            fields=[
                (
                    "id",
                    models.UUIDField(primary_key=True, default=uuid.uuid4, editable=False, serialize=False),
                ),
                ("created_at", models.DateTimeField(auto_now_add=True)),
                ("updated_at", models.DateTimeField(auto_now=True)),
                ("headline", models.CharField(max_length=100, blank=True)),
                ("introduction", models.CharField(max_length=1000)),
                ("interests", models.CharField(max_length=500, blank=True)),
                (
                    "group",
                    models.ForeignKey(
                        to="groups.group",
                        on_delete=django.db.models.deletion.CASCADE,
                        related_name="introductions",
                    ),
                ),
                (
                    "user",
                    models.ForeignKey(
                        to=settings.AUTH_USER_MODEL, on_delete=django.db.models.deletion.CASCADE
                    ),
                ),
            ],
            options={
                "constraints": [
                    models.UniqueConstraint(fields=("group", "user"), name="unique_group_member_introduction")
                ],
            },
        ),
        migrations.CreateModel(
            name="GroupVoiceRoom",
            fields=[
                (
                    "id",
                    models.UUIDField(primary_key=True, default=uuid.uuid4, editable=False, serialize=False),
                ),
                ("created_at", models.DateTimeField(auto_now_add=True)),
                ("updated_at", models.DateTimeField(auto_now=True)),
                ("title", models.CharField(max_length=160)),
                (
                    "status",
                    models.CharField(
                        max_length=12, choices=[("active", "Active"), ("ended", "Ended")], default="active"
                    ),
                ),
                ("max_participants", models.PositiveSmallIntegerField(default=4)),
                ("started_at", models.DateTimeField()),
                ("ended_at", models.DateTimeField(null=True, blank=True)),
                (
                    "creator",
                    models.ForeignKey(
                        to=settings.AUTH_USER_MODEL, on_delete=django.db.models.deletion.CASCADE
                    ),
                ),
                (
                    "group",
                    models.ForeignKey(
                        to="groups.group",
                        on_delete=django.db.models.deletion.CASCADE,
                        related_name="voice_rooms",
                    ),
                ),
            ],
            options={
                "ordering": ["-started_at"],
                "indexes": [models.Index(fields=["group", "status"], name="group_voice_room_active_idx")],
            },
        ),
        migrations.CreateModel(
            name="GroupVoiceParticipant",
            fields=[
                (
                    "id",
                    models.UUIDField(primary_key=True, default=uuid.uuid4, editable=False, serialize=False),
                ),
                ("created_at", models.DateTimeField(auto_now_add=True)),
                ("updated_at", models.DateTimeField(auto_now=True)),
                ("joined_at", models.DateTimeField()),
                ("left_at", models.DateTimeField(null=True, blank=True)),
                ("is_muted", models.BooleanField(default=False)),
                (
                    "room",
                    models.ForeignKey(
                        to="groups.groupvoiceroom",
                        on_delete=django.db.models.deletion.CASCADE,
                        related_name="participants",
                    ),
                ),
                (
                    "user",
                    models.ForeignKey(
                        to=settings.AUTH_USER_MODEL, on_delete=django.db.models.deletion.CASCADE
                    ),
                ),
            ],
            options={
                "constraints": [
                    models.UniqueConstraint(fields=("room", "user"), name="unique_group_voice_participant")
                ],
                "indexes": [models.Index(fields=["room", "left_at"], name="grp_voice_part_live_idx")],
            },
        ),
    ]
