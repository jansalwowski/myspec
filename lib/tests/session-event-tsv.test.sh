#!/usr/bin/env bash
# lib/session-event.sh: the .tsv session-state format and its awk queries
# against the deprecated .jsonl format and its jq queries (#841).
#
# Covers: every query gives the same bytes for the same events stored as
# .tsv (awk) and as .jsonl (jq), for a scripted mix (subagents, agent-stop
# with and without an agent, verified with and without one, the idle rule,
# pre/write pairs, checked events, an isolation reset, implement start and
# stop), for roots verified before their first code write (#862) and for
# a few thousand seeded random events; under every awk
# installed (BWK awk, mawk, gawk, busybox) and under bash 3.2 where there is
# one (lib/tests/old-bash.sh); values holding a tab, a newline, a backslash,
# "=", UTF-8 and a leading "-" round-trip; the format choice (an existing
# .jsonl stays .jsonl, a new session writes .tsv, session_claims and
# session_ids see both); a .tsv session with no jq on PATH.
#
# Usage: session-event-tsv.test.sh
#
# SC2016: the queries are single-quoted on purpose; run_queries and compare
# expand them with eval. SC1003: the backslashes in ODD_RELS are values.
# shellcheck disable=SC2016,SC1003

set -uo pipefail

HERE=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
LIB="$HERE/../session-event.sh"
command -v jq >/dev/null 2>&1 || { echo "FATAL: jq is required" >&2; exit 1; }

# One pass per bash: the one on PATH, then an old one (old-bash.sh).
if [ -z "${SE_TSV_PASS:-}" ]; then
  # shellcheck source=lib/tests/old-bash.sh
  . "$HERE/old-bash.sh"
  SCRATCH=$(cd "$(mktemp -d)" && pwd -P)
  trap 'rm -rf "$SCRATCH"' EXIT
  old_bash_dirs "$SCRATCH"
  status=0
  for dir in "${TEST_BASH_DIRS[@]}"; do
    SE_TSV_PASS=1 PATH="${dir:+$dir:}$PATH" bash "${BASH_SOURCE[0]}" || status=1
  done
  exit "$status"
fi

# shellcheck source=lib/session-event.sh
. "$LIB"
# shellcheck source=lib/tests/hide-jq.sh
. "$HERE/hide-jq.sh"

ROOT=$(cd "$(mktemp -d)" && pwd -P)
trap 'rm -rf "$ROOT"' EXIT

PASS=0
FAIL=0
ok()   { PASS=$((PASS + 1)); }
fail() { FAIL=$((FAIL + 1)); printf 'FAIL  %s\n' "$1" >&2; }
eq() { if [ "$1" = "$2" ]; then ok; else fail "$3 (want '$2', got '$1')"; fi; }

echo "bash $BASH_VERSION"

# Appends take their time from `date +%s`: FAKE_AT pins it, so the .tsv and
# the .jsonl copy of an event carry the same "at". Unset, the real clock.
date() {
  if [ -n "${FAKE_AT:-}" ] && [ "${1:-}" = +%s ]; then
    printf '%s\n' "$FAKE_AT"
  else
    command date "$@"
  fi
}

git_() { git -c user.email=t@t -c user.name=t "$@"; }
REPO="$ROOT/repo"
git_ init -q -b main "$REPO" && git_ -C "$REPO" commit -q --allow-empty -m init
printf '{}\n' > "$REPO/.myspec.json"
STATE="$REPO/.claude/state/sessions"
mkdir -p "$STATE" "$ROOT/wt-alive"

# pair <name>: a .tsv session T_<name> and a .jsonl one J_<name>, which an
# existing (empty) .jsonl file keeps on the jq path.
pair() { : > "$STATE/j-$1.jsonl"; }
both() {  # <name> <type> [key=value...]
  local n="$1"
  shift
  session_append "$REPO" "t-$n" "$@" || fail "append to t-$n: $*"
  session_append "$REPO" "j-$n" "$@" || fail "append to j-$n: $*"
}
both_many() {  # <name> <events...>
  local n="$1"
  shift
  session_append_many "$REPO" "t-$n" "$@"
  session_append_many "$REPO" "j-$n" "$@"
}

