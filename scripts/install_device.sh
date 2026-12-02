#!/usr/bin/env bash
# Build the Debug app, install it on the iPhone and launch it (`make device`).
#
# TEAM and DEVICE come from the environment or .device.env (scripts/device_env.sh).
# CONSOLE=1 keeps the launch attached and prints the app's stdout (print debugging).
set -euo pipefail

# shellcheck source=scripts/device_env.sh
. "$(dirname "$0")/device_env.sh"

# Outside the repo: `make lint` formats every .swift under ios/, generated ones included.
derived="$HOME/Library/Developer/Xcode/DerivedData/FilmSim-device"
cd "$ROOT/ios"
xcodegen generate --quiet
xcodebuild -project FilmSim.xcodeproj -scheme FilmSim -destination 'generic/platform=iOS' -configuration Debug \
    DEVELOPMENT_TEAM="$TEAM" -allowProvisioningUpdates -derivedDataPath "$derived" build -quiet
xcrun devicectl device install app --device "$DEVICE" "$derived/Build/Products/Debug-iphoneos/FilmSim.app" >/dev/null
echo "Installed on $DEVICE."

if [ "${CONSOLE:-0}" = 1 ]; then
    exec xcrun devicectl device process launch --device "$DEVICE" --console --terminate-existing "$BUNDLE"
fi
if out=$(xcrun devicectl device process launch --device "$DEVICE" --terminate-existing "$BUNDLE" 2>&1); then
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
