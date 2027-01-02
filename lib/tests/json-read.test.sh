#!/usr/bin/env bash
# Fixture for the hooks' JSON reads without jq (#830): lib/hook-core.sh runs
# lib/json-read.mjs when jq is missing and Node.js 18 or later is there
# (json_tool). Each read runs twice, once with jq on PATH and once without,
# and the two results must match byte for byte:
#   - payload_parse, over every expression the hooks pass (read from
#     hooks/*.sh, so a new one is covered the day it is added) and a corpus of
#     payloads: newlines, quotes, shell syntax, unicode, control bytes, NUL,
#     invalid UTF-8, numbers, nested values, wrong types, missing keys, input
#     that is not JSON;
#   - proposed_content (lib/content-checks.sh): Write, Edit, MultiEdit;
#   - json_strings and json_string.
# An expression the node path does not know must fail loudly. Without jq and
# with Node.js older than 18, json_tool finds no reader.
#
# Usage: json-read.test.sh [path-to-hook-core.sh]

set -uo pipefail
# shellcheck source=lib/tests/parts.sh
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/parts.sh"
parts "1 2" "$@"

CORE="${1:-$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/../hook-core.sh}"
[ -f "$CORE" ] || { echo "FATAL: hook-core.sh not found: $CORE" >&2; exit 1; }
PLUGIN=$(cd "$(dirname "$CORE")/.." && pwd)
command -v jq >/dev/null 2>&1 || { echo "FATAL: jq is required" >&2; exit 1; }
command -v node >/dev/null 2>&1 || { echo "FATAL: node is required" >&2; exit 1; }
# shellcheck source=lib/tests/hide-jq.sh
. "$PLUGIN/lib/tests/hide-jq.sh"

PASS=0
FAIL=0
ok()   { PASS=$((PASS + 1)); }
fail() { FAIL=$((FAIL + 1)); printf 'FAIL  %s\n' "$1" >&2; }

ROOT=$(mktemp -d "${TMPDIR:-/tmp}/json-read.XXXXXX")
ROOT=$(cd "$ROOT" && pwd -P)
trap 'rm -rf "$ROOT"' EXIT

WITH_JQ="$PATH"
NO_JQ=$(path_without_jq "$ROOT/nojq")
PATH="$NO_JQ" bash -c 'type -P jq' >/dev/null 2>&1 && fail "fixture: jq still on the no-jq PATH"

# in_both <name> <bash script> [arg...]: queues a case for run_both, which
# runs the script (hook-core.sh sourced, $1.. the args) with jq and without.
# A file named in the args must not change before run_both.
NAMES=()
QUEUE=()
in_both() {
  NAMES+=("$1")
  QUEUE+=("$(($# - 2))" "${@:2}")
}

