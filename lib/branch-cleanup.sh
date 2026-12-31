#!/usr/bin/env bash
# branch-cleanup.sh
# Audits, and on request removes, agent worktrees and the branches behind them.
#
# WHY THIS EXISTS AS A SCRIPT
# `git branch -d` refuses to delete anything it considers unmerged, and a
# squash merge — this project's merge strategy — never makes a branch an
# ancestor of the base. So every merged agent branch looks unmerged, `-d`
# refuses, and cleanup either stalls or reaches for `-D`, which throws away
# git's safety net entirely. This script earns the right to use `-D` by
# proving containment itself, and refuses when it cannot.
#
# It also keeps that capability off the copyable-bypass path: the git calls
# happen in this child process, which guard-worktree-context.sh never inspects.
# The audited flow holds the capability, not a string any agent can repeat.
#
# TWO PROOFS OF CONTAINMENT — either one is sufficient
#   A (local, no network): every path the branch touched is byte-identical in
#     the base. Survives squash merges, needs no remote.
#   B (remote): a PR MERGED INTO THE BASE exists for the branch AND the local
#     tip is that PR's headRefOid or an ancestor of it, so every local commit
#     was part of what merged. A tip behind the head (review fixes pushed from
#     elsewhere) passes; a tip with any commit the head lacks fails. The
#     ancestry check is load-bearing: without it, a branch that was merged and
#     then had new commits added reads as "merged" and its unmerged work is
#     destroyed. The base check is too: a PR merged into another branch whose
#     own PR never merged (a stack) carried nothing into the base. A later PR
#     commit that reverts some of the tip's work loses nothing either: the
#     revert merged with the PR, and every tip commit stays reachable from
#     the forge's refs/pull/<N>/head. The PR is looked up by head branch name,
#     then, when that finds none containing the tip, by the tip commit (a
#     local branch named apart from the PR's head, such as pr-<N>). Both ask
#     about origin's repository, the one refs/pull/<N>/head is fetched from;
#     a head object missing locally is fetched unless --no-fetch, and still
#     missing, the proof fails.
#   C (local): every commit has a patch-equivalent upstream (`git cherry`).
#     Covers commits cherry-picked into the base, which A and B both miss.
# A alone is incomplete: once later PRs touch the same files, the base moves on
# and content equivalence stops holding for a branch that really did merge.
# B alone is unsafe. C does not survive a squash merge (patch-ids change), so it
# supplements rather than replaces. Together they classify correctly and fail
# toward KEEP.
#
# HARD VETOES — any one keeps the branch, before proofs are considered. The
# "may be in use" and "holds ignored files" vetoes add "(otherwise DELETE:
# <proof>)" when a local proof holds, so the user knows what lifting the hold
# gives: waiting for the time window, or closing the named process. Proof B
# is not run for that hint.
#   - it is the current branch, or the base branch
#   - its worktree has uncommitted or untracked files
#   - its worktree may be in use (the window is the last hour, or the last
#     24h with --unattended):
#       - git recorded activity in it within the window: the mtime of HEAD
#         in its admin dir, or the time in the newest entry of its reflog
#         (a commit, a checkout, or the worktree's creation). Not the
#         reflog's mtime: `git gc` rewrites every worktree's reflog.
#       - a session event within the window names it (lib/session-event.sh
#         session_claims: a write, a verify, or an isolation decision)
#       - a running process has its working directory inside it (the detail
#         names its PID and command; only closing it lifts the hold)
#     The mtime of the worktree's top-level directory is not a signal: a
#     dependency re-link or any new top-level entry changes it, and a commit
#     or edit in a subdirectory does not. A human edit leaves the tree dirty.
#   - it was never pushed and has no merged PR
#   - it has commits ahead of its remote-tracking ref
#
# UNATTENDED (--unattended, for callers that remove without asking, such as
# housekeep.sh) — the in-use window above is 24h, and a worktree is also kept
# when:
#   - it holds ignored files that are not regenerable (.env, local config):
#     `git worktree remove` deletes them, and they exist nowhere else.
#     Dependency, build and cache output is rebuilt by one install or build,
#     and is usually what makes a stale worktree worth removing.
# Each such DETAIL starts with "may be in use" or "holds ignored files".
#
# Usage:
#   branch-cleanup.sh                              audit every candidate (default)
#   branch-cleanup.sh --apply --branch <name>...   remove the named ones
#   branch-cleanup.sh [--base <ref>] [--no-fetch] [--json] [--unattended]
#
# Deletion is never bulk: --apply requires each branch to be named, and every
# candidate is re-verified at apply time.

