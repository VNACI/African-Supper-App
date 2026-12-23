from django.conf import settings
from django.db import models

from apps.core.models import BaseModel
from apps.groups.template_registry import GROUP_TYPE_CHOICES


class Group(BaseModel):
    owner = models.ForeignKey(settings.AUTH_USER_MODEL, on_delete=models.CASCADE)
    name = models.CharField(max_length=100)
    description = models.CharField(max_length=500, blank=True)
    admins_only_posting = models.BooleanField(default=False)
    avatar = models.ImageField(upload_to="group-avatars/", blank=True)
    cover = models.ImageField(upload_to="group-covers/", blank=True)
    group_type = models.CharField(
        max_length=32,
        choices=GROUP_TYPE_CHOICES,
        default="general",
    )
    visibility = models.CharField(
        max_length=16,
        choices=[("private", "Private"), ("public", "Public"), ("invite_only", "Invite only")],
        default="private",
    )
    rules = models.CharField(max_length=2000, blank=True)
    enabled_sections = models.JSONField(default=list, blank=True)
    ai_assistant_enabled = models.BooleanField(default=False)
    invite_token = models.UUIDField(unique=True, null=True, editable=False)
    invite_expires_at = models.DateTimeField(null=True, editable=False)


class Membership(BaseModel):
    group = models.ForeignKey(Group, on_delete=models.CASCADE, related_name="memberships")
    user = models.ForeignKey(settings.AUTH_USER_MODEL, on_delete=models.CASCADE)
    accepted = models.BooleanField(default=False)
    is_admin = models.BooleanField(default=False)
    muted = models.BooleanField(default=False)

    class Meta:
        constraints = [models.UniqueConstraint(fields=["group", "user"], name="unique_group_member")]


class GroupMessage(BaseModel):
    group = models.ForeignKey(Group, on_delete=models.CASCADE, related_name="messages")
    author = models.ForeignKey(settings.AUTH_USER_MODEL, on_delete=models.CASCADE)
    body = models.CharField(max_length=4000, blank=True)
    voice_file = models.FileField(upload_to="group-voice/", blank=True)
    duration_seconds = models.PositiveSmallIntegerField(null=True)
    voice_content_type = models.CharField(max_length=100, default="audio/wav")
    is_forwarded = models.BooleanField(default=False)
    client_id = models.UUIDField(null=True, editable=False)
    birthday_for = models.ForeignKey(
        settings.AUTH_USER_MODEL, on_delete=models.SET_NULL, related_name="+", null=True, editable=False
    )

    class Meta:
        constraints = [
            models.UniqueConstraint(
                fields=["group", "author", "client_id"], name="unique_group_message_client_id"
            ),
        ]


class GroupAnnouncement(BaseModel):
    group = models.ForeignKey(Group, on_delete=models.CASCADE, related_name="announcements")
    author = models.ForeignKey(settings.AUTH_USER_MODEL, on_delete=models.CASCADE)
    title = models.CharField(max_length=160)
    body = models.CharField(max_length=8000, blank=True)
    image = models.ImageField(upload_to="group-announcements/", blank=True)
    document = models.FileField(upload_to="group-announcements/", blank=True)
    link = models.URLField(blank=True)
    pinned = models.BooleanField(default=False)
    expires_at = models.DateTimeField(null=True, blank=True)
    comments_enabled = models.BooleanField(default=True)
    is_deleted = models.BooleanField(default=False)

    class Meta:
        ordering = ["-pinned", "-created_at"]
        indexes = [
            models.Index(fields=["group", "is_deleted", "expires_at"], name="group_announce_active_idx")
        ]


class AnnouncementAcknowledgement(BaseModel):
    announcement = models.ForeignKey(
        GroupAnnouncement, on_delete=models.CASCADE, related_name="acknowledgements"
    )
    member = models.ForeignKey(settings.AUTH_USER_MODEL, on_delete=models.CASCADE)

    class Meta:
        constraints = [
            models.UniqueConstraint(
                fields=["announcement", "member"], name="unique_announcement_acknowledgement"
            )
        ]


