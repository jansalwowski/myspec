#!/usr/bin/env bash
# Tests for implement-state.sh: feature-implement's run-state directory.
#
# The properties under test: init creates the directory, prints its absolute
# path and makes git ignore it (once, and not at all when a .gitignore already
# does); stamp appends one "<stage> <epoch>" line per call; phase-start
# stamps implement and prints HEAD; timing turns the stamps into the progress
# note's durations; task writes one task's plan section; put stores a file the
# model wrote, from a linked worktree too (#908); probe-run hands out
# run-1, run-2, ... under .myspec/probes/ without reusing one, and demo-pids
# lists the live demo.pids files, old location included; every checkout of a repository gets
# the main checkout's state (#441), and a state directory left in a linked
# worktree by an older version moves there, from whichever checkout runs
# first; a linked worktree gets a link to the state, which its removal does
# not follow; a bad argument or a directory outside git creates nothing.
#
# Usage: implement-state.test.sh [path-to-script]

set -uo pipefail

HERE=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
SCRIPT="${1:-$HERE/../implement-state.sh}"
[ -x "$SCRIPT" ] || { echo "FATAL: script not executable: $SCRIPT" >&2; exit 1; }

ROOT=$(mktemp -d)
trap 'rm -rf "$ROOT"' EXIT
pass=0 fail=0
ok() { pass=$((pass + 1)); echo "ok   $1"; }
nok() { fail=$((fail + 1)); echo "FAIL $1"; [ -n "${2:-}" ] && printf '%s\n' "$2" | sed 's/^/     /'; }
expect_eq() { if [ "$2" = "$3" ]; then ok "$1"; else nok "$1" "expected: [$3]"$'\n'"actual:   [$2]"; fi; }

REPO="$ROOT/repo"
mkdir -p "$REPO"
git -C "$REPO" init -q -b main
git -C "$REPO" -c user.email=t@t -c user.name=t commit -q --allow-empty -m init
REPO=$(cd "$REPO" && pwd -P)
excluded() { grep -cxF '.claude/state/' "$REPO/.git/info/exclude" 2>/dev/null || true; }

echo "# init"
out=$(cd "$REPO/" && "$SCRIPT" init invoice-due-dates)
expect_eq "prints the absolute state path" "$out" "$REPO/.claude/state/implement/invoice-due-dates"
[ -d "$out" ] && ok "creates the directory" || nok "creates the directory"
expect_eq "adds .claude/state/ to info/exclude" "$(excluded)" 1
git -C "$REPO" check-ignore -q "$out" && ok "git now ignores the state directory" || nok "git now ignores the state directory"
(cd "$REPO" && "$SCRIPT" init invoice-due-dates >/dev/null)
expect_eq "a second init adds no second exclude line" "$(excluded)" 1
mkdir -p "$REPO/app"
expect_eq "from a subdirectory: the checkout's toplevel" "$(cd "$REPO/app" && "$SCRIPT" init invoice-due-dates)" "$REPO/.claude/state/implement/invoice-due-dates"

echo "# init where a .gitignore already ignores .claude/state/"
G="$ROOT/ignored"
mkdir -p "$G" && git -C "$G" init -q -b main && printf '.claude/state/\n' > "$G/.gitignore"
(cd "$G" && "$SCRIPT" init f >/dev/null)
expect_eq "no info/exclude line when .gitignore already covers it" "$(grep -cxF '.claude/state/' "$G/.git/info/exclude" 2>/dev/null || true)" 0

echo "# stamp"
(cd "$REPO" && "$SCRIPT" stamp invoice-due-dates 1 implement && "$SCRIPT" stamp invoice-due-dates 1 barrier)
T="$REPO/.claude/state/implement/invoice-due-dates/phase-1.times"
expect_eq "one line per stamp, in order" "$(cut -d' ' -f1 "$T" | tr '\n' ' ')" "implement barrier "
if grep -qE '^implement [0-9]{9,}$' "$T"; then ok "each line carries epoch seconds"; else nok "each line carries epoch seconds" "$(cat "$T")"; fi
(cd "$REPO" && "$SCRIPT" stamp invoice-due-dates 3a review)
[ -f "$REPO/.claude/state/implement/invoice-due-dates/phase-3a.times" ] && ok "a phase id with a letter (3a) is valid" || nok "a phase id with a letter (3a) is valid"

