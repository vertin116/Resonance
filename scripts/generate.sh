#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
tools="$(mktemp -d)"
version=2.49.1
digest=85a9fc411a8d0c1679093b9cd56f6cc4d6b360758eb8a0819cc730e10730f63b
# Only cache public archives. Verify even exact cache hits before extraction.
archives="$PWD/build/downloads"
mkdir -p "$archives"
fetch_verified() {
  local url="$1" file="$2" sha="$3"
  if [[ -f "$file" ]] && echo "$sha  $file" | shasum -a 256 -c - >/dev/null 2>&1; then
    return
  fi
  local tmp
  tmp="$(mktemp "$archives/.download.XXXXXXXX")"
  curl -fsSL --proto '=https' --proto-redir '=https' --retry 3 --connect-timeout 15 --max-time 180 "$url" -o "$tmp"
  echo "$sha  $tmp" | shasum -a 256 -c -
  mv -f "$tmp" "$file"
}
fetch_verified "https://github.com/yonaskolb/XcodeGen/releases/download/$version/xcodegen.zip" "$archives/xcodegen.zip" "$digest"
ditto -x -k "$archives/xcodegen.zip" "$tools"
mkdir -p build/codecs
fetch_codec() {
  local name="$1" version="$2" digest="$3"
  local archive="$archives/$name.zip"
  fetch_verified "https://github.com/sbooth/$name-binary-xcframework/releases/download/$version/$name.xcframework.zip" "$archive" "$digest"
  ditto -x -k "$archive" build/codecs
}
fetch_codec ogg 0.1.3 0c06ea645c6ca187e66442717eb856c09e2b969545e880300639b41f7b83ae98
fetch_codec vorbis 0.1.2 063843e2bfd1e85e445e3d03d4263268118dfb91406f5e74c33ce68a02865247
fetch_codec opus 0.3.0 bae1b26f2e0e3e45c9fe001b73302d7cc9cb0f8a8db8f75956c87e2bb062a73e
"$tools/xcodegen/bin/xcodegen" generate --spec project.yml
