#!/bin/bash
# Runs the Wanderfill app's tests on one simulator, with a build folder and a result
# bundle of its own, so several runs can go on at once without sharing anything.
#
#   apple/Tools/sim-test.sh <label> <simulator UDID> [xcodebuild arguments...]
#
#   apple/Tools/sim-test.sh ride 9A8FD236-... -only-testing:WanderfillUITests/RideUITests
#
# Writes under $WF_OUT/<label>/ (default: ~/Library/Caches/wanderfill-sim):
#   derived/                 the build folder, kept between runs
#   <time>.xcresult          the result bundle of this run
#   <time>.log               xcodebuild's output
#   <time>-shots/            the screenshots the tests attached, with manifest.json
# Prints the tests that failed, the totals and those paths. Exits as xcodebuild did.
#
# It regenerates the project from project.yml first. It never signs for a device, never
# installs on a phone and never reads an account: the tests need no token and no network.
set -u
label=${1:?label}; udid=${2:?simulator UDID}; shift 2
app="$(cd "$(dirname "$0")/../App" && pwd)"
out="${WF_OUT:-$HOME/Library/Caches/wanderfill-sim}/$label"
stamp=$(date +%H%M%S)
mkdir -p "$out"
cd "$app" || exit 2
xcodegen generate --quiet || exit 2
xcodebuild test -project Wanderfill.xcodeproj -scheme Wanderfill \
  -destination "platform=iOS Simulator,id=$udid" \
  -derivedDataPath "$out/derived" -resultBundlePath "$out/$stamp.xcresult" \
  -parallel-testing-enabled NO "$@" > "$out/$stamp.log" 2>&1
status=$?
grep -E "error:|Test Case .* failed|\*\* (TEST|BUILD) |Executed [0-9]+ tests" "$out/$stamp.log" | sort -u | tail -40
if [ -d "$out/$stamp.xcresult" ]; then
  xcrun xcresulttool export attachments --path "$out/$stamp.xcresult" \
    --output-path "$out/$stamp-shots" > /dev/null 2>&1
fi
echo "log:     $out/$stamp.log"
echo "results: $out/$stamp.xcresult"
echo "shots:   $out/$stamp-shots"
exit $status
