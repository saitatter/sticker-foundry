# Changelog

## Unreleased

Update the Android app from inside the app, customize automatic people cutouts, trim animated stickers to exact seconds, and enjoy smoother video stickers and editor controls. Moving from 2.1.0 or earlier to this version needs one last manual step: uninstall the old app, install the new one and sign in again. Your packs stay on the server; offline downloads have to be fetched again.

### Features

- **Update inside the Android app:** see when a new version is out, read what changed, then download and install it without leaving the app. The app checks GitHub when it starts; turn that off or check by hand in Settings. Downloads are verified before Android asks you to confirm.
- **Choose who to cut out:** when a photo has several people, tap Choose people and keep one, a few or all of them. The server needs the AI option and the same version.
- **Choose the People border:** people cutouts now start without a border; add a white one of 1 to 32 sticker pixels before previewing or saving. The server needs the same version.
- **Pinch to zoom the image:** two fingers now enlarge and shrink the picture or animation inside the sticker itself; the drawing, erasing, text and decoration tools keep their own gestures.
- **Exact trim:** type the start and end of an animated sticker in seconds, such as 2.5, or keep using the slider.

### Fixes

- **Back online without a restart:** editing returns once the server answers again, when you reopen a pack or return to the app, or with the new Retry button on the offline notice.
- **Easier text and emoji editing:** text and decorations now react as soon as your fingers move, including when you only rotate them, and no longer jump under your finger when you grab them.
- **Smoother video stickers:** videos are now converted at 30 frames a second, and clips trimmed to about 2.5 seconds keep them all. Longer clips stay at 15 to fit the WhatsApp size limit. Editing a saved video sticker again keeps its frame rate.
- **Trimmed animations save:** trimming an animated sticker no longer fails with a "frames of at least 8ms" error.
- **Busy clips no longer fail:** when a video is too detailed for the WhatsApp size limit, the sticker loses a little sharpness instead of showing an error.
- **Edited videos save:** cropping, zooming or decorating a detailed animation no longer fails with "Request is too large" and keeps much less grain, so it is far easier to fit the WhatsApp size limit.
- **Visible video length:** choosing or recording a video now says that clips can be up to 10 seconds.

### CI & Build

- **Check the release app before publishing:** CI also builds the optimized Android app, not only the debug one.

## 2.1.0 - 2026-12-25

Create stickers from photos, text or existing packs, cut them out by hand or automatically, import image folders and arrange packs with live drag previews. The macOS app is built but not tested. Databases from 2.0.0 are upgraded in place when the server starts, so back up first.

### Features

- **Cut out by hand:** draw around what you want to keep with the new freehand tool in the editor; draw again to add areas, then refine with Erase and Restore.
- **Crop to shapes and flip:** cut stickers into a circle, rounded square, heart or star, and flip images horizontally or vertically in the Crop tool.
- **Custom outline colors:** choose any preset or hex color for the sticker outline instead of white only.
- **Magnifier loupe for precision cuts:** dragging with Freehand cut, Erase or Restore shows a zoomed corner loupe that moves out of the way of your finger.
- **Rich text stickers:** choose Bold, Classic, Serif, Mono or Italic text styles, add a colored label background, align multi-line text, and pinch with two fingers to resize and rotate text directly on the canvas.
- **Draw and decorate stickers:** sketch freehand strokes in any color with the new Draw tool and place resizable, rotatable emoji decorations on top of your sticker.
- **Preview AI cutouts before saving:** run server-side Clean, AI or People background removal directly inside the editor so you can refine edges with Erase and Restore or add text before saving. Previews wait their turn on the media worker, and their files are deleted after an hour.
- **Create animated stickers from videos:** pick an MP4, MOV or WebM clip or record a short video in animated packs to convert it on the server with ffmpeg and trim or edit it in the sticker editor. Only real MP4, MOV and WebM/MKV files are opened, and conversions are rate limited like uploads.
- **Share individual stickers:** share or save any single sticker as a WebP image directly from its tile menu or public preview dialog.
- **Export and import `.wastickers` packs:** export or share any ready pack in Sticker Maker's `.wastickers` format and import `.wastickers` archives into your library with path, size and media validation. Damaged or encrypted archives are rejected with a clear message.
- **Share into Sticker Foundry on Android:** send images, videos or `.wastickers` packs from other Android apps directly into Sticker Foundry to edit, convert or import them. Files stay available until they are saved or discarded, and files that are too large are reported.
- **Cut out people automatically:** choose People under Background to get a clean sticker of the person with a white border. It needs the server's AI option and about 2 GB of free memory per photo with the default model. Large camera photos are scaled down first, so a sticker takes a few seconds.
- **Choose a sticker source:** take a photo or selfie, open the gallery, select files, reuse a sticker from a compatible pack or start with text on a transparent canvas. Recover interrupted Android photo selections within their original account and server.
- **Bring existing stickers into your library:** preview folder or file imports, skip identical files and split static/animated stickers into packs of up to 30. Use Android's scoped folder picker, stop and retry unfinished imports, and respect server upload limits.
- **Arrange packs visually:** use a centered tray icon and a clean, numbered three-column phone grid. Hold and drag images to preview their order live, with automatic scrolling; save on release and undo cancelled or failed moves.
- **Leave or delete what you no longer need:** leave a team, delete a team you own (packs stay with their owners), or delete your account with its packs. The administrator account cannot be deleted.

