<p align="center">
  <img src="assets/brand/sticker-foundry-icon.png" alt="Sticker Foundry" width="120">
</p>

<h1 align="center">Sticker Foundry</h1>

<p align="center">
  <strong>A self-hosted workspace for making, organizing and sharing sticker packs.</strong><br>
  Create static and animated stickers, edit them on the image, work with your team and add packs to WhatsApp on Android.
</p>

<p align="center">
  <a href="https://github.com/saitatter/sticker-foundry/actions/workflows/tests.yml"><img src="https://github.com/saitatter/sticker-foundry/actions/workflows/tests.yml/badge.svg?branch=main" alt="Tests"></a>
  <a href="https://github.com/saitatter/sticker-foundry/releases"><img src="https://img.shields.io/github/v/release/saitatter/sticker-foundry?label=release&color=00696e" alt="Latest release"></a>
  <img src="https://img.shields.io/badge/platforms-Android%20%7C%20Windows%20%7C%20macOS%20%7C%20Linux%20%7C%20Web-2563eb" alt="Platforms">
  <a href="https://flutter.dev"><img src="https://img.shields.io/badge/Flutter-3.50.4-02569B?logo=flutter&logoColor=white" alt="Flutter 3.50.4"></a>
  <a href="https://www.python.org/"><img src="https://img.shields.io/badge/Python-3.13-3776AB?logo=python&logoColor=white" alt="Python 3.13"></a>
  <a href="LICENSE"><img src="https://img.shields.io/badge/license-MIT-16a34a" alt="License: MIT"></a>
</p>

<p align="center">
  <a href="https://github.com/saitatter/sticker-foundry/releases/latest"><strong>Download Latest Release</strong></a> ·
  <a href="CHANGELOG.md">What's New</a> ·
  <a href="docs/DEPLOY_SERVER.md">Server Guide</a>
</p>

<p align="center">
  <img src="docs/screenshots/pack.png" alt="A sticker pack with its tray icon and numbered sticker grid" width="100%">
</p>

---

## Why Sticker Foundry?

- **From any source** - Start with a photo, selfie, file, video clip, plain text or a sticker you already have.
- **A real editor** - Crop, cut out, draw, add text and emoji, adjust colors and outline, with undo and a before/after view.
- **Clean cutouts** - Draw around the subject by hand, or let a server with the AI option cut out the person for you.
- **Ready for WhatsApp** - Packs are checked before export, then imported on Android as static or animated stickers.
- **Made for teams** - Share packs with roles, invitations, comments and review approvals, or publish them for everyone.
- **Your server, your files** - Host it yourself with Docker and keep packs available offline on your devices.

---

## Inside the App

### Edit on the image
Every tool works directly on the sticker. Cut freehand with a magnifier, crop to a shape, style text, place emoji and refine edges with Erase and Restore.

![Sticker editor with the tools on the left and a cat sticker on a transparent canvas](docs/screenshots/editor.png)

### Start from anything
Pick an image, take a photo, reuse a sticker from your library or begin with text only. Animated packs also accept MP4, MOV and WebM clips.

![Panel with the available sticker sources](docs/screenshots/sources.png)

### Keep packs in order
Search, filter, sort and clone packs, and copy or move stickers between them. Import folders of existing stickers or `.wastickers` files; identical files are skipped in folder imports.

![Library with sticker packs](docs/screenshots/library.png)

### Arrange on your phone
Hold and drag a sticker to preview the new order live. It saves when you let go.

<p align="center">
  <img src="docs/screenshots/pack-phone.png" alt="The same pack in the three-column phone layout" width="300">
</p>

---

## Download & Install

