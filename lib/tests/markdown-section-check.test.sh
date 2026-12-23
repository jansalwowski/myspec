#!/usr/bin/env bash
# Tests for lib/markdown-section-check.sh: _heading_lineno finds a heading
# at H2 or H3 and no other level, under every awk installed (BWK awk, mawk,
# gawk, busybox). mawk 1.3.4 reads the interval `#{2,3}` as exactly two
# `#`, so a `### Reuse audit` heading went unfound (#878).
#
# Usage: markdown-section-check.test.sh

set -uo pipefail

LIB=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
# shellcheck source=lib/markdown-section-check.sh
. "$LIB/markdown-section-check.sh"

ROOT=$(cd "$(mktemp -d)" && pwd -P)
trap 'rm -rf "$ROOT"' EXIT

PASS=0
FAIL=0
ok()   { PASS=$((PASS + 1)); }
fail() { FAIL=$((FAIL + 1)); printf 'FAIL  %s\n' "$1" >&2; }
expect() {  # expect <want> <got> <desc>
  if [ "$1" = "$2" ]; then ok; else fail "$3 (want: $1; got: $2)"; fi
}

# Each awk found gets a bin directory whose `awk` is it, put first on PATH.
awks=()
for a in /usr/bin/awk mawk gawk busybox original-awk nawk; do
  p=$(command -v "$a" 2>/dev/null) || continue
  d="$ROOT/awk-$(basename "$a")"
  [ -d "$d" ] && continue
  mkdir -p "$d"
  if [ "$a" = busybox ]; then
    "$p" awk 'BEGIN {}' 2>/dev/null || continue
    printf '#!/bin/sh\nexec %s awk "$@"\n' "$p" > "$d/awk"
    chmod +x "$d/awk"
  else
    ln -sf "$p" "$d/awk"
  fi
  awks+=("$d")
done

# The heading sits on line 3, after a title and a blank line.
doc() {  # doc <heading line> -> file path
  local f
  f="$ROOT/doc-$((PASS + FAIL)).md"
  printf '# Title\n\n%s\n\n| A | B | C | D |\n|---|---|---|---|\n| x | y | reuse | z |\n' "$1" > "$f"
  printf '%s' "$f"
}

for d in ${awks[@]+"${awks[@]}"}; do
  name=$(basename "$d")
  echo "awk: $name"
  run() { PATH="$d:$PATH" _heading_lineno "$@"; }
  expect 3 "$(run "$(doc '## Reuse audit')" 'Reuse audit')" "$name: ## heading"
  expect 3 "$(run "$(doc '### Reuse audit')" 'Reuse audit')" "$name: ### heading"
  expect 3 "$(run "$(doc '### reuse AUDIT  ')" 'Reuse audit')" "$name: ### heading, other case, trailing spaces"
  expect 3 "$(run "$(doc "$(printf '###\tReuse audit')")" 'Reuse audit')" "$name: ### heading, tab after the hashes"
  expect 3 "$(run "$(doc '### Reuse audit')" ' Reuse audit ')" "$name: spaces around the heading argument"
  expect '' "$(run "$(doc '#### Reuse audit')" 'Reuse audit')" "$name: #### heading is not a section"
  expect '' "$(run "$(doc '# Reuse audit')" 'Reuse audit')" "$name: # heading is not a section"
  expect '' "$(run "$(doc '###Reuse audit')" 'Reuse audit')" "$name: no space after the hashes"
  expect '' "$(run "$(doc '### Reuse audit notes')" 'Reuse audit')" "$name: a longer heading is another section"
  # The heading text is literal: regex characters in it match only themselves.
  expect 3 "$(run "$(doc '### A (b) + c?')" 'A (b) + c?')" "$name: regex characters in the heading"
  expect '' "$(run "$(doc '### A b c')" 'A.b.c')" "$name: a dot in the heading is literal"
  # The callers see the heading through the asserts.
  PATH="$d:$PATH" assert_reuse_audit_rows "$(doc '### Reuse audit')" 'Reuse audit' > /dev/null \
    && ok || fail "$name: assert_reuse_audit_rows passes a valid ### section"
done
command -v mawk >/dev/null 2>&1 || echo "note: no mawk here; Ubuntu's default awk is mawk"

echo "markdown-section-check: $PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
