#!/usr/bin/env bash
# Regression fixture for set-isolation.sh.
#
# Issue #146: the model never sees its own session id, so a session that took
# the id from another session's live log silently replaced that session's
# answer. A live decision may now only gain a worktree path; flipping the mode
# or repointing the path needs an explicit --reset. The decision is an
# `isolation` event in the session-state file (lib/session-event.sh) of the
# main checkout; the session's last one decides.
#
# Runs against a synthetic checkout in a temp dir; never touches a real repo.
# Usage: set-isolation.test.sh [path-to-set-isolation.sh]

set -uo pipefail
# hooks/tests/no-jq.test.sh runs this suite again with jq hidden from the lib.
# shellcheck source=lib/tests/hide-jq.sh
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/hide-jq.sh"
hide_jq_from_hooks

LIB="${1:-$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/../set-isolation.sh}"

if [ ! -x "$LIB" ]; then
  echo "FATAL: script not executable: $LIB" >&2
  exit 1
fi

ROOT=$(cd "$(mktemp -d)" && pwd -P)
REPO="$ROOT/checkout"
git init -q -b main "$REPO"
trap 'rm -rf "$ROOT"' EXIT
STATE="$REPO/.claude/state/sessions"
# shellcheck source=lib/tests/state-events.sh
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/state-events.sh"

PASS=0
FAIL=0

run() {  # run <args...> → exit status; output discarded
  (cd "$REPO" && "$LIB" "$@") >/dev/null 2>&1
}

expect() {  # expect <want-rc> <desc> <args...>
  local want="$1" desc="$2" rc
  shift 2
  run "$@"
  rc=$?
  if [ "$rc" = "$want" ]; then
    PASS=$((PASS + 1))
  else
    FAIL=$((FAIL + 1))
    printf 'FAIL  want rc=%s got rc=%s  %s (set-isolation.sh %s)\n' "$want" "$rc" "$desc" "$*" >&2
  fi
}

field() {  # field <session-id> <jq field> -> from the session's last isolation event
  state_events "$STATE/$1.tsv" "$STATE/$1.jsonl" | jq -rs "map(select(.t == \"isolation\")) | last | .$2 // empty" 2>/dev/null
}

assert_eq() {  # assert_eq <want> <got> <desc>
  if [ "$1" = "$2" ]; then
    PASS=$((PASS + 1))
  else
    FAIL=$((FAIL + 1))
    printf 'FAIL  %s: want %s, got %s\n' "$3" "$1" "$2" >&2
  fi
}

# A recorded worktree path exists: one that is gone ends the decision (#416).
mkdir -p "$ROOT/wt-a" "$ROOT/wt-b"
expect 0 "first decision is recorded"            sess-a worktree
assert_eq worktree "$(field sess-a mode)" "first decision mode"
expect 0 "same answer, worktree path added later" sess-a worktree --worktree-path "$ROOT/wt-a"
assert_eq "$ROOT/wt-a" "$(field sess-a path)" "path added by a re-run"
expect 0 "same answer re-run without the path"   sess-a worktree
assert_eq "$ROOT/wt-a" "$(field sess-a path)" "re-run without a path keeps the recorded one"

expect 1 "another session flips the mode"        sess-a develop
assert_eq worktree "$(field sess-a mode)" "a refused flip leaves the decision alone"
expect 1 "another session repoints the worktree" sess-a worktree --worktree-path "$ROOT/wt-b"
assert_eq "$ROOT/wt-a" "$(field sess-a path)" "a refused repoint leaves the path alone"

OUT=$( (cd "$REPO" && "$LIB" sess-a develop) 2>&1 >/dev/null)
case "$OUT" in
  *"--reset sess-a"*) PASS=$((PASS + 1)) ;;
  *) FAIL=$((FAIL + 1)); printf 'FAIL  refusal does not name the reset: %s\n' "$OUT" >&2 ;;
esac

expect 0 "reset"                                 --reset sess-a
expect 0 "after a reset the answer can change"   sess-a develop
assert_eq develop "$(field sess-a mode)" "mode after reset"

# Age alone ends nothing inside one session id (#416): a day-old decision
# still refuses a flip. #622: so does one whose worktree is gone (removed
# after its merge): the session stays in worktree mode, and only its path may
# be repointed, to the next worktree the session makes.
printf 'isolation\t%d\tmode=worktree\tpath=\t.\n' "$(( $(date +%s) - 86400 ))" > "$STATE/sess-old.tsv"
expect 1 "a day-old decision still refuses a flip" sess-old develop
printf 'isolation\t%d\tmode=worktree\tpath=%s\t.\n' "$(( $(date +%s) - 60 ))" "$ROOT/wt-gone" > "$STATE/sess-gone.tsv"
expect 1 "a decision whose worktree is gone still refuses a flip" sess-gone develop
assert_eq worktree "$(field sess-gone mode)" "a refused flip keeps worktree mode after its worktree is gone"
mkdir -p "$ROOT/wt-next"
expect 0 "a decision whose worktree is gone takes the next worktree's path" sess-gone worktree --worktree-path "$ROOT/wt-next"
assert_eq "$ROOT/wt-next" "$(field sess-gone path)" "the path of the next worktree is recorded"

