#!/usr/bin/env bash
# set-isolation.sh
# Records the work-isolation decision for a session so
# require-isolation-decision.sh stops gating source edits and
# guard-worktree-context.sh knows which tree the session works in.
#
# Usage:
#   "${CLAUDE_PLUGIN_ROOT}"/lib/set-isolation.sh <session_id> <develop|worktree> [note] [--worktree-path <abs>] [--prompt <prompt_id>]
#   "${CLAUDE_PLUGIN_ROOT}"/lib/set-isolation.sh --this-session <develop|worktree> [note] [--worktree-path <abs>] [--prompt <prompt_id>] [--this-branch]
#   "${CLAUDE_PLUGIN_ROOT}"/lib/set-isolation.sh --reset <session_id>
#   "${CLAUDE_PLUGIN_ROOT}"/lib/set-isolation.sh --show
#
# --worktree-path lets guard-worktree-context.sh name the right tree in its
# block message. It can be supplied later than the decision itself (the
# worktree usually does not exist yet at decision time) by re-running the same
# command with the path appended.
#
# --prompt limits a develop decision to one user prompt: the agent records it
# for a small change without asking (#847). The hooks ignore it for any other
# prompt, and any later decision replaces it without a --reset.
#
# Record: an `isolation` event in the session-state file,
# .claude/state/sessions/<session_id>.tsv (gitignored), through
# lib/session-event.sh. The session's last one decides; --reset appends one
# with an empty mode.

set -euo pipefail

# shellcheck source=lib/hook-core.sh
. "$(dirname "${BASH_SOURCE[0]}")/hook-core.sh"
# shellcheck source=lib/session-event.sh
. "$HOOK_LIB/session-event.sh"

# The checkout of the cwd, else of the project this lib is installed in.
if ! REPO_ROOT=$(hook_repo_root "") || ! checkout_facts "$REPO_ROOT"; then
  echo "set-isolation: not inside a git repository" >&2
  exit 1
fi

# The state file lives in the MAIN checkout (session_home): the hooks read it
# there, and a linked worktree may be gone by the time the decision would
# matter. A repository whose main checkout git cannot name (a bare clone
# with worktrees, --separate-git-dir) files under its common dir instead
# (session_dir), shared by all its worktrees.
REPO_ROOT=$(session_home "$REPO_ROOT")

# refuse_without_jq <session id> -> exits 1 when the session has a .jsonl
# file and jq is missing (session_needs_jq): only jq reads that file, and a
# decision written beside it could contradict the one it records.
refuse_without_jq() {
  session_needs_jq "$REPO_ROOT" "$1" || return 0
  echo "set-isolation: session ${1:0:8} keeps its decisions in the older .jsonl format, which only jq reads. Install jq and run this again; nothing was recorded." >&2
  exit 1
}

if [ "${1:-}" = "--show" ]; then
  FOUND=0
  NOW=$(date +%s)
  while IFS= read -r ID; do
    # A reset decides nothing (session_isolation); age alone ends no
    # decision (#416), nor does a worktree that is gone (#622).
    session_isolation "$REPO_ROOT" "$ID"
    [ -n "$ISO_MODE" ] || continue
    LAST=$(session_isolation_last "$REPO_ROOT" "$ID")
    IFS=$'\037' read -r MODE WT_PATH AT PROMPT BRANCH NOTE <<< "$LAST"
    case "$AT" in ''|*[!0-9]*) AT=0 ;; esac
    FOUND=1
    [ -z "$PROMPT" ] || NOTE="$NOTE (one prompt only)"
    [ -z "$BRANCH" ] || NOTE="$NOTE (branch $BRANCH only)"
    printf '%s  mode=%-8s age=%dmin  %s%s\n' \
      "${ID:0:8}" "$MODE" "$(( (NOW - AT) / 60 ))" "$NOTE" \
      "$([ -n "$WT_PATH" ] && printf ' [%s%s]' "$WT_PATH" "${ISO_GONE_PATH:+ (gone)}")"
  done < <(session_ids "$REPO_ROOT")

  if [ "$FOUND" -eq 0 ]; then
    echo "(no isolation decisions recorded)"
  fi
  exit 0
fi

if [ "${1:-}" = "--reset" ]; then
  SESSION_ID="${2:-}"
  if [ -z "$SESSION_ID" ]; then
    echo "set-isolation: --reset needs a session id" >&2
    exit 1
  fi

  if ! session_file "$REPO_ROOT" "$SESSION_ID" >/dev/null; then
    echo "set-isolation: bad session id '$SESSION_ID'" >&2
    exit 1
  fi
  refuse_without_jq "$SESSION_ID"
  session_isolation "$REPO_ROOT" "$SESSION_ID"
  if [ -n "$ISO_MODE" ]; then
    session_append "$REPO_ROOT" "$SESSION_ID" isolation mode= path=
  fi
  echo "isolation decision cleared for ${SESSION_ID:0:8} — the next source edit will re-ask"
  exit 0
fi

SESSION_ID="${1:-}"
# --this-session: the block message prints it for a small change (#987), and a
# skill that asked the question itself (#825) has no block
# message to take the id from. Claude Code gives the Bash tool the session_id
# the hooks receive as CLAUDE_CODE_SESSION_ID (2.1.132), subagents included,
# so the id is read here and never typed.
if [ "$SESSION_ID" = "--this-session" ]; then
  SESSION_ID="${CLAUDE_CODE_SESSION_ID:-}"
  if [ -z "$SESSION_ID" ]; then
    echo "set-isolation: --this-session needs CLAUDE_CODE_SESSION_ID, which Claude Code sets for the Bash tool; nothing was recorded" >&2
    exit 1
  fi