echo "# phase-start"
ps=$(cd "$REPO" && "$SCRIPT" phase-start invoice-due-dates 7)
expect_eq "prints HEAD's sha" "$ps" "$(git -C "$REPO" rev-parse HEAD)"
expect_eq "stamps implement" "$(cut -d' ' -f1 "$REPO/.claude/state/implement/invoice-due-dates/phase-7.times")" "implement"

echo "# timing"
TD="$REPO/.claude/state/implement/invoice-due-dates"
printf '%s\n' 'implement 1000' 'barrier 2020' 'review 2380' 'fix-1 2920' 'fix-2 3100' 'done 3460' > "$TD/phase-8.times"
expect_eq "every stage, fix rounds summed" "$(cd "$REPO" && "$SCRIPT" timing invoice-due-dates 8)" "41m (implement 17m · barrier 6m · review 9m · fixes 2 rounds 9m)"
printf '%s\n' 'implement 0' 'review 600' 'done 900' > "$TD/phase-9.times"
expect_eq "no barrier stamp shows ?, no fix stamp drops the fixes part" "$(cd "$REPO" && "$SCRIPT" timing invoice-due-dates 9)" "15m (implement 10m · barrier ? · review 5m)"
printf '%s\n' 'implement 0' 'barrier 60' 'review 120' 'fix-1 180' > "$TD/phase-10.times"
expect_eq "no done stamp: the open stage and the total are ?" "$(cd "$REPO" && "$SCRIPT" timing invoice-due-dates 10)" "? (implement 1m · barrier 1m · review 1m · fixes 1 round ?)"
if (cd "$REPO" && "$SCRIPT" timing invoice-due-dates 11 >/dev/null 2>&1); then nok "a phase with no stamps exits 1"; else ok "a phase with no stamps exits 1"; fi

echo "# finding and stages (#591)"
(cd "$REPO" && "$SCRIPT" finding invoice-due-dates 1 verify:important check:minor check:rejected && "$SCRIPT" finding invoice-due-dates final holistic:critical implement-review:minor)
SL="$TD/stages.log"
expect_eq "one line per finding: phase stage severity" "$(cut -d' ' -f1-3 "$SL" | tr '\n' ',')" "1 verify important,1 check minor,1 check rejected,final holistic critical,final implement-review minor,"
if grep -qE '^1 verify important [0-9]{9,}$' "$SL"; then ok "each line carries epoch seconds"; else nok "each line carries epoch seconds" "$(cat "$SL")"; fi
(cd "$REPO" && "$SCRIPT" finding invoice-due-dates 2 phase-review:important phase-review:minor check:important)
expected=$(printf '%s\n' \
  'stage            critical important minor rejected unjudged' \
  'verify                  0         1     0        0        0' \
  'check                   0         1     1        1        0' \
  'phase-review            0         1     1        0        0' \
  'holistic                1         0     0        0        0' \
  'implement-review        0         0     1        0        0')
expect_eq "stages: counts per stage in pipeline order, unused stages left out" "$(cd "$REPO" && "$SCRIPT" stages invoice-due-dates)" "$expected"
echo "# check lens stages (#675)"
(cd "$REPO" && "$SCRIPT" finding invoice-due-dates 3 lens-ux-state:important lens-slop:rejected lens-ux-state:minor)
expect_eq "lens stages are logged under their own name" "$(tail -3 "$SL" | cut -d' ' -f1-3 | tr '\n' ',')" "3 lens-ux-state important,3 lens-slop rejected,3 lens-ux-state minor,"
expected=$(printf '%s\n' \
  'stage            critical important minor rejected unjudged' \
  'verify                  0         1     0        0        0' \
  'check                   0         1     1        1        0' \
  'lens-ux-state           0         1     1        0        0' \
  'lens-slop               0         0     0        1        0' \
  'phase-review            0         1     1        0        0' \
  'holistic                1         0     0        0        0' \
  'implement-review        0         0     1        0        0')
