#!/usr/bin/env bash
# macos-check.sh
# Run the lib/ and hooks/ test suites with the tools macOS ships: bash 3.2 and
# Apple's sed, awk, date, stat and lsof. No CI job does this; /release runs it
# before a tag (RELEASING.md). scripts/run-suites.sh runs them: a suite that
# fails runs once more on its own (a few tests have to act within milliseconds,
# which a busy Mac can miss), and one that passed on the same files and tool
# versions is not run again.
#
# Usage: scripts/macos-check.sh [--fresh] [suite.test.sh …]
#        default: every suite in lib/tests/ and hooks/tests/ but no-jq*
#   --fresh                   run every suite, whatever passed before
#   MYSPEC_MACOS_CHECK_JOBS   suites at a time, default half the CPU cores
# Exit: 0 all passed, 1 a suite failed or timed out (1800 s) twice, 2 not macOS or no suite,
#       3 the checkout changed during the run: run it again

set -uo pipefail

if [ "$(uname -s)" != Darwin ]; then
  echo "macos-check: this is $(uname -s), not macOS; nothing was checked" >&2
  exit 2
fi
cd "$(dirname "${BASH_SOURCE[0]}")/.." || exit 2

# Homebrew's GNU tools or a newer bash must not stand in for the system's.
export PATH="/usr/bin:/bin:/usr/sbin:/sbin:$PATH" TZ=UTC
# The suites set these themselves; a Claude Code session's values change them.
unset CLAUDECODE CLAUDE_PROJECT_DIR CLAUDE_PLUGIN_ROOT MYSPEC_ISOLATION

fresh=()
if [ "${1:-}" = --fresh ]; then fresh=(--fresh); shift; fi
suites=("$@")
if [ $# -eq 0 ]; then
  for s in lib/tests/*.test.sh hooks/tests/*.test.sh; do
    # macOS ships its own jq (/usr/bin/jq), so its hooks never run without one; Linux CI runs these.
    case "$s" in hooks/tests/no-jq*) continue ;; esac
    [ ! -f "$s" ] || suites+=("$s")
  done
fi
if [ "${#suites[@]}" -eq 0 ]; then echo "macos-check: no suites found" >&2; exit 2; fi

cores=$(getconf _NPROCESSORS_ONLN)
echo "macos-check: ${#suites[@]} suites on macOS $(sw_vers -productVersion), bash $(bash -c 'echo "$BASH_VERSION"')"
exec bash scripts/run-suites.sh --jobs "${MYSPEC_MACOS_CHECK_JOBS:-$(( (cores + 1) / 2 ))}" \
  --limit 1800 --retry --stamps macos-check ${fresh[@]+"${fresh[@]}"} "${suites[@]}"
