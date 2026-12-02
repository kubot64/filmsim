#!/usr/bin/env bash
# Claude Code PreToolUse hook (Bash): stop a `git push` from a branch whose pull request is
# already merged or closed. The user merges fast; a commit pushed there joins no PR and is lost
# from review. Looks at the branch checked out in the project, so a push that names another
# branch is not checked. Missing tools (jq, git, gh) or no network let the push through.
set -uo pipefail

command -v jq >/dev/null || exit 0
cmd=$(jq -r '.tool_input.command // empty')
case "$cmd" in
    *"git push"* | *"git -C "*" push"*) ;;
    *) exit 0 ;;
esac
command -v gh >/dev/null || exit 0

root="${CLAUDE_PROJECT_DIR:-$(cd "$(dirname "$0")/.." && pwd)}"
cd "$root" || exit 0
branch=$(git branch --show-current 2>/dev/null)
[ -n "$branch" ] || exit 0

pr=$(gh pr view "$branch" --json number,state --jq '"\(.state) \(.number)"' 2>/dev/null) || exit 0
state=${pr%% *}
number=${pr##* }
case "$state" in
    MERGED | CLOSED)
        printf 'Push stopped: PR #%s for branch %s is %s. Start a new branch from an up-to-date main, move the new commits onto it, and open a new PR.\n' \
            "$number" "$branch" "$state" >&2
        exit 2
        ;;
esac
exit 0
