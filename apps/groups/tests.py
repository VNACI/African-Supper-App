import io
import tempfile
import wave
from datetime import timedelta
from uuid import uuid4

from asgiref.sync import async_to_sync
from django.contrib.auth import get_user_model
from django.core.cache import cache
from django.core.files.uploadedfile import SimpleUploadedFile
from django.test import override_settings
from django.utils import timezone
from PIL import Image
from rest_framework.test import APITestCase

from apps.groups.models import (
    Group,
    GroupMessage,
    GroupPoll,
    Membership,
)
from apps.notifications.models import Notification
from apps.profiles.models import BlockedUser, FamilyLink
from apps.social.models import Post

User = get_user_model()


class GroupUpgradesTests(APITestCase):
    @classmethod
    def setUpTestData(cls):
        cls.owner, cls.member, cls.other = [
            User.objects.create_user(email=f"group-upgrade{n}@example.test") for n in range(3)
        ]

    def setUp(self):
        cache.clear()
        self.client.force_authenticate(self.owner)
        response = self.client.post("/api/v1/groups/", {"name": "Test group"})
        self.assertEqual(response.status_code, 201)
        self.group = "/api/v1/groups/" + response.data["id"] + "/"
        self.client.post(self.group + "invite/", {"user_id": self.member.id})
        self.client.force_authenticate(self.member)
        self.assertEqual(self.client.post(self.group + "accept/").status_code, 200)

    def test_private_voice_upload_and_safe_retry(self):
        def recording():
            buffer = io.BytesIO()
            with wave.open(buffer, "wb") as audio:
                audio.setparams((1, 2, 8000, 0, "NONE", "not compressed"))
                audio.writeframes(bytes(16000))
            return SimpleUploadedFile("sample.wav", buffer.getvalue(), content_type="audio/wav")

        with tempfile.TemporaryDirectory() as directory, override_settings(MEDIA_ROOT=directory):
            endpoint = self.group + "messages/attachment/"
            key = str(uuid4())
            first = self.client.post(endpoint, {"file": recording(), "client_id": key}, format="multipart")
            self.assertEqual(first.status_code, 201, first.data)
            again = self.client.post(endpoint, {"file": recording(), "client_id": key}, format="multipart")
            self.assertEqual(again.status_code, 200, again.data)
            self.assertEqual(first.data["id"], again.data["id"])
            self.assertEqual(GroupMessage.objects.count(), 1)
            detail = first.data["attachment"]
            self.assertEqual(detail["duration_seconds"], 1)
            url = detail["file_url"]
            receiver = self.client
            receiver.force_authenticate(self.owner)
            audio = receiver.get(url)
            self.assertEqual(audio["Cache-Control"], "private, no-store")
            self.assertTrue(b"".join(audio.streaming_content).startswith(b"RIFF"))
            info = receiver.head(url)
            self.assertEqual(info.status_code, 200)
            self.assertEqual(info["Accept-Ranges"], "bytes")
            partial = receiver.get(url, headers={"Range": "bytes=0-3", "If-Range": info["ETag"]})
            self.assertEqual(partial.status_code, 206)

            async def downloaded_part():
                return b"".join([chunk async for chunk in partial.streaming_content])

            self.assertEqual(async_to_sync(downloaded_part)(), b"RIFF")
            receiver.force_authenticate(self.other)
            self.assertEqual(receiver.get(url).status_code, 404)
            self.assertEqual(receiver.head(url).status_code, 404)
            receiver.force_authenticate(self.owner)
            self.assertEqual(receiver.delete(self.group + f"members/{self.member.id}/").status_code, 204)
            receiver.force_authenticate(self.member)
            self.assertEqual(receiver.get(url).status_code, 404)

    def test_group_owner_can_delegate_photo_and_link_management(self):
        avatar = self.group + "avatar/"
        link = self.group + "invite-link/"
        join = "/api/v1/groups/join-link/"
        self.assertEqual(self.client.post(link).status_code, 403)
        self.client.force_authenticate(self.owner)
        role = self.client.patch(self.group + f"members/{self.member.id}/", {"is_admin": True})
        self.assertEqual(role.data, {"role": "admin"})

        with tempfile.TemporaryDirectory() as directory, override_settings(MEDIA_ROOT=directory):
            self.client.force_authenticate(self.member)
            self.assertEqual(self.client.get(self.group).data["role"], "admin")
            img = io.BytesIO()
            Image.new("RGB", (24, 24)).save(img, "PNG")
            uploaded = self.client.post(
                avatar, {"avatar": SimpleUploadedFile("picture.png", img.getvalue())}, format="multipart"
            )
            self.assertEqual(uploaded.status_code, 200, uploaded.data)
            self.assertTrue(uploaded.data["avatar_url"])
            invite = self.client.post(link)
            self.assertEqual(invite.status_code, 200, invite.data)
            token = invite.data["token"]
            self.client.force_authenticate(self.other)
            self.assertEqual(self.client.get(avatar).status_code, 404)
            BlockedUser.objects.create(blocker=self.owner, blocked=self.other)
            self.assertEqual(self.client.post(join, {"token": token}).status_code, 404)
            BlockedUser.objects.filter(blocker=self.owner, blocked=self.other).delete()
            family = FamilyLink.objects.create(
                guardian=self.owner,
                child=self.other,
                accepted=True,
                contacts_only=False,
                groups_allowed=False,
            )
            self.assertEqual(self.client.post(join, {"token": token}).status_code, 403)
            family.delete()
            self.assertEqual(self.client.post(join, {"token": token}).status_code, 200)
            photo = self.client.get(avatar)
            self.assertEqual(photo.status_code, 200)
            self.assertTrue(photo["Cache-Control"].startswith("private"))
            self.assertTrue(b"".join(photo.streaming_content).startswith(b"\xff\xd8"))
            self.assertEqual(
                self.client.patch(self.group + f"members/{self.other.id}/", {"is_admin": True}).status_code,
                403,
            )
            self.client.force_authenticate(self.member)
            promote = self.group + f"members/{self.other.id}/"
            self.assertEqual(self.client.patch(promote, {"is_admin": True}).data, {"role": "admin"})
            self.assertEqual(self.client.patch(promote, {"is_admin": False}).status_code, 403)
            self.assertEqual(self.client.delete(link).status_code, 200)
            second = self.client.post(link).data["token"]
            self.assertNotEqual(token, second)
            self.client.force_authenticate(self.other)
            self.assertEqual(self.client.post(join, {"token": token}).status_code, 404)
            self.assertEqual(self.client.get(self.group).status_code, 200)
            self.assertEqual(self.client.get("/groups/join/").status_code, 200)

    def test_group_text_retries_are_deduplicated(self):
        key = str(uuid4())
        data = {"client_id": key, "body": "Sent over a weak connection"}
        endpoint = self.group + "messages/"
        self.assertEqual(self.client.post(endpoint, data).status_code, 201)
        self.assertEqual(self.client.post(endpoint, data).status_code, 200)
        self.assertEqual(self.client.post(endpoint, {**data, "body": "Changed"}).status_code, 400)
        self.assertEqual(GroupMessage.objects.count(), 1)

    def test_expired_link_cannot_be_used(self):
        self.client.force_authenticate(self.owner)
        token = self.client.post(self.group + "invite-link/").data["token"]
        from apps.groups.models import Group

        Group.objects.filter(invite_token=token).update(
            invite_expires_at=timezone.now() - timedelta(seconds=1)
        )
        self.client.force_authenticate(self.other)
        self.assertEqual(self.client.post("/api/v1/groups/join-link/", {"token": token}).status_code, 404)


