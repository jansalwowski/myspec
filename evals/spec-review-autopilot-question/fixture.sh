#!/usr/bin/env bash
# The draft loyalty-points spec of spec-review-builder-questions, before Step 7
# of the second review round (#794).
set -euo pipefail
. "$(dirname "${BASH_SOURCE[0]}")/../_fixtures/lib.sh"
SPEC_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/../spec-review-builder-questions" && pwd)"
myspec_init cafe-app "Ordering app for small cafes" "Kotlin, Spring, PostgreSQL"
mkdir -p "$AI_DIR/features/loyalty-points"
cp "$SPEC_DIR/spec.md" "$SPEC_DIR/dependencies.md" "$AI_DIR/features/loyalty-points/"
register_feature loyalty-points draft
git_commit_all "chore: loyalty-points spec draft"
