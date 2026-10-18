#!/bin/bash
# Official arm64 scrcpy binary plus complete corresponding third-party sources.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
CACHE="${AFT_CACHE:-$ROOT/.build/deps}"
mkdir -p "$CACHE"
fetch() {
  local url="$1" file="$2" sha="$3" fallback="${4:-}"
  if [[ ! -f "$CACHE/$file" ]]; then
    if ! curl --fail --location --retry 2 --connect-timeout 10 --max-time 900 "$url" -o "$CACHE/$file.part"; then
      [[ -n "$fallback" ]] || return 1
      curl --fail --location --retry 2 --connect-timeout 10 --max-time 900 -H 'Accept: application/octet-stream' "$fallback" -o "$CACHE/$file.part"
    fi
    echo "$sha  $CACHE/$file.part" | shasum -a 256 -c -
    mv "$CACHE/$file.part" "$CACHE/$file"
  fi
  echo "$sha  $CACHE/$file" | shasum -a 256 -c -
}
fetch https://codeload.github.com/Genymobile/scrcpy/tar.gz/a60891aea193d92e7e5c3942700eca63f9d19a5f scrcpy-5.0.1-source.tar.gz a0d699fc7388b8252416c49e6293639de39ab76a03e7302ddced56c284d45200
fetch https://ffmpeg.org/releases/ffmpeg-9.0.2.tar.xz ffmpeg-9.0.2.tar.xz 8c3850283eb25fa026482078a04051e0be17347b09ef81a0849bec15a96e002e
fetch https://codeload.github.com/libsdl-org/SDL/tar.gz/refs/tags/release-3.4.18 sdl-3.4.18.tar.gz c4b08b950bd29d83caae0ab8d884298d27046a9d30700fb42841c50992665c90
fetch https://downloads.videolan.org/pub/videolan/dav1d/1.5.4/dav1d-1.5.4.tar.xz dav1d-1.5.4.tar.xz 686616b7c69eb88d44459391ab25cac13b6647a3b288835c5784e71c1514a5c5
fetch https://codeload.github.com/libusb/libusb/tar.gz/refs/tags/v1.0.30 libusb-1.0.30.tar.gz 2ae28adb0bb9558c86135c4e1c11b320b0805461e207a64a6e520a114094bf07
echo 'Corresponding scrcpy and library source archives verified.'