class GroupTask(BaseModel):
    class Priority(models.TextChoices):
        LOW = "low", "Low"
        NORMAL = "normal", "Normal"
        HIGH = "high", "High"
        URGENT = "urgent", "Urgent"

    class Status(models.TextChoices):
        PENDING = "pending", "Pending"
        ACCEPTED = "accepted", "Accepted"
        IN_PROGRESS = "in_progress", "In progress"
        COMPLETED = "completed", "Completed"
        CANCELLED = "cancelled", "Cancelled"
        OVERDUE = "overdue", "Overdue"

    group = models.ForeignKey(Group, on_delete=models.CASCADE, related_name="tasks")
    creator = models.ForeignKey(settings.AUTH_USER_MODEL, on_delete=models.CASCADE)
    title = models.CharField(max_length=200)
    description = models.CharField(max_length=8000, blank=True)
    priority = models.CharField(max_length=16, choices=Priority.choices, default=Priority.NORMAL)
    status = models.CharField(max_length=16, choices=Status.choices, default=Status.PENDING)
    start_at = models.DateTimeField(null=True, blank=True)
    due_at = models.DateTimeField(null=True, blank=True)
    attachment = models.FileField(upload_to="group-task-files/", blank=True)

    class Meta:
        ordering = ["-created_at"]
        indexes = [
            models.Index(fields=["group", "status", "due_at"], name="group_task_status_idx"),
        ]


class GroupTaskAssignment(BaseModel):
    task = models.ForeignKey(GroupTask, on_delete=models.CASCADE, related_name="assignments")
    member = models.ForeignKey(settings.AUTH_USER_MODEL, on_delete=models.CASCADE)
    status = models.CharField(
        max_length=16,
        choices=GroupTask.Status.choices,
        default=GroupTask.Status.PENDING,
    )

    class Meta:
        constraints = [
            models.UniqueConstraint(fields=["task", "member"], name="unique_group_task_assignment")
        ]


class GroupTaskUpdate(BaseModel):
    task = models.ForeignKey(GroupTask, on_delete=models.CASCADE, related_name="updates")
    author = models.ForeignKey(settings.AUTH_USER_MODEL, on_delete=models.CASCADE)
    body = models.CharField(max_length=4000)


class GroupPoll(BaseModel):
    class Mode(models.TextChoices):
        SINGLE = "single", "Single choice"
        MULTIPLE = "multiple", "Multiple choice"

    group = models.ForeignKey(Group, on_delete=models.CASCADE, related_name="polls")
    creator = models.ForeignKey(settings.AUTH_USER_MODEL, on_delete=models.CASCADE)
    question = models.CharField(max_length=300)
    description = models.CharField(max_length=2000, blank=True)
    mode = models.CharField(max_length=16, choices=Mode.choices, default=Mode.SINGLE)
    anonymous = models.BooleanField(default=False)
    ends_at = models.DateTimeField(null=True, blank=True)
    is_closed = models.BooleanField(default=False)

    class Meta:
        ordering = ["-created_at"]
        indexes = [models.Index(fields=["group", "is_closed", "ends_at"], name="group_poll_active_idx")]


class GroupPollOption(BaseModel):
    poll = models.ForeignKey(GroupPoll, on_delete=models.CASCADE, related_name="options")
    label = models.CharField(max_length=200)
    description = models.CharField(max_length=1000, blank=True)
    position = models.PositiveSmallIntegerField(default=0)

    class Meta:
        ordering = ["position", "created_at"]
        constraints = [
            models.UniqueConstraint(fields=["poll", "position"], name="unique_group_poll_position")
        ]


class GroupPollVote(BaseModel):
    poll = models.ForeignKey(GroupPoll, on_delete=models.CASCADE, related_name="votes")
    option = models.ForeignKey(GroupPollOption, on_delete=models.CASCADE, related_name="votes")
    voter = models.ForeignKey(settings.AUTH_USER_MODEL, on_delete=models.CASCADE)

    class Meta:
        constraints = [
            models.UniqueConstraint(fields=["poll", "option", "voter"], name="unique_group_poll_vote")
        ]
        indexes = [models.Index(fields=["poll", "option"], name="group_poll_option_idx")]


class GroupEvent(BaseModel):
    group = models.ForeignKey(Group, on_delete=models.CASCADE, related_name="events")
    organizer = models.ForeignKey(settings.AUTH_USER_MODEL, on_delete=models.CASCADE)
    title = models.CharField(max_length=200)
    description = models.CharField(max_length=8000, blank=True)
    start_at = models.DateTimeField()
    end_at = models.DateTimeField(null=True, blank=True)
    location = models.CharField(max_length=500, blank=True)
    meeting_link = models.URLField(blank=True)
    cover = models.ImageField(upload_to="group-event-covers/", blank=True)
    attachment = models.FileField(upload_to="group-event-files/", blank=True)
    reminder_minutes = models.PositiveIntegerField(default=30)
    attendance_enabled = models.BooleanField(default=True)
    is_cancelled = models.BooleanField(default=False)

    class Meta:
        ordering = ["start_at"]
        indexes = [models.Index(fields=["group", "start_at", "is_cancelled"], name="group_event_start_idx")]