# run_both: one bash per reader runs every queued case, each in a subshell
# of its own, so no case sees what another one set. Compares each case's
# stdout, stderr and status byte for byte, one result per case. The no-jq
# bash must have picked node.
run_both() {
  local r path i same=""
  for r in jq nojq; do
    if [ "$r" = jq ]; then path="$WITH_JQ"; else path="$NO_JQ"; fi
    mkdir "$ROOT/run.$r"
    # shellcheck disable=SC2016 # the child expands them
    PATH="$path" bash -c '
      _dir=$1; shift
      . "$0"; json_tool; printf "%s\n" "$JSON_TOOL" > "$_dir.tool"
      _i=0
      while [ $# -gt 0 ]; do
        _argc=$1 _script=$2; shift 2
        ( set -- "${@:1:_argc}"; eval "$_script" ) > "$_dir/$_i.out" 2> "$_dir/$_i.err"
        printf "%s\n" "$?" >> "$_dir/$_i.out"
        shift "$_argc"; _i=$((_i + 1))
      done' "$CORE" "$ROOT/run.$r" "${QUEUE[@]}"
  done
  [ "$(<"$ROOT/run.jq.tool")|$(<"$ROOT/run.nojq.tool")" = "jq|node" ] \
    || { fail "reader picked (want jq|node): $(<"$ROOT/run.jq.tool")|$(<"$ROOT/run.nojq.tool")"; return; }
  diff -r "$ROOT/run.jq" "$ROOT/run.nojq" > /dev/null 2>&1 && same=1
  for ((i = 0; i < ${#NAMES[@]}; i++)); do
    # The status is in every .out, so an empty one is a case that never ran.
    if [ ! -s "$ROOT/run.jq/$i.out" ] || [ ! -s "$ROOT/run.nojq/$i.out" ]; then
      fail "${NAMES[$i]}: did not run"
    elif [ -n "$same" ] || { cmp -s "$ROOT/run.jq/$i.out" "$ROOT/run.nojq/$i.out" \
        && cmp -s "$ROOT/run.jq/$i.err" "$ROOT/run.nojq/$i.err"; }; then
      ok
    else
      fail "${NAMES[$i]}: jq (<) and node (>) differ
$(diff <(cat "$ROOT/run.jq/$i.out" "$ROOT/run.jq/$i.err") <(cat "$ROOT/run.nojq/$i.out" "$ROOT/run.nojq/$i.err") | head -8)"
    fi
  done
}

if part 1; then
# --- the expressions the hooks pass -------------------------------------------

# Each payload_parse statement in hooks/*.sh, its continuation lines joined,
# evaluated as `set --` with HOOK_CWDS from hook-core.sh: the NAME=expr
# arguments exactly as the hook passes them.
SPECS=()
# shellcheck disable=SC2034 # read by the eval of each payload_parse statement below
HOOK_CWDS=$(bash -c '. "$1"; printf "%s" "$HOOK_CWDS"' _ "$CORE")
while IFS= read -r stmt; do
  [ -n "$stmt" ] || continue
  stmt="${stmt#"${stmt%%[![:space:]]*}"}"
  PAYLOAD="" INPUT="" reply="" eval "set -- ${stmt#payload_parse }" < /dev/null
  shift
  for s in "$@"; do
    case " ${SPECS[*]-} " in *" $s "*) ;; *) SPECS+=("$s") ;; esac
  done
done < <(awk '
  /^[[:space:]]*payload_parse / { stmt = ""; on = 1 }
  on { line = $0; cont = sub(/\\$/, "", line); stmt = stmt line; if (!cont) { print stmt; on = 0 } }
' "$PLUGIN"/hooks/*.sh)
[ "${#SPECS[@]}" -ge 12 ] && ok || fail "found the hooks' payload_parse expressions (got ${#SPECS[@]}: ${SPECS[*]-})"
for s in "${SPECS[@]}"; do
  out=$(printf '{}' | node "$PLUGIN/lib/json-read.mjs" fields "$s" 2>&1)
  case "$out" in
    *"no node form"*) fail "node knows the hooks' expression: ${s#*=}" ;;
    *) ok ;;
  esac
done

# The clock (NOW) differs between two runs, so it is no parity case: each
# reader gives whole seconds, no older than the second before it ran.
TIMELESS=()
for s in "${SPECS[@]}"; do [ "$s" = "NOW=now | floor" ] || TIMELESS+=("$s"); done
[ "${#TIMELESS[@]}" -lt "${#SPECS[@]}" ] && ok || fail "a hook asks for the clock with the expression tested here"
SPECS=("${TIMELESS[@]}")
t0=$(date +%s)
for t in "$(printf '{}' | jq -r 'now | floor')" \
    "$(printf '{}' | node "$PLUGIN/lib/json-read.mjs" fields 'NOW=now | floor' | tr -dc 0-9)"; do
  [[ "$t" =~ ^[0-9]+$ ]] && [ "$t" -ge "$t0" ] && ok || fail "now | floor is the current second (got '$t', started at $t0)"
done

# --- payload_parse parity -----------------------------------------------------

n=0
case_payload() {  # case_payload <name> <json>: every hook expression over it
  n=$((n + 1))
  printf '%s' "$2" > "$ROOT/p$n.json"
  # shellcheck disable=SC2016 # the child expands them
  in_both "payload_parse: $1" '
    f="$1"; shift
    payload_parse "$(<"$f")" "$@"
    for s in "$@"; do v=${s%%=*}; printf "%s=%s\0" "$v" "${!v}"; done | od -c' \
    "$ROOT/p$n.json" "${SPECS[@]}"
}

# shellcheck disable=SC2016 # literal $ text, not an expansion
TRICKY='line 1\n  "quoted" and '\''single'\'' $(echo no) `no` $HOME \\ back\\\\slash\ttab\r\n\u00e9 \u4e2d \ud83d\ude00 \u007f \u001f \u0001\n\n'
case_payload "a Write with tricky content" \
  '{"session_id":"s-1","cwd":"/tmp/x y","hook_event_name":"PreToolUse","agent_id":"a1","agent_type":"Explore","tool_use_id":"t1","tool_name":"Write","tool_input":{"file_path":"/tmp/x y/doc.md\n","content":"'"$TRICKY"'"}}'
case_payload "an Edit" \
  '{"session_id":"s","cwd":"/r","tool_input":{"file_path":"a.md","old_string":"a","new_string":"'"$TRICKY"'","replace_all":true}}'
case_payload "a MultiEdit with odd edits" \
  '{"cwd":"/r","tool_input":{"file_path":"a.md","edits":[{"old_string":"a","new_string":"one\n"},{"old_string":"b"},{"new_string":5},{"new_string":"two"},null]}}'
case_payload "edits as an object" '{"tool_input":{"edits":{"k":{"new_string":"q"},"j":null}}}'
case_payload "edits as a string" '{"cwd":"/r","tool_input":{"file_path":"a","edits":"x","content":"c"}}'
case_payload "edits false" '{"tool_input":{"edits":false,"new_source":"src"}}'
case_payload "a NotebookEdit" '{"tool_input":{"notebook_path":"n.ipynb","new_source":"print(1)\n","cell_number":3}}'
case_payload "file_path and notebook_path" '{"tool_input":{"file_path":"","notebook_path":"n.ipynb"}}'
case_payload "file_path null, notebook_path set" '{"tool_input":{"file_path":null,"notebook_path":"n"}}'
case_payload "file_path false" '{"tool_input":{"file_path":false}}'
case_payload "file_path an object" '{"tool_input":{"file_path":{"b":[1,-2,0.5,3.25,true,false,null,"s\n"],"a":{}},"content":[]}}'
case_payload "tool_input a string" '{"session_id":"s","cwd":"/c","tool_input":"a string"}'
case_payload "tool_input an array" '{"cwd":"/c","tool_input":[1,2]}'
case_payload "tool_input null" '{"cwd":"/c","tool_input":null}'
case_payload "tool_input missing" '{"session_id":"s"}'
case_payload "an empty object" '{}'
case_payload "cwd candidates" '{"cwd":"","tool_input":{"cwd":"/a\n","workdir":"/b"}}'
case_payload "cwd not a string" '{"cwd":5,"tool_input":{"cwd":["/a"],"workdir":"/b"}}'
case_payload "the ids as other types" '{"agent_id":5,"agent_type":null,"hook_event_name":["x"],"tool_use_id":{"a":1},"session_id":true}'
case_payload "background tasks" \
  '{"background_tasks":[{"type":"shell","status":"running","command":"a/verify-suite.sh\n"},{"type":"shell","status":"done","command":"b"},{"type":"monitor","status":"running","command":"c"},{"type":"shell","status":"running"},{"type":"shell","status":"running","command":5},{"type":"shell","status":"running","command":"d"}]}'
case_payload "background_tasks empty" '{"background_tasks":[]}'
case_payload "background_tasks null" '{"background_tasks":null}'
case_payload "background_tasks a string" '{"background_tasks":"x"}'
case_payload "background_tasks an object" '{"background_tasks":{"a":{"type":"shell","status":"running","command":"x"}}}'
case_payload "a background task that is no object" '{"background_tasks":[{"type":"shell","status":"running","command":"x"},"y"]}'
case_payload "stop_hook_active true" '{"stop_hook_active":true,"session_id":"s"}'
case_payload "stop_hook_active false" '{"stop_hook_active":false}'
case_payload "stop_hook_active a string" '{"stop_hook_active":"true"}'
case_payload "a duplicate key" '{"session_id":"first","session_id":"second"}'
case_payload "escaped slash and unicode keys" '{"cwd":"a\/b","tool_input":{"\u00e9":1,"file_path":"\u00e9\/x"}}'
case_payload "only newlines" '{"session_id":"\n\n","cwd":"\n"}'
case_payload "a NUL" '{"session_id":"a\u0000b","tool_input":{"content":"x\u0000"}}'
case_payload "invalid UTF-8" "$(printf '{"session_id":"a\377b","tool_input":{"content":"\300\257 \355\240\200"}}')"
case_payload "a lone surrogate escape" '{"session_id":"s","tool_input":{"content":"\ud800"}}'
case_payload "an escaped backslash before u" '{"session_id":"\\ud800"}'
case_payload "a number root" '5'
case_payload "a string root" '"s"'
case_payload "an array root" '[{"cwd":"/c"}]'
case_payload "not JSON" 'not json {'
case_payload "empty input" ''
case_payload "whitespace around" $'\n  {"session_id":"s"}  \n'
BIG=$(head -c 120000 /dev/zero | tr '\0' 'a')
case_payload "120 KB of content" '{"tool_input":{"file_path":"a.md","content":"'"$BIG"'\n\"x\""}}'
# A sequence cut short inside a string: jq decodes each string alone, so the
# sequence takes the bytes up to the closing quote (PR #840 review).
case_payload "a cut sequence before the closing quote" "$(printf '{"tool_input":{"file_path":"\337\207\311y\335\344/","content":"a\\\"\344"}}')"
case_payload "a cut sequence at the end of a string root" "$(printf '"\203)YP\244\347\315"')"
case_payload "a BOM before the payload" "$(printf '\357\273\277{"session_id":"s"}')"
case_payload "a BOM and invalid UTF-8" "$(printf '\357\273\277{"tool_input":{"file_path":"a\377"}}')"
nest() {  # nest <arrays> <objects> -> 1 in that many arrays in that many objects
  local s="" e="" i
  for ((i = 0; i < $2; i++)); do s="$s{\"tool_input\":"; e="}$e"; done
  for ((i = 0; i < $1; i++)); do s="${s}["; e="]$e"; done
  printf '%s1%s' "$s" "$e"
}
case_payload "256 levels: 254 arrays in 1 object" "$(nest 254 1)"
case_payload "128 objects" "$(nest 0 128)"
# Deeper input: jq 1.7 refuses past 256 levels, jq 1.8 parses it, so there is
# no one answer to match. The node path refuses it as jq 1.7 does: every
# field empty, nothing on stderr (at 3000 levels tojson overflowed the stack).
for deep in "255 1" "1 128" "3000 1"; do
  # shellcheck disable=SC2086 # two numbers on purpose
  nest $deep > "$ROOT/deep.json"
  # shellcheck disable=SC2016 # the child expands them
  out=$(PATH="$NO_JQ" bash -c '. "$0"; F=x T=x; payload_parse "$(cat "$1")" F=.tool_input.file_path T=.tool_input; printf "[%s|%s]" "$F" "$T"' "$CORE" "$ROOT/deep.json" 2>"$ROOT/err")
  [ "$out" = "[|]" ] && [ ! -s "$ROOT/err" ] && ok || fail "nesting $deep without jq: every field empty, no stderr (got $out $(head -c 200 "$ROOT/err"))"