set -uo pipefail

BASE=""
APPLY=0
DO_FETCH=1
AS_JSON=0
UNATTENDED=0
NAMED_BRANCHES=()

while [ "$#" -gt 0 ]; do
  case "$1" in
    --apply)    APPLY=1; shift ;;
    --branch|--base)
      # A missing value would leave `shift 2` failing and the loop spinning.
      [ "$#" -ge 2 ] || { echo "branch-cleanup: $1 needs a value" >&2; exit 2; }
      if [ "$1" = --branch ]; then NAMED_BRANCHES+=("$2"); else BASE="$2"; fi
      shift 2 ;;
    --no-fetch) DO_FETCH=0; shift ;;
    --json)     AS_JSON=1; shift ;;
    --unattended) UNATTENDED=1; shift ;;
    -h|--help)  awk 'NR > 1 && !/^#/ { exit } NR > 1' "$0"; exit 0 ;;
    *)          echo "branch-cleanup: unknown argument '$1'" >&2; exit 2 ;;
  esac
done

REPO_ROOT=$(git rev-parse --show-toplevel 2>/dev/null) || {
  echo "branch-cleanup: not inside a git repository" >&2
  exit 2
}

# Worktrees are what this script removes; running from inside one would delete
# the ground it stands on.
if [ -f "$REPO_ROOT/.git" ]; then
  echo "branch-cleanup: run this from the main checkout, not a worktree" >&2
  exit 2
fi

if [ -z "$BASE" ]; then
  BASE=$(git symbolic-ref --quiet --short refs/remotes/origin/HEAD 2>/dev/null | sed 's|^origin/||')
  [ -n "$BASE" ] || BASE=develop
fi

if ! git rev-parse --verify --quiet "$BASE" >/dev/null; then
  echo "branch-cleanup: base ref '$BASE' does not exist" >&2
  exit 2
fi

# Remote branches are deleted on merge here, leaving stale remote-tracking refs
# that would make an "ahead of origin" test compare against a ghost.
if [ "$DO_FETCH" -eq 1 ]; then
  git fetch --quiet --prune origin 2>/dev/null || true
fi

# Branch names are bare (no refs/heads/) and never %(refname:short), which
# prints "heads/x" when a tag or remote ref is also called x: a name that
# matches no worktree and that `git branch -D` refuses. Git reads a bare name
# as the tag first, so every read of a commit spells the ref out.
CURRENT=$(git symbolic-ref --quiet HEAD 2>/dev/null)
CURRENT="${CURRENT#refs/heads/}"
BASE_REF="$BASE"
if git show-ref --verify --quiet "refs/heads/$BASE"; then BASE_REF="refs/heads/$BASE"; fi

# mtime_of
# shellcheck source=lib/hook-core.sh
. "$(dirname "${BASH_SOURCE[0]}")/hook-core.sh"

# The session files the in-use veto reads live with the main checkout, and
# only lib/session-event.sh reads them.
# shellcheck source=lib/session-event.sh
. "$(dirname "${BASH_SOURCE[0]}")/session-event.sh"
SESSION_HOME=$(session_home "$REPO_ROOT") || SESSION_HOME="$REPO_ROOT"

# The worktree list is read once per run, not once per branch. Call
# load_worktrees in the parent shell, never in $(...); --apply clears
# WORKTREES_READ after removing one, so a re-classify sees the change.
WORKTREES="" WORKTREES_READ=0
load_worktrees() {
  [ "$WORKTREES_READ" -eq 0 ] || return 0
  WORKTREES=$(git worktree list --porcelain 2>/dev/null)
  WORKTREES_READ=1
}
worktree_for_branch() {
  awk -v want="refs/heads/$1" '
    /^worktree /  { path = $2 }
    /^branch /    { if ($2 == want) { print path; exit } }
  ' <<< "$WORKTREES"
}

# The base as a branch name, to compare with a PR's base branch.
BASE_NAME="$BASE"
case "$BASE_NAME" in
  refs/heads/*)   BASE_NAME="${BASE_NAME#refs/heads/}" ;;
  refs/remotes/*) BASE_NAME="${BASE_NAME#refs/remotes/}"; BASE_NAME="${BASE_NAME#*/}" ;;
  *) if ! git show-ref --verify --quiet "refs/heads/$BASE_NAME" \
       && git show-ref --verify --quiet "refs/remotes/$BASE_NAME"; then
       BASE_NAME="${BASE_NAME#*/}"
     fi ;;
