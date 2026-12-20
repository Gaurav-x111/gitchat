# GitChat Release Signing & Distribution

This document covers sideload/release signing hygiene for the Android client. It contains templates only — never commit real keystores, passwords, or `android/key.properties`.

## 1. Generate a permanent release keystore

```bash
keytool -genkeypair -v \
  -keystore ~/secure/gitchat-release.jks \
  -alias gitchat-release \
  -keyalg RSA -keysize 4096 -validity 10000 \
  -storepass '<STRONG_STORE_PASSWORD>' \
  -keypass '<STRONG_KEY_PASSWORD>' \
  -dname "CN=GitChat, OU=Mobile, O=GitChat, L=, ST=, C="
```

Copy `apps/client/android/key.properties.example` to `apps/client/android/key.properties` and fill in the real values (absolute path recommended). Both `android/key.properties` and `*.jks`/`*.keystore` are gitignored.

**Back up the keystore and its passwords offline in at least two secure locations.** Losing the keystore means you can never sign an update that Android accepts over the installed release build.

Store the same values as GitHub Actions secrets for `.github/workflows/android-release.yml`:
`ANDROID_KEYSTORE_BASE64` (base64 of the `.jks` file), `ANDROID_KEYSTORE_PASSWORD`, `ANDROID_KEY_ALIAS`, `ANDROID_KEY_PASSWORD`.

## 2. Uninstall debug-signed builds before installing a release build

Debug builds are signed with the machine-local Android debug keystore. Android refuses to update an installed package when the signing certificate changes. Before installing a release-signed APK, uninstall any existing debug-signed GitChat build (`adb uninstall com.example.gitchat` or Settings → Apps → GitChat → Uninstall). This clears local app data, including app lock settings and local message caches.

## 3. Change `applicationId` before public distribution

`applicationId` is currently `com.example.gitchat`, matching the existing Firebase `google-services.json`. Before public distribution, choose a permanent reverse-domain id (for example `com.yourdomain.gitchat`), update `android/app/build.gradle.kts` and the `namespace`, then download the matching Firebase Android config and replace `android/app/google-services.json`. Do not silently change the applicationId while keeping the old `google-services.json` — Firebase registration and Google Play identity must match the final package name.

## 4. Android Developer Verification readiness

Android Developer Verification enforcement began September 30, 2026 for participating stores in Brazil, Indonesia, Singapore, and Thailand, and expands globally in 2027; an advanced flow is available for power users installing sideloaded apps. Before distributing builds:

1. Register the **permanent package name** (`applicationId`) and the **release signing key SHA-256 fingerprint** in Google Play Console / Android Developer Console.
2. Compute the certificate fingerprint: `keytool -list -v -keystore ~/secure/gitchat-release.jks -alias gitchat-release` and copy the SHA-256 value.
3. Keep APK signing keys stable; rotating keys requires the advanced/updated registration flow.
4. For sideloaded test builds, expect Android's install confirmation ("Install unknown apps" / Developer Verification) and follow the on-device verification prompts. Never ask users to bypass verification of a mismatched signing key.

## 5. SDK and permission hygiene

- Keep `targetSdk` within two versions of the latest Android release (update Flutter/Android Gradle settings as needed).
- Do not add restrictive permissions such as `READ_SMS`/`RECEIVE_SMS`, `BIND_ACCESSIBILITY_SERVICE`, or `BIND_NOTIFICATION_LISTENER_SERVICE`.
- The only installer-related permission is `REQUEST_INSTALL_PACKAGES`, used by the in-app updater's `PackageInstaller` flow.
- Keep `TURN_PROVIDER=stun` and `GIF_PROVIDER=none` zero-cost defaults; do not embed paid service secrets in the client.
