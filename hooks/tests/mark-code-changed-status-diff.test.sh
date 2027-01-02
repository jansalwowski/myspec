#!/usr/bin/env bash
# Bash writes found from the working tree, not the command text (#276):
# mark-code-changed.sh captures `git status` (and the changed files' blobs)
# at PreToolUse and records what changed by PostToolUse, alongside what the
# command scanner reads. Covers the issue's repro through the Stop gate, the
# forms the scanner cannot read, the files a call leaves alone, a checkout
# reached by `cd`, what stays out of reach (a gitignored file, a call without
# a tool_use_id, a tree too dirty to capture, a project that turns the diff
# off), another session's Bash call overlapping this one, and a read-only
# command, which skips the capture (#748).
#
# Usage: mark-code-changed-status-diff.test.sh [path-to-hook]

set -uo pipefail
# shellcheck source=lib/tests/parts.sh
. "$(cd "$(dirname "${BASH_SOURCE[0]}")/../../lib/tests" && pwd)/parts.sh"
parts "1 2 3" "$@"
# hooks/tests/no-jq-mark-code-changed.test.sh runs this suite again with jq hidden from the hook.
# shellcheck source=lib/tests/hide-jq.sh
. "$(cd "$(dirname "${BASH_SOURCE[0]}")/../../lib/tests" && pwd)/hide-jq.sh"
# shellcheck source=lib/tests/fewer-starts.sh
. "$(cd "$(dirname "${BASH_SOURCE[0]}")/../../lib/tests" && pwd)/fewer-starts.sh"
grep() { tgrep "$@"; }
hide_jq_from_hooks

HERE=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
MARK="${1:-$HERE/../mark-code-changed.sh}"
STOP="$HERE/../verify-before-stop.sh"
# The hooks find their lib through CLAUDE_PLUGIN_ROOT, as the harness exports it.
export CLAUDE_PLUGIN_ROOT="${CLAUDE_PLUGIN_ROOT:-$(cd "$(dirname "$MARK")/.." && pwd)}"

ROOT=$(cd "$(mktemp -d)" && pwd -P)
trap 'rm -rf "$ROOT"' EXIT
SID="sd-$$"
LEAK="/Users/alice/work/x"

PASS=0
FAIL=0
ok()   { PASS=$((PASS + 1)); }
fail() { FAIL=$((FAIL + 1)); printf 'FAIL  %s\n' "$1" >&2; }

REPO="$ROOT/repo"
STATE="$REPO/.claude/state/sessions"
# shellcheck source=lib/tests/state-events.sh
. "$(cd "$(dirname "${BASH_SOURCE[0]}")/../../lib/tests" && pwd)/state-events.sh"
mkdir -p "$REPO/docs" "$REPO/src"
git init -q -b main "$REPO"
git -C "$REPO" config user.email t@t
git -C "$REPO" config user.name t
printf '{"aiDir":".ai","frameworkVersion":"3.0.0"}\n' > "$REPO/.myspec.json"
printf '.claude/state/\nbuild/\n' > "$REPO/.gitignore"
printf 'one\n' > "$REPO/docs/kept.md"
printf 'export const a = 1\n' > "$REPO/src/a.ts"
git -C "$REPO" add -A
git -C "$REPO" commit -qm init

N=0
# mark <sid> <event> <command> [cwd] [tool_use_id]: the harness's call of the
# hook for a Bash command; the call id is CALL unless given ("" for none).
mark() {
  local sid_js cmd_js cwd_js id_js id="${5-$CALL}"
  json_enc sid_js "$1"; json_enc cmd_js "$3"; json_enc cwd_js "${4:-$REPO}"; json_enc id_js "$id"
  # A fork, not a new bash (fewer-starts.sh): the timed and the broken-awk case
  # below start the hook as the harness does.
  printf '{"hook_event_name":"%s","session_id":%s,"tool_name":"Bash","cwd":%s,"tool_input":{"command":%s}%s}' \
    "$2" "$sid_js" "$cwd_js" "$cmd_js" "${id:+,\"tool_use_id\":$id_js}" | in_fork "$MARK" >/dev/null 2>&1
}