expect_eq "stages: lens stages follow check, in first-logged order" "$(cd "$REPO" && "$SCRIPT" stages invoice-due-dates)" "$expected"
(cd "$REPO" && "$SCRIPT" finding long-lens 1 lens-front-pr-correctness:important verify:minor)
expected=$(printf '%s\n' \
  'stage                     critical important minor rejected unjudged' \
  'verify                           0         0     1        0        0' \
  'lens-front-pr-correctness        0         1     0        0        0')
expect_eq "stages: a long lens name widens the stage column" "$(cd "$REPO" && "$SCRIPT" stages long-lens)" "$expected"
before=$(wc -l < "$SL")
for bad in "verify" "review:important" "verify:major" "verify:important:x" "../x:minor" "lens-:minor" "lens-Ux:minor" "lens-a/b:minor" "lens:minor"; do
  if (cd "$REPO" && "$SCRIPT" finding invoice-due-dates 1 check:minor "$bad" >/dev/null 2>&1); then nok "finding rejects: $bad"; else ok "finding rejects: $bad"; fi
done
expect_eq "a rejected call appends nothing, not even its valid pairs" "$(wc -l < "$SL")" "$before"
if (cd "$REPO" && "$SCRIPT" stages no-such-feature >/dev/null 2>&1); then nok "stages with no log exits 1"; else ok "stages with no log exits 1"; fi

echo "# probe-run"
r1=$(cd "$REPO" && "$SCRIPT" probe-run invoice-due-dates 1)
r2=$(cd "$REPO" && "$SCRIPT" probe-run invoice-due-dates 1)
# Not under .claude/: Claude Code refuses writes there as sensitive, so a
# headless probe could not save its artifacts (#855).
P="$REPO/.myspec/probes/invoice-due-dates/milestone-1"
expect_eq "first run is run-1, the next run-2, under .myspec/probes/" "$r1 $r2" "$P/run-1 $P/run-2"
[ -d "$r2" ] && ok "creates the run directory" || nok "creates the run directory"
git -C "$REPO" check-ignore -q "$r2/shot.png" && ok "git ignores the artifacts" || nok "git ignores the artifacts"
git -C "$REPO" check-ignore -q "$REPO/.myspec/probes/.gitignore" && ok "and its own .gitignore" || nok "and its own .gitignore"
rm -rf "$P/run-1"
expect_eq "a gap is reused, as the skill's loop did" "$(cd "$REPO" && "$SCRIPT" probe-run invoice-due-dates 1)" "$P/run-1"

echo "# demo-pids"
OLD="$REPO/.claude/state/implement/invoice-due-dates/probes/milestone-1/run-1"
mkdir -p "$OLD" "$P/run-3"
: > "$OLD/demo.pids"; : > "$P/run-2/demo.pids"; : > "$P/run-3/demo.pids.stopped"
expect_eq "lists live demo.pids files, the pre-#855 location included" \
  "$(cd "$REPO" && "$SCRIPT" demo-pids invoice-due-dates)" "$P/run-2/demo.pids"$'\n'"$OLD/demo.pids"
expect_eq "prints nothing when none is live" "$(cd "$REPO" && "$SCRIPT" demo-pids no-demo)" ""

