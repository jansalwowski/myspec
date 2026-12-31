#!/usr/bin/env bash
# implement-state.sh
# The run-state directory feature-implement keeps per feature, which survives a
# restarted session and is never committed:
# <main checkout>/.claude/state/implement/<feature>/.
#
# Usage:
#   "${CLAUDE_PLUGIN_ROOT}"/lib/implement-state.sh init <feature>
#   "${CLAUDE_PLUGIN_ROOT}"/lib/implement-state.sh stamp <feature> <phase> <stage>
#   "${CLAUDE_PLUGIN_ROOT}"/lib/implement-state.sh phase-start <feature> <phase>
#   "${CLAUDE_PLUGIN_ROOT}"/lib/implement-state.sh timing <feature> <phase>
#   "${CLAUDE_PLUGIN_ROOT}"/lib/implement-state.sh probe-run <feature> <milestone>
#   "${CLAUDE_PLUGIN_ROOT}"/lib/implement-state.sh demo-pids <feature>
#   "${CLAUDE_PLUGIN_ROOT}"/lib/implement-state.sh task <feature> <plan-file> <task>
#   "${CLAUDE_PLUGIN_ROOT}"/lib/implement-state.sh put <feature> <name> <file>
#   "${CLAUDE_PLUGIN_ROOT}"/lib/implement-state.sh finding <feature> <phase> <stage>:<severity>...
#   "${CLAUDE_PLUGIN_ROOT}"/lib/implement-state.sh stages <feature>
#
# init       create the directory, make sure git ignores .claude/state/ (the
#            main checkout's info/exclude when nothing ignores it yet), and
#            print its absolute path
# stamp      append "<stage> <epoch seconds>" to phase-<phase>.times there
# phase-start  stamp `implement` and print HEAD's sha: the phase base (#488)
# timing     print the phase's durations from its stamps, as feature-implement's
#            progress note shows them: `41m (implement 17m · barrier 6m ·
#            review 9m · fixes 2 rounds 9m)`. A stage runs until the next
#            stamp; a stage with no stamp, or one still running, shows `?`, and
#            the total needs a `done` stamp. No fix stamp: no fixes part.
# probe-run  create the next free run-<R>/ in
#            <main checkout>/.myspec/probes/<feature>/milestone-<milestone>/,
#            which ignores itself, and print its absolute path. Not under
#            .claude/: Claude Code refuses writes there (#855)
# demo-pids  print every demo.pids file a SERVED demo left, one per line,
#            including those under the state directory's probes/ from before
#            #855
# task       write the task's `### Task N:` section of the plan to task-<N>.md
#            there (plan-checkbox.sh text) and print its absolute path, so
#            every dispatch passes a path instead of the pasted text (#476)
# put        copy <file> there as <name> and print its absolute path: for a
#            file the model wrote itself. Claude Code refuses its Write and
#            Edit in the main checkout while the session is in a worktree it
#            entered (#908). A name this script writes itself is refused
# finding    append "<phase> <stage> <severity> <epoch seconds>" to stages.log
#            there, one line per pair: which evaluator stage raised a finding
#            first (#591). Stages and severities are the fixed lists below; one
#            bad pair rejects the whole call, so nothing is half-logged. A
#            check lens (#675) logs as lens-<name>, lowercase letters, digits
#            and dashes
# stages     print stages.log as a table: findings per stage and severity
#
# One command per step, so a session asks for one permission instead of a
# chain of mkdir, git and redirects, and a write under .claude/ (which Claude
# Code guards) goes through the script. <main checkout> is session_home's
# answer (lib/session-event.sh), so every checkout of a repository, linked
# worktrees included, shares one state directory (#441). A command that writes
# there, run in a linked worktree, also links the worktree's own
# .claude/state/implement/<feature> to it (link_state). A repository with no
# main checkout keeps it in its git common dir, myspec-state/implement/. State
# an older version left in any checkout moves there on first use.
#
# Exit 1 on a bad argument or outside a git checkout; nothing is created then.