# The queries, each printed with its exit status, so the compare is byte for
# byte (a $(...) drops trailing newlines; the status marker keeps them).
iso() { session_isolation "$@"; printf '%s|%s|%s' "$ISO_MODE" "$ISO_PATH" "$ISO_GONE_PATH"; }
QUERIES=()
query() { QUERIES+=("$*"); }
run_queries() {  # <session id> -> every query's output
  local q
  local -a a
  for q in "${QUERIES[@]}"; do
    eval "a=($q)"
    printf '== %s\n' "$q"
    "${a[0]}" "$REPO" "$1" "${a[@]:1}"
    printf '\n[rc=%s]\n' "$?"
  done
}
# #817 was a mawk-only bug. Each awk found that is neither the awk on PATH
# nor one listed before it gets a bin directory whose `awk` is it.
AWK_DIRS=()
awk_paths=("$(command -v awk)")
for a in /usr/bin/awk mawk gawk busybox; do
  p=$(command -v "$a" 2>/dev/null) || continue
  for q in "${awk_paths[@]}"; do
    [ ! "$p" -ef "$q" ] || { echo "awk: $a is $q, compared already"; continue 2; }
  done
  d="$ROOT/awk-$(basename "$a")"
  mkdir -p "$d"
  if [ "$a" = busybox ]; then
    "$p" awk 'BEGIN {}' 2>/dev/null || continue
    printf '#!/bin/sh\nexec %s awk "$@"\n' "$p" > "$d/awk"
    chmod +x "$d/awk"
  else
    ln -sf "$p" "$d/awk"
  fi
  awk_paths+=("$p")
  AWK_DIRS+=("$d")
  echo "awk: $a"
done
command -v mawk >/dev/null 2>&1 || echo "note: no mawk here; CI's ubuntu awk is mawk"

# compare <name> <label> [every-awk]: every query over t-<name> against
# j-<name>, one result per query, so a failure names it. With every-awk the
# .tsv side runs again under each AWK_DIRS awk; the .jsonl side runs no awk,
# so its one answer serves them all.
compare() {
  local n="$1" label="$2" q d out_t out_j
  local -a a
  local -a dirs=("")
  [ -z "${3:-}" ] || dirs+=(${AWK_DIRS[@]+"${AWK_DIRS[@]}"})
  for q in "${QUERIES[@]}"; do
    eval "a=($q)"
    out_j=$("${a[0]}" "$REPO" "j-$n" "${a[@]:1}"; printf '[rc=%s]' "$?")
    for d in "${dirs[@]}"; do
      out_t=$([ -z "$d" ] || PATH="$d:$PATH"; "${a[0]}" "$REPO" "t-$n" "${a[@]:1}"; printf '[rc=%s]' "$?")
      if [ "$out_t" = "$out_j" ]; then ok; else
        fail "$label${d:+, ${d##*/}}: $q differs"
        printf '  tsv:   %q\n  jsonl: %q\n' "$out_t" "$out_j" >&2
      fi
    done
  done
}