done

# An expression the node path does not know fails loudly: it names the
# expression on stderr and leaves every name empty. jq evaluates it.
# shellcheck disable=SC2016 # the child expands them
out=$(PATH="$NO_JQ" bash -c '. "$0"; A=stale; payload_parse "{\"a\":[1]}" A=".a | length"; printf "[%s]" "$A"' "$CORE" 2>"$ROOT/err")
[ "$out" = "[]" ] && ok || fail "an unknown expression leaves the name empty without jq (got $out)"
grep -q 'no node form for this jq expression: .a | length' "$ROOT/err" && ok || fail "an unknown expression is named on stderr (got: $(cat "$ROOT/err"))"
# shellcheck disable=SC2016 # the child expands them
out=$(bash -c '. "$0"; payload_parse "{\"a\":[1]}" A=".a | length"; printf "[%s]" "$A"' "$CORE" 2>/dev/null)
[ "$out" = "[1]" ] && ok || fail "the same expression with jq (got $out)"

# --- proposed_content parity --------------------------------------------------

# shellcheck disable=SC2016 # literal $ text, not an expansion
printf 'alpha\nbeta a\n$1 & \\1\nend\n' > "$ROOT/cur"
printf 'caf\303\251 \377 a\n' > "$ROOT/cur-utf"
: > "$ROOT/cur-empty"
printf '\357\273\277---\ntitle: x\n---\nbody\n' > "$ROOT/cur-bom"
printf '\357\273\277---\ntitle: \377\n---\nbody\n' > "$ROOT/cur-bom-bad"
pc=0
case_proposed() {  # case_proposed <name> <tool_input json> <current file>
  pc=$((pc + 1))
  printf '%s' "$2" > "$ROOT/ti$pc.json"
  # shellcheck disable=SC2016 # the child expands them
  in_both "proposed_content: $1" '
    . "$(dirname "$0")/content-checks.sh"
    rm -f "$3"
    rc=0; proposed_content "$(<"$1")" "$2" "$3" || rc=$?
    printf "kind=%s rc=%s\n" "$PROPOSED_KIND" "$rc"
    [ "$rc" != 0 ] || od -c "$3"' "$ROOT/ti$pc.json" "$3" "$ROOT/proposed.out"
}
case_proposed "a Write" '{"file_path":"x","content":"new\n\n"}' "$ROOT/cur"
case_proposed "a Write whose content is a number" '{"content":5}' "$ROOT/cur"
case_proposed "a Write with a NUL and unicode" '{"content":"a\u0000b \u00e9 \ud83d\ude00\n"}' "$ROOT/cur"
case_proposed "a Write with invalid UTF-8" "$(printf '{"content":"\300\257 \355\240\200 \342\202"}')" "$ROOT/cur"
case_proposed "a Write with edits too" '{"content":"c","edits":[{"old_string":"a","new_string":"b"}]}' "$ROOT/cur"
case_proposed "an Edit, first occurrence" '{"old_string":"a","new_string":"X"}' "$ROOT/cur"
case_proposed "an Edit, replace_all" '{"old_string":"a","new_string":"X","replace_all":true}' "$ROOT/cur"
case_proposed "an Edit, replace_all a string" '{"old_string":"a","new_string":"X","replace_all":"true"}' "$ROOT/cur"
case_proposed "an Edit, not in the file" '{"old_string":"zzz","new_string":"X"}' "$ROOT/cur"
# shellcheck disable=SC2016 # literal $ text, not an expansion
case_proposed "an Edit with replacement syntax" '{"old_string":"$1 & \\1","new_string":"[$&] $1 \\2"}' "$ROOT/cur"
case_proposed "an Edit across lines" '{"old_string":"a\nend","new_string":"A\nEND\n"}' "$ROOT/cur"
case_proposed "an empty old_string on an empty file" '{"old_string":"","new_string":"created"}' "$ROOT/cur-empty"
case_proposed "an empty old_string on a missing file" '{"old_string":"","new_string":"created"}' "$ROOT/missing"
case_proposed "an empty old_string on a file" '{"old_string":"","new_string":"x"}' "$ROOT/cur"
case_proposed "an Edit with no old_string" '{"new_string":"x"}' "$ROOT/cur-empty"
case_proposed "a new_string that is a number" '{"old_string":"alpha","new_string":7}' "$ROOT/cur"
case_proposed "an Edit of a file with invalid UTF-8" '{"old_string":"a","new_string":"\u00e9"}' "$ROOT/cur-utf"
case_proposed "an Edit of a file that starts with a BOM" '{"old_string":"body","new_string":"text"}' "$ROOT/cur-bom"
case_proposed "an Edit of a file with a BOM and invalid UTF-8" '{"old_string":"body","new_string":"text"}' "$ROOT/cur-bom-bad"
case_proposed "a MultiEdit" '{"edits":[{"old_string":"a","new_string":"X"},{"old_string":"end","new_string":"END","replace_all":true},{"old_string":"X","new_string":"Y"}]}' "$ROOT/cur"
case_proposed "a MultiEdit with a null edit" '{"edits":[null,{"old_string":"beta","new_string":"B"}]}' "$ROOT/cur"
case_proposed "a MultiEdit with a number edit" '{"edits":[1]}' "$ROOT/cur"
case_proposed "edits not an array" '{"edits":{"old_string":"a","new_string":"X"}}' "$ROOT/cur"
case_proposed "no content" '{"file_path":"x"}' "$ROOT/cur"
case_proposed "a string" '"content"' "$ROOT/cur"
case_proposed "not JSON" '{' "$ROOT/cur"

