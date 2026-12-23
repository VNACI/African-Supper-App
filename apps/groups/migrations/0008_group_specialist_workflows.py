import uuid

from django.conf import settings
from django.db import migrations, models
import django.db.models.deletion


class Migration(migrations.Migration):
    dependencies = [
        ("groups", "0007_group_advanced_communication"),
        migrations.swappable_dependency(settings.AUTH_USER_MODEL),
    ]

    operations = [
        migrations.CreateModel(
            name="GroupSpecialistRecord",
            fields=[
                ("id", models.UUIDField(primary_key=True, default=uuid.uuid4, editable=False, serialize=False)),
                ("created_at", models.DateTimeField(auto_now_add=True)),
                ("updated_at", models.DateTimeField(auto_now=True)),
                ("kind", models.CharField(max_length=40, choices=[
                    ("osusu_cycle", "Osusu savings cycle"), ("osusu_contribution", "Osusu contribution"),
                    ("academic_research", "Research project"), ("academic_submission", "Research submission"),
                    ("association_application", "Committee application"), ("association_election", "Association election"),
                    ("association_candidate", "Election candidate"), ("association_resolution", "Association resolution"),
                    ("sports_fixture", "Sports fixture"), ("sports_training", "Training session"),
                    ("sports_player_status", "Player availability"), ("community_fundraiser", "Community fundraiser"),
                    ("project_milestone", "Project milestone"), ("event_budget_item", "Event budget item"),
                    ("religious_prayer_request", "Prayer request"), ("business_sales_target", "Business sales target"),
                    ("family_responsibility", "Family responsibility"), ("community_volunteer", "Volunteer registration"),
                    ("project_deliverable", "Project deliverable"), ("event_venue_option", "Event venue option"),
                    ("event_responsibility", "Event responsibility"),
                ])),
                ("title", models.CharField(max_length=200)),
                ("body", models.CharField(blank=True, max_length=4000)),
                ("status", models.CharField(default="open", max_length=24)),
                ("amount", models.DecimalField(max_digits=14, decimal_places=2, null=True, blank=True)),
                ("currency", models.CharField(blank=True, max_length=8)),
                ("starts_at", models.DateTimeField(null=True, blank=True)),
                ("ends_at", models.DateTimeField(null=True, blank=True)),
                ("due_at", models.DateTimeField(null=True, blank=True)),
                ("metadata", models.JSONField(default=dict, blank=True)),
                ("reviewed_at", models.DateTimeField(null=True, blank=True)),
                ("created_by", models.ForeignKey(to=settings.AUTH_USER_MODEL, on_delete=django.db.models.deletion.CASCADE, related_name="group_specialist_created")),
                ("group", models.ForeignKey(to="groups.group", on_delete=django.db.models.deletion.CASCADE, related_name="specialist_records")),
                ("member", models.ForeignKey(to=settings.AUTH_USER_MODEL, on_delete=django.db.models.deletion.SET_NULL, null=True, blank=True, related_name="group_specialist_member")),
                ("reviewed_by", models.ForeignKey(to=settings.AUTH_USER_MODEL, on_delete=django.db.models.deletion.SET_NULL, null=True, blank=True, related_name="group_specialist_reviewed")),
            ],
            options={"ordering": ["-created_at"]},
        ),
        migrations.AddIndex(
            model_name="groupspecialistrecord",
            index=models.Index(fields=["group", "kind", "status"], name="grp_specialist_kind_idx"),
        ),
        migrations.AddIndex(
            model_name="groupspecialistrecord",
            index=models.Index(fields=["group", "due_at"], name="grp_specialist_due_idx"),
        ),
        migrations.CreateModel(
            name="GroupSpecialistVote",
            fields=[
                ("id", models.UUIDField(primary_key=True, default=uuid.uuid4, editable=False, serialize=False)),
                ("created_at", models.DateTimeField(auto_now_add=True)),
                ("updated_at", models.DateTimeField(auto_now=True)),
                ("choice", models.CharField(max_length=200)),
                ("record", models.ForeignKey(to="groups.groupspecialistrecord", on_delete=django.db.models.deletion.CASCADE, related_name="ballots")),
                ("voter", models.ForeignKey(to=settings.AUTH_USER_MODEL, on_delete=django.db.models.deletion.CASCADE)),
            ],
        ),
        migrations.AddConstraint(
            model_name="groupspecialistvote",
            constraint=models.UniqueConstraint(fields=("record", "voter"), name="unique_specialist_election_ballot"),
        ),

        migrations.CreateModel(
            name="GroupSpecialistAttendance",
            fields=[
                ("id", models.UUIDField(primary_key=True, default=uuid.uuid4, editable=False, serialize=False)),
                ("created_at", models.DateTimeField(auto_now_add=True)),
                ("updated_at", models.DateTimeField(auto_now=True)),
                ("status", models.CharField(max_length=12, choices=[
                    ("present", "Present"), ("absent", "Absent"),
                    ("late", "Late"), ("excused", "Excused"),
                ])),
                ("note", models.CharField(blank=True, max_length=300)),
                ("member", models.ForeignKey(to=settings.AUTH_USER_MODEL, on_delete=django.db.models.deletion.CASCADE)),
                ("record", models.ForeignKey(to="groups.groupspecialistrecord", on_delete=django.db.models.deletion.CASCADE, related_name="attendance")),
            ],
        ),
        migrations.AddConstraint(
            model_name="groupspecialistattendance",
            constraint=models.UniqueConstraint(fields=("record", "member"), name="unique_specialist_attendance"),
        ),
        migrations.AddIndex(
            model_name="groupspecialistattendance",
            index=models.Index(fields=["record", "status"], name="grp_specialist_att_idx"),
        ),
    ]