@override_settings(
    CACHES={"default": {"BACKEND": "django.core.cache.backends.locmem.LocMemCache"}},
    CHANNEL_LAYERS={
        "default": {"BACKEND": "channels.layers.InMemoryChannelLayer"},
    },
)
class GroupWorkspaceTests(APITestCase):
    def setUp(self):
        self.owner = User.objects.create_user(email="workspace-owner@example.test")
        self.member = User.objects.create_user(email="workspace-member@example.test")
        self.outside = User.objects.create_user(email="workspace-outside@example.test")
        self.group = Group.objects.create(
            owner=self.owner,
            name="Community workspace",
            description="A shared collaboration space",
            group_type="community",
            enabled_sections=[
                "announcements",
                "projects",
                "volunteers",
                "events",
                "tasks",
                "polls",
                "library",
                "audio_rooms",
            ],
        )
        Membership.objects.create(group=self.group, user=self.owner, accepted=True)
        Membership.objects.create(group=self.group, user=self.member, accepted=True)
        self.path = f"/api/v1/groups/{self.group.id}/"
        self.client.force_authenticate(self.owner)

    def test_overview_and_announcement_permissions(self):
        overview = self.client.get(self.path + "overview/")
        self.assertEqual(overview.status_code, 200)
        self.assertEqual(overview.data["member_count"], 2)

        self.client.force_authenticate(self.member)
        self.assertEqual(
            self.client.post(
                self.path + "announcements/",
                {"title": "Unauthorized", "body": "No"},
            ).status_code,
            403,
        )
        self.client.force_authenticate(self.owner)
        created = self.client.post(
            self.path + "announcements/",
            {"title": "Community meeting", "body": "Join us", "pinned": True},
        )
        self.assertEqual(created.status_code, 201)
        self.assertTrue(
            Notification.objects.filter(
                user=self.member,
                kind="group_announcement",
                target_type="group",
                target_id=self.group.id,
            ).exists()
        )
        announcement_id = created.data["id"]
        acknowledged = self.client.post(self.path + f"announcements/{announcement_id}/acknowledge/")
        self.assertEqual(acknowledged.status_code, 201)
        self.assertTrue(acknowledged.data["acknowledged"])
        listing = self.client.get(self.path + "announcements/")
        self.assertTrue(listing.data["results"][0]["acknowledged_by_me"])

    def test_member_can_create_template_polls_but_cannot_create_tasks(self):
        self.client.force_authenticate(self.member)
        self.assertEqual(
            self.client.post(
                self.path + "tasks/",
                {"title": "Unauthorized task", "assignee_ids": [str(self.member.id)]},
            ).status_code,
            403,
        )
        member_poll = self.client.post(
            self.path + "polls/",
            {"question": "Community priority?", "options": ["Health", "Education"]},
        )
        self.assertEqual(member_poll.status_code, 201, member_poll.data)
        self.client.force_authenticate(self.owner)
        poll = self.client.post(
            self.path + "polls/",
            {"question": "Meeting day?", "anonymous": True, "options": ["Monday", "Friday"]},
        )
        self.assertEqual(poll.status_code, 201)
        task = self.client.post(
            self.path + "tasks/",
            {"title": "Prepare venue", "assignee_ids": [str(self.member.id)]},
        )
        self.assertEqual(task.status_code, 201)
        self.assertTrue(
            Notification.objects.filter(
                user=self.member,
                kind="group_task",
                target_id=self.group.id,
            ).exists()
        )
        task_id = task.data["id"]
        poll_id = poll.data["id"]
        option_id = GroupPoll.objects.get(pk=poll_id).options.first().id
        self.client.force_authenticate(self.member)
        unauthorized_task_edit = self.client.patch(
            self.path + f"tasks/{task_id}/",
            {"status": "in_progress", "title": "Changed by assignee"},
        )
        self.assertEqual(unauthorized_task_edit.status_code, 403)
        status_update = self.client.patch(
            self.path + f"tasks/{task_id}/",
            {"status": "accepted"},
        )
        self.assertEqual(status_update.status_code, 200)
        vote = self.client.post(
            self.path + f"polls/{poll_id}/vote/",
            {"option_ids": [str(option_id)]},
        )
        self.assertEqual(vote.status_code, 200)
        duplicate = self.client.post(
            self.path + f"polls/{poll_id}/vote/",
            {"option_ids": [str(option_id)]},
        )
        self.assertEqual(duplicate.status_code, 400)

    def test_event_attendance_and_library_access(self):
        event = self.client.post(
            self.path + "events/",
            {
                "title": "Community cleanup",
                "start_at": (timezone.now() + timedelta(days=1)).isoformat(),
                "location": "Freetown",
            },
        )
        self.assertEqual(event.status_code, 201)
        self.assertTrue(
            Notification.objects.filter(
                user=self.member,
                kind="group_event",
                target_id=self.group.id,
            ).exists()
        )
        event_id = event.data["id"]
        self.client.force_authenticate(self.member)
        attendance = self.client.post(
            self.path + f"events/{event_id}/attendance/",
            {"status": "going"},
        )
        self.assertEqual(attendance.status_code, 200)

        library = self.client.post(
            self.path + "library/",
            {"title": "Community report", "external_link": "https://example.test/report"},
        )
        self.assertEqual(library.status_code, 403)
        self.client.force_authenticate(self.owner)
        library = self.client.post(
            self.path + "library/",
            {"title": "Community report", "external_link": "https://example.test/report"},
        )
        self.assertEqual(library.status_code, 201)
        self.assertTrue(
            Notification.objects.filter(
                user=self.member,
                kind="group_library",
                target_id=self.group.id,
            ).exists()
        )
        self.client.force_authenticate(self.outside)
        self.assertEqual(self.client.get(self.path + "library/").status_code, 404)

    def test_group_invitation_creates_actionable_in_app_notification(self):
        invitation = self.client.post(
            self.path + "invite/",
            {"user_id": str(self.outside.id)},
        )
        self.assertEqual(invitation.status_code, 201)
        item = Notification.objects.get(
            user=self.outside,
            kind="group_invitation",
            target_type="group_invitation",
            target_id=self.group.id,
        )
        self.client.force_authenticate(self.outside)
        destination = self.client.get(f"/api/v1/notifications/{item.id}/destination/")
        self.assertEqual(destination.status_code, 200)
        self.assertEqual(destination.data["target"]["type"], "group_invitation")
        self.assertEqual(destination.data["target"]["id"], str(self.group.id))
        accepted = self.client.post(self.path + "accept/")
        self.assertEqual(accepted.status_code, 200)
        item.refresh_from_db()
        self.assertIsNotNone(item.read_at)

    def test_ten_group_templates_are_discoverable_and_apply_safe_defaults(self):
        response = self.client.get("/api/v1/groups/templates/")
        self.assertEqual(response.status_code, 200)
        templates = response.data["results"]
        self.assertEqual(len(templates), 10)
        self.assertEqual(
            {item["id"] for item in templates},
            {
                "religious",
                "academic",
                "osusu",
                "business",
                "family",
                "community",
                "association",
                "project",
                "sports",
                "events",
            },
        )

        created = self.client.post(
            "/api/v1/groups/",
            {
                "name": "Osusu Circle",
                "description": "Monthly savings group",
                "group_type": "osusu",
                "visibility": "private",
            },
        )
        self.assertEqual(created.status_code, 201, created.data)
        self.assertIn("contributions", created.data["enabled_sections"])
        self.assertIn("polls", created.data["enabled_sections"])
        self.assertEqual(created.data["template_config"]["id"], "osusu")

        invalid = self.client.post(
            "/api/v1/groups/",
            {
                "name": "Invalid workspace",
                "group_type": "academic",
                "enabled_sections": ["private_wallet_debit"],
            },
        )
        self.assertEqual(invalid.status_code, 400)

    def test_template_poll_permissions_preserve_legacy_group_rules(self):
        self.client.force_authenticate(self.member)
        legacy_group = Group.objects.create(
            owner=self.owner,
            name="Legacy group",
            group_type="general",
        )
        Membership.objects.create(group=legacy_group, user=self.member, accepted=True)
        legacy_poll = self.client.post(
            f"/api/v1/groups/{legacy_group.id}/polls/",
            {"question": "Legacy poll?", "options": ["Yes", "No"]},
        )
        self.assertEqual(legacy_poll.status_code, 403)

        study_group = Group.objects.create(
            owner=self.owner,
            name="Study Circle",
            group_type="academic",
            enabled_sections=["library", "assignments", "research", "polls", "tasks"],
        )
        Membership.objects.create(group=study_group, user=self.member, accepted=True)
        poll = self.client.post(
            f"/api/v1/groups/{study_group.id}/polls/",
            {"question": "Which topic next?", "options": ["Python", "Django"]},
        )
        self.assertEqual(poll.status_code, 201, poll.data)
        library_file = self.client.post(
            f"/api/v1/groups/{study_group.id}/library/",
            {"title": "Study notes", "external_link": "https://example.test/notes"},
        )
        self.assertEqual(library_file.status_code, 201, library_file.data)

    def test_disabled_workspace_sections_are_blocked_at_api_boundary(self):
        self.group.enabled_sections = []
        self.group.save(update_fields=["enabled_sections", "updated_at"])
        self.assertEqual(self.client.get(self.path + "announcements/").status_code, 403)

        self.group.enabled_sections = ["announcements"]
        self.group.save(update_fields=["enabled_sections", "updated_at"])
        self.assertEqual(self.client.get(self.path + "tasks/").status_code, 403)
        self.assertEqual(self.client.get(self.path + "polls/").status_code, 403)
        self.assertEqual(self.client.get(self.path + "events/").status_code, 403)
        self.assertEqual(self.client.get(self.path + "library/").status_code, 403)

        announcement = self.client.post(
            self.path + "announcements/",
            {"title": "Enabled notice", "body": "This section remains available."},
        )
        self.assertEqual(announcement.status_code, 201, announcement.data)

    def test_business_documents_section_maps_to_shared_group_library(self):
        business = Group.objects.create(
            owner=self.owner,
            name="Operations team",
            group_type="business",
            enabled_sections=["documents"],
        )
        Membership.objects.create(group=business, user=self.owner, accepted=True)
        response = self.client.post(
            f"/api/v1/groups/{business.id}/library/",
            {"title": "Operations handbook", "external_link": "https://example.test/handbook"},
        )
        self.assertEqual(response.status_code, 201, response.data)

    def test_poll_and_event_lists_return_only_the_requesting_members_own_state(self):
        poll = self.client.post(
            self.path + "polls/",
            {"question": "Preferred meeting day?", "options": ["Monday", "Friday"]},
        )
        self.assertEqual(poll.status_code, 201, poll.data)
        option_id = str(GroupPoll.objects.get(pk=poll.data["id"]).options.first().id)

        event = self.client.post(
            self.path + "events/",
            {
                "title": "Community planning",
                "start_at": (timezone.now() + timedelta(days=2)).isoformat(),
            },
        )
        self.assertEqual(event.status_code, 201, event.data)

        self.client.force_authenticate(self.member)
        vote = self.client.post(
            self.path + f"polls/{poll.data['id']}/vote/",
            {"option_ids": [option_id]},
        )
        self.assertEqual(vote.status_code, 200, vote.data)
        attendance = self.client.post(
            self.path + f"events/{event.data['id']}/attendance/",
            {"status": "going"},
        )
        self.assertEqual(attendance.status_code, 200, attendance.data)

        poll_list = self.client.get(self.path + "polls/")
        self.assertTrue(poll_list.data["results"][0]["has_voted"])
        self.assertEqual(poll_list.data["results"][0]["my_option_ids"], [option_id])

        event_list = self.client.get(self.path + "events/")
        self.assertEqual(event_list.data["results"][0]["my_status"], "going")

    def test_member_introductions_are_private_to_group_members(self):
        self.client.force_authenticate(self.member)
        saved = self.client.post(
            self.path + "introductions/",
            {
                "headline": "Volunteer coordinator",
                "introduction": "I help organize local learning activities.",
                "interests": "Education, mentoring",
            },
        )
        self.assertEqual(saved.status_code, 201, saved.data)
        self.client.force_authenticate(self.owner)
        listing = self.client.get(self.path + "introductions/")
        self.assertEqual(listing.status_code, 200)
        self.assertEqual(listing.data["results"][0]["headline"], "Volunteer coordinator")
        self.client.force_authenticate(self.outside)
        self.assertEqual(self.client.get(self.path + "introductions/").status_code, 404)

    def test_voice_room_creation_join_capacity_and_owner_end(self):
        created = self.client.post(
            self.path + "voice-rooms/",
            {"title": "Community catch-up", "max_participants": 2},
        )
        self.assertEqual(created.status_code, 201, created.data)
        room_id = created.data["id"]
        self.client.force_authenticate(self.member)
        joined = self.client.post(self.path + f"voice-rooms/{room_id}/join/")
        self.assertEqual(joined.status_code, 200, joined.data)
        self.assertEqual(joined.data["participant_count"], 2)

        Membership.objects.create(group=self.group, user=self.outside, accepted=True)
        full = self.client
        full.force_authenticate(self.outside)
        rejected = full.post(self.path + f"voice-rooms/{room_id}/join/")
        self.assertEqual(rejected.status_code, 400)

        self.client.force_authenticate(self.owner)
        left = self.client.post(self.path + f"voice-rooms/{room_id}/leave/")
        self.assertEqual(left.status_code, 200, left.data)
        self.assertTrue(left.data["room_ended"])
        self.assertEqual(self.client.get(self.path + "voice-rooms/").data["results"], [])

    def test_group_messages_cannot_be_published_to_community(self):
        self.client.force_authenticate(self.member)
        message = self.client.post(
            self.path + "messages/",
            {"body": "Private group planning stays inside this group."},
        )
        self.assertEqual(message.status_code, 201, message.data)
        response = self.client.post(
            self.path + "publish-message/",
            {"message_id": message.data["id"], "audience": "followers"},
        )
        self.assertEqual(response.status_code, 404)
        self.assertFalse(
            Post.objects.filter(author=self.member, body__contains="Private group planning").exists()
        )