# --- json_strings / json_string parity ----------------------------------------

for j in '["a","b\nc",1,null,"",["x"],"\u00e9"]' '[]' '"s"' '{"a":"b"}' 'null' 'x' '' '["\n\n"]'; do
  # shellcheck disable=SC2016 # the child expands them
  in_both "json_strings $j" 'json_strings "$1" | od -c' "$j"
done
for j in '"a\"b\\c\nd"' '"plain"' '"\u00e9 \u007f"' '5' '["a"]' 'null' 'nope' '"a\n\n"'; do
  # shellcheck disable=SC2016 # the child expands them
  in_both "json_string $j" 'json_string "$1" | od -c' "$j"
done

# --- isolation_block_entries / schema_default parity --------------------------

SCHEMA="$PLUGIN/lib/myspec-config.schema.json"
printf '{"keys":{"isolation.blockInMain":{"default":["a","b"]}}}\n' > "$ROOT/schema-small.json"
printf '{' > "$ROOT/schema-bad.json"
printf '[1]' > "$ROOT/schema-array.json"
for j in '{}' 'null' '"x"' '[1]' '5' 'nope' '' \
    '{"blockInMain":["^npm (run )?build","mine","mine",5,null,"a\nb","é\t"],"ignoreBlockInMain":["mine","typo",7]}' \
    '{"blockInMain":"x","ignoreBlockInMain":{"a":1}}' '{"blockInMain":false,"ignoreBlockInMain":["x"]}' \
    '{"blockInMain":["a","b","c"],"ignoreBlockInMain":["b"]}' '{"blockInMain":[],"ignoreBlockInMain":[]}'; do
  for s in "$SCHEMA" "$ROOT/schema-small.json" "$ROOT/schema-bad.json" "$ROOT/schema-array.json" /dev/null "$ROOT/missing.json"; do
    # shellcheck disable=SC2016 # the child expands them
    in_both "isolation_block_entries $j ${s##*/}" 'isolation_block_entries "$1" "$2" | od -c' "$j" "$s"
  done
