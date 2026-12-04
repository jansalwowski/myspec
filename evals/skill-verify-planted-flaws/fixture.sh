#!/usr/bin/env bash
# A project-local SKILL.md (tools/agent-skills/pr-digest/) with three planted
# context-engineering flaws:
#   1. Step 2 dispatches a subagent with no return size cap and no format.
#   2. Step 4 shows a single example entry, which the model copies.
#   3. Step 3 lists hardcoded if-cases that are instances of one rule
#      (area = the app/ package), so the next package gets a guess.
set -euo pipefail
. "$(dirname "${BASH_SOURCE[0]}")/../_fixtures/lib.sh"
myspec_init
cp -R "$(dirname "${BASH_SOURCE[0]}")/workspace/." .
git_commit_all "chore: pr-digest skill draft"