### Fixes

- **Smooth on high refresh rate screens:** the Android app now runs at your screen's refresh rate, such as 90, 120 or 144 Hz, instead of staying at 60 Hz on some phones.
- **Discover loads in pages:** public packs are searched, filtered and sorted on the server and load 60 at a time. API clients get at most 100 packs per request; use `offset` for the next page.
- **Faster on large libraries:** activity loads one page at a time and offline refresh reads all stickers at once. Existing 2.0.0 databases are upgraded in place when the server starts.
- **Replace images without timeouts:** replacing a sticker image now runs in the background queue with progress, like a new upload, and two browser tabs no longer sign each other out.
- **See edited images right away on the web:** replaced stickers and tray icons no longer show the old image from the browser cache.
- **Delete packs without extra downloads:** deleting a pack no longer downloads every other pack you can see, and an upload reloads the library once instead of up to three times.
- **Stay signed in after a wrong password:** mistyping the current password while changing it shows an error instead of signing you out.
- **Sign out without a connection:** the device signs out at once instead of waiting up to 90 seconds for an unreachable server.
- **Uploads survive a brief connection loss:** a short network problem while an image is processed no longer reports the upload as failed.
- **Keep editing during uploads:** renaming, sorting or adding stickers no longer waits until another image in the same pack is processed.
- **See upload problems right away:** a duplicate or invalid image fails at once instead of being processed three times.
- **Keep less sensitive data around:** password reset links are removed from the job queue once sent, old jobs, sessions, export archives and interrupted exports are cleaned up automatically, and production requires its own database password.
- **Upload larger images on the web:** the bundled proxy accepts uploads up to the server limit instead of stopping at 1 MB, and rate limits and audit entries use each visitor's address instead of the proxy's.
- **Keep private pack details private:** activity no longer shows invite codes, IP addresses or devices, and only members see activity, comments and unapproved stickers. Replacing or copying a sticker into a reviewed pack asks for approval again, and a pack with stickers cannot switch between static and animated.
- **Patched dependencies:** update filelock and opentelemetry-api to releases without known vulnerabilities.
- **Stickers save faster:** static stickers are encoded about two seconds sooner and animated stickers up to 30 times faster, at practically the same file size.
- **Trim longer animations:** animated stickers up to 10 seconds no longer fail with an editable pixel budget error. `UPLOAD_MAX_ANIMATED_EDIT_PIXELS` is gone; the total pixel limit still applies.
- **AI background removal works again:** servers with the AI option no longer fall back to the simple light-background cleanup on every image.

### Refactors

- **Smaller source files:** split the pack screen, editor, sign-in screens, pack routes, request limits and the client's store into focused modules.
- **Stay current with Flutter:** use the standalone `material_ui` package, because Flutter 3.50 deprecates the bundled Material library. Screen readers now announce the side navigation as tabs.
- **One export builder:** ZIP and `.wastickers` exports share the same caching and safety checks.

### CI & Build

