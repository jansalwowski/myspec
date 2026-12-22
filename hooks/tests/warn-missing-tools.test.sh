#!/usr/bin/env bash
# Regression fixture for the SessionStart hook warn-missing-tools.sh (#828).
#
# Without jq every myspec hook turns itself off, and without Node.js the stop
# gate skips two checks and many skills stop. The hook says so once per
# session, in one systemMessage it builds without jq, with an install command
# for the OS. It stays quiet when both tools are there, outside a myspec
# project, and on a resumed or compacted session, which already got the
# warning when it started.
#
# Each case runs the hook on a PATH of symlinks that holds only what the hook
# needs, plus jq and node when the case has them, and a fake uname and
# package manager for the install hints.
#
# Usage: warn-missing-tools.test.sh [path-to-hook]

set -uo pipefail

HERE=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
HOOK="${1:-$HERE/../warn-missing-tools.sh}"
[ -f "$HOOK" ] || { echo "FATAL: hook not found: $HOOK" >&2; exit 1; }
PLUGIN=$(cd "$(dirname "$HOOK")/.." && pwd)

ROOT=$(cd "$(mktemp -d)" && pwd -P)
trap 'rm -rf "$ROOT"' EXIT
REPO="$ROOT/repo"
PLAIN="$ROOT/plain"
git init -q -b main "$REPO"
git init -q -b main "$PLAIN"
echo '{ "aiDir": ".ai" }' > "$REPO/.myspec.json"
mkdir -p "$REPO/sub"

PASS=0
FAIL=0
ok()   { PASS=$((PASS + 1)); }
fail() { FAIL=$((FAIL + 1)); printf 'FAIL  %s\n' "$1" >&2; }

BASH_BIN=$(command -v bash)
JQ=$(command -v jq) || { echo "FATAL: the suite needs jq to check the output" >&2; exit 1; }
NODE=$(command -v node) || { echo "FATAL: the suite needs node for the case with both tools" >&2; exit 1; }

# mkbin <name> <uname -s> [tool...] -> a PATH directory holding bash, cat and
# git, a uname that prints <uname -s>, and each tool: jq and node link to the
# real ones, <name>=<text> is a stub that prints <text> (a version), any
# other name is a stub package manager.
mkbin() {
  local dir="$ROOT/bin-$1" os="$2" t src
  shift 2
  mkdir -p "$dir"
  for t in bash cat git; do
    src=$(command -v "$t") && ln -sf "$src" "$dir/$t"
  done
  printf '#!/bin/sh\necho %s\n' "$os" > "$dir/uname"
  chmod +x "$dir/uname"
  for t in "$@"; do
    case "$t" in
      jq)   ln -sf "$JQ" "$dir/jq" ;;
      node) ln -sf "$NODE" "$dir/node" ;;
      *=*)  printf '#!/bin/sh\necho "%s"\n' "${t#*=}" > "$dir/${t%%=*}"; chmod +x "$dir/${t%%=*}" ;;
      *)    printf '#!/bin/sh\nexit 0\n' > "$dir/$t"; chmod +x "$dir/$t" ;;
    esac
  done
  printf '%s' "$dir"
}

# run <bin> [source] [dir]: sets OUT, MSG and STATUS. An empty source sends a
# payload without the field.
run() {
  local bin="$1" src="${2-startup}" dir="${3:-$REPO}" field=""
  [ -n "$src" ] && field=",\"source\":\"$src\""
  printf '{"session_id":"s1","cwd":"%s","hook_event_name":"SessionStart"%s}' "$dir" "$field" > "$ROOT/payload.json"
  OUT=$(cd "$dir" && env PATH="$bin" CLAUDE_PLUGIN_ROOT="$PLUGIN" CLAUDE_PROJECT_DIR="$dir" "$BASH_BIN" "$HOOK" < "$ROOT/payload.json" 2>"$ROOT/err")
  STATUS=$?
  MSG=$(printf '%s' "$OUT" | "$JQ" -r '.systemMessage // empty' 2>/dev/null)
}
has() { grep -qF -- "$1" <<< "$MSG"; }

BOTH=$(mkbin both Darwin jq node)
NOJQ=$(mkbin nojq Darwin node)
NONODE=$(mkbin nonode Darwin jq)
NONE=$(mkbin none Darwin)

