#!/usr/bin/env bash
# Build the Debug app, install it on the iPhone and launch it (`make device`).
#
# TEAM (Apple Developer Team ID) and DEVICE (the iPhone's UDID, from `xcrun devicectl list devices`)
# come from the environment or from .device.env at the repo root, which is not committed:
#     TEAM=XXXXXXXXXX
#     DEVICE=00008160-...
# CONSOLE=1 keeps the launch attached and prints the app's stdout (print debugging).
set -euo pipefail

root=$(cd "$(dirname "$0")/.." && pwd)
# The environment wins over .device.env.
env_team=${TEAM:-} env_device=${DEVICE:-}
# shellcheck source=/dev/null
[ -f "$root/.device.env" ] && . "$root/.device.env"
TEAM=${env_team:-${TEAM:-}} DEVICE=${env_device:-${DEVICE:-}}
: "${TEAM:?set TEAM (Apple Developer Team ID) in the environment or .device.env}"
: "${DEVICE:?set DEVICE (UDID from xcrun devicectl list devices) in the environment or .device.env}"
bundle=com.morikubo.FilmSim
if [ -z "${DEVELOPER_DIR:-}" ] && [ -d /Applications/Xcode.app ]; then
    export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
fi

# The state column reads "available (paired)" or "connected" when the Mac can reach it.
line=$(xcrun devicectl list devices 2>/dev/null | grep -F "$DEVICE" || true)
case "$line" in
    "" | *unavailable*)
        echo "The Mac cannot reach the iPhone ($DEVICE): ${line:-not listed}." >&2
        echo "On the iPhone: unlock it, answer 'Trust This Computer', and use a cable that carries data; then run again." >&2
        exit 1
        ;;
esac

# Outside the repo: `make lint` formats every .swift under ios/, generated ones included.
derived="$HOME/Library/Developer/Xcode/DerivedData/FilmSim-device"
cd "$root/ios"
xcodegen generate --quiet
xcodebuild -project FilmSim.xcodeproj -scheme FilmSim -destination 'generic/platform=iOS' -configuration Debug \
    DEVELOPMENT_TEAM="$TEAM" -allowProvisioningUpdates -derivedDataPath "$derived" build -quiet
xcrun devicectl device install app --device "$DEVICE" "$derived/Build/Products/Debug-iphoneos/FilmSim.app" >/dev/null
echo "Installed on $DEVICE."

if [ "${CONSOLE:-0}" = 1 ]; then
    exec xcrun devicectl device process launch --device "$DEVICE" --console --terminate-existing "$bundle"
fi
if out=$(xcrun devicectl device process launch --device "$DEVICE" --terminate-existing "$bundle" 2>&1); then
    echo "Launched."
else
    case "$out" in
        *Locked*) echo "Not launched: the iPhone is locked. Unlock it and tap Irocam." ;;
        *"explicitly trusted"*)
            echo "Not launched: the developer is not trusted yet. On the iPhone: Settings > General > VPN & Device Management, trust it, then tap Irocam."
            ;;
        *) echo "Not launched:" && echo "$out" | tail -5 && exit 1 ;;
    esac
fi
