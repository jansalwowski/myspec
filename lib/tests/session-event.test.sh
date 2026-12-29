#!/usr/bin/env bash
# Fixture for lib/session-event.sh, the session-state file
# (.claude/state/sessions/<session_id>.tsv in the main checkout; the deprecated .jsonl where it exists) that
# replaced the /tmp write ledger, the legacy code-changed marker, the
# isolation markers and the feature-implement marker.
#
# Covers: append and read, a truncated last line, concurrent appends, where
# the file lives (main checkout, submodule's superproject, no git), the
# arming and attribution queries, TTL expiry of the implement state, an
# isolation decision that holds for the whole session, its worktree gone or
# not (#416, #622),
# per-session isolation (a subagent shares its parent's id;
# another session's decision is never read), and that the 2.x /tmp ledger and
# markers are not imported (#266).
#
# Usage: session-event.test.sh [path-to-session-event.sh]

set -uo pipefail

LIB="${1:-$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/../session-event.sh}"
if [ ! -f "$LIB" ]; then
  echo "FATAL: session-event.sh not found: $LIB" >&2
  exit 1
fi
command -v jq >/dev/null 2>&1 || { echo "FATAL: jq is required" >&2; exit 1; }
# shellcheck source=lib/session-event.sh
. "$LIB"

ROOT=$(cd "$(mktemp -d)" && pwd -P)
trap 'rm -rf "$ROOT"' EXIT
mkdir -p "$ROOT/legacy"

PASS=0
FAIL=0
ok()   { PASS=$((PASS + 1)); }
fail() { FAIL=$((FAIL + 1)); printf 'FAIL  %s\n' "$1" >&2; }
eq() { if [ "$1" = "$2" ]; then ok; else fail "$3 (want '$2', got '$1')"; fi; }

git_() { git -c user.email=t@t -c user.name=t -c protocol.file.allow=always "$@"; }
new_repo() { git_ init -q -b main "$1" && git_ -C "$1" commit -q --allow-empty -m init; }

REPO="$ROOT/repo"
new_repo "$REPO"
printf '{}\n' > "$REPO/.myspec.json"
FILE="$REPO/.claude/state/sessions"

# --- append and read --------------------------------------------------------------

session_append "$REPO" s1 write root=/r rel=a.ts kind=code && ok || fail "append: an event is written"
[ -f "$FILE/s1.tsv" ] && [ ! -e "$FILE/s1.jsonl" ] && ok || fail "append: a new session writes .tsv (#841)"
eq "$(wc -l < "$FILE/s1.tsv" | tr -d ' ')" 1 "append: one line per event"
eq "$(session_events "$REPO" s1 | jq -r '.at | type')" number "append: at is set"
eq "$(session_events "$REPO" s1 | jq -r .rel)" a.ts "events: the event reads back"
session_append "$REPO" s1 '{"t":"write","root":"/r","rel":"j.ts","kind":"code"}' && ok || fail "append: the JSON form still appends (deprecated)"
eq "$(session_events "$REPO" s1 | jq -c 'del(.at)' | tail -1)" '{"t":"write","root":"/r","rel":"j.ts","kind":"code"}' "append: the JSON form reads back as the same event"
session_append "$REPO" s1 'not json' && fail "append: a type that is not one is refused" || ok
session_append "$REPO" s1 write rel && fail "append: a field without = is refused" || ok
session_append "$REPO" s1 write at=5 && fail "append: at is not a field" || ok
session_append "$REPO" s1 write Root=x && fail "append: a key that is not [a-z_] is refused" || ok
session_append "$REPO" s1 && fail "append: no type is refused" || ok
session_append "$REPO" s1 '{"rel":"x"}' && fail "append: a JSON event without t is refused" || ok
session_append "$REPO" s1 '{"t":"write","rel":["x"]}' && fail "append: a JSON array value is refused in a .tsv session" || ok
session_append "$REPO" '../x' write && fail "append: an id with a slash is refused" || ok
session_append "$REPO" '' write && fail "append: an empty id is refused" || ok
eq "$(wc -l < "$FILE/s1.tsv" | tr -d ' ')" 2 "append: a refused event writes nothing"
eq "$(session_events "$REPO" nobody)" "" "events: no file reads as no events"

