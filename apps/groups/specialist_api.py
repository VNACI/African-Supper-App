"""Template-specific group workflows with membership-scoped access and audit trails."""

from decimal import Decimal, InvalidOperation

from django.db import IntegrityError, transaction
from django.db.models import Count, Q
from django.shortcuts import get_object_or_404
from django.utils import timezone
from rest_framework import serializers
from rest_framework.decorators import action
from rest_framework.exceptions import PermissionDenied, ValidationError
from rest_framework.response import Response

from .models import (
    GroupSpecialistAttendance,
    GroupSpecialistRecord,
    GroupSpecialistVote,
)

WORKFLOWS = {
    "osusu_cycle": ("osusu", "savings_schedules", True),
    "osusu_contribution": ("osusu", "contributions", False),
    "academic_research": ("academic", "research", False),
    "academic_submission": ("academic", "research", False),
    "association_application": ("association", "applications", False),
    "association_election": ("association", "elections", True),
    "association_candidate": ("association", "candidate_profiles", False),
    "association_resolution": ("association", "resolutions", True),
    "sports_fixture": ("sports", "fixtures", True),
    "sports_training": ("sports", "training", True),
    "sports_player_status": ("sports", "player_coordination", False),
    "community_fundraiser": ("community", "fundraising", True),
    "project_milestone": ("project", "milestones", True),
    "event_budget_item": ("events", "budget", True),
    "religious_prayer_request": ("religious", "prayer_requests", False),
    "business_sales_target": ("business", "sales_targets", True),
    "family_responsibility": ("family", "responsibilities", False),
    "community_volunteer": ("community", "volunteers", False),
    "project_deliverable": ("project", "deliverables", False),
    "event_venue_option": ("events", "venue_selection", False),
    "event_responsibility": ("events", "responsibilities", False),
}

MONEY_KINDS = {
    "osusu_cycle",
    "osusu_contribution",
    "community_fundraiser",
    "event_budget_item",
    "business_sales_target",
}
DEFAULT_STATUSES = {
    "osusu_cycle": "open",
    "osusu_contribution": "pending",
    "academic_research": "open",
    "academic_submission": "submitted",
    "association_application": "submitted",
    "association_election": "draft",
    "association_candidate": "nominated",
    "association_resolution": "proposed",
    "sports_fixture": "scheduled",
    "sports_training": "scheduled",
    "sports_player_status": "available",
    "community_fundraiser": "draft",
    "project_milestone": "not_started",
    "event_budget_item": "planned",
    "religious_prayer_request": "open",
    "business_sales_target": "planned",
    "family_responsibility": "open",
    "community_volunteer": "registered",
    "project_deliverable": "submitted",
    "event_venue_option": "proposed",
    "event_responsibility": "open",
}
DATE_KINDS = {"osusu_cycle", "academic_research", "association_election", "sports_fixture", "sports_training"}
ALLOWED_STATUSES = {
    "osusu_cycle": {"open", "closed", "completed"},
    "osusu_contribution": {"pending", "confirmed", "rejected"},
    "academic_research": {"open", "in_progress", "completed", "archived"},
    "academic_submission": {"submitted", "under_review", "accepted", "revision_requested", "rejected"},
    "association_application": {"submitted", "under_review", "approved", "rejected"},
    "association_election": {"draft", "open", "closed", "published"},
    "association_candidate": {"nominated", "approved", "withdrawn"},
    "association_resolution": {"proposed", "adopted", "rejected"},
    "sports_fixture": {"scheduled", "completed", "postponed", "cancelled"},
    "sports_training": {"scheduled", "completed", "cancelled"},
    "sports_player_status": {"available", "unavailable", "injured", "suspended"},
    "community_fundraiser": {"draft", "open", "paused", "completed", "cancelled"},
    "project_milestone": {"not_started", "in_progress", "blocked", "completed"},
    "event_budget_item": {"planned", "committed", "paid", "cancelled"},
    "religious_prayer_request": {"open", "answered", "closed"},
    "business_sales_target": {"planned", "in_progress", "achieved", "missed"},
    "family_responsibility": {"open", "claimed", "in_progress", "completed"},
    "community_volunteer": {"registered", "confirmed", "attended", "withdrawn"},
    "project_deliverable": {"submitted", "under_review", "accepted", "revision_requested"},
    "event_venue_option": {"proposed", "shortlisted", "selected", "rejected"},
    "event_responsibility": {"open", "assigned", "in_progress", "completed"},
}


