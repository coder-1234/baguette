# Changelog

All notable changes to baguette will be documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

For releases prior to this changelog, see the
[GitHub Releases](https://github.com/tddworks/baguette/releases) page.

## [Unreleased]

### Added

- Kind changes are a queue the Mac keeps (`~/simmer-variety/kind-changes.json`): `POST /devices/:id/kind` queues the change and it starts once the device is off with no live copies, one per Mac under the `.kind.lock` setup takes too; the opposite change is refused `CHANGING`, a pending one is cancelled with `DELETE /kind-jobs/:job`, and one cut off by a restart is `interrupted`. Listings mark such devices `kindChange`; no copies, boot or erase of a device mid-change. Variant changes (`POST /devices/:id/variant`) join the same queue: they wait instead of answering `BUSY`, cover both AVDs of the type, and the listings mark them `variantChange`. → [docs](docs/serve.md#templates-and-instances)
- Android slim: a type's second AVD `<avd>_slim` (1.5 GB, host GPU, `-lowram`, avdslim 1.0.20), made and removed per Mac with `POST /devices/:id/variant`; its copies take ~3.4 GB of the Mac instead of 5.3 GB, 6 fit where 3 full did. Slim is the default where it exists, `{"variant":"full"}` starts from the full AVD; a slim AVD is never fixed and making a template fixed removes it. Templates list `defaultVariant`, `variants`, `kind`; Android AVDs and copies `baseType`, `role`, `fingerprint`, `diskBytes`; a new instance answers `{"id", "variant", "slimTool"}`. → [docs](docs/serve.md#slim-and-full)
- Slim list adds iPads (iOS 18/26: ~1.2 GB vs 3.6 GB) and iOS 27 phones and iPads (~3.5 GB vs 11.4 GB until macOS 27.3). → [docs](docs/serve.md#slim-and-full)
- Slim instances (simslim 0.19.1): iPhones on iOS 18.x/26.x run at ~1.2 GB instead of 3.7 GB. `POST /templates/:id/instances` takes `{"variant"}`; listings carry `variant` and `slimTool`; a failed slim lists full; delete removes the tmp folder. → [docs](docs/serve.md#slim-and-full)
- `baguette fingers` and a `fingers` gesture: one to five fingers at once, so a simulator, foldable or iPhone can take an app's three-finger swipe or four-finger spread; a device without a hand refuses it by name. → [docs](docs/features/touches/README.md#several-fingers)
- `POST /devices/<udid>/apps` (and `/files`, and drag-and-drop) installs an `.apk` on an Android emulator with `adb install -r`; adb's `INSTALL_FAILED_…` line comes back in `error`, and an `.apk` on iOS or an `.ipa` on Android is refused by name (`422`). → [docs](docs/features/file-upload/README.md)
- The `gitlab-artifacts` and `url-download` plugins install on Android emulators too: on Android they pick the job's or download's single `.apk` (or `apkPath`) and return `android-package`, which Baguette installs with `adb install -r -g` — the same installer as `/apps`. The `android-install` plugin is removed. → [docs](docs/features/plugin-runs/README.md)
- `GET /host/resources.json` — this Mac's memory (available bytes counting reclaimable cache, less memory already swapped out, plus swap used and macOS memory pressure), free disk where simulators and emulators live, and CPU load, so a pool in front of several Macs can choose where to boot the next device.

### Fixed

- Kind and variant changes: a slim AVD cut off half made is rebuilt rather than taken as made; an `already` answer clears the device's interrupted mark; a change never starts on a device a boot or erase has just taken; a `.kind.lock` whose pid setup hasn't written yet counts as held for 30 s; an unreadable `kind-changes.json` is kept aside as `.corrupt-<time>`; `DELETE /kind-jobs/:job` of an ended change answers `409 ENDED`. A `.kind.lock` whose pid now names a process started after the lock was taken counts as stale; making an Android type fixed also holds its `<avd>_slim` AVD (marked, no variant change or boot of it meanwhile); `POST /devices/:id/kind` and `/variant` answer without waiting on the queue's checks, which run in the background. → [docs](docs/serve.md#templates-and-instances)
- `baguette press --button home` on a Vision Pro simulator toggles the Home View instead of crashing its input; touch, keys and an iPhone's buttons are refused by name. → [docs](docs/features/vision-pro/README.md) ([#188](https://github.com/tddworks/baguette/pull/188))
- `/devices/<udid>/definition.json` states the device's screen in points (`screen.points`): Apple Watch Series 10 (46mm) is 208×248, not its bezel art's 458×538, and the page sizes gestures in points. → [docs](docs/features/baguette-sdk/README.md#two-units-points-and-bezel-art) ([#189](https://github.com/tddworks/baguette/pull/189))

---

## [0.7.0] - 2026-12-27

### Added

- **`baguette privacy grant | revoke | reset`** sets what an app on a simulator may reach (photos, camera, microphone, contacts, location and more) without tapping through its prompts; `--service all` covers every one. → [docs](docs/features/privacy/README.md) ([#226](https://github.com/tddworks/baguette/pull/226))

### Fixed

- **Breaking: `scroll` is refused on an iOS 27 or later simulator** (`can't do scroll`); it used to answer `ok` and crash `backboardd` (27.0) or move nothing (27.2). Swipe instead; the browser page's wheel still scrolls. → [docs](docs/wire.md#scroll) ([#138](https://github.com/tddworks/baguette/issues/138), [#224](https://github.com/tddworks/baguette/pull/224))

## Older releases

[0.6](docs/changelog/0.6.md) · [0.5](docs/changelog/0.5.md) · [0.4](docs/changelog/0.4.md) · [0.3](docs/changelog/0.3.md) · [0.2](docs/changelog/0.2.md) · [0.1](docs/changelog/0.1.md)

[Unreleased]: https://github.com/tddworks/baguette/compare/v0.7.0...HEAD
[0.7.0]: https://github.com/tddworks/baguette/compare/v0.6.2...v0.7.0