set -euo pipefail

# shellcheck source=lib/session-event.sh
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/session-event.sh"

die() { echo "implement-state: $*" >&2; exit 1; }
usage() { die "usage: implement-state.sh init <feature> | stamp <feature> <phase> <stage> | phase-start <feature> <phase> | timing <feature> <phase> | probe-run <feature> <milestone> | demo-pids <feature> | task <feature> <plan-file> <task> | put <feature> <name> <file> | finding <feature> <phase> <stage>:<severity>... | stages <feature>"; }

# Evaluator stages in pipeline order, and what a finding can be logged as:
# rejected and unjudged are check claims the re-judge turned down or never
# answered.
STAGES="verify check phase-review re-review holistic implement-review code-review"
SEVERITIES="critical important minor rejected unjudged"

# A name becomes one path segment: no slash, no leading dot, nothing odd.
segment() { [[ "$2" =~ ^[A-Za-z0-9][A-Za-z0-9._-]*$ ]] || die "invalid $1: '$2'"; }

[ $# -ge 2 ] || usage
CMD="$1" FEATURE="$2"
segment feature "$FEATURE"
TOP=$(git rev-parse --show-toplevel 2>/dev/null) || die "not inside a git checkout"
HOME_DIR=$(session_home "$TOP") || die "cannot resolve the main checkout of $TOP"
SESSIONS=$(session_dir "$HOME_DIR")
STATE="${SESSIONS%/sessions}/implement/$FEATURE"
# Probe artifacts stay out of .claude/: Claude Code refuses a Write, mkdir, cp
# or redirect there as a sensitive path, and a headless run cannot approve it
# (#855). Without a main checkout they go next to the state, in the common dir.
case "$STATE" in
  "$HOME_DIR/.claude/state/"*) PROBES="$HOME_DIR/.myspec/probes/$FEATURE" ;;
  *) PROBES="${SESSIONS%/sessions}/probes/$FEATURE" ;;
esac

# Before #441 each checkout kept its own state. Move the first one found in any
# checkout of the repository (the run may have stopped in another worktree)
# into $STATE, unless $STATE already holds something.
migrate() {
  local wt old
  while IFS= read -r wt; do
    old="$wt/.claude/state/implement/$FEATURE"
    # A link is one link_state made, never state of its own.
    if [ -L "$old" ] || [ ! -d "$old" ] || [ "$old" -ef "$STATE" ]; then continue; fi
    if [ -e "$STATE" ] && ! rmdir "$STATE" 2>/dev/null; then
      echo "implement-state: $old also holds state for $FEATURE; using $STATE" >&2
    else
      mkdir -p "$(dirname "$STATE")"
      mv "$old" "$STATE"
      echo "implement-state: moved $old to $STATE" >&2
    fi
  done < <(git -C "$TOP" worktree list --porcelain 2>/dev/null | sed -n 's/^worktree //p')
}

# ignore_state <checkout> <path in it>: when git does not ignore the path yet,
# add .claude/state/ to the info/exclude every checkout shares, once. That is
# not always enough: a .gitignore that re-includes .claude/ beats it, and a
# tracked .claude symlink puts the path elsewhere.
ignore_state() {
  local exclude
  if git -C "$1" check-ignore -q "$2" 2>/dev/null; then return 0; fi
  exclude=$(git -C "$1" rev-parse --path-format=absolute --git-path info/exclude)
  if grep -qxF '.claude/state/' "$exclude" 2>/dev/null; then return 0; fi
  mkdir -p "$(dirname "$exclude")"
  printf '%s\n' '.claude/state/' >> "$exclude"
}