R="$REPO"
SUB="$REPO/sub"
R2="$ROOT/other repo/ża"
NESTF="$ROOT/nested"
printf '%s\n' "$SUB" > "$NESTF"
ODD_RELS=($'tab\there.md' $'nl\nhere.md' 'back\slash\t.md' 'eq=sign=.md' 'zażółć gęślą.md' '-lead.md' '\' 'trail\')

query session_events
query session_armed_roots
query session_armed_roots own
query session_armed_roots main
query session_armed_roots main 3600
query session_armed_roots main 0
query session_armed_roots agent:a1
query session_armed_roots agent:a2
query session_armed_roots agent:a3
query session_armed_roots agent:none
query session_armed_roots a1
query session_written
query session_written '"$R"'
query session_written '"$R"' a1
query session_written '"$SUB"'
query session_written '""' a2
query session_written '"$R2"'
query session_write_roots_under '"$R"'
query session_stamp_facts '"$R"' '"$NESTF"'
query session_stamp_facts '"$R2"' /dev/null
query session_bash_writes
query session_content_checked
for c in 'code "$R" a.ts "" tool' 'code "$R" a.ts "" ""' 'code "$SUB" m.ts a1 ""' 'code "$SUB" n.ts a1 ""' \
    'code "$R2" x.ts a2 ""' 'file "$R" d.md "" bash' 'file "$R" d.md a1 bash' 'code "$R" c.ts "" ""' \
    'code "$R3" r3.ts "" ""' 'code "$R" "${ODD_RELS[0]}" "" ""' 'code "$R" "${ODD_RELS[1]}" "" ""' \
    'code "$R" "${ODD_RELS[2]}" "" ""' 'code "$R" x "" ""' 'code "$SUB" n.ts a1 tool' 'code "$R2" y.ts a2 tool' 'code "$R2" x.ts a2 tool'; do
  query session_seen "$c"
done
query session_seen_many 'code "$R" a.ts "" tool code "$SUB" m.ts a1 "" code "$SUB" n.ts a1 "" code "$R2" x.ts a2 "" file "$R" d.md "" bash code "$R" c.ts "" "" code "$R3" r3.ts "" "" code "$R" "${ODD_RELS[0]}" "" "" code "$R" "${ODD_RELS[1]}" "" ""'
query session_isolation_last
query iso
query session_visibility github.com/o/r
query session_visibility github.com/o/none
query session_notice_count guard-settings
query session_notice_count other
query _session_claim_paths 0
query _session_claim_paths '"$MID"'
query session_implement_started
query session_implement_active

# --- a scripted mix -------------------------------------------------------------------

R3="$ROOT/r3"
NOW=$(command date +%s)
# shellcheck disable=SC2034 # read by the queries compare evals
MID=$((NOW - 4000))
pair mix
FAKE_AT=$((NOW - 8000))
both mix write "root=$R" rel=a.ts kind=code via=tool
both mix write "root=$SUB" rel=m.ts kind=code via=tool agent=a1
both mix write "root=$R2" rel=x.ts kind=code via=tool agent=a2
both mix write "root=$R" rel=old.ts kind=code via=tool agent=a3
FAKE_AT=$((NOW - 7000))
both_many mix pre "root=$R" rel=d.md blob= \
  write "root=$R" rel=d.md kind=file via=bash blob=b1 agent=a1 \
  write "root=$R" rel=d.md kind=file via=bash blob=b2 \
  pre "root=$R" rel=d.md blob=b2x \
  write "root=$R" rel=d.md kind=file via=bash blob=b3 \
  write "root=$R" rel=d.md kind=file via=tool \
  write "root=$R" rel=d.md kind=file via=bash blob=b4 \
  write "root=$R" rel=e.md kind=file via=bash blob= \
  pre "root=$R" rel=f.md \
  write "root=$R" rel=f.md kind=file via=bash blob=@
FAKE_AT=$((NOW - 6000))
both mix checked "root=$R" rel=d.md blob=b1 pairs=1 "sig=r1 .ai"
both mix checked "root=$R" rel=e.md blob=b9 pairs=2 "sig=r1 "
both mix checked "root=$R" rel=d.md blob=b2 pairs=3 "sig=r1 .ai"
both mix checked "root=$R" rel=g.md blob=b1 pairs=x1 sig=s
both mix checked "root=$R" rel=h.md blob=b1 pairs=1
both mix checked "root=$R" rel=i.md blob=b1 pairs=1 $'sig=r1\t.ai'
both mix checked "root=$R" rel=j.md blob=b1 pairs=0 sig=s
both mix verified "root=$R" agent=a1
both mix agent-stop agent=a1
FAKE_AT=$((NOW - 5000))
both mix write "root=$SUB" rel=n.ts kind=code via=tool agent=a1
both mix verified "root=$R3"
both mix write "root=$R3" rel=r3.ts kind=code via=tool
both mix verified "root=$R"
FAKE_AT=$((NOW - 3000))
both mix write "root=$R" rel=c.ts kind=code
both mix agent-stop
both mix isolation mode=worktree "path=$ROOT/wt-alive" note=n1
both mix isolation mode= path=
both mix verified "root=$SUB" agent=a2
both mix visibility repo=github.com/o/r value=public
both mix visibility repo=github.com/o/r value=private
both mix notice what=guard-settings
both mix implement state=start
both mix implement state=stop
FAKE_AT=$((NOW - 100))
both mix write "root=$R2" rel=y.ts kind=code via=tool agent=a2
for rel in "${ODD_RELS[@]}"; do
  both mix write "root=$R" "rel=$rel" kind=code
  both mix write "root=$SUB" "rel=$rel" kind=file via=bash "blob=$rel"
done
both mix custom k=v $'note=line\nbreak' 'path=-x=y'
both mix isolation mode=develop path= $'note=multi\tnote' branch=feat/x
both mix implement state=start
# A root only a subagent wrote, then verified for that subagent: no longer armed.
both mix write "root=$ROOT/by-agent" rel=z.ts kind=code agent=a3
both mix verified "root=$ROOT/by-agent" agent=a3
unset FAKE_AT
[ -f "$STATE/t-mix.tsv" ] && [ ! -e "$STATE/t-mix.jsonl" ] && ok || fail "format: a new session writes .tsv"
[ -s "$STATE/j-mix.jsonl" ] && [ ! -e "$STATE/j-mix.tsv" ] && ok || fail "format: a session with a .jsonl file keeps appending to it"
eq "$(wc -l < "$STATE/t-mix.tsv" | tr -d ' ')" "$(wc -l < "$STATE/j-mix.jsonl" | tr -d ' ')" "format: one line per event in both"
compare mix "mix" every-awk
eq "$(session_armed_roots "$REPO" t-mix | tr '\n' '|')" "$R|$SUB|$R2|$R3|" "mix: armed roots, first-written order"
eq "$(session_armed_roots "$REPO" t-mix main 3600 | tr '\n' '|')" "$R|$SUB|$R3|" "mix: a3 and a1 count as stopped, a2 is running"

# --- a root verified before its first code write (#862) ----------------------------------
# Each such root is armed by that write, at the place of its first code
# write, in both readers: agent-less verified, a subagent's verified, and a
# root verified twice before it is written.
pair vf
VA="$ROOT/vf-a" VB="$ROOT/vf-b" VC="$ROOT/vf-c" VD="$ROOT/vf-d"
FAKE_AT=$((NOW - 500))
both vf verified "root=$VA"
both vf verified "root=$VB" agent=a1
both vf write "root=$VC" rel=c.ts kind=code
both vf verified "root=$VD"
both vf verified "root=$VD"
both vf write "root=$VA" rel=a.ts kind=code
both vf write "root=$VB" rel=b.ts kind=code agent=a1
both vf write "root=$VD" rel=d.ts kind=code agent=a2
both vf agent-stop agent=a2
unset FAKE_AT
compare vf "verified first" every-awk
for s in t j; do
  eq "$(session_armed_roots "$REPO" $s-vf | tr '\n' '|')" "$VC|$VA|$VB|$VD|" "verified first ($s): armed in first-written order"
  eq "$(session_armed_roots "$REPO" $s-vf main | tr '\n' '|')" "$VC|$VA|$VD|" "verified first ($s): main scope, a2 stopped, a1 running"
  eq "$(session_armed_roots "$REPO" $s-vf agent:a1)" "$VB" "verified first ($s): the subagent's scope"
done

# Values round-trip, byte for byte.
want=$(for rel in a.ts c.ts old.ts "${ODD_RELS[@]}"; do printf '%s\n' "$rel"; done | LC_ALL=C sort -u)
eq "$(session_written "$REPO" t-mix "$R" | grep -v '^sub/' | grep -v '^[d-j]\.md$')" "$want" "round-trip: tab, newline, backslash, =, UTF-8 and a leading - in a value"
eq "$(session_events "$REPO" t-mix | jq -r 'select(.t == "custom") | .note')" $'line\nbreak' "round-trip: a newline in another field"
IFS=$'\037' read -r m p a _ b n <<< "$(session_isolation_last "$REPO" t-mix)"
eq "$m|$b|$n" $'develop|feat/x|multi\tnote' "round-trip: a tab in a note, the branch before it"
eq "$(session_events "$REPO" t-mix | jq -c 'select(.t == "checked" and .rel == "d.md") | .pairs' | head -1)" 1 "events: pairs reads back as a number"

# --- a large seeded random sequence -----------------------------------------------------

RANDOM=841
# pk <var> <choice>...: sets <var> to one choice, with no subshell.
pk() { local _pk_v="$1"; shift; local -a _pk_xs=("$@"); printf -v "$_pk_v" '%s' "${_pk_xs[RANDOM % ${#_pk_xs[@]}]}"; }
pair rnd
# R4 only ever gets subagent writes, so its arming rests on the agents
# alone (nag). The armed queries are compared every 250 events: the end
# state alone hides most of the reduce steps.
R4="$ROOT/agents-only"
roots=("$R" "$SUB" "$R2" "$R3" "$R4")
rels=(a.ts b.md c.ts "${ODD_RELS[0]}" "${ODD_RELS[2]}" d.md)
agents=("" "" a1 a2 a3)
FAKE_AT=$((NOW - 20000))
r="" p="" a="" x1="" x2="" b="" m="" w="" s="" v=""
n=0
while [ "$n" -lt 3000 ]; do
  batch=()
  for _ in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18 19 20 21 22 23 24 25; do
    pk r "${roots[@]}"; pk p "${rels[@]}"; pk a "${agents[@]}"
    [ "$r" = "$R4" ] && [ -z "$a" ] && a=a1
    pk x1 code code file; pk x2 tool bash; pk b b1 b2 '' @; pk m develop worktree ''
    pk w "$ROOT/wt-alive" "$ROOT/gone" ''; pk s start stop; pk v public private
    case $((RANDOM % 20)) in
      0|1|2|3|4|5|6|7) batch+=(write "root=$r" "rel=$p" "kind=$x1" "via=$x2" ${a:+"agent=$a"}) ;;
      8|9) batch+=(write "root=$r" "rel=$p" kind=file via=bash "blob=$b" ${a:+"agent=$a"}) ;;
      10|11) batch+=(pre "root=$r" "rel=$p" "blob=${b%@}") ;;
      12|13) batch+=(verified "root=$r" ${a:+"agent=$a"}) ;;
      14) batch+=(agent-stop ${a:+"agent=$a"}) ;;
      15) batch+=(checked "root=$r" "rel=$p" "blob=$b" "pairs=$((RANDOM % 4))" "sig=s$((RANDOM % 2))") ;;
      16) batch+=(isolation "mode=$m" "path=$w") ;;
      17) batch+=(implement "state=$s") ;;
      18) batch+=(visibility repo=github.com/o/r "value=$v") ;;
      19) batch+=(notice "what=$x1") ;;
    esac
    n=$((n + 1))
  done
  both_many rnd "${batch[@]}"
  if [ $((n % 250)) = 0 ]; then
    # The real clock for the idle rule, as jq's now has.
    fa=$FAKE_AT
    unset FAKE_AT
    for q in '' own main 'main 3600' agent:a1 agent:a3; do
      # shellcheck disable=SC2086 # the scope and the idle limit are two words
      eq "$(session_armed_roots "$REPO" t-rnd $q)" "$(session_armed_roots "$REPO" j-rnd $q)" "random, $n events: armed_roots $q"
    done
    FAKE_AT=$fa
  fi
  FAKE_AT=$((FAKE_AT + RANDOM % 15))