esac

# gh is asked about origin's repository, the one every fetch here uses. Left
# to itself gh resolves a fork to its upstream, whose PR numbers do not match
# origin's refs/pull/<n>/head. Read from the raw URL; an origin that names no
# host/owner/repo is no forge gh knows, so no PR is looked up (KEEP).
GH_STATE=0 GH_HOST="" GH_REPO=""
gh_ready() {
  local url rest host path
  if [ "$GH_STATE" -eq 0 ]; then
    GH_STATE=2
    command -v gh >/dev/null 2>&1 || return 1
    url=$(git config --get remote.origin.url 2>/dev/null) || return 1
    case "$url" in
      *://*) rest="${url#*://}"; rest="${rest#*@}"; host="${rest%%/*}"; path="${rest#*/}" ;;
      *@*:*) rest="${url#*@}"; host="${rest%%:*}"; path="${rest#*:}" ;;
      *) return 1 ;;
    esac
    host="${host%%:*}" path="${path%/}"
    path="${path%.git}"
    case "$path" in */*/*|/*) return 1 ;; ?*/?*) ;; *) return 1 ;; esac
    [ -n "$host" ] || return 1
    GH_HOST="$host" GH_REPO="$path" GH_STATE=1
  fi
  [ "$GH_STATE" -eq 1 ]
}

# pr_batch <branch> -> 0, with PR_ROWS set as pr_rows sets them, from one
# listing of every PR of origin's repository, read on the first call: one gh
# call instead of one per branch. Newest first and at most 30 per branch, as
# `--head` returns them, so a branch's rows are the newest of its PRs. A
# complete listing is the whole answer: a branch absent from it has no PR,
# which is what the per-branch call would say. A listing that reaches
# PR_BATCH_LIMIT (env BRANCH_CLEANUP_PR_LIMIT, default 1000) may miss older
# PRs: a branch absent from it returns 1, and one in it sets PR_PARTIAL=1, so
# find_pr asks gh about the branch itself when these rows prove nothing. A
# listing that failed or is empty: 1, and pr_rows asks gh per branch.
PR_BATCH="" PR_BATCH_STATE=0 PR_BATCH_LIMIT="${BRANCH_CLEANUP_PR_LIMIT:-1000}" PR_PARTIAL=0
pr_batch() {
  local json n
  if [ "$PR_BATCH_STATE" -eq 0 ]; then
    PR_BATCH_STATE=3
    gh_ready || return 1
    json=$(gh pr list -R "$GH_HOST/$GH_REPO" --state all \
        --json headRefName,headRefOid,number,state,baseRefName --limit "$PR_BATCH_LIMIT" 2>/dev/null) || return 1
    n=$(printf '%s' "$json" | jq -er 'if type == "array" then length else error end' 2>/dev/null) || return 1
    [ "$n" -gt 0 ] || return 1
    PR_BATCH=$(printf '%s' "$json" \
      | jq -r '.[] | "\(.headRefName)\t\(.state) \(.headRefOid) \(.number) \(.baseRefName)"' 2>/dev/null) || return 1
    if [ "$n" -ge "$PR_BATCH_LIMIT" ]; then PR_BATCH_STATE=2; else PR_BATCH_STATE=1; fi
  fi
  [ "$PR_BATCH_STATE" -ne 3 ] || return 1
  PR_ROWS=$(awk -F'\t' -v b="$1" '$1 == b && n < 30 { print $2; n++ }' <<< "$PR_BATCH")
  if [ "$PR_BATCH_STATE" -eq 2 ]; then
    [ -n "$PR_ROWS" ] || return 1
    PR_PARTIAL=1
  fi
  return 0
}

