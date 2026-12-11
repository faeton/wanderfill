#!/bin/bash
# Builds the watch prototype, installs it on one watch simulator and screenshots each
# scenario of RadarFixture (invented stops, injected position; no phone, no account).
#
#   apple/Watch/Tools/watch-shots.sh <out dir> <watch simulator UDID> [scenario...]
#
# Writes <out dir>/derived-watch/ (the build) and <out dir>/shots/<udid>-<scenario>.png.
# Boots the simulator if it is not booted; never erases it.
set -u
out=${1:?out dir}; udid=${2:?watch simulator UDID}; shift 2
scenarios=("$@")
[ ${#scenarios[@]} -eq 0 ] && scenarios=(radar northup calibrate stale coarse lost nofix notrip alldone inside wide list detail)
here="$(cd "$(dirname "$0")/.." && pwd)"
bundle=com.faeton.wanderfill.watchhost.watchkitapp
mkdir -p "$out/shots"
cd "$here" || exit 2
xcodegen generate --quiet || exit 2
xcodebuild build -project WanderWatch.xcodeproj -scheme WanderWatch \
  -destination "platform=watchOS Simulator,id=$udid" -derivedDataPath "$out/derived-watch" \
  > "$out/watch-build.log" 2>&1 || { grep error: "$out/watch-build.log"; exit 1; }
xcrun simctl boot "$udid" 2>/dev/null
xcrun simctl bootstatus "$udid" -b > /dev/null
xcrun simctl install "$udid" "$out/derived-watch/Build/Products/Debug-watchsimulator/WanderWatch.app" || exit 1
for s in "${scenarios[@]}"; do
  xcrun simctl terminate "$udid" "$bundle" > /dev/null 2>&1
  xcrun simctl launch "$udid" "$bundle" -scenario "$s" > /dev/null || exit 1
  sleep 4
  xcrun simctl io "$udid" screenshot "$out/shots/$udid-$s.png" > /dev/null 2>&1
  echo "$out/shots/$udid-$s.png"
done