done
unset FAKE_AT
eq "$(wc -l < "$STATE/t-rnd.tsv" | tr -d ' ')" 3000 "random: 3000 events written"
compare rnd "random" every-awk

# --- the format choice ------------------------------------------------------------------
# The deprecated JSON form appends to a .jsonl session through the jq
# writer it always used.
session_append "$REPO" j-mix '{"t":"notice","what":"legacy"}' && ok || fail "format: the JSON form appends to a .jsonl session"
eq "$(tail -1 "$STATE/j-mix.jsonl" | jq -c 'del(.at)')" '{"t":"notice","what":"legacy"}' "format: as JSON"
eq "$(session_ids "$REPO" | grep -cE '^(t-mix|j-mix)$')" 2 "session_ids: both formats"
# session_claims sees a claim in either format.
session_append "$REPO" claim-t isolation mode=worktree "path=$ROOT/claim-tsv"
printf '{"t":"write","root":"%s","rel":"a","kind":"code","at":%s}\n' "$ROOT/claim-jsonl" "$NOW" > "$STATE/claim-j.jsonl"
session_claims "$REPO" $((NOW - 60)) "$ROOT/claim-tsv" && ok || fail "claims: a .tsv session's worktree"
session_claims "$REPO" $((NOW - 60)) "$ROOT/claim-jsonl" && ok || fail "claims: a .jsonl session's root"
session_claims "$REPO" $((NOW - 60)) "$ROOT/claim-none" && fail "claims: a path no session names" || ok

