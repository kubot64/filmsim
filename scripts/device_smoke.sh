#!/usr/bin/env bash
# Smoke test on the connected iPhone (`make device-test`, #123): FilmSimUITests opens Irocam, sets the
# exposure compensation to THIRDS/3 EV on the dial and takes one photo. This script then compares
# Shots.json from before and after: exactly one record must be added, with that compensation.
#
# Usage: scripts/device_smoke.sh            THIRDS defaults to 2 (+⅔ EV); -9 … 9
#        THIRDS=-1 scripts/device_smoke.sh
# TEAM and DEVICE come from the environment or .device.env (scripts/device_env.sh). The phone must be
# unlocked. The photo goes to the photo library like any other shot. The result bundle is kept in
# ios/build/DeviceSmoke/ (open it in Xcode to see where a failed run stopped).
set -euo pipefail

# shellcheck source=scripts/device_env.sh
. "$(dirname "$0")/device_env.sh"

thirds=${THIRDS:-2}
case "$thirds" in
    -[1-9] | [0-9]) ;;
    *) echo "THIRDS must be a whole number from -9 to 9, not $thirds" >&2 && exit 1 ;;
esac

# A locked phone does not fail the test: xcodebuild waits about 15 minutes for it, then reports
# "Lost pending connection to the test runner before launch".
if xcrun devicectl device info lockState --device "$DEVICE" 2>/dev/null | grep -q "passcodeRequired: true"; then
    echo "The iPhone is locked. Unlock it (and keep it awake until the test ends), then run again." >&2
    exit 1
fi

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

# Shots.json from the app's container on the phone, or an empty log when it has none yet.
pull_shots() {  # pull_shots <destination>
    if ! xcrun devicectl device copy from --device "$DEVICE" --domain-type appDataContainer \
        --domain-identifier "$BUNDLE" --source "Library/Application Support/Shots.json" \
        --destination "$1" >/dev/null 2>&1; then
        echo '{"shots": []}' >"$1"
    fi
}

pull_shots "$work/before.json"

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
    -resultBundlePath "$result" -quiet; then
    echo "The UI test failed. Details: open '$result'" >&2
    echo "  or: xcrun xcresulttool get test-results tests --path '$result'" >&2
    exit 1
fi

pull_shots "$work/after.json"

python3 -I - "$work/before.json" "$work/after.json" "$thirds" <<'EOF'
import json
import sys

before, after = (json.load(open(path))["shots"] for path in sys.argv[1:3])
thirds = int(sys.argv[3])
known = {shot["id"] for shot in before}
added = [shot for shot in after if shot["id"] not in known]
lost = known - {shot["id"] for shot in after}
problems = []
if lost:
    problems.append(f"{len(lost)} record(s) disappeared from Shots.json")
if len(added) != 1:
    problems.append(f"expected 1 new record, found {len(added)}")
else:
    shot = added[0]
    # Float on the phone (1/3 EV steps) written as a Double: 2/3 arrives as 0.6666666865…
    if abs(shot["exposureCompensation"] - thirds / 3) > 1e-6:
        problems.append(
            f"the record has exposureCompensation {shot['exposureCompensation']}, the screen showed {thirds}/3 EV"
        )
if problems:
    sys.exit("Shots.json check failed: " + "; ".join(problems))
shot = added[0]
print(
    f"OK: 1 shot added ({shot['date']}, {shot['recipeName']}, {shot['focalLength']}), "
    f"exposureCompensation {shot['exposureCompensation']:+.4f} EV = {thirds}/3 as set on the screen"
)
EOF
echo "Result bundle: $result"
