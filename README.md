**English** | [한국어](README.ko.md)

# Sony Tether

Sony Tether connects an older Sony mirrorless camera to an Android phone over Wi-Fi. It was built for the
**Sony α6500 (ILCE-6500)**, one of the cameras that can run **PlayMemories Camera Apps**. There are two halves. The
first is **Tether Cam**, an app that is sideloaded onto the camera's own Android-based platform. It serves live view,
camera control and every new photo over a small HTTP API. The second is **Tether**, a Flutter app for the phone. It
finds the camera on the network and gives you live view with shooting aids, a remote shutter with exposure dials, the
camera's Fn settings, and timer, interval and bracketing jobs. It also downloads each photo right after it is taken,
saves it to the phone's gallery, and can clear the photos it already has off the memory card. The repository also holds
a few small research tools that were used to reverse-engineer the camera, and an optional NFC relay so that touching
the phone to the camera opens Tether.

> Status: a personal project that works on one α6500 and one Android phone. Several features are experimental (see
> [Limitations](#compatibility-and-limitations)). The camera screen and the phone app's interface are in Korean.


## Why I built it

The α6500 came out in 2016 and is now close to ten years old, but it is still a very capable camera. What has aged
badly is everything around it: Sony's own remote app is slow to connect and slow to show live view, transferring
photos to a phone takes ages, and there is little you can actually do once connected. Sony Tether started as a fix for
that — a fast tether for shooting from the phone, and a proper way to manage the photos that come off the camera.

## Highlights

- **No duplicate photos.** Shots taken while tethered go to the phone app only, straight into one `Pictures/Tether`
  album. Older shots stay on the SD card until *you* choose to import them from the SD card tab, so the same photo
  doesn't end up stored twice in different places.
- **Safe card clean-up.** The camera's card is cleared only of shots whose original has been received in full and is
  already in the phone's gallery, so you can free the card without worrying about losing anything.
- **Fast transfer.** A preview appears right after each shot and the original follows, streamed to a file with
  automatic retry after a Wi-Fi dropout.
- **EXIF at a glance.** Swipe with two fingers on any photo to see aperture, shutter, ISO, compensation and file size;
  if the camera clock was wrong, the shooting time can be fixed in the original's EXIF.
- **Shows the Recipe Lab recipe.** If the photo was taken with [Recipe Lab Plus](https://github.com/byxhe/recipe-lab-sony-pmca/tree/feat/artist-tag)
  (my fork of Recipe Lab that writes the applied recipe name into the camera's Photographer field), the EXIF view
  shows that recipe name on its own line; any other Photographer/Artist value is shown as the author.
- **Works with the Galaxy Gallery.** The heart button sets Android's own *favourite* flag on the saved photo, so
  favourites show up in Samsung Gallery (and any other gallery that uses the system flag), not just inside the app.
- **Real shooting tools on the phone.** Live view with focus peaking, zebra, waveform, vectorscope and false colour;
  exposure dials, the camera's Fn settings, and timer, interval and bracketing jobs run by the camera itself.
- **Reconnects on its own.** The app finds the camera automatically, keeps the link alive in the background, and an
  optional NFC tag reopens it with a touch.

---

## Features

### Tether Cam (`camera-app/`, runs on the camera)

**Connection**
- The camera joins a Wi-Fi network, normally the phone's hotspot. You register it once in the camera's Wi-Fi settings,
  which the app can open from its Fn menu. After that the camera reconnects on its own.
- It announces itself once a second with a UDP broadcast on port 47800 (`SONYTETHER 1 <ip> 8080 <model>`), so the
  phone finds it without an IP address being typed in.
- It runs an HTTP server on port 8080 (API below). There is also a small browser test page at `/` with live view and a
  shutter button.
- It reports the real model name (`ILCE-6500`) rather than the platform name, and puts the Wi-Fi radio back the way it
  found it when the app leaves the screen.

**Live view**
- Hardware-encoded JPEG frames from the camera's `YUVPlaneExtractor`: 640×424 at about 20–25 fps, streamed as MJPEG
  (`multipart/x-mixed-replace`).
- Live view runs only while someone is watching, pauses while the camera captures, and drops to 5 fps while a photo is
  being downloaded so the photo gets the bandwidth.

**Photo delivery**
- New shots are announced on a newline-delimited JSON event stream (`/events`). Every event has a sequence number. A
  phone that reconnects within the same run of the app gets the events it missed (up to the last 50), so a shot taken
  during a dropout still arrives as a shot.
- A second watcher polls the newest DCIM folders every 2 seconds. It catches shots the camera's "stored" callback
  sometimes fails to report.
- For each shot the camera can serve three sizes: the **original** JPG/ARW, a **~1616×1080 preview** cut from the
  JPG's MPF index (falling back to the camera's own screennail), or the **160×120 EXIF thumbnail**. Small previews show
  up on the phone almost at once, and the original follows.
- `/list` lists the stills on the card, newest first, pairing each JPG with its ARW, so the phone can browse the card
  and import older shots.

**Card clean-up**
- The phone can ask the camera to delete shots it has safely received. Deletion goes through the camera's own image
  database (`AvindexStore`), so in-camera playback stays consistent.
- Requests are checked (the file size must match), stored in a queue that survives power-off, and carried out only
  while the camera is closed and idle. Shots with a RAW file are left alone unless the user deletes them by hand.

**Remote control**
- Shutter: autofocus, then one frame.
- Exposure: aperture and shutter speed step one notch at a time (what's available depends on the P/A/S/M mode dial).
  ISO, exposure compensation and white balance are set from the camera's supported lists.
- Fn settings: focus mode, focus area, metering, drive, white balance, DRO and picture effect, plus silent shooting.
  These can be read and set over HTTP.
- Shooting jobs that run *on the camera*, so they keep going if the phone drops: self-timer, interval shooting
  (count × seconds), and exposure bracketing (3 or 5 frames, stepping exposure compensation and restoring it
  afterwards).
- Touch focus at a point and manual-focus nudges. Both are **experimental**, because the coordinate space of
  `setFocusPoint` is undocumented.

**On-camera interface**
- A shooting screen modelled on the camera's own. DISP cycles through basic, full status, and a "for viewfinder"
  information panel. The display includes a rule-of-thirds grid and a focus frame (white while focusing, green when
  locked, red when focus failed).
- Uses the camera's own Custom Key assignments (read with `Settings.getKeyFunction`), so the buttons do what they do in
  the camera's own shooting mode. Setting changes appear in a strip along the bottom, like the camera's own.
- An Fn menu with the app's own items: viewfinder/monitor switch, silent shooting, grid, detailed log, Wi-Fi settings,
  a read-only settings scan, and quit.
- A button that switches between the viewfinder and the monitor, using the camera's "active display" setting. The
  original setting is restored when the app closes.
- Tapping the camera's touch screen moves the focus point (**experimental**).
- All drawings (metering, focus area and drive icons) are the app's own. No Sony artwork is used. Korean text is drawn
  with a bundled subset of Noto Sans KR, because the firmware font has no Hangul.
- A diagnostic log is kept in the app's internal storage, never on the memory card, and is served at `/log`, along
  with `/status` and `/files` for storage health.

### Tether phone app (`phone-app/`, Flutter, Android)

**Connecting**
- Finds the camera by listening for the UDP beacon. At the same time it sweeps the phone's /24 subnets for
  `:8080/info`, because broadcasts aren't always delivered on the phone's own hotspot.
- Reconnects on its own. If the event stream is silent for 25 seconds, the app treats the link as dead and opens it
  again.
- A foreground service with a wake lock and a Wi-Fi lock keeps the link alive while the app is in the background.
- With NFC on, touching the phone to the camera while the app is open makes it reconnect.

**Shooting**
- A large shutter button that shows progress while the camera is busy.
- A Capture One–style camera card showing mode, shutter, aperture, ISO and compensation. Values are set with
  drag-to-turn dial rulers with haptic ticks, or picked directly. Tapping the mode letter changes P/A/S/M where the
  mode dial allows.
- The camera's Fn settings as tiles, using the same drawings and names as on the camera, plus a silent-shooting
  toggle.
- A shooting sheet for self-timer, interval, bracketing and manual-focus nudges, all carried out on the camera.

**Live view**
- MJPEG live view, with tap to focus (experimental) and a full-screen mode.
- Shooting aids computed on the phone: grid, histogram, focus peaking, zebra, waveform, vectorscope (with a skin-tone
  line), false colour, EL Zone stops, and crop masks (1:1, 4:5, 16:9, 2.39:1).
- An optional see-through floating shutter in full-screen views. You can drag it anywhere, and its position is
  remembered.

**Photos**
- Each new shot appears first as a ~1616 px preview, then the original is downloaded. The download is streamed to a
  file, retried after a dropout, and can be cancelled. A progress line shows the estimated time left.
- Auto-save copies the originals into the phone's gallery in a `Pictures/Tether` album. The received-photos list is
  kept on disk, so it survives disconnects and app restarts.
- Review screen: pinch to zoom and swipe between shots. A two-finger swipe shows the shooting info (aperture, shutter,
  ISO, compensation, file size and so on). While you're on the newest shot, new arrivals take over the screen.
- Star ratings (0–5) are stored in the app. The heart sets Android's own *favourite* flag on the gallery copy.
- **Shooting-time fix:** if the camera's clock was wrong, the app can rewrite the EXIF `DateTime`,
  `DateTimeOriginal` and `DateTimeDigitized` values of the original in place. The values keep the same length, so
  nothing else in the file moves.
- Gallery with two tabs. **Tether photos** shows everything received. **SD card** shows every shot on the camera's card
  (the last listing is cached, so you can browse it with the camera away), with swipeable previews and import of
  older shots.
- Drag-to-select grids (swipe sideways across the shots, then move anywhere) for importing or deleting several shots
  at once.
- **Card clean-up:** deletes from the camera's card only the shots whose original is safely on the phone, saved in the
  gallery, received whole and JPG-only. You can also delete shots by hand.

**Layout and look**
- Separate layouts for upright and sideways orientation, tuned for foldable phones (cover and inner screens). Sideways
  views are full screen and draw under the camera punch hole.
- Two themes: *Basic* (flat) and *Liquid Glass* (translucent glass panels over a blur of the current photo).

### Helper and research tools

| Component | Runs on | What it does |
|---|---|---|
| `camera-probe/` (Tether Probe) | camera | Tries several ways of getting live view frames out of the camera: the stock `Camera` preview callback, `YUVPlaneExtractor` with different encoder options, and `CameraSequence` preview sequences. Each attempt is logged with its frame rate and sizes. Frames are served over MJPEG with a latency clock page (`/`, `/stream`, `/frame.jpg`, `/log`, `/status`). This is how the live view settings Tether Cam uses were found. |
| `slot-finder/` (Slot Finder) | camera | A **read-only** scanner for the camera's internal settings store, using Recipe Lab's native library. ENTER scans every readable slot for a marker text and takes a snapshot. DOWN scans again and lists every slot that changed. It was used to find the slots behind menu items such as Copyright Info. Results go to `TETHSLOT/LOG.TXT` on the card. It never writes a slot. |
| `nfc-relay/` (Tether NFC) | phone | The α6500's NFC tag only opens Sony's Imaging Edge Mobile (`com.sony.playmemories.mobile`). This tiny stand-in uses that package name, catches the tag, and opens Tether instead. It can't be installed alongside Imaging Edge Mobile. Optional, and meant for personal use. |
| `ui-deck/` | desktop | Design tooling. `build.js` generates an editable PowerPoint deck of the phone app's screens at their real dp proportions (needs `pptxgenjs` and a theme helper that isn't included). `fixfont.py` fixes the Korean fonts in the generated deck. `ios27-mockup.html` is a static mockup of the Liquid Glass theme. |
| `research/` | — | Layout reference screenshots (upright phone, small phone on its side, tablet on its side). |
| `libs/` | build | `stubs.jar` and `framework.jar` from the OpenMemories framework. They are compile-time stand-ins for Sony's camera APIs; the camera supplies the real classes. |
| `install-camera-app.sh` | macOS | Installs an APK on the camera over USB with Sony-PMCA-RE. |

---

## Architecture

```mermaid
flowchart LR
  subgraph Camera["Sony α6500 (PlayMemories Camera Apps platform)"]
    TC["Tether Cam<br/>HTTP :8080 + UDP beacon :47800"]
    FW["Camera firmware APIs<br/>(CameraEx, YUVPlaneExtractor,<br/>AvindexStore, settings store)"]
    TC <--> FW
  end
  subgraph Phone["Android phone"]
    APP["Tether (Flutter)"]
    SVC["Foreground service<br/>(wake + Wi-Fi lock)"]
    GAL["Gallery: Pictures/Tether"]
    RELAY["Tether NFC relay (optional)"]
    APP --- SVC
    APP --> GAL
  end
  TC -- "UDP broadcast: SONYTETHER 1 ip port model" --> APP
  APP -- "HTTP: /events (NDJSON), /live (MJPEG),<br/>/file, /preview, /thumb, /list, control" --> TC
  Camera -. "NFC tag touch" .-> RELAY
  RELAY -. "opens" .-> APP
```

Everything runs over plain HTTP/1.0 on the shared Wi-Fi network, usually the phone's hotspot. There is no cloud
service, no Sony app and no PTP. USB is used only once, to install the camera app.

### Camera HTTP API (port 8080)

| Endpoint | Purpose |
|---|---|
| `GET /info` | Camera JSON: model, app version, IP, SSID, live viewers |
| `GET /events[?after=&boot=]` | Held-open NDJSON event stream (`hello`, `photo`, settings, notices). A `ping` is sent every 10 s. Missed events are resent within the same run |
| `GET /live` | MJPEG live view |
| `GET /file?path=DCIM/…` | An original file from the card |
| `GET /preview?path=` | ~1616×1080 preview of a stored photo |
| `GET /thumb?path=` | 160×120 EXIF thumbnail |
| `GET /list?limit=N` | Newest N stills on the card (JPG and ARW paired) |
| `GET /delete?path=&size=[&user=1]` | Queue a deletion through the camera's image database |
| `GET /shutter` | Autofocus and take a picture |
| `GET /exposure[?op=]` | Exposure state. `op` = `ap+ ap- ss+ ss- iso=N ev=N wb=NAME` |
| `GET /settings`, `GET /setting?kind=&value=` | Read or change focus mode, area, metering, drive, WB, DRO, effect, silent |
| `GET /timer?s=N`, `/interval?count=&sec=`, `/bracket?count=3\|5&step=`, `/stop`, `/job` | Shooting jobs run on the camera |
| `GET /focus?x=&y=`, `GET /mf?d=-2..2` | Touch focus and manual focus nudges (experimental) |
| `GET /log`, `/status`, `/files` | Diagnostics |
| `GET /` | Browser test page |

The API has no authentication. Use it only on a network you trust, such as your own hotspot.

---

## Repository layout

| Path | Contents |
|---|---|
| `camera-app/` | Tether Cam: Java sources (`src/com/sonytether/cam`), manifest, Korean font subset (`assets/fonts`, OFL), Recipe Lab native library (`lib/armeabi`), `build.sh`, `tools/subset-font.py` |
| `phone-app/` | Tether: Flutter app (`lib/`), Android host code (`android/`, Kotlin `MainActivity` and `TetherService`), widget and unit tests (`test/`) |
| `camera-probe/` | Tether Probe: live view extraction experiments |
| `slot-finder/` | Slot Finder: read-only settings store scanner |
| `nfc-relay/` | Tether NFC: NFC tag → Tether relay for the phone |
| `libs/` | OpenMemories `stubs.jar` / `framework.jar` (compile-only) |
| `ui-deck/` | Design deck generator and mockup |
| `research/` | Layout reference screenshots |
| `install-camera-app.sh` | Camera app installer (macOS, Sony-PMCA-RE) |
| `CHANGES-pending.md` | Working notes on batched UI changes (in Korean) |

---

## Building and installing

No signing keys, APKs or build outputs are included. Each build script creates its own throwaway debug keystore the
first time it runs.

### Camera apps (Tether Cam, Tether Probe, Slot Finder)

These are built without Gradle, the way Recipe Lab is built: `aapt` → `javac --release 8` → `d8 --min-api 10` →
`zipalign` → v1-only signing. The camera's platform is Android 2.3-era and only accepts v1 signatures.

Requirements:
- Android SDK with **build-tools 34.0.0** (`aapt`, `zipalign`, `apksigner`), **build-tools 36.0.0** (for `d8.jar`),
  and **platform android-35** (`android.jar`)
- A JDK that supports `javac --release 8`, plus `keytool`

```sh
cd camera-app && ./build.sh        # → camera-app/TetherCam.apk
cd camera-probe && ./build.sh      # → camera-probe/TetherProbe.apk
cd slot-finder && ./build.sh       # → slot-finder/SlotFinder.apk
```

The paths can be overridden with `ANDROID_SDK` (default `~/Library/Android/sdk`), `BUILD_TOOLS`, `D8_TOOLS` and
`PLATFORM_JAR`.

**Installing on the camera** (macOS):

```sh
zsh install-camera-app.sh camera-app/TetherCam.apk
```

The first run clones [Sony-PMCA-RE](https://github.com/ma1co/Sony-PMCA-RE) into `~/Sony-PMCA-RE` and sets up a Python
virtual environment for it. This needs git, python3 and Homebrew's `libusb`. Set the camera's *USB Connection* to
*Mass Storage* and plug it straight into the Mac, with no hub. The script unmounts the camera's card, keeps macOS's
photo-import service away during the install, and runs `pmca-console.py install` with `sudo` (you'll be asked for your
password). Start the app from the camera's *Application List*.

On other systems, run Sony-PMCA-RE yourself: `pmca-console.py install -f TetherCam.apk`.

### Phone app (Tether)

Requirements: the **Flutter SDK** (Dart ≥ 3.13) and the Android SDK. The NDK version is whatever your Flutter version
picks (`flutter.ndkVersion`).

```sh
cd phone-app
flutter pub get
flutter test                       # unit and widget tests
flutter build apk --release        # or: flutter run
```

Main packages: `gal` (gallery saving), `exif`, `nfc_manager` / `ndef_record`, `shared_preferences`, `path_provider`.
The Android project targets Flutter's default SDK levels. Some features need newer Android versions: the favourite flag
needs Android 11 or later, and the notification permission prompt appears on Android 13 or later. An `ios/` folder
exists from the Flutter template, but the app has only been built and used on Android.

### NFC relay (optional)

```sh
cd nfc-relay && ./build.sh         # → nfc-relay/TetherNfcRelay.apk (min SDK 26)
adb install nfc-relay/TetherNfcRelay.apk
```

This script uses fixed SDK paths (`~/Library/Android/sdk`, build-tools 34.0.0 and 36.0.0, android-35). Uninstall Imaging
Edge Mobile first, because the two apps share a package name.

### Using it

1. Turn on the phone's hotspot. Start Tether Cam on the camera, open the Wi-Fi settings from its Fn menu, and join the
   hotspot (only needed once).
2. Open Tether on the phone. It finds the camera on its own, and the camera screen shows that the phone has connected.
3. Shoot with the camera or from the phone. Previews and then originals appear on the phone, and are saved to
   `Pictures/Tether` if auto-save is on.

---

## Compatibility and limitations

- **Camera:** developed and tested only on the **Sony α6500** with PlayMemories Camera Apps support. Other cameras on
  the same platform (for example the α6000, α6300 and α7 II series) may partly work but are untested. Some defaults,
  such as the fallback key assignments and which dial does what, follow one α6500's settings.
- **Phone:** Android only. The layouts were tuned on a foldable phone but adapt to other screen sizes.
- **Language:** the camera screen and the phone app's interface are in Korean only. Code comments and this README are
  in English.
- **Experimental:** touch focus and manual-focus nudges (the focus point coordinates are not mapped reliably), touch
  input on the camera's own panel, and the settings-store scans.
- **Live view** is limited to what the camera's hardware encoder gives apps: 640×424 at about 20–25 fps, with some
  latency.
- **Card clean-up** only deletes JPG-only shots automatically. Shots with RAW files are kept unless you delete them
  yourself.
- The camera app's internal storage is very small, so the log is capped and trimmed.
- The HTTP API is unauthenticated and unencrypted.
- Installing third-party apps on the camera uses an unofficial method. It may stop working, and in the worst case it
  could leave the camera needing a reset or service.

---

## Credits and licenses

- **OpenMemories framework** by ma1co — `libs/stubs.jar` and `libs/framework.jar`, used as compile-time stand-ins for
  Sony's camera APIs. MIT License; see `libs/OPENMEMORIES-LICENSE.txt`. <https://github.com/ma1co/OpenMemories-Framework>
- **Recipe Lab** native settings-store library (`librecipelab.so`) and its JNI binding class
  `com.voxivoid.recipelab.NativeBackup`, used by Tether Cam and Slot Finder. MIT License, © 2026 André Domingues; see
  `camera-app/lib/RECIPE-LAB-LICENSE.txt`.
- **Sony-PMCA-RE** by ma1co — used by `install-camera-app.sh` to install apps on the camera. It is downloaded at install
  time and not included here. <https://github.com/ma1co/Sony-PMCA-RE>
- **Noto Sans KR** (Google / Adobe), subset as `camera-app/assets/fonts/TetherKR-Regular.ttf`. SIL Open Font License
  1.1; see `camera-app/assets/fonts/OFL.txt`.
- Flutter and the Dart packages listed in `phone-app/pubspec.yaml`, under their own licenses.

The live view aids (waveform, vectorscope, false colour, EL Zone) follow the ideas of Sony's Monitor & Control app, but
they are this project's own implementation.

---

## Disclaimer

This is an **unofficial** hobby project. It is **not affiliated with, endorsed by, or supported by Sony**. "Sony",
"α", "PlayMemories", "Imaging Edge" and related names are trademarks of their owners and are used only to describe
compatibility. Installing unofficial apps on a camera is done **at your own risk**. It may void your warranty, and
the authors accept no responsibility for damage to cameras, phones, memory cards or photos. Keep backups of anything
you care about.
