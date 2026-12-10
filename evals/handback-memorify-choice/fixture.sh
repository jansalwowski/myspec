#!/usr/bin/env bash
# Billing app with empty memory indexes: nothing saved yet (#665).
set -euo pipefail
. "$(dirname "${BASH_SOURCE[0]}")/../_fixtures/lib.sh"
myspec_init
copy_tree project-billing
git_commit_all "chore: billing app"