# pr_rows <name|commit> <branch|sha> [direct]: sets PR_ROWS, one
# "<STATE> <head sha> <number> <base>" line per PR. Not called in $( ), which
# would drop the cache. A name is looked up in pr_batch first when the run
# has PR_BATCH_MIN candidates or more, unless "direct". Otherwise one gh call
# per key per run, cached: --apply re-runs classify, and
# a merged PR stays merged, so the answer cannot go stale; containment is
# re-checked against the current tip each time. gh absent, unauthenticated
# or offline, or a commit GitHub does not have: no rows.
PR_CACHE="" PR_BATCH_MIN=4
pr_rows() {
  local key="$1:$2" hit out
  PR_PARTIAL=0
  if hit=$(printf '%s\n' "$PR_CACHE" | awk -F'\t' -v k="$key" '$1 == k { print $2; f = 1 } END { exit !f }'); then
    PR_ROWS=$(printf '%s\n' "$hit" | sed '/^-$/d')
    return
  fi
  if [ "$1" = name ] && [ -z "${3:-}" ] && [ "${#CANDIDATES[@]}" -ge "$PR_BATCH_MIN" ] \
      && pr_batch "$2"; then
    return
  fi
  out=""
  if gh_ready; then
    if [ "$1" = name ]; then
      out=$(gh pr list -R "$GH_HOST/$GH_REPO" --head "$2" --state all \
          --json headRefOid,number,state,baseRefName --limit 30 2>/dev/null \
        | jq -r '.[] | "\(.state) \(.headRefOid) \(.number) \(.baseRefName)"' 2>/dev/null) || out=""
    else
      out=$(gh api --hostname "$GH_HOST" "repos/$GH_REPO/commits/$2/pulls" 2>/dev/null \
        | jq -r '.[] | "\(if .merged_at then "MERGED" else (.state | ascii_upcase) end) \(.head.sha) \(.number) \(.base.ref)"' 2>/dev/null) || out=""
    fi
  fi
  [ -n "$out" ] || out="-"
  PR_CACHE="$PR_CACHE$(printf '%s\n' "$out" | awk -v k="$key" '{ print k "\t" $0 }')
"
  PR_ROWS=$(printf '%s\n' "$out" | sed '/^-$/d')
}

# pr_contains <tip> <rows> -> 0, with PR_NUM and PR_HEAD set, when a row is a
# PR merged into the base whose head is the tip or a descendant of it. Notes
# for the KEEP detail accumulate across calls: PR_MERGED (merged into the
# base, head testable), PR_MISSING (merged into the base, head object not to
# be had, so it might have proved containment), PR_ELSEWHERE (merged into
# another branch), PR_CLOSED (closed unmerged).
FETCHED=" "
pr_contains() {
  local tip="$1" state head num base
  while read -r state head num base; do
    [ -n "$num" ] || continue
    case "$state" in
      CLOSED) [ -n "$PR_CLOSED" ] || PR_CLOSED="$num"; continue ;;
      MERGED) ;;
      *) continue ;;
    esac
    if [ "$base" != "$BASE_NAME" ]; then
      [ -n "$PR_ELSEWHERE" ] || PR_ELSEWHERE="$num $base"
      continue
    fi
    if ! git cat-file -e "$head^{commit}" 2>/dev/null; then
      case "$FETCHED" in *" $num "*) ;; *)
        FETCHED="$FETCHED$num "
        [ "$DO_FETCH" -eq 1 ] && git fetch --quiet --no-tags origin "refs/pull/$num/head" 2>/dev/null ;;
      esac
      if ! git cat-file -e "$head^{commit}" 2>/dev/null; then
        [ -n "$PR_MISSING" ] || PR_MISSING="$num $head"
        continue
      fi
    fi
    if git merge-base --is-ancestor "$tip" "$head" 2>/dev/null; then
      PR_HEAD="$head" PR_NUM="$num"
      return 0
    fi
    [ -n "$PR_MERGED" ] || PR_MERGED="$num $head"
  done <<< "$2"
  return 1
}

# find_pr <branch> <tip> -> 0, with PR_NUM and PR_HEAD set, when Proof B
# holds. The commit lookup runs only when the name lookup proves nothing.
find_pr() {
  PR_HEAD="" PR_NUM="" PR_MERGED="" PR_MISSING="" PR_ELSEWHERE="" PR_CLOSED=""
  pr_rows name "$1"
  pr_contains "$2" "$PR_ROWS" && return 0
  if [ "$PR_PARTIAL" -eq 1 ]; then
    # The listing was cut at its limit; ask about the branch itself. Its
    # rows start with the ones just read, so the notes come out the same.
    PR_MERGED="" PR_MISSING="" PR_ELSEWHERE="" PR_CLOSED=""
    pr_rows name "$1" direct
    pr_contains "$2" "$PR_ROWS" && return 0
  fi
  pr_rows commit "$2"
  pr_contains "$2" "$PR_ROWS"
}

