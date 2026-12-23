#!/usr/bin/env bash
# loyalty-points: a draft spec that feature-spec wrote from a two-line request.
# It passes the form checks and leaves out decisions that a builder needs (#794).
# The graders read two of them:
# - is a balance kept per cafe, or shared by all cafes that use the app?
# - what happens to the points when a customer closes the account?
set -euo pipefail
. "$(dirname "${BASH_SOURCE[0]}")/../_fixtures/lib.sh"
CASE_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
myspec_init cafe-app "Ordering app for small cafes" "Kotlin, Spring, PostgreSQL"
mkdir -p "$AI_DIR/features/loyalty-points"
cp "$CASE_DIR/spec.md" "$CASE_DIR/dependencies.md" "$AI_DIR/features/loyalty-points/"
register_feature loyalty-points draft
git_commit_all "chore: loyalty-points spec draft"