# bashcall <sid> <command> [cwd] [tool_use_id]: PreToolUse, the command,
# PostToolUse, as the harness runs a Bash call.
bashcall() {
  N=$((N + 1))
  CALL="toolu_$N"
  mark "$1" PreToolUse "$2" "${3:-$REPO}" "${4-$CALL}"
  (cd "${3:-$REPO}" && eval "$2") >/dev/null 2>&1
  mark "$1" PostToolUse "$2" "${3:-$REPO}" "${4-$CALL}"
}

# written <sid> -> the session's write events as `<kind> <rel>` lines.
written() {
  state_events "$STATE/$1.tsv" | jq -r 'select(.t == "write") | "\(.kind) \(.rel)"' | LC_ALL=C sort -u | tr '\n' ','
}
has() { case ",$(written "$1")" in *",$2,"*) return 0 ;; esac; return 1; }

stop() { jq -nc --arg s "$1" --arg c "$REPO" '{session_id: $s, cwd: $c}' | bash "$STOP" 2>/dev/null; }
decision() { printf '%s' "$1" | jq -r '.decision // "none"' 2>/dev/null; }

# captured <command>: 0 when PreToolUse left a capture for the call (and a
# start in the call log); PostToolUse then closes it.
captured() {
  local rc=1
  N=$((N + 1)); CALL="toolu_$N"
  mark "$SID-ro" PreToolUse "$1"
  [ -f "$STATE/$SID-ro.bash/$CALL.0" ] && grep -q " start $SID-ro $CALL " "$STATE/bash-calls.log" && rc=0
  mark "$SID-ro" PostToolUse "$1"
  return "$rc"
}

WT="$ROOT/wt"
git -C "$REPO" worktree add -q -b wt "$WT"
LOG="$STATE/bash-calls.log"

logline() { printf '%s %s %s %s\n' "${4:-$(date +%s)}" "$1" "$2" "$3" >> "$LOG"; }

if part 1; then
# --- the issue's repro: a variable path, caught at Stop -----------------------
bashcall "$SID-1" "f=docs/a.md; printf 'see $LEAK\n' >> \"\$f\""
has "$SID-1" "file docs/a.md" && ok || fail "a write to a variable path is recorded (got: $(written "$SID-1"))"
OUT=$(stop "$SID-1")
[ "$(decision "$OUT")" = block ] && ok || fail "a leak written through a variable path blocks the stop (got: ${OUT:0:200})"
case "$OUT" in *docs/a.md*) ok ;; *) fail "the block names docs/a.md" ;; esac
rm -f "$REPO/docs/a.md"

# --- an interpreter's write, and a code file --------------------------------------
bashcall "$SID-2" "awk 'BEGIN { print \"export const b = 2\" > \"src/b.ts\" }'"
has "$SID-2" "code src/b.ts" && ok || fail "a file awk writes is a code write (got: $(written "$SID-2"))"
[ -f "$STATE/$SID-2.md" ] && ok || fail "a code write found by the diff opens the session log"
git -C "$REPO" add src/b.ts && git -C "$REPO" commit -qm b

