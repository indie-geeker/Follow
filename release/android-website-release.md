# Android website release

Follow for Android is distributed from the product website rather than Google Play. Every public APK must be release-signed, served over HTTPS, and listed in the website download manifest with its exact size and SHA-256 digest.

## One-time publisher setup

1. Replace the placeholder `com.follow.follow` application ID with the final publisher-owned reverse-DNS identifier before the first public release. Never change it after users install the app.
2. Create a production signing keystore outside the repository. Keep an encrypted backup and record the alias securely; losing the key prevents trustworthy in-place upgrades.
3. Copy `follow/android/key.properties.example` to `follow/android/key.properties` and fill in the external keystore path and credentials. Both the properties file and common keystore extensions are ignored by Git.

Do not use a debug key, a disposable verification key, or credentials stored in CI logs for a public build.

## Build and verify

From the repository root:

```bash
scripts/release/build-android-release.sh
```

The script refuses to build without `android/key.properties`, builds the release APK, verifies its signature with Android SDK `apksigner`, prints the signing certificate details, and prints the SHA-256 digest. Save those outputs with the release record.

Before publication, also verify:

- `pubspec.yaml` has a user-visible version and a monotonically increasing build number, for example `0.1.0+1`.
- The APK certificate matches the certificate used for every previous public Android release.
- A clean physical Android device can install the APK from the HTTPS website.
- An existing installation signed with the production key upgrades without data loss.
- Invite links, login, streaming, background playback, headset controls, downloads, and logout work against the public HTTPS family server.
- The website `downloads.json` entry has the final HTTPS URL, byte size, and SHA-256 digest, and `scripts/release/verify-download-manifest.mjs` passes against the staged files.

## Release stop conditions

Do not publish when the application ID is still a placeholder, the signing certificate differs from the established production certificate, signature verification fails, the manifest digest differs, HTTP or user-installed CA trust is required, or physical-device upgrade and playback checks have not been recorded.
