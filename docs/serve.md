---
description: Every HTTP and WebSocket route `baguette serve` answers, one row each, linked to the feature that documents it. Read when calling the server from a script, a plugin or your own page.
---

# `baguette serve`

```bash
baguette serve                  # http://127.0.0.1:8421/devices
```

Every flag: [commands.md#baguette-serve](commands.md#baguette-serve). `/devices` lists every device with Boot / Shutdown (`/simulators` is its old spelling, still served); `/devices/<UDID>` is the focus-mode page (live stream, bezel, toolbar); `/farm` shows every booted device at once ([device-farm](features/device-farm/README.md)).

One resource tree: no `/api/` prefix, the UDID is always in the path, and the format is the file extension.

## Trusted hosts

The server trusts only loopback `Host` / `Origin` values, so a request through a reverse proxy gets `403 forbidden origin`. Trust the proxy's hostname with `--allowed-hosts sim.example.com` (or `'*.example.com'` for subdomains; repeatable, ports ignored). An allowed host is trusted as both `Host` and `Origin`, and allowed origins get CORS headers and preflight answers. Other cross-site origins are still refused. Plugin calls carry their own per-run grant instead — see [plugins](features/plugins/README.md).

## Routes

`:udid` is a device's ID as `/devices.json` lists it: a simulator's or iPhone's UDID, an emulator's AVD name, a phone's adb serial. Rows without a feature link are documented here only.

**One tree: `/devices/:udid/…`.** A route marked *any device* answers for every device — a simulator, a phone on a cable, an emulator. A device that can't do what's asked answers `422` naming it (`Test iPhone can't do orientation`); one that isn't running, `409`. A plugin's grant covers the route under either spelling. The old `/simulators/:udid/…` spelling still answers, with `Deprecation: true` and a `Link` to its `/devices` successor; it goes in a later release.

| Method | Path | What | Docs |
|---|---|---|---|
| `GET` | `/` | 302 → `/devices` | |
| `GET` | `/devices` | device list page — every device, whatever its kind | |
| `GET` | `/simulators` | the same page, its old spelling (kept for links and bookmarks) | |
| `GET` | `/simulators.json` | `{running, available}`, same as `baguette list --json` | |
| `GET` | `/mac/share` *with `--share-mac`* | the page that shares this Mac to the device it's opened on | [mac-screen](features/mac-screen/README.md#share-to-your-device) |
| `POST` · `PUT` · `DELETE` | `/mac/shares`, `/mac/shares/:id` *with `--share-mac`* | start, reshape, end a share: a display of the viewer's shape | [mac-screen](features/mac-screen/README.md#share-to-your-device) |
| `WS` · `GET` | `/mac/pointer`, `/mac/pointer/:id.png` *with `--share-mac`* | the Mac's pointer shape as it changes, and each shape's image | [mac-screen](features/mac-screen/README.md#input) |
| `GET` | `/mac-frames.json?width=&height=` | `{frames}`: the installed Mac frames a display of that size fits | [mac-screen](features/mac-screen/README.md#frames) |
| `GET` | `/devices.json` | `{devices}`: every device of every family, its kind (platform, reality, model, OS), state, abilities and, when it has more to say, a `status` (a Mac display's `Asleep`, `Locked`); what the list page reads | |
| `GET` | `/templates.json` | `{templates}`: the device types this Mac makes fresh instances of (`id`, `platform`, `model`, `os`, `formFactor`, `variant`: the variant a new instance gets by default, `slimTool`: `simslim@0.19.1` when slim, else `null`, `defaultVariant`, `variants` a lease can ask for, `kind: "template"`; Android also `baseType`, `fingerprint`, `diskBytes`). iOS: simulators named `SimMER Template - …`; Android: AVDs with a current, locked `simmer_clean` snapshot. A template is never listed in `/devices.json` as a device to use | [templates](#templates-and-instances) |
| `POST` | `/templates/:id/instances` | make one instance, body `{"variant": "slim"\|"full"}` optional (default: the template's `defaultVariant`): `201 {"id", "variant", "slimTool"}`; `400` an unknown variant. iOS `simctl clone` + boot; Android a read-only copy `<AVD>-<port>` (ports 5600–5680, own scratch folder). `404` unknown template | [templates](#templates-and-instances) |
| `POST` | `/devices/:udid/kind` `{"to": "template"\|"fixed"}` | queue making a device a template or a fixed device, as `setup.sh make-template`/`make-fixed`; it starts once the device is free (off, no live copies) and nothing else changes here: `202 {"jobId"}` (the same change asked again answers the same job), `200 {"status":"already"}`, `409 {"code"}` (`CHANGING` another kind or variant change of the device is queued or running, `LOW_DISK`, `IS_INSTANCE`, `NAME_TAKEN`, `IS_SLIM`, `IS_FIXED`), `404` | [templates](#templates-and-instances) |
| `POST` | `/devices/:id/variant` `{"make": "slim"}`\|`{"remove": "slim"\|"full"}` | Android: make a template type's `<avd>_slim` AVD, or remove one of its two AVDs, as `setup.sh make-slim`/`remove-variant`; queued like a kind change (it waits while the type's AVDs or copies run, or another change runs here): `202 {"jobId"}` (the same change asked again answers the same job), `200 {"status":"already"}`, `409 {"code"}` (`CHANGING` another kind or variant change of the type is active, `IS_FIXED`, `LAST_VARIANT`, `NOT_SLIMMABLE`, `LOW_DISK`), `400` another body, `404`. While active, the listings mark both AVDs of the type `"variantChange": {"job", "to": "make slim"\|"remove slim"\|"remove full", "state", "waiting"?}`. Only slim is ever made: a removed full AVD is not remade here | [slim and full](#slim-and-full) |
| `GET` | `/kind-jobs/:job` | a kind or variant change: `{id, device, to, state: pending\|running\|done\|failed\|cancelled\|interrupted, waiting?, error?, createdAt, startedAt?, endedAt?}`; ended ones kept an hour, interrupted ones until the device's change is asked again | [templates](#templates-and-instances) |
| `DELETE` | `/kind-jobs/:job` | cancel a pending kind or variant change; `409 RUNNING` once it runs, `409 ENDED` once it is done, failed or interrupted | [templates](#templates-and-instances) |
| `DELETE` | `/devices/:udid` | remove an instance and what was staged for it (stream, input, motion state); a fixed device is refused | [templates](#templates-and-instances) |
| `GET` | `/devices/:udid` | focus-mode page, for any device (`/simulators/:udid` serves it too) | [baguette-sdk](features/baguette-sdk/README.md) |
| `POST` | `/devices/:udid/boot`, `/shutdown` *any device* | boot / shut down | [boot](features/boot/README.md) |
| `POST` | `/devices/:udid/erase` *simulator, emulator* | shut down and wipe apps, data, media, settings and snapshots; clears its staged camera source; left off | [boot](features/boot/README.md) |
| `POST` | `/devices/:udid/orientation?value=` *any device* | `portrait`, `landscape-left`, `landscape-right`, `portrait-upside-down`; `504` when an iPhone Duo change is unconfirmed | [hinge](features/hinge/README.md#rotation) |
| `POST` | `/devices/:udid/input` *any device* | one gesture envelope → its ack | [wire.md](wire.md) |
| `GET` | `/devices/:udid/describe-ui.json?x=&y=` *any device* | accessibility tree; `x`+`y` hit-tests a point | [accessibility](features/accessibility/README.md) |
| `GET` | `/devices/:udid/screenshot.jpg`, `.png` *any device* | one frame (`quality`, `scale`, `size`, `fit`, `background`) from a simulator or a phone on a cable | [screenshot](features/screenshot/README.md), [capture-size](features/capture-size/README.md), [real-devices](features/real-devices/README.md) |
| `GET` | `/devices/:udid/screenshot-bezel.png` *any device* | the frame inside its bezel (`buttons=`, `chrome=` a picked one) | [screenshot](features/screenshot/README.md) |
| `GET` | `/devices/:udid/definition.json` *any device* | SDK bootstrap: identity, screen rect, bezel URLs, buttons — the device's own bezel by its model, or `?chrome=<device name>` to borrow one (`404` with `needsChrome` when it has none) | [baguette-sdk](features/baguette-sdk/README.md) |
| `GET` | `/devices/:udid/chrome.json`, `bezel.png`, `screen-mask.png`, `chrome-button/:file` *any device* | DeviceKit bezel layout and images (`panel=` on a foldable) | [chrome-bezel](features/chrome-bezel/README.md) |
| `GET` | `/devices/:udid/3d-model.json` *any device* | the device's 3D model and variants, by its hardware id, model or name; a phone with none matched gets the installed models to pick from | [3d-rendering](features/3d-rendering/README.md) |
| `POST` | `/devices/:udid/render-3d.png` *any device* | screenshot on the 3D model | [3d-rendering](features/3d-rendering/README.md) |
| `GET` `POST` | `/devices/:udid/interface.json`, `/interface` *any device* | appearance, contrast, text size | [interface](features/interface/README.md) |
| `POST` | `/devices/:udid/shake` *any device* | motion shake | [shake](features/shake/README.md) |
| `GET` `POST` `DELETE` | `/devices/:udid/status-bar` *any device* | status-bar override | [status-bar](features/status-bar/README.md) |
| `GET` `POST` `DELETE` | `/devices/:udid/defaults.json`, `/defaults` *any device* | an app's typed UserDefaults, App Group suites | [defaults](features/defaults/README.md) |
| `GET` `POST` | `/devices/:udid/apps.json`, `/defaults-groups.json`, `/relaunch` *any device* | installed apps, an app's App Groups, quit + launch | [defaults](features/defaults/README.md#http) |
| `POST` `DELETE` | `/devices/:udid/location` *any device* | simulated GPS | [location](features/location/README.md) |
| `GET` `POST` `DELETE` | `/devices/:udid/motion` *any device* | injected CoreMotion | [motion](features/motion/README.md) |
| `GET` `POST` `DELETE` | `/devices/:udid/network` *any device* | injected network conditioning | [network](features/network/README.md) |
| `GET` `POST` | `/devices/:udid/hinge` *any device* | iPhone Duo hinge angle / fold (`pose=`, `angle=`, `duration=`); `504` when a fold is unconfirmed | [hinge](features/hinge/README.md) |
| `GET` | `/devices/:udid/companion-screens.json` *any device* | CarPlay display + paired watch | [companion-screens](features/companion-screens/README.md) |
| `GET` · `POST` | `/devices/:udid/carplay-receiver` *physical iPhones* | choose and remember the CarPlay receiver | [carplay](features/carplay/README.md#http) |
| `POST` | `/devices/:udid/carplay-display` *any device* | attach a CarPlay car | [carplay](features/carplay/README.md) |
| `POST` | `/devices/:udid/files`, `/apps`, `/media` *any device* | upload: by extension, app install, Photos | [file-upload](features/file-upload/README.md) |
| `POST` | `/devices/:udid/camera-source?name=` *any device* | stage an image / video for the camera | [camera](features/camera/README.md) |
| `POST` | `/devices/:udid/openurl?url=` *any device* | open a deep link | [deep-links](features/deep-links/README.md) |
| `POST` | `/devices/:udid/shell` *simulator, Android* | run a device shell command: body `{"cmd":[…] \| "…","id"?,"timeout"?}` → `shell_result` JSON (403 refused, 500 failed). Android: any `adb -s <serial> shell …` but powering off or reaching `10.0.2.2`; simulator: any `simctl` subcommand but those changing the device set or `spawn`, run in the device's own folder (`data/tmp/baguette`), no paths outside it. `timeout` seconds (default 30, most 300); past it the command gets SIGINT, then SIGKILL 5 s later. 1 MiB output | [wire](wire.md) |
| `GET` / `PUT` | `/devices/:udid/file?path=…` *simulator, Android* | a device file as its bytes (most 512 MiB): Android any path on the emulator; simulator anything under its data, a relative path in its own folder. 403 outside, 404 unreadable | — |
| `GET` | `/devices/:udid/schemes.json?q=` *any device* | URL schemes the device's apps registered | [deep-links](features/deep-links/README.md) |
| `POST` | `/devices/:udid/notify?bundleId=` *any device* | deliver a remote notification (body: the payload) | [notifications](features/notifications/README.md) |
| `WS` | `/devices/:udid/stream?format=mjpeg\|avcc` *any device* | live frames + gestures + stream control (`display=carplay`, `panel=`; `codec=h265\|auto` sends `avcc` in HEVC when this Mac encodes it, H.264 otherwise); a phone running the companion app streams its own video instead | [below](#one-websocket-per-stream) |
| `POST` | `/devices/:udid/whep` *any device* | WebRTC (WHEP) viewer of the screen: SDP offer in, `201` + `Location` + answer out | [webrtc](features/webrtc/README.md) |
| `DELETE` | `/devices/:udid/whep/:viewer` *any device* | hang a WebRTC viewer up | [webrtc](features/webrtc/README.md) |
| `WS` | `/devices/:udid/whep/:viewer/control` *any device* | a WebRTC viewer's gestures + stream control, no video | [webrtc](features/webrtc/README.md) |
| `WS` | `/devices/:udid/stream.3d.mjpeg`, `.avcc` *any device* | live 3D stage; a phone running the companion app is posed by its motion | [3d-rendering](features/3d-rendering/README.md) |
| `WS` | `/devices/:udid/logs?level=&style=&predicate=&bundleId=` *any device* | live unified log | [logs](features/logs/README.md) |
| `WS` | `/devices/:udid/camera` *any device* | virtual camera control; a device with no camera baguette can feed, like a phone on a cable, is refused by name | [camera](features/camera/README.md) |
| `GET` | `/plugins.json` | installed plugin manifests | [plugins](features/plugins/README.md) |
| `POST` | `/plugins/:id/commands/:cmd?udid=` | run one synchronous plugin contribution; background commands refused | [plugins](features/plugins/README.md) |
| `POST` | `/plugins/:id/commands/:cmd/runs?udid=` | start a background run; `202` with status `Location` | [plugin-runs](features/plugin-runs/README.md) |
| `GET` | `/runs/:id.json` | poll background run status, including terminal failures | [plugin-runs](features/plugin-runs/README.md) |
| `POST` | `/runs/:id/cancel` | request cancellation; `409` during app installation | [plugin-runs](features/plugin-runs/README.md) |
| `GET` | `/bakeries.json` | trusted bakeries, pinned commits, install state | [plugins](features/plugins/README.md) |
| `POST` | `/bakeries/preview`, `/bakeries/install` | read a bakery's menu; install from an already-trusted one | [plugins](features/plugins/README.md) |
| `GET` `WS` | `/devices/:udid/…` | physical-device twin (preview) | [device-twin](features/device-twin/README.md) |
| `GET` | `/farm` | device-farm page | [device-farm](features/device-farm/README.md) |
| `GET` | `/<dir>/:file`, `/:file` | static UI assets from `Resources/Web/` | |

## One WebSocket per stream

`WS /devices/:udid/stream` (or `/simulators/:udid/stream`) carries a whole viewing session in both directions:

- **Server → page**: one binary message per encoded frame. MJPEG sends raw JPEG bytes. AVCC sends a 1-byte tag then the payload: `0x01` avcC description (feed to `VideoDecoder.configure`), `0x02` keyframe, `0x03` delta, `0x04` JPEG seed that paints before the first H.264 keyframe lands. Text messages come back for `*_result` replies and a foldable's `hinge` samples.
- **Page → server**: text JSON, one message each — stream control (`set_bitrate`, `set_fps`, `set_scale`, `force_idr`, `snapshot`) and gestures, both in [wire.md](wire.md).

There is no `/event` side route and no UDID-keyed registry: the socket owns the stream and the simulator handle for as long as it is open. Closing it stops the capture.

## Editing the UI without rebuilding

The page is plain HTML and JS under `Sources/Baguette/Resources/Web/`. Point `BAGUETTE_WEB_DIR` at that folder and reload the browser to see edits without rebuilding:

```bash
BAGUETTE_WEB_DIR=Sources/Baguette/Resources/Web baguette serve
```

Why the server is shaped this way — thin handlers, no templating, the plugin grant check — is in [ARCHITECTURE.md](ARCHITECTURE.md#server-route-surface).

## Templates and instances

A template is a device kept off and clean; every lease gets its own instance of it, removed when the lease ends, so nothing one user leaves reaches the next. Several instances of one template run at once. Setup (`simmer/setup/macos-host/setup.sh variety`) makes templates. A pool's admin can also change one device's kind with `POST /devices/:udid/kind`, which runs setup's `make-template`/`make-fixed` steps here.

- **Kind changes:** queued per device and kept in `~/simmer-variety/kind-changes.json`, so a restart loses none. A change waits (`pending`, `waiting`: `booted`, `live_copies`, `mac_busy`, `setup`) until its device is off with no live copies, then runs; one at a time per Mac, under `~/simmer-variety/.kind.lock`, which `setup.sh make-template`/`make-fixed` take too. A lock whose pid is gone, or now names a process started after the lock was taken, is stale and cleared. Making an Android type fixed holds its `<avd>_slim` AVD as well (it is removed by the change). A device has one active change; the opposite one is refused `CHANGING`. Meanwhile `/simulators.json`, `/devices.json` and `/templates.json` mark it `"kindChange": {"job", "to", "state", "waiting"?}`, its copies aren't made, and a boot or erase of it while the change runs is refused `CHANGING`. A change running when Baguette stopped is `interrupted` and stays marked until asked again. Refused at once: Android snapshot without the floor (`BAGUETTE_KIND_MIN_FREE_GB`, default 40) plus 5 GB free (`LOW_DISK`). iOS: erase, rename to `SimMER Template - <name> - <OS>`, boot once, shut down; back: rename. Android: wipe, cold boot on port 5590, save `simmer_clean`, stamp, lock (1–2 min); back: remove snapshot and stamp. Each change that succeeds is appended to setup's log, `~/simmer-variety/changes.log` (`BAGUETTE_CHANGE_LOG`), with `src=baguette`.

- **iOS:** a simulator named `SimMER Template - <type> - <OS>`, booted once by setup. An instance is a `simctl clone` (`SimMER Instance - …`), costing almost no disk.
- **Android:** an AVD whose `simmer_clean` snapshot is current with its emulator and system image (`simmer_clean.stamp`). An instance runs `-read-only -snapshot simmer_clean -no-snapshot-save` on a free even port from 5600; the AVD is never written. A stale stamp makes the AVD a plain device until setup saves it again.
- **Fixed devices:** anything else. One lease at a time; erased on release.
- **Names repeat:** an Android instance is named by its port, so a later instance can reuse `Pixel9-5600`. Per-device state is cleared on create and delete; clients must identify a session by their own lease, not the udid.
- **Boot cost:** on one Mac the second running simulator boots about four times slower than the first (simmer_4: clone 8 s alone, 47 s beside another; a plain new simulator 35 s → 85 s). This is CoreSimulator, not the clone.

### Slim and full

A slim instance runs with the background services a test doesn't need switched off, so a Mac holds about twice as many. Every listing (`/devices.json`, `/simulators.json`, `/templates.json`) carries `"variant": "slim"|"full"` and `"slimTool"` (`"simslim@0.19.1"`, or `null` when full). A device's variant is read from what was actually applied, never assumed: a copy whose slimming failed lists as `full`.

- **The slim list** is `~/.baguette/slim.json` (`$BAGUETTE_HOME/slim.json`), written by `setup.sh slim` and read when Baguette starts: `enabled`, a tool per platform (name, pinned version, path, profile) and the types that may be slimmed (platform, form factor, OS prefixes). A type not on the list, a platform without a tool, a missing or unreadable file all mean full. `"enabled": false` (`SLIM_ENABLED=0 setup.sh slim <host>`) is the kill switch: every new instance is full.
- **iOS:** between `simctl clone` and boot, `simslim on <clone> --no-boot --profile ~/.baguette/slim-ios-profile.json` (30 s limit). The setting is kept per UDID in `/private/var/tmp/com.apple.CoreSimulator.SimDevice.<udid>/disabled.plist`, so templates are never slimmed and a clone never inherits it. If it fails, a warning is logged and the instance boots full. Removing an instance also removes that folder. Slim list today: iPhones and iPads on iOS 18.x, 26.x and 27.x.
- **Android:** a type is slim on this Mac once it has a second AVD, `<avd>_slim` (`POST /devices/<avd>/variant {"make":"slim"}`, 1–2 min, one job per Mac): the same system image and config with `hw.ramSize=1536` and the host GPU, its user data an APFS clone, booted cold with `-memory 1536 -gpu host -lowram`, slimmed by `avdslim on --skip=location --keep=com.google.android.apps.messaging --keep=com.android.camera2` (tried twice), saved as its own locked `simmer_clean`. Its copies (`<avd>_slim-<port>`) start with the same options; `-lowram` is what lets the emulator take less than 2560 MB, Android does not turn low-memory (`ro.config.low_ram` stays unset). Full copies still start from `<avd>`, unchanged. A slim AVD is never made fixed (`IS_SLIM`); making `<avd>` fixed removes `<avd>_slim` in the same job; making it a template again doesn't remake it. Slim switches off 49 apps, among them Phone and Contacts (the Camera app, contacts storage, SMS, Chrome/WebView, Play and push keep working). Slim list today: Android 15 phones.
- **Listings (Android):** every AVD and copy carries `variant` (its own), `baseType` (the full AVD's name), `role` (`template`, `fixed`, `instance`; `kind` is already the platform), `fingerprint` (`systemImage`, and `playServices`, `appsHash` saved when its snapshot was made) and `diskBytes`.
- **Asked for full:** always honoured, a template on the slim list still makes a full copy. A lease asking for `slim` of a type not on the list gets `full`.

The iOS profile is `{"except":["photos","web","store","pim"],"keep":["com.apple.apsd"]}`: push, in-app purchase, App Store, Safari/WebKit, photos, contacts, calendar, keychain (local), deeplinks and universal links keep working; iCloud Keychain sync (`com.apple.akd`) does not. It switches off these 133 launchd services:

<details><summary>iOS services switched off</summary>

- `com.apple.ClipServices.clipserviced`
- `com.apple.FamilyControlsAgent`
- `com.apple.GameController.gamecontrollerd`
- `com.apple.MapKit.SnapshotService`
- `com.apple.Maps.geocorrectiond`
- `com.apple.Maps.mapspushd`
- `com.apple.Maps.mapssyncd`
- `com.apple.PosterBoard`
- `com.apple.RemoteManagementAgent`
- `com.apple.ScreenTimeAgent`
- `com.apple.ScreenTimeSettingsAgent`
- `com.apple.SecureBackupDaemon`
- `com.apple.StatusKitAgent`
- `com.apple.TrustedPeersHelper`
- `com.apple.UsageTrackingAgent`
- `com.apple.accessibility.axassetsd`
- `com.apple.activityawardsd`
- `com.apple.activitysharingd`
- `com.apple.akd`
- `com.apple.announced`
- `com.apple.ap.adprivacyd`
- `com.apple.ap.promotedcontentd`
- `com.apple.appleaccountd`
- `com.apple.appleaccounttransparencyd`
- `com.apple.appleidsetupd`
- `com.apple.askpermissiond`
- `com.apple.asktod`
- `com.apple.assistant_cdmd`
- `com.apple.assistant_service`
- `com.apple.avatarsd`
- `com.apple.bird`
- `com.apple.businessservicesd`
- `com.apple.carkitd`
- `com.apple.cdpd`
- `com.apple.chronod`
- `com.apple.ckdiscretionaryd`
- `com.apple.cloudd`
- `com.apple.cloudphotod`
- `com.apple.cloudsettingssyncagent`
- `com.apple.communicationtrustd`
- `com.apple.companiond`
- `com.apple.coreidvd`
- `com.apple.corespeechd`
- `com.apple.corespotlightservice`
- `com.apple.countryd`
- `com.apple.deviceaccessd`
- `com.apple.devicecheckd`
- `com.apple.diagnosticextensionsd`
- `com.apple.facetimemessagestored`
- `com.apple.familycircled`
- `com.apple.familynotification`
- `com.apple.feedbackd`
- `com.apple.findmy.findmylocated`
- `com.apple.finhealthd`
- `com.apple.fitcore`
- `com.apple.fitcore.session`
- `com.apple.fitnesscoachingd`
- `com.apple.fitnessintelligenced`
- `com.apple.followupd`
- `com.apple.gamesaved`
- `com.apple.generativeexperiencesd`
- `com.apple.geoanalyticsd`
- `com.apple.healthappd`
- `com.apple.healthcontentd`
- `com.apple.healthd`
- `com.apple.healtheventsd`
- `com.apple.healthrecordsd`
- `com.apple.homed`
- `com.apple.homeeventsd`
- `com.apple.icloudmailagent`
- `com.apple.icloudsubscriptionoptimizerd`
- `com.apple.identityservicesd`
- `com.apple.ids_simd`
- `com.apple.imautomatichistorydeletionagent`
- `com.apple.imcore.imtransferagent`
- `com.apple.imdpersistence.IMDPersistenceAgent`
- `com.apple.ind`
- `com.apple.intelligencecontextd`
- `com.apple.intelligenceflowd`
- `com.apple.intelligenceplatformd`
- `com.apple.intelligencetasksd`
- `com.apple.jetpackassetd`
- `com.apple.knowledgeconstructiond`
- `com.apple.linkd`
- `com.apple.liveactivitiesd`
- `com.apple.managedassetsd`
- `com.apple.managedconfiguration.passcodenagd`
- `com.apple.maps.destinationd`
- `com.apple.merchantd`
- `com.apple.mlhostd`
- `com.apple.mlruntimed`
- `com.apple.mobileassetd`
- `com.apple.modelcatalogd`
- `com.apple.modelmanagerd`
- `com.apple.naturallanguaged`
- `com.apple.navd`
- `com.apple.newsd`
- `com.apple.parsec-fbf`
- `com.apple.parsecd`
- `com.apple.proactiveeventtrackerd`
- `com.apple.protectedcloudstorage.protectedcloudkeysyncing`
- `com.apple.purplebuddy.budd`
- `com.apple.rapportd`
- `com.apple.remotemanagementd`
- `com.apple.replicatord`
- `com.apple.rtcreportingd`
- `com.apple.searchd`
- `com.apple.searchtoold`
- `com.apple.securityuploadd`
- `com.apple.siri.acousticsignature`
- `com.apple.siri.context.service`
- `com.apple.siriactionsd`
- `com.apple.siriinferenced`
- `com.apple.siriknowledged`
- `com.apple.sirittsd`
- `com.apple.sociallayerd`
- `com.apple.sosd`
- `com.apple.speechmodeltrainingd`
- `com.apple.spotlightknowledged`
- `com.apple.spotlightknowledged.updater`
- `com.apple.stickersd`
- `com.apple.storagedatad`
- `com.apple.suggestd`
- `com.apple.syncdefaultsd`
- `com.apple.telephonyutilities.callservicesd`
- `com.apple.textunderstandingd`
- `com.apple.tipsd`
- `com.apple.triald`
- `com.apple.tvremoted`
- `com.apple.voicebankingd`
- `com.apple.voiced`
- `com.apple.wcd`
- `com.apple.weatherd`

</details>