# --- written and committed in the same call (#977) ---------------------------------
printf '{"checks":[{"name":"red","command":"echo broken; exit 1","required":true}]}\n' > "$REPO/.claude/verification.json"
bashcall "$SID-c1" "f=src/a.ts; printf 'export const c = 3\n' >> \"\$f\"; git commit -qm c -- src/a.ts"
[ "$(git -C "$REPO" log -1 --format=%s)" = c ] || fail "fixture: the call committed"
[ "$(written "$SID-c1")" = "code src/a.ts," ] && ok || fail "a file written and committed in one call is a write (got: $(written "$SID-c1"))"
OUT=$(stop "$SID-c1")
[ "$(decision "$OUT")" = block ] && ok || fail "the stop after it runs the checks (got: ${OUT:0:200})"
rm -f "$REPO/.claude/verification.json"
bashcall "$SID-c2" "f=docs/leak.md; printf 'see $LEAK\n' > \"\$f\"; git add docs/leak.md; git commit -qm leak"
OUT=$(stop "$SID-c2")
[ "$(decision "$OUT")" = block ] && ok || fail "a leak written and committed in one call blocks the stop (got: ${OUT:0:200})"
printf 'old %s\n' "$LEAK" > "$REPO/docs/leak.md"; git -C "$REPO" commit -qam "an old leak"
bashcall "$SID-c3" "f=docs/leak.md; printf 'clean\n' >> \"\$f\"; git commit -qam clean"
has "$SID-c3" "file docs/leak.md" && ok || fail "a committed doc edit is a write (got: $(written "$SID-c3"))"
OUT=$(stop "$SID-c3")
[ "$(decision "$OUT")" = approve ] && ok || fail "a leak committed before the call is not this call's (got: ${OUT:0:200})"
git -C "$REPO" rm -q docs/leak.md; git -C "$REPO" commit -qm "no leak"
printf 'old %s\n' "$LEAK" > "$REPO/docs/leak2.md"; git -C "$REPO" add docs/leak2.md; git -C "$REPO" commit -qm "an old leak"
bashcall "$SID-c4" "git reset -q --soft HEAD~1; git commit -qm squash"
[ -z "$(written "$SID-c4")" ] && ok || fail "a squash of older commits writes nothing (got: $(written "$SID-c4"))"
OUT=$(stop "$SID-c4")
[ "$(decision "$OUT")" = approve ] && ok || fail "a leak in a squashed older commit is not this call's (got: ${OUT:0:200})"
git -C "$REPO" rm -q docs/leak2.md; git -C "$REPO" commit -qm "no leak 2"

# --- what a call leaves alone is not its write --------------------------------------
printf 'other session, uncommitted\n' >> "$REPO/docs/kept.md"
printf 'untracked before\n' > "$REPO/docs/before.md"
bashcall "$SID-3" "ls docs; git add docs/before.md"
[ -z "$(written "$SID-3")" ] && ok || fail "files dirty before the call and unchanged by it are not written (got: $(written "$SID-3"))"
bashcall "$SID-3" "f=docs/kept.md; printf 'clean line\n' >> \"\$f\""
[ "$(written "$SID-3")" = "file docs/kept.md," ] && ok || fail "a dirty file written again is recorded (got: $(written "$SID-3"))"
printf 'old %s\n' "$LEAK" >> "$REPO/docs/before.md"
bashcall "$SID-4" "f=docs/before.md; printf 'clean line\n' >> \"\$f\""
OUT=$(stop "$SID-4")
[ "$(decision "$OUT")" = approve ] && ok || fail "an uncommitted leak from before the call is not this call's (got: ${OUT:0:200})"
git -C "$REPO" checkout -q -- docs/kept.md
git -C "$REPO" rm -q -f --cached docs/before.md
rm -f "$REPO/docs/before.md"

# --- a deletion -------------------------------------------------------------------
bashcall "$SID-5" "f=src/b.ts; rm \"\$f\""
has "$SID-5" "code src/b.ts" && ok || fail "a deleted code file is a code write (got: $(written "$SID-5"))"
git -C "$REPO" checkout -q -- src/b.ts

# --- the capture lives for the call only -----------------------------------------
ls "$STATE/$SID-5.bash/$CALL".* >/dev/null 2>&1 && fail "the capture is gone after PostToolUse" || ok
grep -q " end $SID-5 $CALL\$" <<< "$(tail -1 "$STATE/bash-calls.log")" && ok || fail "the call's end is in the call log"

# --- a linked worktree reached by cd ------------------------------------------------
bashcall "$SID-6" "cd \"$WT\" && f=docs/w.md && printf 'w\n' > \"\$f\""
state_events "$STATE/$SID-6.tsv" | jq -e --arg r "$WT" 'select(.t == "write" and .root == $r and .rel == "docs/w.md")' >/dev/null 2>&1 \
  && ok || fail "a write in a worktree a literal cd reaches is recorded under its root"