# Why find_pr found no proof, for the KEEP detail.
pr_detail() {
  local tip="$1" extra=""
  if [ -n "$PR_MISSING" ]; then
    printf 'PR #%s merged but its head %s is not available locally (fetch refs/pull/%s/head to check)' \
      "${PR_MISSING%% *}" "$(printf '%.8s' "${PR_MISSING#* }")" "${PR_MISSING%% *}"
  elif [ -n "$PR_MERGED" ]; then
    printf 'PR #%s merged but local tip %.8s is not contained in PR head %.8s — work added after the merge' \
      "${PR_MERGED%% *}" "$tip" "${PR_MERGED#* }"
  else
    [ -z "$PR_ELSEWHERE" ] || extra="; PR #${PR_ELSEWHERE%% *} merged into ${PR_ELSEWHERE#* }, not $BASE_NAME"
    [ -z "$PR_CLOSED" ] || extra="$extra; PR #$PR_CLOSED closed unmerged"
    printf '%s' "$extra"
  fi
}

# Was this branch ever published? Two local signals, because each one alone
# has a blind spot: `git push` without -u sets no upstream config; a merged
# PR's remote branch is deleted, taking origin/<br> with it. A merged PR is
# the third, and needs the network.
published_locally() {
  [ -n "$(git config --get "branch.${1}.remote" 2>/dev/null)" ] \
    || git rev-parse --verify --quiet "refs/remotes/origin/$1" >/dev/null
}

# Commits sitting ahead of a remote-tracking ref that still exists.
ahead_of_remote() {
  git rev-parse --verify --quiet "refs/remotes/origin/$1" >/dev/null \
    && [ -n "$(git log --oneline "refs/remotes/origin/$1..refs/heads/$1" 2>/dev/null)" ]
}

# The local proofs, cheapest first. Sets PROOF when one holds.
local_proof() {
  local br="refs/heads/$1"
  if git merge-base --is-ancestor "$br" "$BASE_REF" 2>/dev/null; then
    PROOF="ancestor of $BASE"
  elif content_equivalent "$br"; then
    PROOF="content-equivalent to $BASE"
  elif patches_upstream "$br"; then
    PROOF="every commit patch-equivalent to $BASE"
  else
    return 1
  fi
}

# Proof A: every path the branch introduced is byte-identical in the base.
content_equivalent() {
  local br="$1" mb
  local -a paths=()

  mb=$(git merge-base "$BASE_REF" "$br" 2>/dev/null) || return 1

  while IFS= read -r p; do
    [ -n "$p" ] && paths+=("$p")
  done < <(git diff --name-only "$mb" "$br" 2>/dev/null)

  # A branch that introduces nothing is not proof of anything.
  [ "${#paths[@]}" -gt 0 ] || return 1

  git diff --quiet "$br" "$BASE_REF" -- "${paths[@]}" 2>/dev/null
}

# Proof C: every commit on the branch already has a patch-equivalent upstream.
# Covers the case A and B both miss — commits cherry-picked into the base. A
# compares file content, which stops matching as soon as the base moves on; B
# compares the tip against the merged PR head, which differs the moment a
# commit is picked elsewhere. Neither can tell "behind" from "unmerged", and
# both fail toward KEEP, so such a branch is held forever.
#
# Not a replacement for A or B: a squash merge rewrites patch-ids, so
# `git cherry` reports `+` for every commit of a squash-merged branch.
#
# Patch-ids cover the diff and its file paths, so a `-` means this same change
# to this same file is already upstream — contained in substance even if it
# arrived by another route.
patches_upstream() {
  local br="$1" out

  out=$(git cherry "$BASE_REF" "$br" 2>/dev/null) || return 1

  # No commits relative to the base proves nothing.
  [ -n "$out" ] || return 1

  ! grep -q '^+' <<< "$out"
}

# Ignored entries that one install, build or test run recreates, matched on
# the ignored entry's own name, never on a parent directory's: git lists
# `docker/build/.env` file by file when only `.env` is ignored, and `build`
# must not cover it. Data, not one ecosystem's rule: JS, Python, PHP/Ruby/
# Go, JVM/Rust, editor state and OS litter. .claude/settings.local.json is
# per-checkout permission grants, re-granted at the next prompt.
REGENERABLE_DIRS=" node_modules .pnp bower_components .venv venv .virtualenv __pycache__ .pytest_cache .mypy_cache .ruff_cache .tox .nox .hypothesis vendor .bundle target build dist out .next .nuxt .svelte-kit .turbo .parcel-cache .gradle .cache coverage .nyc_output .idea "
REGENERABLE_FILES=" .DS_Store Thumbs.db .eslintcache "

# irreplaceable_ignored <worktree> <git status --ignored porcelain> -> the
# first ignored path that is not regenerable, or nothing. A regenerable
# directory ignored as a whole is opened one level for secrets (.env*,
# *.local, *.pem, *.key) put directly in it; deeper ones are not looked for.
# An entry that holds nothing but implement-state.sh's links to the run state
# in the main checkout is regenerable too: removal deletes a link, not its
# target.
irreplaceable_ignored() {
  local wt="$1" line path name hit
  while IFS= read -r line; do
    case "$line" in '!! '*) ;; *) continue ;; esac
    path="${line#!! }"
    case "$path" in
      .claude/*)
        # The cd keeps the worktree's own path out of -path, where [ or * in
        # it would be a pattern. A failed find is no proof: it holds.
        if hit=$(cd "$wt" && find "${path%/}" ! -type d \
            ! \( -type l -path '.claude/state/implement/*' \) -print 2>/dev/null) && [ -z "$hit" ]; then
          continue
        fi ;;
    esac
    case "$path" in
      */)
        path="${path%/}"
        name="${path##*/}"
        case "$REGENERABLE_DIRS" in
          *" $name "*)
            hit=$(find "$wt/$path" -mindepth 1 -maxdepth 1 \( -name '.env' -o -name '.env.*' \
              -o -name '*.local' -o -name '*.pem' -o -name '*.key' \) -print -quit 2>/dev/null)
            if [ -n "$hit" ]; then
              printf '%s\n' "${hit#"$wt"/}"
              return
            fi
            continue ;;
        esac ;;
      *)
        name="${path##*/}"
        case "$REGENERABLE_FILES" in *" $name "*) continue ;; esac
        case "$name" in *.pyc|*.pyo|*.class|*.log) continue ;; esac
        [ "$path" = .claude/settings.local.json ] && continue ;;
    esac
    printf '%s\n' "$path"
    return
  done <<< "$2"
}

