#!/usr/bin/env bash
# Copy the files the Debug app kept for the Mac (Settings → 開発用 → Mac に取り出せるよう端末にも残す)
# from the iPhone into research/samples/<folder>, over the cable.
#
# DEVICE (the iPhone's UDID) comes from the environment or .device.env, as for `make device`.
# The folder defaults to iphone-<today>; files already there with the same name are replaced.
# In a git worktree the folder goes into the main checkout's research/samples, which outlives it.
# --clear empties the app's folder afterwards, once the copy has succeeded.
#
# Usage: scripts/pull_captures.sh [--clear] [folder]
set -euo pipefail

clear=false
folder="iphone-$(date +%F)"
for arg in "$@"; do
    case "$arg" in
        --clear) clear=true ;;
        -*) echo "usage: scripts/pull_captures.sh [--clear] [folder]" >&2; exit 2 ;;
        *) folder="$arg" ;;
    esac
done

root=$(cd "$(dirname "$0")/.." && pwd)
main=$(dirname "$(cd "$root" && cd "$(git rev-parse --git-common-dir)" && pwd)")
env_device=${DEVICE:-}
# shellcheck source=/dev/null
[ -f "$root/.device.env" ] && . "$root/.device.env"
DEVICE=${env_device:-${DEVICE:-}}
: "${DEVICE:?set DEVICE (UDID from xcrun devicectl list devices) in the environment or .device.env}"
if [ -z "${DEVELOPER_DIR:-}" ] && [ -d /Applications/Xcode.app ]; then
    export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
fi

source_dir="Library/Application Support/Captures"
dest="$main/research/samples/$folder"
container=(--device "$DEVICE" --domain-type appDataContainer --domain-identifier com.morikubo.FilmSim)

if ! out=$(xcrun devicectl device copy from "${container[@]}" --source "$source_dir" --destination "$dest" 2>&1); then
    case "$out" in
        *"file node"*) echo "Nothing kept on the iPhone yet: turn on 開発用 → Mac に取り出せるよう端末にも残す and take a shot." >&2 ;;
        *) echo "$out" | tail -5 >&2 ;;
    esac
    exit 1
fi
rm -f "$dest/.cleared"
count=$(find "$dest" -maxdepth 1 -type f ! -name '.*' | wc -l | tr -d ' ')
echo "Copied to $dest ($count files there now)."

if $clear; then
    # devicectl deletes nothing on its own; replacing the folder with one that holds only a hidden
    # placeholder empties it (an empty folder makes devicectl fail after deleting).
    tmp=$(mktemp -d)
    trap 'rm -rf "$tmp"' EXIT
    : > "$tmp/.cleared"
    xcrun devicectl device copy to "${container[@]}" --source "$tmp" --destination "$source_dir" \
        --remove-existing-content true >/dev/null
    echo "Emptied the app's folder on the iPhone."
fi
