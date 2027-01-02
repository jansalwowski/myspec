#!/usr/bin/env bash
# run-suites.sh
# Run test suites side by side and report them: the one runner behind CI
# (.github/workflows/test.yml) and scripts/macos-check.sh. Each suite works in
# its own temp directory. *-perf suites bound a hook's own speed, so they run
# alone after the others.
#
# Usage: scripts/run-suites.sh [options] <suite.test.sh>...
#        scripts/run-suites.sh [options] --changed
#   --changed   instead of a list: the suites that the files changed since
#               origin/main can reach, committed or not (scripts/affected-suites.mjs),
#               with the environment macos-check.sh gives them
#   --jobs N    suites at a time (default: one per core)
#   --limit S   stop a suite after S seconds (default 600)
#   --retry     run a failed suite once more, on its own
#   --stamps T  remember each suite that passed, and skip it next time (below).
#               T names the caller's setup (PATH, TZ): only its own passes count
#   --fresh     with --stamps: run every suite, whatever passed before
#   --github    print every log in a ::group::, each failure as ::error, and on
#               a pull request leave out a suite whose inputs did not change
# Exit: 0 all passed, 1 a suite failed or timed out, 2 no suite or bad usage,
#       3 with --stamps: the checkout changed during the run, so its results
#       belong to no one state of the files, whatever passed or failed
#
# Stamps: an empty file per passed suite in <git common dir>/myspec-suite-passes/
# <key>/, so every worktree of the clone finds them. The key covers T, the files
# of HEAD (without quality/, which no suite reads: a release commits its eval
# results there) and the versions of the system, bash, git, node and jq. While a
# tracked or untracked file differs from HEAD, no stamp is read or written. A
# suite that fails loses its stamp.

set -uo pipefail

jobs=$(getconf _NPROCESSORS_ONLN) limit=600 retry="" stamping="" fresh="" github="" affected=""
while [ $# -gt 0 ]; do
  case "$1" in
    --jobs|--limit)
      case "${2:-}" in ''|0|*[!0-9]*) echo "run-suites: $1 needs a number above 0" >&2; exit 2 ;; esac
      if [ "$1" = --jobs ]; then jobs=$2; else limit=$2; fi
      shift ;;
    --retry) retry=1 ;;
    --changed) affected=1 ;;
    --stamps)
      case "${2:-}" in ''|-*|*[!a-z0-9-]*) echo "run-suites: --stamps needs a name (a-z, 0-9, -)" >&2; exit 2 ;; esac
      stamping=$2
      shift ;;
    --fresh) fresh=1 ;;
    --github) github=1 ;;
    -*) echo "run-suites: unknown option $1" >&2; exit 2 ;;
    *) break ;;
  esac
  shift
done
if [ -n "$affected" ]; then
  if [ $# -gt 0 ]; then echo "run-suites: --changed picks the suites, so name none" >&2; exit 2; fi
  here=$(cd "${BASH_SOURCE[0]%/*}" && pwd) && cd "$(git rev-parse --show-toplevel)" || exit 2
  export TZ=UTC
  unset CLAUDECODE CLAUDE_PROJECT_DIR CLAUDE_PLUGIN_ROOT MYSPEC_ISOLATION
  from=$(git merge-base origin/main HEAD) || { echo "run-suites: --changed needs origin/main" >&2; exit 2; }
  files=() suites=()
  while IFS= read -r f; do files+=("$f"); done < <(git diff --name-only --no-renames "$from"; git ls-files -o --exclude-standard)
  if [ "${#files[@]}" -gt 0 ]; then
    list=$(node "$here/affected-suites.mjs" "${files[@]}") || exit 2
    while IFS= read -r f; do
      case "$f" in
        '') ;;
        # As in macos-check.sh: macOS ships jq, and CI runs these.
        hooks/tests/no-jq*) if [ "$(uname -s)" = Darwin ]; then echo "run-suites: left to CI on a Mac: $f"; else suites+=("$f"); fi ;;
        *) suites+=("$f") ;;
      esac
    done <<< "$list"
  fi
  echo "run-suites: ${#files[@]} changed files reach ${#suites[@]} suites; CI runs them all"
  [ "${#suites[@]}" -gt 0 ] || exit 0