# CLI: --root picks the checkout; implement records nothing itself.
bash "$LIB" --root "$REPO" append s2 verified root=/r && ok || fail "cli: append"
eq "$(bash "$LIB" --root "$REPO" events s2 | jq -r .t)" verified "cli: events"
bash "$LIB" --root "$REPO" append s2 '{"t":"verified","root":"/q"}' && ok || fail "cli: append, the JSON form (deprecated)"
eq "$(bash "$LIB" --root "$REPO" events s2 | jq -r .root | tr '\n' ' ')" "/r /q " "cli: events, both forms"
OUT=$(cd "$REPO" && bash "$LIB" implement start)
case "$OUT" in *mark-code-changed*) ok ;; *) fail "cli: implement names the hook that records it (got: $OUT)" ;; esac
bash "$LIB" implement sideways >/dev/null 2>&1 && fail "cli: implement takes start or stop only" || ok

# --- a truncated last line ----------------------------------------------------------

session_append "$REPO" s3 write root=/r rel=one.ts kind=code
printf 'write\t1\troot=/r\trel=cut' >> "$FILE/s3.tsv"
eq "$(session_events "$REPO" s3 | jq -r .rel | tr '\n' ' ')" "one.ts " "truncated: the cut line is skipped"
eq "$(session_written "$REPO" s3 /r | tr '\n' ' ')" "one.ts " "truncated: a line cut inside a value is not read as a shorter path"
session_append "$REPO" s3 write root=/r rel=two.ts kind=code
eq "$(session_events "$REPO" s3 | jq -r .rel | tr '\n' ' ')" "one.ts two.ts " "truncated: the next append starts on a fresh line"
printf 'agent-stop\t1\t' >> "$FILE/s3.tsv"
eq "$(session_events "$REPO" s3 | jq -r .t | tr '\n' ' ')" "write write " "truncated: an event cut before its fields is skipped, not read without them"

# --- concurrent appends ---------------------------------------------------------------

# Each writer waits at a barrier, so the 20 appends land together.
LONG=$(printf 'd%.0s' $(seq 1 300))
GO="$ROOT/go"
for i in $(seq 1 20); do
  (
    while [ ! -e "$GO" ]; do sleep 0.01; done
    session_append "$REPO" s4 write root=/r "rel=$LONG/f$i.ts" kind=code "agent=a$i"
  ) &
done
sleep 0.5
touch "$GO"
wait
eq "$(wc -l < "$FILE/s4.tsv" | tr -d ' ')" 20 "concurrent: 20 writers leave 20 lines"
eq "$(session_events "$REPO" s4 | wc -l | tr -d ' ')" 20 "concurrent: every line parses"
eq "$(session_events "$REPO" s4 | jq -r .agent | sort -u | wc -l | tr -d ' ')" 20 "concurrent: every writer's event is intact"

# --- where the file lives -------------------------------------------------------------

