#!/usr/bin/env bash
# Fixture for json_str in lib/hook-core.sh, which builds the hook replies
# without jq (#829). Each string goes through json_str and back through
# `jq -j .`, and must come back byte for byte. The cases run under every bash
# old-bash.sh finds (macOS /bin/bash is 3.2) and in a UTF-8 caller locale
# when the machine has one. Then pretool_deny and decision_block run with jq
# off PATH and must still print valid JSON.
#
# Usage: json-str.test.sh

set -uo pipefail

HERE=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
CORE="$HERE/../hook-core.sh"
command -v jq >/dev/null 2>&1 || { echo "FATAL: jq is required" >&2; exit 1; }
# shellcheck source=lib/tests/old-bash.sh
. "$HERE/old-bash.sh"

PASS=0
FAIL=0
ok()   { PASS=$((PASS + 1)); }
fail() { FAIL=$((FAIL + 1)); printf 'FAIL  %s\n' "$1" >&2; }

ROOT=$(mktemp -d "${TMPDIR:-/tmp}/json-str.XXXXXX")
ROOT=$(cd "$ROOT" && pwd -P)
trap 'rm -rf "$ROOT"' EXIT
old_bash_dirs "$ROOT"

# A child bash prints json_str of the input file's bytes, so the case runs
# under the bash that PATH names, not the one running this suite.
# shellcheck disable=SC2016 # the child expands them
ENCODE='. "$1"; s=$(cat "$2"; printf .); json_str "${s%.}"'

# roundtrip <name> -> json_str of $ROOT/in parses back to the same bytes,
# under each bash and caller locale.
roundtrip() {
  local dir loc
  for dir in "${TEST_BASH_DIRS[@]}"; do
    for loc in "${LOCALES[@]}"; do
      if ! PATH="${dir:+$dir:}$PATH" LC_ALL=$loc bash -c "$ENCODE" _ "$CORE" "$ROOT/in" > "$ROOT/out" 2>"$ROOT/err"; then
        fail "$1 [${dir:-PATH bash} $loc]: json_str failed: $(cat "$ROOT/err")"; continue
      fi
      if ! jq -j . "$ROOT/out" > "$ROOT/back" 2>"$ROOT/err"; then
        fail "$1 [${dir:-PATH bash} $loc]: not valid JSON: $(head -c 200 "$ROOT/out")"; continue
      fi
      cmp -s "$ROOT/in" "$ROOT/back" && ok || fail "$1 [${dir:-PATH bash} $loc]: did not round-trip: $(head -c 200 "$ROOT/out")"
      [ "$(jq -r type "$ROOT/out")" = string ] && ok || fail "$1 [${dir:-PATH bash} $loc]: not one JSON string"
    done
  done
}
case_str() { printf '%s' "$2" > "$ROOT/in"; roundtrip "$1"; }

LOCALES=(C)
utf8=$(locale -a 2>/dev/null | grep -iE '^(C|en_US)\.utf-?8$' | head -1)
[ -n "$utf8" ] && LOCALES+=("$utf8")

case_str "empty string" ""
case_str "plain text" "plain text"
case_str "double quotes" 'say "hi" ""'
case_str "backslashes" "a\\b\\\\c\\\\\\"
case_str "backslash before a quote" '\"'
case_str "leading dash" "-n"
case_str "a lone dash" "-"
case_str "printf format text" '%s %d %b \n'
case_str "ampersands (bash 5.2 patsub_replacement)" 'a & b && c'
case_str "glob characters" '*?[a-z]{1,2}'
case_str "UTF-8" 'zażółć gęślą jaźń 日本語 🎉'
case_str "newlines" $'one\ntwo\n\nthree'
case_str "trailing newlines" $'end\n\n'
case_str "tab, CR, backspace, form feed" $'a\tb\rc\bd\fe'
i=1
all=""
while [ "$i" -lt 32 ]; do
  printf -v o '%03o' "$i"
  # shellcheck disable=SC2059 # the format is the byte's octal escape
  printf -v c "\\$o"
  case_str "control byte 0x$(printf '%02x' "$i")" "a${c}b"
  all="$all$c"
  i=$((i + 1))