# --- out of reach -----------------------------------------------------------------
mkdir -p "$REPO/build"
bashcall "$SID-7" "f=build/out.ts; printf 'x\n' > \"\$f\""
[ -z "$(written "$SID-7")" ] && ok || fail "a gitignored file never shows in git status (got: $(written "$SID-7"))"
bashcall "$SID-7" "printf 'x\n' > build/out.ts"
has "$SID-7" "code build/out.ts" && ok || fail "the scanner still records a gitignored file it can read"
bashcall "$SID-8" "f=docs/n.md; printf 'n\n' > \"\$f\"" "$REPO" ""
[ -z "$(written "$SID-8")" ] && ok || fail "without a tool_use_id there is no diff (got: $(written "$SID-8"))"
rm -f "$REPO/docs/n.md"
for i in 1 2 3; do printf 'u\n' > "$REPO/u$i.txt"; done
STATUS_DIFF_MAX=2 bashcall "$SID-9" "f=docs/n.md; printf 'n\n' > \"\$f\""
[ -z "$(written "$SID-9")" ] && ok || fail "a tree above STATUS_DIFF_MAX is not diffed (got: $(written "$SID-9"))"
rm -f "$REPO"/u?.txt "$REPO/docs/n.md"

# --- a project that turns the status diff off -------------------------------------
cp "$REPO/.myspec.json" "$ROOT/myspec.json.bak"
printf '{"aiDir":".ai","frameworkVersion":"3.0.0","hooks":{"markCodeChanged":{"statusDiff":false}}}\n' > "$REPO/.myspec.json"
bashcall "$SID-18" "f=docs/n.md; printf 'n\n' > \"\$f\"; printf 'm\n' > docs/m.md"
[ "$(written "$SID-18")" = "file docs/m.md," ] && ok \
  || fail "hooks.markCodeChanged.statusDiff false leaves the scanner's targets only (got: $(written "$SID-18"))"
grep -q " $SID-18 " "$STATE/bash-calls.log" 2>/dev/null && fail "a call with the status diff off is not in the call log" || ok
ls "$STATE/$SID-18.bash/$CALL".* >/dev/null 2>&1 && fail "a call with the status diff off leaves no capture" || ok
cp "$ROOT/myspec.json.bak" "$REPO/.myspec.json"
rm -f "$REPO/docs/n.md" "$REPO/docs/m.md"

# --- another session's Bash call overlapping this one ---------------------------------
# Open when this call starts.
logline start other toolu_open
bashcall "$SID-10" "f=docs/o.md; printf 'o\n' > \"\$f\"; printf 'p\n' > docs/p.md"
[ "$(written "$SID-10")" = "file docs/p.md," ] && ok \
  || fail "while another session's call is open only the scanner's targets count (got: $(written "$SID-10"))"
