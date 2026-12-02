#!/usr/bin/env bash
# Give a linked git worktree the untracked files its main checkout has, so a session working in
# its own worktree can run the measurements, `make device` and the tests like the main checkout.
#
# Run by the SessionStart hook before scripts/fetch_luts.sh; does nothing in the main checkout.
# Links what is large or personal (samples, .device.env, local Claude settings) and copies the
# official LUTs (Xcode bundles them, and a copy keeps the build independent of the main checkout).
# Never overwrites a file the worktree already has.
#
# Usage: scripts/worktree_setup.sh
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"
git_dir="$(cd "$(git rev-parse --git-dir)" && pwd)"
common_dir="$(cd "$(git rev-parse --git-common-dir)" && pwd)"
[[ "$git_dir" != "$common_dir" ]] || exit 0
MAIN="$(dirname "$common_dir")"

linked=0
copied=0

link() {  # link <path relative to the checkout>
  local rel="$1"
  [[ -e "$MAIN/$rel" && ! -e "$rel" && ! -L "$rel" ]] || return 0
  mkdir -p "$(dirname "$rel")"
  ln -s "$MAIN/$rel" "$rel"
  linked=$((linked + 1))
}

copy() {  # copy <path relative to the checkout>
  local rel="$1"
  [[ -f "$MAIN/$rel" && ! -e "$rel" ]] || return 0
  mkdir -p "$(dirname "$rel")"
  cp "$MAIN/$rel" "$rel"
  copied=$((copied + 1))
}

link .device.env
link .claude/settings.local.json

# Each sample on its own: research/samples/README.md is tracked and stays the worktree's.
shopt -s nullglob dotglob
for entry in "$MAIN"/research/samples/*; do
  name="$(basename "$entry")"
  [[ "$name" == "README.md" ]] || link "research/samples/$name"
done

for lut in "$MAIN"/research/luts/official/*.cube "$MAIN"/ios/FilmSim/LUTs/FLog2_to_*.cube; do
  copy "${lut#"$MAIN"/}"
done

echo "worktree_setup: linked $linked, copied $copied from $MAIN"