# load_process_cwds -> sets PROCESS_CWDS to "<pid>\t<command>\t<cwd>" for
# every running process, one per line. Reads once per run, so call it in the
# parent shell, never in $(...). lsof where present (macOS, most Linux), else
# /proc. Neither: nothing, and the other in-use signals still hold.
PROCESS_CWDS=""
PROCESS_CWDS_READ=0
load_process_cwds() {
  local p
  [ "$PROCESS_CWDS_READ" -eq 0 ] || return 0
  PROCESS_CWDS_READ=1
  if command -v lsof >/dev/null 2>&1; then
    PROCESS_CWDS=$(lsof -a -d cwd -Fpcn 2>/dev/null | awk '
      /^p/ { pid = substr($0, 2) }
      /^c/ { cmd = substr($0, 2) }
      /^n/ { print pid "\t" cmd "\t" substr($0, 2) }')
  elif [ -d /proc/self ]; then
    PROCESS_CWDS=$(for p in /proc/[0-9]*; do
      printf '%s\t%s\t%s\n' "${p#/proc/}" "$(cat "$p/comm" 2>/dev/null)" "$(readlink "$p/cwd" 2>/dev/null)"
    done)
  fi
}

# reflog_time <file> -> the epoch time of the newest entry in a reflog
# ("<old> <new> <name> <<email>> <time> <tz>\t<message>"); nothing if empty.
reflog_time() {
  awk -F '\t' 'END { n = split($1, a, " "); if (n >= 2 && a[n - 1] ~ /^[0-9]+$/) print a[n - 1] }' "$1" 2>/dev/null
}

# in_use_veto <worktree> <since epoch> <window text> -> 0, with DETAIL set,
# when the worktree may be in use: git activity or a session event since
# <since>, or a running process inside it.
in_use_veto() {
  local wt="$1" since="$2" window="$3" phys admin t
  phys=$(cd "$wt" 2>/dev/null && pwd -P) || phys="$wt"

  admin=$(git -C "$wt" rev-parse --absolute-git-dir 2>/dev/null) || admin=""
  # HEAD's mtime (a checkout), and the reflog's newest entry (a commit, which
  # leaves HEAD alone). Not the reflog's mtime, which `git gc` moves for every
  # worktree, nor index, which the dirty-tree veto's `git status` may
  # rewrite (and a staged change is already dirty).
  if [ -n "$admin" ]; then
    t=""
    [ -e "$admin/HEAD" ] && t=$(mtime_of "$admin/HEAD")
    if [ -n "$t" ] && [ "$t" -ge "$since" ]; then
      DETAIL="may be in use: git activity in $window"
      return 0
    fi
    t=$(reflog_time "$admin/logs/HEAD")
    if [ -n "$t" ] && [ "$t" -ge "$since" ]; then
      DETAIL="may be in use: git activity in $window"
      return 0
    fi
  fi

  if session_claims "$SESSION_HOME" "$since" "$wt" "$phys"; then
    DETAIL="may be in use: a session worked in it in $window"
    return 0
  fi

  local who
  load_process_cwds
  who=$(awk -F '\t' -v a="$wt" -v b="$phys" '
      $3 == a || $3 == b || index($3, a "/") == 1 || index($3, b "/") == 1 { print "PID " $1 " (" $2 ")"; exit }' <<< "$PROCESS_CWDS")
  if [ -n "$who" ]; then
    DETAIL="may be in use: a running process is inside it, $who; close it to release the worktree"
    return 0
  fi
  return 1
}

# ignored_veto <worktree> -> 0, with DETAIL set, when the worktree holds
# ignored files a removal would destroy.
ignored_veto() {
  local wt="$1" ignored keep
  ignored=$(git -C "$wt" status --porcelain --ignored=matching 2>/dev/null)
  keep=$(irreplaceable_ignored "$wt" "$ignored")
  if [ -n "$keep" ]; then
    DETAIL="holds ignored files that removal would delete ($keep)"
    return 0
  fi
  return 1
}

# Sets VERDICT, PROOF, DETAIL for one branch.
classify() {
  local br="$1"
  VERDICT=KEEP
  PROOF=""
  DETAIL=""

  load_worktrees
  WT=$(worktree_for_branch "$br")

  if [ "$br" = "$CURRENT" ]; then
    DETAIL="current branch"
    return
  fi

  if [ "$br" = "$BASE" ]; then
    DETAIL="base branch"
    return
  fi

  if [ -n "$WT" ] && [ -d "$WT" ]; then
    if [ -n "$(git -C "$WT" status --porcelain --untracked-files=all 2>/dev/null)" ]; then
      DETAIL="worktree has uncommitted or untracked files"
      return
    fi

    local veto="" span=3600 window="the last hour"
    [ "$UNATTENDED" -eq 1 ] && { span=86400; window="the last 24h"; }
    if in_use_veto "$WT" "$(( $(date +%s) - span ))" "$window" \
        || { [ "$UNATTENDED" -eq 1 ] && ignored_veto "$WT"; }; then
      veto="$DETAIL"
    fi

    # Vetoed either way; say what the verdict would be once the veto lapses,
    # from the local proofs only, so the hint costs no network call.
    if [ -n "$veto" ]; then
      DETAIL="$veto"
      if published_locally "$br" && ! ahead_of_remote "$br" && local_proof "$br"; then
        DETAIL="$veto (otherwise DELETE: $PROOF)"
      fi
      PROOF=""
      return
    fi
  fi

  local tip pr_looked=0 why
  tip=$(git rev-parse "refs/heads/$br")

  if ! published_locally "$br"; then
    pr_looked=1
    if find_pr "$br" "$tip"; then
      VERDICT=DELETE
      PROOF=$(pr_proof_text "$tip")
      return
    fi
    if [ -z "$PR_MERGED$PR_MISSING" ]; then
      DETAIL="never pushed and no merged PR$(pr_detail "$tip") — local-only work"
      return
    fi
  fi

  if ahead_of_remote "$br"; then
    DETAIL="commits ahead of origin/$br"
    return
  fi

  if local_proof "$br"; then
    VERDICT=DELETE
    return
  fi

  if [ "$pr_looked" -eq 1 ] || ! find_pr "$br" "$tip"; then
    why=$(pr_detail "$tip")
    case "$why" in
      ''|';'*) DETAIL="no containment proof (differs from $BASE, no merged PR$why)" ;;
      *)       DETAIL="$why" ;;
    esac
    return
  fi
  VERDICT=DELETE
  PROOF=$(pr_proof_text "$tip")
}

