import io
import subprocess
import tempfile
from datetime import timedelta
from pathlib import Path
from uuid import uuid4

from django.contrib.auth import get_user_model
from django.contrib.auth.models import Permission
from django.core.files.uploadedfile import SimpleUploadedFile
from django.test import override_settings
from django.utils import timezone
from imageio_ffmpeg import get_ffmpeg_exe
from PIL import Image
from rest_framework.test import APITestCase

from apps.administration.models import AuditEvent
from apps.contacts.models import Contact
from apps.messaging.models import Conversation, Message
from apps.moderation.models import Report
from apps.profiles.models import BlockedUser
from apps.social.models import ContentMedia, Follow, Post
from apps.stories.models import Story


def video_fixture(directory):
    path = Path(directory) / "fixture.mp4"
    subprocess.run(
        [
            get_ffmpeg_exe(),
            "-v",
            "error",
            "-y",
            "-f",
            "lavfi",
            "-i",
            "color=c=blue:s=208x288:d=1",
            "-pix_fmt",
            "yuv420p",
            str(path),
        ],
        check=True,
    )
    return SimpleUploadedFile("clip.mp4", path.read_bytes(), "video/mp4")


class CommunityTests(APITestCase):
    @classmethod
    def setUpTestData(cls):
        user_model = get_user_model()
        cls.owner = user_model.objects.create_user(phone_number="+23276000101", password="test-only")
        cls.friend = user_model.objects.create_user(phone_number="+23276000102", password="test-only")
        cls.outsider = user_model.objects.create_user(phone_number="+23276000103", password="test-only")
        cls.staff = user_model.objects.create_user(
            phone_number="+23276000104", password="test-only", is_staff=True
        )
        cls.staff.user_permissions.add(
            *Permission.objects.filter(codename__in=["view_report", "change_report", "change_story"])
        )

    def post(self, route, data=None):
        return self.client.post("/api/v1/" + route, data or {}, format="json")

    def photo(self, **fields):
        f = io.BytesIO()
        Image.new("RGB", (20, 20), "#006558").save(f, "JPEG")
        return self.client.post(
            "/api/v1/social/media/",
            {
                "kind": "photo",
                "file": SimpleUploadedFile("private-name.jpg", f.getvalue(), "image/jpeg"),
                **fields,
            },
            format="multipart",
        )

    def test_reusing_upload_key_recovers_staged_media_of_the_same_owner(self):
        key = str(uuid4())
        with tempfile.TemporaryDirectory() as directory, override_settings(MEDIA_ROOT=directory):
            self.client.force_authenticate(self.owner)
            first = self.photo(upload_key=key)
            retry = self.photo(upload_key=key)
            self.assertEqual(first.status_code, 201)
            self.assertEqual(retry.status_code, 200)
            self.assertEqual(first.data["id"], retry.data["id"])
            self.assertEqual(ContentMedia.objects.filter(owner=self.owner).count(), 1)
            self.client.force_authenticate(self.friend)
            different = self.photo(upload_key=key)
            self.assertEqual(different.status_code, 201)
            self.assertNotEqual(first.data["id"], different.data["id"])

    def test_album_retry_blocks_foreign_uploads_and_respects_audience_changes(self):
        with tempfile.TemporaryDirectory() as directory, override_settings(MEDIA_ROOT=directory):
            self.client.force_authenticate(self.owner)
            uploads = [self.photo(), self.photo()]
            self.assertTrue(all(item.status_code == 201 for item in uploads), [item.data for item in uploads])
            media = [item.data["id"] for item in uploads]
            draft = {"body": "", "audience": "public", "media_ids": media, "publish_key": str(uuid4())}
            self.client.force_authenticate(self.outsider)
            self.assertEqual(self.post("social/posts/", draft).status_code, 400)
            self.assertEqual(self.client.get("/api/v1/" + uploads[0].data["path"]).status_code, 404)
            self.client.force_authenticate(self.owner)
            first = self.post("social/posts/", draft)
            self.assertEqual(first.status_code, 201, first.data)
            post_id = first.data["id"]
            self.assertEqual(self.post("social/posts/", draft).data["id"], post_id)
            self.assertEqual([item["id"] for item in first.data["media"]], media)

            self.client.force_authenticate(self.friend)
            self.assertEqual(self.post(f"social/posts/{post_id}/repost/").status_code, 200)
            feed = self.client.get(f"/api/v1/social/posts/?profile={self.friend.id}")
            self.assertEqual(feed.data["results"][0]["id"], post_id)
            downloaded = self.client.get("/api/v1/" + uploads[0].data["path"])
            self.assertEqual(downloaded.status_code, 200)
            self.assertEqual(downloaded["Cache-Control"], "private, no-store")
            self.assertTrue(b"".join(downloaded.streaming_content))
            self.client.force_authenticate(self.owner)
            self.assertEqual(
                self.client.patch(
                    f"/api/v1/social/posts/{post_id}/", {"audience": "private"}, format="json"
                ).status_code,
                200,
            )
            self.client.force_authenticate(self.friend)
            self.assertEqual(self.client.get("/api/v1/" + uploads[0].data["path"]).status_code, 404)
            self.assertEqual(
                self.client.get(f"/api/v1/social/posts/?profile={self.friend.id}").data["count"], 0
            )

    def test_selected_story_expires_and_report_review_is_audited(self):
        Contact.objects.create(owner=self.owner, contact_user=self.friend)
        self.client.force_authenticate(self.owner)
        base = {"body": "A private moment", "audience": "selected"}
        self.assertEqual(
            self.post("stories/", {**base, "selected_ids": [str(self.outsider.id)]}).status_code, 400
        )
        result = self.post("stories/", {**base, "selected_ids": [str(self.friend.id)]})
        self.assertEqual(result.status_code, 201, result.data)
        ident = result.data["id"]
        self.client.force_authenticate(self.outsider)
        self.assertEqual(self.client.get(f"/api/v1/stories/{ident}/").status_code, 404)
        self.client.force_authenticate(self.friend)
        self.assertEqual(self.client.get(f"/api/v1/stories/{ident}/").data["selected_contacts_for_owner"], [])
        self.assertEqual(self.post(f"stories/{ident}/react/").status_code, 204)
        self.assertEqual(self.post(f"stories/{ident}/reply/", {"body": "Hello"}).status_code, 201)
        self.assertTrue(Message.objects.filter(sender=self.friend, body="Story reply: Hello").exists())
        report = self.post(
            "moderation/reports/",
            {
                "target_type": "story",
                "target_id": ident,
                "category": "privacy",
                "reason": "Submitted context",
            },
        )
        self.assertEqual(report.status_code, 201, report.data)
        rid = report.data["id"]
        self.assertNotIn("evidence", report.data)
        Story.objects.filter(pk=ident).update(expires_at=timezone.now() - timedelta(seconds=1))
        self.assertEqual(self.client.get(f"/api/v1/stories/{ident}/").status_code, 404)
        self.client.force_login(self.friend)
        self.assertEqual(self.client.get(f"/staff/reports/{rid}/").status_code, 302)
        self.client.force_login(self.staff)
        case = self.client.get(f"/staff/reports/{rid}/")
        self.assertEqual(case["Referrer-Policy"], "same-origin")
        self.assertContains(case, "A private moment")
        self.assertNotContains(case, self.friend.phone_number)
        decision = self.client.post(f"/staff/reports/{rid}/", {"action": "hide", "reason": "Reviewed case"})
        self.assertEqual(decision.status_code, 302)
        self.assertTrue(Story.objects.get(pk=ident).is_hidden)
        self.assertTrue(
            AuditEvent.objects.filter(actor=self.staff, target_id=rid, action="moderation.hide").exists()
        )

    def test_video_download_requires_poster_opt_in_and_current_audience_access(self):
        with tempfile.TemporaryDirectory() as directory, override_settings(MEDIA_ROOT=directory):
            clip = ContentMedia.objects.create(owner=self.owner, kind="video", file=video_fixture(directory))
            download_url = f"/api/v1/social/media/{clip.id}/download/"
            self.client.force_authenticate(self.owner)
            self.assertEqual(self.client.get(download_url).status_code, 404)
            post = self.post(
                "social/posts/",
                {
                    "body": "Test video",
                    "audience": "contacts",
                    "media_ids": [str(clip.id)],
                },
            )
            self.assertEqual(post.status_code, 201)
            self.assertIsNone(post.data["media"][0]["download_path"])
            url = f"/api/v1/social/posts/{post.data['id']}/"
            Contact.objects.create(owner=self.owner, contact_user=self.friend)
            self.client.force_authenticate(self.friend)
            self.assertEqual(self.client.get("/api/v1/" + post.data["media"][0]["path"]).status_code, 200)
            self.assertEqual(self.client.get(download_url).status_code, 404)
            self.assertEqual(self.client.patch(url, {"allow_video_downloads": True}).status_code, 403)

            self.client.force_authenticate(self.owner)
            enabled = self.client.patch(url, {"allow_video_downloads": True}, format="json")
            self.assertEqual(enabled.status_code, 200)
            self.assertEqual("/api/v1/" + enabled.data["media"][0]["download_path"], download_url)
            self.client.force_authenticate(self.outsider)
            self.assertEqual(self.client.get(download_url).status_code, 404)
            self.client.force_authenticate(self.friend)
            response = self.client.get(download_url)
            self.assertEqual(response.status_code, 200)
            self.assertEqual(response["Content-Type"], "video/mp4")
            self.assertEqual(response["Content-Disposition"], f'attachment; filename="echo-{clip.pk}.mp4"')
            self.assertEqual(response["Cache-Control"], "private, no-store")
            exported = b"".join(response.streaming_content)
            self.assertEqual(exported[4:8], b"ftyp")
            with clip.file.open("rb") as original:
                self.assertNotEqual(exported, original.read())

            self.client.force_authenticate(self.owner)
            self.assertEqual(
                self.client.patch(url, {"allow_video_downloads": False}, format="json").status_code, 200
            )
            self.client.force_authenticate(self.friend)
            self.assertEqual(self.client.get(download_url).status_code, 404)

    def test_story_video_download_stops_when_status_expires(self):
        with tempfile.TemporaryDirectory() as directory, override_settings(MEDIA_ROOT=directory):
            Contact.objects.create(owner=self.owner, contact_user=self.friend)
            story = Story.objects.create(
                owner=self.owner,
                expires_at=timezone.now() + timedelta(hours=1),
                allow_video_downloads=True,
            )
            media = ContentMedia.objects.create(
                owner=self.owner,
                story=story,
                kind="video",
                file=video_fixture(directory),
            )
            url = f"/api/v1/social/media/{media.id}/download/"
            self.client.force_authenticate(self.friend)
            self.assertEqual(self.client.get(url).status_code, 200)
            story.expires_at = timezone.now() - timedelta(seconds=1)
            story.save(update_fields=["expires_at"])
            self.assertEqual(self.client.get(url).status_code, 404)

    def test_follow_opt_out_blocks_new_follows_and_keeps_existing_unfollow(self):
        url = f"/api/v1/social/follow/{self.owner.id}/"
        self.client.force_authenticate(self.owner)
        privacy = "/api/v1/profiles/me/privacy/"
        # Default profile visibility is contacts-only. That must not prevent
        # a creator who accepts followers from building a follower audience.
        self.client.force_authenticate(self.friend)
        self.assertEqual(self.client.get(url).data, {"can_follow": True, "following": False})
        self.assertEqual(self.client.post(url).status_code, 200)

        self.client.force_authenticate(self.owner)
        self.assertEqual(
            self.client.patch(privacy, {"allow_followers": False}, format="json").data["allow_followers"],
            False,
        )
        self.client.force_authenticate(self.outsider)
        self.assertEqual(self.client.get(url).data, {"can_follow": False, "following": False})
        self.assertEqual(self.client.post(url).status_code, 403)
        self.client.force_authenticate(self.friend)
        self.assertEqual(self.client.get(url).data, {"can_follow": False, "following": True})
        self.assertEqual(self.client.delete(url).status_code, 200)
        self.assertFalse(Follow.objects.filter(author=self.owner).exists())

    def test_follower_visibility_and_metrics_are_private_and_deduplicated(self):
        Contact.objects.create(owner=self.owner, contact_user=self.friend)
        post = Post.objects.create(author=self.owner, audience="followers", body="Followers only")
        self.client.force_authenticate(self.friend)
        self.assertEqual(self.post(f"social/posts/{post.id}/activity/", {"event": "view"}).status_code, 404)
        self.assertEqual(self.post(f"social/follow/{self.owner.id}/").status_code, 200)
        self.assertEqual(self.client.get("/api/v1/social/posts/?feed=following").data["count"], 1)
        for _ in range(2):
            self.assertEqual(
                self.post(f"social/posts/{post.id}/activity/", {"event": "view"}).status_code, 204
            )
        self.assertEqual(self.client.get(f"/api/v1/social/posts/{post.id}/insights/").status_code, 403)
        self.client.force_authenticate(self.owner)
        metrics = self.client.get(f"/api/v1/social/posts/{post.id}/insights/").data
        self.assertEqual((metrics["views"], metrics["unique_viewers"]), (1, 1))
        BlockedUser.objects.create(blocker=self.owner, blocked=self.friend)
        self.client.force_authenticate(self.friend)
        self.assertEqual(self.client.get("/api/v1/social/posts/?feed=following").data["count"], 0)

    def test_message_report_keeps_only_the_chosen_message(self):
        chat = Conversation.get_or_create_direct(self.owner.id, self.friend.id)
        item = Message.objects.create(conversation=chat, sender=self.owner, body="Report this message")
        Message.objects.create(conversation=chat, sender=self.owner, body="Unrelated private message")
        data = {"target_type": "message", "target_id": str(item.id), "reason": "Harassment"}
        self.client.force_authenticate(self.outsider)
        self.assertEqual(self.post("moderation/reports/", data).status_code, 404)
        self.client.force_authenticate(self.friend)
        response = self.post("moderation/reports/", data)
        self.assertEqual(response.status_code, 201, response.data)
        evidence = Report.objects.get(pk=response.data["id"]).evidence
        self.assertEqual(evidence, {"text": "Report this message", "message_type": "text"})
        self.assertEqual(self.post("moderation/reports/", data).data["id"], response.data["id"])

    def test_mp4_upload_trims_transcodes_and_keeps_only_protected_cover(self):
        import subprocess
        from pathlib import Path

        from imageio_ffmpeg import get_ffmpeg_exe

        with tempfile.TemporaryDirectory() as directory, override_settings(MEDIA_ROOT=directory):
            source = Path(directory) / "example.mp4"
            subprocess.run(
                [
                    get_ffmpeg_exe(),
                    "-v",
                    "error",
                    "-f",
                    "lavfi",
                    "-i",
                    "color=c=red:s=192x108:r=12",
                    "-t",
                    "3",
                    "-c:v",
                    "libx264",
                    "-pix_fmt",
                    "yuv420p",
                    "-metadata",
                    "title=Private metadata",
                    str(source),
                ],
                check=True,
                timeout=20,
                capture_output=True,
            )
            self.client.force_authenticate(self.owner)
            response = self.client.post(
                "/api/v1/social/media/",
                {
                    "kind": "video",
                    "start": "0.5",
                    "end": "2.5",
                    "cover_time": "1",
                    "file": SimpleUploadedFile("sample.mp4", source.read_bytes(), "video/mp4"),
                },
                format="multipart",
            )
            self.assertEqual(response.status_code, 201, response.data)
            self.assertEqual(response.data["duration_seconds"], 2)
            sample = self.client.get("/api/v1/" + response.data["path"])
            self.assertEqual(sample["Content-Type"], "video/mp4")
            self.assertNotIn(b"Private metadata", b"".join(sample.streaming_content))
            cover = self.client.get("/api/v1/" + response.data["cover_path"])
            self.assertEqual(cover["Content-Type"], "image/jpeg")
            self.assertTrue(b"".join(cover.streaming_content))
            self.client.force_authenticate(self.friend)
            self.assertEqual(self.client.get("/api/v1/" + response.data["cover_path"]).status_code, 404)

    def test_email_only_staff_sign_in_grants_analytics_without_superuser_access(self):
        from django.core.cache import cache
        from django.test import Client

        cache.clear()
        account = get_user_model().objects.create_user(
            email="staff-owner@example.invalid", password="Local-test-password!", is_staff=True
        )
        account.user_permissions.add(Permission.objects.get(codename="view_community_analytics"))
        web = Client(enforce_csrf_checks=True)
        payload = {"identity": account.email, "password": "Local-test-password!"}
        sign_in = "/staff/sign-in/"
        self.assertEqual(web.post(sign_in, payload, secure=True).status_code, 403)
        form = web.get(sign_in, secure=True)
        self.assertContains(form, "Staff sign in")
        self.assertEqual(form["Referrer-Policy"], "same-origin")
        payload["csrfmiddlewaretoken"] = web.cookies["csrftoken"].value
        payload["next"] = "https://example.invalid/"
        self.assertEqual(
            web.post(sign_in, payload, secure=True, HTTP_ORIGIN="https://example.invalid").status_code,
            403,
        )
        self.assertEqual(web.post(sign_in, payload, secure=True, HTTP_ORIGIN="null").status_code, 403)
        response = web.post(sign_in, payload, secure=True, HTTP_REFERER="https://testserver/staff/sign-in/")
        self.assertRedirects(response, "/staff/")
        dashboard = web.get("/staff/content/", secure=True)
        self.assertEqual(dashboard.status_code, 200)
        self.assertEqual(dashboard["Referrer-Policy"], "same-origin")
        self.assertEqual(web.get("/staff/reports/", secure=True).status_code, 403)
        self.assertFalse(account.is_superuser)
