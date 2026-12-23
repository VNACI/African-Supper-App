import json
import re
from urllib.error import URLError
from urllib.request import Request, urlopen

from django.conf import settings
from django.contrib.auth import get_user_model
from django.core.management.base import BaseCommand, CommandError
from django.db import transaction
from django.utils import timezone

from apps.authentication.models import Device
from apps.notifications.models import AppReleaseState, Notification, NotificationPushDelivery

RELEASES_URL = "https://api.github.com/repos/VNACI/African-Supper-App/releases?per_page=100"
CACHE_KEY = "echo.latest_stable_android_release"


def latest_stable_release():
    request = Request(
        RELEASES_URL,
        headers={
            "Accept": "application/vnd.github+json",
            "User-Agent": "Echo-release-monitor",
        },
    )
    try:
        with urlopen(request, timeout=12) as response:
            releases = json.loads(response.read().decode("utf-8"))
    except (OSError, URLError, ValueError) as error:
        raise CommandError("Could not verify the official Echo release feed.") from error

    verified = []
    for release in releases if isinstance(releases, list) else []:
        if release.get("draft") is not False or release.get("prerelease") is not False:
            continue
        match = re.fullmatch(r"Echo Android build (\d{1,8})", release.get("name", ""))
        if not match:
            continue
        build = int(match.group(1))
        asset = next(
            (
                item
                for item in release.get("assets", [])
                if item.get("name") == "app-release.apk"
                and isinstance(item.get("digest"), str)
                and re.fullmatch(r"sha256:[a-f0-9]{64}", item["digest"])
                and item.get("state") == "uploaded"
                and isinstance(item.get("size"), int)
                and item["size"] > 0
                and isinstance(item.get("browser_download_url"), str)
                and item["browser_download_url"].startswith(
                    f"https://github.com/VNACI/African-Supper-App/releases/download/{release.get('tag_name')}/"
                )
            ),
            None,
        )
        if asset:
            verified.append((build, release.get("tag_name"), release.get("html_url")))
    return max(verified, default=None)


class Command(BaseCommand):
    help = "Notify Echo users when a new verified stable Android release is published."

    def handle(self, *args, **options):
        latest = latest_stable_release()
        if not latest:
            self.stdout.write("No verified stable Echo Android release found.")
            return

        build, tag, _url = latest
        message = f"Echo Android build {build} is available. Open this notification to visit the official download page."
        User = get_user_model()
        total = 0
        now = timezone.now()

        with transaction.atomic():
            state = AppReleaseState.objects.select_for_update().filter(key="stable_android").first()
            if state is None:
                state = AppReleaseState.objects.create(
                    key="stable_android",
                    build=getattr(settings, "ECHO_RELEASE_BASELINE_BUILD", 120),
                    tag="",
                )
            if build <= state.build:
                self.stdout.write("No new stable Echo release.")
                return

            user_ids = (
                User.objects.filter(is_active=True).values_list("id", flat=True).iterator(chunk_size=500)
            )
            batch = []
            for user_id in user_ids:
                batch.append(
                    Notification(
                        user_id=user_id,
                        kind="app_update",
                        text=message,
                        target_type="app_update",
                    )
                )
                if len(batch) == 500:
                    self._save_batch(batch, now)
                    total += len(batch)
                    batch = []
            if batch:
                self._save_batch(batch, now)
                total += len(batch)

            state.build = build
            state.tag = tag or ""
            state.save(update_fields=["build", "tag", "updated_at"])

        self.stdout.write(f"Queued build {build} update notices for {total} Echo accounts.")

    @staticmethod
    def _save_batch(notifications, now):
        Notification.objects.bulk_create(notifications, batch_size=500)
        if not getattr(
            settings, "PUSH_NOTIFICATIONS_ENABLED", getattr(settings, "REMINDER_PUSH_ENABLED", False)
        ):
            return
        ids_by_user = {item.user_id: item.pk for item in notifications}
        devices = Device.objects.filter(
            user_id__in=ids_by_user,
            is_revoked=False,
        ).exclude(push_token="")
        NotificationPushDelivery.objects.bulk_create(
            [
                NotificationPushDelivery(
                    notification_id=ids_by_user[device.user_id],
                    device_id=device.pk,
                    next_attempt_at=now,
                )
                for device in devices
            ],
            ignore_conflicts=True,
            batch_size=1000,
        )
