# Release process

## 1. Create an upload key (once)
```bash
keytool -genkeypair -v -keystore snappdf-upload.jks -alias upload \
  -keyalg RSA -keysize 4096 -validity 10000
```
Store the keystore and passwords in a password manager. Never commit them (`*.jks` and `key.properties` are git-ignored). Enrol in Play App Signing so Google holds the app signing key and this is only the upload key.

## 2. Local signed build
Create `android/key.properties`:
```
storeFile=/absolute/path/to/snappdf-upload.jks
storePassword=...
keyAlias=upload
keyPassword=...
```
Then:
```bash
flutter build appbundle --release      # build/app/outputs/bundle/release/app-release.aab
flutter build apk --release --split-per-abi
```
Without signing configuration the release build falls back to the debug key so it can be run locally. Such a build must never be uploaded.

## 3. CI signed build
Add repository secrets: `SNAPPDF_KEYSTORE_BASE64` (`base64 -w0 snappdf-upload.jks`), `SNAPPDF_KEYSTORE_PASSWORD`, `SNAPPDF_KEY_ALIAS`, `SNAPPDF_KEY_PASSWORD`.
Push a tag `vX.Y.Z` or run the **Release build** workflow manually. It fails if any secret is missing or if the output is signed with the debug key, then uploads the AAB and APKs as artifacts.

## 4. Before uploading to Play
- Bump `version:` in `pubspec.yaml`. The build number (after `+`) must be higher than the last upload in Play Console (8005 was the first closed-testing build, so 1.0.1 uses 8006).
- The application ID is `com.techtyphoon.snappdf`, which is what Google Play has published and is permanent. The Kotlin namespace `com.snappdf.pro` is separate and does not need to match.
- Sign with the same upload key as the earlier uploads, or Play Console rejects the bundle.
- Run the full test suite, including `connectedDebugAndroidTest` and `integration_test`, on physical devices.
- Prepare the store listing, screenshots and a privacy policy URL. Review the current Google Play Data safety form against the app and all SDK behavior. PDF/image processing is on-device, but Google ML Kit can collect and send diagnostic and usage metrics. Check [ML Kit Android data disclosure](https://developers.google.com/ml-kit/android-data-disclosure) and the scanner dependencies before declaring collection or sharing status; the release manifest alone does not establish no data collection.
- Check that the release manifest has no network or storage permissions (CI does this with `aapt2 dump permissions`).