class GroupEventAttendance(BaseModel):
    class Status(models.TextChoices):
        GOING = "going", "Going"
        NOT_GOING = "not_going", "Not going"
        MAYBE = "maybe", "Maybe"

    event = models.ForeignKey(GroupEvent, on_delete=models.CASCADE, related_name="attendance")
    member = models.ForeignKey(settings.AUTH_USER_MODEL, on_delete=models.CASCADE)
    status = models.CharField(max_length=16, choices=Status.choices)

    class Meta:
        constraints = [
            models.UniqueConstraint(fields=["event", "member"], name="unique_group_event_attendance")
        ]


class GroupLibraryFolder(BaseModel):
    group = models.ForeignKey(Group, on_delete=models.CASCADE, related_name="library_folders")
    creator = models.ForeignKey(settings.AUTH_USER_MODEL, on_delete=models.CASCADE)
    name = models.CharField(max_length=200)
    parent = models.ForeignKey(
        "self", on_delete=models.CASCADE, null=True, blank=True, related_name="children"
    )

    class Meta:
        ordering = ["name"]
        constraints = [
            models.UniqueConstraint(fields=["group", "parent", "name"], name="unique_group_library_folder")
        ]


class GroupLibraryFile(BaseModel):
    group = models.ForeignKey(Group, on_delete=models.CASCADE, related_name="library_files")
    uploader = models.ForeignKey(settings.AUTH_USER_MODEL, on_delete=models.CASCADE)
    folder = models.ForeignKey(
        GroupLibraryFolder, on_delete=models.CASCADE, null=True, blank=True, related_name="files"
    )
    title = models.CharField(max_length=200)
    description = models.CharField(max_length=2000, blank=True)
    file = models.FileField(upload_to="group-library/", blank=True)
    external_link = models.URLField(blank=True)
    is_pinned = models.BooleanField(default=False)
    is_deleted = models.BooleanField(default=False)

    class Meta:
        ordering = ["-is_pinned", "-created_at"]
        indexes = [models.Index(fields=["group", "is_deleted", "is_pinned"], name="group_library_active_idx")]


class GroupIntroduction(BaseModel):
    """A member-authored introduction visible only inside its group."""

    group = models.ForeignKey(Group, on_delete=models.CASCADE, related_name="introductions")
    user = models.ForeignKey(settings.AUTH_USER_MODEL, on_delete=models.CASCADE)
    headline = models.CharField(max_length=100, blank=True)
    introduction = models.CharField(max_length=1000)
    interests = models.CharField(max_length=500, blank=True)

    class Meta:
        constraints = [
            models.UniqueConstraint(fields=["group", "user"], name="unique_group_member_introduction")
        ]


class GroupVoiceRoom(BaseModel):
    class Status(models.TextChoices):
        ACTIVE = "active", "Active"
        ENDED = "ended", "Ended"

    group = models.ForeignKey(Group, on_delete=models.CASCADE, related_name="voice_rooms")
    creator = models.ForeignKey(settings.AUTH_USER_MODEL, on_delete=models.CASCADE)
    title = models.CharField(max_length=160)
    status = models.CharField(max_length=12, choices=Status.choices, default=Status.ACTIVE)
    max_participants = models.PositiveSmallIntegerField(default=4)
    started_at = models.DateTimeField()
    ended_at = models.DateTimeField(null=True, blank=True)

    class Meta:
        ordering = ["-started_at"]
        indexes = [models.Index(fields=["group", "status"], name="group_voice_room_active_idx")]


class GroupVoiceParticipant(BaseModel):
    room = models.ForeignKey(GroupVoiceRoom, on_delete=models.CASCADE, related_name="participants")
    user = models.ForeignKey(settings.AUTH_USER_MODEL, on_delete=models.CASCADE)
    joined_at = models.DateTimeField()
    left_at = models.DateTimeField(null=True, blank=True)
    is_muted = models.BooleanField(default=False)

    class Meta:
        constraints = [
            models.UniqueConstraint(fields=["room", "user"], name="unique_group_voice_participant")
        ]
        indexes = [models.Index(fields=["room", "left_at"], name="grp_voice_part_live_idx")]


