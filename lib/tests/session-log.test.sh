#!/usr/bin/env bash
# Tests for session-log.sh: session-complete's write to the live log (#908),
# session-start's new, refine and row (#912), and session-clean's abandon
# (#924).
#
# The properties under test: from a linked worktree it completes the log in
# the main checkout; only status, topic, feature and the Outcome body change;
# a second run replaces instead of adding; values survive quoting; a bad
# argument, or a file that is no live log, changes nothing.
#
# Usage: session-log.test.sh [path-to-script]

set -uo pipefail

HERE=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
SCRIPT="${1:-$HERE/../session-log.sh}"
[ -x "$SCRIPT" ] || { echo "FATAL: script not executable: $SCRIPT" >&2; exit 1; }

ROOT=$(cd "$(mktemp -d)" && pwd -P)
trap 'rm -rf "$ROOT"' EXIT
pass=0 fail=0
ok() { pass=$((pass + 1)); echo "ok   $1"; }
nok() { fail=$((fail + 1)); echo "FAIL $1"; [ -n "${2:-}" ] && printf '%s\n' "$2" | sed 's/^/     /'; }
expect_eq() { if [ "$2" = "$3" ]; then ok "$1"; else nok "$1" "expected: [$3]"$'\n'"actual:   [$2]"; fi; }

REPO="$ROOT/repo"
git init -q -b main "$REPO"
printf '{}\n' > "$REPO/.myspec.json"
git -C "$REPO" add .myspec.json
git -C "$REPO" -c user.email=t@t -c user.name=t commit -q -m init
git -C "$REPO" worktree add -q "$ROOT/wt" -b wt
SESSIONS="$REPO/.claude/state/sessions"
mkdir -p "$SESSIONS"
LOG="$SESSIONS/abc.md"

# The log mark-code-changed.sh creates.
new_log() {
  cat > "$LOG" <<'EOF'
---
session_id: abc
topic: "auto:lib"
feature: ""
mode: implementation
started: 2026-12-26 10:00
status: active
auto_created: true
worktree: "wt"
---

# Session abc — auto:lib

## Context
Auto-created.

## Log

status: this line is not frontmatter

## Outcome
<!-- Fill on /myspec:session-complete -->
- **What worked**:

## Extraction Candidates
kept

## Files touched
- lib/a.sh
EOF
}
O="$ROOT/outcome.md"
printf '%s\n' '**What worked**: a \n literal & "quotes".' '' '### Detail' 'last line' > "$O"
field() { sed -n "2,/^---\$/s/^$1: //p" "$LOG"; }
outcome() { sed -n '/^## Outcome/,/^## Extraction/p' "$LOG" | sed '1d;$d'; }

echo "# from a linked worktree"
new_log
cp "$LOG" "$ROOT/before.md"
out=$(cd "$ROOT/wt" && "$SCRIPT" complete "$LOG" "$O" --topic 'Fix the "x\y" case' --feature invoice)
expect_eq "prints the log's path" "$out" "$LOG"
expect_eq "status" "$(field status)" "completed"
expect_eq "topic, quotes and backslash escaped" "$(field topic)" '"Fix the \"x\\y\" case"'
expect_eq "feature" "$(field feature)" '"invoice"'
expect_eq "the Outcome body is the file's text, unexpanded" "$(outcome)" "$(cat "$O")"
rest() { sed -e '/^## Outcome/,/^## Extraction/d' -e '/^topic: /d' -e '/^feature: /d' -e '2,/^---$/{/^status: /d;}' "$1"; }
expect_eq "everything else is unchanged" "$(rest "$LOG")" "$(rest "$ROOT/before.md")"
[ ! -e "$ROOT/wt/.claude" ] && ok "nothing is created in the worktree" || nok "nothing is created in the worktree"

echo "# a second run"
printf 'second\n' > "$ROOT/o2.md"
(cd "$ROOT/wt" && "$SCRIPT" complete "$LOG" "$ROOT/o2.md" --topic Again >/dev/null)
expect_eq "replaces the Outcome body" "$(outcome)" "second"
expect_eq "one Outcome heading" "$(grep -c '^## Outcome' "$LOG")" 1
expect_eq "without --feature the feature stays" "$(field feature)" '"invoice"'

