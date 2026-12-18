#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
xcodebuild -version
xcodebuild -showsdks
xcrun swift --version
bash scripts/generate.sh
project=(-project Resonance.xcodeproj -scheme Resonance)
xcodebuild "${project[@]}" -resolvePackageDependencies
mkdir -p build
out="$(mktemp -d "$PWD/build/run.XXXXXXXX")"
common=("${project[@]}" -derivedDataPath "$out/DerivedData")
device="$(xcrun simctl list devices available -j | python3 scripts/simulator.py)"
sim=("${common[@]}" -configuration Debug -destination "platform=iOS Simulator,id=$device")
echo "Selected simulator $device"
test_flags=('OTHER_SWIFT_FLAGS=$(inherited)')
if [[ "${GITHUB_ACTIONS:-}" == true && "${GITHUB_EVENT_NAME:-}" == push ]]; then
  test_flags=('OTHER_SWIFT_FLAGS=$(inherited) -D LIVE_LYRIC_PROBE')
fi
xcodebuild "${sim[@]}" "${test_flags[@]}" build-for-testing
xcrun simctl bootstatus "$device" -b
xcrun simctl io "$device" recordVideo --codec=h264 "$out/Playback.mp4" &
recorder=$!
stop_recording() {
  kill -INT "$recorder" 2>/dev/null || true
  wait "$recorder" || true
}
trap stop_recording EXIT
test_status=0
xcodebuild "${sim[@]}" -only-testing:ResonanceTests/ScaleTests -parallel-testing-enabled NO -resultBundlePath "$out/Tests.xcresult" test-without-building || test_status=$?
stop_recording
trap - EXIT
xcrun xcresulttool export attachments --path "$out/Tests.xcresult" --output-path "$out/Screenshots"
if test -s "$out/Playback.mp4"; then mv "$out/Playback.mp4" "$out/Screenshots/"; fi
if [ "$test_status" -ne 0 ]; then exit "$test_status"; fi
xcodebuild "${common[@]}" -configuration Release -destination 'generic/platform=iOS' \
  -sdk iphoneos CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO build

app="$out/DerivedData/Build/Products/Release-iphoneos/Resonance.app"
test -x "$app/Resonance"
test -f "$app/Assets.car"
test -s "$app/CodecLicenses.txt"
for name in ogg vorbis opus; do
  test -s "$app/Frameworks/$name.framework/$name"
done
test -s "$app/ZIPLicense.txt"
cmp LICENSE "$app/ResonanceLicense.txt"
for sample in OggFixtures AudioFixtures SyncSamples GainSamples; do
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
