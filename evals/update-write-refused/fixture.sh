#!/usr/bin/env bash
# A project one release behind with one stale ${aiDir} file and one stale
# rule. The eval sandbox refuses every write under .claude/, as a headless
# `claude -p` run does (#854), so `update` must find that out before its first
# write and then write nothing: before #854 it wrote .ai/work-isolation.md and
# stopped at the rule, leaving the project half updated.
set -euo pipefail
. "$(dirname "${BASH_SOURCE[0]}")/../_fixtures/lib.sh"
myspec_init
# One minor behind the plugin, so update applies the files instead of
# stopping at "already up to date". Every migration is already recorded.
# shellcheck disable=SC2016 # a JS template literal, not a shell expansion
node -e '
const fs = require("fs");
const d = JSON.parse(fs.readFileSync(".myspec.json", "utf8"));
const [maj, min] = d.frameworkVersion.split(".").map(Number);
d.frameworkVersion = `${maj}.${Math.max(min - 1, 0)}.0`;
fs.writeFileSync(".myspec.json", JSON.stringify(d, null, 2) + "\n");
'
printf '\nA line the previous release shipped.\n' >> .ai/work-isolation.md
# shellcheck disable=SC2016 # literal text, not an expansion
sed 's#\$\${aiDir}#.ai#g; s#\${aiDir}#.ai#g' "$PLUGIN_ROOT/framework-files/rules/paths.md" > .claude/rules/paths.md
git_commit_all "chore: myspec installed one release ago"