# In a linked worktree, link its own .claude/state/implement/<feature> to
# $STATE. A subagent handed the absolute path often reads it relative to the
# worktree it works in, where the file would not exist. `git worktree remove`
# deletes the link, not its target. A real directory there (migrate left it:
# it holds other state) stays. The link is a convenience: failing to make it
# never fails the command.
link_state() {
  local link="$TOP/.claude/state/implement/$FEATURE"
  if [ "$link" -ef "$STATE" ]; then return 0; fi
  if [ -e "$link" ] && [ ! -L "$link" ]; then return 0; fi
  ignore_state "$TOP" "$link" || return 0
  # Never a link git would list: `git add -A` would commit its absolute path.
  git -C "$TOP" check-ignore -q "$link" 2>/dev/null || return 0
  mkdir -p "$(dirname "$link")" 2>/dev/null || return 0
  # -n: a link another run has just made is replaced or refused, never
  # followed, which would put this link inside $STATE. nativestrict: Git Bash
  # and Cygwin fail instead of copying the directory, which would go stale.
  MSYS=winsymlinks:nativestrict CYGWIN=winsymlinks:nativestrict \
    ln -sfn "$STATE" "$link" 2>/dev/null || return 0
}

ensure() {
  migrate
  mkdir -p "$STATE"
  # Only a checkout's .claude/state/ needs ignoring; the common dir is git's own.
  case "$STATE" in
    "$HOME_DIR/.claude/state/"*) ;;
    *) return 0 ;;
  esac
  ignore_state "$HOME_DIR" "$STATE"
  link_state
}