# Guard the fixture: a tool left reachable would make the cases below pass
# for the wrong reason.
for b in "$NOJQ" "$NONE"; do
  PATH="$b" command -v jq >/dev/null 2>&1 && fail "fixture: jq still reachable on $b"
done
for b in "$NONODE" "$NONE"; do
  PATH="$b" command -v node >/dev/null 2>&1 && fail "fixture: node still reachable on $b"
done

# --- both tools present: silent ---------------------------------------------
run "$BOTH"
[ "$STATUS" -eq 0 ] && [ -z "$OUT" ] && ok || fail "jq and node present: silent, exit 0 (got $STATUS: $OUT)"

# --- jq missing --------------------------------------------------------------
run "$NOJQ"
[ "$STATUS" -eq 0 ] && ok || fail "no jq: exits 0 (got $STATUS)"
printf '%s' "$OUT" | "$JQ" -e 'keys == ["systemMessage"]' >/dev/null 2>&1 && ok || fail "no jq: the output is valid JSON with only a systemMessage (got: $OUT)"
has 'jq is not installed' && ok || fail "no jq: names jq (got: $MSG)"
# With Node.js 18+ the hooks that read through hook-core.sh run on node (#830).
has 'the content checks (absolute paths, frontmatter, reuse audit), the work-isolation guards and the public-post guard still run' && ok \
  || fail "no jq, node present: says which hooks still run (got: $MSG)"
has 'but the stop gate and the record of changed files are off' && ok \
  || fail "no jq, node present: says which hooks are off (got: $MSG)"
has 'every myspec hook is off' && fail "no jq, node present: does not say every hook is off (got: $MSG)" || ok
has 'brew install jq' && ok || fail "no jq on macOS: gives the brew command (got: $MSG)"
has 'Node.js is not installed' && fail "no jq, node present: does not name Node.js as missing (got: $MSG)" || ok
[ -z "$(cat "$ROOT/err")" ] && ok || fail "no jq: nothing on stderr (got: $(cat "$ROOT/err"))"

# A session started in a subdirectory of the project still counts.
run "$NOJQ" startup "$REPO/sub"
has 'jq is not installed' && ok || fail "no jq, subdirectory of the project: warns (got: $OUT)"

# --- node missing ------------------------------------------------------------
run "$NONODE"
printf '%s' "$OUT" | "$JQ" -e . >/dev/null 2>&1 && ok || fail "no node: valid JSON (got: $OUT)"
has 'Node.js is not installed' && ok || fail "no node: names Node.js (got: $MSG)"
has 'skip' && has 'stop' && ok || fail "no node: says what stops (got: $MSG)"
has 'brew install node' && ok || fail "no node on macOS: gives the brew command (got: $MSG)"
has 'jq is not installed' && fail "no node, jq present: does not name jq" || ok

# --- both missing: one message names both, jq first --------------------------
run "$NONE"
printf '%s' "$OUT" | "$JQ" -e . >/dev/null 2>&1 && ok || fail "neither tool: valid JSON (got: $OUT)"
[ "$(printf '%s\n' "$OUT" | wc -l | tr -d ' ')" = 1 ] && ok || fail "neither tool: one line of output (got: $OUT)"
has 'jq is not installed' && has 'Node.js is not installed' && ok || fail "neither tool: names both (got: $MSG)"
has 'every myspec hook is off' && ok || fail "neither tool: says every hook is off (got: $MSG)"
[ "$(grep -n 'jq is not' <<< "$MSG" | cut -d: -f1)" = 2 ] && [ "$(grep -n 'Node.js is not' <<< "$MSG" | cut -d: -f1)" = 3 ] && ok \
  || fail "neither tool: a title line, then jq, then Node.js, one per line (got: $MSG)"