WT="$ROOT/wt"
git_ -C "$REPO" worktree add -q -b wt "$WT"
eq "$(session_home "$WT/sub/dir")" "$REPO" "home: a linked worktree files with its main checkout"
MOD="$ROOT/modsrc"
new_repo "$MOD"
git_ -C "$REPO" submodule add -q "$MOD" mod >/dev/null 2>&1
eq "$(session_home "$REPO/mod")" "$REPO" "home: a submodule files with its superproject"
mkdir -p "$ROOT/nogit/a/b"
printf '{}\n' > "$ROOT/nogit/.myspec.json"
eq "$(session_home "$ROOT/nogit/a/b")" "$ROOT/nogit" "home: without git, the nearest .myspec.json"
session_home "$ROOT/legacy" >/dev/null && fail "home: no checkout and no .myspec.json has none" || ok
session_tracked "$REPO" && ok || fail "tracked: a myspec project"
# A repository with no main checkout git can name (a bare clone with
# worktrees, a --separate-git-dir checkout) files every worktree's events in
# one place, under its common dir.
BARE="$ROOT/bare.git"
new_repo "$ROOT/bare-src"
git_ clone -q --bare "$ROOT/bare-src" "$BARE"
git_ -C "$BARE" worktree add -q -b ba "$ROOT/bare-a" >/dev/null 2>&1
git_ -C "$BARE" worktree add -q -b bb "$ROOT/bare-b" >/dev/null 2>&1
BARE_P=$(cd "$BARE" && pwd -P)
eq "$(session_home "$ROOT/bare-a")" "$BARE_P" "home: a bare repository's worktree files under its common dir"
eq "$(session_home "$ROOT/bare-b")" "$(session_home "$ROOT/bare-a")" "home: every worktree of a bare repository shares it"
eq "$(session_file "$(session_home "$ROOT/bare-a")" s1)" "$BARE_P/myspec-state/sessions/s1.tsv" "file: under the common dir, not in a worktree"
SEP="$ROOT/sep"
git_ init -q -b main --separate-git-dir "$ROOT/sep.gitdir" "$SEP"
git_ -C "$SEP" commit -q --allow-empty -m init
git_ -C "$SEP" worktree add -q -b sw "$ROOT/sep-wt" >/dev/null 2>&1
eq "$(session_file "$(session_home "$ROOT/sep-wt")" s1)" "$(session_file "$(session_home "$SEP")" s1)" "file: a --separate-git-dir checkout and its worktree share one"
eq "$(session_file "$SEP" s1)" "$(session_file "$(session_home "$SEP")" s1)" "file: a reader given the checkout itself finds the same file"
# CLI dir: where skills list live logs from (#392), the main checkout's even
# from a linked worktree; needs no jq.
eq "$(cd "$WT" && bash "$LIB" dir)" "$REPO/.claude/state/sessions" "cli dir: a linked worktree lists the main checkout's logs"
eq "$(bash "$LIB" --root "$REPO" dir)" "$REPO/.claude/state/sessions" "cli dir: the main checkout"
eq "$(bash "$LIB" --root "$ROOT/bare-a" dir)" "$BARE_P/myspec-state/sessions" "cli dir: a bare repository's worktree, its common dir"
bash "$LIB" --root "$ROOT/legacy" dir >/dev/null 2>&1 && fail "cli dir: no checkout and no .myspec.json fails" || ok
session_tracked "$MOD" && fail "tracked: a repository with neither .myspec.json nor a stop gate is not" || ok

# --- arming and attribution queries ------------------------------------------------------