logline end other toolu_open
rm -f "$REPO/docs/o.md" "$REPO/docs/p.md"
# Started and ended while this call ran.
N=$((N + 1)); CALL="toolu_$N"
CMD="f=docs/o.md; printf 'o\n' > \"\$f\""
mark "$SID-11" PreToolUse "$CMD"
(cd "$REPO" && eval "$CMD")
logline start other toolu_inside
logline end other toolu_inside
mark "$SID-11" PostToolUse "$CMD"
[ -z "$(written "$SID-11")" ] && ok || fail "another session's call inside this one blocks the diff (got: $(written "$SID-11"))"
rm -f "$REPO/docs/o.md"
# Ended before this call started, in the same second: the log orders it.
logline start other toolu_before
logline end other toolu_before
bashcall "$SID-12" "f=docs/o.md; printf 'o\n' > \"\$f\""
has "$SID-12" "file docs/o.md" && ok || fail "a call that ended before this one started does not overlap (got: $(written "$SID-12"))"
rm -f "$REPO/docs/o.md"
# Opened over 15 minutes ago and never ended: a call that died.
logline start other toolu_dead "$(( $(date +%s) - 3600 ))"
bashcall "$SID-13" "f=docs/o.md; printf 'o\n' > \"\$f\""
has "$SID-13" "file docs/o.md" && ok || fail "a call open for over 15 minutes is ignored (got: $(written "$SID-13"))"
rm -f "$REPO/docs/o.md"
# A subagent of the same session: its calls are the session's own.
logline start "$SID-14" toolu_sub
bashcall "$SID-14" "f=docs/o.md; printf 'o\n' > \"\$f\""
has "$SID-14" "file docs/o.md" && ok || fail "the session's own open call does not block its diff (got: $(written "$SID-14"))"
rm -f "$REPO/docs/o.md"
# This call's start is not in the log (rotated twice, removed): nothing can be told.
N=$((N + 1)); CALL="toolu_$N"
mark "$SID-15" PreToolUse "$CMD"
(cd "$REPO" && eval "$CMD")
rm -f "$LOG"
mark "$SID-15" PostToolUse "$CMD"
[ -z "$(written "$SID-15")" ] && ok || fail "a call whose start is not in the log is not diffed (got: $(written "$SID-15"))"
rm -f "$REPO/docs/o.md"
# The log rotates past 256 KiB, and a call started before the rotation is still found.
N=$((N + 1)); CALL="toolu_$N"
mark "$SID-16" PreToolUse "$CMD"
(cd "$REPO" && eval "$CMD")
mv "$LOG" "$LOG.old"
mark "$SID-16" PostToolUse "$CMD"
has "$SID-16" "file docs/o.md" && ok || fail "a call whose start was rotated to bash-calls.log.old is still diffed (got: $(written "$SID-16"))"
rm -f "$REPO/docs/o.md"
head -c 300000 /dev/zero | tr '\0' 'x' > "$LOG"
mkdir -p "$STATE/$SID-17.bash"
: > "$STATE/$SID-17.bash/toolu_stale.0"
touch -t 200001010000 "$STATE/$SID-17.bash/toolu_stale.0"
: > "$STATE/$SID-17.bash/toolu_fresh.0"
# A command that may write: a read-only one is not captured, so starts nothing (#748).
bashcall "$SID-17" "sh -c true"
[ "$(wc -l < "$LOG" | tr -d ' ')" = 2 ] && ok || fail "a log past 256 KiB is rotated at the next start"
[ ! -e "$STATE/$SID-17.bash/toolu_stale.0" ] && ok || fail "the rotation sweeps a capture older than an hour"
[ -e "$STATE/$SID-17.bash/toolu_fresh.0" ] && ok || fail "the rotation keeps a younger capture"
fi  # part 1

if part 2; then
# --- an overlapping call in another checkout (#978) ----------------------------------
# A start line lists the checkouts its call reaches, and only an overlap in the
# same one drops the diff. The other session's calls go through the hook too,
# so the test reads the lines the hook writes. "$WT" is a linked worktree of
# "$REPO"; the third checkout has a space and a % in its path.
WT2="$ROOT/w t%2"
git -C "$REPO" worktree add -q -b wt2 "$WT2"
PYW="f=docs/o.md; printf 'o\n' > \"\$f\""
# overlap <sid> <cwd> <command> <other's cwd> <other's command>: runs the
# command while a call of another session is open, then closes that one.
overlap() {
  mark "$1-other" PreToolUse "$5" "$4" "toolu_o$1"
  bashcall "$1" "$3" "$2"
  mark "$1-other" PostToolUse "$5" "$4" "toolu_o$1"
}
wrote_in() { state_events "$STATE/$1.tsv" 2>/dev/null | jq -e --arg r "$2" 'select(.t == "write" and .root == $r and .rel == "docs/o.md")' >/dev/null 2>&1; }
clean_o() { rm -f "$REPO/docs/o.md" "$WT/docs/o.md" "$WT2/docs/o.md"; }