Get the latest build from the **[Releases page](https://github.com/saitatter/sticker-foundry/releases/latest)**, then connect it to your server's API URL, for example `https://stickers.example.com/api/`:

| Platform | Release asset |
| --- | --- |
| **Android** | `sticker-foundry-android.apk`, or `sticker-foundry-android-debug.apk` when release signing is unavailable |
| **Windows** (`x64`) | `sticker-foundry-windows.zip` |
| **macOS** (untested) | `sticker-foundry-macos.zip`; it can arrive after the other downloads |
| **Linux** (`x64`) | `sticker-foundry-linux.tar.gz` |
| **Web** | Served by the Docker web service, or `sticker-foundry-web.tar.gz` |
| **Server** | `sticker-foundry-server-package.tar.gz` with the source and Docker files |

After the first install, the signed Android app updates itself: it asks GitHub for the latest release on start, which you can turn off in Settings. The macOS app is not notarized, so macOS may block it on first start. There is no prebuilt iOS app. WhatsApp import works on Android only.

## Run the server

Install Docker Compose, copy `.env.example` to `.env`, set unique PostgreSQL and JWT secrets, then run:

```sh
docker compose up -d --build
```

Open http://localhost:8080. The first registered account becomes administrator.

To add AI background removal, include the optional service. Simple background removal works without it:

```sh
docker compose -f docker-compose.yml -f docker-compose.ai.yml up -d --build
```

For HTTPS, email and published images, follow the [server guide](docs/DEPLOY_SERVER.md).

> [!IMPORTANT]
> Databases from 2.0.0 are upgraded in place when the server starts; back up first and update the apps together with the server. Version 1 databases and apps are not supported, so use a new database and separate media storage.

## Help

- **WhatsApp does not accept a pack:** open **Overview** in the pack to see what is missing, then check the [WhatsApp notes](docs/WHATSAPP_VALIDATION.md).
- **WhatsApp stickers do not appear in the folder import:** WhatsApp does not share its whole collection with other apps. Copy the files to an accessible folder such as Downloads.
- **Android refuses to install a new version:** versions up to 2.1.0 were signed differently. Uninstall the app once, install the latest APK and sign in again; packs stay on the server.
- **Anything else:** open an [issue](https://github.com/saitatter/sticker-foundry/issues).

---

## Documentation

- [Server deployment](docs/DEPLOY_SERVER.md), [reverse proxy](docs/REVERSE_PROXY.md) and [production checklist](docs/PRODUCTION_CHECKLIST.md)
- [WhatsApp validation](docs/WHATSAPP_VALIDATION.md)
- [Architecture](docs/architecture.md)
- [Development](docs/development.md) and [Android automation](docs/testing.md)
- [Android signing](docs/ANDROID_SIGNING.md)
- [Versioning and changelogs](docs/versioning-policy.md)

---

<details>
<summary><strong>For Developers & Contributors</strong></summary>

### Set up and verify

Use Python 3.13 with uv and Flutter 3.50.4. Android builds also need JDK 21 and the Android SDK.

```sh
uv sync --project apps/backend --locked
cd apps/client
flutter pub get
cd ../..
dart run tool/ci_check.dart
```

Add `--integration` to test an isolated Docker stack with PostgreSQL, Redis and workers in Chromium, Firefox and WebKit. It removes only its own test volumes.

### Check on a phone

Install the debug APK, configure an isolated QA server, then run:

```sh
uv run --project apps/backend python -m tool.phone_smoke --serial SERIAL --video --whatsapp
```

Credentials, recordings and reports stay in ignored `test-results/`. See [Android automation](docs/testing.md) for setup and limits.

### Brand assets

The original logo is `assets/brand/sticker-foundry-icon.png`. From `apps/client`, check the platform icons with `dart run tool/sync_brand.dart --check`; omit `--check` to regenerate them.

</details>

## License

Sticker Foundry is available under the [MIT License](LICENSE).

## Support

If Sticker Foundry is useful to you, you can support ongoing development on Ko-fi:

[![Support me on Ko-fi](https://ko-fi.com/img/githubbutton_sm.svg)](https://ko-fi.com/saitatter)