echo "# a log with no Outcome section and no feature key"
printf '%s\n' '---' 'session_id: abc' 'status: active' '---' 'body' > "$LOG"
(cd "$REPO" && "$SCRIPT" complete "$LOG" "$ROOT/o2.md" --topic T --feature f >/dev/null)
expect_eq "missing keys are added" "$(field topic)/$(field feature)" '"T"/"f"'
expect_eq "the section is appended" "$(sed -n '/^## Outcome/,$p' "$LOG")" $'## Outcome\nsecond'

echo "# refused, nothing changed"
new_log
cp "$LOG" "$ROOT/before.md"
cp "$LOG" "$REPO/other.md"
printf 'a\n## Heading\n' > "$ROOT/heading.md"
printf ' \n' > "$ROOT/blank.md"
refuse() {
  local name="$1"; shift
  if (cd "$REPO" && "$SCRIPT" "$@" >/dev/null 2>&1); then nok "refuses: $name"; else ok "refuses: $name"; fi
}
refuse "no topic" complete "$LOG" "$O"
refuse "an auto: topic" complete "$LOG" "$O" --topic auto:lib
refuse "a blank topic" complete "$LOG" "$O" --topic ' '
refuse "a two-line topic" complete "$LOG" "$O" --topic $'a\nstatus: x'
refuse "an unknown flag" complete "$LOG" "$O" --topic a --mode b
refuse "a flag with no value" complete "$LOG" "$O" --topic
refuse "a missing log" complete "$SESSIONS/none.md" "$O" --topic a
refuse "a file outside the session directory" complete "$REPO/other.md" "$O" --topic a
refuse "a missing outcome file" complete "$LOG" "$ROOT/none.md" --topic a
refuse "a blank outcome file" complete "$LOG" "$ROOT/blank.md" --topic a
refuse "an outcome with a section heading" complete "$LOG" "$ROOT/heading.md" --topic a
cmp -s "$LOG" "$ROOT/before.md" && ok "the log is unchanged" || nok "the log is unchanged"
cmp -s "$REPO/other.md" "$ROOT/before.md" && ok "the other file is unchanged" || nok "the other file is unchanged"
printf 'no frontmatter\n' > "$LOG"
refuse "a log with no frontmatter" complete "$LOG" "$O" --topic a
printf '%s\n' '---' 'status: active' > "$LOG"
refuse "a frontmatter block that never closes" complete "$LOG" "$O" --topic a
expect_eq "and leaves it as it was" "$(cat "$LOG")" $'---\nstatus: active'
expect_eq "no temp file is left" "$(find "$SESSIONS" -type f | wc -l | tr -d ' ')" 1

# session-start's writes (#912): new, refine and row, from a linked worktree.
ctx() { sed -n '/^## Context/,/^## /p' "$LOG" | sed '1d;$d'; }
rows() { sed -n '/^## Log/,/^## /p' "$LOG" | grep '^|'; }

echo "# refine an auto-created log"
new_log
cp "$LOG" "$ROOT/before.md"
out=$(cd "$ROOT/wt" && "$SCRIPT" refine "$LOG" --topic 'Why "a\b" fails' --mode debugging --feature invoice --context 'Find the \n cause & "fix".')
expect_eq "refine prints the log's path" "$out" "$LOG"
expect_eq "refine: topic escaped" "$(field topic)" '"Why \"a\\b\" fails"'
expect_eq "refine: mode" "$(field mode)" debugging
expect_eq "refine: feature" "$(field feature)" '"invoice"'
expect_eq "refine: auto_created" "$(field auto_created)" false
expect_eq "refine: status stays" "$(field status)" active
expect_eq "refine: Context body replaced, unexpanded" "$(ctx)" 'Find the \n cause & "fix".'
rest2() { sed -e '/^## Context/,/^## Log/d' -e '2,/^---$/{/^topic: /d;/^feature: /d;/^mode: /d;/^auto_created: /d;}' "$1"; }
expect_eq "refine: everything else is unchanged" "$(rest2 "$LOG")" "$(rest2 "$ROOT/before.md")"
(cd "$ROOT/wt" && "$SCRIPT" refine "$LOG" --topic T2 --mode discovery >/dev/null)
expect_eq "refine again: without --context the Context stays" "$(ctx)" 'Find the \n cause & "fix".'
expect_eq "refine again: one Context heading" "$(grep -c '^## Context' "$LOG")" 1
printf '%s\n' '---' 'status: active' '---' '' '## Log' > "$ROOT/noctx.md"
cp "$ROOT/noctx.md" "$SESSIONS/noctx.md"
(cd "$REPO" && "$SCRIPT" refine "$SESSIONS/noctx.md" --topic T --mode discovery --context C >/dev/null)
expect_eq "refine: a missing Context goes before the first section" "$(sed -n '/^---$/,$p' "$SESSIONS/noctx.md" | sed '1,/^---$/d')" $'\n## Context\nC\n\n## Log'
rm -f "$SESSIONS/noctx.md"

