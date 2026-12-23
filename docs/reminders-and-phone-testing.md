# Reminders, nearby listings and Android testing

## Implemented in this change

- Long-press a chat, group or marketplace listing to create a private linked reminder.
- Long-press a message for a bottom-sheet action menu. Direct messages retain reply,
  forward, reactions and permitted edits/deletes; group messages offer copy and reminder.
- Visible message menus and the chat header alarm provide alternatives to long-press.
- Reminder quick times, local-time date picker, completion, rescheduling and deletion.
- Links resolve against current membership, ownership, blocks and message deletion.
  They open the conversation (not a guaranteed scroll to an old message) or listing.
  Message bodies are never copied into reminder records.
- Marketplace text search, optional trading-area filtering and nearest-first ordering
  using approximate public trading coordinates. No GPS permission or device tracking.
  Coordinates are optional and limited to two decimal places. Nearby search explicitly
  excludes unlocated listings. Distances are straight-line estimates, not road routes.
- Android device notification opt-in/opt-out with Firebase configuration gating and
  generic notification content for chat, group, Community, Marketplace and system events.
  Firebase SDK initialization occurs only after consent.
- A separate idempotent FCM queue for new inbox notifications, with generic lock-screen
  text and bounded retries. Stable Android releases are checked by `notify_app_updates`;
  newly published builds create an in-app update notice and device push for registered users.
- A server-side push queue with bounded retry and session-revocation checks.

## Deployment requirements

Run migrations, then schedule these commands against the same production database:

```
python manage.py deliver_reminders
python manage.py send_reminder_push
python manage.py send_notification_push
python manage.py notify_app_updates  # every 5 minutes; baseline defaults to build 120
```

In-app delivery is available without Firebase. To enable Android push:

1. Install `requirements-push.txt` on the worker.
2. Set `GOOGLE_APPLICATION_CREDENTIALS` to a server-only service-account credential
   file with permission to send FCM messages. Never commit the file or put it in Flutter.
3. Enable the project's FCM HTTP v1 service and set `PUSH_NOTIFICATIONS_ENABLED=true` (or keep the legacy `REMINDER_PUSH_ENABLED=true` flag for reminder-only rollout).
4. Configure repository Actions variables `ECHO_FIREBASE_API_KEY`, `ECHO_FIREBASE_APP_ID`,
   `ECHO_FIREBASE_SENDER_ID` and `ECHO_FIREBASE_PROJECT_ID` for the registered Android app.
   Also store the base64-encoded matching `google-services.json` as the Actions secret
   `ECHO_FIREBASE_ANDROID_JSON_BASE64`. The signed Android workflow installs the native
   Firebase configuration and passes the client values as build-time defines. Missing
   values leave device push unavailable in that build; they must never be replaced with
   service-account credentials.
5. The Android manifest must include INTERNET and POST_NOTIFICATIONS permissions,
   and `firebase_messaging_auto_init_enabled=false` plus
   `firebase_analytics_collection_enabled=false` metadata under application.
   The CI workflow adds the metadata; firebase_messaging merges its notification permission.
6. Sign in and explicitly enable Echo device notifications from the Notifications inbox.
   Test allowed/denied permissions, foreground/background/terminated delivery, token
   rotation, logout and device revocation.

FCM receives the device registration, a generic alert and opaque notification routing
identifiers only; message bodies, sender identities, reminder titles and private content
are never sent. Tapping an OS notification opens Echo; open the Notifications inbox to
view the private notification. Update notices open the official website's download page.
The in-memory login session may require signing in again after process termination.
Push delivery is best effort, not an alarm guarantee. Failed sends retry up to five
attempts. A crash after provider acceptance but before recording success can resend;
Android collapse/tag values reduce duplicate visible alerts. Pending alerts are
cancelled on reschedule, completion or deletion. Already delivered OS alerts cannot
be recalled. Purge old successful/exhausted queue rows according to retention policy.
Revocation prevents future worker sends; a send already accepted by FCM can arrive.
This change has no iOS/web push implementation and has not been tested against a
real Firebase project or a physical phone.

## Test APK

GitHub Actions → Flutter → Artifacts → `sankofa-android-debug-unconfigured`.
Download the ZIP while signed into GitHub with repository access, extract
`app-debug.apk`, and install on Android after allowing installs from that source.
This is a debug build for private testing, not a store release.

The default CI artifact intentionally contains no server URL or Firebase identifiers.
It can display sign-in but cannot authenticate or test backend operations. Build with
`--dart-define=API_BASE_URL=https://YOUR_SERVER/api/v1/` after deploying the Django
backend from this same repository. A second backend repository is not needed.

## Deferred expansion

Video publishing enhancements and creator payouts remain outside the active UI scope.
Preserve the agreed intended split: receiver 70%, Sankofa 20%, creator pool 10%.
The pool is shared equally PER QUALIFYING VIDEO, not per creator, with quality and
anti-fraud qualification rather than likes alone. Reward period, thresholds and the
fee/refund calculation basis must be specified before a settlement implementation.
No creator earnings, fake balances or automatic payouts are enabled by this change.