S=s5
session_append "$REPO" $S "$(jq -nc --arg r "$REPO" '{t:"write",root:$r,rel:"a.ts",kind:"code"}')"
session_append "$REPO" $S "$(jq -nc --arg r "$WT" '{t:"write",root:$r,rel:"b.ts",kind:"code"}')"
session_append "$REPO" $S "$(jq -nc --arg r "$REPO" '{t:"write",root:$r,rel:"tsconfig.json",kind:"file"}')"
session_append "$REPO" $S "$(jq -nc --arg r "$REPO/mod" '{t:"write",root:$r,rel:"m.ts",kind:"code",agent:"a1"}')"
eq "$(session_armed_roots "$REPO" $S | tr '\n' ' ')" "$REPO $WT $REPO/mod " "armed: every root with a code write, first-written order"
session_append "$REPO" $S "$(jq -nc --arg r "$REPO" '{t:"verified",root:$r}')"
eq "$(session_armed_roots "$REPO" $S | tr '\n' ' ')" "$WT $REPO/mod " "armed: a verified root is disarmed"
session_append "$REPO" $S "$(jq -nc --arg r "$REPO" '{t:"write",root:$r,rel:"README.md",kind:"file"}')"
eq "$(session_armed_roots "$REPO" $S | head -1)" "$WT" "armed: a file write does not re-arm"
session_append "$REPO" $S "$(jq -nc --arg r "$REPO" '{t:"write",root:$r,rel:"c.ts",kind:"code"}')"
eq "$(session_armed_roots "$REPO" $S | tr '\n' ' ')" "$REPO $WT $REPO/mod " "armed: a code write after the run re-arms, in first-written order"
# R16: the main session's scope skips a running subagent's writes; a
# subagent's scope is its own writes.
eq "$(session_armed_roots "$REPO" $S main | tr '\n' ' ')" "$REPO $WT " "armed main: a running subagent's writes do not arm"
eq "$(session_armed_roots "$REPO" $S agent:a1 | tr '\n' ' ')" "$REPO/mod " "armed agent: only that subagent's writes arm"
eq "$(session_armed_roots "$REPO" $S agent:a2)" "" "armed agent: another subagent's writes do not"
S16=s5-r16
session_append "$REPO" $S16 "$(jq -nc --arg r "$REPO" '{t:"write",root:$r,rel:"a.ts",kind:"code"}')"
session_append "$REPO" $S16 "$(jq -nc --arg r "$REPO/mod" '{t:"write",root:$r,rel:"m.ts",kind:"code",agent:"a1"}')"
session_append "$REPO" $S16 '{"t":"agent-stop","agent":"a1"}'
eq "$(session_armed_roots "$REPO" $S16 main | tr '\n' ' ')" "$REPO $REPO/mod " "armed main: a stopped subagent's writes arm"
session_append "$REPO" $S16 "$(jq -nc --arg r "$REPO/mod" '{t:"write",root:$r,rel:"n.ts",kind:"code",agent:"a1"}')"
eq "$(session_armed_roots "$REPO" $S16 main | tr '\n' ' ')" "$REPO " "armed main: a write after its agent-stop makes the subagent running again"
session_append "$REPO" $S16 "$(jq -nc --arg r "$REPO/mod" '{t:"write",root:$r,rel:"o.ts",kind:"code",agent:"a2"}')"
session_append "$REPO" $S16 "$(jq -nc --arg r "$REPO/mod" '{t:"verified",root:$r,agent:"a1"}')"
eq "$(session_armed_roots "$REPO" $S16 agent:a1)" "" "armed agent: its own verified disarms its writes"
eq "$(session_armed_roots "$REPO" $S16 agent:a2)" "$REPO/mod" "armed agent: another subagent's verified leaves its writes armed"
# #862: a root verified before its first code write (with or without an
# agent) is armed by that write, at the place of its first code write.
S862=s5-862
session_append "$REPO" $S862 verified "root=$REPO"
session_append "$REPO" $S862 verified "root=$WT" agent=a1
session_append "$REPO" $S862 write "root=$REPO/mod" rel=m.ts kind=code
session_append "$REPO" $S862 write "root=$REPO" rel=a.ts kind=code
session_append "$REPO" $S862 write "root=$WT" rel=b.ts kind=code agent=a1
eq "$(session_armed_roots "$REPO" $S862 | tr '\n' ' ')" "$REPO/mod $REPO $WT " "armed: a root verified before its first code write is armed by it, in first-written order"
eq "$(session_armed_roots "$REPO" $S862 own | tr '\n' ' ')" "$REPO/mod $REPO " "armed own: a root verified before the main session's first code write there"
eq "$(session_armed_roots "$REPO" $S862 agent:a1)" "$WT" "armed agent: a root verified for the subagent before its first code write there"
session_append "$REPO" $S862 verified "root=$REPO"
eq "$(session_armed_roots "$REPO" $S862 | tr '\n' ' ')" "$REPO/mod $WT " "armed: a later verified disarms such a root"
eq "$(session_written "$REPO" $S16 "$REPO/mod" a2)" "o.ts" "written: with an agent, only that subagent's files"
eq "$(session_written "$REPO" $S "$REPO" | tr '\n' ' ')" "README.md a.ts c.ts mod/m.ts tsconfig.json " "written: code and file, a nested checkout's under its path"
eq "$(session_written "$REPO" $S "$WT")" "b.ts" "written: per checkout"
eq "$(session_written "$REPO" $S | wc -l | tr -d ' ')" "6" "written: without a root, every file of every checkout"
eq "$(session_written "$REPO" $S | grep -c "^$REPO/mod"$'\t'"m.ts$")" "1" "written: without a root, as <root>TAB<rel>"
session_seen "$REPO" $S code "$REPO/mod" m.ts a1 && ok || fail "seen: the same write is recorded"
session_seen "$REPO" $S code "$REPO/mod" m.ts "" && fail "seen: another agent's write is not the same" || ok
session_seen "$REPO" $S code "$REPO" a.ts "" && fail "seen: a write before the root's verified event is not" || ok
session_append "$REPO" $S "$(jq -nc --arg r "$REPO" '{t:"write",root:$r,rel:"c.ts",kind:"code",via:"tool"}')"
session_seen "$REPO" $S code "$REPO" c.ts "" tool && ok || fail "seen: the same write by the same route"
session_seen "$REPO" $S code "$REPO" c.ts "" bash && fail "seen: a Bash write is not the same as a tool write" || ok
# session_seen_many answers the same five questions in one read (#277).
SEEN_CANDS=(code "$REPO/mod" m.ts a1 "" code "$REPO/mod" m.ts "" "" code "$REPO" a.ts "" ""
  code "$REPO" c.ts "" tool code "$REPO" c.ts "" bash)