echo "# task"
printf '%s\n' '---' 'title: x' '---' '### Task 1: A' '- [ ] a' '### Task 2: B' 'body' '- [ ] b' '## Barrier: x' > "$ROOT/plan.md"
cp "$ROOT/plan.md" "$ROOT/plan.orig"
tp=$(cd "$REPO" && "$SCRIPT" task invoice-due-dates "$ROOT/plan.md" T2)
expect_eq "prints the task file path" "$tp" "$REPO/.claude/state/implement/invoice-due-dates/task-2.md"
expect_eq "the file holds the task's section" "$(cat "$tp")" "### Task 2: B"$'\n'"body"$'\n'"- [ ] b"
cmp -s "$ROOT/plan.orig" "$ROOT/plan.md" && ok "the plan is unchanged" || nok "the plan is unchanged"
if (cd "$REPO" && "$SCRIPT" task invoice-due-dates "$ROOT/plan.md" 9 >/dev/null 2>&1); then nok "a missing task exits 1"; else ok "a missing task exits 1"; fi
[ ! -e "$REPO/.claude/state/implement/invoice-due-dates/task-9.md" ] && [ ! -e "$REPO/.claude/state/implement/invoice-due-dates/task-9.md.tmp" ] && ok "and leaves no file" || nok "and leaves no file"

echo "# a linked worktree shares the main checkout's state (#441)"
git -C "$REPO" worktree add -q "$ROOT/wt" -b wt
WT=$(cd "$ROOT/wt" && pwd -P)
MS="$REPO/.claude/state/implement/f"
expect_eq "init from a worktree prints the main checkout's path" "$(cd "$WT" && "$SCRIPT" init f)" "$MS"
# A subagent handed the absolute path often reads it relative to its worktree.
WL="$WT/.claude/state/implement/f"
expect_eq "the worktree gets a link to it, and nothing else" "$(cd "$WT" && find .claude ! -type d)" ".claude/state/implement/f"
expect_eq "the link points at the main checkout's directory" "$(readlink "$WL")" "$MS"
expect_eq "git status in the worktree stays clean" "$(git -C "$WT" status --porcelain)" ""
tp=$(cd "$WT" && "$SCRIPT" task f "$ROOT/plan.md" 2)
expect_eq "task still prints the main checkout's path" "$tp" "$MS/task-2.md"
expect_eq "the task file reads by its path relative to the worktree" "$(cd "$WT" && cat .claude/state/implement/f/task-2.md)" "$(cat "$MS/task-2.md")"
(cd "$WT" && "$SCRIPT" init f >/dev/null)
[ ! -e "$MS/f" ] && [ ! -L "$MS/f" ] && ok "a second init puts no link inside the state directory" || nok "a second init puts no link inside the state directory"
rm "$WL" && ln -s "$ROOT/gone" "$WL"
(cd "$WT" && "$SCRIPT" init f >/dev/null)
expect_eq "a link to somewhere else is replaced" "$(readlink "$WL")" "$MS"
(cd "$REPO" && "$SCRIPT" init main-only >/dev/null)
[ ! -L "$REPO/.claude/state/implement/main-only" ] && ok "the main checkout gets no link" || nok "the main checkout gets no link"
(cd "$WT" && "$SCRIPT" stamp f 1 implement) && (cd "$REPO" && "$SCRIPT" stamp f 1 barrier)
expect_eq "stamps from both checkouts land in one file" "$(cut -d' ' -f1 "$MS/phase-1.times" | tr '\n' ' ')" "implement barrier "
expect_eq "probe-run from a worktree uses the main checkout" "$(cd "$WT" && "$SCRIPT" probe-run f 2)" "$REPO/.myspec/probes/f/milestone-2/run-1"
[ ! -e "$WT/.myspec" ] && ok "and creates nothing in the worktree" || nok "and creates nothing in the worktree"
git -C "$REPO" worktree remove "$WT" && ok "git worktree remove needs no --force" || nok "git worktree remove needs no --force"
[ ! -e "$WT" ] && [ -f "$MS/task-2.md" ] && [ -f "$MS/phase-1.times" ] && ok "it deletes the link and keeps the state" || nok "it deletes the link and keeps the state"
git -C "$REPO" worktree add -q "$ROOT/wt" wt
expect_eq "a worktree created again finds the stamps" "$(cd "$WT" && "$SCRIPT" init f >/dev/null && cut -d' ' -f1 "$MS/phase-1.times" | tr '\n' ' ')" "implement barrier "