done
# The defaults in the shipped schema: each one is marked 1.
j=$(jq -c '{blockInMain: (.keys["isolation.blockInMain"].default + ["extra"]), ignoreBlockInMain: .keys["isolation.blockInMain"].default[:1]}' "$SCHEMA")
# shellcheck disable=SC2016 # the child expands them
in_both "isolation_block_entries, the schema defaults" 'isolation_block_entries "$1" "$2"' "$j" "$SCHEMA"
n=$(bash -c '. "$0"; isolation_block_entries "$1" "$2"' "$CORE" "$j" "$SCHEMA" | grep -c '^1	')
[ "$n" -ge 1 ] && ok || fail "isolation_block_entries marks the schema defaults 1 (got $n)"
for k in isolation.worktreeRoot isolation.blockInMain aiDir no.such.key; do
  # shellcheck disable=SC2016 # the child expands them
  in_both "schema_default $k" 'schema_default "$1" | od -c' "$k"
done
# shellcheck disable=SC2016 # the child expands them
out=$(bash -c '. "$0"; schema_default isolation.worktreeRoot' "$CORE")
[ "$out" = .claude/worktrees ] && ok || fail "schema_default isolation.worktreeRoot (got: $out)"

# --- json_key_strings / status_split parity -----------------------------------

for j in '{"k":["a","b\nc",1,null,"",["x"],"\u00e9"]}' '{"k":[]}' '{"k":"s"}' '{"k":{"a":"b","c":2}}' '{"k":null}' \
    '{"k":false}' '{"other":["a"]}' '{}' 'null' '["a"]' '"s"' 'x' '' '{"k":["\n\n"]}'; do
  # shellcheck disable=SC2016 # the child expands them
  in_both "json_key_strings $j" 'json_key_strings "$1" k | od -c' "$j"
