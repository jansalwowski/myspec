#!/usr/bin/env bash
# git-state.sh
# Prints the git signals skills/_shared/git-helpers.md lists, in one call
# (#488): feature-spec, feature-plan and feature-implement each ran the same
# four to seven git commands one turn at a time.
#
# Usage:
#   "${CLAUDE_PLUGIN_ROOT}"/lib/git-state.sh [<feature-name>]
#
# Output, one "key: value" line each:
#   default: <branch>            the default branch, from the cascade
#                                origin/HEAD, then main, then master;
#                                `unknown` when none resolves (ask the user)
#   head: <branch>               the current branch (`HEAD` when detached)
#   checkout: main | linked | submodule
#                                main is the one the worktree guard blocks
#                                branch switches in (#706)
#   isolation: develop | branch | worktree | none
#                                the session's isolation answer; only in a
#                                myspec project's main checkout, with
#                                CLAUDE_CODE_SESSION_ID set (#825)
#   tree: clean | dirty          then, when dirty, each `git status
#                                --porcelain` line indented by two spaces
# With <feature-name> also:
#   worktree: <path> | none      a worktree whose path ends in feat-<name>,
#                                else the one with feat/<name> checked out
#   branch: exists | absent      whether feat/<name> exists locally
#
# Exit 1 outside a git checkout or on a bad name; nothing is printed then.

set -euo pipefail

die() { echo "git-state: $*" >&2; exit 1; }

[ $# -le 1 ] || die "usage: git-state.sh [<feature-name>]"
NAME="${1:-}"
if [ -n "$NAME" ] && ! [[ "$NAME" =~ ^[A-Za-z0-9][A-Za-z0-9._-]*$ ]]; then
  die "invalid feature name: '$NAME'"
fi
git rev-parse --git-dir >/dev/null 2>&1 || die "not inside a git checkout"

default=$(git symbolic-ref --short -q refs/remotes/origin/HEAD 2>/dev/null | sed 's@^origin/@@') || default=""
if [ -z "$default" ]; then
  if git rev-parse --verify -q main >/dev/null; then default=main
  elif git rev-parse --verify -q master >/dev/null; then default=master
  else default=unknown
  fi
fi
printf 'default: %s\n' "$default"
# symbolic-ref, not rev-parse --abbrev-ref: on an unborn branch that prints
# `HEAD` and exits 128, so a fallback would add a second line.
printf 'head: %s\n' "$(git symbolic-ref -q --short HEAD 2>/dev/null || echo HEAD)"

# The guard blocks `git switch`/`checkout -b` only in the main checkout (#706),
# so a skill offers "New branch" only elsewhere. checkout_facts is the guard's
# own test, so the two agree (an unabsorbed submodule counts as main there).
# shellcheck source=lib/hook-core.sh
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/hook-core.sh"
checkout=main
if checkout_facts "$PWD"; then
  if [ "$CF_LINKED" = 1 ]; then checkout=linked
  elif [ "$CF_SUBMODULE" = 1 ]; then checkout=submodule
  fi
fi
printf 'checkout: %s\n' "$checkout"

# The session's develop-or-worktree answer as require-isolation-decision.sh
# reads it (#825): feature-implement Step 0 asks before its first dispatch,
# not a blocked implementer. Only where that hook asks, a myspec project's
# main checkout, and only when Claude Code names the session. A develop for
# one earlier prompt (#847) is none here: the hook ignores it in later ones.
# A develop for this branch only (feature-implement's "Current branch",
# --this-branch) is `branch`, so Develop mode never reads it as the answer
# develop; for another branch it is none, as in the hook.
top=$(git rev-parse --show-toplevel 2>/dev/null) || top=""
if [ "$checkout" = main ] && [ -n "${CLAUDE_CODE_SESSION_ID:-}" ] && [ -f "$top/.myspec.json" ]; then
  # shellcheck source=lib/session-event.sh
  . "$HOOK_LIB/session-event.sh"
  home=$(session_home "$top") || home=""
  if [ -n "$home" ] && ! session_needs_jq "$home" "$CLAUDE_CODE_SESSION_ID"; then
    session_isolation "$home" "$CLAUDE_CODE_SESSION_ID"
    isolation_for_prompt ""
    isolation_for_branch "$top"
    [ "$ISO_MODE" != develop ] || [ -z "$ISO_BRANCH" ] || ISO_MODE=branch
    isolation_from_env
    printf 'isolation: %s\n' "${ISO_MODE:-none}"
  fi
fi

status=$(git status --porcelain)
if [ -z "$status" ]; then
  echo "tree: clean"
else
  echo "tree: dirty"
  printf '%s\n' "$status" | sed 's/^/  /'
fi

[ -n "$NAME" ] || exit 0
wt=$(git worktree list --porcelain | sed -n 's/^worktree //p' |
  awk -v suf="/feat-$NAME" '!f && length($0) > length(suf) && substr($0, length($0) - length(suf) + 1) == suf { print; f = 1 }')
# Else the worktree that has feat/<name> checked out: promote-to-worktree.sh
# names its folder after the branch's last part (#600).
[ -n "$wt" ] || wt=$(git worktree list --porcelain |
  awk -v ref="branch refs/heads/feat/$NAME" '/^worktree / { p = substr($0, 10) } $0 == ref && !f { print p; f = 1 }')
printf 'worktree: %s\n' "${wt:-none}"
if git rev-parse --verify -q "refs/heads/feat/$NAME" >/dev/null; then
  echo "branch: exists"
else
  echo "branch: absent"
fi
