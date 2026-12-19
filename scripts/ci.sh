#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
stage="${1:-all}"
project=(-project Resonance.xcodeproj -scheme Resonance)

# Each Actions step starts a new shell. Keep one build and simulator per run.
if [[ "$stage" == all || "$stage" == generate ]]; then
  mkdir -p build
  out="$(mktemp -d "$PWD/build/run.XXXXXXXX")"
  if [[ "$stage" == generate ]]; then
    echo "RESONANCE_OUT=$out" >> "${GITHUB_ENV:?Missing Actions environment file}"
  fi
  xcodebuild -version
  xcodebuild -showsdks
  xcrun swift --version
  bash scripts/generate.sh
  if [[ "$stage" == generate ]]; then exit 0; fi
else
  out="${RESONANCE_OUT:?Run generate first}"
fi

if [[ "$stage" == all || "$stage" == resolve ]]; then
  xcodebuild "${project[@]}" -resolvePackageDependencies
  if [[ "$stage" == resolve ]]; then exit 0; fi
fi

common=("${project[@]}" -derivedDataPath "$out/DerivedData")
if [[ "$stage" == all || "$stage" == build ]]; then
  xcrun simctl list devices available -j | python3 scripts/simulator.py > "$out/device"
fi
device="$(cat "$out/device")"
sim=("${common[@]}" -configuration Debug -destination "platform=iOS Simulator,id=$device")
if [[ "$stage" == all || "$stage" == build ]]; then
  echo "Selected simulator $device"
  test_flags=('OTHER_SWIFT_FLAGS=$(inherited)')
  if [[ "${GITHUB_ACTIONS:-}" == true && "${GITHUB_EVENT_NAME:-}" == push ]]; then
    test_flags=('OTHER_SWIFT_FLAGS=$(inherited) -D LIVE_LYRIC_PROBE')
  fi
  xcodebuild "${sim[@]}" "${test_flags[@]}" build-for-testing
  xcrun simctl bootstatus "$device" -b
  if [[ "$stage" == build ]]; then exit 0; fi
fi

verify_tests() {
  local suite="$1" bundle="$2" count="$3"
  xcodebuild "${sim[@]}" -parallel-testing-enabled NO -only-testing:"$suite" \
    -resultBundlePath "$out/$bundle.xcresult" test-without-building
  xcrun xcresulttool get test-results summary --path "$out/$bundle.xcresult" > "$out/$bundle.json"
  python3 scripts/check_results.py "$out/$bundle.json" "$count"
}

if [[ "$stage" == all || "$stage" == unit ]]; then
  minimum=84
  if [[ "${GITHUB_ACTIONS:-}" == true && "${GITHUB_EVENT_NAME:-}" == push ]]; then minimum=85; fi
  verify_tests ResonanceTests UnitTests "$minimum"
  if [[ "$stage" == unit ]]; then exit 0; fi
fi

if [[ "$stage" == all || "$stage" == ui ]]; then
  mkdir -p "$out/Screenshots"
  xcrun simctl io "$device" recordVideo --codec=h264 "$out/Screenshots/Playback.mp4" &
  recorder=$!
  stop_recording() {
    kill -INT "$recorder" 2>/dev/null || true
    wait "$recorder" || true
  }
  trap stop_recording EXIT
  verify_tests ResonanceUITests UITests 8
  stop_recording
  trap - EXIT
  test -s "$out/Screenshots/Playback.mp4"
  if [[ "$stage" == ui ]]; then exit 0; fi
fi

if [[ "$stage" == all || "$stage" == export ]]; then
  xcrun xcresulttool export attachments --path "$out/UITests.xcresult" --output-path "$out/Screenshots/Attachments"
  if [[ "$stage" == export ]]; then exit 0; fi
fi
if [[ "$stage" != all && "$stage" != package ]]; then echo "Unknown stage $stage" >&2; exit 2; fi
test -s "$out/UnitTests.json"
test -s "$out/UITests.json"
xcodebuild "${common[@]}" -configuration Release -destination 'generic/platform=iOS' \
  -sdk iphoneos CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO build

app="$out/DerivedData/Build/Products/Release-iphoneos/Resonance.app"
test -x "$app/Resonance"
for binary in "$app/Resonance" "$app"/Frameworks/{ogg.framework/ogg,vorbis.framework/vorbis,opus.framework/opus}; do
  echo "Checking $binary"
  archs="$(xcrun lipo -archs "$binary")"
  echo "Architectures: $archs"
  test "$archs" = arm64
  xcrun otool -l "$binary" > "$out/load-commands.txt"
  if grep -q 'cmd LC_CODE_SIGNATURE' "$out/load-commands.txt"; then
    echo "Unexpected code signature in $binary" >&2
    exit 1
  fi
done
test -f "$app/Assets.car"
test -s "$app/CodecLicenses.txt"
for name in ogg vorbis opus; do
  test -s "$app/Frameworks/$name.framework/$name"
done
test -s "$app/ZIPLicense.txt"
cmp LICENSE "$app/ResonanceLicense.txt"
for sample in ResourceFixtures OggFixtures AudioFixtures SyncSamples GainSamples; do
  test ! -f "$app/$sample.json"
done
plutil -lint "$app/Info.plist"
test "$(plutil -extract UIBackgroundModes.0 raw "$app/Info.plist")" = audio
test "$(plutil -extract DTPlatformName raw "$app/Info.plist")" = iphoneos
mkdir "$out/Payload"
ditto "$app" "$out/Payload/Resonance.app"
(cd "$out" && ditto -c -k --keepParent Payload Resonance-unsigned.ipa)
unzip -tq "$out/Resonance-unsigned.ipa"
unzip -Z1 "$out/Resonance-unsigned.ipa" | grep -Fx 'Payload/Resonance.app/Resonance'
echo "Output: $out"
python3 scripts/inspect_ipa.py "$out/Resonance-unsigned.ipa"
