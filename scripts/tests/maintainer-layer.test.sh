#!/usr/bin/env bash
# Regression fixture for scripts/check-maintainer-layer.sh: the maintainer
# layer (maintainer/) must not leak into what the plugin loads or copies into
# a consumer project. Each violation case must fail; the repo itself must pass.
#
# Usage: maintainer-layer.test.sh

set -uo pipefail

HERE=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
REPO_ROOT=$(cd "$HERE/../.." && pwd)
SCRIPT="$REPO_ROOT/scripts/check-maintainer-layer.sh"
[ -f "$SCRIPT" ] || { echo "FATAL: script not found: $SCRIPT" >&2; exit 1; }

TMP=$(cd "$(mktemp -d)" && pwd -P)
trap 'rm -rf "$TMP"' EXIT

PASS=0
FAIL=0
ok()   { PASS=$((PASS + 1)); }
fail() { FAIL=$((FAIL + 1)); printf 'FAIL  %s\n' "$1" >&2; }
expect_eq()  { if [ "$1" = "$2" ]; then ok; else fail "$3 (got: $1, want: $2)"; fi; }
expect_has() { case "$1" in *"$2"*) ok ;; *) fail "$3 (missing [$2] in: $1)" ;; esac; }
run() { OUTPUT=$(bash "$SCRIPT" "$FIX" 2>&1); STATUS=$?; }

# A clean fixture: shipped trees plus a maintainer/ that only maintainers read.
fixture() {
  FIX="$TMP/$1"
  mkdir -p "$FIX/skills/demo" "$FIX/framework-files" "$FIX/maintainer/memory" "$FIX/lib"
  printf -- '---\nname: demo\n---\nRead ${aiDir}/memory/index.md.\n' > "$FIX/skills/demo/SKILL.md"
  printf '{"files": {"memory/index.md": {}}}\n' > "$FIX/framework-files/manifest.json"
  printf '# Lessons\n' > "$FIX/maintainer/memory/index.md"
  printf '# Principles\n' > "$FIX/maintainer/principles.md"
}

fixture clean
run
expect_eq "$STATUS" 0 "clean fixture passes"

fixture skill-ref
printf 'See maintainer/principles.md.\n' >> "$FIX/skills/demo/SKILL.md"
run
expect_eq "$STATUS" 1 "a shipped skill naming maintainer/ fails"
expect_has "$OUTPUT" "skills/demo/SKILL.md" "the failure names the file"

fixture manifest-ref
printf '{"files": {"principles.md": {"source": "maintainer/principles.md"}}}\n' > "$FIX/framework-files/manifest.json"
run
expect_eq "$STATUS" 1 "a manifest entry sourced from maintainer/ fails"

fixture lib-ref
printf 'cat "$ROOT/maintainer/memory/index.md"\n' > "$FIX/lib/x.sh"
run
expect_eq "$STATUS" 1 "a lib script reading maintainer/ fails"

fixture join-ref
printf "const p = join(root, 'maintainer', 'principles.md');\n" > "$FIX/lib/x.mjs"
run
expect_eq "$STATUS" 1 "a lib module joining a 'maintainer' path segment fails"

fixture bare-dir-ref
printf 'Notes live in `maintainer/`.\n' >> "$FIX/skills/demo/SKILL.md"
run
expect_eq "$STATUS" 1 "a bare maintainer/ reference fails"

fixture plugin-manifest-ref
mkdir -p "$FIX/.claude-plugin" && printf '{"hooks": "./maintainer/hooks.json"}\n' > "$FIX/.claude-plugin/plugin.json"
mkdir -p "$FIX/maintainer" && printf '{}\n' > "$FIX/maintainer/hooks.json"
run
expect_eq "$STATUS" 1 "plugin.json pointing into maintainer/ fails"

fixture prose-slash
printf 'Ask the repo maintainer/owner first.\n' >> "$FIX/skills/demo/SKILL.md"
run
expect_eq "$STATUS" 0 "prose maintainer/owner names no entry and passes"

fixture skill-inside
mkdir -p "$FIX/maintainer/skills/x" && printf -- '---\nname: x\n---\n' > "$FIX/maintainer/skills/x/SKILL.md"
run
expect_eq "$STATUS" 1 "a SKILL.md inside maintainer/ fails"

fixture other-word
printf 'Ask a maintainer. The repo-maintainer/ tool and .maintainer/ are other paths.\n' >> "$FIX/skills/demo/SKILL.md"
run
expect_eq "$STATUS" 0 "the word maintainer and other paths ending in maintainer/ pass"

FIX="$REPO_ROOT"
run
expect_eq "$STATUS" 0 "this repo passes: $OUTPUT"

printf 'maintainer-layer: %d passed, %d failed\n' "$PASS" "$FAIL"
[ "$FAIL" -eq 0 ]