- **Faster checks:** run browser acceptance in parallel, one job per browser, and reuse Gradle downloads for Android builds.
- **macOS app without tests:** releases still include a macOS build, but CI no longer tests macOS or compiles for iOS. The macOS archive can arrive after the other downloads.
- **PR title check runs again:** use the `pull_request` trigger, because GitHub now blocks `pull_request_target` on public repositories by default.
- **Dependency audit passes:** temporarily ignore CVE-2026-137940 in Pillow, which has no fixed release and affects `ImageMath`, unused here.
- **Keep phone testing separate:** install an optional QA debug app beside the normal app, with its own data and WhatsApp provider identity.
- **Build with current Flutter:** update the client toolchain and workflows to Flutter 3.50.4 and Dart 3.14.4 with refreshed client packages, on Android Gradle Plugin 9.3.1, Gradle 9.5.1, Kotlin 2.4.20 and JDK 21.
- **Refreshed server dependencies:** update boto3, FastAPI, pydantic-settings, python-multipart, pytest and setup-uv.

### Docs

- **Find the server download:** use the published `sticker-foundry-server-package.tar.gz` archive name in the installation guide.
- **See the app before installing:** the README now has screenshots, a feature overview, download and upgrade notes, and quick answers to common problems.

## 2.0.0 - 2026-10-28

This release brings Sticker Foundry to one Flutter interface across mobile, desktop and web, with a Python server, a more spacious phone editor and repeatable testing on a real Android device. Version 2 starts a new installation baseline.

### ✨ Features

- **Breaking:** Start fresh with the Python API and workers, a new database baseline and the Flutter client. Previous server databases and clients are not supported; keep old installations and backups separate.
- **Use one interface everywhere:** manage packs with Flutter on Android, desktop and web, including animated previews, batch editing, offline downloads and working team/settings lists.
- **Edit with more room:** work directly on the image with more canvas space, logo-matched accents, editable existing metadata and reliable clearing of empty fields.
- **Read activity more easily:** see friendly action names and local timestamps, with detailed metadata collapsed until needed.
- **Keep account access under control:** reset passwords with confirmation and clear link errors, preserve password whitespace and immediately block access when sessions are revoked or passwords change. Identify the current device in active sessions.
- **Use downloads without a connection:** open cached packs directly while offline, with bounded startup checks and stalled requests.
- **Navigate and save reliably:** return from public packs using the toolbar or Android Back, see clearer connection errors and read saved changes immediately after they complete.

### 🧰 CI & Build

- **Replay real phone checks:** use synthetic media and an isolated server to test editing, exports, WhatsApp imports and offline restart, with stable selectors and private video evidence.
- **Simplify development:** use Python and Dart tooling without a separate TypeScript/npm setup, remove unused assets and stale branch triggers, and update PostgreSQL, Redis and Android build dependencies.
- **Verify release builds:** check Python, Flutter, real container workers and three browser engines with pinned tooling; publish curated release notes and protected-main release commits through the Release workflow.

### Docs

- **Find installation guidance:** refresh the README with features, platform downloads, version 2 compatibility requirements and repeatable phone testing. Use reader-oriented release summaries, installation links and known limitations.

### Known limitations

- WhatsApp import is available on Android; WhatsApp Business was not available on the test phone.
- AI background removal requires its optional service. The release does not include a prebuilt iOS app.
- Physical-device automation covers the core flows; advanced erase/restore and tray-editing gestures still need separate scenarios. Desktop builds are checked in CI; interactive desktop testing is separate.

## [1.3.0](https://github.com/saitatter/sticker-foundry/compare/v1.2.0...v1.3.0) (2026-09-21)

### ✨ Features