echo "# append rows"
(cd "$ROOT/wt" && "$SCRIPT" row "$LOG" --action 'Read a|b' --files 'x.sh:3' --result '💡' --type S >/dev/null)
(cd "$ROOT/wt" && "$SCRIPT" row "$LOG" --action 'Retry \n' --result '❌' --type P --attempt 2 --note 'same "way"' >/dev/null)
expect_eq "rows numbered in order, pipes escaped" "$(rows | sed 1,2d)" '| 1 | Read a\|b | x.sh:3 | 💡 | 1 | S |  |
| 2 | Retry \n |  | ❌ | 2 | P | same "way" |'
expect_eq "rows stay in the Log section" "$(sed -n '/^| 2 |/{n;p;}' "$LOG")" ""
expect_eq "Files touched is still last" "$(tail -1 "$LOG")" '- lib/a.sh'

echo "# new log from a linked worktree"
out=$(cd "$ROOT/wt" && "$SCRIPT" new probe-auth --topic 'Probe auth' --mode discovery --context 'Learn the flow.')
LOG="$SESSIONS/probe-auth.md"
expect_eq "new prints the new log's path" "$out" "$LOG"
expect_eq "new: frontmatter" "$(field topic)/$(field mode)/$(field status)/$(field auto_created)/$(field worktree)" '"Probe auth"/discovery/active/false/"wt"'
expect_eq "new: Context" "$(ctx)" 'Learn the flow.'
(cd "$ROOT/wt" && "$SCRIPT" row "$LOG" --action A --result '✅' --type E >/dev/null)
expect_eq "new: a row lands in its table" "$(rows | sed 1,2d)" '| 1 | A |  | ✅ | 1 | E |  |'
expect_eq "new: ends with Files touched" "$(grep '^## ' "$LOG" | tail -1)" '## Files touched'
[ ! -e "$ROOT/wt/.claude" ] && ok "new: nothing is created in the worktree" || nok "new: nothing is created in the worktree"
LOG="$SESSIONS/abc.md"

echo "# new, refine and row refused, nothing changed"
new_log
cp "$LOG" "$ROOT/before.md"
cp "$SESSIONS/probe-auth.md" "$ROOT/probe.md"
refuse "new over an existing log" new probe-auth --topic a --mode discovery --context c
refuse "new with a bad slug" new ../x --topic a --mode discovery --context c
refuse "new with an auto: topic" new fresh --topic auto:x --mode discovery --context c
refuse "new with a bad mode" new fresh --topic a --mode chatting --context c
refuse "refine with no mode" refine "$LOG" --topic a
refuse "refine with a section heading in the context" refine "$LOG" --topic a --mode discovery --context $'a\n## Log'
refuse "refine a file outside the session directory" refine "$REPO/other.md" --topic a --mode discovery
refuse "row with a bad result" row "$LOG" --action a --result ok --type P
refuse "row with a bad type" row "$LOG" --action a --result '✅' --type X
refuse "row with a two-line cell" row "$LOG" --action $'a\nb' --result '✅' --type P
refuse "row with a bad attempt" row "$LOG" --action a --result '✅' --type P --attempt x
refuse "row with no action" row "$LOG" --result '✅' --type P
cmp -s "$LOG" "$ROOT/before.md" && ok "the log is unchanged" || nok "the log is unchanged"
cmp -s "$SESSIONS/probe-auth.md" "$ROOT/probe.md" && ok "the existing log is unchanged" || nok "the existing log is unchanged"
[ ! -e "$SESSIONS/fresh.md" ] && [ ! -e "$SESSIONS/../x.md" ] && ok "no log was created" || nok "no log was created"
printf '%s\n' '---' 'status: active' '---' 'no log section' > "$LOG"
refuse "row on a log with no Log section" row "$LOG" --action a --result '✅' --type P
expect_eq "no temp file is left after new, refine and row" "$(find "$SESSIONS" -name '*.tmp.*' | wc -l | tr -d ' ')" 0


