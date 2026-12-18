# shellcheck shell=bash
# Sourced by the scripts that use the connected iPhone (install_device.sh, device_smoke.sh).
#
# Sets ROOT, TEAM, DEVICE, BUNDLE and DEVELOPER_DIR, and exits when the Mac cannot reach the phone.
# TEAM (Apple Developer Team ID) and DEVICE (the iPhone's UDID, from `xcrun devicectl list devices`)
# come from the environment or from .device.env at the repo root, which is not committed:
#     TEAM=XXXXXXXXXX
#     DEVICE=00008160-...

ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
# The environment wins over .device.env.
env_team=${TEAM:-} env_device=${DEVICE:-}
# shellcheck source=/dev/null
[ -f "$ROOT/.device.env" ] && . "$ROOT/.device.env"
TEAM=${env_team:-${TEAM:-}} DEVICE=${env_device:-${DEVICE:-}}
: "${TEAM:?set TEAM (Apple Developer Team ID) in the environment or .device.env}"
: "${DEVICE:?set DEVICE (UDID from xcrun devicectl list devices) in the environment or .device.env}"
# shellcheck disable=SC2034 # used by the scripts that source this file
BUNDLE=com.morikubo.FilmSim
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
