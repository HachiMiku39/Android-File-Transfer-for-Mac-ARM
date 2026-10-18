#!/bin/bash
# Official arm64 scrcpy binary plus complete corresponding third-party sources.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
CACHE="${AFT_CACHE:-$ROOT/.build/deps}"
mkdir -p "$CACHE" "$ROOT/.build/mirror" "$ROOT/.build/licenses/scrcpy"
fetch() {
  local url="$1" file="$2" sha="$3" fallback="${4:-}"
  if [[ ! -f "$CACHE/$file" ]]; then
    if ! curl --fail --location --retry 2 --connect-timeout 10 --max-time 180 "$url" -o "$CACHE/$file"; then
      [[ -n "$fallback" ]] || return 1
      curl --fail --location --retry 2 --connect-timeout 10 --max-time 180 -H 'Accept: application/octet-stream' "$fallback" -o "$CACHE/$file"
    fi
  fi
  echo "$sha  $CACHE/$file" | shasum -a 256 -c -
}
fetch https://github.com/Genymobile/scrcpy/releases/download/v5.0.1/scrcpy-macos-aarch64-v5.0.1.tar.gz scrcpy-macos-aarch64-v5.0.1.tar.gz 33611e51977a8289e2e124b220f727895181ef2eb9060e0987a4dc2db9cf0d6b https://api.github.com/repos/Genymobile/scrcpy/releases/assets/620992787
tar xzf "$CACHE/scrcpy-macos-aarch64-v5.0.1.tar.gz" -C "$ROOT/.build/mirror" --strip-components=1
# Use the app's pinned Platform Tools, not the redundant adb in the upstream archive.
rm -f "$ROOT/.build/mirror/adb"
cp -R "$ROOT/Resources/MirrorLicenses/." "$ROOT/.build/licenses/scrcpy/"
echo 'Official scrcpy 5.0.1 arm64 binary verified.'