echo "# a hook's >> append during a rewrite survives (mark-code-changed.sh takes no lock)"
new_log
(
  i=0
  while [ "$i" -lt 150 ]; do
    i=$((i + 1))
    # shellcheck disable=SC2016 # literal backticks: a markdown code span
    printf -- '- `p%s`\n' "$i" >> "$LOG"
    sleep 0.01
  done
) &
appender=$!
n=0
while kill -0 "$appender" 2>/dev/null; do
  n=$((n + 1))
  (cd "$ROOT/wt" && "$SCRIPT" row "$LOG" --action "a$n" --result '✅' --type P >/dev/null)
  if [ $((n % 5)) = 0 ]; then
    (cd "$ROOT/wt" && "$SCRIPT" refine "$LOG" --topic "t$n" --mode discovery --context "c$n" >/dev/null)
  fi
done
wait "$appender"
# The carried-over entries follow any that reached the new file first: the
# hook matches whole lines, so the order of `## Files touched` carries nothing.
# shellcheck disable=SC2016 # literal backticks
expect_eq "every appended entry is kept" "$(grep -c '^- `p[0-9]*`$' "$LOG")" 150
expect_eq "every row is kept" "$(rows | sed 1,2d | wc -l | tr -d ' ')" "$n"
expect_eq "no snapshot or link is left" "$(find "$SESSIONS" -name '*.snap.*' -o -name '*.old.*' | wc -l | tr -d ' ')" 0

echo "# new renders the project's template"
mkdir -p "$REPO/.ai/.templates"
cat > "$REPO/.ai/.templates/session-log.md" <<'EOF'
---
session_id: ""      # comment
topic: ""
feature: ""
mode: ""            # debugging | discovery | implementation
started: YYYY-MM-DD HH:MM
status: active
auto_created: false
worktree: ""
team: core
---

# Work on {topic} ({topic})

## Context
[goal]

## Log

| # | Action | File(s) | Result | Attempt | Type | Note |
|---|--------|---------|--------|---------|------|------|
| 1 | [action taken] | [file:line] | [✅/❌/💡] | 1 | [P/S/E] | [brief note] |

## Our checklist
- [ ] keep me

## Files touched
EOF
cp "$REPO/.ai/.templates/session-log.md" "$ROOT/tpl.md"
out=$(cd "$ROOT/wt" && "$SCRIPT" new tpl-run --topic 'A & \1 {topic}' --mode debugging --context 'Goal.')
LOG="$SESSIONS/tpl-run.md"
expect_eq "template: frontmatter" "$(field topic)/$(field mode)/$(field status)/$(field auto_created)/$(field worktree)/$(field session_id)/$(field team)" '"A & \\1 {topic}"/debugging/active/false/"wt"/""/core'
expect_eq "template: started is now" "$(field started | sed 's/[0-9]/9/g')" '9999-99-99 99:99'
expect_eq "template: {topic} filled, unexpanded" "$(grep '^# ' "$LOG")" '# Work on A & \1 {topic} (A & \1 {topic})'
expect_eq "template: Context" "$(ctx)" 'Goal.'
expect_eq "template: the example row is dropped" "$(rows | sed 1,2d)" ""
(cd "$ROOT/wt" && "$SCRIPT" row "$LOG" --action A --result '✅' --type E >/dev/null)
expect_eq "template: the first row is 1" "$(rows | sed 1,2d)" '| 1 | A |  | ✅ | 1 | E |  |'
expect_eq "template: the user's section is kept" "$(sed -n '/^## Our checklist/,/^## /p' "$LOG")" $'## Our checklist\n- [ ] keep me\n\n## Files touched'
cmp -s "$REPO/.ai/.templates/session-log.md" "$ROOT/tpl.md" && ok "template: the template is unchanged" || nok "template: the template is unchanged"
LOG="$SESSIONS/abc.md"


