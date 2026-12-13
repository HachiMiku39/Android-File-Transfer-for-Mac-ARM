## 0.2.1 Preview

### UI Redesign & macOS Polish
- **Native macOS Sidebar Layout:** replaced the top tab bar with a translucent sidebar featuring app icon branding, color-coded SF Symbol badges, and persistent File Transfer / Tools state across tab switches (while still stopping Device Control preview and finalizing recordings on leave).
- **Unified Design System:** introduced consistent surface cards, status pills (with pulsing indicators for active preview/recording), device state badges, color-coded file icons, and a dark auto-scrolling console box with one-click copy and clear controls.
- **File Transfer Enhancements:** added clickable breadcrumb path navigation, instant in-folder filename filtering, visual storage capacity bar, Finder drag-and-drop upload, right-click context menu (Open / Download / Delete), and clear empty-state views.
- **Device Control & Tools Enhancements:** reorganized Smooth Mirroring and capture controls, dark phone preview stage with live resolution badge, grouped remote control deck (Navigation, Hardware Keys, D-Pad, Text Input), one-click **Show in Finder** for saved screenshots/recordings, and side-by-side ADB / Fastboot cards.
- **Complete 4-Language Localization:** expanded to 174 UI keys across English, Simplified Chinese, Traditional Chinese, and Japanese.

### Bug Fixes & Stability
- **MTP Transfer & Session Fixes:**
  - Fixed multi-file and recursive folder transfer cancellation so cancelling between files or right at file boundaries reliably stops the entire transfer operation.
  - Eliminated `O(N²)` remote directory listing during recursive folder uploads by caching existing names per directory.
  - Added `MTPModel` `deinit` cleanup and explicit `disconnect()` to prevent USB session leaks and stale file lists when deselecting a device or storage.
  - Fixed SwiftUI `onChange` reconnect races, moved `setenv("AFT_USB_COMPAT", ...)` to the main thread before opening sessions, refreshed storage free space on folder refresh, and cleared stale download progress bars on completion.
  - Hardened C bridge (`Bridge.c`): switched `aft_upload` from `stat` to `lstat`, cleared libmtp error stack before checks, and added `strdup` NULL guards.
- **ADB / Fastboot & Mirroring Fixes:**
  - Added streaming `UTF8StreamDecoder` to prevent multi-byte CJK/emoji corruption across pipe and PTY read boundaries.
  - Fixed mirroring log line splitting caused by injecting extra newlines on every PTY read chunk.
  - Preserved ADB output when chaining `fastboot devices` during device refresh, prevented chained commands after Stop, added `SIGKILL` fallback + `deinit` cleanup, and ensured interactive shell temporary `.command` scripts clean up via `trap ... EXIT`.
  - Recognized ADB `authorizing` state and removed trailing spaces in device labels.
- **Device Control & Video Export Fixes:**
  - Added `DeviceController` `deinit` timer invalidation, cancelled delayed `SIGKILL` work items on normal exit, avoided empty text submit errors, and cleared text input after sending.
  - Added per-frame `autoreleasepool` in `VideoExporter.export` to prevent memory growth during long 60/120 FPS exports and corrected floating-point frame count rounding tolerance.

### Validation
- Native arm64 build, 13 bundled Mach-O architecture/dependency/signature checks, core + streaming UTF-8 + device control tests, PNG original bytes/dimensions and 30/60/120 FPS constant-frame-rate MP4 export verification, 174-key × 4-language localization checks, bundled ADB/Fastboot/scrcpy version checks, and MTP probe all passed.
- Live phone hardware tests from 0.2.0 (Xiaomi 15 Ultra USB 3 MTP 1 GiB throughput & SHA-256, 3200×1440 PNG capture, scrcpy 30/60/120 FPS logs) were not re-run for this UI/bugfix release.

Requires Apple Silicon and macOS 13+. Ad-hoc signed, not Developer ID signed/notarized. macOS 28 remains unverified. Download `Android-File-Transfer-Mac-ARM.zip`; `Android-File-Transfer-Mac-ARM-Sources.zip` includes corresponding scrcpy and library sources, build recipes, and licenses. Verify both archives with `SHA256SUMS.txt`.