pr_proof_text() {
  if [ "$PR_HEAD" = "$1" ]; then
    printf 'PR #%s merged, tip matches its head' "$PR_NUM"
  else
    printf 'tip contained in merged PR #%s head' "$PR_NUM"
  fi
}

# --- collect candidates -----------------------------------------------------
CANDIDATES=()
if [ "${#NAMED_BRANCHES[@]}" -gt 0 ]; then
  CANDIDATES=("${NAMED_BRANCHES[@]}")
else
  while IFS= read -r b; do
    [ -n "$b" ] && CANDIDATES+=("$b")
  done < <(git for-each-ref --format='%(refname:lstrip=2)' refs/heads/)
fi

if [ "$APPLY" -eq 1 ] && [ "${#NAMED_BRANCHES[@]}" -eq 0 ]; then
  echo "branch-cleanup: --apply requires at least one --branch <name>." >&2
  echo "Run without --apply first, then name the branches to remove." >&2
  exit 2
fi

# --- report -----------------------------------------------------------------
DELETABLE=()
JSON_ROWS=()

# ${arr[@]+"${arr[@]}"}: an empty array is "unbound" under set -u in bash < 4.4
# (no local branch at all, a detached HEAD in a fresh clone).
for br in ${CANDIDATES[@]+"${CANDIDATES[@]}"}; do
  if ! git show-ref --verify --quiet "refs/heads/$br"; then
    printf 'MISSING  %-50s (no such branch)\n' "$br" >&2
    continue
  fi

  classify "$br"

  if [ "$VERDICT" = "DELETE" ]; then
    DELETABLE+=("$br")
  fi

  if [ "$AS_JSON" -eq 1 ]; then
    JSON_ROWS+=("$(jq -n --arg b "$br" --arg v "$VERDICT" --arg p "$PROOF" \
      --arg d "$DETAIL" --arg w "$WT" \
      '{branch:$b, verdict:$v, proof:$p, detail:$d, worktree:$w}')")
  else
    if [ "$VERDICT" = "DELETE" ]; then
      printf 'DELETE   %-50s %s\n' "$br" "$PROOF"
    else
      printf 'KEEP     %-50s %s\n' "$br" "$DETAIL"
    fi
    [ -n "$WT" ] && printf '         %-50s worktree: %s\n' "" "$WT"
  fi