echo "# two writers at once keep each other's rows (the lock beside the log)"
new_log
writer() {
  local i=0
  while [ "$i" -lt 15 ]; do
    i=$((i + 1))
    (cd "$ROOT/wt" && env PATH="${2:-$PATH}" "$SCRIPT" row "$LOG" --action "$1$i" --result '✅' --type P >/dev/null) || echo "row $1$i failed" >&2
  done
}
writer a & wa=$!
writer b & wb=$!
wait "$wa"; wait "$wb"
expect_eq "every row of both writers is kept" "$(rows | sed 1,2d | grep -c ' | [ab][0-9]* | ')" 30
expect_eq "the rows are numbered 1 to 30" "$(rows | sed 1,2d | cut -d'|' -f2 | tr -d ' ' | sort -n | tr '\n' ' ')" "$(i=0; while [ $i -lt 30 ]; do i=$((i + 1)); printf '%s ' $i; done)"
[ ! -e "$LOG.lock" ] && ok "the lock is released" || nok "the lock is released"
printf '999999\n' > "$LOG.lock"
(cd "$REPO" && "$SCRIPT" row "$LOG" --action stale --result '✅' --type P >/dev/null) && ok "a lock whose owner is gone is broken" || nok "a lock whose owner is gone is broken"
[ ! -e "$LOG.lock" ] && ok "and released after" || nok "and released after"

echo "# a mkdir that also succeeds on a directory another process just made"
# uutils coreutils (Ubuntu 26.04) does that, so the lock cannot rest on mkdir
# (#953, #470). This one does it every time.
mkdir -p "$ROOT/uubin"
cat > "$ROOT/uubin/mkdir" <<EOF2
#!/usr/bin/env bash
$(command -v mkdir) "\$@" 2>/dev/null || [ -d "\${!#}" ]
EOF2
chmod +x "$ROOT/uubin/mkdir"
new_log
writer a "$ROOT/uubin:$PATH" & wa=$!
writer b "$ROOT/uubin:$PATH" & wb=$!
wait "$wa"; wait "$wb"
expect_eq "every row of both writers is kept with it" "$(rows | sed 1,2d | grep -c ' | [ab][0-9]* | ')" 30

echo "# a lock released and taken anew between reading its pid and testing it"
# cat hands out the pid of an owner that is gone, and a live writer has the
# lock by the time the pid is tested. The first sleep is the wait for that
# writer: it notes whose lock is there, then releases it.
mkdir -p "$ROOT/racebin"
cat > "$ROOT/racebin/cat" <<EOF2
#!/usr/bin/env bash
case "\${1:-}" in
  "$LOG.lock"*)
    out=\$($(command -v cat) "\$1") || exit 1
    if [ ! -e "$ROOT/raced" ] && [ -e "$LOG.lock.break" ]; then : > "$ROOT/raced"; printf '%s\n' "$$" > "\$1"; fi
    printf '%s\n' "\$out" ;;
  *) exec $(command -v cat) "\$@" ;;
esac
EOF2
cat > "$ROOT/racebin/sleep" <<EOF2
#!/usr/bin/env bash
if [ ! -e "$ROOT/waited" ]; then $(command -v cat) "$LOG.lock" > "$ROOT/waited" 2>/dev/null; rm -rf "$LOG.lock"; fi
exec $(command -v sleep) "\$@"
EOF2
chmod +x "$ROOT/racebin/cat" "$ROOT/racebin/sleep"
new_log
printf '999999\n' > "$LOG.lock"
(cd "$REPO" && env PATH="$ROOT/racebin:$PATH" "$SCRIPT" row "$LOG" --action raced --result '✅' --type P >/dev/null) && ok "the row is written once that writer is done" || nok "the row is written once that writer is done"
[ -e "$ROOT/raced" ] && ok "the fixture swapped the owner" || nok "the fixture swapped the owner"
expect_eq "the live writer's lock is not broken" "$(cat "$ROOT/waited" 2>/dev/null)" "$$"