else
  if [ $# -eq 0 ]; then echo "run-suites: no suites given" >&2; exit 2; fi
  suites=("$@")
fi

# On a PR, a suite below runs only when the PR changes a path it reads. A push
# to main runs every suite. If the diff fails, all run.
#   eval-project-instructions: rebuilds every eval case's workspace to check
#   the generated case.yaml blocks. Its two helpers are read too.
gated='scripts/tests/eval-project-instructions.test.sh'
reads='^(evals|framework-files|scaffolding)/|^scripts/tests/eval-project-instructions|^lib/tests/(parts|fewer-starts)\.sh$'
if [ -n "$github" ] && [ "${GITHUB_EVENT_NAME:-}" = pull_request ] \
    && changed=$(git diff --name-only "origin/$GITHUB_BASE_REF...HEAD") \
    && ! grep -qE "$reads" <<< "$changed"; then
  kept=()
  for s in "${suites[@]}"; do
    if [ "$s" = "$gated" ]; then
      echo "::notice::skipped $s: the PR changes nothing the suite reads"
    else
      kept+=("$s")
    fi
  done
  suites=(${kept[@]+"${kept[@]}"})
fi

# The commit checked out, preceded by every file that differs from it.
tree_state='GIT_OPTIONAL_LOCKS=0 git status --porcelain --untracked-files=normal; git rev-parse HEAD'
stamps="" head="" state=""
if [ -n "$stamping" ]; then
  head=$(git rev-parse HEAD) || exit 2
  state=$(eval "$tree_state")
  if [ "$state" = "$head" ]; then
    base=$(cd "$(git rev-parse --git-common-dir)" && pwd) || exit 2
    base="$base/myspec-suite-passes"
    key=$({
      echo "$stamping"
      git ls-tree -r --full-tree HEAD | grep -v $'\tquality/'
      uname -sr; sw_vers; bash -c 'echo "$BASH_VERSION"'; git --version; node --version; jq --version
    } 2>&1 | git hash-object --stdin) || exit 2
    stamps="$base/$key"
    mkdir -p "$stamps" || exit 2
    touch "$stamps"
    find "$base" -mindepth 1 -maxdepth 1 -type d -mtime +30 -exec rm -rf {} +
  else
    echo "run-suites: files differ from HEAD, so earlier passes are not used and new ones not remembered"
  fi
fi

logs=$(mktemp -d) || exit 2
trap 'rm -rf "$logs"' EXIT
started=$(date +%s)

# $1 log directory, $2 time limit, $3 stamp directory or "", $4 HEAD, $5 suite.
# The alarm is perl's: macOS has no timeout(1). A suite outside the checkout
# gets no stamp, since the key does not cover it, and none gets one once the
# checkout has moved on from the state the run started with.
# shellcheck disable=SC2016 # the child expands them
run_one='
  name=${5//\//_} log="$1/${5//\//_}" stamp=""
  case "$5" in /*|*..*) ;; *) [ -z "$3" ] || stamp="$3/$name" ;; esac
  t0=$(date +%s)
  perl -e "alarm shift; exec @ARGV" "$2" bash "$5" > "$log.out" 2>&1 < /dev/null
  rc=$?
  echo "$rc" > "$log.rc"
  echo $(( $(date +%s) - t0 )) > "$log.secs"
  if [ -n "$stamp" ]; then
    if [ "$rc" != 0 ]; then rm -f "$stamp"
    elif [ "$('"$tree_state"')" = "$4" ]; then : > "$stamp"; fi
  fi'
run() { xargs -P "$1" -n1 bash -c "$run_one" _ "$logs" "$limit" "$stamps" "$head"; }

todo=() alone=() beside=() reused=0
for s in ${suites[@]+"${suites[@]}"}; do
  if [ -n "$stamps" ] && [ -z "$fresh" ] && [ -e "$stamps/${s//\//_}" ]; then
    reused=$((reused + 1))
    continue
  fi
  todo+=("$s")
  case "$s" in *-perf.test.sh) alone+=("$s") ;; *) beside+=("$s") ;; esac
done
[ "${#beside[@]}" -eq 0 ] || printf '%s\n' "${beside[@]}" | run "$jobs"
[ "${#alone[@]}" -eq 0 ] || printf '%s\n' "${alone[@]}" | run 1

failed=0
for s in ${todo[@]+"${todo[@]}"}; do
  log="$logs/${s//\//_}"
  rc=$(cat "$log.rc" 2>/dev/null)
  if [ "$rc" != 0 ] && [ -n "$retry" ]; then
    printf '%s\n' "$s" | run 1
    rc=$(cat "$log.rc" 2>/dev/null)
    [ "$rc" != 0 ] || echo "RETRIED $s: failed beside the others, passed on its own"
  fi
  case "$rc" in
    0) why="" ;;
    '') why="did not finish (no exit code recorded)" ;;
    142) why="timed out after $limit s" ;;
    *) why="failed" ;;
  esac
  [ -z "$why" ] || failed=$((failed + 1))
  if [ -n "$github" ]; then
    echo "::group::$s ($(cat "$log.secs" 2>/dev/null || echo ?)s)"
    cat "$log.out" 2>/dev/null
    if [ -z "$why" ]; then echo "PASS $s"; else echo "::error file=$s::$s $why"; fi
    echo "::endgroup::"
  elif [ -n "$why" ]; then
    echo "FAIL $s (exit ${rc:-none}): $why"
    { grep -E -A4 '^ *(FAIL|not ok|✗)' "$log.out" || tail -20 "$log.out"; } 2>/dev/null | head -40 | sed 's/^/    /'
  fi
done

if [ "${#todo[@]}" -gt 0 ]; then
  echo "slowest suites:"
  for s in "${todo[@]}"; do
    echo "$(cat "$logs/${s//\//_}.secs" 2>/dev/null || echo 0)s $s"
  done | sort -rn | head -10 | sed 's/^/  /'
fi
echo "run-suites: $(( ${#suites[@]} - failed )) of ${#suites[@]} suites passed ($reused reused from an earlier run), in $(( $(date +%s) - started ))s"
if [ -n "$stamping" ] && [ "$(eval "$tree_state")" != "$state" ]; then
  echo "run-suites: the checkout changed during the run (HEAD or a file), so this result counts for nothing: run it again"
  exit 3
fi
[ "$failed" -eq 0 ]