# --- both files ---------------------------------------------------------------------------
# A session this version started in .tsv, then an older hook (which knows
# only .jsonl) appended to it: t-two holds the events in both files, j-two
# the same events in one .jsonl. No event of either file is lost.
pair two
FAKE_AT=$((NOW - 3000))
both two isolation mode=worktree "path=$ROOT/wt-alive" note=n
both two write "root=$R" rel=a.ts kind=code via=tool
both two write "root=$SUB" rel=s.ts kind=code via=tool agent=a1
both two pre "root=$R" rel=d.md blob=b1
both two write "root=$R" rel=d.md kind=file via=bash blob=b2
both two checked "root=$R" rel=d.md blob=b2 pairs=1 sig=s
both two implement state=start
FAKE_AT=$((NOW - 2000))
printf '{"t":"write","root":"%s","rel":"o.ts","kind":"code","at":%s}\n' "$R2" "$FAKE_AT" >> "$STATE/t-two.jsonl"
session_append "$REPO" j-two write "root=$R2" rel=o.ts kind=code
tsv_lines=$(wc -l < "$STATE/t-two.tsv" | tr -d ' ')
FAKE_AT=$((NOW - 1000))
both two write "root=$R3" rel=n.ts kind=code via=tool agent=a2
both two verified "root=$SUB" agent=a1
both two visibility repo=github.com/o/r value=public
unset FAKE_AT
eq "$(wc -l < "$STATE/t-two.tsv" | tr -d ' ')" "$tsv_lines" "both files: appends go to the .jsonl"
compare two "both files"
eq "$(session_isolation_last "$REPO" t-two | cut -d"$(printf '\037')" -f1)" worktree "both files: the isolation decision in the .tsv still counts"
eq "$(session_armed_roots "$REPO" t-two | tr '\n' '|')" "$R|$R2|$R3|" "both files: writes in either file arm"
# Merged by "at", whichever file holds the event.
printf 'notice\t%s\twhat=mid\t.\nnotice\t%s\twhat=late\t.\n' $((NOW - 2500)) $((NOW - 1500)) >> "$STATE/t-two.tsv"
eq "$(session_events "$REPO" t-two | jq -r '.what // .rel // empty' | grep -xE 'mid|o.ts|late|n.ts' | tr '\n' ' ')" "mid o.ts late n.ts " "both files: events in order of at"