eq "$(session_seen_many "$REPO" $S "${SEEN_CANDS[@]}" | tr '\n' ' ')" "0 3 " "seen many: the entries session_seen finds, by index"
eq "$(session_seen_many "$REPO" no-such-session "${SEEN_CANDS[@]}")" "" "seen many: nothing without a file"
# An agent-stop resets that subagent's seen writes (R16: a resumed subagent's
# repeated write is recorded, which makes it running again).
session_append "$REPO" $S '{"t":"agent-stop","agent":"a1"}'
session_seen "$REPO" $S code "$REPO/mod" m.ts a1 && fail "seen: a write before the subagent's agent-stop is not" || ok
session_seen "$REPO" $S code "$REPO" c.ts "" tool && ok || fail "seen: an agent-stop leaves the main session's writes seen"
eq "$(session_seen_many "$REPO" $S "${SEEN_CANDS[@]}" | tr '\n' ' ')" "3 " "seen many: an agent-stop resets that subagent's writes"
eq "$(session_armed_roots "$REPO" $S16 main 3600 | tr '\n' ' ')" "$REPO " "armed main: a subagent written to within the idle limit is running"
# Backdate the session's events by two hours: a2 ended without its SubagentStop.
F16=$(session_file "$REPO" $S16)
awk 'BEGIN { FS = OFS = "\t" } { $2 -= 7200; print }' "$F16" > "$F16.tmp" && mv "$F16.tmp" "$F16"
eq "$(session_armed_roots "$REPO" $S16 main 3600 | tr '\n' ' ')" "$REPO $REPO/mod " "armed main: with an idle limit, an idle subagent counts as stopped"
eq "$(session_armed_roots "$REPO" $S16 main 0 | tr '\n' ' ')" "$REPO " "armed main: idle limit 0 is off"
session_append "$REPO" $S16 '{"t":"agent-stop"}'
eq "$(session_armed_roots "$REPO" $S16 main | tr '\n' ' ')" "$REPO $REPO/mod " "armed main: an agent-less agent-stop stops every subagent"

