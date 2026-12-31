#!/usr/bin/env bash
# Billing app plus a live session log that session-complete has already
# updated. The prompt gives the friction report that the scan printed, so the
# run picks up at the question about its prompts (#1007).
set -euo pipefail
. "$(dirname "${BASH_SOURCE[0]}")/../_fixtures/lib.sh"
myspec_init
copy_tree project-billing
copy_tree session-invoice-export-reviewed
git_commit_all "chore: billing app with a reviewed session log"
