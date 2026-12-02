#!/usr/bin/env bash
# Claude Code PreToolUse hook (Bash): stop a `git push` to a branch whose pull request is
# already merged or closed. The user merges fast; a commit pushed there joins no PR and is lost
# from review.
#
# The command is split into words the way the shell would (quotes, escapes, heredocs,
# `$(...)`), so text inside a commit message or a PR body is never taken for a command.
# Which branch is checked: each refspec named on the push (the remote side of `src:dst`;
# `HEAD` and `@` mean the current branch). With no refspec, the remote branch the current branch
# pushes to, in the directory the push runs in: `git -C`, else the last `cd` / `pushd` before it
# (inside `( )` only until the `)`), else the hook input's `cwd`, else the project.
#
# When the branch cannot be told (options that push many refs or delete, an argument built from
# `$` or backticks, a directory that cannot be followed), or jq, git, gh or the network is
# missing, the push goes through.
set -uo pipefail
export LC_ALL=C # byte-wise string indexing; also makes the lexer fast

command -v jq >/dev/null || exit 0
input=$(cat)
SRC=$(jq -r '.tool_input.command // empty' <<<"$input")
case "$SRC" in
    *push*) ;;
    *) exit 0 ;;
esac
command -v git >/dev/null || exit 0
command -v gh >/dev/null || exit 0

OP=$'\002'  # prefix of an operator token: separators, `(`, `)`, and redirections (`<`, `>`, `<<`)
DYN=$'\001' # prefix of a word whose value depends on an expansion
TOKS=()
POS=0
DISCARD=0 # > 0 while reading inside `$(...)`, whose words are not part of this command