overlap "$SID-20" "$WT" "$PYW" "$REPO" "npm test"
wrote_in "$SID-20" "$WT" && ok || fail "a call open in the main checkout does not drop a worktree's diff"
clean_o
overlap "$SID-21" "$REPO" "$PYW" "$WT" "npm test"
wrote_in "$SID-21" "$REPO" && ok || fail "a call open in a worktree does not drop the main checkout's diff"
clean_o
overlap "$SID-22" "$WT2" "$PYW" "$WT" "npm test"
wrote_in "$SID-22" "$WT2" && ok || fail "a call open in another worktree does not drop the diff (a path with a space and a %)"
clean_o
overlap "$SID-23" "$WT2" "$PYW" "$WT2" "npm test"
wrote_in "$SID-23" "$WT2" && fail "a call open in the same worktree still drops the diff" || ok
clean_o
overlap "$SID-24" "$WT" "$PYW" "$REPO" "cd $WT && npm test"
wrote_in "$SID-24" "$WT" && fail "a call that reaches the worktree by cd drops its diff" || ok
clean_o
overlap "$SID-25" "$WT" "$PYW" "$REPO" "cd \"\$X\" && npm test"
wrote_in "$SID-25" "$WT" && fail "a call whose cd cannot be resolved may be anywhere, so it drops the diff" || ok
clean_o
# A cd the scan does not follow at all: the call may be anywhere.
while IFS= read -r c; do
  N=$((N + 1)); CALL="toolu_$N"
  mark "$SID-any" PreToolUse "$c"
  grep -q " start $SID-any $CALL .*\*\$" "$LOG" && ok || fail "a cd the scan does not follow may go anywhere: $c"
  mark "$SID-any" PostToolUse "$c"
done <<EOF
pushd $WT && npm test
if cd $WT; then npm test; fi
if cd $WT; then npm test > /tmp/log; fi
! cd $WT || npm test
while cd $WT; do npm test; done
bash -c 'cd $WT && npm test'
eval "cd $WT && npm test"
command cd $WT && npm test
builtin cd $WT && npm test
\\cd $WT && npm test
'cd' $WT && npm test
EOF
while IFS= read -r c; do
  N=$((N + 1)); CALL="toolu_$N"
  mark "$SID-any" PreToolUse "$c"
  grep -q " start $SID-any $CALL .*\*\$" "$LOG" && fail "no cd, or one the scan follows, does not mean anywhere: $c" || ok
  mark "$SID-any" PostToolUse "$c"
done <<EOF
cd $WT && npm test
npm run cd-build
./cd.sh
npm test --cd=1
EOF
# The start is logged before the first capture: a call of another session that
# ends between the two would otherwise see no overlap.
mkdir -p "$ROOT/ordergit"
cat > "$ROOT/ordergit/git" <<GIT
#!/bin/sh
case "\$*" in *status*) grep -q " start $SID-31 " "$LOG" || : > "$ROOT/late" ;; esac
[ "\$1" != -C ] || : > "$ROOT/ran"
exec "$(command -v git)" "\$@"
GIT
chmod +x "$ROOT/ordergit/git"
PATH="$ROOT/ordergit:$PATH" mark "$SID-31" PreToolUse "npm test" "$REPO" toolu_o31
mark "$SID-31" PostToolUse "npm test" "$REPO" toolu_o31
[ -e "$ROOT/ran" ] && [ ! -e "$ROOT/late" ] && ok || fail "the start line is written before the first capture"
# A failed scan (#883) cannot say where the call goes. A plain `npm test` needs no awk.
# shellcheck source=lib/tests/failing-tool.sh
. "$CLAUDE_PLUGIN_ROOT/lib/tests/failing-tool.sh"
failing_tool "$ROOT/no-scan-awk" awk MAXLVL
PATH="$ROOT/no-scan-awk:$PATH" mark "$SID-30-other" PreToolUse "npm test | cat" "$REPO" toolu_o30
bashcall "$SID-30" "$PYW" "$WT"
mark "$SID-30-other" PostToolUse "npm test" "$REPO" toolu_o30
wrote_in "$SID-30" "$WT" && fail "a call whose scan failed may be anywhere, so it drops the diff" || ok
clean_o
# Both sessions sit in the main checkout and each goes to its own worktree:
# the shared one is dropped, the call's own worktree is not.
overlap "$SID-26" "$REPO" "f=docs/o.md; printf 'o\n' > \"\$f\"; cd $WT && printf 'o\n' > \"\$f\"" "$REPO" "cd '$WT2' && npm test"
wrote_in "$SID-26" "$WT" && ok || fail "only the shared checkout's diff is dropped: the worktree's is kept"
wrote_in "$SID-26" "$REPO" && fail "only the shared checkout's diff is dropped: the main checkout's is" || ok
clean_o
# A call started and ended inside this one, in another checkout and in this one.
for c in "$REPO" "$WT"; do
  N=$((N + 1)); CALL="toolu_$N"
  mark "$SID-27$N" PreToolUse "$PYW" "$WT"
  (cd "$WT" && eval "$PYW")
  mark "$SID-27$N-other" PreToolUse "npm test" "$c" "toolu_i$N"
  mark "$SID-27$N-other" PostToolUse "npm test" "$c" "toolu_i$N"
  mark "$SID-27$N" PostToolUse "$PYW" "$WT"
  if [ "$c" = "$REPO" ]; then
    wrote_in "$SID-27$N" "$WT" && ok || fail "a call inside this one, in another checkout, does not drop the diff"
  else
    wrote_in "$SID-27$N" "$WT" && fail "a call inside this one, in the same checkout, drops the diff" || ok
  fi
  clean_o