done
case_str "every control byte 0x01-0x1f" "x${all}y\"\\${all}"
case_str "DEL" $'a\177b'

# A byte that is not UTF-8 (a check's output cut by tail -c) passes through.
# A JSON reader turns it into U+FFFD, as jq -Rs did, so the reply still parses.
printf 'cut \303' > "$ROOT/in"
bash -c "$ENCODE" _ "$CORE" "$ROOT/in" > "$ROOT/out"
[ "$(jq -r type "$ROOT/out" 2>/dev/null)" = string ] && ok || fail "invalid UTF-8: the reply is still a JSON string"

# Large strings: right, and fast. Substituting in one pass over the whole
# string is quadratic in the number of matches: 100 KB of quotes and
# newlines took minutes under bash 3.2 and 7 s under 5.2.
i=0
while [ "$i" -lt 2600 ]; do
  printf 'src/f%d.ts:%d: error "x" in C:\\path\tcol %d\n' "$i" "$i" "$i"
  i=$((i + 1))
done | head -c 102400 > "$ROOT/log"
printf '%*s' 102400 '' | tr ' ' 'x' > "$ROOT/plain"
printf '%*s' 51200 '' | sed 's/ /"\n/g' > "$ROOT/specials"
for f in log plain specials; do
  for dir in "${TEST_BASH_DIRS[@]}"; do
    t=$( { TIMEFORMAT=%R; time PATH="${dir:+$dir:}$PATH" bash -c "$ENCODE" _ "$CORE" "$ROOT/$f" > /dev/null; } 2>&1 )
    awk -v t="$t" 'BEGIN { exit !(t < 3) }' && ok || fail "json_str of 100 KB ($f) took ${t}s under ${dir:-PATH bash}, want under 3s"
  done
  cp "$ROOT/$f" "$ROOT/in"
  roundtrip "100 KB ($f)"
done

# The replies with jq off PATH: a bin dir with bash and the tools the child
# uses, and no jq.
BIN="$ROOT/bin"
mkdir -p "$BIN"
for tool in bash cat; do
  ln -s "$(command -v "$tool")" "$BIN/$tool"
done
if PATH="$BIN" bash -c 'command -v jq' >/dev/null 2>&1; then
  fail "fixture: jq still reachable on the restricted PATH"
fi
# shellcheck disable=SC2016 # the child expands them
out=$(PATH="$BIN" bash -c '. "$1"; pretool_deny "$2"' _ "$CORE" $'no "way"\n\tC:\\x' 2>"$ROOT/err")
eq_reason=$(printf '%s' "$out" | jq -r '.hookSpecificOutput.permissionDecision + "|" + .hookSpecificOutput.permissionDecisionReason' 2>/dev/null)
[ "$eq_reason" = $'deny|no "way"\n\tC:\\x' ] && ok || fail "pretool_deny without jq prints a valid deny (got: $out $(cat "$ROOT/err"))"
# shellcheck disable=SC2016 # the child expands them
out=$(PATH="$BIN" bash -c '. "$1"; decision_block "Fix %s:\n\n%s\n" a.ts "line \"1\""' _ "$CORE" 2>"$ROOT/err")
[ "$(printf '%s' "$out" | jq -r '.decision' 2>/dev/null)" = block ] && ok || fail "decision_block without jq prints a valid block (got: $out $(cat "$ROOT/err"))"
[ "$(printf '%s' "$out" | jq -j '.reason' 2>/dev/null)" = $'Fix a.ts:\n\nline "1"' ] && ok || fail "decision_block without jq keeps the formatted reason (got: $out)"
[ "$(printf '%s' "$out" | jq -j '.reason' | tail -c 1 | od -An -c | tr -d ' ')" = '\n' ] && ok || fail "decision_block without jq keeps a trailing newline"

printf '\n%d passed, %d failed\n' "$PASS" "$FAIL"
[ "$FAIL" -eq 0 ]