fi
MODE="${2:-}"
shift 2 2>/dev/null || true

NOTE=""
WORKTREE_PATH=""
PROMPT=""
BRANCH=""

while [ "$#" -gt 0 ]; do
  case "$1" in
    --worktree-path)
      WORKTREE_PATH="${2:-}"
      shift 2
      ;;
    --this-branch)
      BRANCH=$(git -C "$REPO_ROOT" symbolic-ref -q --short HEAD 2>/dev/null) || BRANCH=""
      if [ -z "$BRANCH" ] || [ "$MODE" != develop ]; then
        echo "set-isolation: --this-branch needs the mode develop and a branch checked out in the main checkout" >&2
        exit 1
      fi
      shift
      ;;
    --prompt)
      PROMPT="${2:-}"
      if [ -z "$PROMPT" ] || [ "$MODE" != develop ]; then
        echo "set-isolation: --prompt needs a prompt id and the mode develop" >&2
        exit 1
      fi
      shift 2
      ;;
    *)
      NOTE="$1"
      shift
      ;;
  esac
done

if [ -z "$SESSION_ID" ] || [ -z "$MODE" ]; then
  echo "usage: set-isolation.sh <session_id> <develop|worktree> [note] [--worktree-path <abs>] [--prompt <prompt_id>] [--this-branch]" >&2
  exit 1
fi

if [ "$MODE" != "develop" ] && [ "$MODE" != "worktree" ]; then
  echo "set-isolation: mode must be 'develop' or 'worktree' (got '$MODE')" >&2
  exit 1
fi

if ! session_file "$REPO_ROOT" "$SESSION_ID" >/dev/null; then
  echo "set-isolation: bad session id '$SESSION_ID'" >&2
  exit 1
fi
refuse_without_jq "$SESSION_ID"

# A recorded worktree that does not exist counts as gone (session_isolation),
# so a path recorded before the worktree is made would be gone at once.
if [ "$MODE" = worktree ] && [ -n "$WORKTREE_PATH" ] && [ ! -d "$WORKTREE_PATH" ]; then
  echo "set-isolation: worktree path $WORKTREE_PATH does not exist; create the worktree first, then pass --worktree-path" >&2
  exit 1
fi

# A live decision for this id is a decision already made — usually by another
# session whose id was guessed from .claude/state/sessions/ (issue #146). The
# model never sees its own session id; the only reliable sources are the block
# message of require-isolation-decision.sh and --this-session. So a re-run may add a worktree path
# to the same answer, but never flip the mode or repoint the path: that takes
# an explicit --reset first. A worktree that is gone leaves no path to repoint
# (session_isolation), so the session's next worktree is recorded (#622).
# A decision for one prompt is the agent's own, not an answer: it never stands
# in the way of the next one. Nor may it replace an answer. A decision for one
# branch (--this-branch, #825) ends when the main checkout leaves that branch:
# then any answer replaces it, and it never narrows an answer for the session.
session_isolation "$REPO_ROOT" "$SESSION_ID"
isolation_for_branch "$REPO_ROOT"
if [ -n "$ISO_MODE" ] && [ -z "$ISO_PROMPT" ]; then
  if { [ -n "$PROMPT" ] || [ -n "$BRANCH" ]; } && [ "$MODE" = "$ISO_MODE" ] && [ -z "$ISO_BRANCH" ]; then
    echo "isolation: $ISO_MODE is already recorded for the session."
    exit 0
  fi
  OLD_MODE="$ISO_MODE"
  OLD_PATH="$ISO_PATH"
  if [ "$OLD_MODE" != "$MODE" ] \
      || { [ -n "$OLD_PATH" ] && [ -n "$WORKTREE_PATH" ] && [ "$OLD_PATH" != "$WORKTREE_PATH" ]; }; then
    {
      echo "set-isolation: a decision is already recorded for ${SESSION_ID:0:8} (mode=${OLD_MODE:-?}${OLD_PATH:+, worktree $OLD_PATH}); refusing to overwrite it."
      echo "  Use the session id from the isolation hook's block message, never one read from .claude/state/sessions/."
      echo "  If this really is your own session and the user changed the answer, run --reset $SESSION_ID first."
    } >&2
    exit 1
  fi
  [ -n "$WORKTREE_PATH" ] || WORKTREE_PATH="$OLD_PATH"
fi

session_append "$REPO_ROOT" "$SESSION_ID" isolation "mode=$MODE" "path=$WORKTREE_PATH" "note=$NOTE" ${PROMPT:+"prompt=$PROMPT"} ${BRANCH:+"branch=$BRANCH"}

if [ -n "$BRANCH" ]; then
  echo "isolation: $BRANCH in the main checkout — edits land here and are committed on $BRANCH; the hooks ask again once the main checkout is on another branch."
elif [ "$MODE" = "develop" ]; then
  echo "isolation: develop — edits land in the main checkout. Do NOT commit unless asked; end-of-work promotion moves an uncommitted diff."
else
  echo "isolation: worktree — create it now and do every edit inside it. Editing the main checkout stays blocked."
fi