echo "# no link where git would list it"
# A .gitignore that re-includes .claude/ beats info/exclude, and a tracked
# .claude symlink puts the link under another path.
for kind in reinclude symlink; do
  N="$ROOT/$kind"
  mkdir -p "$N" && git -C "$N" init -q -b main
  if [ "$kind" = reinclude ]; then
    printf '!.claude/\n!.claude/**\n' > "$N/.gitignore"
  else
    mkdir "$N/.agents" && : > "$N/.agents/keep" && ln -s .agents "$N/.claude"
  fi
  git -C "$N" add -A && git -C "$N" -c user.email=t@t -c user.name=t commit -q -m init
  git -C "$N" worktree add -q "$ROOT/$kind-wt" -b wt
  (cd "$ROOT/$kind-wt" && "$SCRIPT" init f >/dev/null 2>&1 && "$SCRIPT" init f >/dev/null 2>&1) && ok "$kind: init succeeds" || nok "$kind: init succeeds"
  expect_eq "$kind: the worktree stays clean" "$(git -C "$ROOT/$kind-wt" status --porcelain -uall)" ""
  expect_eq "$kind: a second init adds no second exclude line" "$(grep -cxF '.claude/state/' "$N/.git/info/exclude")" 1
done

echo "# no copy where ln -s copies (Git Bash)"
# Its ln -s copies a directory unless winsymlinks:nativestrict makes it fail.
# A copy would go stale and hand a subagent old task text.
mkdir "$ROOT/gitbash"
# shellcheck disable=SC2016 # the stub expands these, not this script
printf '#!/bin/sh\n[ "$MSYS" = winsymlinks:nativestrict ] && [ "$CYGWIN" = winsymlinks:nativestrict ] && exit 1\ncp -R "$2" "$3"\n' > "$ROOT/gitbash/ln"
chmod +x "$ROOT/gitbash/ln"
expect_eq "init still prints the state path" "$(cd "$WT" && PATH="$ROOT/gitbash:$PATH" "$SCRIPT" init copied)" "$REPO/.claude/state/implement/copied"
[ ! -e "$WT/.claude/state/implement/copied" ] && ok "and leaves no copy in the worktree" || nok "and leaves no copy in the worktree"

echo "# put (#908)"
printf 'rules\n' > "$ROOT/rules.md"
expect_eq "put from a worktree prints the main checkout's path" "$(cd "$WT" && "$SCRIPT" put f rules.md "$ROOT/rules.md")" "$MS/rules.md"
expect_eq "the copy holds the file's text" "$(cat "$MS/rules.md")" "rules"
printf 'rules 2\n' > "$WT/rel.md"
(cd "$WT" && "$SCRIPT" put f rules.md rel.md >/dev/null)
expect_eq "a second put replaces it, from a relative path" "$(cat "$MS/rules.md")" "rules 2"
rm "$WT/rel.md"
expect_eq "put adds only the link to the worktree" "$(cd "$WT" && find .claude ! -type d)" ".claude/state/implement/f"
before=$(cat "$MS/phase-1.times")
for name in ../x a/b .hidden phase-1.times task-1.md stages.log; do
  if (cd "$WT" && "$SCRIPT" put f "$name" "$ROOT/rules.md" >/dev/null 2>&1); then nok "put rejects the name $name"; else ok "put rejects the name $name"; fi
done
expect_eq "the stamps are untouched" "$(cat "$MS/phase-1.times")" "$before"
if (cd "$WT" && "$SCRIPT" put f x.md "$ROOT/none.md" >/dev/null 2>&1); then nok "put rejects a missing file"; else ok "put rejects a missing file"; fi
[ ! -e "$MS/x.md" ] && [ ! -e "$MS/x.md.tmp" ] && ok "and leaves no file" || nok "and leaves no file"

