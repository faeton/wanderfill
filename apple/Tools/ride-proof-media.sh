#!/bin/bash
# Adds two made-up pictures to one simulator's photo library, for RideProofUITests'
# real-picker test:
#
#   apple/Tools/ride-proof-media.sh <simulator UDID>
#
# The newest, taken now, carries a location 33 m from the test stop (-27.1, -109.4) and a
# zone; the other, a minute older, has neither. Both are made from the app icon, so they
# hold nothing of anyone's. Run it before each run of that test: the picker lists the most
# recent first, and the test attaches the first two. Needs exiftool and a booted simulator.
# It never touches a device.
set -eu
udid=${1:?simulator UDID}
here="$(cd "$(dirname "$0")" && pwd)"
icon="$here/../App/Wanderfill/Assets.xcassets/AppIcon.appiconset/AppIcon.png"
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
now=$(date +%s)
stamp() { date -r "$1" +"%Y:%m:%d %H:%M:%S"; }
sips -Z 600 -s format jpeg "$icon" --out "$work/near.jpg" > /dev/null
sips -Z 600 -r 90 -s format jpeg "$icon" --out "$work/none.jpg" > /dev/null
exiftool -q -overwrite_original -all= \
  "-DateTimeOriginal=$(stamp "$((now - 60))")" "$work/none.jpg"
exiftool -q -overwrite_original -all= \
  "-DateTimeOriginal=$(stamp "$now")" "-OffsetTimeOriginal=-05:00" \
  -GPSLatitude=27.1003 -GPSLatitudeRef=S -GPSLongitude=109.4 -GPSLongitudeRef=W "$work/near.jpg"
xcrun simctl addmedia "$udid" "$work/none.jpg"
xcrun simctl addmedia "$udid" "$work/near.jpg"
echo "added two pictures to $udid"