case "$CMD" in
  init)
    [ $# -eq 2 ] || usage
    ensure
    printf '%s\n' "$STATE"
    ;;
  stamp)
    [ $# -eq 4 ] || usage
    segment phase "$3"
    segment stage "$4"
    ensure
    printf '%s %s\n' "$4" "$(date -u +%s)" >> "$STATE/phase-$3.times"
    ;;
  phase-start)
    [ $# -eq 3 ] || usage
    segment phase "$3"
    sha=$(git -C "$TOP" rev-parse --verify -q HEAD) || die "HEAD is not a commit"
    ensure
    printf '%s %s\n' implement "$(date -u +%s)" >> "$STATE/phase-$3.times"
    printf '%s\n' "$sha"
    ;;
  timing)
    [ $# -eq 3 ] || usage
    segment phase "$3"
    times="$STATE/phase-$3.times"
    [ -s "$times" ] || die "no stamps for phase $3 in $times"
    awk '
      function m(sec) { return int((sec + 30) / 60) "m" }
      function show(k) { return ((k in unknown) || !(k in dur)) ? "?" : m(dur[k]) }
      NF == 2 && $2 ~ /^[0-9]+$/ { n++; st[n] = $1; t[n] = $2 }
      END {
        for (i = 1; i <= n; i++) {
          k = st[i]
          if (k == "done") { end = t[i]; continue }
          if (k ~ /^fix-/) { if (!(k in round)) { round[k] = 1; rounds++ } k = "fix" }
          if (i < n) dur[k] += t[i + 1] - t[i]; else unknown[k] = 1
        }
        total = (end != "" ? m(end - t[1]) : "?")
        line = total " (implement " show("implement") " · barrier " show("barrier") " · review " show("review")
        if (rounds) line = line " · fixes " rounds " round" (rounds > 1 ? "s" : "") " " show("fix")
        print line ")"
      }
    ' "$times"
    ;;
  probe-run)
    [ $# -eq 3 ] || usage
    segment milestone "$3"
    ensure
    probes="$PROBES/milestone-$3"
    r=1
    while [ -e "$probes/run-$r" ]; do r=$((r + 1)); done
    mkdir -p "$probes/run-$r"
    # A checkout's .myspec/probes/ ignores itself, as .myspec/brainstorm/ does.
    case "$PROBES" in
      "$HOME_DIR/.myspec/probes/"*)
        [ -e "$HOME_DIR/.myspec/probes/.gitignore" ] || printf '*\n' > "$HOME_DIR/.myspec/probes/.gitignore" ;;
    esac
    printf '%s\n' "$probes/run-$r"
    ;;
  demo-pids)
    [ $# -eq 2 ] || usage
    # The second glob is where a session before #855 left its demo running.
    for f in "$PROBES"/milestone-*/run-*/demo.pids "$STATE"/probes/milestone-*/run-*/demo.pids; do
      if [ -f "$f" ]; then printf '%s\n' "$f"; fi
    done
    ;;
  task)
    [ $# -eq 4 ] || usage
    # plan-checkbox.sh parses and checks <task>; N comes from the heading it prints.
    text=$("$(dirname "${BASH_SOURCE[0]}")/plan-checkbox.sh" "$3" "$4" text) || exit 1
    id=$(printf '%s\n' "$text" | sed -nE '1s/^###[[:space:]]+(Task[[:space:]]+|T)([0-9]+).*/\2/p')
    [ -n "$id" ] || die "no task number in the heading of '$4'"
    ensure
    out="$STATE/task-$id.md"
    printf '%s\n' "$text" > "$out.tmp"
    mv "$out.tmp" "$out"
    printf '%s\n' "$out"
    ;;
  put)
    [ $# -eq 4 ] || usage
    segment name "$3"
    case "$3" in
      task-*.md | phase-*.times | stages.log) die "'$3' is a name this script writes itself" ;;
    esac
    [ -f "$4" ] || die "no such file: '$4'"
    ensure
    out="$STATE/$3"
    [ ! -d "$out" ] || die "$out is a directory"
    cp "$4" "$out.tmp"
    mv "$out.tmp" "$out"
    printf '%s\n' "$out"
    ;;
  finding)
    [ $# -ge 4 ] || usage
    segment phase "$3"
    phase="$3"
    shift 3
    lines="" now=$(date -u +%s)
    for pair in "$@"; do
      stage="${pair%%:*}" sev="${pair#*:}"
      case " $STAGES " in
        *" $stage "*) ;;
        *) [[ "$stage" =~ ^lens-[a-z0-9][a-z0-9-]*$ ]] || die "unknown stage in '$pair' (one of: $STAGES, or lens-<name>)" ;;
      esac
      case " $SEVERITIES " in *" $sev "*) ;; *) die "unknown severity in '$pair' (one of: $SEVERITIES)" ;; esac
      lines="$lines$phase $stage $sev $now"$'\n'
    done
    ensure
    printf '%s' "$lines" >> "$STATE/stages.log"
    ;;
  stages)
    [ $# -eq 2 ] || usage
    log="$STATE/stages.log"
    [ -s "$log" ] || die "no findings logged in $log"
    awk -v stages="$STAGES" -v sevs="$SEVERITIES" '
      { n[$2 " " $3]++; seen[$2] = 1 }
      $2 ~ /^lens-/ && !($2 in lens) { lens[$2] = 1; lenses[++nl] = $2 }
      END {
        ns = split(stages, st, " "); nv = split(sevs, sv, " ")
        # Lens stages run inside the check stage, so they print after it.
        # A lens name can be longer than any fixed stage: widen the column.
        k = 0; w = 16
        for (i = 1; i <= ns; i++) {
          order[++k] = st[i]
          if (st[i] == "check") for (l = 1; l <= nl; l++) order[++k] = lenses[l]
        }
        for (l = 1; l <= nl; l++) if (length(lenses[l]) > w) w = length(lenses[l])
        line = sprintf("%-" w "s", "stage"); for (j = 1; j <= nv; j++) line = line " " sv[j]
        print line
        for (i = 1; i <= k; i++) {
          if (!(order[i] in seen)) continue
          line = sprintf("%-" w "s", order[i])
          for (j = 1; j <= nv; j++) line = line sprintf(" %" length(sv[j]) "d", n[order[i] " " sv[j]])
          print line
        }
      }
    ' "$log"
    ;;
  *) usage ;;
esac