echo "# state from before #441 in any checkout moves to the main checkout"
mkdir -p "$WT/.claude/state/implement/g" && printf 'implement 1\n' > "$WT/.claude/state/implement/g/phase-1.times"
err=$(cd "$WT" && "$SCRIPT" init g 2>&1 >/dev/null)
expect_eq "the stamps are moved" "$(cat "$REPO/.claude/state/implement/g/phase-1.times" 2>/dev/null)" "implement 1"
expect_eq "a link takes the old directory's place" "$(readlink "$WT/.claude/state/implement/g")" "$REPO/.claude/state/implement/g"
rm -f "$WT/.claude/state/implement/g"
case "$err" in *"moved $WT/.claude/state/implement/g"*) ok "the move is reported on stderr" ;; *) nok "the move is reported on stderr" "$err" ;; esac
mkdir -p "$WT/.claude/state/implement/g" && printf 'implement 2\n' > "$WT/.claude/state/implement/g/phase-1.times"
err=$(cd "$WT" && "$SCRIPT" init g 2>&1 >/dev/null)
expect_eq "when both exist, the main checkout's stays" "$(cat "$REPO/.claude/state/implement/g/phase-1.times")" "implement 1"
[ -f "$WT/.claude/state/implement/g/phase-1.times" ] && ok "and the old one is left alone" || nok "and the old one is left alone"
case "$err" in *"also holds state"*) ok "with a warning naming it" ;; *) nok "with a warning naming it" "$err" ;; esac
mkdir -p "$WT/.claude/state/implement/h" && printf 'implement 1\n' > "$WT/.claude/state/implement/h/phase-1.times"
(cd "$REPO" && "$SCRIPT" init h >/dev/null 2>&1)
expect_eq "init from the main checkout finds a worktree's old state" "$(cat "$REPO/.claude/state/implement/h/phase-1.times" 2>/dev/null)" "implement 1"
mkdir -p "$REPO/.claude/state/implement/k" "$WT/.claude/state/implement/k" && printf 'implement 1\n' > "$WT/.claude/state/implement/k/phase-1.times"
(cd "$WT" && "$SCRIPT" init k >/dev/null 2>&1)
expect_eq "an empty state directory does not block the move" "$(cat "$REPO/.claude/state/implement/k/phase-1.times" 2>/dev/null)" "implement 1"

echo "# a bare clone with worktrees keeps it in the common dir"
git clone -q --bare "$REPO" "$ROOT/bare.git"
git -C "$ROOT/bare.git" worktree add -q "$ROOT/bwt" -b bw 2>/dev/null
BARE=$(cd "$ROOT/bare.git" && pwd -P)
expect_eq "state under myspec-state/implement" "$(cd "$ROOT/bwt" && "$SCRIPT" init f)" "$BARE/myspec-state/implement/f"
expect_eq "probe runs under myspec-state/probes" "$(cd "$ROOT/bwt" && "$SCRIPT" probe-run f 1)" "$BARE/myspec-state/probes/f/milestone-1/run-1"

echo "# bad input creates nothing"
for args in "init ../x" "init .hidden" "init a/b" "stamp f 1" "stamp f 1/2 x" "probe-run f" "task f plan.md" "task f plan.md x/1" "phase-start f" "phase-start f ../1" "timing f" "finding f 1" "put f" "put f x.md" "stages" "frobnicate f" "init"; do
  # shellcheck disable=SC2086 # the args are split on purpose
  if (cd "$REPO" && "$SCRIPT" $args >/dev/null 2>&1); then nok "rejects: $args"; else ok "rejects: $args"; fi
done
[ ! -e "$REPO/.claude/state/x" ] && [ ! -e "$REPO/.claude/state/implement/a" ] && ok "no path escaped the state directory" || nok "no path escaped the state directory"
mkdir -p "$ROOT/nogit"
if (cd "$ROOT/nogit" && "$SCRIPT" init f >/dev/null 2>&1); then nok "outside git: exit 1"; else ok "outside git: exit 1"; fi
[ ! -e "$ROOT/nogit/.claude" ] && ok "outside git: nothing created" || nok "outside git: nothing created"

echo "implement-state: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