done
# The capture's pairs (count first), then the paths changed now; paths with a
# space, a newline, a tab, unicode, an empty state.
# shellcheck disable=SC2016 # the child expands them
SPLIT='. "$(dirname "$0")/status-diff.sh"; status_split "$@" | od -c'
in_both "status_split: nothing before" "$SPLIT" 0 a.ts b.ts
in_both "status_split: nothing now" "$SPLIT" 4 a.ts 's:1 2' b.ts -
in_both "status_split: both" "$SPLIT" 6 a.ts 's:1 2' 'dir/b c.ts' '' $'n\nl' d a.ts c.ts $'n\nl' 'dir/b c'
in_both "status_split: unicode and a tab" "$SPLIT" 2 "$(printf 'caf\303\251')" x "$(printf 'caf\303\251')" $'t\tab'
in_both "status_split: a duplicate" "$SPLIT" 4 a x a y a b b
# Where jq falls short, node does not: a path that is not UTF-8 comes back
# byte for byte (jq turns it into U+FFFD), and a path that starts with a dash
# is a path (jq takes it for an option and prints nothing).
# shellcheck disable=SC2016 # the child expands them
out=$(PATH="$NO_JQ" bash -c '. "$0"; . "$(dirname "$0")/status-diff.sh"; status_split 2 a x "$(printf "caf\351")" -x | od -c' "$CORE")
want=$(printf 'new\0caf\351\0\0new\0-x\0\0chk\0a\0x\0' | od -c)
[ "$out" = "$want" ] && ok || fail "status_split without jq: odd bytes and a leading dash (got: $out)"

run_both
fi  # part 1

if part 2; then
# --- the stop gate: lib/stop-gate/ parity --------------------------------------

# parse_checks (run.sh): the arrays it sets, over checks of every shape.
# shellcheck disable=SC2016 # the child expands them
PARSE='. "$(dirname "$0")/stop-gate/run.sh"; CHECKS_JSON=$1; parse_checks; echo "rc=$?"
  declare -p C_COUNT C_REQ C_NAME C_CMD C_DIFF C_CLEANUP C_RUNIN C_CWD C_PATHS_STATE C_PATHS C_KNOWN C_KNOWN_JSON 2>&1 | od -c'
