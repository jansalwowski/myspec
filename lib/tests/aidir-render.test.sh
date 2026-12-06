#!/usr/bin/env bash
# Tests for lib/aidir-render.mjs, the one rule init, update, setup-doctor and
# pin-reconcile render a framework document by (#464): `${aiDir}` becomes the
# project's value and `$${aiDir}` a literal `${aiDir}`.
#
# Usage: aidir-render.test.sh [path-to-script]

set -uo pipefail

HERE=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
SCRIPT="${1:-$HERE/../aidir-render.mjs}"
PLUGIN=$(cd "$HERE/../.." && pwd)

if [ ! -f "$SCRIPT" ]; then
  echo "FATAL: script not found: $SCRIPT" >&2
  exit 1
fi

ROOT=$(cd "$(mktemp -d)" && pwd -P)
REPO="$ROOT/proj"
trap 'rm -rf "$ROOT"' EXIT
mkdir -p "$REPO"

PASS=0
FAIL=0
ok()   { PASS=$((PASS + 1)); }
fail() { FAIL=$((FAIL + 1)); printf 'FAIL  %s\n' "$1" >&2; }

run() { OUTPUT=$(cd "$REPO" && node "$SCRIPT" "$@" 2>&1); STATUS=$?; }
expect() {  # expect <expected output> <description>
  if [ "$STATUS" -eq 0 ] && [ "$OUTPUT" = "$1" ]; then ok; else fail "$2 (exit $STATUS, got: $OUTPUT)"; fi
}

SRC="$ROOT/src.md"

# ═══ the rule ════════════════════════════════════════════════════════════════

printf '{"aiDir": ".ai/"}\n' > "$REPO/.myspec.json"

# shellcheck disable=SC2016 # literal text, not an expansion
printf 'a `${aiDir}/x` b ${aiDir}${aiDir}\n' > "$SRC"
run "$SRC"
# shellcheck disable=SC2016 # literal text, not an expansion
expect 'a `.ai/x` b .ai.ai' "every placeholder takes the configured value, trailing slash dropped"

# shellcheck disable=SC2016 # literal text, not an expansion
printf 'use `$${aiDir}/f` not `${aiDir}/f`\n' > "$SRC"
run "$SRC"
# shellcheck disable=SC2016 # literal text, not an expansion
expect 'use `${aiDir}/f` not `.ai/f`' "\$\${aiDir} stays a literal placeholder beside a rendered one"

# shellcheck disable=SC2016 # literal text, not an expansion
printf '$$${aiDir} $aiDir {aiDir}\n' > "$SRC"
run "$SRC"
# shellcheck disable=SC2016 # literal text, not an expansion
expect '$${aiDir} $aiDir {aiDir}' "only the exact forms are rendered: one extra \$ before the escape is kept"

printf '{"aiDir": "a$&b"}\n' > "$REPO/.myspec.json"
# shellcheck disable=SC2016 # literal text, not an expansion
printf '${aiDir}\n' > "$SRC"
run "$SRC"
# shellcheck disable=SC2016 # literal text, not an expansion
expect 'a$&b' "a value with replacement-pattern characters is written as is"

rm "$REPO/.myspec.json"
run "$SRC"
DEFAULT=$(node -e 'console.log(JSON.parse(require("fs").readFileSync(process.argv[1],"utf8")).keys.aiDir.default)' "$PLUGIN/lib/myspec-config.schema.json")
expect "$DEFAULT" "no .myspec.json renders the schema default"

mkdir -p "$ROOT/other"
printf '{"aiDir": "docs/ai"}\n' > "$ROOT/other/.myspec.json"
run "$SRC" --root "$ROOT/other"
expect 'docs/ai' "--root reads that project's aiDir"

# ═══ the shipped document that needs the escape ══════════════════════════════

printf '{"aiDir": ".ai"}\n' > "$REPO/.myspec.json"
run "$PLUGIN/framework-files/rules/paths.md"
# shellcheck disable=SC2016 # literal text, not an expansion
grep -qF '| Framework-managed doc (during skill or blueprint authoring) | `${aiDir}/features/foo/spec.md` |' <<<"$OUTPUT" && ok \
  || fail "rules/paths.md keeps the literal placeholder in its Use column"
grep -qF '  - .ai/**' <<<"$OUTPUT" && ok || fail "rules/paths.md still renders its paths: glob"
# shellcheck disable=SC2016 # literal text, not an expansion
grep -qF '$$' <<<"$OUTPUT" && fail "rendered rules/paths.md carries no escape" || ok

# ═══ install: init's whole tree in one call (#611) ═══════════════════════════
# init used to render file by file, and the agent's batch loop over a
# space-separated list ran once under zsh and wrote empty files.