# --- too old counts as missing -----------------------------------------------
# lib/*.mjs needs Node 17+ features (Object.hasOwn, structuredClone), so the
# floor is 18; the hooks need jq 1.6 (--rawfile). Ubuntu 20.04/22.04 apt
# gives Node 10/12, so the apt hint for Node.js is the download page.
run "$(mkbin oldnode Darwin jq node=v12.22.9)"
has 'Node.js v12.22.9 is older than 18' && ok || fail "node v12: names the found version and the floor (got: $MSG)"
has 'jq' && fail "node v12, jq present: does not name jq (got: $MSG)" || ok
run "$(mkbin oldnode-apt Linux jq node=v10.19.0 apt-get)"
has 'https://nodejs.org/en/download' && ok || fail "old node with apt: the download page, not the distro package (got: $MSG)"
has 'apt install nodejs' && fail "old node with apt: no apt install nodejs (got: $MSG)" || ok
run "$(mkbin oldnode-nojq Darwin node=v16.20.2)"
has 'every myspec hook is off' && has 'Node.js v16.20.2 is older than 18' && ok \
  || fail "no jq and node v16: node cannot stand in, so every hook is off (got: $MSG)"
run "$(mkbin node18 Darwin jq node=v18.0.0)"
[ -z "$OUT" ] && ok || fail "node v18: silent (got: $OUT)"
run "$(mkbin oldjq Darwin jq=jq-1.5 node)"
has 'jq jq-1.5 is older than 1.6' && ok || fail "jq 1.5: names the found version and the floor (got: $MSG)"
has 'brew install jq' && ok || fail "jq 1.5: gives the install command (got: $MSG)"
for v in jq-1.6 jq-1.7.1 jq-1.7.1-apple jq-master-abc123 'something odd'; do
  run "$(mkbin "jq-$(printf '%s' "$v" | tr -c 'a-z0-9.' _)" Darwin "jq=$v" node)"
  [ -z "$OUT" ] && ok || fail "jq --version '$v': silent (got: $OUT)"
done

# --- once per session --------------------------------------------------------
# SessionStart fires again on resume and compact with the same session; the
# warning came at its start. /clear starts a new conversation, which warns.
run "$NOJQ" resume
[ "$STATUS" -eq 0 ] && [ -z "$OUT" ] && ok || fail "resume: silent (got: $OUT)"
run "$NOJQ" compact
[ -z "$OUT" ] && ok || fail "compact: silent (got: $OUT)"
run "$NOJQ" clear
has 'jq is not installed' && ok || fail "clear: warns (got: $OUT)"
run "$NOJQ" ""
has 'jq is not installed' && ok || fail "a payload with no source field: warns (got: $OUT)"
# The value of another field does not count as the source.
printf '{"session_id":"s1","cwd":"%s","transcript_path":"/x/\\"source\\":\\"resume\\"","source":"startup"}' "$REPO" > "$ROOT/payload.json"
OUT=$(cd "$REPO" && env PATH="$NOJQ" CLAUDE_PLUGIN_ROOT="$PLUGIN" CLAUDE_PROJECT_DIR="$REPO" "$BASH_BIN" "$HOOK" < "$ROOT/payload.json" 2>/dev/null)
grep -qF 'jq is not installed' <<< "$OUT" && ok || fail "an escaped \"source\":\"resume\" inside another string is not the source (got: $OUT)"

# --- outside a myspec project: silent ----------------------------------------
run "$NONE" startup "$PLAIN"
[ "$STATUS" -eq 0 ] && [ -z "$OUT" ] && ok || fail "not a myspec project: silent (got: $OUT)"

# --- install hints per OS ----------------------------------------------------
run "$(mkbin apt Linux apt-get)"
has 'sudo apt install jq' && has 'https://nodejs.org/en/download' && ok || fail "Linux with apt: apt for jq, the download page for Node.js (got: $MSG)"
run "$(mkbin dnf Linux dnf)"
has 'sudo dnf install jq' && has 'sudo dnf install nodejs' && ok || fail "Linux with dnf: dnf commands (got: $MSG)"
run "$(mkbin pacman Linux pacman)"
has 'sudo pacman -S jq' && ok || fail "Linux with pacman: pacman command (got: $MSG)"
run "$(mkbin bare Linux)"
has 'https://jqlang.org/download/' && has 'https://nodejs.org/en/download' && ok || fail "Linux with no known package manager: the download pages (got: $MSG)"
run "$(mkbin win MINGW64_NT-10.0 node)"
has 'winget install jqlang.jq' && ok || fail "Git Bash on Windows: winget command (got: $MSG)"
run "$(mkbin other FreeBSD node)"
has 'https://jqlang.org/download/' && ok || fail "another OS: the download page (got: $MSG)"

printf '\n%d passed, %d failed\n' "$PASS" "$FAIL"
[ "$FAIL" -eq 0 ]