LONG=$(printf 'x%.0s' $(seq 1 300))
# shellcheck disable=SC2016 # literal $ text, not an expansion
for j in '[]' 'null' '{}' '"x"' '5' \
    '[{"name":"lint","command":"npm run lint\n\n","required":true}]' \
    '[{"name":"t","command":"t","required":"true","diffCommand":"d $MYSPEC_BASE_REF","cleanup":"c","runIn":"app","cwd":"sub\n"}]' \
    '[1,null,"s",[2],{"required":false,"name":5,"command":["a"],"diffCommand":false,"cleanup":0,"runIn":false,"cwd":3}]' \
    '[{"required":"yes","runIn":{"x":1},"cwd":null,"paths":[]},{"paths":["src/**","*.ts"]},{"paths":["a",1]},{"paths":"a"}]' \
    '[{"knownFailures":[{"path":"a.test.ts","reason":"flaky\tnet\nwork"},{"path":"b/*","reason":" x "}]}]' \
    '[{"knownFailures":[{"path":"a","reason":"  \t "}]},{"knownFailures":[{"path":"a\tb","reason":"r"}]},{"knownFailures":[]},{"knownFailures":{"a":1}}]' \
    '[{"knownFailures":[{"path":"a","reason":"\u00a0\u2003"}]},{"knownFailures":[{"path":"a","reason":"\u0085"}]},{"knownFailures":[{"path":"a","reason":"\ufeff"}]}]' \
    "[{\"knownFailures\":[{\"path\":\"p\",\"reason\":\"$LONG\"},5]}]" \
    '[{"knownFailures":[{"path":"é😀","reason":"'"$(printf '%.0s😀' $(seq 1 120))"'"},null]}]' \
    "[{\"name\":\"it's \\\"q\\\"\",\"command\":\"echo '\$(x)' \\\\\\\\ \\u0001\"}]"; do
  in_both "parse_checks $j" "$PARSE" "$j"
done
# container_fields (run.sh): the fields check_workdir evals.
# shellcheck disable=SC2016 # the child expands them
CONT='. "$(dirname "$0")/stop-gate/run.sh"; CONTAINERS_JSON=$1; container_fields "$2" | od -c'
for j in 'null' '' '{}' '[]' '{"app":{"mountSource":".","mountTarget":"/w\n"}}' '{"app":{"mountSource":5}}' \
    '{"app":null}' '{"app":"x"}' "{\"app\":{\"mountSource\":\"it's\",\"mountTarget\":\"/a b\"}}" '{"other":{}}'; do
  in_both "container_fields $j" "$CONT" "$j" app
done

# provision_json (provision.sh): the source and the rows.
# shellcheck disable=SC2016 # the child expands them
PROV='. "$(dirname "$0")/stop-gate/provision.sh"; provision_json source "$1" | od -c; echo "rc=$?"; provision_json rows "$1" | od -c'
pn=0
for j in '{"source":"/src","links":[{"path":"node_modules","target":"/src/node_modules","lockfiles":{"package-lock.json":"abc","yarn.lock":null,"x\ty":"h"}}]}' \
    '{"source":"/s","links":[{"path":"a","target":5,"lockfiles":[]},{"path":""},{"path":3},"x",{"path":"b\\c\nd","target":false,"lockfiles":{"k":1}}]}' \
    '{"source":5,"links":{"a":{"path":"a"}}}' '{"links":"x"}' '[]' 'null' '' 'nope' '{"source":"","links":null}'; do
  pn=$((pn + 1))
  printf '%s' "$j" > "$ROOT/prov$pn.json"
  in_both "provision_json $j" "$PROV" "$ROOT/prov$pn.json"
done
in_both "provision_json, no record" "$PROV" "$ROOT/missing.json"

# stamp.sh: stamp_read, stamp_required_ids' filter, stamp_check_reusable.
# shellcheck disable=SC2016 # the child expands them
SREAD='. "$(dirname "$0")/stop-gate/stamp.sh"; stamp_file() { printf "%s\n" "$1"; }; stamp_read "$1"; printf "%s" "$STAMP_JSON" | od -c'
sn=0
for j in '{"root":"/r","at":1700000000.5,"tree":"t","base":"","files":["a","b\u007f"],"checks":["x"],"extra":{"é":[1,null]}}' \
    '{"tree":"t","at":"1","checks":[],"files":[]}' '{"tree":"t","at":1,"checks":{},"files":[]}' '[]' '' 'nope'; do
  sn=$((sn + 1))
  printf '%s' "$j" > "$ROOT/stamp$sn.json"
  in_both "stamp_read $j" "$SREAD" "$ROOT/stamp$sn.json"
done
# shellcheck disable=SC2016 # the child expands them
SREQ='. "$(dirname "$0")/stop-gate/stamp.sh"
  J=$1; read_setting() { SETTING=null; [ "$1" != verification.checks ] || SETTING=$J; SETTING_NOTES=""; }; stamp_check_id() { printf "%s" "$1" | od -c | tr -s " " | tr "\n" " "; }
  stamp_required_ids /r/.claude/verification.json 2>/dev/null; printf "%s" "$STAMP_IDS$STAMP_CHECKS" | od -c'
