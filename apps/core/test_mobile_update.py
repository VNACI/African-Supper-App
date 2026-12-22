import io
import subprocess
import tempfile
import wave
from pathlib import Path
from unittest.mock import Mock
from uuid import uuid4

from botocore.utils import determine_content_length
from django.contrib.auth import get_user_model
from django.core.cache import cache
from django.core.files.uploadedfile import SimpleUploadedFile
from django.test import SimpleTestCase, override_settings
from imageio_ffmpeg import get_ffmpeg_exe
from PIL import Image
from rest_framework.test import APITestCase

from apps.contacts.models import Contact
from apps.groups.messages import copy_recording
from apps.notifications.models import Notification

API = "/api/v1/"


def wav_upload():
    buffer = io.BytesIO()
    with wave.open(buffer, "wb") as audio:
        audio.setparams((1, 2, 8000, 0, "NONE", "not compressed"))
        audio.writeframes(bytes(16000))
    return SimpleUploadedFile("voice.wav", buffer.getvalue(), content_type="audio/wav")


class MobileUpdateTests(APITestCase):
    @classmethod
    def setUpTestData(cls):
        cls.accounts = [
            get_user_model().objects.create_user(email=f"update{n}@example.test") for n in range(3)
        ]
        cls.owner, cls.member, cls.outsider = cls.accounts

    def setUp(self):
        cache.clear()
        self.client.force_authenticate(self.owner)

    def get(self, path):
        return self.client.get(API + path)

    def post(self, path, data=None, **kwargs):
        kwargs.setdefault("format", "json")
        return self.client.post(API + path, data or {}, **kwargs)

    def create_group(self, name, *, invite=True):
        created = self.post("groups/", {"name": name})
        self.assertEqual(created.status_code, 201)
        path = f"groups/{created.data['id']}/"
        if invite:
            self.post(path + "invite/", {"user_id": str(self.member.id)})
            self.client.force_authenticate(self.member)
            self.assertEqual(self.post(path + "accept/").status_code, 200)
            self.client.force_authenticate(self.owner)
        return path, created.data["id"]

    def test_reading_exact_direct_message_updates_its_notification(self):
        chat = self.post("messaging/conversations/", {"user_id": str(self.member.id)}).data
        endpoint = f"messaging/conversations/{chat['id']}/"
        message = self.post(endpoint + "messages/", {"body": "Exact message"}).data
        self.post(endpoint + "messages/", {"body": "Later message"})

        self.client.force_authenticate(self.member)
        compact = self.get("messaging/conversations/?compact=true").data["results"][0]
        self.assertEqual(compact["unread_count"], 2)
        self.assertEqual(compact["last_message"]["body"], "Later message")
        self.assertEqual(self.get("notifications/unread/").data["count"], 2)
        item = Notification.objects.get(user=self.member, target_id=message["id"])
        destination = self.get(f"notifications/{item.pk}/destination/").data["target"]
        self.assertEqual(destination["message_id"], message["id"])
        self.assertEqual(destination["id"], chat["id"])
        focus = self.get(endpoint + f"messages/?focus={message['id']}")
        self.assertEqual([m["id"] for m in focus.data["results"]], [message["id"]])
        self.assertEqual(self.post(endpoint + "read/", {"message_ids": [message["id"]]}).status_code, 200)
        self.assertEqual(self.get("notifications/unread/").data["count"], 1)
        self.assertFalse(self.post(f"notifications/{item.pk}/read/", {"open": True}).data["marked_read"])
        self.assertEqual(self.post("notifications/read-all/").data["marked_read"], 1)
        self.assertEqual(self.get("notifications/unread/").data["count"], 0)
        self.client.force_authenticate(self.outsider)
        self.assertEqual(self.get(f"notifications/{item.pk}/destination/").status_code, 404)
        self.assertEqual(self.get(endpoint + f"messages/?focus={message['id']}").status_code, 403)

    def test_group_forwarded_voice_is_playable_after_source_removal(self):
        origin, origin_id = self.create_group("Original")
        target, _ = self.create_group("Destination")
        with tempfile.TemporaryDirectory() as directory, override_settings(MEDIA_ROOT=directory):
            msg = self.post(origin + "messages/attachment/", {"file": wav_upload()}, format="multipart")
            self.assertEqual(msg.status_code, 201, msg.data)
            self.client.force_authenticate(self.member)
            data = {
                "source_kind": "group",
                "source_group": origin_id,
                "source_id": msg.data["id"],
                "client_id": str(uuid4()),
            }
            forwarded = self.post(target + "messages/forward/", data)
            self.assertEqual(forwarded.status_code, 201, forwarded.data)
            self.assertEqual(self.post(target + "messages/forward/", data).data["id"], forwarded.data["id"])
            private = self.post(
                origin + f"messages/{msg.data['id']}/forward/", {"recipient_user_id": str(self.outsider.id)}
            )
            self.assertEqual(private.status_code, 201, private.data)
            self.assertTrue(private.data["is_forwarded"])
            self.client.force_authenticate(self.owner)
            with self.captureOnCommitCallbacks(execute=True):
                self.assertEqual(
                    self.client.delete(API + origin + f"messages/{msg.data['id']}/").status_code, 204
                )
            self.assertTrue(forwarded.data["is_forwarded"])
            audio = self.client.get(forwarded.data["attachment"]["file_url"])
            self.assertTrue(b"".join(audio.streaming_content).startswith(b"RIFF"))
            self.client.force_authenticate(self.outsider)
            voice = self.client.get(private.data["attachment"]["file_url"])
            self.assertEqual(voice["Content-Type"], "audio/wav")
            self.assertIn('filename="attachment.wav"', voice["Content-Disposition"])
            self.assertTrue(b"".join(voice.streaming_content).startswith(b"RIFF"))
            self.assertEqual(self.post(target + "messages/forward/", data).status_code, 404)

    def test_group_muting_and_announcement_permissions(self):
        group, _ = self.create_group("Announcements")
        self.assertEqual(self.client.patch(API + group, {"admins_only_posting": True}).status_code, 200)
        self.client.force_authenticate(self.member)
        self.assertEqual(self.post(group + "messages/", {"body": "Cannot send"}).status_code, 403)
        self.assertEqual(self.client.patch(API + group + "preferences/", {"muted": True}).status_code, 200)
        self.client.force_authenticate(self.owner)
        self.post(group + "messages/", {"body": "No alert"})
        self.client.force_authenticate(self.member)
        self.assertEqual(self.get("notifications/unread/").data["count"], 0)
        self.client.patch(API + group + "preferences/", {"muted": False})
        self.client.force_authenticate(self.owner)
        posted = self.post(group + "messages/", {"body": "Alert"}).data
        self.client.force_authenticate(self.member)
        item = Notification.objects.get(
            user=self.member,
            kind="group_chat",
            target_type="group_message",
            target_id=posted["id"],
        )
        self.assertEqual(
            self.get(f"notifications/{item.pk}/destination/").data["target"]["message_id"], posted["id"]
        )
        self.post(group + "messages/read/", {"message_ids": [posted["id"]]})
        self.assertEqual(self.get("notifications/unread/").data["count"], 0)

    def test_story_viewers_deduplicate_and_are_visible_only_to_owner(self):
        Contact.objects.create(owner=self.owner, contact_user=self.member)
        item = self.post("stories/", {"body": "Hello", "audience": "contacts"})
        path = f"stories/{item.data['id']}/"
        self.client.force_authenticate(self.member)
        self.assertEqual(self.post(path + "view/").status_code, 204)
        self.assertEqual(self.post(path + "view/").status_code, 204)
        self.assertEqual(self.post(path + "react/").status_code, 204)
        self.assertEqual(self.get(path + "viewers/").status_code, 403)
        self.client.force_authenticate(self.owner)
        viewers = self.get(path + "viewers/").data["results"]
        self.assertEqual(len(viewers), 1)
        self.assertEqual(viewers[0]["person"]["user_id"], str(self.member.pk))
        self.assertTrue(viewers[0]["liked"])
        notification = Notification.objects.get(user=self.owner)
        self.assertEqual(
            self.get(f"notifications/{notification.pk}/destination/").data["target"]["id"], item.data["id"]
        )

    def test_video_filter_sticker_caption_and_custom_cover_render_into_media(self):
        with tempfile.TemporaryDirectory() as directory, override_settings(MEDIA_ROOT=directory):
            clip = Path(directory) / "fixture.mp4"
            subprocess.run(
                [
                    get_ffmpeg_exe(),
                    "-loglevel",
                    "error",
                    "-y",
                    "-f",
                    "lavfi",
                    "-i",
                    "color=c=green:s=256x320:d=1",
                    "-pix_fmt",
                    "yuv420p",
                    str(clip),
                ],
                check=True,
            )
            photo = io.BytesIO()
            Image.new("RGB", (100, 150), "red").save(photo, "PNG")
            upload = self.post(
                "social/media/",
                {
                    "kind": "video",
                    "start": "0",
                    "end": "1",
                    "file": SimpleUploadedFile("clip.mp4", clip.read_bytes(), "video/mp4"),
                    "video_filter": "mono",
                    "sticker": "heart",
                    "video_caption": "Greetings from Salone",
                    "cover": SimpleUploadedFile("cover.png", photo.getvalue(), "image/png"),
                },
                format="multipart",
            )
            self.assertEqual(upload.status_code, 201, upload.data)
            path = upload.data["path"]
            video = self.get(path)
            output = Path(directory) / "published.mp4"
            output.write_bytes(b"".join(video.streaming_content))
            image_path = Path(directory) / "frame.png"
            subprocess.run(
                [
                    get_ffmpeg_exe(),
                    "-loglevel",
                    "error",
                    "-y",
                    "-i",
                    str(output),
                    "-frames:v",
                    "1",
                    str(image_path),
                ],
                check=True,
            )
            with Image.open(image_path) as frame:
                r, g, b = frame.getpixel((10, 10))
                self.assertLess(max(r, g, b) - min(r, g, b), 4)
                self.assertTrue(any(r > 150 and g < 130 for r, g, b in frame.convert("RGB").getdata()))
            cover = self.get(upload.data["cover_path"])
            with Image.open(io.BytesIO(b"".join(cover.streaming_content))) as img:
                r, g, b = img.getpixel((10, 10))
                self.assertGreater(r - g, 170)


class StreamedVoiceTests(SimpleTestCase):
    def test_forwarding_handles_non_seekable_object_storage(self):
        class ReadOnlyStream(io.BytesIO):
            def seek(self, *args):
                raise io.UnsupportedOperation("seek")

        source = Mock(name="source", **{"open.return_value": ReadOnlyStream(b"RIFF-test")})
        source.name = "group-voice/test.wav"
        target = Mock()

        def save(filename, content, *, save):
            self.assertFalse(save)
            self.assertEqual(filename, "test.wav")
            self.assertEqual(content.content_type, "audio/wav")
            self.assertEqual(determine_content_length(content), 9)
            content.seek(0)
            self.assertEqual(content.read(), b"RIFF-test")

        target.save.side_effect = save
        self.assertEqual(copy_recording(source, target, "audio/wav"), 9)