echo "# a lock older than 30 s whose owner is alive (paused, a laptop asleep)"
new_log
rm -f "$ROOT/waited"
printf '%s\n' "$$" > "$LOG.lock"; touch -t 202001010000 "$LOG.lock"
(cd "$REPO" && env PATH="$ROOT/racebin:$PATH" "$SCRIPT" row "$LOG" --action paused --result '✅' --type P >/dev/null) && ok "the row waits for that owner" || nok "the row waits for that owner"
expect_eq "the paused owner's lock is not broken" "$(cat "$ROOT/waited" 2>/dev/null)" "$$"

echo "# a writer killed while it breaks a stale lock"
mkdir -p "$ROOT/killbin"
cat > "$ROOT/killbin/rm" <<EOF2
#!/usr/bin/env bash
if [ "\$*" = "-rf $LOG.lock" ] && [ -e "$LOG.lock.break" ]; then : > "$ROOT/killed"; kill -TERM "\$PPID"; exit 0; fi
exec $(command -v rm) "\$@"
EOF2
chmod +x "$ROOT/killbin/rm"
new_log
printf '999999\n' > "$LOG.lock"
(cd "$REPO" && env PATH="$ROOT/killbin:$PATH" "$SCRIPT" row "$LOG" --action killed --result '✅' --type P >/dev/null 2>&1) && nok "it exits non-zero" || ok "it exits non-zero"
[ -e "$ROOT/killed" ] && ok "the fixture killed it" || nok "the fixture killed it"
[ ! -e "$LOG.lock.break" ] && ok "the lock around breaking is released" || nok "the lock around breaking is released"
rm -rf "$LOG.lock" "$LOG.lock.break"

echo "# a lock directory an older version left behind"
new_log
mkdir "$LOG.lock"; printf '999999\n' > "$LOG.lock/pid"; touch -t 202001010000 "$LOG.lock"
(cd "$REPO" && "$SCRIPT" row "$LOG" --action old --result '✅' --type P >/dev/null) && ok "it is broken once it is old" || nok "it is broken once it is old"
[ ! -e "$LOG.lock" ] && ok "and nothing is left" || nok "and nothing is left"


echo "# a hook that opened the log before the mv and writes after it"
# The write comes from the script's own first settle wait, after the first
# carry-over, through a descriptor opened before the mv: no timing (#960).
mkdir -p "$ROOT/latebin"
cat > "$ROOT/latebin/sleep" <<EOF2
#!/usr/bin/env bash
if [ ! -e "$ROOT/late" ]; then : > "$ROOT/late"; printf -- '- \`late\`\n' >&3; fi
exec $(command -v sleep) "\$@"
EOF2
chmod +x "$ROOT/latebin/sleep"
new_log
exec 3>>"$LOG"
(cd "$ROOT/wt" && env PATH="$ROOT/latebin:$PATH" "$SCRIPT" row "$LOG" --action late --result '✅' --type P >/dev/null)
exec 3>&-
[ -e "$ROOT/late" ] && ok "the fixture wrote during the settle wait" || nok "the fixture wrote during the settle wait"
# shellcheck disable=SC2016 # literal backticks
expect_eq "its entry reaches the new log" "$(grep -c '^- `late`$' "$LOG")" 1

echo "# Context that is not the first section"
printf '%s\n' '---' 'status: active' '---' '' '## Log' '' '## Context' 'old' '' '## Files touched' > "$LOG"
(cd "$REPO" && "$SCRIPT" refine "$LOG" --topic T --mode discovery --context new >/dev/null)
expect_eq "refine: Context after Log is replaced in place" "$(sed '1,/^---$/d' "$LOG")" $'\n## Log\n\n## Context\nnew\n\n## Files touched'
cat > "$REPO/.ai/.templates/session-log.md" <<'EOF'
---
topic: ""
---

# {topic}

## Goal
why

## Context
[goal]

## Log