class GroupSpecialistRecord(BaseModel):
    """Private structured workspace record for template-specific group workflows."""

    class Kind(models.TextChoices):
        OSUSU_CYCLE = "osusu_cycle", "Osusu savings cycle"
        OSUSU_CONTRIBUTION = "osusu_contribution", "Osusu contribution"
        ACADEMIC_RESEARCH = "academic_research", "Research project"
        ACADEMIC_SUBMISSION = "academic_submission", "Research submission"
        ASSOCIATION_APPLICATION = "association_application", "Committee application"
        ASSOCIATION_ELECTION = "association_election", "Association election"
        ASSOCIATION_CANDIDATE = "association_candidate", "Election candidate"
        ASSOCIATION_RESOLUTION = "association_resolution", "Association resolution"
        SPORTS_FIXTURE = "sports_fixture", "Sports fixture"
        SPORTS_TRAINING = "sports_training", "Training session"
        SPORTS_PLAYER_STATUS = "sports_player_status", "Player availability"
        COMMUNITY_FUNDRAISER = "community_fundraiser", "Community fundraiser"
        PROJECT_MILESTONE = "project_milestone", "Project milestone"
        EVENT_BUDGET_ITEM = "event_budget_item", "Event budget item"
        RELIGIOUS_PRAYER_REQUEST = "religious_prayer_request", "Prayer request"
        BUSINESS_SALES_TARGET = "business_sales_target", "Business sales target"
        FAMILY_RESPONSIBILITY = "family_responsibility", "Family responsibility"
        COMMUNITY_VOLUNTEER = "community_volunteer", "Volunteer registration"
        PROJECT_DELIVERABLE = "project_deliverable", "Project deliverable"
        EVENT_VENUE_OPTION = "event_venue_option", "Event venue option"
        EVENT_RESPONSIBILITY = "event_responsibility", "Event responsibility"

    group = models.ForeignKey(Group, on_delete=models.CASCADE, related_name="specialist_records")
    kind = models.CharField(max_length=40, choices=Kind.choices)
    title = models.CharField(max_length=200)
    body = models.CharField(max_length=4000, blank=True)
    status = models.CharField(max_length=24, default="open")
    amount = models.DecimalField(max_digits=14, decimal_places=2, null=True, blank=True)
    currency = models.CharField(max_length=8, blank=True)
    starts_at = models.DateTimeField(null=True, blank=True)
    ends_at = models.DateTimeField(null=True, blank=True)
    due_at = models.DateTimeField(null=True, blank=True)
    metadata = models.JSONField(default=dict, blank=True)
    created_by = models.ForeignKey(
        settings.AUTH_USER_MODEL, on_delete=models.CASCADE, related_name="group_specialist_created"
    )
    member = models.ForeignKey(
        settings.AUTH_USER_MODEL,
        on_delete=models.SET_NULL,
        null=True,
        blank=True,
        related_name="group_specialist_member",
    )
    reviewed_by = models.ForeignKey(
        settings.AUTH_USER_MODEL,
        on_delete=models.SET_NULL,
        null=True,
        blank=True,
        related_name="group_specialist_reviewed",
    )
    reviewed_at = models.DateTimeField(null=True, blank=True)

    class Meta:
        ordering = ["-created_at"]
        indexes = [
            models.Index(fields=["group", "kind", "status"], name="grp_specialist_kind_idx"),
            models.Index(fields=["group", "due_at"], name="grp_specialist_due_idx"),
        ]


class GroupSpecialistVote(BaseModel):
    """One ballot per eligible group member per election; choice stays private."""

    record = models.ForeignKey(GroupSpecialistRecord, on_delete=models.CASCADE, related_name="ballots")
    voter = models.ForeignKey(settings.AUTH_USER_MODEL, on_delete=models.CASCADE)
    choice = models.CharField(max_length=200)

    class Meta:
        constraints = [
            models.UniqueConstraint(fields=["record", "voter"], name="unique_specialist_election_ballot")
        ]


class GroupSpecialistAttendance(BaseModel):
    """Member attendance for a sports fixture or training session."""

    class Status(models.TextChoices):
        PRESENT = "present", "Present"
        ABSENT = "absent", "Absent"
        LATE = "late", "Late"
        EXCUSED = "excused", "Excused"

    record = models.ForeignKey(GroupSpecialistRecord, on_delete=models.CASCADE, related_name="attendance")
    member = models.ForeignKey(settings.AUTH_USER_MODEL, on_delete=models.CASCADE)
    status = models.CharField(max_length=12, choices=Status.choices)
    note = models.CharField(max_length=300, blank=True)

    class Meta:
        constraints = [
            models.UniqueConstraint(fields=["record", "member"], name="unique_specialist_attendance")
        ]
        indexes = [models.Index(fields=["record", "status"], name="grp_specialist_att_idx")]
