#!/usr/bin/env bash
# check-maintainer-layer.sh: keep maintainer/ out of what the plugin ships.
#
# A plugin install copies the whole tracked tree, so maintainer/ is always
# on disk in a consumer's plugin cache. No path can be excluded. What must
# hold is that nothing the plugin loads or copies into a project reaches it:
#   1. no shipped tree names maintainer/ (a skill would send the agent to a
#      file the consumer's project does not have; the manifest or scaffolding
#      would copy it into the project);
#   2. maintainer/ holds no plugin component (SKILL.md, agent, hooks.json,
#      plugin.json), which reads as a shipped part when moved or copied.
#
# Usage: check-maintainer-layer.sh [repo_root]   (default: this repo)
# Exit: 0 clean, 1 a violation (one line each on stderr).

set -uo pipefail

ROOT=${1:-$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)}
cd "$ROOT" || { echo "check-maintainer-layer: no such dir: $ROOT" >&2; exit 2; }

SHIPPED=(.claude-plugin skills agents hooks hooks.json lib workflows playbooks framework-files blueprints templates scaffolding examples)
status=0

# What counts as a reference to the directory, not the word:
#   maintainer/<an entry that exists in it>   maintainer/principles.md
#   maintainer/ followed by no path character  "see maintainer/" , `maintainer/`
#   a quoted path segment                      join(root, 'maintainer', ...)
# Prose such as "the repo maintainer/owner" names no entry and passes.
entries=""
if [ -d maintainer ]; then
  for e in maintainer/* maintainer/.[!.]*; do
    [ -e "$e" ] || continue
    e=${e#maintainer/}
    entries="${entries:+$entries|}${e//./\\.}"
  done
fi
B='(^|[^A-Za-z0-9_.-])'
PATTERN="${B}maintainer/([^A-Za-z0-9_.-]|\$)|['\"]maintainer['\"]"
[ -z "$entries" ] || PATTERN="$PATTERN|${B}maintainer/($entries)([^A-Za-z0-9_-]|\$)"

existing=()
for p in "${SHIPPED[@]}"; do [ -e "$p" ] && existing+=("$p"); done
if [ ${#existing[@]} -gt 0 ]; then
  while IFS= read -r hit; do
    echo "check-maintainer-layer: shipped file names maintainer/: $hit" >&2
    echo "  Move the content into the shipped tree, or drop the reference: consumers do not have maintainer/." >&2
    status=1
  done < <(grep -rnE "$PATTERN" "${existing[@]}" 2>/dev/null)
fi

if [ -d maintainer ]; then
  while IFS= read -r f; do
    echo "check-maintainer-layer: plugin component inside maintainer/: $f" >&2
    echo "  Maintainer skills belong in .claude/skills/; shipped ones in skills/." >&2
    status=1
  done < <(find maintainer \( -name SKILL.md -o -name hooks.json -o -name plugin.json -o -path 'maintainer/agents/*' \) -print)
fi

exit "$status"
