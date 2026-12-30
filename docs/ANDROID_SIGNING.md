# Android Release Signing

Sticker Foundry can build a signed release APK when signing environment variables are provided.

The Android package identity is:

```kotlin
applicationId = "com.stickerfoundry.app"
```

The WhatsApp `ContentProvider` authority is generated from that ID as `com.stickerfoundry.app.stickercontentprovider`.

## Create A Keystore

```bash
keytool -genkeypair \
  -v \
  -keystore sticker-foundry-release.keystore \
  -alias stickerfoundry \
  -keyalg RSA \
  -keysize 4096 \
  -validity 10000
```

Store the keystore outside git.

## Build A Signed APK

```bash
export ANDROID_KEYSTORE_PATH=/secure/path/sticker-foundry-release.keystore
export ANDROID_KEYSTORE_PASSWORD=replace-me
export ANDROID_KEY_ALIAS=stickerfoundry
export ANDROID_KEY_PASSWORD=replace-me

cd apps/client
flutter build apk --release
```

The signed APK is written under:

```text
apps/client/build/app/outputs/flutter-apk/
```

## GitHub Actions Secrets

Store these as repository secrets:

- `ANDROID_KEYSTORE_BASE64`
- `ANDROID_KEYSTORE_PASSWORD`
- `ANDROID_KEY_ALIAS`
- `ANDROID_KEY_PASSWORD`

The Release workflow decodes the keystore, sets `ANDROID_KEYSTORE_PATH`, and builds the signed release APK. When no keystore is configured it publishes an explicitly named debug APK. A debug APK cannot replace an installation signed with a release key.

## Updates Inside The App

Signed builds look for `sticker-foundry-android.apk` in the latest GitHub release and check its size and SHA-256 digest before installing. Android then accepts it only when it is signed with the same key as the installed app and has a higher version code. Keep the keystore and its passwords backed up: without them, existing installations can never be updated. A release that only has the debug APK is not offered, and debug builds do not look for updates.

To try the flow with a local feed, build with `--dart-define UPDATE_FEED=http://host/latest`, serving JSON in the format of the GitHub release API.
