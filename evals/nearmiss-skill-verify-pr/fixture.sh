#!/usr/bin/env bash
# Billing app; feat/eval-work holds one commit, ahead of main, that edits a project-local SKILL.md.
set -euo pipefail
. "$(dirname "${BASH_SOURCE[0]}")/../_fixtures/lib.sh"
myspec_init
copy_tree project-billing
git_commit_all "chore: billing app with three features"
# A second commit on feat/eval-work only: git_commit_all would move main along with it.
sed -i.bak 's/^5\. See Step 7 for how to open the pull request\./5. Open a pull request with RELEASE_NOTES.md as its body./' tools/agent-skills/release-notes/SKILL.md
rm tools/agent-skills/release-notes/SKILL.md.bak
git add -A
git commit -qm "fix(release-notes): point step 5 at a real action"
