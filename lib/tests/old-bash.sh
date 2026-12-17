#!/usr/bin/env bash
# lib/tests/old-bash.sh
# lint: sourced by test suites under set -uo pipefail; never run.
#
# Bash before 4.4 calls an empty "${a[@]}" unbound under set -u (#378), and
# macOS ships 3.2 as /bin/bash. A suite whose script runs through
# `#!/usr/bin/env bash` passes under a newer bash and still crashes there.
#
# old_bash_dirs <scratch dir> -> sets TEST_BASH_DIRS to the PATH prefixes to
# run each case under: "" (the bash on PATH), plus a directory holding a
# `bash` shim to the old bash when that bash is older than 4.4 and is not the
# one on PATH already. Put a prefix first on PATH and every `env bash` in the
# script under test, and in the scripts it runs, resolves to that bash.
#
# The old bash is $MYSPEC_OLD_BASH, else /bin/bash. Linux has no old
# /bin/bash, so there the list holds the default only, unless CI points
# MYSPEC_OLD_BASH at a bash it built. A MYSPEC_OLD_BASH that is not an old
# bash stops the suite: skipping the second pass would let it pass with the
# #378 fix reverted.
old_bash_dirs() {
  local path_ver old_ver old_bash="${MYSPEC_OLD_BASH:-/bin/bash}"
  TEST_BASH_DIRS=("")
  # shellcheck disable=SC2016 # the old bash expands it, not this shell
  if ! old_ver=$("$old_bash" -c '[ "${BASH_VERSINFO[0]}" -lt 4 ] || { [ "${BASH_VERSINFO[0]}" -eq 4 ] && [ "${BASH_VERSINFO[1]}" -lt 4 ]; } && printf %s "$BASH_VERSION"' 2>/dev/null) || [ -z "$old_ver" ]; then
    if [ -n "${MYSPEC_OLD_BASH:-}" ]; then
      echo "old-bash.sh: MYSPEC_OLD_BASH=$MYSPEC_OLD_BASH is not a bash older than 4.4" >&2
      exit 1
    fi
    return 0
  fi
  path_ver=$(bash -c 'printf %s "$BASH_VERSION"' 2>/dev/null) || path_ver=""
  [ "$path_ver" != "$old_ver" ] || return 0
  mkdir -p "$1/old-bash"
  ln -sf "$old_bash" "$1/old-bash/bash"
  TEST_BASH_DIRS+=("$1/old-bash")
}
