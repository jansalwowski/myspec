#!/usr/bin/env bash
# Tests for lib/stop-gate/report.sh: conformance_changes answers from one
# `git status` what tree_changed answers for the memory dir and for the
# harness config from one each, or leaves both open ("").

set -uo pipefail

LIB=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
# shellcheck source=lib/hook-core.sh
. "$LIB/hook-core.sh"
# shellcheck source=lib/stop-gate/report.sh
. "$LIB/stop-gate/report.sh"

PASS=0
FAIL=0
ok()   { PASS=$((PASS + 1)); }
fail() { FAIL=$((FAIL + 1)); printf 'FAIL  %s\n' "$1" >&2; }
eq()   { if [ "$1" = "$2" ]; then ok; else fail "$3 (want '$2', got '$1')"; fi; }

R=$(cd "$(mktemp -d)" && pwd -P)
trap 'rm -rf "$R"' EXIT
g() { git -C "$R" -c user.name=t -c user.email=t@t "$@"; }
g init -q
mkdir -p "$R/.ai/memory" "$R/.claude" "$R/src"
printf 'one\ntwo\nthree\n' | tee "$R/.ai/memory/a.md" "$R/.claude/b.md" "$R/src/c.ts" > "$R/.myspec.json"
g add -A && g commit -qm init

MEMORY_CHANGED="" SETUP_CHANGED=""
# check <memory dir> <want> <desc>: "<memory><setup>", and the same from tree_changed.
check() {
  local m=0 s=0
  conformance_changes "$R" "$1"
  eq "$MEMORY_CHANGED$SETUP_CHANGED" "$2" "$3"
  tree_changed "$R" "$1" && m=1
  tree_changed "$R" .claude .myspec.json && s=1
  [ -z "$MEMORY_CHANGED" ] || eq "$MEMORY_CHANGED$SETUP_CHANGED" "$m$s" "$3: as tree_changed"
}
reset() { g reset -q --hard && g clean -fdq; }

check .ai/memory 00 "a clean tree"
printf x >> "$R/src/c.ts"; check .ai/memory 00 "a change elsewhere"; reset
printf x >> "$R/.ai/memory/a.md"; check .ai/memory 10 "a memory change"; reset
printf x >> "$R/.myspec.json"; check .ai/memory 01 "a .myspec.json change"; reset
printf x > "$R/.claude/new é.md"; check .ai/memory 01 "an untracked .claude file git quotes"; reset
printf x > "$R/.ai/memory/new é.md"; check .ai/memory 10 "an untracked memory git quotes"; reset
g mv .ai/memory/a.md .ai/memory/z.md; check .ai/memory 10 "a rename inside the memory dir is no setup change"; reset
g mv .ai/memory/a.md .claude/a.md; check .ai/memory 11 "a rename from memory to .claude is both"; reset
g rm -q .claude/b.md; check .ai/memory 01 "a staged deletion"; reset
printf x > "$R/docs-new"; mkdir -p "$R/docs/ai/memory"; printf x > "$R/docs/ai/memory/m.md"
check docs/ai/memory 10 "a memory dir in an untracked tree"; reset

# Left to tree_changed: a memory dir the answer cannot be split for.
for d in '' .claude/memory ./.ai/memory ../x/memory /abs/memory '.ai/m*'; do
  conformance_changes "$R" "$d"
  eq "$MEMORY_CHANGED$SETUP_CHANGED" "" "left open: '$d'"
done
printf 'not an index\n' > "$R/.git/index"
conformance_changes "$R" .ai/memory
eq "$MEMORY_CHANGED$SETUP_CHANGED" "" "left open: a git status that fails"

printf '\n%d passed, %d failed\n' "$PASS" "$FAIL"
[ "$FAIL" -eq 0 ]