INST="$ROOT/inst"
mkdir -p "$INST"
printf '{"aiDir": "docs/ai/"}\n' > "$INST/.myspec.json"
OUTPUT=$(cd "$INST" && node "$SCRIPT" install aidir 2>&1); STATUS=$?
[ "$STATUS" -eq 0 ] && ok || fail "install aidir exits 0 (got $STATUS: $OUTPUT)"

# Every shipped source lands at its destination, rendered.
check_installed() {  # check_installed <source under plugin> <dest under project>
  if [ ! -s "$INST/$2" ]; then fail "install wrote $2 (missing or empty)"; return; fi
  [ "$(cat "$INST/$2")" = "$(cd "$INST" && node "$SCRIPT" "$PLUGIN/$1")" ] && ok || fail "$2 is $1 rendered"
}
while IFS= read -r f; do
  check_installed "$f" "docs/ai/${f#scaffolding/}"
done < <(cd "$PLUGIN" && git ls-files scaffolding)
while IFS= read -r k; do
  case "$k" in
    templates/*) check_installed "framework-files/$k" "docs/ai/.templates/${k#templates/}" ;;
    *)           check_installed "framework-files/$k" "docs/ai/$k" ;;
  esac
done < <(node -e 'const m=JSON.parse(require("fs").readFileSync(process.argv[1],"utf8"));for(const [k,v] of Object.entries(m.files))if(!v.when)console.log(k)' "$PLUGIN/framework-files/manifest.json")
for d in memory/sessions/archive ideas/processed conventions decisions plans; do
  [ -f "$INST/docs/ai/$d/.gitkeep" ] && ok || fail "install creates docs/ai/$d/.gitkeep"
done
[ -e "$INST/docs/ai/templates" ] && fail "install never creates docs/ai/templates/" || ok

# A dotfile in the plugin's scaffolding (a stray .DS_Store) is not copied.
COPY="$ROOT/plugin-copy"
mkdir -p "$COPY" "$ROOT/inst-dot"
cp -R "$(dirname "$SCRIPT")" "$COPY/lib"
cp -R "$PLUGIN/framework-files" "$PLUGIN/scaffolding" "$COPY/"
touch "$COPY/scaffolding/.DS_Store" "$COPY/scaffolding/memory/.DS_Store"
(cd "$ROOT/inst-dot" && node "$COPY/lib/$(basename "$SCRIPT")" install aidir >/dev/null 2>&1)
[ -n "$(find "$ROOT/inst-dot" -name .DS_Store)" ] && fail "install skips dotfiles in scaffolding" || ok
[ -s "$ROOT/inst-dot/.ai/memory/index.md" ] && ok || fail "install from a copied plugin writes the tree"
[ -e "$INST/.claude/rules" ] && fail "install aidir writes no rules" || ok
grep -q 'docs/ai/memory/index.md' <<<"$OUTPUT" && ok || fail "install lists what it wrote (got: $OUTPUT)"

# An existing file is kept, not overwritten.
printf 'mine\n' > "$INST/docs/ai/memory/index.md"
OUTPUT=$(cd "$INST" && node "$SCRIPT" install aidir 2>&1); STATUS=$?
[ "$STATUS" -eq 0 ] && [ "$(cat "$INST/docs/ai/memory/index.md")" = mine ] && ok || fail "install keeps an existing file"
grep -q '^kept docs/ai/memory/index.md' <<<"$OUTPUT" && ok || fail "install reports a kept file (got: $OUTPUT)"

# Rules: every unconditional entry to its dest; a `when` entry is left for its blueprint.
OUTPUT=$(cd "$INST" && node "$SCRIPT" install rules 2>&1); STATUS=$?
[ "$STATUS" -eq 0 ] && ok || fail "install rules exits 0 (got $STATUS: $OUTPUT)"
while IFS=$'\t' read -r k dest; do
  check_installed "framework-files/rules/$k" "$dest"
done < <(node -e 'const m=JSON.parse(require("fs").readFileSync(process.argv[1],"utf8"));for(const [k,v] of Object.entries(m.rules))if(!v.when)console.log(k+"\t"+v.dest)' "$PLUGIN/framework-files/manifest.json")
[ -e "$INST/.claude/rules/visual-questions.md" ] && fail "install rules skips a conditional entry" || ok

OUTPUT=$(cd "$INST" && node "$SCRIPT" install bogus 2>&1); STATUS=$?
[ "$STATUS" -eq 2 ] && ok || fail "install with an unknown target exits 2 (got $STATUS)"

# ═══ usage ═══════════════════════════════════════════════════════════════════

run
[ "$STATUS" -eq 2 ] && ok || fail "no source exits 2 (got $STATUS)"
run "$ROOT/missing.md"
[ "$STATUS" -eq 2 ] && ok || fail "an unreadable source exits 2 (got $STATUS)"
run "$SRC" --bogus
[ "$STATUS" -eq 2 ] && ok || fail "an unknown flag exits 2 (got $STATUS)"

printf '\n%s passed, %s failed\n' "$PASS" "$FAIL"
[ "$FAIL" -eq 0 ]
