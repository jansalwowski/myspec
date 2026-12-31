#!/usr/bin/env bash
# Tests for lib/command-scan.sh: the keep-mode encoding and its decoding.
# decode_word must give back every character sanitize_command keep encoded,
# under every bash the hooks run in: macOS ships 3.2, Linux CI and most
# hosts 5.x, where patsub_replacement (on by default since 5.2) makes an
# unquoted `&` in a ${var//pat/rep} replacement mean the matched text. A
# decoder that missed `&` left `&&` encoded, and guard-worktree-context.sh
# never saw the command after it (`sh -lc 'cd . && git rebase develop'`).

set -uo pipefail

HERE=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
# shellcheck source=lib/command-scan.sh
. "$HERE/../command-scan.sh"

PASS=0
FAIL=0
ok()   { PASS=$((PASS + 1)); }
fail() { FAIL=$((FAIL + 1)); printf 'FAIL  %s\n' "$1" >&2; }
eq()   { if [ "$1" = "$2" ]; then ok; else fail "$3 (want '$2', got '$1')"; fi; }

# Each encoded byte decodes to its character, alone and between letters.
check_byte() {  # check_byte <encoded byte> <character> <name>
  local out
  # The trailing x keeps a decoded newline from $( )'s trimming.
  eq "$(decode_word "$1"; printf x)" "$2x" "decode_word: $3"
  eq "$(decode_word "a$1b")" "a$2b" "decode_word: $3 inside a word"
  decode_word_to out "x$1$1y"
  eq "$out" "x$2$2y" "decode_word_to: $3 twice"
}
check_byte $'\037' ' ' "space"
check_byte $'\036' $'\n' "newline"
check_byte $'\021' '|' "pipe"
check_byte $'\022' '&' "ampersand"
check_byte $'\023' ';' "semicolon"
check_byte $'\024' '(' "open paren"
check_byte $'\025' ')' "close paren"
check_byte $'\026' '{' "open brace"
check_byte $'\027' '}' "close brace"
check_byte $'\030' '`' "backtick"
eq "$(decode_word $'\035'"quoted")" "quoted" "decode_word: the span marker is dropped"
eq "$(decode_word 'a\b&c')" 'a\b&c' "decode_word: a plain backslash and & pass through"

