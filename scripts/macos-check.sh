#!/usr/bin/env bash
# macos-check.sh
# Run the lib/ and hooks/ test suites with the tools macOS ships: bash 3.2 and
# Apple's sed, awk, date, stat and lsof. No CI job does this; /release runs it
# before a tag (RELEASING.md). A suite that fails runs once more on its own: a
# few tests have to act within milliseconds, which a busy Mac can miss.
#
# Usage: scripts/macos-check.sh [suite.test.sh …]   default: every suite in
#        lib/tests/ and hooks/tests/
#   MYSPEC_MACOS_CHECK_JOBS   suites at a time, default half the CPU cores
# Exit: 0 all passed, 1 a suite failed or timed out (600 s) twice, 2 not macOS or no suite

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

shopt -s nullglob
suites=("$@")
[ $# -gt 0 ] || suites=(lib/tests/*.test.sh hooks/tests/*.test.sh)
if [ "${#suites[@]}" -eq 0 ]; then echo "macos-check: no suites found" >&2; exit 2; fi

cores=$(getconf _NPROCESSORS_ONLN)
jobs=${MYSPEC_MACOS_CHECK_JOBS:-$(( (cores + 1) / 2 ))}
logs=$(mktemp -d) || exit 2
trap 'rm -rf "$logs"' EXIT
started=$(date +%s)

run_one='
  log="$1/$(printf %s "$2" | tr / _)"
  perl -e "alarm shift; exec @ARGV" 600 /bin/bash "$2" > "$log.out" 2>&1 < /dev/null
  echo $? > "$log.rc"'
# *-perf suites bound a hook's own speed, so they run alone after the others.
printf '%s\n' "${suites[@]}" | grep -v -- '-perf\.test\.sh$' | xargs -P "$jobs" -n1 /bin/bash -c "$run_one" _ "$logs"
printf '%s\n' "${suites[@]}" | grep -- '-perf\.test\.sh$' | xargs -n1 /bin/bash -c "$run_one" _ "$logs"

failed=0
for s in "${suites[@]}"; do
  log="$logs/$(printf %s "$s" | tr / _)"
  rc=$(cat "$log.rc" 2>/dev/null || echo "none, it did not finish")
  [ "$rc" = 0 ] && continue
  /bin/bash -c "$run_one" _ "$logs" "$s"
  rc=$(cat "$log.rc")
  if [ "$rc" = 0 ]; then echo "RETRIED $s: failed beside the others, passed on its own"; continue; fi
  failed=$((failed + 1))
  if [ "$rc" = 142 ]; then rc="142, timed out after 600 s"; fi
  echo "FAIL $s (exit $rc)"
  { grep -E -A4 '^ *(FAIL|not ok|✗)' "$log.out" || tail -20 "$log.out"; } 2>/dev/null | head -40 | sed 's/^/    /'
done
echo "macos-check: $(( ${#suites[@]} - failed )) of ${#suites[@]} suites passed on macOS $(sw_vers -productVersion), bash $(/bin/bash -c 'echo $BASH_VERSION'), in $(( $(date +%s) - started ))s"
[ "$failed" -eq 0 ]
