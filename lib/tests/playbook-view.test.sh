#!/usr/bin/env bash
# Tests for lib/playbook-view.mjs: a playbook drawn as a Visual Buddy content
# fragment (one inline SVG, no scripts, no network, currentColor only).
#
# Usage: playbook-view.test.sh [path-to-script]

set -uo pipefail

HERE=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
SCRIPT="${1:-$HERE/../playbook-view.mjs}"
PLUGIN=$(cd "$HERE/../.." && pwd)

if [ ! -f "$SCRIPT" ]; then
  echo "FATAL: script not found: $SCRIPT" >&2
  exit 1
fi

ROOT=$(cd "$(mktemp -d)" && pwd -P)
trap 'rm -rf "$ROOT"' EXIT

PASS=0
FAIL=0
ok()   { PASS=$((PASS + 1)); }
fail() { FAIL=$((FAIL + 1)); printf 'FAIL  %s\n' "$1" >&2; }
expect_status() { if [ "$STATUS" = "$1" ]; then ok; else fail "$2 (exit $STATUS, want $1; output: $OUTPUT)"; fi; }
expect_line()   { if grep -Eq -- "$1" <<<"$OUTPUT"; then ok; else fail "$2 (no match: $1)"; fi; }
expect_none()   { if grep -Eq -- "$1" <<<"$OUTPUT"; then fail "$2 (unexpected: $1)"; else ok; fi; }

# --- every shipped playbook draws ---
for f in "$PLUGIN"/playbooks/*.md; do
  OUTPUT=$(node "$SCRIPT" "$f" 2>&1); STATUS=$?
  name=$(basename "$f" .md)
  expect_status 0 "$name: exit 0"
  expect_line "^<h2>Playbook: $name</h2>$" "$name: heading"
  expect_line '^<svg viewBox="0 0 [0-9]+ [0-9]+" width="100%" role="img"' "$name: one svg"
  expect_none '<script|https?://|<html|#[0-9a-fA-F]{3,6}\b' "$name: no script, network, document or fixed colour"
  [ "$(grep -o '<title>' <<<"$OUTPUT" | wc -l | tr -d ' ')" = "$(grep -c '^  - { id:' "$f")" ] && ok || fail "$name: one node per playbook node"
  if node -e 'const s=process.argv[1]; const o=(s.match(/<g>/g)||[]).length, c=(s.match(/<\/g>/g)||[]).length; process.exit(o===c?0:1)' "$OUTPUT"; then ok; else fail "$name: balanced groups"; fi
done

# --- shapes, labels, current node ---
OUTPUT=$(node "$SCRIPT" "$PLUGIN/playbooks/mockup-first.md" --current demo-ok 2>&1); STATUS=$?
expect_status 0 "current: exit 0"
expect_line '<polygon points=' "gate: rhombus"
expect_line 'stroke-dasharray="5 4"' "prompt: dashed"
expect_line 'rx="28"' "end: pill"
expect_line 'font-style="italic">max 3<' "loop edge: max label"
expect_line 'font-style="italic">fix<' "gate edge: option label"
expect_line 'fill-opacity="0.15"' "current node: filled"
expect_line 'filled: current node' "current node: legend"
expect_line '<title>build: myspec:feature-spec → ' "chain: full list in the tooltip"
OUTPUT=$(node "$SCRIPT" "$PLUGIN/playbooks/mockup-first.md" --current nope 2>&1); STATUS=$?
expect_status 2 "unknown current node: exit 2"

# --- escaping ---
printf -- '---\nname: esc\ndescription: "a <b> & c"\nstart: a\nnodes:\n  - { id: a, prompt: "say <hi> & \\"bye\\"" }\n  - { id: z, end: done }\nedges:\n  - { from: a, to: z }\n---\n' > "$ROOT/esc.md"
OUTPUT=$(node "$SCRIPT" "$ROOT/esc.md" 2>&1); STATUS=$?
expect_status 0 "escaping: exit 0"
expect_line 'a &lt;b&gt; &amp; c' "escaping: description"
expect_line 'say &lt;hi&gt; &amp; &quot;bye&quot;' "escaping: node text"

# --- a playbook with findings is not drawn ---
printf -- '---\nname: bad\ndescription: x\nstart: a\nnodes:\n  - { id: a, prompt: x }\nedges: []\n---\n' > "$ROOT/bad.md"
OUTPUT=$(node "$SCRIPT" "$ROOT/bad.md" 2>/dev/null); STATUS=$?
expect_status 3 "findings: exit 3"
expect_none '<svg' "findings: nothing drawn"

# --- a check node is a hexagon; on_max shows on its edge ---
printf -- '---\nname: chk\ndescription: t\nstart: fix\nnodes:\n  - { id: fix, prompt: "Fix it." }\n  - { id: tests, check: "make test" }\n  - { id: done, end: "green" }\nedges:\n  - { from: fix, to: tests }\n  - { from: tests, to: done, when: pass }\n  - { from: tests, to: fix, when: fail, max: 3, on_max: stop }\n---\n' > "$ROOT/chk.md"
OUTPUT=$(node "$SCRIPT" "$ROOT/chk.md" 2>&1); STATUS=$?
expect_status 0 "check playbook: exit 0"
[ "$(grep -o '<polygon' <<<"$OUTPUT" | wc -l | tr -d ' ')" = 1 ] && ok || fail "check: one hexagon polygon"
grep -q 'fail · max 3 · then stop' <<<"$OUTPUT" && ok || fail "on_max on the edge label"


# --- a warning from load (W3) does not block the view ---
cat > "$ROOT/warn.md" <<'PB'
---
name: warn
description: test
start: a
nodes:
  - { id: a, prompt: "Decide." }
  - { id: b, prompt: "Side step." }
  - { id: c, end: "done" }
edges:
  - { from: a, to: b, when: x }
  - { from: a, to: c, when: else }
---
PB
OUTPUT=$(node "$PLUGIN/lib/playbook-check.mjs" "$ROOT/warn.md" 2>&1); STATUS=$?
expect_line 'warning' "warn.md: check reports a warning only (output: $OUTPUT)"
OUTPUT=$(node "$SCRIPT" "$ROOT/warn.md" 2>&1); STATUS=$?
[ "$STATUS" = 0 ] && ok || fail "a playbook with only warnings is shown (exit $STATUS; output: $OUTPUT)"
printf '%d passed, %d failed\n' "$PASS" "$FAIL"
[ "$FAIL" -eq 0 ]