class GroupSpecialistMixin:
    """API surface for specialist records; every lookup is scoped to the member's group."""

    def _specialist_feature(self, group, kind):
        config = WORKFLOWS.get(kind)
        if not config or group.group_type != config[0]:
            raise PermissionDenied("This workflow is not available in this group template.")
        self.require_template_feature(group, config[1])
        return config

    def _specialist_record_data(self, record, viewer, include_votes=False):
        data = {
            "id": str(record.id),
            "kind": record.kind,
            "title": record.title,
            "body": record.body,
            "status": record.status,
            "amount": str(record.amount) if record.amount is not None else None,
            "currency": record.currency,
            "starts_at": record.starts_at,
            "ends_at": record.ends_at,
            "due_at": record.due_at,
            "metadata": record.metadata,
            "created_at": record.created_at,
            "created_by": str(record.created_by_id),
            "member_id": str(record.member_id) if record.member_id else None,
            "reviewed_at": record.reviewed_at,
        }
        if record.kind == "association_election":
            data["candidate_count"] = record.group.specialist_records.filter(
                kind="association_candidate", metadata__election_id=str(record.id), status="approved"
            ).count()
            data["ballot_count"] = record.ballots.count()
            if record.status in {"closed", "published"}:
                counts = record.ballots.values("choice").order_by("choice").annotate(total=Count("id"))
                candidates = {
                    str(item.id): item.title
                    for item in record.group.specialist_records.filter(
                        kind="association_candidate", metadata__election_id=str(record.id), status="approved"
                    )
                }
                data["results"] = [
                    {
                        "candidate_id": row["choice"],
                        "candidate": candidates.get(row["choice"], "Withdrawn candidate"),
                        "votes": row["total"],
                    }
                    for row in counts
                ]
        return data

    @action(detail=True, methods=["get", "post"], url_path="specialist")
    @transaction.atomic
    def specialist(self, request, pk=None):
        group = self.get_object()
        if request.method == "GET":
            kind = request.query_params.get("kind", "")
            if kind:
                self._specialist_feature(group, kind)
                rows = group.specialist_records.filter(kind=kind)
            else:
                rows = group.specialist_records.all()
            # Financial history is private to its owner and group administrators.
            if group.group_type == "osusu" and not (
                group.owner_id == request.user.id or group.viewer_is_admin
            ):
                rows = rows.filter(Q(kind="osusu_cycle") | Q(member=request.user))
            return Response(
                {"results": [self._specialist_record_data(row, request.user) for row in rows[:100]]}
            )

        kind = serializers.ChoiceField(choices=GroupSpecialistRecord.Kind.choices).run_validation(
            request.data.get("kind")
        )
        _, feature, admin_only = self._specialist_feature(group, kind)
        if admin_only:
            self.require_admin(group)
        title = serializers.CharField(max_length=200).run_validation(request.data.get("title"))
        body = serializers.CharField(max_length=4000, allow_blank=True, required=False).run_validation(
            request.data.get("body", "")
        )
        status_value = serializers.ChoiceField(choices=sorted(ALLOWED_STATUSES[kind])).run_validation(
            request.data.get("status", DEFAULT_STATUSES[kind])
        )
        metadata = request.data.get("metadata", {})
        if not isinstance(metadata, dict) or len(metadata) > 30:
            raise ValidationError({"metadata": "Supply a JSON object with no more than 30 fields."})
        amount = None
        currency = ""
        if kind in MONEY_KINDS and request.data.get("amount") not in (None, ""):
            try:
                amount = Decimal(str(request.data["amount"]))
            except (InvalidOperation, TypeError, ValueError):
                raise ValidationError({"amount": "Enter a valid amount."}) from None
            if not amount.is_finite() or amount <= 0 or amount > Decimal("999999999999.99"):
                raise ValidationError({"amount": "Amount must be positive and within the supported limit."})
            currency = serializers.RegexField(regex=r"^[A-Z]{3}$").run_validation(
                request.data.get("currency", "SLE")
            )
        if kind in MONEY_KINDS and amount is None:
            raise ValidationError({"amount": "Enter an amount for this financial record."})
        member = request.user
        if kind == "osusu_contribution":
            cycle_id = serializers.UUIDField().run_validation(metadata.get("cycle_id"))
            cycle = (
                group.specialist_records.filter(pk=cycle_id, kind="osusu_cycle", status="open").first()
                if cycle_id
                else None
            )
            if cycle is None:
                raise ValidationError({"metadata": "Choose an open savings cycle in this group."})
            if amount is None or currency != cycle.currency:
                raise ValidationError({"currency": "Contribution currency must match the savings cycle."})
            status_value = "pending"
        if kind == "academic_submission":
            research_id = serializers.UUIDField().run_validation(metadata.get("research_id"))
            if not group.specialist_records.filter(pk=research_id, kind="academic_research").exists():
                raise ValidationError({"metadata": "Choose a research project in this group."})
            status_value = "submitted"
        if kind == "association_candidate":
            election_id = serializers.UUIDField().run_validation(metadata.get("election_id"))
            if not group.specialist_records.filter(
                pk=election_id, kind="association_election", status="open"
            ).exists():
                raise ValidationError({"metadata": "Choose an open election in this group."})
            status_value = "nominated"
        if kind == "association_application":
            status_value = "submitted"
        if kind == "osusu_cycle" and not amount:
            raise ValidationError({"amount": "A savings cycle requires a contribution amount."})
        if kind == "sports_player_status":
            status_value = serializers.ChoiceField(choices=sorted(ALLOWED_STATUSES[kind])).run_validation(
                request.data.get("status", "available")
            )

        def optional_datetime(field):
            raw = request.data.get(field)
            if raw in (None, ""):
                return None
            return serializers.DateTimeField().run_validation(raw)

        starts_at = optional_datetime("starts_at")
        ends_at = optional_datetime("ends_at")
        due_at = optional_datetime("due_at")
        if starts_at and ends_at and ends_at <= starts_at:
            raise ValidationError({"ends_at": "End time must be after start time."})
        row = GroupSpecialistRecord.objects.create(
            group=group,
            kind=kind,
            title=title,
            body=body,
            status=status_value,
            amount=amount,
            currency=currency,
            metadata=metadata,
            created_by=request.user,
            member=(
                member
                if kind
                in {
                    "osusu_contribution",
                    "academic_submission",
                    "association_application",
                    "association_candidate",
                    "sports_player_status",
                    "religious_prayer_request",
                    "family_responsibility",
                    "community_volunteer",
                    "project_deliverable",
                    "event_venue_option",
                    "event_responsibility",
                }
                else None
            ),
            starts_at=starts_at,
            ends_at=ends_at,
            due_at=due_at,
        )
        return Response(self._specialist_record_data(row, request.user), status=201)

    @action(detail=True, methods=["get"], url_path="specialist-summary")
    def specialist_summary(self, request, pk=None):
        group = self.get_object()
        self._specialist_feature(group, "osusu_cycle")
        if group.owner_id != request.user.id and not group.viewer_is_admin:
            rows = group.specialist_records.filter(kind="osusu_contribution", member=request.user)
        else:
            rows = group.specialist_records.filter(kind="osusu_contribution")
        from django.db.models import Sum

        totals = {}
        for row in rows.filter(status="confirmed").values("currency").annotate(total=Sum("amount")):
            totals[row["currency"]] = str(row["total"] or Decimal("0.00"))
        return Response(
            {
                "confirmed_totals": totals,
                "pending_count": rows.filter(status="pending").count(),
                "confirmed_count": rows.filter(status="confirmed").count(),
                "rejected_count": rows.filter(status="rejected").count(),
                "record_scope": (
                    "group" if group.owner_id == request.user.id or group.viewer_is_admin else "member"
                ),
            }
        )

    @action(detail=True, methods=["patch", "delete"], url_path=r"specialist/(?P<record_id>[0-9a-fA-F-]{36})")
    @transaction.atomic
    def specialist_detail(self, request, pk=None, record_id=None):
        group = self.get_object()
        row = get_object_or_404(group.specialist_records, pk=record_id)
        self._specialist_feature(group, row.kind)
        if request.method == "DELETE":
            self.require_admin(group)
            if row.kind in {"osusu_cycle", "osusu_contribution"}:
                raise ValidationError(
                    "Osusu financial history cannot be deleted; close or reject the record instead."
                )
            if row.kind == "association_election" and row.ballots.exists():
                raise ValidationError("An election with ballots cannot be deleted; close it instead.")
            row.delete()
            return Response(status=204)
        if row.kind == "osusu_contribution":
            raise ValidationError("Contribution records are immutable; use the confirmation endpoint.")
        if row.kind == "osusu_cycle" and "amount" in request.data:
            raise ValidationError("A savings cycle contribution amount cannot be changed after creation.")
        member_managed = {
            "sports_player_status",
            "religious_prayer_request",
            "family_responsibility",
            "community_volunteer",
            "project_deliverable",
            "event_venue_option",
            "event_responsibility",
            "academic_submission",
            "association_application",
        }
        if row.kind in member_managed and row.member_id == request.user.id:
            allowed = {"status", "body", "metadata"}
        else:
            self.require_admin(group)
            allowed = {
                "title",
                "body",
                "status",
                "amount",
                "currency",
                "starts_at",
                "ends_at",
                "due_at",
                "metadata",
            }
        for field in allowed.intersection(request.data.keys()):
            value = request.data[field]
            if field in {"starts_at", "ends_at", "due_at"}:
                value = serializers.DateTimeField(allow_null=True).run_validation(value) if value else None
            if field == "status":
                value = serializers.ChoiceField(choices=sorted(ALLOWED_STATUSES[row.kind])).run_validation(
                    value
                )
            if field == "metadata" and (not isinstance(value, dict) or len(value) > 30):
                raise ValidationError({"metadata": "Supply a JSON object with no more than 30 fields."})
            if field == "amount":
                try:
                    value = Decimal(str(value))
                except (InvalidOperation, TypeError, ValueError):
                    raise ValidationError({"amount": "Enter a valid amount."}) from None
                if not value.is_finite() or value <= 0:
                    raise ValidationError({"amount": "Amount must be positive."})
            if field == "currency":
                value = serializers.RegexField(regex=r"^[A-Z]{3}$").run_validation(value)
            setattr(row, field, value)
        if "status" in request.data and row.member_id != request.user.id:
            row.reviewed_by = request.user
            row.reviewed_at = timezone.now()
        row.save()
        return Response(self._specialist_record_data(row, request.user))

    @action(
        detail=True,
        methods=["get", "post"],
        url_path=r"specialist/(?P<record_id>[0-9a-fA-F-]{36})/attendance",
    )
    @transaction.atomic
    def specialist_attendance(self, request, pk=None, record_id=None):
        group = self.get_object()
        record = get_object_or_404(
            group.specialist_records.select_for_update(),
            pk=record_id,
            kind__in=["sports_fixture", "sports_training"],
        )
        self._specialist_feature(group, record.kind)
        if request.method == "GET":
            rows = record.attendance.select_related("member").order_by("member_id")
            return Response(
                {
                    "results": [
                        {"member_id": str(row.member_id), "status": row.status, "note": row.note}
                        for row in rows
                    ]
                }
            )
        target_id = serializers.UUIDField().run_validation(request.data.get("member_id", request.user.id))
        if str(target_id) != str(request.user.id):
            self.require_admin(group)
        if not group.memberships.filter(user_id=target_id, accepted=True).exists():
            raise ValidationError(
                {"member_id": "Attendance can only be recorded for a current group member."}
            )
        status_value = serializers.ChoiceField(
            choices=GroupSpecialistAttendance.Status.choices
        ).run_validation(request.data.get("status"))
        note = serializers.CharField(max_length=300, allow_blank=True, required=False).run_validation(
            request.data.get("note", "")
        )
        row, created = GroupSpecialistAttendance.objects.update_or_create(
            record=record,
            member_id=target_id,
            defaults={"status": status_value, "note": note},
        )
        return Response(
            {"member_id": str(row.member_id), "status": row.status, "note": row.note},
            status=201 if created else 200,
        )

    @action(detail=True, methods=["post"], url_path=r"specialist/(?P<record_id>[0-9a-fA-F-]{36})/confirm")
    @transaction.atomic
    def specialist_confirm(self, request, pk=None, record_id=None):
        group = self.get_object()
        row = get_object_or_404(
            group.specialist_records.select_for_update(), pk=record_id, kind="osusu_contribution"
        )
        self._specialist_feature(group, row.kind)
        self.require_admin(group)
        decision = serializers.ChoiceField(choices=["confirmed", "rejected"]).run_validation(
            request.data.get("status")
        )
        if row.status != "pending":
            raise ValidationError("Only pending contributions can be reviewed.")
        row.status = decision
        row.reviewed_by = request.user
        row.reviewed_at = timezone.now()
        row.save(update_fields=["status", "reviewed_by", "reviewed_at", "updated_at"])
        return Response(self._specialist_record_data(row, request.user))

    @action(detail=True, methods=["post"], url_path=r"specialist/(?P<record_id>[0-9a-fA-F-]{36})/vote")
    @transaction.atomic
    def specialist_vote(self, request, pk=None, record_id=None):
        group = self.get_object()
        election = get_object_or_404(
            group.specialist_records.select_for_update(), pk=record_id, kind="association_election"
        )
        self._specialist_feature(group, election.kind)
        if election.status != "open" or (election.ends_at and election.ends_at <= timezone.now()):
            raise ValidationError("This election is not open for voting.")
        candidate_id = serializers.UUIDField().run_validation(request.data.get("candidate_id"))
        candidate = get_object_or_404(
            group.specialist_records,
            pk=candidate_id,
            kind="association_candidate",
            status="approved",
            metadata__election_id=str(election.id),
        )
        try:
            GroupSpecialistVote.objects.create(record=election, voter=request.user, choice=str(candidate.id))
        except IntegrityError:
            raise ValidationError("You have already voted in this election.") from None
        return Response({"voted": True}, status=201)