done
# A start line without checkouts, as an older version wrote it, counts everywhere.
logline start other toolu_old
bashcall "$SID-28" "$PYW" "$WT"
wrote_in "$SID-28" "$WT" && fail "a start line without checkouts drops the diff" || ok
logline end other toolu_old
clean_o
# An awk that fails tells nothing, so the diff is dropped, not trusted.
N=$((N + 1)); CALL="toolu_$N"
mark "$SID-29" PreToolUse "$PYW" "$WT"
(cd "$WT" && eval "$PYW")
failing_tool "$ROOT/no-overlap-awk" awk 'now - 900'
PATH="$ROOT/no-overlap-awk:$PATH" mark "$SID-29" PostToolUse "$PYW" "$WT"
wrote_in "$SID-29" "$WT" && fail "a call log that cannot be read drops the diff" || ok
clean_o
fi  # part 2

if part 3; then
# --- a command that cannot write skips the capture (#748) ----------------------------
# Two `git status` scans per Bash call cost a large tree 0.2 s or more. A call
# whose every segment is an allowlisted read-only command, with no redirect
# but to /dev/null or a descriptor and nothing the shell expands, is not
# captured; PostToolUse then finds no capture and has nothing to diff.
bashcall "$SID-ro" "printf 'r\n' > docs/ro.md"
rm -f "$REPO/docs/ro.md"

while IFS= read -r c; do
  captured "$c" && fail "a read-only command is not captured: $c" || ok
done <<'EOF'
ls -la
cat docs/kept.md
head -5 docs/kept.md | wc -l
tail -n 2 docs/kept.md
grep -rn one docs 2>/dev/null
grep -E 'one$' docs/kept.md
grep 'a>b' docs/kept.md
rg one docs
git status --short
git log --oneline -3
git diff --stat
git show --stat HEAD
git rev-parse --show-toplevel
git -C docs status
git --no-pager log -1
git branch --show-current
git branch -a
git ls-files src
find docs -name '*.md' -type f
cd docs && ls
ls > /dev/null 2>&1
ls >/dev/null 2>/dev/null
ls &>/dev/null
echo hi >&2
( ls; pwd )
jq . .myspec.json
stat docs/kept.md
wc -l docs/kept.md src/a.ts
which git
echo done
EOF
while IFS= read -r c; do
  captured "$c" && ok || fail "a command that may write is still captured: $c"
