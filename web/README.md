# Echo web distribution

The existing Render service serves the public guide at `/` and the production Flutter client at `/app/`. Django continues to handle `/api/v1/`, staff routes and private media. The public directory contains only browser release assets.

## Updating the website

The `Flutter` GitHub Actions workflow compiles the Flutter app from `mobile/` on every successful push to `main`, builds it with `--base-href=/app/` and `--pwa-strategy=none`, applies Echo web branding, and synchronizes the build into `web/public/app/`. It regenerates gzip siblings for `main.dart.js` and `assets/NOTICES`. The workflow commits the generated browser bundle so the existing website deployment can serve it. Pull requests only compile and test; they do not publish.

The workflow reads the API endpoint from the repository variable `ECHO_API_BASE_URL`. Until the Oracle API is configured, the fallback remains the currently documented Render API URL. Set the variable to the final HTTPS API base (including `/api/v1/`) when the Oracle deployment is ready; do not rebuild the web app with a placeholder or an unverified endpoint.

The browser app intentionally uses `--pwa-strategy=none`: the web shell remains installable through its manifest, but there is no offline service worker. Keep the web shell's cache policy explicit and never cache authenticated API or media responses.

## Android release publication

Signed Android builds are created from `main` as draft releases. The reusable emulator workflow must successfully install the APK and complete its slow-network checks before the release workflow publishes it. The website's release checker reads published, digest-verified assets from this repository. A failed verification leaves the candidate as a draft and does not replace the last published download.

## Deployment verification

After the existing website service deploys, verify the guide at `/`, the Flutter client at `/app/`, its JavaScript bundle, and `/api/v1/health/`. Confirm account requests through the browser release. Keep Android verification separate from browser verification.

The app and API should be served on the same origin where possible. Otherwise configure the backend's exact CORS allowlist for the frontend origin and proxy WebSocket upgrades to ASGI. Do not cache API/media responses, and redact query strings from access logs because the socket protocol uses short-lived access tokens during its handshake.