# A worktree path that does not exist yet would end the decision at once, so
# it is refused; the decision is recorded once the worktree is made.
expect 1 "a worktree path that does not exist is refused" sess-plan worktree --worktree-path "$ROOT/wt-planned"
assert_eq "" "$(field sess-plan mode)" "a refused path records nothing"

# --reset clears a decision whose worktree is gone: it must not hold again
# when a worktree is made at the same path.
mkdir -p "$ROOT/wt-re"
expect 0 "decision with a worktree"             sess-re worktree --worktree-path "$ROOT/wt-re"
rmdir "$ROOT/wt-re"
expect 0 "reset after the worktree is gone"     --reset sess-re
mkdir -p "$ROOT/wt-re"
expect 0 "a new answer after the reset"         sess-re develop
assert_eq develop "$(field sess-re mode)" "the reset held when the path came back"

# Other sessions' decisions are untouched by a new id.
expect 0 "a new id records its own decision"     sess-b worktree
assert_eq develop "$(field sess-a mode)" "a new id leaves another decision alone"

# A worktree cwd files the decision in the main checkout.
git -C "$REPO" commit -q --allow-empty -m init
git -C "$REPO" worktree add -q -b wt "$ROOT/wt"
(cd "$ROOT/wt" && "$LIB" sess-c develop) >/dev/null 2>&1
assert_eq develop "$(field sess-c mode)" "a decision made in a linked worktree lands in the main checkout"
[ ! -e "$ROOT/wt/.claude/state" ] && PASS=$((PASS + 1)) || { FAIL=$((FAIL + 1)); echo "FAIL  no state tree in the worktree" >&2; }

# --show lists the live decisions, not a reset or an expired one.
expect 0 "reset sess-b"                          --reset sess-b
SHOW=$( (cd "$REPO" && "$LIB" --show) 2>&1)
case "$SHOW" in
  *"sess-a"*"mode=develop"*) PASS=$((PASS + 1)) ;;
  *) FAIL=$((FAIL + 1)); printf 'FAIL  --show lists a live decision: %s\n' "$SHOW" >&2 ;;
esac
case "$SHOW" in
  *"sess-old"*"mode=worktree"*) PASS=$((PASS + 1)) ;;
  *) FAIL=$((FAIL + 1)); printf 'FAIL  --show lists a day-old decision that still holds: %s\n' "$SHOW" >&2 ;;
esac
printf 'isolation\t%d\tmode=worktree\tpath=%s\t.\n' "$(( $(date +%s) - 60 ))" "$ROOT/wt-gone" > "$STATE/zzgone-2.tsv"
SHOW=$( (cd "$REPO" && "$LIB" --show) 2>&1)
case "$SHOW" in
  *"zzgone-2"*"mode=worktree"*"$ROOT/wt-gone (gone)"*) PASS=$((PASS + 1)) ;;
  *) FAIL=$((FAIL + 1)); printf 'FAIL  --show lists a decision whose worktree is gone, marked gone: %s\n' "$SHOW" >&2 ;;
esac
case "$SHOW" in
  *sess-b*) FAIL=$((FAIL + 1)); printf 'FAIL  --show leaves out a reset decision: %s\n' "$SHOW" >&2 ;;
  *) PASS=$((PASS + 1)) ;;
esac
expect 1 "a session id that is not a file name is refused" ../x develop

# A bare repository's worktrees share one state file under the common dir
# (session_dir): a decision written from one worktree is listed from another.
git -c user.email=t@t -c user.name=t init -q -b main "$ROOT/bsrc"
git -C "$ROOT/bsrc" -c user.email=t@t -c user.name=t commit -q --allow-empty -m init
git clone -q --bare "$ROOT/bsrc" "$ROOT/b.git"
git -C "$ROOT/b.git" worktree add -q -b wa "$ROOT/b-wa" >/dev/null 2>&1
git -C "$ROOT/b.git" worktree add -q -b wb "$ROOT/b-wb" >/dev/null 2>&1
(cd "$ROOT/b-wa" && "$LIB" sess-bare worktree "bare layout") >/dev/null 2>&1
SHOW=$(cd "$ROOT/b-wb" && "$LIB" --show 2>&1)
case "$SHOW" in
  *"sess-bar"*"mode=worktree"*) PASS=$((PASS + 1)) ;;
  *) FAIL=$((FAIL + 1)); printf 'FAIL  --show in a bare repository lists a decision made in another worktree: %s\n' "$SHOW" >&2 ;;
