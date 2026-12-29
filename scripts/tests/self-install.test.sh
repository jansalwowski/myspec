#!/usr/bin/env bash
# Regression fixture for scripts/sync-self-install.mjs and the pre-commit
# step that runs it. The repo installs its own framework files (aiDir
# maintainer/, .claude/rules/); an edit to framework-files/ without them made
# /myspec:doctor report framework-drift (#578 review). CI runs --check on the
# repo; the fixture shows the check fails on drift and that pre-commit fixes
# it in the same commit.
#
# Usage: self-install.test.sh

set -uo pipefail
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1

HERE=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
SRC=$(cd "$HERE/../.." && pwd)
SCRIPT="$SRC/scripts/sync-self-install.mjs"
[ -f "$SCRIPT" ] || { echo "FATAL: script not found: $SCRIPT" >&2; exit 1; }
command -v node >/dev/null 2>&1 || { echo "SKIP: node not found"; exit 0; }

TMP=$(cd "$(mktemp -d)" && pwd -P)
trap 'rm -rf "$TMP"' EXIT

PASS=0
FAIL=0
ok()   { PASS=$((PASS + 1)); }
fail() { FAIL=$((FAIL + 1)); printf 'FAIL  %s\n' "$1" >&2; }
expect_eq()  { if [ "$1" = "$2" ]; then ok; else fail "$3 (got: $1, want: $2)"; fi; }
expect_has() { case "$1" in *"$2"*) ok ;; *) fail "$3 (missing [$2] in: $1)" ;; esac; }

# 1. The repo itself is in sync.
OUT=$(node "$SCRIPT" --check 2>&1); STATUS=$?
expect_eq "$STATUS" 0 "this repo's installed framework files match framework-files/: $OUT"

# A fixture repo: a copy of what the sync needs, committed and in sync.
REPO="$TMP/repo"
mkdir -p "$REPO"
( cd "$SRC" && git ls-files -z -- framework-files lib scripts .githooks maintainer .claude/rules .myspec.json \
  | xargs -0 tar -cf - ) | tar -xf - -C "$REPO"
cd "$REPO" || exit 1
git init -q && git config user.email t@example.invalid && git config user.name t
git config core.hooksPath .githooks
git add -A && git commit -q --no-verify -m base

# 2. --check fails on drift and names the file; the default mode fixes it.
echo "- drift" >> framework-files/rules/paths.md
OUT=$(node scripts/sync-self-install.mjs --check 2>&1); STATUS=$?
expect_eq "$STATUS" 1 "--check fails when a framework file changed without its copy"
expect_has "$OUT" ".claude/rules/paths.md" "--check names the stale copy"
OUT=$(node scripts/sync-self-install.mjs 2>&1); STATUS=$?
expect_eq "$STATUS" 0 "the default mode writes the copy"
OUT=$(node scripts/sync-self-install.mjs --check 2>&1); STATUS=$?
expect_eq "$STATUS" 0 "--check passes after a sync"
git checkout -q -- .

# 3. ${aiDir} is rendered, not copied raw.
OUT=$(grep -c '\${aiDir}' .claude/rules/memory-system.md)
expect_eq "$OUT" 0 "installed copies have \${aiDir} rendered"

# 4. pre-commit stages the synced copy in the same commit, from staged content.
echo "- staged change" >> framework-files/rules/workflow.md
git add framework-files/rules/workflow.md
echo "- unstaged change" >> framework-files/rules/workflow.md
OUT=$(git commit -q -m "edit a rule" 2>&1); STATUS=$?
expect_eq "$STATUS" 0 "the commit passes"
expect_has "$OUT" "synced .claude/rules/workflow.md" "pre-commit says what it synced"
COMMITTED=$(git show HEAD:.claude/rules/workflow.md)
expect_has "$COMMITTED" "staged change" "the committed copy has the staged change"
case "$COMMITTED" in *"unstaged change"*) fail "the committed copy must not have the unstaged change" ;; *) ok ;; esac
git checkout -q -- framework-files/rules/workflow.md
OUT=$(node scripts/sync-self-install.mjs --check 2>&1); STATUS=$?
expect_eq "$STATUS" 0 "the tree is in sync after the commit"

# 5. A marker-merge file's project section and later date are the project's: no
# drift, and a sync of the framework region keeps them.
F=maintainer/anti-patterns.md
awk '/^updated:/ && !d { print "updated: 2099-01-01"; d = 1; next }
     { print } /myspec:project-start/ { print "- our own note" }' "$F" > "$TMP/f" && cp "$TMP/f" "$F"
OUT=$(node scripts/sync-self-install.mjs --check 2>&1); STATUS=$?
expect_eq "$STATUS" 0 "a project note and a later date are not drift: $OUT"
awk '/myspec:framework-end/ { print "- new framework line" } { print }' framework-files/anti-patterns.md > "$TMP/f" \
  && cp "$TMP/f" framework-files/anti-patterns.md
OUT=$(node scripts/sync-self-install.mjs --check 2>&1); STATUS=$?
expect_eq "$STATUS" 1 "a changed framework region is still drift"
node scripts/sync-self-install.mjs >/dev/null
COPY=$(cat "$F")
expect_has "$COPY" "- new framework line" "the sync writes the framework region"
expect_has "$COPY" "- our own note" "the sync keeps the project note"
expect_has "$COPY" "updated: 2099-01-01" "the sync keeps the later date"
OUT=$(node scripts/sync-self-install.mjs --check 2>&1); STATUS=$?
expect_eq "$STATUS" 0 "in sync after the merge: $OUT"

printf 'self-install: %d passed, %d failed\n' "$PASS" "$FAIL"
[ "$FAIL" -eq 0 ]
