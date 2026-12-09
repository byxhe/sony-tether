# Tether (phone app)

This is the Flutter app for Android that pairs with **Tether Cam**, which runs on a Sony α6500. It finds the camera on
Wi-Fi and gives you live view with shooting aids, a remote shutter and exposure dials, the camera's Fn settings, and
camera-side timer, interval and bracketing jobs. It downloads every new photo (a preview first, then the original),
saves the photos to `Pictures/Tether`, and can clear shots it already holds off the camera's card. See the
[top-level README](../README.md) for the whole system, the camera's HTTP API, and the limitations.

The interface is in Korean.

## Source map

| File | What it holds |
|---|---|
| `lib/main.dart` | App shell: connecting and reconnecting, NFC reconnect, the event stream, photo downloads, auto-save, card clean-up, upright and sideways layouts |
| `lib/camera_client.dart` | Discovery (UDP beacon on port 47800 plus a /24 sweep for `:8080/info`) and the HTTP client: events, MJPEG, files, previews, control |
| `lib/photo_store.dart` | The list of received photos on disk (preview first, then the original), ratings, the cached card listing |
| `lib/review_page.dart` | Full-screen review: zoom, swipe, EXIF info, shooting-time fix |
| `lib/gallery_page.dart` | Gallery: "Tether photos" and "SD card" tabs, import, delete |
| `lib/select_grid.dart` | Grid that you select from by dragging a finger |
| `lib/live_assist.dart` | Grid, histogram, peaking, zebra, waveform, vectorscope, false colour, EL Zone, crop masks |
| `lib/live_full_page.dart` | Full-screen live view with tap to focus |
| `lib/ui_parts.dart`, `lib/dial.dart`, `lib/exposure_bar.dart` | Camera card, dial rulers, shutter button, rating stars |
| `lib/camera_settings.dart` | The camera's Fn settings as tiles, with drawings that match the camera's |
| `lib/shoot_sheet.dart` | Self-timer, interval, bracketing and manual focus sheet |
| `lib/float_shutter.dart` | A see-through shutter you can drag around full-screen views |
| `lib/mpf.dart` | Cutting the MPF preview out of JPGs, reading EXIF shooting time, rewriting it in place |
| `lib/app_theme.dart` | Basic and Liquid Glass themes |
| `android/.../MainActivity.kt` | Platform channel: gallery lookups, the favourite flag, the background service, punch-hole insets |
| `android/.../TetherService.kt` | Foreground service with a wake lock and a Wi-Fi lock that keep the link alive |

## Build

```sh
flutter pub get
flutter test
flutter build apk --release
```

You need the Flutter SDK (Dart ≥ 3.13) and the Android SDK. The app has only been built and used on Android.