esac

# --prompt (#847): the agent's own decision for one user prompt. It is no
# answer, so it neither blocks an answer nor replaces one.
expect 0 "a one-prompt decision is recorded"        sess-p develop "small change, not asked" --prompt p1
assert_eq p1 "$(field sess-p prompt)" "the prompt is recorded"
SHOWN=$(cd "$REPO" && "$LIB" --show)
case "$SHOWN" in *'small change, not asked (one prompt only)'*) R=yes ;; *) R=no ;; esac
assert_eq yes "$R" "--show says that it covers one prompt"
expect 0 "the next small change replaces it"        sess-p develop "small change, not asked" --prompt p2
assert_eq p2 "$(field sess-p prompt)" "the new prompt is recorded"
expect 0 "an answer with the other mode replaces it, no --reset" sess-p worktree
assert_eq worktree "$(field sess-p mode)" "the answer is recorded"
assert_eq "" "$(field sess-p prompt)" "the answer covers the session"
expect 1 "it does not replace a worktree answer"    sess-p develop "small change, not asked" --prompt p3
assert_eq worktree "$(field sess-p mode)" "the worktree answer stands"
expect 0 "a develop answer"                         sess-q develop
expect 0 "a small change after a develop answer"    sess-q develop "small change, not asked" --prompt p4
assert_eq "" "$(field sess-q prompt)" "the develop answer keeps covering the session"
expect 0 "a small change of its own session" sess-n worktree; run --reset sess-n; run --reset sess-p
run sess-n develop $'small change\nsecond line' --prompt p6
SHOWN=$(cd "$REPO" && "$LIB" --show)
case "$SHOWN" in *'one prompt only'*) R=yes ;; *) R=no ;; esac
assert_eq yes "$R" "a line break in the note does not turn it into an answer"
expect 1 "--prompt without an id"                   sess-r develop --prompt
expect 1 "--prompt with worktree"                   sess-r worktree --prompt p5

# --this-session (#825): a skill records the answer to its own question, with
# no block message to take the id from. The id is the one Claude Code gives
# the Bash tool, CLAUDE_CODE_SESSION_ID, the session_id the hooks receive.
(cd "$REPO" && CLAUDE_CODE_SESSION_ID=sess-env "$LIB" --this-session develop "feature-implement Step 0") >/dev/null 2>&1
assert_eq develop "$(field sess-env mode)" "--this-session records under CLAUDE_CODE_SESSION_ID"
assert_eq "feature-implement Step 0" "$(field sess-env note)" "--this-session keeps the note"
OUT=$( (cd "$REPO" && env -u CLAUDE_CODE_SESSION_ID "$LIB" --this-session develop) 2>&1)
RC=$?
assert_eq 1 "$RC" "--this-session without CLAUDE_CODE_SESSION_ID is refused"
case "$OUT" in *CLAUDE_CODE_SESSION_ID*) R=yes ;; *) R=no ;; esac
assert_eq yes "$R" "the refusal names CLAUDE_CODE_SESSION_ID"
(cd "$REPO" && CLAUDE_CODE_SESSION_ID=sess-env "$LIB" --this-session worktree) >/dev/null 2>&1
assert_eq develop "$(field sess-env mode)" "--this-session does not flip a recorded answer"

# --this-branch (#825): feature-implement's "Current branch" answer covers the
# main checkout's current branch only, and says so in a field of its own.
git -C "$REPO" symbolic-ref HEAD refs/heads/feat/x
(cd "$REPO" && CLAUDE_CODE_SESSION_ID=sess-br "$LIB" --this-session develop "feature-implement" --this-branch) >/dev/null 2>&1
assert_eq feat/x "$(field sess-br branch)" "--this-branch records the main checkout's branch"
assert_eq develop "$(field sess-br mode)" "--this-branch keeps the mode"
SHOWN=$(cd "$REPO" && "$LIB" --show)
case "$SHOWN" in *'sess-br'*'(branch feat/x only)'*) R=yes ;; *) R=no ;; esac
assert_eq yes "$R" "--show names the branch"
expect 1 "--this-branch with worktree is refused"   sess-bw worktree --this-branch
git -C "$REPO" symbolic-ref HEAD refs/heads/main
expect 0 "on another branch, a new answer replaces it, no --reset" sess-br worktree
assert_eq worktree "$(field sess-br mode)" "the new answer is recorded"
assert_eq "" "$(field sess-br branch)" "the new answer covers the session"
git -C "$REPO" -c user.email=t@t -c user.name=t commit -q --allow-empty -m detach-base
git -C "$REPO" checkout -q --detach
expect 1 "--this-branch on a detached HEAD is refused" sess-bd develop --this-branch
git -C "$REPO" checkout -q main

printf '\n%d passed, %d failed\n' "$PASS" "$FAIL"
[ "$FAIL" -eq 0 ]