class GroupSpecialistWorkflowTests(APITestCase):
    @classmethod
    def setUpTestData(cls):
        cls.owner, cls.member, cls.outsider = [
            User.objects.create_user(email=f"specialist-{n}@example.test") for n in range(3)
        ]

    def create_group(self, template, extra_sections=None):
        self.client.force_authenticate(self.owner)
        payload = {"name": f"{template} workspace", "group_type": template}
        if extra_sections:
            payload["enabled_sections"] = extra_sections
        response = self.client.post("/api/v1/groups/", payload)
        self.assertEqual(response.status_code, 201, response.data)
        endpoint = f"/api/v1/groups/{response.data['id']}/"
        self.client.post(endpoint + "invite/", {"user_id": str(self.member.id)})
        self.client.force_authenticate(self.member)
        self.assertEqual(self.client.post(endpoint + "accept/").status_code, 200)
        return endpoint

    def test_osusu_contribution_requires_cycle_and_admin_confirmation(self):
        endpoint = self.create_group("osusu")
        self.client.force_authenticate(self.owner)
        cycle = self.client.post(
            endpoint + "specialist/",
            {
                "kind": "osusu_cycle",
                "title": "January savings",
                "amount": "500",
                "currency": "SLE",
                "status": "open",
            },
        )
        self.assertEqual(cycle.status_code, 201, cycle.data)
        self.client.force_authenticate(self.member)
        contribution = self.client.post(
            endpoint + "specialist/",
            {
                "kind": "osusu_contribution",
                "title": "January contribution",
                "amount": "500",
                "currency": "SLE",
                "metadata": {"cycle_id": cycle.data["id"]},
            },
        )
        self.assertEqual(contribution.status_code, 201, contribution.data)
        self.assertEqual(contribution.data["status"], "pending")
        visible = self.client.get(endpoint + "specialist/?kind=osusu_cycle")
        self.assertEqual(visible.status_code, 200, visible.data)
        self.assertEqual(len(visible.data["results"]), 1)
        member_summary = self.client.get(endpoint + "specialist-summary/")
        self.assertEqual(member_summary.status_code, 200, member_summary.data)
        self.assertEqual(member_summary.data["record_scope"], "member")
        self.assertEqual(
            self.client.post(
                endpoint + f"specialist/{contribution.data['id']}/confirm/", {"status": "confirmed"}
            ).status_code,
            403,
        )
        self.client.force_authenticate(self.owner)
        confirmed = self.client.post(
            endpoint + f"specialist/{contribution.data['id']}/confirm/", {"status": "confirmed"}
        )
        self.assertEqual(confirmed.status_code, 200, confirmed.data)
        self.assertEqual(confirmed.data["status"], "confirmed")
        summary = self.client.get(endpoint + "specialist-summary/")
        self.assertEqual(summary.data["confirmed_totals"], {"SLE": "500.00"})

    def test_association_election_accepts_one_private_ballot_per_member(self):
        endpoint = self.create_group("association")
        self.client.force_authenticate(self.owner)
        election = self.client.post(
            endpoint + "specialist/",
            {
                "kind": "association_election",
                "title": "Chairperson election",
                "status": "open",
            },
        )
        self.assertEqual(election.status_code, 201, election.data)
        self.client.force_authenticate(self.member)
        candidate = self.client.post(
            endpoint + "specialist/",
            {
                "kind": "association_candidate",
                "title": "Candidate A",
                "metadata": {"election_id": election.data["id"]},
            },
        )
        self.assertEqual(candidate.status_code, 201, candidate.data)
        self.client.force_authenticate(self.owner)
        approved = self.client.patch(endpoint + f"specialist/{candidate.data['id']}/", {"status": "approved"})
        self.assertEqual(approved.status_code, 200, approved.data)
        self.client.force_authenticate(self.member)
        first = self.client.post(
            endpoint + f"specialist/{election.data['id']}/vote/", {"candidate_id": candidate.data["id"]}
        )
        self.assertEqual(first.status_code, 201, first.data)
        second = self.client.post(
            endpoint + f"specialist/{election.data['id']}/vote/", {"candidate_id": candidate.data["id"]}
        )
        self.assertEqual(second.status_code, 400, second.data)

    def test_academic_submission_must_reference_project_in_same_group(self):
        endpoint = self.create_group("academic")
        self.client.force_authenticate(self.owner)
        project = self.client.post(
            endpoint + "specialist/",
            {
                "kind": "academic_research",
                "title": "Community water access study",
            },
        )
        self.assertEqual(project.status_code, 201, project.data)
        self.client.force_authenticate(self.member)
        submission = self.client.post(
            endpoint + "specialist/",
            {
                "kind": "academic_submission",
                "title": "Literature review",
                "metadata": {"research_id": project.data["id"]},
            },
        )
        self.assertEqual(submission.status_code, 201, submission.data)
        self.assertEqual(submission.data["status"], "submitted")
        invalid = self.client.post(
            endpoint + "specialist/",
            {
                "kind": "academic_submission",
                "title": "Invalid submission",
                "metadata": {"research_id": str(self.outsider.id)},
            },
        )
        self.assertEqual(invalid.status_code, 400, invalid.data)

    def test_workflow_cannot_be_used_from_wrong_template(self):
        endpoint = self.create_group("sports")
        response = self.client.post(
            endpoint + "specialist/",
            {
                "kind": "osusu_cycle",
                "title": "Not a savings group",
                "amount": "10",
            },
        )
        self.assertEqual(response.status_code, 403, response.data)

    def test_specialist_actions_cover_religious_business_family_community_project_sports_and_events(self):
        cases = [
            ("religious", "religious_prayer_request", "Prayer request", {}),
            (
                "business",
                "business_sales_target",
                "Quarterly sales target",
                {
                    "extra_sections": [
                        "announcements",
                        "tasks",
                        "meetings",
                        "documents",
                        "sales_targets",
                        "polls",
                        "updates",
                    ]
                },
            ),
            (
                "family",
                "family_responsibility",
                "Prepare family reunion",
                {
                    "extra_sections": [
                        "announcements",
                        "birthdays",
                        "calendar",
                        "responsibilities",
                        "events",
                        "polls",
                    ]
                },
            ),
            ("community", "community_volunteer", "Volunteer registration", {}),
            ("project", "project_deliverable", "Prototype handoff", {}),
            (
                "sports",
                "sports_player_status",
                "Player availability",
                {
                    "extra_sections": [
                        "fixtures",
                        "training",
                        "announcements",
                        "attendance",
                        "competitions",
                        "polls",
                        "player_coordination",
                        "team_polls",
                    ]
                },
            ),
            ("events", "event_venue_option", "Community hall", {}),
        ]
        for template, kind, title, options in cases:
            endpoint = self.create_group(template, options.get("extra_sections"))
            self.client.force_authenticate(
                self.member if kind not in {"business_sales_target"} else self.owner
            )
            payload = {"kind": kind, "title": title}
            if kind == "sports_player_status":
                payload["status"] = "available"
            if kind == "business_sales_target":
                payload.update({"amount": "2500", "currency": "SLE"})
            response = self.client.post(endpoint + "specialist/", payload)
            self.assertEqual(response.status_code, 201, {"template": template, "response": response.data})

    def test_sports_fixture_attendance_is_member_scoped_and_admin_managed(self):
        endpoint = self.create_group("sports")
        self.client.force_authenticate(self.owner)
        fixture = self.client.post(
            endpoint + "specialist/",
            {
                "kind": "sports_fixture",
                "title": "Weekend friendly",
            },
        )
        self.assertEqual(fixture.status_code, 201, fixture.data)
        self.client.force_authenticate(self.member)
        own = self.client.post(
            endpoint + f"specialist/{fixture.data['id']}/attendance/",
            {"status": "present", "note": "Ready"},
        )
        self.assertEqual(own.status_code, 201, own.data)
        forbidden = self.client.post(
            endpoint + f"specialist/{fixture.data['id']}/attendance/",
            {"member_id": str(self.owner.id), "status": "absent"},
        )
        self.assertEqual(forbidden.status_code, 403, forbidden.data)
        self.client.force_authenticate(self.owner)
        admin_update = self.client.post(
            endpoint + f"specialist/{fixture.data['id']}/attendance/",
            {"member_id": str(self.member.id), "status": "late"},
        )
        self.assertEqual(admin_update.status_code, 200, admin_update.data)
        roster = self.client.get(endpoint + f"specialist/{fixture.data['id']}/attendance/")
        self.assertEqual(roster.status_code, 200, roster.data)
        self.assertEqual(roster.data["results"][0]["status"], "late")