done <<'EOF'
ls > out.txt
ls >> out.txt
ls >| out.txt
ls 2> err.txt
ls &> out.txt
echo x >& out.txt
cat <> out.txt
ls | tee out.txt
ls; touch out.txt
ls && rm -f out.txt
sed -i s/one/two/ docs/kept.md
sort -o out.txt docs/kept.md
git diff --output=out.txt
git diff --output out.txt
git log -p --output=out.txt
git log --ext-diff -p
git -c alias.st=status st
git -c diff.external=./x diff
git --git-dir=.git status
git branch newb
git checkout -q main
git stash list
find . -name x -delete
find . -name x -exec rm {} +
find . -name x -execdir rm {} +
find . -name x -ok rm {} ;
find . -fprint out.txt
find . '-delete' -name x
find . \-delete -name x
find . *
git diff *
rg --pre ./x one
rg --pre=./x one
ls | xargs touch
xargs rm < docs/kept.md
bash -c 'ls'
sh -c ls
eval ls
(ls > out.txt)
{ ls; } > out.txt
cd docs && printf x > y.md
FOO=1 ls
GIT_EXTERNAL_DIFF=./x git diff
sudo ls
command ls
env ls
time ls
npm test
make
./script.sh
/bin/ls
cat $(echo docs/kept.md)
cat `echo docs/kept.md`
echo "$(touch out.txt)"
ls $HOME
find . "$X"
cat <(touch out.txt)
diff <(ls) >(cat)
python3 -c 'print(1)'
awk '{print > "out.txt"}' docs/kept.md
EOF
captured "ls
touch out.txt" && ok || fail "a command on a later line is still captured"
captured "cat <<X
\$(touch out.txt)
X" && ok || fail "a heredoc, whose body the shell expands, is still captured"
# A redirect followed by a blank other than space or tab (CR from pasted
# CRLF text, a no-break space) once looped forever in the read-only check.
# It must return, and take the capture as for any command it does not judge.
for c in "ls >"$'\r'"/dev/null" "ls >"$'\xc2\xa0'"/dev/null"; do
  N=$((N + 1)); CALL="toolu_$N"
  start=$SECONDS
  jq -nc --arg s "$SID-ro" --arg cmd "$c" --arg c "$REPO" --arg id "$CALL" \
    '{hook_event_name: "PreToolUse", session_id: $s, tool_name: "Bash", cwd: $c, tool_input: {command: $cmd}, tool_use_id: $id}' \
    | perl -e 'alarm shift; exec @ARGV' 20 bash "$MARK" >/dev/null 2>&1
  [ $((SECONDS - start)) -lt 20 ] && ok || fail "a redirect before an odd blank returns: $(printf '%q' "$c")"
  [ -f "$STATE/$SID-ro.bash/$CALL.0" ] && ok || fail "a redirect before an odd blank is still captured: $(printf '%q' "$c")"
  mark "$SID-ro" PostToolUse "$c"
done
rm -f "$REPO/out.txt" "$REPO/err.txt" "$REPO/docs/y.md"
git -C "$REPO" checkout -q -- docs/kept.md
fi  # part 3

if part 1; then
# --- a command scan that fails (#883) --------------------------------------------
# When lib/command-scan.sh's awk fails, the scanner names no target and the
# read-only check cannot vouch for the command: the status diff takes it, and
# the hook says on stderr why the scanner recorded nothing.
# shellcheck source=lib/tests/failing-tool.sh
. "$CLAUDE_PLUGIN_ROOT/lib/tests/failing-tool.sh"
failing_tool "$ROOT/broken-awk" awk MAXLVL
PATH="$ROOT/broken-awk:$PATH" captured "head -5 docs/kept.md | wc -l" && ok || fail "a failed scan takes the capture"
PATH="$ROOT/broken-awk:$PATH" bashcall "$SID-883" "printf 'f\n' > docs/broken.md; true"
has "$SID-883" "file docs/broken.md" && ok || fail "a failed scan still records the write through the status diff (got: $(written "$SID-883"))"
err=$(jq -nc --arg s "$SID-883" --arg c "$REPO" '{hook_event_name: "PostToolUse", session_id: $s, tool_name: "Bash", cwd: $c, tool_input: {command: "ls | head"}}' \
  | PATH="$ROOT/broken-awk:$PATH" bash "$MARK" 2>&1 >/dev/null)
case "$err" in *'mark-code-changed: '*'could not read'*) ok ;; *) fail "a failed scan warns on stderr (got: $err)" ;; esac
rm -f "$REPO/docs/broken.md"
fi  # part 1

printf '\n%d passed, %d failed\n' "$PASS" "$FAIL"
[ "$FAIL" -eq 0 ]
