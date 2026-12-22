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

    def test_group_message_publishing_requires_original_author_and_sets_audience(self):
        self.client.force_authenticate(self.member)
        message = self.client.post(
            self.path + "messages/",
            {"body": "Our group is organizing a free community class."},
        )
        self.assertEqual(message.status_code, 201, message.data)
        published = self.client.post(
            self.path + "publish-message/",
            {"message_id": message.data["id"], "audience": "followers"},
        )
        self.assertEqual(published.status_code, 201, published.data)
        post = Post.objects.get(pk=published.data["id"])
        self.assertEqual(post.author, self.member)
        self.assertEqual(post.audience, "followers")
        self.assertIn("Shared from Community workspace", post.body)

        self.client.force_authenticate(self.owner)
        denied = self.client.post(
            self.path + "publish-message/",
            {"message_id": message.data["id"], "audience": "public"},
        )
        self.assertEqual(denied.status_code, 404)