# session_append_many: every event in the arguments, each its own line with
# "at"; an argument without "=" starts the next event; one with a bad type
# or key is dropped.
S=s5m
session_append_many "$REPO" $S pre root=/r rel=a.md blob= Bad x=1 verified Root=/r \
  write root=/r rel=a.md kind=file via=bash blob=b1
eq "$(session_events "$REPO" $S | jq -r '[.t, .rel, (.at | type)] | join(" ")' | tr '\n' ',')" "pre a.md number,write a.md number," \
  "append many: events in order, each stamped, non-events dropped"

# --- Bash writes as before/after pairs (the Stop gate's content checks) ------------------
S=s5b
ev() { session_append "$REPO" $S "$(jq -nc --arg r "$REPO" --argjson e "$1" '$e + {root: $r}')"; }
ev '{"t":"pre","rel":"d.md","blob":""}'
ev '{"t":"write","rel":"d.md","kind":"file","via":"bash","blob":"b1"}'
ev '{"t":"write","rel":"d.md","kind":"file","via":"bash","blob":"b2"}'
ev '{"t":"pre","rel":"d.md","blob":"b2x"}'
ev '{"t":"write","rel":"d.md","kind":"file","via":"bash","blob":"b3"}'
ev '{"t":"write","rel":"d.md","kind":"file","via":"tool"}'
ev '{"t":"write","rel":"d.md","kind":"file","via":"bash","blob":"b4"}'
ev '{"t":"write","rel":"e.md","kind":"file","via":"bash","blob":""}'
ev '{"t":"write","rel":"f.md","kind":"file"}'
eq "$(session_bash_writes "$REPO" $S | cut -f2- | tr '\t\n' ' |')" "d.md - b1|d.md b1 b2|d.md b2x b3|d.md ? b4|e.md ? -|" \
  "bash writes: before is the pre snapshot, else the previous after, else unknown after a tool write; a removal is a pair whose after is \"-\"; a write without a blob is left out"

# --- checked: what the Stop gate's content checks last passed, per file ------------------
S=s5c
eq "$(session_content_checked "$REPO" $S)" "" "content checked: nothing without an event"
ev '{"t":"checked","rel":"d.md","blob":"b1","pairs":1,"sig":"r1 .ai"}'
ev '{"t":"checked","rel":"e.md","blob":"b9","pairs":2,"sig":"r1 "}'
ev '{"t":"checked","rel":"d.md","blob":"b2","pairs":3,"sig":"r1 .ai"}'
ev '{"t":"checked","rel":"f.md","blob":"b1","pairs":"x1","sig":"r1 .ai"}'
ev '{"t":"checked","rel":"g.md","blob":"b1","pairs":1}'
ev '{"t":"checked","rel":"h.md","blob":"b1","pairs":1,"sig":"r1\t.ai"}'
ev '{"t":"write","rel":"i.md","kind":"file","via":"bash","blob":"b1"}'
eq "$(session_content_checked "$REPO" $S | cut -f2- | LC_ALL=C sort | tr '\t\n' '~|')" "d.md~b2~3~r1 .ai|e.md~b9~2~r1 |" \
  "content checked: the last event per file; one with a field missing, of the wrong type or holding a tab is dropped"

# --- TTLs --------------------------------------------------------------------------------

NOW=$(date +%s)
raw() { printf '%s\n' "$2" >> "$FILE/$1.jsonl"; }  # an event with its own "at"

