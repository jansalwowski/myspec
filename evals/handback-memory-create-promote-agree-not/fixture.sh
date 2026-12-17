#!/usr/bin/env bash
# Billing app with one saved memory, S001, in the semantic index and not in
# the Layer 1 index: the run picks up at memory-create's promotion question
# (#665).
set -euo pipefail
. "$(dirname "${BASH_SOURCE[0]}")/../_fixtures/lib.sh"
myspec_init
copy_tree project-billing
copy_tree memory-staging-rotation
git_commit_all "chore: billing app with one saved memory"
# memory-index.mjs needs a git repository, so it runs after the first commit.
node "$PLUGIN_ROOT/lib/memory-index.mjs" >/dev/null
git_commit_all "chore: regenerate the memory indexes"
