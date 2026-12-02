#!/usr/bin/env bash
# Claude Code PreToolUse hook (Bash): stop a `git push` to a branch whose pull request is
# already merged or closed. The user merges fast; a commit pushed there joins no PR and is lost
# from review.
#
# Which branch is checked: each refspec named on the push (the remote side of `src:dst`, else
# `src`; `HEAD` means the current branch). With no refspec, the branch checked out in the
# directory the push runs in: `git -C <dir>` if given, else the last `cd <dir>` before it in the
# command, else the hook input's `cwd`, else the project. So a push from a worktree is judged by
# the worktree's branch, not by what the main checkout has checked out.
#
# When the branch cannot be told (`--all`, `--tags`, a deleted ref, a detached HEAD, a quoted
# argument with spaces), or jq, git, gh or the network is missing, the push goes through.
set -uo pipefail

command -v jq >/dev/null || exit 0
input=$(cat)
cmd=$(jq -r '.tool_input.command // empty' <<<"$input")
case "$cmd" in
    *"git push"* | *"git -C "*" push"*) ;;
    *) exit 0 ;;
esac
command -v gh >/dev/null || exit 0

base=$(jq -r '.cwd // empty' <<<"$input")
[ -n "$base" ] || base="${CLAUDE_PROJECT_DIR:-$(cd "$(dirname "$0")/.." && pwd)}"

# Resolve a path word from the command against a directory.
resolve() { # dir word
    local w=${2%\"}
    w=${w#\"}
    w=${w%\'}
    w=${w#\'}
    case "$w" in
        \~) w=$HOME ;;
        \~/*) w="$HOME/${w#\~/}" ;;
    esac
    case "$w" in
        /*) printf '%s' "$w" ;;
        *) printf '%s/%s' "$1" "$w" ;;
    esac
}

# Print "dir<TAB>branch" for each branch one push segment would update.
push_targets() { # dir words...
    local dir=$1
    shift
    local -a w=("$@")
    local i=0 n=${#w[@]}
    while ((i < n)) && [ "${w[$i]}" != git ]; do i=$((i + 1)); done
    i=$((i + 1))
    while ((i < n)) && [ "${w[$i]}" != push ]; do
        case "${w[$i]}" in
            -C) i=$((i + 1)); dir=$(resolve "$dir" "${w[$i]:-}") ;;
            -c) i=$((i + 1)) ;;
            --git-dir | --work-tree) return 0 ;; # rare; let it through
        esac
        i=$((i + 1))
    done
    ((i < n)) || return 0
    i=$((i + 1))

    local -a pos=()
    while ((i < n)); do
        case "${w[$i]}" in
            --all | --branches | --mirror | --tags | --delete | -d) return 0 ;;
            -o | --push-option | --repo | --receive-pack | --exec) i=$((i + 1)) ;;
            -*) ;;
            *) pos+=("${w[$i]}") ;;
        esac
        i=$((i + 1))
    done

    local current
    current=$(git -C "$dir" branch --show-current 2>/dev/null)
    if [ ${#pos[@]} -le 1 ]; then
        [ -n "$current" ] && printf '%s\t%s\n' "$dir" "$current"
        return 0
    fi
    local spec src dst
    for spec in "${pos[@]:1}"; do
        spec=${spec#+}
        src=${spec%%:*}
        dst=${spec#*:}
        [ "$spec" = "$src" ] && dst=$src
        [ -n "$src" ] || continue # `:dst` deletes
        [ "$dst" = HEAD ] && dst=$current
        dst=${dst#refs/heads/}
        [ -n "$dst" ] && printf '%s\t%s\n' "$dir" "$dst"
    done
}

dir=$base
targets=""
segments=${cmd//&&/$'\n'}
segments=${segments//||/$'\n'}
segments=${segments//;/$'\n'}
segments=${segments//|/$'\n'}
while IFS= read -r seg; do
    read -ra words <<<"$seg"
    [ ${#words[@]} -gt 0 ] || continue
    if [ "${words[0]}" = cd ] && [ ${#words[@]} -ge 2 ]; then
        dir=$(resolve "$dir" "${words[1]}")
        continue
    fi
    case "$seg" in
        *git*push*) targets+=$(push_targets "$dir" "${words[@]}")$'\n' ;;
    esac
done <<<"$segments"

status=0
while IFS=$'\t' read -r tdir branch; do
    [ -n "$branch" ] || continue
    pr=$(cd "$tdir" 2>/dev/null && gh pr view "$branch" --json number,state --jq '"\(.state) \(.number)"' 2>/dev/null) || continue
    state=${pr%% *}
    number=${pr##* }
    case "$state" in
        MERGED | CLOSED)
            printf 'Push stopped: PR #%s for branch %s is %s. Start a new branch from an up-to-date main, move the new commits onto it, and open a new PR.\n' \
                "$number" "$branch" "$state" >&2
            status=2
            ;;
    esac
done <<<"$targets"
exit $status
