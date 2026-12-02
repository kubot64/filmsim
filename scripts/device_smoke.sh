#!/usr/bin/env bash
# Checks on the connected iPhone (`make device-test`, #123, #45). FilmSimUITests (DeviceSmokeTests)
# takes one photo with the front camera, one with the back camera after setting the exposure
# compensation to THIRDS/3 EV on the dial, and checks that tapping a dark spot brightens the preview
# with both cameras. This script then checks on the Mac what the two shots left behind:
#   - Shots.json gains exactly two records, the back camera's (the later) with that compensation
#   - each photo kept for the Mac is 3:2 and turned like the iPhone's own photo of the same shot
#
# Usage: scripts/device_smoke.sh                       THIRDS defaults to 2 (+⅔ EV); -9 … 9
#        THIRDS=-1 scripts/device_smoke.sh
#        ONLY=<test> scripts/device_smoke.sh          one test, e.g. testFrontCameraShot or
#                                                     OtherTests/testX; skips the Mac-side checks and
#                                                     exports what the test attached (XCTAttachment;
#                                                     only .keepAlways ones when it passes)
# TEAM and DEVICE come from the environment or .device.env (scripts/device_env.sh). The phone must be
# unlocked, upright and still, facing a scene with dark and bright parts. The photos go to the photo
# library like any other shot, each with the iPhone's own photo. The result bundle is kept in
# ios/build/DeviceSmoke/ (open it in Xcode to see where a failed run stopped).
set -euo pipefail

# shellcheck source=scripts/device_env.sh
. "$(dirname "$0")/device_env.sh"

thirds=${THIRDS:-2}
case "$thirds" in
    -[1-9] | [0-9]) ;;
    *) echo "THIRDS must be a whole number from -9 to 9, not $thirds" >&2 && exit 1 ;;
