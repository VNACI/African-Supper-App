"""Render startup must retain production protections without SMS credentials."""

import os
import subprocess
import sys

from django.test import SimpleTestCase


class RenderSettingsTests(SimpleTestCase):
    def test_render_bootstrap(self):
        environment = {
            **os.environ,
            "DJANGO_SETTINGS_MODULE": "config.settings.render",
            "SANKOFA_SECRET_SEED": "test-only-generated-seed-never-use-in-production-1234",
            "RENDER_EXTERNAL_HOSTNAME": "sankofa-test.onrender.com",
            "PHONE_OTP_ENABLED": "False",
            "EMAIL_OTP_ENABLED": "False",
        }
        subprocess.run(
            [
                sys.executable,
                "-c",
                "from django.conf import settings as s; "
                "assert not s.DEBUG; "
                "assert s.SECURE_SSL_REDIRECT; "
                "assert len(s.SECRET_KEY) == 128; "
                "assert 'sankofa-test.onrender.com' in s.ALLOWED_HOSTS; "
                "assert '*' not in s.ALLOWED_HOSTS; "
                "assert s.MEDIA_ROOT == '/var/data/media'; "
                "assert not s.PHONE_OTP_ENABLED; "
                "assert not s.EMAIL_OTP_ENABLED; "
                "assert s.STORAGES['default']['BACKEND'] == 'django.core.files.storage.FileSystemStorage'; "
                "assert s.CACHES['default']['OPTIONS']['max_connections'] == 4; "
                "assert s.CACHES['default']['OPTIONS']['pool_class'] == 'redis.BlockingConnectionPool'; "
                "assert s.CHANNEL_LAYERS['default']['CONFIG']['hosts'][0]['max_connections'] == 8",
            ],
            env=environment,
            check=True,
            timeout=30,
            capture_output=True,
        )

    def test_missing_seed_fails_closed(self):
        environment = {**os.environ, "DJANGO_SETTINGS_MODULE": "config.settings.render"}
        environment.pop("SANKOFA_SECRET_SEED", None)
        result = subprocess.run(
            [sys.executable, "-c", "from django.conf import settings; print(settings.DEBUG)"],
            env=environment,
            timeout=30,
            capture_output=True,
        )
        self.assertNotEqual(result.returncode, 0)
        self.assertIn(b"Configure the Render-generated SANKOFA_SECRET_SEED", result.stderr)


class FreeHostingTests(SimpleTestCase):
    def test_upload_rejected_before_reading_body(self):
        from django.test import RequestFactory

        from apps.core.free_hosting import UploadGuardMiddleware

        middleware = UploadGuardMiddleware(lambda request: self.fail("Upload reached application"))
        response = middleware(
            RequestFactory().post(
                "/api/v1/upload/", data=b"test", content_type="multipart/form-data; boundary=test"
            )
        )
        self.assertEqual(response.status_code, 503)
        self.assertIn(b"storage_unavailable", response.content)

    def test_json_messages_still_work(self):
        from django.http import HttpResponse
        from django.test import RequestFactory

        from apps.core.free_hosting import UploadGuardMiddleware

        middleware = UploadGuardMiddleware(lambda request: HttpResponse(status=201))
        self.assertEqual(
            middleware(
                RequestFactory().post("/api/v1/messages/", data="{}", content_type="application/json")
            ).status_code,
            201,
        )

    def test_storage_rejects_non_http_writes(self):
        from django.core.exceptions import PermissionDenied
        from django.core.files.base import ContentFile

        from apps.core.free_hosting import DisabledUploadStorage

        with self.assertRaises(PermissionDenied):
            DisabledUploadStorage(location="/tmp/sankofa-free-test").save("test.txt", ContentFile(b"private"))


class PrivateMediaConfigurationTests(SimpleTestCase):
    def environment(self):
        environment = {
            **os.environ,
            "DJANGO_SETTINGS_MODULE": "config.settings.render_free",
            "SANKOFA_SECRET_SEED": "test-only-generated-seed-never-use-in-production-1234",
            "PHONE_OTP_ENABLED": "False",
            "EMAIL_OTP_ENABLED": "False",
        }
        for key in list(environment):
            if key.startswith("MEDIA_S3_") or key == "MEDIA_STORAGE_ENABLED":
                del environment[key]
        return environment

    def test_uploads_remain_disabled_by_default(self):
        subprocess.run(
            [
                sys.executable,
                "-c",
                "from django.conf import settings as s; "
                "assert s.STORAGES['default']['BACKEND'].endswith('DisabledUploadStorage'); "
                "assert 'apps.core.free_hosting.UploadGuardMiddleware' in s.MIDDLEWARE",
            ],
            env=self.environment(),
            check=True,
            capture_output=True,
            timeout=30,
        )

    def test_enabled_without_credentials_fails_closed(self):
        result = subprocess.run(
            [sys.executable, "-c", "from django.conf import settings; print(settings.DEBUG)"],
            env={**self.environment(), "MEDIA_STORAGE_ENABLED": "True"},
            capture_output=True,
            timeout=30,
        )
        self.assertNotEqual(result.returncode, 0)
        self.assertIn(b"MEDIA_S3_ENDPOINT", result.stderr)

    def test_complete_configuration_enables_private_storage(self):
        environment = {
            **self.environment(),
            "MEDIA_STORAGE_ENABLED": "True",
            "MEDIA_S3_ENDPOINT": "https://storage.example.test",
            "MEDIA_S3_REGION": "eu-central-1",
            "MEDIA_S3_BUCKET": "private-test",
            "MEDIA_S3_ACCESS_KEY": "test-key",
            "MEDIA_S3_SECRET_KEY": "test-secret",
        }
        subprocess.run(
            [
                sys.executable,
                "-c",
                "from django.conf import settings as s; "
                "assert s.STORAGES['default']['BACKEND'].endswith('PrivateMediaStorage'); "
                "assert 'apps.core.free_hosting.UploadGuardMiddleware' not in s.MIDDLEWARE",
            ],
            env=environment,
            check=True,
            capture_output=True,
            timeout=30,
        )