# --- no jq ----------------------------------------------------------------------------------
NOJQ=$(path_without_jq "$ROOT/nojq")
with_jq=$(run_queries t-mix)
(
  PATH="$NOJQ"
  hash -r
  command -v jq >/dev/null 2>&1 && { echo "FATAL: jq still on PATH" >&2; exit 1; }
  [ "$(run_queries t-mix)" = "$with_jq" ] || { echo "no jq: the .tsv queries changed" >&2; exit 1; }
  session_append "$REPO" t-nojq write "root=$R" rel=z.ts kind=code || exit 1
  [ "$(session_armed_roots "$REPO" t-nojq)" = "$R" ] || exit 1
  bash "$LIB" --root "$REPO" append t-nojq verified "root=$R" || exit 1
  [ "$(bash "$LIB" --root "$REPO" events t-nojq | wc -l | tr -d ' ')" = 2 ] || exit 1
  [ -z "$(session_armed_roots "$REPO" t-nojq)" ] || exit 1
  # A .jsonl session needs jq: its queries print nothing, the CLI says why.
  [ -z "$(session_events "$REPO" j-mix)" ] || exit 1
  ! bash "$LIB" --root "$REPO" events j-mix 2>/dev/null || exit 1
  ! session_append "$REPO" t-nojq '{"t":"write"}' || exit 1
) && ok || fail "no jq: a .tsv session is written and read without jq"
# A session with both files reads its .tsv alone, and takes no append: only
# jq reads its .jsonl, which a write could contradict (session_needs_jq).
jl=$(wc -l < "$STATE/t-two.jsonl" | tr -d ' ')
(
  PATH="$NOJQ"
  hash -r
  [ "$(session_isolation_last "$REPO" t-two | cut -d"$(printf '\037')" -f1)" = worktree ] || exit 1
  [ "$(session_armed_roots "$REPO" t-two | tr '\n' '|')" = "$R|$SUB|" ] || exit 1
  tl=$(wc -l < "$STATE/t-two.tsv")
  ! bash "$LIB" --root "$REPO" append t-two notice what=nojq 2>/dev/null || exit 1
  ! session_append "$REPO" t-two notice what=nojq || exit 1
  [ "$(wc -l < "$STATE/t-two.tsv")" = "$tl" ] || exit 1
) && ok || fail "no jq: a session with both files reads its .tsv and takes no append"
eq "$(wc -l < "$STATE/t-two.jsonl" | tr -d ' ')" "$jl" "no jq: the .jsonl is left as it is"

printf '\n%d passed, %d failed\n' "$PASS" "$FAIL"
[ "$FAIL" -eq 0 ]