## Files touched
EOF
(cd "$REPO" && "$SCRIPT" new goal-first --topic T --mode discovery --context 'The goal.' >/dev/null)
LOG="$SESSIONS/goal-first.md"
expect_eq "new: one Context heading" "$(grep -c '^## Context' "$LOG")" 1
expect_eq "new: Context replaced after Goal" "$(grep '^## ' "$LOG" | tr '\n' ' ')/$(ctx)" '## Goal ## Context ## Log ## Files touched /The goal.'
LOG="$SESSIONS/abc.md"

# session-clean's ARCHIVE of a swept log (#924), from a linked worktree.
echo "# abandon a live log"
new_log
cp "$LOG" "$ROOT/before.md"
out=$(cd "$ROOT/wt" && "$SCRIPT" abandon "$LOG")
expect_eq "abandon prints the log's path" "$out" "$LOG"
expect_eq "abandon: status" "$(field status)" abandoned
expect_eq "abandon: one status key" "$(sed -n '2,/^---$/p' "$LOG" | grep -c '^status: ')" 1
nostatus() { sed -e '2,/^---$/{/^status: /d;}' "$1"; }
expect_eq "abandon: everything else is unchanged, Files touched included" "$(nostatus "$LOG")" "$(nostatus "$ROOT/before.md")"
expect_eq "abandon: the status line in the body stays" "$(grep -c '^status: this line is not frontmatter$' "$LOG")" 1
[ ! -e "$ROOT/wt/.claude" ] && ok "abandon: nothing is created in the worktree" || nok "abandon: nothing is created in the worktree"
cp "$LOG" "$ROOT/abandoned.md"
(cd "$ROOT/wt" && "$SCRIPT" abandon "$LOG" >/dev/null) && ok "abandon again succeeds" || nok "abandon again succeeds"
cmp -s "$LOG" "$ROOT/abandoned.md" && ok "abandon again changes nothing" || nok "abandon again changes nothing"

echo "# abandon refused, nothing changed"
new_log
cp "$LOG" "$ROOT/before.md"
cp "$LOG" "$REPO/other.md"
refuse "abandon a file outside the session directory" abandon "$REPO/other.md"
refuse "abandon a missing log" abandon "$SESSIONS/none.md"
refuse "abandon with an extra argument" abandon "$LOG" --topic a
cmp -s "$LOG" "$ROOT/before.md" && ok "abandon: the log is unchanged" || nok "abandon: the log is unchanged"
cmp -s "$REPO/other.md" "$ROOT/before.md" && ok "abandon: the other file is unchanged" || nok "abandon: the other file is unchanged"
sed 's/^status: active$/status: completed/' "$ROOT/before.md" > "$LOG"
cp "$LOG" "$ROOT/completed.md"
refuse "abandon a completed log" abandon "$LOG"
cmp -s "$LOG" "$ROOT/completed.md" && ok "abandon: the completed log is unchanged" || nok "abandon: the completed log is unchanged"
printf '%s\n' '---' 'topic: "t"' '---' '' 'status: active' '## Files touched' > "$LOG"
cp "$LOG" "$ROOT/nokey.md"
refuse "abandon a log with no status key (a body line does not count)" abandon "$LOG"
cmp -s "$LOG" "$ROOT/nokey.md" && ok "abandon: the log with no status key is unchanged" || nok "abandon: the log with no status key is unchanged"
printf '%s\n' '---' 'status: "active"  # note' '---' 'body' > "$LOG"
(cd "$REPO" && "$SCRIPT" abandon "$LOG" >/dev/null) && ok "abandon: a quoted status with a comment is active" || nok "abandon: a quoted status with a comment is active"
expect_eq "abandon: and becomes abandoned" "$(field status)" abandoned
printf -- '---\nstatus: active\r\n---\nbody\n' > "$LOG"
(cd "$REPO" && "$SCRIPT" abandon "$LOG" >/dev/null) && ok "abandon: a CRLF status line is active" || nok "abandon: a CRLF status line is active"
printf 'no frontmatter\n' > "$LOG"
refuse "abandon a log with no frontmatter" abandon "$LOG"
expect_eq "abandon: no temp file or lock is left" "$(find "$SESSIONS" -name 'abc.md.*' | wc -l | tr -d ' ')" 0

echo "session-log: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
