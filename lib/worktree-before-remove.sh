#!/usr/bin/env bash
# worktree-before-remove.sh
# Runs the project's .myspec.json isolation.beforeRemove commands for one
# linked worktree, just before a myspec script or skill removes it (#726).
# A removal inside a lib script runs where no Claude Code tool hook sees it,
# so a project that stops a worktree's dev servers or containers from a hook
# would miss it; this is the hook point myspec offers instead.
#
# Usage:
#   "${CLAUDE_PLUGIN_ROOT}"/lib/worktree-before-remove.sh <worktree-path>
#
# Setting: a command, or a list of commands. Each runs with `bash -c` in the
# main checkout, with stdin closed:
#   - {path} is replaced by the worktree's absolute path, shell-quoted, so a
#     path with spaces or shell syntax stays one literal word
#   - MYSPEC_WORKTREE (the path) and MYSPEC_BRANCH (its branch, empty on a
#     detached HEAD) are exported
# Settings come from the caller's checkout when it has a .myspec.json, else
# from the main checkout; never from the worktree being removed, so a branch
# cannot choose what runs as it goes away. task-worktree.sh, run from a
# feature worktree, so reads that feature's committed setting.
#
# Exit: 0 always once the argument is valid. A command that fails, a setting
# of the wrong type, or a missing reader is reported on stderr and never
# stops the removal. 2 on a usage error.
#
# bash 3.2 compatible (macOS /bin/bash).

set -uo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
NAME=worktree-before-remove

if [ $# -ne 1 ] || [ -z "$1" ]; then
  echo "usage: $NAME.sh <worktree-path>" >&2
  exit 2
fi
WT="$1"
case "$WT" in /*) ;; *) WT="$PWD/$WT" ;; esac
[ -d "$WT" ] && WT=$(cd "$WT" && pwd)

# Where commands run: the main checkout. A bare clone with worktrees has
# none (main-checkout.sh exit 3); then the caller's checkout, as
# task-worktree.sh falls back to it.
CALLER=$(git rev-parse --show-toplevel 2>/dev/null) || CALLER=""
MAIN=$("$HERE/main-checkout.sh" "$WT" 2>/dev/null) || MAIN=""
[ -n "$MAIN" ] || MAIN=$("$HERE/main-checkout.sh" 2>/dev/null) || MAIN=""
[ -n "$MAIN" ] || MAIN="$CALLER"
[ -n "$MAIN" ] || exit 0

ROOT="$CALLER"
[ -n "$ROOT" ] && [ -f "$ROOT/.myspec.json" ] || ROOT="$MAIN"

# Say nothing when the setting is plainly absent, so an unset project sees
# no new output (without jq, the reader cannot run).
grep -qs '"beforeRemove"' "$ROOT/.myspec.json" || exit 0
command -v jq >/dev/null 2>&1 || { echo "$NAME: jq not found; isolation.beforeRemove not run" >&2; exit 0; }

VALUE=$(bash "$HERE/myspec-config.sh" get isolation.beforeRemove --root "$ROOT") \
  || { echo "$NAME: cannot read isolation.beforeRemove; not run" >&2; exit 0; }
[ "$VALUE" = "null" ] && exit 0

# One command per line, JSON-encoded so a command may hold newlines.
CMDS=$(printf '%s' "$VALUE" | jq -c 'if type == "string" then . else .[] end')
BRANCH=$(git -C "$WT" branch --show-current 2>/dev/null) || BRANCH=""
QPATH=$(printf '%q' "$WT")

N=0
while IFS= read -r item; do
  [ -n "$item" ] || continue
  N=$((N + 1))
  if [ "$(printf '%s' "$item" | jq -r 'type')" != "string" ]; then
    echo "$NAME: isolation.beforeRemove item $N is not a string: $item; skipped" >&2
    continue
  fi
  raw=$(printf '%s' "$item" | jq -r '.')
  # Split on {path} instead of ${raw//\{path\}/$QPATH}: from bash 5.2
  # (patsub_replacement) the replacement turns %q's `\&` into the matched
  # text, so a path holding & would run as code. Prefix and suffix removal
  # behave the same in bash 3.2 and 5.x.
  cmd=""
  while [[ "$raw" == *"{path}"* ]]; do
    cmd="$cmd${raw%%"{path}"*}$QPATH"
    raw=${raw#*"{path}"}
  done
  cmd="$cmd$raw"
  echo "$NAME: isolation.beforeRemove $N for $WT: $cmd"
  status=0
  (
    cd "$MAIN" || exit 1
    export MYSPEC_WORKTREE="$WT" MYSPEC_BRANCH="$BRANCH"
    bash -c "$cmd" </dev/null
  ) || status=$?
  if [ "$status" -ne 0 ]; then
    echo "$NAME: isolation.beforeRemove $N failed (exit $status): $cmd; the removal goes ahead" >&2
  fi
done <<< "$CMDS"

exit 0
