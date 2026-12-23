from django.conf import settings
from django.db import migrations, models
import django.db.models.deletion


class Migration(migrations.Migration):
    dependencies = [
        ("groups", "0004_groupmessage_birthday_for"),
        migrations.swappable_dependency(settings.AUTH_USER_MODEL),
    ]

    operations = [
        migrations.AddField(
            model_name="group", name="cover", field=models.ImageField(blank=True, upload_to="group-covers/")
        ),
        migrations.AddField(
            model_name="group",
            name="group_type",
            field=models.CharField(
                choices=[
                    ("family", "Family"),
                    ("academic", "Academic"),
                    ("church", "Church / Religious"),
                    ("business", "Business"),
                    ("association", "Association"),
                    ("community", "Community"),
                    ("project", "Project"),
                    ("general", "General"),
                ],
                default="general",
                max_length=32,
            ),
        ),
        migrations.AddField(
            model_name="group",
            name="visibility",
            field=models.CharField(
                choices=[("private", "Private"), ("public", "Public"), ("invite_only", "Invite only")],
                default="private",
                max_length=16,
            ),
        ),
        migrations.AddField(
            model_name="group", name="rules", field=models.CharField(blank=True, max_length=2000)
        ),
        migrations.AddField(
            model_name="group", name="enabled_sections", field=models.JSONField(blank=True, default=list)
        ),
        migrations.AddField(
            model_name="group", name="ai_assistant_enabled", field=models.BooleanField(default=False)
        ),
        migrations.CreateModel(
            name="GroupAnnouncement",
            fields=[
                (
                    "id",
                    models.UUIDField(
                        default=__import__("uuid").uuid4, editable=False, primary_key=True, serialize=False
                    ),
                ),
                ("created_at", models.DateTimeField(auto_now_add=True)),
                ("updated_at", models.DateTimeField(auto_now=True)),
                ("title", models.CharField(max_length=160)),
                ("body", models.CharField(blank=True, max_length=8000)),
                ("image", models.ImageField(blank=True, upload_to="group-announcements/")),
                ("document", models.FileField(blank=True, upload_to="group-announcements/")),
                ("link", models.URLField(blank=True)),
                ("pinned", models.BooleanField(default=False)),
                ("expires_at", models.DateTimeField(blank=True, null=True)),
                ("comments_enabled", models.BooleanField(default=True)),
                ("is_deleted", models.BooleanField(default=False)),
                (
                    "author",
                    models.ForeignKey(
                        on_delete=django.db.models.deletion.CASCADE, to=settings.AUTH_USER_MODEL
                    ),
                ),
                (
                    "group",
                    models.ForeignKey(
                        on_delete=django.db.models.deletion.CASCADE,
                        related_name="announcements",
                        to="groups.group",
                    ),
                ),
            ],
            options={"ordering": ["-pinned", "-created_at"]},
        ),
        migrations.CreateModel(
            name="AnnouncementAcknowledgement",
            fields=[
                (
                    "id",
                    models.UUIDField(
                        default=__import__("uuid").uuid4, editable=False, primary_key=True, serialize=False
                    ),
                ),
                ("created_at", models.DateTimeField(auto_now_add=True)),
                ("updated_at", models.DateTimeField(auto_now=True)),
                (
                    "announcement",
                    models.ForeignKey(
                        on_delete=django.db.models.deletion.CASCADE,
                        related_name="acknowledgements",
                        to="groups.groupannouncement",
                    ),
                ),
                (
                    "member",
                    models.ForeignKey(
                        on_delete=django.db.models.deletion.CASCADE, to=settings.AUTH_USER_MODEL
                    ),
                ),
            ],
        ),
        migrations.AddConstraint(
            model_name="announcementacknowledgement",
            constraint=models.UniqueConstraint(
                fields=("announcement", "member"), name="unique_announcement_acknowledgement"
            ),
        ),
        migrations.CreateModel(
            name="GroupTask",
            fields=[
                (
                    "id",
                    models.UUIDField(
                        default=__import__("uuid").uuid4, editable=False, primary_key=True, serialize=False
                    ),
                ),
                ("created_at", models.DateTimeField(auto_now_add=True)),
                ("updated_at", models.DateTimeField(auto_now=True)),
                ("title", models.CharField(max_length=200)),
                ("description", models.CharField(blank=True, max_length=8000)),
                (
                    "priority",
                    models.CharField(
                        choices=[
                            ("low", "Low"),
                            ("normal", "Normal"),
                            ("high", "High"),
                            ("urgent", "Urgent"),
                        ],
                        default="normal",
                        max_length=16,
                    ),
                ),
                (
                    "status",
                    models.CharField(
                        choices=[
                            ("pending", "Pending"),
                            ("accepted", "Accepted"),
                            ("in_progress", "In progress"),
                            ("completed", "Completed"),
                            ("cancelled", "Cancelled"),
                            ("overdue", "Overdue"),
                        ],
                        default="pending",
                        max_length=16,
                    ),
                ),
                ("start_at", models.DateTimeField(blank=True, null=True)),
                ("due_at", models.DateTimeField(blank=True, null=True)),
                ("attachment", models.FileField(blank=True, upload_to="group-task-files/")),
                (
                    "creator",
                    models.ForeignKey(
                        on_delete=django.db.models.deletion.CASCADE, to=settings.AUTH_USER_MODEL
                    ),
                ),
                (
                    "group",
                    models.ForeignKey(
                        on_delete=django.db.models.deletion.CASCADE, related_name="tasks", to="groups.group"
                    ),
                ),
            ],
            options={"ordering": ["-created_at"]},
        ),
        migrations.CreateModel(
            name="GroupTaskAssignment",
            fields=[
                (
                    "id",
                    models.UUIDField(
                        default=__import__("uuid").uuid4, editable=False, primary_key=True, serialize=False
                    ),
                ),
                ("created_at", models.DateTimeField(auto_now_add=True)),
                ("updated_at", models.DateTimeField(auto_now=True)),
                (
                    "status",
                    models.CharField(
                        choices=[
                            ("pending", "Pending"),
                            ("accepted", "Accepted"),
                            ("in_progress", "In progress"),
                            ("completed", "Completed"),
                            ("cancelled", "Cancelled"),
                            ("overdue", "Overdue"),
                        ],
                        default="pending",
                        max_length=16,
                    ),
                ),
                (
                    "member",
                    models.ForeignKey(
                        on_delete=django.db.models.deletion.CASCADE, to=settings.AUTH_USER_MODEL
                    ),
                ),
                (
                    "task",
                    models.ForeignKey(
                        on_delete=django.db.models.deletion.CASCADE,
                        related_name="assignments",
                        to="groups.grouptask",
                    ),
                ),
            ],
        ),
        migrations.AddConstraint(
            model_name="grouptaskassignment",
            constraint=models.UniqueConstraint(
                fields=("task", "member"), name="unique_group_task_assignment"
            ),
        ),
        migrations.CreateModel(
            name="GroupTaskUpdate",
            fields=[
                (
                    "id",
                    models.UUIDField(
                        default=__import__("uuid").uuid4, editable=False, primary_key=True, serialize=False
                    ),
                ),
                ("created_at", models.DateTimeField(auto_now_add=True)),
                ("updated_at", models.DateTimeField(auto_now=True)),
                ("body", models.CharField(max_length=4000)),
                (
                    "author",
                    models.ForeignKey(
                        on_delete=django.db.models.deletion.CASCADE, to=settings.AUTH_USER_MODEL
                    ),
                ),
                (
                    "task",
                    models.ForeignKey(
                        on_delete=django.db.models.deletion.CASCADE,
                        related_name="updates",
                        to="groups.grouptask",
                    ),
                ),
            ],
        ),
        migrations.CreateModel(
            name="GroupPoll",
            fields=[
                (
                    "id",
                    models.UUIDField(
                        default=__import__("uuid").uuid4, editable=False, primary_key=True, serialize=False
                    ),
                ),
                ("created_at", models.DateTimeField(auto_now_add=True)),
                ("updated_at", models.DateTimeField(auto_now=True)),
                ("question", models.CharField(max_length=300)),
                ("description", models.CharField(blank=True, max_length=2000)),
                (
                    "mode",
                    models.CharField(
                        choices=[("single", "Single choice"), ("multiple", "Multiple choice")],
                        default="single",
                        max_length=16,
                    ),
                ),
                ("anonymous", models.BooleanField(default=False)),
                ("ends_at", models.DateTimeField(blank=True, null=True)),
                ("is_closed", models.BooleanField(default=False)),
                (
                    "creator",
                    models.ForeignKey(
                        on_delete=django.db.models.deletion.CASCADE, to=settings.AUTH_USER_MODEL
                    ),
                ),
                (
                    "group",
                    models.ForeignKey(
                        on_delete=django.db.models.deletion.CASCADE, related_name="polls", to="groups.group"
                    ),
                ),
            ],
            options={"ordering": ["-created_at"]},
        ),
        migrations.CreateModel(
            name="GroupPollOption",
            fields=[
                (
                    "id",
                    models.UUIDField(
                        default=__import__("uuid").uuid4, editable=False, primary_key=True, serialize=False
                    ),
                ),
                ("created_at", models.DateTimeField(auto_now_add=True)),
                ("updated_at", models.DateTimeField(auto_now=True)),
                ("label", models.CharField(max_length=200)),
                ("description", models.CharField(blank=True, max_length=1000)),
                ("position", models.PositiveSmallIntegerField(default=0)),
                (
                    "poll",
                    models.ForeignKey(
                        on_delete=django.db.models.deletion.CASCADE,
                        related_name="options",
                        to="groups.grouppoll",
                    ),
                ),
            ],
            options={"ordering": ["position", "created_at"]},
        ),
        migrations.AddConstraint(
            model_name="grouppolloption",
            constraint=models.UniqueConstraint(
                fields=("poll", "position"), name="unique_group_poll_position"
            ),
        ),
        migrations.CreateModel(
            name="GroupPollVote",
            fields=[
                (
                    "id",
                    models.UUIDField(
                        default=__import__("uuid").uuid4, editable=False, primary_key=True, serialize=False
                    ),
                ),
                ("created_at", models.DateTimeField(auto_now_add=True)),
                ("updated_at", models.DateTimeField(auto_now=True)),
                (
                    "option",
                    models.ForeignKey(
                        on_delete=django.db.models.deletion.CASCADE,
                        related_name="votes",
                        to="groups.grouppolloption",
                    ),
                ),
                (
                    "poll",
                    models.ForeignKey(
                        on_delete=django.db.models.deletion.CASCADE,
                        related_name="votes",
                        to="groups.grouppoll",
                    ),
                ),
                (
                    "voter",
                    models.ForeignKey(
                        on_delete=django.db.models.deletion.CASCADE, to=settings.AUTH_USER_MODEL
                    ),
                ),
            ],
        ),
        migrations.AddConstraint(
            model_name="grouppollvote",
            constraint=models.UniqueConstraint(
                fields=("poll", "option", "voter"), name="unique_group_poll_vote"
            ),
        ),
        migrations.CreateModel(
            name="GroupEvent",
            fields=[
                (
                    "id",
                    models.UUIDField(
                        default=__import__("uuid").uuid4, editable=False, primary_key=True, serialize=False
                    ),
                ),
                ("created_at", models.DateTimeField(auto_now_add=True)),
                ("updated_at", models.DateTimeField(auto_now=True)),
                ("title", models.CharField(max_length=200)),
                ("description", models.CharField(blank=True, max_length=8000)),
                ("start_at", models.DateTimeField()),
                ("end_at", models.DateTimeField(blank=True, null=True)),
                ("location", models.CharField(blank=True, max_length=500)),
                ("meeting_link", models.URLField(blank=True)),
                ("cover", models.ImageField(blank=True, upload_to="group-event-covers/")),
                ("attachment", models.FileField(blank=True, upload_to="group-event-files/")),
                ("reminder_minutes", models.PositiveIntegerField(default=30)),
                ("attendance_enabled", models.BooleanField(default=True)),
                ("is_cancelled", models.BooleanField(default=False)),
                (
                    "group",
                    models.ForeignKey(
                        on_delete=django.db.models.deletion.CASCADE, related_name="events", to="groups.group"
                    ),
                ),
                (
                    "organizer",
                    models.ForeignKey(
                        on_delete=django.db.models.deletion.CASCADE, to=settings.AUTH_USER_MODEL
                    ),
                ),
            ],
            options={"ordering": ["start_at"]},
        ),
        migrations.CreateModel(
            name="GroupEventAttendance",
            fields=[
                (
                    "id",
                    models.UUIDField(
                        default=__import__("uuid").uuid4, editable=False, primary_key=True, serialize=False
                    ),
                ),
                ("created_at", models.DateTimeField(auto_now_add=True)),
                ("updated_at", models.DateTimeField(auto_now=True)),
                (
                    "status",
                    models.CharField(
                        choices=[("going", "Going"), ("not_going", "Not going"), ("maybe", "Maybe")],
                        max_length=16,
                    ),
                ),
                (
                    "event",
                    models.ForeignKey(
                        on_delete=django.db.models.deletion.CASCADE,
                        related_name="attendance",
                        to="groups.groupevent",
                    ),
                ),
                (
                    "member",
                    models.ForeignKey(
                        on_delete=django.db.models.deletion.CASCADE, to=settings.AUTH_USER_MODEL
                    ),
                ),
            ],
        ),
        migrations.AddConstraint(
            model_name="groupeventattendance",
            constraint=models.UniqueConstraint(
                fields=("event", "member"), name="unique_group_event_attendance"
            ),
        ),
        migrations.CreateModel(
            name="GroupLibraryFolder",
            fields=[
                (
                    "id",
                    models.UUIDField(
                        default=__import__("uuid").uuid4, editable=False, primary_key=True, serialize=False
                    ),
                ),
                ("created_at", models.DateTimeField(auto_now_add=True)),
                ("updated_at", models.DateTimeField(auto_now=True)),
                ("name", models.CharField(max_length=200)),
                (
                    "creator",
                    models.ForeignKey(
                        on_delete=django.db.models.deletion.CASCADE, to=settings.AUTH_USER_MODEL
                    ),
                ),
                (
                    "group",
                    models.ForeignKey(
                        on_delete=django.db.models.deletion.CASCADE,
                        related_name="library_folders",
                        to="groups.group",
                    ),
                ),
                (
                    "parent",
                    models.ForeignKey(
                        blank=True,
                        null=True,
                        on_delete=django.db.models.deletion.CASCADE,
                        related_name="children",
                        to="groups.grouplibraryfolder",
                    ),
                ),
            ],
            options={"ordering": ["name"]},
        ),
        migrations.AddConstraint(
            model_name="grouplibraryfolder",
            constraint=models.UniqueConstraint(
                fields=("group", "parent", "name"), name="unique_group_library_folder"
            ),
        ),
        migrations.CreateModel(
            name="GroupLibraryFile",
            fields=[
                (
                    "id",
                    models.UUIDField(
                        default=__import__("uuid").uuid4, editable=False, primary_key=True, serialize=False
                    ),
                ),
                ("created_at", models.DateTimeField(auto_now_add=True)),
                ("updated_at", models.DateTimeField(auto_now=True)),
                ("title", models.CharField(max_length=200)),
                ("description", models.CharField(blank=True, max_length=2000)),
                ("file", models.FileField(blank=True, upload_to="group-library/")),
                ("external_link", models.URLField(blank=True)),
                ("is_pinned", models.BooleanField(default=False)),
                ("is_deleted", models.BooleanField(default=False)),
                (
                    "folder",
                    models.ForeignKey(
                        blank=True,
                        null=True,
                        on_delete=django.db.models.deletion.CASCADE,
                        related_name="files",
                        to="groups.grouplibraryfolder",
                    ),
                ),
                (
                    "group",
                    models.ForeignKey(
                        on_delete=django.db.models.deletion.CASCADE,
                        related_name="library_files",
                        to="groups.group",
                    ),
                ),
                (
                    "uploader",
                    models.ForeignKey(
                        on_delete=django.db.models.deletion.CASCADE, to=settings.AUTH_USER_MODEL
                    ),
                ),
            ],
            options={"ordering": ["-is_pinned", "-created_at"]},
        ),
        migrations.AddIndex(
            model_name="groupannouncement",
            index=models.Index(
                fields=["group", "is_deleted", "expires_at"], name="group_announce_active_idx"
            ),
        ),
        migrations.AddIndex(
            model_name="grouptask",
            index=models.Index(fields=["group", "status", "due_at"], name="group_task_status_idx"),
        ),
        migrations.AddIndex(
            model_name="grouppoll",
            index=models.Index(fields=["group", "is_closed", "ends_at"], name="group_poll_active_idx"),
        ),
        migrations.AddIndex(
            model_name="grouppollvote",
            index=models.Index(fields=["poll", "option"], name="group_poll_option_idx"),
        ),
        migrations.AddIndex(
            model_name="groupevent",
            index=models.Index(fields=["group", "start_at", "is_cancelled"], name="group_event_start_idx"),
        ),
        migrations.AddIndex(
            model_name="grouplibraryfile",
            index=models.Index(fields=["group", "is_deleted", "is_pinned"], name="group_library_active_idx"),
        ),
    ]