esac
only=${ONLY:-}
case "$only" in
    "") ;;
    */*) only="FilmSimUITests/$only" ;;
    *) only="FilmSimUITests/DeviceSmokeTests/$only" ;;
esac

# A locked phone does not fail the test: xcodebuild waits about 15 minutes for it, then reports
# "Lost pending connection to the test runner before launch".
if xcrun devicectl device info lockState --device "$DEVICE" 2>/dev/null | grep -q "passcodeRequired: true"; then
    echo "The iPhone is locked. Unlock it (and keep it awake until the test ends), then run again." >&2
    exit 1
fi

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
container=(--device "$DEVICE" --domain-type appDataContainer --domain-identifier "$BUNDLE")
captures="Library/Application Support/Captures"

# Shots.json from the app's container on the phone, or an empty log when it has none yet.
pull_shots() {  # pull_shots <destination>
    if ! xcrun devicectl device copy from "${container[@]}" --source "Library/Application Support/Shots.json" \
        --destination "$1" >/dev/null 2>&1; then
        echo '{"shots": []}' >"$1"
    fi
}

# Names of the files kept for the Mac, one per line; nothing when the folder does not exist yet.
list_captures() {  # list_captures <destination>
    if xcrun devicectl device info files "${container[@]}" --subdirectory "$captures" \
        --json-output "$work/files.json" -q >/dev/null 2>&1; then
        python3 -I -c 'import json, sys; [print(f["name"]) for f in json.load(open(sys.argv[1]))["result"]["files"]]' \
            "$work/files.json" | sort >"$1"
    else
        : >"$1"
    fi
}

if [ -z "$only" ]; then
    pull_shots "$work/before.json"
    list_captures "$work/before.txt"
fi

stamp=$(date +%Y%m%d-%H%M%S)
result="$ROOT/ios/build/DeviceSmoke/$stamp.xcresult"
mkdir -p "$(dirname "$result")"
# The same DerivedData as `make device`, so the two share one build and one signing setup.
derived="$HOME/Library/Developer/Xcode/DerivedData/FilmSim-device"
cd "$ROOT/ios"
xcodegen generate --quiet
# xcodebuild hands TEST_RUNNER_* variables to the test without the prefix.
if ! TEST_RUNNER_FILMSIM_EXPOSURE_THIRDS="$thirds" xcodebuild test -project FilmSim.xcodeproj \
    -scheme FilmSimUITests -destination "id=$DEVICE" -configuration Debug \
    DEVELOPMENT_TEAM="$TEAM" -allowProvisioningUpdates -derivedDataPath "$derived" \
    -resultBundlePath "$result" ${only:+-only-testing:"$only"} -quiet; then
    echo "The UI test failed. Details: open '$result'" >&2
    echo "  or: xcrun xcresulttool get test-results tests --path '$result'" >&2
    exit 1
fi

if [ -n "$only" ]; then
    attachments="$ROOT/ios/build/DeviceSmoke/$stamp-attachments"
    xcrun xcresulttool export attachments --path "$result" --output-path "$attachments" >/dev/null
    echo "OK: $only. Attachments (manifest.json names them): $attachments"
    echo "Result bundle: $result"
    exit 0
fi

pull_shots "$work/after.json"
list_captures "$work/after.txt"

# Each new photo ("FilmSim <time>.HEIC") with the iPhone's own photo of the same shot.
comm -13 "$work/before.txt" "$work/after.txt" | grep -E '^FilmSim [0-9-]+\.HEIC$' >"$work/new.txt" || true
sizes=""
while IFS= read -r name; do
    stem=${name%.HEIC}
    for file in "$name" "$stem iphone.HEIC"; do
        xcrun devicectl device copy from "${container[@]}" --source "$captures/$file" \
            --destination "$work/$file" >/dev/null
    done
    sizes+="$name $(swift "$ROOT/scripts/upright_size.swift" "$work/$name" "$work/$stem iphone.HEIC" | tr '\n' ' ')"$'\n'
done <"$work/new.txt"

python3 -I - "$work/before.json" "$work/after.json" "$thirds" "$sizes" <<'PY'
import json
import sys

before, after = (json.load(open(path))["shots"] for path in sys.argv[1:3])
thirds = int(sys.argv[3])
photos = [line.strip().rsplit(" ", 4) for line in sys.argv[4].splitlines() if line.strip()]
known = {shot["id"] for shot in before}
added = sorted((shot for shot in after if shot["id"] not in known), key=lambda shot: shot["date"])
lost = known - {shot["id"] for shot in after}
problems = []
if lost:
    problems.append(f"{len(lost)} record(s) disappeared from Shots.json")
if len(added) != 2:
    problems.append(f"expected 2 new records (front, then back), found {len(added)}")
else:
    back = added[1]
    # Float on the phone (1/3 EV steps) written as a Double: 2/3 arrives as 0.6666666865…
    if abs(back["exposureCompensation"] - thirds / 3) > 1e-6:
        problems.append(
            f"the back camera's record has exposureCompensation {back['exposureCompensation']}, "
            f"the screen showed {thirds}/3 EV"
        )
if len(photos) != 2:
    problems.append(f"expected 2 new photos kept for the Mac, found {len(photos)}")
for name, w, h, iphone_w, iphone_h in photos:
    w, h, iphone_w, iphone_h = map(int, (w, h, iphone_w, iphone_h))
    if abs(max(w, h) / min(w, h) - 1.5) > 0.01:
        problems.append(f"{name} is {w}x{h}, not 3:2")
    if (h > w) != (iphone_h > iphone_w):
        problems.append(f"{name} is {w}x{h} but the iPhone's photo is {iphone_w}x{iphone_h}: turned the other way")
if problems:
    sys.exit("Device check failed: " + "; ".join(problems))
print(
    f"OK: 2 shots added ({', '.join(shot['recipeName'] + ' ' + str(shot['focalLength']) + 'mm' for shot in added)}); "
    f"the back camera's has exposureCompensation {added[1]['exposureCompensation']:+.4f} EV = {thirds}/3 as set; "
    + "; ".join(f"{name} {w}x{h} turned like the iPhone's {iw}x{ih}" for name, w, h, iw, ih in photos)
)
PY
echo "Result bundle: $result"