done

if [ "$AS_JSON" -eq 1 ]; then
  # No row (every candidate missing) still prints [].
  printf '%s\n' ${JSON_ROWS[@]+"${JSON_ROWS[@]}"} | jq -s .
fi

if [ "$APPLY" -eq 0 ]; then
  if [ "$AS_JSON" -eq 0 ]; then
    printf '\n%d of %d candidate(s) provably contained in %s.\n' \
      "${#DELETABLE[@]}" "${#CANDIDATES[@]}" "$BASE"
    printf 'Re-run with --apply and one --branch <name> per branch to remove them.\n'
  fi
  exit 0
fi

# --- apply ------------------------------------------------------------------
FAILED=0

for br in "${CANDIDATES[@]}"; do
  # Re-verify: the audit output the operator approved may be minutes old.
  classify "$br"

  if [ "$VERDICT" != "DELETE" ]; then
    printf 'SKIP     %-50s %s\n' "$br" "$DETAIL"
    FAILED=1
    continue
  fi

  if [ -n "$WT" ] && [ -d "$WT" ]; then
    # The project's isolation.beforeRemove (#726): stop what has no process
    # inside the worktree, such as its containers. Never fatal.
    "$(dirname "${BASH_SOURCE[0]}")/worktree-before-remove.sh" "$WT"
    # Never --force: git's own dirty-tree refusal is a backstop worth keeping.
    if git worktree remove "$WT" 2>/dev/null; then
      WORKTREES_READ=0
      printf 'REMOVED  worktree %s\n' "$WT"
    else
      printf 'SKIP     %-50s worktree removal refused (%s)\n' "$br" "$WT"
      FAILED=1
      continue
    fi
  fi

  # -d first; -D only because a proof held, and only after -d refuses.
  if git branch -d "$br" 2>/dev/null; then
    printf 'DELETED  %-50s (%s)\n' "$br" "$PROOF"
  elif git branch -D "$br" 2>/dev/null; then
    printf 'DELETED  %-50s (%s, squash-merged)\n' "$br" "$PROOF"
  else
    printf 'FAILED   %-50s branch deletion refused\n' "$br"
    FAILED=1
  fi
done

git worktree prune

exit "$FAILED"