# --- lexer -------------------------------------------------------------------------------------
# Reads SRC from POS into TOKS. With `in_subst` = 1 it stops on the `)` closing a `$(`.
# The helpers below share this function's locals (bash scoping is dynamic).
lex() {
    local in_subst=$1 depth=0 closed=0 n=${#SRC}
    local c next word="" in_word=0 dyn=0 quoted=0 delim_mode=""
    local -a heredocs=() # delimiters waiting for the end of the line, prefixed with = or - (<<-)
    while ((POS < n)); do
        c=${SRC:POS:1}
        next=${SRC:POS+1:1}
        case "$c" in
            ' ' | $'\t') end_word ;;
            $'\n') end_word; emit_op ';'; skip_heredocs ;;
            '#') if ((in_word)); then add '#'; else skip_comment; fi ;;
            \\) POS=$((POS + 1)); [ "$next" = $'\n' ] || { add "$next"; quoted=1; } ;;
            \') single_quote ;;
            \") double_quote ;;
            \`) backtick ;;
            \$) dollar ;;
            \~)
                if ((in_word)); then add '~'; else
                    case "$next" in
                        / | '' | ' ' | $'\t' | $'\n' | ';' | '&' | '|' | ')') add "$HOME" ;;
                        *) add '~' ;;
                    esac
                fi
                ;;
            '&' | '|' | ';' | '<' | '>' | '(' | ')') operator ;;
            *) add "$c" ;;
        esac
        ((closed)) && break
        POS=$((POS + 1))
    done
    end_word
}

add() { word+=$1; in_word=1; }

end_word() {
    ((in_word)) || return 0
    if [ -n "$delim_mode" ]; then
        heredocs+=("$delim_mode$word")
        delim_mode=""
    fi
    if ((DISCARD == 0)); then
        if ((dyn)); then TOKS+=("$DYN$word"); else TOKS+=("$word"); fi
    fi
    word="" in_word=0 dyn=0 quoted=0
}

emit_op() {
    end_word
    ((DISCARD == 0)) && TOKS+=("$OP$1")
    return 0
}

skip_comment() { # POS at `#`; leave POS before the newline
    local rest=${SRC:POS} line
    line=${rest%%$'\n'*}
    POS=$((POS + ${#line} - 1))
}

skip_heredocs() { # POS at a newline; skip the bodies of the heredocs opened on this line
    local entry mode delim rest line cmp
    for entry in ${heredocs[@]+"${heredocs[@]}"}; do
        mode=${entry:0:1}
        delim=${entry:1}
        while ((POS + 1 < n)); do
            rest=${SRC:POS+1}
            line=${rest%%$'\n'*}
            POS=$((POS + 1 + ${#line}))
            cmp=$line
            [ "$mode" = - ] && cmp=${cmp#"${cmp%%[!$'\t']*}"}
            [ "$cmp" = "$delim" ] && break
        done
    done
    heredocs=()
}

single_quote() { # POS at the opening '
    local rest=${SRC:POS+1} part
    part=${rest%%\'*}
    add "$part"
    quoted=1
    POS=$((POS + 1 + ${#part}))
}

double_quote() { # POS at the opening "
    local ch nx
    quoted=1
    in_word=1
    POS=$((POS + 1))
    while ((POS < n)); do
        ch=${SRC:POS:1}
        case "$ch" in
            \") return 0 ;;
            \\)
                nx=${SRC:POS+1:1}
                case "$nx" in
                    \" | \\ | \$ | \`) add "$nx"; POS=$((POS + 1)) ;;
                    $'\n') POS=$((POS + 1)) ;;
                    *) add "\\" ;;
                esac
                ;;
            \$) dollar ;;
            \`) backtick ;;
            *) add "$ch" ;;
        esac
        POS=$((POS + 1))
    done
}

backtick() { # POS at the opening `
    local rest=${SRC:POS+1} part
    part=${rest%%\`*}
    dyn=1 in_word=1
    POS=$((POS + 1 + ${#part}))
}

dollar() { # POS at $
    local nx=${SRC:POS+1:1} rest part
    dyn=1
    case "$nx" in
        '(') POS=$((POS + 2)); skip_substitution ;;
        '{') rest=${SRC:POS+2}; part=${rest%%\}*}; POS=$((POS + 2 + ${#part})) ;;
        \') POS=$((POS + 1)); single_quote ;;
        *) add '$' ;;
    esac
    in_word=1
}

skip_substitution() { # POS just inside `$(` or `<(`; leave POS at the closing `)`
    DISCARD=$((DISCARD + 1))
    lex 1
    DISCARD=$((DISCARD - 1))
}

operator() { # POS at an operator character
    local next2=${SRC:POS+2:1}
    case "$c" in
        '&')
            if [ "$next" = '&' ]; then POS=$((POS + 1)); emit_op '&&'
            elif [ "$next" = '>' ]; then
                POS=$((POS + 1)); [ "$next2" = '>' ] && POS=$((POS + 1)); emit_op '>'
            else emit_op '&'; fi
            ;;
        '|')
            case "$next" in '|' | '&') POS=$((POS + 1)) ;; esac
            emit_op '|'
            ;;
        ';')
            case "$next" in ';' | '&') POS=$((POS + 1)) ;; esac
            emit_op ';'
            ;;
        '(') ((in_subst)) && depth=$((depth + 1)); emit_op '(' ;;
        ')')
            if ((in_subst && depth == 0)); then end_word; closed=1; return 0; fi
            ((in_subst)) && depth=$((depth - 1))
            emit_op ')'
            ;;
        '<' | '>')
            # A number right before the redirection names a file descriptor, not a word.
            if ((in_word && !quoted && !dyn)) && [[ "$word" =~ ^[0-9]+$ ]]; then
                word="" in_word=0
            fi
            if [ "$next" = '(' ]; then # process substitution: a word
                POS=$((POS + 2)); skip_substitution; dyn=1 in_word=1
            elif [ "$c$next" = '<<' ]; then
                if [ "$next2" = '<' ]; then POS=$((POS + 2)); emit_op '<'
                elif [ "$next2" = - ]; then POS=$((POS + 2)); emit_op '<<'; delim_mode=-
                else POS=$((POS + 1)); emit_op '<<'; delim_mode='='; fi
            else
                case "$next" in '>' | '&' | '|') POS=$((POS + 1)) ;; esac
                emit_op "$c"
            fi
            ;;
    esac
}

# --- commands ----------------------------------------------------------------------------------

# Absolute path of a directory word, relative to `from`; empty when it cannot be told.
dir_of() { # from word
    case "$2" in
        *"$DYN"* | '') return 0 ;;
        /*) printf '%s' "$2" ;;
        *) [ -n "$1" ] && printf '%s/%s' "$1" "$2" ;;
    esac
}

# The branch on the remote a refspec updates; nothing for deletes, tags, or other refs.
refspec_branch() { # refspec current-branch
    local spec=${1#+} src dst
    src=${spec%%:*}
    dst=${spec#*:}
    [ -n "$src" ] || return 0 # `:dst` deletes
    case "$dst" in HEAD | @) dst=$2 ;; esac
    case "$dst" in
        refs/heads/*) dst=${dst#refs/heads/} ;;
        refs/*) return 0 ;;
    esac
    printf '%s' "$dst"
}

# Print "dir<TAB>branch" for each branch `git push <args>` run in `dir` would update.
push_targets() { # dir push-args...
    local dir=$1
    shift
    [ -n "$dir" ] && [ -d "$dir" ] || return 0
    local -a positional=()
    while (($#)); do
        case "$1" in
            *"$DYN"*) return 0 ;;
            --all | --branches | --mirror | --tags | --delete | -d | --prune) return 0 ;;
            -o | --push-option | --repo) shift ;;
            -*) ;;
            *) positional+=("$1") ;;
        esac
        shift
    done
    local current spec branch remote tracking
    current=$(git -C "$dir" symbolic-ref --short -q HEAD) || return 0
    if ((${#positional[@]} <= 1)); then
        # `%(push)` is the remote-tracking ref `git push` would update, e.g. refs/remotes/origin/x.
        read -r remote tracking < <(git -C "$dir" for-each-ref \
            --format='%(push:remotename) %(push)' "refs/heads/$current" 2>/dev/null)
        branch=$current
        case "${tracking:-}" in
            "refs/remotes/${remote:-}/"?*) branch=${tracking#"refs/remotes/$remote/"} ;;
        esac
        printf '%s\t%s\n' "$dir" "$branch"
        return 0
    fi
    for spec in "${positional[@]:1}"; do
        branch=$(refspec_branch "$spec" "$current")
        [ -n "$branch" ] && printf '%s\t%s\n' "$dir" "$branch"
    done
}

# Follow one simple command: `cd` / `pushd` move DIR; `git ... push` adds to TARGETS.
run_command() { # words...
    while (($#)); do # drop what may stand before the command name
        case "$1" in
            [A-Za-z_]*=* | '{' | '}' | '!' | then | do | else | elif | if | while | until | time | command | exec | nohup | env) shift ;;
            *) break ;;
        esac
    done
    (($#)) || return 0
    local name=$1 arg=""
    shift
    case "$name" in
        cd | pushd)
            while (($#)); do case "$1" in -[LPe@]) shift ;; *) arg=$1; break ;; esac; done
            case "$arg" in
                '') [ "$name" = cd ] && DIR=$HOME || DIR="" ;;
                -* | +*) DIR="" ;;
                *) DIR=$(dir_of "$DIR" "$arg") ;;
            esac
            ;;
        popd) DIR="" ;;
        git | */git)
            local dir=$DIR
            while (($#)); do
                case "$1" in
                    -C) dir=$(dir_of "$dir" "${2:-}"); shift ;;
                    -C*) dir=$(dir_of "$dir" "${1#-C}") ;;
                    -c) shift ;;
                    --git-dir* | --work-tree*) return 0 ;;
                    -*) ;;
                    push) shift; TARGETS+=$(push_targets "$dir" "$@")$'\n'; return 0 ;;
                    *) return 0 ;;
                esac
                shift
            done
            ;;
    esac
}

base=$(jq -r '.cwd // empty' <<<"$input")
[ -n "$base" ] || base="${CLAUDE_PROJECT_DIR:-$(cd "$(dirname "$0")/.." && pwd)}"

lex 0
TOKS+=("$OP;")

DIR=$base
TARGETS=""
dir_stack=()
words=()
skip_next=0
for tok in "${TOKS[@]}"; do
    case "$tok" in
        "$OP"*)
            case "${tok#"$OP"}" in
                '<' | '>' | '<<') skip_next=1; continue ;; # the next word is the redirection target
            esac
            run_command ${words[@]+"${words[@]}"}
            words=()
            case "${tok#"$OP"}" in
                '(') dir_stack+=("$DIR") ;;
                ')')
                    if ((${#dir_stack[@]})); then
                        DIR=${dir_stack[${#dir_stack[@]} - 1]}
                        unset "dir_stack[${#dir_stack[@]}-1]"
                    fi
                    ;;
            esac
            ;;
        *)
            if ((skip_next)); then skip_next=0; else words+=("$tok"); fi
            ;;
    esac
done

status=0
while IFS=$'\t' read -r dir branch; do
    [ -n "$branch" ] || continue
    [[ "$branch" =~ ^[0-9]+$ ]] && continue # gh would read it as a PR number
    pr=$(cd "$dir" 2>/dev/null && gh pr view "$branch" --json number,state --jq '"\(.state) \(.number)"' 2>/dev/null) || continue
    state=${pr%% *}
    number=${pr##* }
    case "$state" in
        MERGED | CLOSED)
            printf 'Push stopped: PR #%s for branch %s is %s. Start a new branch from an up-to-date main, move the new commits onto it, and open a new PR.\n' \
                "$number" "$branch" "$state" >&2
            status=2
            ;;
    esac
done <<<"$TARGETS"
exit $status
