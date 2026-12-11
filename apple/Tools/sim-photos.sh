#!/bin/bash
# Adds the made-up photos of `sim-photos.swift` to one simulator, each within seconds of the
# time it is stamped with, so the photo-layer UI test (PhotoLayerUITests) has four photos
# "added when taken" and three that are not:
#
#   apple/Tools/sim-photos.sh <simulator UDID>
#
# Run it once per simulator before `sim-test.sh`, with the simulator booted and settled
# (just after a boot, the first import can take minutes and the photos are then "late").
# Each run adds seven more. It never touches a phone, and it gives the app no permission:
# the test answers the system's question.
set -eu
udid=${1:?simulator UDID}
dir="$(mktemp -d "${TMPDIR:-/tmp}/wf-sim-photos.XXXXXX")"
here="$(cd "$(dirname "$0")" && pwd)"
swiftc -O -o "$dir/make" "$here/sim-photos.swift"
for name in IMG_0101.JPG IMG_0102.JPG IMG_0103.JPG glasses-0104.jpg IMG_0105.JPG \
            download-0106.jpg IMG_0107.JPG; do
  "$dir/make" "$dir/out" "$name" > /dev/null
  xcrun simctl addmedia "$udid" "$dir/out/$name"
done
echo "added 7 photos to $udid"
rm -r "$dir"