# Round trip: the quoted payload of a command, through the keep scan and
# back, is the text that was quoted.
roundtrip() {  # roundtrip <payload> <desc>
  local line word
  line=$(printf "sh -lc '%s'" "$1" | sanitize_command keep | split_segments | head -1)
  word=${line#*$'\t'}
  word=${word#sh -lc }
  eq "$(decode_word "$word")" "$1" "round trip: $2"
}
roundtrip 'cd . && git rebase develop' "&&"
roundtrip 'a || b; c | d & e' "|| ; | &"
# shellcheck disable=SC2016 # a literal backtick is the point
roundtrip '(cd x) { y; } `z`' "( ) { } backtick"
roundtrip $'one\ntwo  three' "newline and spaces"

# `>|` is a clobber redirect: its target stays in the segment (#348 review).
eq "$(printf '%s' 'echo x >| out.ts' | sanitize_command | split_segments | awk -F'\t' '$2 != ""')" $'^\techo x > out.ts' "split: >| keeps its target"
eq "$(printf '%s' 'ls | wc' | sanitize_command | split_segments | awk -F'\t' '$2 != ""' | wc -l | tr -d ' ')" "2" "split: a plain pipe still splits"

# split_segments names the link in front of each segment (#387 review).
# links [keep] <command>: the links of all segments, space-separated, less
# the two newlines sanitize_command always ends with.
links() {
  local k=""
  if [ "$1" = keep ]; then k=keep; shift; fi
  # shellcheck disable=SC2086 # an empty $k is no argument
  printf '%s' "$1" | sanitize_command $k | split_segments \
    | awk -F'\t' '{ l[NR] = $1 } END { for (i = 1; i <= NR - 2; i++) printf "%s ", l[i] }'
}
# shellcheck disable=SC2016 # literal backticks are the point
{
eq "$(links 'a && b')" '^ && + ' "links: && and its second character"
eq "$(links 'a || b')" '^ || + ' "links: ||"
eq "$(links 'a | b')" '^ | ' "links: a pipe"
eq "$(links 'a |& b')" '^ | + ' "links: |& is a pipe"
eq "$(links 'a & b')" '^ & ' "links: background &"
eq "$(links 'a; b')" '^ ; ' "links: ;"
eq "$(links $'a\nb')" '^ n ' "links: a newline"
eq "$(links $'a &&\nb')" '^ && + + ' "links: && then a newline continues the command"
eq "$(links $'a |  \nb')" '^ | + ' "links: | then blanks and a newline"
eq "$(links 'a 2>&1 | b')" '^ r | ' "links: 2>&1 is a redirect, not &"
eq "$(links 'a &> f && b')" '^ r && + ' "links: &> is a redirect"
eq "$(links 'a >&2; b <&0')" '^ r ; r ' "links: >&2 and <&0 are redirects"
eq "$(links '(a) { b; } `c`')" '^ ( ) { ; } ` ` ' "links: ( ) { } and backticks"
eq "$(links 'echo x >| f; y')" '^ ; ' "links: >| is no pipe"
eq "$(links keep 'cd "a b" && x')" '^ && + ' "links: the keep scan gives the same links"
}

# Quoting nests through $( ), ${ } and backticks inside a double-quoted
# word (#382): the inner quotes pair up, so a `>` in the inner string is not
# a redirect. A substitution inside double quotes is split open like an
# unquoted one, so the commands in it are still scanned.
# segs <command>: the plain scan's non-empty segments, as "<sep> <text>" / …
segs() {
  printf '%s' "$1" | sanitize_command | split_segments \
    | awk -F'\t' '$2 ~ /[^ ]/ { printf "%s%s %s", (n++ ? " / " : ""), $1, $2 }'
}
# shellcheck disable=SC2016 # literal $( ) and backticks are the point
{
eq "$(segs 'x="$(echo "a > b")"')" '^ x=Q$ / ( echo Q / ) Q' "nest: quotes inside \$( ) in a double-quoted word"
eq "$(segs 'until [ "$(psql db -Atc "select 1 where t > now()")" = "0" ]; do sleep 5; done')" '^ until [ Q$ / ( psql db -Atc Q / ) Q = Q ] / ;  do sleep 5 / ;  done' "nest: the polling loop of #382"
eq "$(segs 'x="$(a "$(b "$(c "d > e")")")"')" '^ x=Q$ / ( a Q$ / ( b Q$ / ( c Q / ) Q / ) Q / ) Q' "nest: three levels deep"
eq "$(segs 'x="`echo "a > b"`"')" '^ x=Q / ` echo Q / ` Q' "nest: quotes inside backticks in a double-quoted word"
eq "$(segs 'x="${y:-"a > b"}"')" '^ x=Q' "nest: quotes inside \${ } in a double-quoted word"
eq "$(segs "echo \"\${a:-\${b:-it's}}\"; git checkout main")" '^ echo Q / ;  git checkout main' "nest: a quote in a nested \${ } is literal"
eq "$(segs "x=\"\$(printf \$'a\\'b')\"; git checkout main")" '^ x=Q$ / ( printf $Q / ) Q / ;  git checkout main' "nest: \\' inside \$'…' does not end it"
eq "$(segs 'echo "$(bash -c "cd x && git checkout main")"')" '^ echo Q$ / ( bash -c Q / ) Q' "nest: a quoted substitution's command is scanned"
eq "$(segs 'x="$(git branch -D x)"')" '^ x=Q$ / ( git branch -D x / ) Q' "nest: a verb inside a quoted substitution is seen"
eq "$(segs 'x="$(case $y in a) echo "q";; esac)"')" '^ x=Q$ / ( case $y in a / ;  echo Q / ;  esac / ) Q' "nest: a case pattern does not close \$( )"
eq "$(segs 'x="$(( (1) > 0 ))" > o')" '^ x=Q > o' "nest: \$(( )) with inner parens stays in the word"
eq "$(segs $'m="$(cat <<\'EOF\'\nit\'s "x" ) > y\nEOF\n)" > o')" '^ m=Q$ / ( cat  Q  / ) Q > o' "nest: a heredoc body inside \$( ) in quotes"
eq "$(segs $'m="$(echo hi # it\'s )\n)" > o')" '^ m=Q$ / ( echo hi  / ) Q > o' "nest: a comment inside \$( ) in quotes"
eq "$(segs 'echo "$(cat a)" > out.txt')" '^ echo Q$ / ( cat a / ) Q > out.txt' "nest: a redirect after the word is still seen"
eq "$(segs 'echo $(cat a > b) "c"')" '^ echo $ / ( cat a > b / )  Q' "nest: an unquoted \$( ) is still split open"
}
# Past the depth cap the scan fails closed: every word is exposed.
# shellcheck disable=SC2016 # literal $( ) is the point
{
deep=$(i=0; while [ "$i" -lt 3000 ]; do printf '"$('; i=$((i + 1)); done; printf 'git checkout main')
out=$(printf '%s' "$deep" | sanitize_command)
case "$out" in *'$(git checkout main'*) ok ;; *) fail "nest: 3000 levels fail closed (got ${#out} bytes)" ;; esac
}
# The cap comes before every awk's own limit (#883): mawk 1.3.4 up to
# 20240123 runs out of eval stack at 48 `echo "$(` levels (sub, tick: the
# #883 crash) and, with no cap, at 165 of `"${x:-` (brace: guards a cap
# above 164), and then prints nothing. Each depth scans or fails closed.
# nested <form> <depth> <inner>: <inner> inside <depth> levels of <form>.
nested() {
  local o="" e="" i=0
  while [ "$i" -lt "$2" ]; do
    case "$1" in
      sub) o="${o}echo \"\$(" e=")\"$e" ;;
      tick) o="$o\"\`" e="\`\"$e" ;;
      brace) o="$o\"\${x:-" e="}\"$e" ;;
    esac
    i=$((i + 1))
  done
  printf '%s' "$o$3$e"
}
# shellcheck disable=SC2016 # literal $( ) is the point
{
for form in sub:1:60 tick:40:60 brace:150:200; do
  f=${form%%:*} d=${form#*:} last=${d#*:} d=${d%%:*} bad=""
  while [ "$d" -le "$last" ]; do
    out=$(nested "$f" "$d" 'git checkout main' | sanitize_command) && [[ "$out" == *'git checkout main'* ]] || bad="$bad $d"
    d=$((d + 1))
  done
  eq "$bad" "" "nest: every depth of $f scans or fails closed (failed at:$bad)"
done
}

# A scan that fails (a crashed awk) fails scan_segments_to, and a command
# with no metacharacter needs no awk. failing_tool: lib/tests/failing-tool.sh.
# shellcheck source=lib/tests/failing-tool.sh
. "$HERE/failing-tool.sh"
BROKEN=$(mktemp -d)
failing_tool "$BROKEN" awk MAXLVL
broken_scan() {  # broken_scan <command> [keep]: scan_segments_to with the broken awk
  # shellcheck disable=SC2086,SC2030 # an empty mode is no argument; PATH is set for this subshell only
  ( PATH="$BROKEN:$PATH"; scan_segments_to _ "$1" ${2:-} )
}
for m in "" keep; do
  broken_scan 'ls | head' $m && fail "scan_segments_to ${m:-plain}: a failed scan fails" || ok
  broken_scan 'ls -la' $m && ok || fail "scan_segments_to ${m:-plain}: no awk, no failure"
done
# shellcheck disable=SC2030,SC2031 # PATH is set for this subshell only
broken_both() { ( PATH="$BROKEN:$PATH"; scan_both_to _ _ "$1" ); }  # the same for scan_both_to
broken_both 'ls | head' && fail "scan_both_to: a failed scan fails" || ok
broken_both 'ls -la' && ok || fail "scan_both_to: no awk, no failure"
( scan_segments_to _ 'ls | head' ) && ok || fail "scan_segments_to: a scan that works succeeds"

# The keep scan splits into the same segments and words as the plain one.
aligned() {  # aligned <command> <desc>
  local p k
  p=$(printf '%s' "$1" | sanitize_command | split_segments | awk -F'\t' '{ m = (NF > 1) ? split($2, w, /[ \t]+/) : 0; print $1, m }')
  k=$(printf '%s' "$1" | sanitize_command keep | split_segments | awk -F'\t' '{ m = (NF > 1) ? split($2, w, /[ \t]+/) : 0; print $1, m }')
  eq "$k" "$p" "aligned: $2"
}
# shellcheck disable=SC2016 # literal $( ) and backticks are the point
{
aligned 'x="pre $(echo "a > b; c && d") post" y z' "nested quotes with separators"
aligned 'x="$(a "$(b "c | d")")" && cd "e f" && echo "`g "h i"`" > o' "deep nesting and a backtick"
aligned $'git commit -m "$(cat <<\'EOF\'\nsubject (x) && y\n\nbody; it\'s\nEOF\n)" && echo ok > o' "a heredoc commit message"
aligned "x=\"\${a:-\${b:-it's}}\" \"\$(case \$y in a) printf \$'q\\'r';; esac)\" w" "\${ }, case and \$'…'"
}
# shellcheck disable=SC2016 # literal $( ) is the point
{
line=$(printf '%s' 'cd "$(echo "a b")"' | sanitize_command keep | split_segments | sed -n 2p)
eq "$(decode_word "${line#*$'\t'echo }")" 'a b' "keep: a quoted word inside \$( ) decodes to its text"
line=$(printf '%s' 'echo "$(bash -c "cd x && git checkout main")"' | sanitize_command keep | split_segments | sed -n 2p)
eq "$(decode_word "${line#*$'\t'bash -c }")" 'cd x && git checkout main' "keep: a bash -c payload inside quoted \$( )"
}
# scan_segments_to answers a command with no metacharacter without awk
# (#750), and must give exactly what the two awk scans give. Differential:
# every printable ASCII character but the letters and digits, tab,
# newline, CR and a non-ASCII letter, alone, between letters, doubled
# before a word (`<<EOF`), then generated commands (fixed seed) drawn
# mostly from the plain characters, some with one other character in them,
# once or doubled. Both modes, and scan_both_to against the two.
ALL=(a Z 0 $'\t' $'\n' $'\r' 'é')
for ((i = 32; i < 127; i++)); do
  if ((i >= 48 && i <= 57)) || ((i >= 65 && i <= 90)) || ((i >= 97 && i <= 122)); then continue; fi
  printf -v c '%03o' "$i"
  printf -v c '%b' "\\0$c"
  ALL+=("$c")
done
PLAIN=(a b z A Z 0 9 ' ' ' ' ' ' _ . / ',' : '=' + @ % '~' '!' '*' '?' '#' '>' -)
# shellcheck disable=SC2088 # a literal ~ is the point
CASES=('' ' ' '  ' 'ls' 'ls -la' 'git status' '  a  b  ' 'a>b' 'a >> b' '>' '#' 'a #c' '! x' '~/x' '*.ts' 'A=b c'
  'ls # a comment' 'ls 2>/dev/null' 'ls >/dev/null 2>&1' 'ls >| f' 'FOO=1 make build' 'x=1 y=2 z'
  'echo "zażółć > ę" > ń.txt; cd "ü x" && ls' "echo 'é|漢' | tee 漢.txt" $'cat <<E > ö\nñ > x\nE\necho "ß"' $'echo a\004b; ls "\004"'
  'cd ..' 'git push origin :branch' 'ls -- -x' 'git log --format=%H -n 1' 'rm -rf dist/*.js')
for c in "${ALL[@]}"; do
  CASES+=("$c" "a${c}b" "${c}${c}x")
done
c=""
for ((i = 0; i < 60; i++)); do c="${c}echo \"línea $i\" > f$i.txt"$'\n'; done
CASES+=("$c")
RANDOM=750
for ((i = 0; i < 100; i++)); do
  c=""
  len=$((RANDOM % 12 + 1))
  for ((j = 0; j < len; j++)); do c="$c${PLAIN[RANDOM % ${#PLAIN[@]}]}"; done
  j=$((RANDOM % (len + 1)))
  k=${ALL[RANDOM % ${#ALL[@]}]}
  case $((i % 6)) in
    0|1) c="${c:0:j}$k${c:j}" ;;
    2) c="${c:0:j}$k$k${c:j}" ;;
  esac
  CASES+=("$c")
done
diffs=0 got="" both_plain="" both_keep=""
for c in "${CASES[@]}"; do
  scan_both_to both_plain both_keep "$c"
  for m in plain keep; do
    k=""
    [ "$m" = keep ] && k=keep
    scan_segments_to got "$c" $k
    want=$(printf '%s' "$c" | sanitize_command $k | split_segments)
    [ "$m" = keep ] && both=$both_keep || both=$both_plain
    if [ "$got" = "$want" ] && [ "$both" = "$want" ]; then ok; else
      diffs=$((diffs + 1))
      [ "$diffs" -le 5 ] && fail "scan_segments_to $m: $(printf '%q' "$c") (want $(printf '%q' "$want"), got $(printf '%q' "$got"), scan_both_to $(printf '%q' "$both"))"
      [ "$diffs" -gt 5 ] && FAIL=$((FAIL + 1))
    fi
  done
done

# A plain command runs no awk; a command with a metacharacter still does.
SHIM=$(mktemp -d)
printf '#!/bin/sh\necho >> "%s/awks"\nexec "%s" "$@"\n' "$SHIM" "$(command -v awk)" > "$SHIM/awk"
chmod +x "$SHIM/awk"
awks() {  # awks <command> -> awk calls of scan_segments_to, both modes
  : > "$SHIM/awks"
  # shellcheck disable=SC2030,SC2031 # PATH is set for this subshell only
  ( PATH="$SHIM:$PATH"; scan_segments_to _ "$1"; scan_segments_to _ "$1" keep )
  wc -l < "$SHIM/awks" | tr -d ' '
}
eq "$(awks 'ls -la')" 0 "scan_segments_to: ls -la runs no awk"
eq "$(awks 'git status --short')" 0 "scan_segments_to: git status runs no awk"
eq "$(awks 'ls | head')" 2 "scan_segments_to: a pipe takes one awk per scan"
: > "$SHIM/awks"
# shellcheck disable=SC2030,SC2031 # PATH is set for this subshell only
( PATH="$SHIM:$PATH"; scan_both_to _ _ 'ls | head'; scan_both_to _ _ 'ls -la' )
eq "$(wc -l < "$SHIM/awks" | tr -d ' ')" 1 "scan_both_to: one awk for both scans, none for a plain command"
rm -rf "$SHIM"

# bash_write_targets over the scans: the targets of a nested-quote command.
# shellcheck source=lib/hook-core.sh
. "$HERE/../hook-core.sh"
# shellcheck source=lib/bash-write-targets.sh
. "$HERE/../bash-write-targets.sh"
FX=$(mktemp -d)
trap 'rm -rf "$FX"' EXIT
FX=$(cd "$FX" && pwd -P)
targets() {  # targets <command>: bash_write_targets for it from $FX
  ( COMMAND=$1 BASE_DIR=$FX; SCAN_PLAIN="" SCAN_KEEP=""
    scan_command keep; bash_write_targets )
}
# shellcheck disable=SC2016 # literal $( ) is the point
{
eq "$(targets 'x="$(echo "a > b")"')" "" "targets: no write from > inside nested quotes"
eq "$(targets 'until [ "$(psql db -Atc "select 1 where t > now() - interval 1")" = "0" ]; do sleep 5; done')" "" "targets: the polling loop of #382"
eq "$(targets 'echo "$(cat a)" > out.txt')" "$FX/out.txt" "targets: a redirect after a quoted substitution"
eq "$(targets 'x="$(echo "a > b")" > c.txt')" "$FX/c.txt" "targets: a redirect after nested quotes"
eq "$(targets 'echo $(cat a > in.txt)')" "$FX/in.txt" "targets: a redirect inside an unquoted substitution"
eq "$(targets 'x="$(cat a > q.txt)"')" "$FX/q.txt" "targets: a redirect inside a quoted substitution"
}
# A failed scan (#883): SCAN_FAILED is set, and segment_matches answers
# "may match", so a caller asking "may this write?" hears yes.
failed() {  # failed <command>: "<SCAN_FAILED> <segment_matches status>" with a broken awk
  # shellcheck disable=SC2031 # PATH is set for this subshell only
  ( PATH="$BROKEN:$PATH" COMMAND=$1 BASE_DIR=$FX; SCAN_PLAIN="" SCAN_KEEP="" SCAN_FAILED=0
    scan_command keep; segment_matches '^nothing-matches-this$'; printf '%s %s' "$SCAN_FAILED" "$?" )
}
eq "$(failed 'ls | head')" "1 0" "scan_command: a failed scan sets SCAN_FAILED and segment_matches matches"
eq "$(failed 'ls -la')" "0 1" "scan_command: a command that needs no awk does not fail"
rm -rf "$BROKEN"

# bash 3.2 writes a here-string to a temp file. When it cannot (a full disk;
# here a file size limit), the segments must not come back empty with status 0.
no_temp() { ( trap '' XFSZ; ulimit -f 0; scan_both_to P K 'ls src && echo hi'; printf '%s' "$?$P$K" ); }
scan_both_to P K 'ls src && echo hi'
eq "$(no_temp 2>/dev/null)" "0$P$K" "scan_both_to: the same segments when no temp file can be written"

printf '\n%d passed, %d failed\n' "$PASS" "$FAIL"
[ "$FAIL" -eq 0 ]