mkdir -p "$ROOT/wt-alive"
raw iso1 "{\"t\":\"isolation\",\"mode\":\"worktree\",\"path\":\"$ROOT/wt-alive\",\"at\":$((NOW - 60))}"
session_isolation "$REPO" iso1
eq "$ISO_MODE|$ISO_PATH" "worktree|$ROOT/wt-alive" "isolation: the session's decision"
# #416: inside one session id a decision has no age limit. A session resumed
# the next day keeps its answer. #622: nor does a worktree removed after its
# merge end it: the session stays in worktree mode, with no path.
raw iso2 "{\"t\":\"isolation\",\"mode\":\"develop\",\"at\":$((NOW - 3 * 86400))}"
session_isolation "$REPO" iso2
eq "$ISO_MODE|$ISO_GONE_PATH" "develop|" "isolation: a days-old decision of the same session still decides (#416)"
raw iso5 "{\"t\":\"isolation\",\"mode\":\"worktree\",\"path\":\"$ROOT/wt-alive\",\"at\":$((NOW - 3 * 86400))}"
session_isolation "$REPO" iso5
eq "$ISO_MODE|$ISO_PATH" "worktree|$ROOT/wt-alive" "isolation: an old worktree decision whose worktree exists still decides"
raw iso6 "{\"t\":\"isolation\",\"mode\":\"worktree\",\"path\":\"$ROOT/wt-gone\",\"at\":$((NOW - 60))}"
session_isolation "$REPO" iso6
eq "$ISO_MODE|$ISO_PATH" "worktree|" "isolation: a worktree decision whose worktree is gone still decides, with no path (#622)"
eq "$ISO_GONE_PATH" "$ROOT/wt-gone" "isolation: the worktree that is gone is reported"
session_isolation "$REPO" iso1
eq "$ISO_GONE_PATH" "" "isolation: a decision whose worktree exists reports nothing gone"
raw iso7 "{\"t\":\"isolation\",\"mode\":\"develop\",\"path\":\"$ROOT/wt-gone\",\"at\":$((NOW - 60))}"
session_isolation "$REPO" iso7
eq "$ISO_MODE|$ISO_GONE_PATH" "develop|" "isolation: a missing path never ends a develop decision"
raw iso3 "{\"t\":\"isolation\",\"mode\":\"develop\",\"at\":$((NOW - 60))}"
raw iso3 "{\"t\":\"isolation\",\"mode\":\"\",\"path\":\"\",\"at\":$((NOW - 30))}"
session_isolation "$REPO" iso3
eq "$ISO_MODE" "" "isolation: a reset (empty mode) clears the decision"
raw iso3 "{\"t\":\"isolation\",\"mode\":\"worktree\",\"at\":$((NOW - 10))}"
session_isolation "$REPO" iso3
eq "$ISO_MODE" "worktree" "isolation: the last event decides"
raw iso4 "{\"t\":\"isolation\",\"mode\":\"develop\",\"at\":\"garbage\"}"
session_isolation "$REPO" iso4
eq "$ISO_MODE" "" "isolation: an unreadable at decides nothing"
session_isolation "$REPO" iso-none
eq "$ISO_MODE" "" "isolation: another session's decision is never read (#146)"

raw imp1 "{\"t\":\"implement\",\"state\":\"start\",\"at\":$((NOW - 60))}"
session_implement_active "$REPO" imp1 && ok || fail "implement: a fresh start is active"
raw imp1 "{\"t\":\"implement\",\"state\":\"stop\",\"at\":$((NOW - 30))}"
session_implement_active "$REPO" imp1 && fail "implement: a stop ends it" || ok
raw imp2 "{\"t\":\"implement\",\"state\":\"start\",\"at\":$((NOW - HOOK_DECISION_TTL - 1))}"
session_implement_active "$REPO" imp2 && fail "implement: a start past the TTL is a crashed run" || ok
raw imp3 "{\"t\":\"implement\",\"state\":\"start\",\"at\":$((NOW + 3600))}"
session_implement_active "$REPO" imp3 && fail "implement: a future-dated start is not active" || ok
raw imp4 '{"t":"implement","state":"start","at":"garbage"}'
session_implement_active "$REPO" imp4 && fail "implement: an unreadable at is not active" || ok
session_implement_active "$REPO" imp1-other && fail "implement: another session's run does not count" || ok

