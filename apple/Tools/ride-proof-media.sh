#!/bin/bash
# Adds two made-up pictures to one simulator's photo library, for RideProofUITests'
# real-picker test:
#
#   apple/Tools/ride-proof-media.sh <simulator UDID>
#
# The newer carries a location 33 m from the test stop (-27.1, -109.4) and a zone; the
# other, a minute older, has neither. Both are made from the app icon, so they hold nothing
# of anyone's. They are stamped a year from now: the picker sorts by the time taken, most
# recent first, and labels its cells with that time (with the year only when it is not this
# one), so these two are the first, ahead of anything else in the library (the photos of
# `sim-photos.sh` are taken now, one of them read hours ahead), and the test picks them by
# the year in their labels. Run it before each run of that test. Needs exiftool and a
# booted simulator. It never touches a device.
set -eu
udid=${1:?simulator UDID}
here="$(cd "$(dirname "$0")" && pwd)"
icon="$here/../App/Wanderfill/Assets.xcassets/AppIcon.appiconset/AppIcon.png"
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
now=$(date -v+1y +%s)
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