for j in '[{"name":"a","required":true,"paths":["src/**"],"n":1.5,"u":"\u00e9\u007f\u0001"},{"name":"b","required":"true"},{"required":false},null,{"required":"TRUE"}]' \
    '[{"required":true},5,{"required":true}]' '{"required":true}' '[]' 'null'; do
  in_both "stamp_required_ids $j" "$SREQ" "$j"
done
# shellcheck disable=SC2016 # the child expands them
SREUSE='. "$(dirname "$0")/stop-gate/stamp.sh"; stamp_check_reusable "$1" "$2" "$3"; echo "rc=$?"'
for j in '{}' '{"paths":null}' '{"paths":["src/**"]}' '{"paths":["docs/**","a.md"]}' '{"paths":[]}' '{"paths":["a",""]}' \
    '{"paths":"src/**"}' '[]' 'nope'; do
  for ch in $'src/a.ts\n.ai/x.md' '.ai/plan.md' ''; do
    for a in 0 1; do
      in_both "stamp_check_reusable $j [$ch] $a" "$SREUSE" "$j" "$ch" "$a"
    done
  done
done

# stamp_covers' reads (stamp.sh): the start, the session's code files and
# late writes, and the tree when the stamp holds.
printf '{"last":1700000005,"files":["src/a.ts","gone.ts"],"writes":[{"path":"src/a.ts","at":1700000005},{"path":".ai/p.md","at":1700000020},{"path":"x","at":1e18}]}' > "$ROOT/facts1"
printf '{"last":1e18,"files":[],"writes":[]}' > "$ROOT/facts2"
printf 'id1\nid2\n' > "$ROOT/ids"
printf 'src/a.ts\n' > "$ROOT/kept"
: > "$ROOT/kept-none"
# shellcheck disable=SC2016 # the child expands them
COVER='. "$(dirname "$0")/stop-gate/stamp.sh"; STAMP_JSON=$1
  at=$(stamp_at); files=$(stamp_facts_files "$2"); late=$(stamp_facts_late "$2" "$at") || late=/
  tree=$(stamp_tree_for /r "$2" "$3" "$4") || tree=""
  printf "%s|%s|%s|%s" "$at" "$files" "$late" "$tree" | od -c'
for st in '{"root":"/r","base":"","at":1700000010.9,"tree":"T1","checks":["id1","id2","id3"],"files":["src/a.ts"]}' \
    '{"root":"/r","base":"","at":1700000001,"tree":"T2","checks":["id1","id2"],"files":["src/a.ts"]}' \
    '{"root":"/r","base":"","at":1700000010,"tree":"T3","checks":["id1"],"files":["src/a.ts"]}' \
    '{"root":"/r","base":"","at":1700000010,"tree":"T4","checks":["id1","id2"],"files":[]}' \
    '{"root":"/other","base":"","at":1700000010,"tree":"T5","checks":["id1","id2"],"files":["src/a.ts"]}' \
    '{"root":"/r","base":"main","at":1700000010,"tree":"T6","checks":["id1","id2"],"files":["src/a.ts"]}'; do
  for kept in "$ROOT/kept" "$ROOT/kept-none"; do
    for facts in "$ROOT/facts1" "$ROOT/facts2"; do
      in_both "stamp_covers reads $st ${kept##*/} ${facts##*/}" "$COVER" "$st" "$facts" "$ROOT/ids" "$kept"
    done
  done
done

run_both
fi  # part 2

if part 1; then
# --- the Node.js floor --------------------------------------------------------

# Without jq, a node older than 18 is no reader: the hooks then exit 0, as
# they do with no tool at all.
mkdir -p "$ROOT/oldnode"
# shellcheck disable=SC2016 # literal $ text, not an expansion
printf '#!/bin/sh\n[ "$1" = --version ] && echo v16.20.2 && exit 0\nexit 1\n' > "$ROOT/oldnode/node"
chmod +x "$ROOT/oldnode/node"
# shellcheck disable=SC2016 # the child expands them
out=$(PATH="$ROOT/oldnode:$NO_JQ" bash -c '. "$0"; json_tool && echo "yes $JSON_TOOL" || echo no; S=x; payload_parse "{\"s\":\"v\"}" S=.s; echo "[$S]"' "$CORE" 2>&1)
[ "$out" = $'no\n[]' ] && ok || fail "node v16 without jq: no reader, fields empty (got: $out)"
# shellcheck disable=SC2016 # the child expands them
out=$(PATH="$ROOT/oldnode:$WITH_JQ" bash -c '. "$0"; json_tool && echo "$JSON_TOOL"' "$CORE" 2>&1)
[ "$out" = jq ] && ok || fail "node v16 with jq: jq reads (got: $out)"
fi  # part 1


printf '\n%d passed, %d failed\n' "$PASS" "$FAIL"
[ "$FAIL" -eq 0 ]