# --- the 2.x state is not imported (#266) ---------------------------------------------------
# 2.12 imported the /tmp write ledger and the implement and isolation
# markers once per session, "for one minor release". 3.0 ships without the
# shim: update tells the user to finish open sessions first. A state file
# is created only by a 3.0 write, and the 2.x files are left where they are.
MK="$ROOT/markers"
new_repo "$MK"
printf '{}\n' > "$MK/.myspec.json"
mkdir -p "$MK/.claude/state/isolation"
LEGACY="/tmp/.myspec-session-writes-myspec-test-$$-old1"
trap 'rm -rf "$ROOT" "$LEGACY"' EXIT
printf 'code\t%s\ta.ts\nverified\t%s\t-\ncode\t%s\tb.ts\n' "$MK" "$MK" "$MK" > "$LEGACY"
printf '{"started_at":%d,"feature":"f"}\n' "$((NOW - 120))" > "$MK/.claude/state/implement-in-progress.json"
printf '{"mode":"worktree","worktree_path":"/w/x","decided_at":%d}\n' "$((NOW - 60))" > "$MK/.claude/state/isolation/mk1.json"
eq "$(session_armed_roots "$MK" "myspec-test-$$-old1")" "" "no shim: the /tmp ledger arms nothing"
[ -f "$LEGACY" ] && [ ! -e "$LEGACY.imported" ] && ok || fail "no shim: the /tmp ledger is left alone, not renamed .imported"
session_implement_active "$MK" mk1 && fail "no shim: a fresh implement marker is not an implement start" || ok
session_isolation "$MK" mk1
eq "$ISO_MODE|$ISO_PATH" "|" "no shim: the session's isolation marker is not a decision"
[ -f "$MK/.claude/state/isolation/mk1.json" ] && [ ! -e "$MK/.claude/state/isolation/mk1.json.imported" ] && ok || fail "no shim: the isolation marker is left alone"
[ ! -e "$MK/.claude/state/sessions/mk1.jsonl" ] && [ ! -e "$MK/.claude/state/sessions/mk1.tsv" ] && ok || fail "no shim: a read creates no state file"
session_append "$MK" mk1 "$(jq -nc --arg r "$MK" '{t:"write",root:$r,rel:"n.ts",kind:"code"}')"
eq "$(session_events "$MK" mk1 | jq -r '.t' | tr '\n' ' ')" "write " "no shim: the first write is the file's first event; nothing was imported ahead of it"

# session_tracked_at: the home or the checkout written to carries the config.
mkdir -p "$ROOT/trk/home" "$ROOT/trk/wt/.claude" "$ROOT/trk/none"
printf '{}\n' > "$ROOT/trk/wt/.claude/verification.json"
session_tracked_at "$ROOT/trk/home" "$ROOT/trk/wt" && ok || fail "session_tracked_at: a checkout with its own stop gate counts"
session_tracked_at "$ROOT/trk/home" "$ROOT/trk/none" && fail "session_tracked_at: neither tracked" || ok
session_tracked_at "$ROOT/trk/home" "" && fail "session_tracked_at: an empty checkout is not tracked" || ok

# An append to a state file whose last line was cut short (a writer killed
# mid-write) starts on a fresh line: glued to the fragment, the new event
# would be skipped with it.
printf '{"t":"write","root":"%s","rel":"a.ts","kind":"co' "$MK" > "$MK/.claude/state/sessions/mk3.jsonl"
session_append "$MK" mk3 '{"t":"isolation","mode":"develop","path":"","note":""}'
session_isolation "$MK" mk3
eq "$ISO_MODE" "develop" "an append after a truncated last line is read"

printf '\n%d passed, %d failed\n' "$PASS" "$FAIL"
[ "$FAIL" -eq 0 ]
