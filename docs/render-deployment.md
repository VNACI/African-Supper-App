# Free Echo testing: Render + Neon

This configuration is for testing, not a production launch. The user has requested no paid hosting. The root `render.yaml` now contains only a **free Render web service** and **free Key Value cache**. It creates no paid database, upload disk, worker or cron job. Do not apply the earlier paid configuration.

## Live test deployment — November 2, 2026

Created directly through the connected Render and Neon tools with the user's explicit permission to store database credentials and the Django signing seed in Render's environment settings. No credentials are committed here.

- Render workspace: Archibald's workspace (`tea-dbithq7b9u1s73cfkh20`).
- Free API service: `srv-dbjvatqjnfac73955ps0` — https://sankofa-connect-api.onrender.com
- Successful deploy: `dep-dbjvau2jnfac73955qog`, application commit `259334aac96a49a26e229098380312d3100a4cb3`.
- Free Redis cache: `red-dbjv9t8u01pc738jriig`, Frankfurt, external IP allow list empty.
- Neon project: `young-cloud-12284776` (`sankofa-connect-test`), PostgreSQL 17, AWS Frankfurt, in Archibald's Free organization.

The public `/api/v1/health/` returned HTTP 200 with database and cache healthy. The GitHub Deployment smoke check independently confirmed health and HTTP 401 on unauthenticated `/api/v1/auth/me/`. This verifies readiness and the authentication boundary, not every feature or physical phone behaviour.

These resources are managed directly, **not by an applied Blueprint**. `render.yaml` is a reference for recreating the free setup. Do not apply it blindly over this deployment or create duplicate services. Preserve the existing environment values when making changes. Auto-deploy is off; source changes require an explicit deploy after review.

The service uses native Python 3.13, installs `requirements-render.txt`, and collects static assets. Startup applies migrations and seeds country/role reference data before starting Daphne. No demo users, passwords or chats were seeded. PostgreSQL uses the Neon TLS connection string; Redis is internal. The shared secret seed must stay stable across deploys.

The Flutter CI builds now include `API_BASE_URL=https://sankofa-connect-api.onrender.com/api/v1/`. Download the `sankofa-android-debug-test` artifact from a successful Flutter run. Artifacts expire after seven days; old `unconfigured` artifacts still cannot connect. The API root is not a frontend webpage; use the health path to check backend readiness.

## Test limitations

- Free Render sleeps after inactivity; first access can be slow. This is not dependable always-on messaging infrastructure.
- Private Neon media storage is enabled as of November 4. Direct-chat photo and voice-note uploads/downloads passed live verification. Group attachments remain out of scope.
- Reminder records and shared invitations remain usable. **Automatic background reminder delivery is not configured** because this setup has no paid cron/worker. Manual test delivery can run against the test database. Do not promise scheduled push alerts.
- Firebase push, SMS/email OTP and money transfers remain disabled. The generic `send_notification_push` command is available for a production scheduler; enable `PUSH_NOTIFICATIONS_ENABLED` only after Firebase service-account credentials are configured, and schedule the command every minute. The free Render Blueprint intentionally creates no cron/worker, so it does not deliver background push notifications.
- Free Redis is a small non-persistent cache; cache/presence/rate-limit state can reset. Durable account/chat/reminder records belong in Neon.
- Neon and Render have free usage quotas. Keep free plans and confirm billing/spend settings before use; no promise of unlimited capacity is made.
- Email-only password recovery and production retention/deletion scheduling still need completion before broad public launch.

Before inviting more testers, verify `/api/v1/health/`, signup/login, two-user text chat, groups, shared reminder invitations and family permissions. Live direct-chat uploads are verified. Physical-phone microphone/playback still need device testing; push remains disabled.

## Validation

The free Blueprint is checked against Render's published JSON Schema. Local tests verify production settings, missing-secret rejection, explicit upload refusal, and continued JSON requests. Full CLI platform validation requires separate CLI authentication; the connected Render plugin does not authenticate the local CLI. Render will also validate the Blueprint before creating resources.

## Private media update (deployed November 4, 2026)

The `sankofa-private-media` Neon bucket is private in the existing Frankfurt
project. Following explicit user approval, its dedicated storage credential was
saved in Render environment settings and `MEDIA_STORAGE_ENABLED=True` was set.
Application commit `7118b305cdcea827a03d961f4e26b1f89bd9c8b1` is deployed.
Live synthetic tests verified photo sanitization, voice-note byte roundtrip,
recipient downloads, outsider/anonymous denial, and denial after message deletion.
Test attachments were deleted and all three temporary accounts deactivated.
The 261-test backend suite passed locally and in PostgreSQL CI; Android/web builds passed.
No secrets are committed to the repository or included in the Flutter build.

Configure the existing Render service with `MEDIA_S3_ENDPOINT`, `MEDIA_S3_REGION`,
`MEDIA_S3_BUCKET`, `MEDIA_S3_ACCESS_KEY`, and `MEDIA_S3_SECRET_KEY`; then set
`MEDIA_STORAGE_ENABLED=True` and deploy the tested branch. Incomplete settings
fail startup; the default continues to reject uploads. Do not remove the guard
without connecting durable storage. To disable new uploads again, remove the
flag and redeploy (stored objects remain in Neon).

The storage adapter uses SigV4 and path-style addressing. It never returns a
public object URL; authenticated Django downloads retain chat membership and
message deletion checks. UUID keys hide original filenames. Chat photos and
avatars are decoded and re-encoded as JPEG with EXIF/GPS metadata removed,
resized to 1600 pixels (avatars 800). Animated images become still photos.
Photo uploads remain capped at 8 MB; profile photos at 5 MB. In-app voice notes
are mono PCM WAV, up to 60 seconds; the server verifies the WAV structure,
complete audio data and duration. Other imported audio formats retain MIME/size
validation and are not decoded by the backend. Existing document/video uploads
retain their current validation; malware scanning is not provided.

Neon documentation checked November 2 lists 5 GB free object storage per project,
with a shared 5 GB monthly transfer allowance. This is a limited test deployment;
provider quota exhaustion can interrupt uploads/downloads. No paid plan was enabled.
Sources: https://neon.com/docs/storage/overview and https://neon.com/pricing.

Group media uploads remain out of scope. Automatic reminder delivery, push,
OTP and financial settlement remain disabled. Physical-device microphone and
playback testing remains necessary after installing the Android build.