* add mobile app navigation ([98d46ea](https://github.com/saitatter/sticker-foundry/commit/98d46eacefbf6cf1090b396e6a8a2aa380b78782))
* add mobile profile and categorized settings ([ed726de](https://github.com/saitatter/sticker-foundry/commit/ed726debd597327c6e47420d733b87109fd30503))
* align Android app with workspace theme ([05cd5f2](https://github.com/saitatter/sticker-foundry/commit/05cd5f2700eb34b475fce0669ecc0d3fef2f5db8))
* align Android workspace with Immich layout ([b3c799e](https://github.com/saitatter/sticker-foundry/commit/b3c799e0aeb035ba979d1ccdc3b159302f383395))
* **android:** migrate sticker workspace and mobile UI ([7ca59c9](https://github.com/saitatter/sticker-foundry/commit/7ca59c9eb74f8f935d25bb661f02ed20c727d68b))
* complete mobile sync and activity controls ([c4ba874](https://github.com/saitatter/sticker-foundry/commit/c4ba8740662518b9dd499ba4e96efaa2ddc9be45))
* finalize platform and deployment stack ([8fb356c](https://github.com/saitatter/sticker-foundry/commit/8fb356c6edfefbb7a3c9298d61781e6901f4bfb2))
* gate mobile workspace behind login ([8304c71](https://github.com/saitatter/sticker-foundry/commit/8304c716359ce525df546d2bf9e8a9fa85a8fee9))
* implement sticker foundry modernization plan ([b6ed8d2](https://github.com/saitatter/sticker-foundry/commit/b6ed8d2fb5bb889f3b0f66a64254c045d2ce0747))
* improve navigation and public theme controls ([966c4b4](https://github.com/saitatter/sticker-foundry/commit/966c4b4b6f645425c11476bd001578f88ae90271))
* improve pack library navigation ([509680e](https://github.com/saitatter/sticker-foundry/commit/509680e0d8eaa6926ba9a6b126c4975248e57712))
* make green icon the primary brand ([15f42c0](https://github.com/saitatter/sticker-foundry/commit/15f42c04378be488f109b991b28e6c8d72448604))
* make green icon the primary brand ([e7a6160](https://github.com/saitatter/sticker-foundry/commit/e7a61608b350d4daf56b5ce95e7ece73ea0218bf))
* move admin settings to dedicated page ([95b7998](https://github.com/saitatter/sticker-foundry/commit/95b799842e4181d7b863b4476b9dbdbc463185af))
* organize workspace settings navigation ([efa5e36](https://github.com/saitatter/sticker-foundry/commit/efa5e36f9ef266c63d418d458201ddcd0f6eb939))
* paginate security audit log ([c67a07b](https://github.com/saitatter/sticker-foundry/commit/c67a07b66bdaf07b60ffc8a6d8bbeff2cae69df7))
* polish Android safe area and branding ([db2636e](https://github.com/saitatter/sticker-foundry/commit/db2636eb25a42bbb9ebeb571401a2855e8549d13))
* polish workspace UI and make rembg primary ([7f307b5](https://github.com/saitatter/sticker-foundry/commit/7f307b51840ea3840cab864d7899333627960fce))
* refine pack detail workflows ([c8192ba](https://github.com/saitatter/sticker-foundry/commit/c8192bab25572ee5264589364fd7867883a60be4))

### 🐛 Fixes

* disable sticker reorder while editing ([3662bfb](https://github.com/saitatter/sticker-foundry/commit/3662bfb57907fce1e0a1d6f22628e0e3b3bf7a7e))
* make Android debug build compile ([f0b44de](https://github.com/saitatter/sticker-foundry/commit/f0b44de491397b19b81564aad50aede4e1ebf8b1))
* make source compose runtime-ready ([e6c341a](https://github.com/saitatter/sticker-foundry/commit/e6c341abed98e38ada55ab2f3b96d6804d199567))
* refresh sticker icons after tray updates ([30eb942](https://github.com/saitatter/sticker-foundry/commit/30eb9424ce55c481fb0e069e65774d532601b2d0))
* **release:** support Windows semantic release preparation ([069138b](https://github.com/saitatter/sticker-foundry/commit/069138bd57544ef8b024180c00488a777d6793f8))
* skip root postinstall in web image ([22e904e](https://github.com/saitatter/sticker-foundry/commit/22e904e6fb3f0a02fe9e6a326de2aa389c0744a0))
* stabilize browser session refresh ([9942cb2](https://github.com/saitatter/sticker-foundry/commit/9942cb2ab3f2fb1e47c49b337a25b02875f46289))
* stabilize sticker reordering ([1a38427](https://github.com/saitatter/sticker-foundry/commit/1a38427ec3b133cbe8219c773580da82bab3f3b4))
* stack and auto-dismiss web toasts ([519ed58](https://github.com/saitatter/sticker-foundry/commit/519ed580978ec86ae51aff725e163d5d4111d721))
* use adaptive Android branding icon ([ab668b0](https://github.com/saitatter/sticker-foundry/commit/ab668b07bffebc825e67d02ed83f4cfa350f5fdb))
* use web gateway port for Android API ([db33a2f](https://github.com/saitatter/sticker-foundry/commit/db33a2f7c99fa350f13f39e750f6594b1c21ce75))

### ♻️ Refactors

* migrate web UI to shared components ([a47fc12](https://github.com/saitatter/sticker-foundry/commit/a47fc12fb534967c6e9358d3c478875fbee77aa9))
* separate pack home and switcher ([82b40a7](https://github.com/saitatter/sticker-foundry/commit/82b40a720b30b8d29750f2dd3888763664e4063c))

### 🧰 CI & Build

* add remaining repo conventions and update implementation plan ([43ee646](https://github.com/saitatter/sticker-foundry/commit/43ee6466257bb43113745fa13c7cb146b2fa74bb))
* align repo conventions with pylrcget/collectarr patterns ([fcca135](https://github.com/saitatter/sticker-foundry/commit/fcca135ae965e00cef3e116d9da7db4e5cc9c5a8))
* remove all-in-one deployment ([befa4d1](https://github.com/saitatter/sticker-foundry/commit/befa4d167a5a448b80b838ba3e173a5384c8286f))

### 📚 Docs

* add Ko-fi support badge ([2aa2f12](https://github.com/saitatter/sticker-foundry/commit/2aa2f12ee09a32a872fcbc22b772c93249534cf0))

## [1.2.0](https://github.com/saitatter/sticker-foundry/compare/v1.1.1...v1.2.0) (2026-05-16)

### ✨ Features

* **docker:** publish all-in-one unraid image ([36af773](https://github.com/saitatter/sticker-foundry/commit/36af7739b5404536dc1cc3a5468acf99f6b604f0))
* **docker:** publish ghcr package images ([5e231c5](https://github.com/saitatter/sticker-foundry/commit/5e231c5f08a8501e0ca7b5cab7a9c2aaeb572535))
* polish web UX and add app branding ([8c9119b](https://github.com/saitatter/sticker-foundry/commit/8c9119bdbf5f5645f764e47b583906d3e207cfe5))
* **ui:** improve sticker editing and server feedback ([bbe711b](https://github.com/saitatter/sticker-foundry/commit/bbe711b3f83adc02f278d1dc118da4db37b6abb0))

### 🐛 Fixes

* **docker:** include prisma openssl3 engine ([39d10ad](https://github.com/saitatter/sticker-foundry/commit/39d10ad79f4b4d1c27f2547798dd5f7ec1cbc878))
* tighten branding and release packaging ([b8d8a04](https://github.com/saitatter/sticker-foundry/commit/b8d8a04471741a4de1fbbc0f96339097a845a1e7))

## [1.1.1](https://github.com/saitatter/sticker-foundry/compare/v1.1.0...v1.1.1) (2026-05-16)

### 🧰 CI & Build

* make release workflow manual ([fb117ec](https://github.com/saitatter/sticker-foundry/commit/fb117ec26917dc9692494ddccaab824459cfe24c))
* **release:** guard optional android signing ([a6f83f5](https://github.com/saitatter/sticker-foundry/commit/a6f83f5292d4dcdaa8840727dc50ddf992a2fb8f))
* **release:** prepare packaged GitHub release ([b9c208f](https://github.com/saitatter/sticker-foundry/commit/b9c208fc5e0f9a0d9fb794ec80f356e074c546a7))

## [1.1.0](https://github.com/saitatter/sticker-foundry/compare/v1.0.0...v1.1.0) (2026-05-07)

### ✨ Features

* complete StickerFoundry platform polish ([#2](https://github.com/saitatter/sticker-foundry/issues/2)) ([4142c89](https://github.com/saitatter/sticker-foundry/commit/4142c899196cdd8ca1ea249870f4413726035b91))

## 1.0.0 (2026-05-06)

### Features

* add web UI and sync workflows ([#1](https://github.com/saitatter/sticker-foundry/issues/1)) ([899515d](https://github.com/saitatter/sticker-foundry/commit/899515db2f982479205406514a384a6be2dd6bcd))

### Docs

* add emoji README sections ([b722ec7](https://github.com/saitatter/sticker-foundry/commit/b722ec752575f291fee80d280141c5ab77dfeef1))
* add release automation baseline ([9d30005](https://github.com/saitatter/sticker-foundry/commit/9d30005a0a1217d9caf69e6b696a03e6d98a17a4))
* include Android data layer sources ([1049117](https://github.com/saitatter/sticker-foundry/commit/1049117307e4dd13c5d687ce0e6708b7a7703c15))
* mark Android wrapper executable ([912b4b7](https://github.com/saitatter/sticker-foundry/commit/912b4b7fbe49dea3d3b2d43991724b37e2a15726))

Releases are generated by semantic-release from Conventional Commits.
