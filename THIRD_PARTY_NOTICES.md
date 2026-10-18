# Third-party components

The Swift UI and C bridge in this repository are MIT licensed. No Google Android
File Transfer binary, artwork, private framework or proprietary UI source is reused.

## libmtp 1.1.22

- Upstream: https://github.com/libmtp/libmtp
- Release: https://github.com/libmtp/libmtp/releases/tag/v1.1.22
- License: LGPL-2.1; upstream copyright notices are preserved in its source archive.
- Changes: `scripts/patch-mtp.py` selects a 1 MiB USB bulk buffer for SuperSpeed
  devices, preserves legacy iRiver buffers, and provides a 16 KiB compatibility mode.
- Archive SHA-256: `c3fcf411aea9cb9643590cbc9df99fa5fe30adcac695024442973d76fa5f87bc`.

## libusb 1.0.29

- Upstream: https://github.com/libusb/libusb
- License: LGPL-2.1-or-later; no source changes.
- Archive SHA-256: `5977fc950f8d1395ccea9bd48c06b3f808fd3c2c961b44b0c2e6e29fc3a70a85`.
- Configure uses `ac_cv_func_pipe2=no` to retain macOS 13 runtime support with
  newer SDKs, and a fixed libtool command-size cache value.

Both libraries are dynamically linked. `scripts/build-deps.sh` downloads the
exact corresponding upstream sources; the archives and complete LGPL texts are
also included in release source bundles. Users can build modified libraries and
replace the dylibs in `Contents/Frameworks`, then re-sign the app ad hoc with
`codesign --force --deep --sign - 'Android File Transfer ARM.app'`.

## Android SDK Platform Tools 37.0.1

- Official package: https://dl.google.com/android/repository/platform-tools_r37.0.1-darwin.zip
- Official documentation: https://developer.android.com/tools/releases/platform-tools
- Archive SHA-256: `ee39ad5967e95c2a07f04dbcbde96b1a0c916ba376096db5d2f498b7727a5d1d`.
- Bundled executables and helpers are the official Darwin tools with their
  Intel slices removed. No source code changes were made to these programs.
- All component copyright and license notices are distributed verbatim in
  `Contents/Resources/platform-tools/NOTICE.txt` and the app's `licenses` folder.
- AOSP source: https://android.googlesource.com/platform/packages/modules/adb/
  and https://android.googlesource.com/platform/system/core/+/main/fastboot/.

The MIT license for this project does not replace the licenses of these components.

## scrcpy 5.0.1 and its static dependencies

- Upstream: https://github.com/Genymobile/scrcpy/tree/v5.0.1
- Official arm64 macOS archive SHA-256: `33611e51977a8289e2e124b220f727895181ef2eb9060e0987a4dc2db9cf0d6b`.
- scrcpy is Apache-2.0. The bundled executable/server come from the official archive; the redundant upstream adb is omitted in favor of the app's pinned Platform Tools. The executable is re-signed ad hoc without source changes.
- The upstream macOS build statically links SDL 3.4.18 (zlib license), FFmpeg 9.0.2 (LGPL-2.1-or-later configuration; no GPL/nonfree options in the upstream build recipe), dav1d 1.5.4 (BSD-2-Clause) and libusb 1.0.30 (LGPL-2.1-or-later). zlib is used by the decoder. Original copyright/license texts are in `Resources/MirrorLicenses` and the packaged app's `licenses/scrcpy` directory.
- `scripts/fetch-mirror-sources.sh` pins and checks every corresponding source archive. The release Sources ZIP contains scrcpy's complete source at commit `a60891aea193d92e7e5c3942700eca63f9d19a5f`, all the above library sources, and this project's complete source. Upstream build recipes under `scrcpy/release/build_macos.sh` and `scrcpy/app/deps/` document the static build flags, dependency configuration and server build.
- To rebuild/relink with modified libraries, extract the source archives, install the tools listed in scrcpy's `doc/build.md`, and use its `app/deps` and `release/build_macos.sh aarch64` recipes (or follow `doc/build.md` for a shared-library client build with the bundled matching server). Place the resulting client/server in `Contents/Resources/scrcpy`, include any shared libraries for your chosen build, and re-sign the modified app ad hoc. The app locates them relative to its own bundle; no fixed external binary path is required.
- Reverse engineering for debugging modifications to LGPL components is permitted; this project's MIT license imposes no restriction on replacing or relinking them. Device-side server transfer is temporary; no phone APK is installed.
