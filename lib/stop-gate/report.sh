#!/usr/bin/env bash
# stop-gate/report.sh
# lint: sourced under set -euo pipefail
# Sourced by hooks/verify-before-stop.sh, after lib/hook-core.sh; never run.
# What the stop gate prints: the memory and setup conformance blocks (R9),
# and the decision after the checks, a block or an approve with or without a
# systemMessage. Requirements: docs/stop-gate.md in the plugin repository.
# The block messages open with the fragments lib/friction-scan/scan.mjs
# matches on ("Memory conformance check failed", "Setup conformance check
# failed", "Verification did not pass"); keep them.
# shellcheck disable=SC2034 # GATE_DECIDED is read by finish_run (arm.sh)

# conformance_gates <repo root> -> blocks (decision_block exits) on memory or
# setup conformance errors under uncommitted changes.
# Memory: the index tables are generated and the ID allocator refuses on
# drift, so drift a session leaves behind (an unregenerated index, a memory
# without hook:, a duplicate ID) should surface here, in the session that
# caused it. Gated on uncommitted changes under the memory tree: pre-existing
# drift the agent never touched is bootstrap's to report. Only errors block
# (the doctor exits 1 on errors alone): a duplicate ID that lives only on
# stale branches is a warning, since no change in this session can fix it
# (#124).
# Setup: only the wiring and schema groups. A hook that is registered but
# missing, not executable, or fails bash -n is silently inert, and an
# unparseable .myspec.json or verification.json degrades this very gate: all
# of them are damage the session just did and can undo now. Framework drift
# is excluded (its usual cause is a pending /myspec:update), and so is the
# features group, which reads a file outside the trigger below. Gated on
# uncommitted changes to the harness config, as the memory check is.
# tree_changed <repo root> <path>... -> 0 when git reports uncommitted changes
# under the paths, or cannot say in a work tree. `git status` that fails (a
# corrupt index: exit 128, nothing on stdout) printed what a clean tree
# prints, so reading its output alone skipped the doctor and approved. A
# trigger that cannot be read runs its doctor, as an unusable `paths` runs
# its check (fail closed), and TREE_NOTE then says so in the block. Outside
# a work tree (a project without git) there is no trigger to read and the
# gates stay off, as before.
# $(...) and -n, not `| grep -q .`: grep exits on the first line, a status
# longer than a pipe buffer then kills git with SIGPIPE, and under pipefail
# the `if` read false and skipped the gate.
TREE_NOTE=""
tree_changed() {
  local root="$1" out
  shift
  TREE_NOTE=""
  if out=$(git -C "$root" status --porcelain -- "$@" 2>/dev/null); then
    [ -n "$out" ]
    return
  fi
  checkout_facts "$root" || return 1
  TREE_NOTE=" git status failed in this checkout, so the check ran without knowing what changed; run git status to see why."
  return 0
}

# conformance_changes <repo root> <memory dir or ""> -> sets MEMORY_CHANGED and
# SETUP_CHANGED to 1 or 0: tree_changed for the memory dir and for the harness
# config, from one `git status`. "" stands for a question left open, for
# tree_changed to ask on its own: git failed, or the memory dir may overlap
# the harness config or hold pathspec syntax. Without rename detection each
# line names one path; a git before 2.18 does not know status.renames, and its
# rename line leaves both open.
conformance_changes() {
  local out line
  MEMORY_CHANGED="" SETUP_CHANGED=""
  case "$2" in
    ''|*[!A-Za-z0-9._/-]*|.|./*|*/./*|*/.|*..*|/*|*//*|.claude|.claude/*) return 0 ;;
  esac
  out=$(git -C "$1" -c status.renames=false status --porcelain -- "$2" .claude .myspec.json 2>/dev/null) || return 0
  MEMORY_CHANGED=0 SETUP_CHANGED=0
  while IFS= read -r line; do
    [ -n "$line" ] || continue
    case "$line" in *' -> '*) MEMORY_CHANGED="" SETUP_CHANGED=""; return 0 ;; esac
    line=${line:3}
    case "${line#\"}" in
      .claude|.claude/*|.myspec.json) SETUP_CHANGED=1 ;;
      *) MEMORY_CHANGED=1 ;;
    esac
    [ "$MEMORY_CHANGED$SETUP_CHANGED" != 11 ] || break
  done <<< "$out"
}

conformance_gates() {
  # Both doctors are the plugin's (HOOK_LIB, the directory hook-core.sh was
  # found in), run against the checkout.
  local root="$1" doctor="$HOOK_LIB/memory-doctor.mjs" setup="$HOOK_LIB/setup-doctor.mjs" ai out
  local MEMORY_CHANGED="" SETUP_CHANGED=""
  [ -f "$root/.myspec.json" ] && command -v node >/dev/null 2>&1 || return 0
  if [ -f "$doctor" ]; then
    # aiDir is required since 2.0; .ai is the documented default when absent,
    # the same resolution memory-files.mjs uses.
    ai=$(ai_dir "$root")
    conformance_changes "$root" "${ai:+$ai/memory}"
    if [ -n "$ai" ] && { [ "$MEMORY_CHANGED" = 1 ] \
        || { [ -z "$MEMORY_CHANGED" ] && tree_changed "$root" "$ai/memory"; }; }; then
      if ! out=$(cd "$root" && node "$doctor" --quiet 2>&1); then
        decision_block 'Memory conformance check failed for changes under %s/memory.%s Fix these before stopping (node "%s/memory-index.mjs" regenerates the tables; the doctor names the rest):\n\n%s' "$ai" "$TREE_NOTE" "$HOOK_LIB" "$(printf '%s' "$out" | tail -30)"
      fi
    fi
  fi
  if [ -f "$setup" ] && { [ "$SETUP_CHANGED" = 1 ] \
      || { [ -z "$SETUP_CHANGED" ] && tree_changed "$root" .claude .myspec.json; }; }; then
    if ! out=$(cd "$root" && node "$setup" --quiet wiring schema 2>&1); then
      decision_block 'Setup conformance check failed for changes under .claude/ or .myspec.json.%s Each of these makes a hook or a gate silently stop working, so fix them before stopping:\n\n%s' "$TREE_NOTE" "$(printf '%s' "$out" | tail -30)"
    fi
  fi
}

# report_decision -> prints the decision and exits 0. Reads the run.sh
# arrays, the attribute.sh notes (KNOWN_NOTES among them, R15), SCOPE_NOTES and DEPS_NOTES (provision.sh). Sets GATE_DECIDED=1 just
# before the decision goes out: finish_run records `verified` only then, so a
# hook that dies on the way (set -e) leaves its checkouts armed.
report_decision() {
  local scope="" names="" timed unver unrun ran details="" notes entry headline message
  # One line per note, deduplicated (a note from the reader repeats per root).
  if [ "${#SCOPE_NOTES[@]}" -gt 0 ]; then
    scope="Scope: $(printf '%s\n' "${SCOPE_NOTES[@]}" | LC_ALL=C awk '!seen[$0]++ { printf "%s%s", (n++ ? " " : ""), $0 }')"
  fi

  if [ ${#FAILED_CHECKS[@]} -gt 0 ] || [ ${#TIMED_OUT_CHECKS[@]} -gt 0 ] || [ ${#UNVERIFIABLE_CHECKS[@]} -gt 0 ] \
      || [ ${#NOT_RUN_CHECKS[@]} -gt 0 ]; then
    # The headline separates the outcomes: "failed" is a result, "timed out"
    # and "not run" are the absence of one.
    if [ ${#FAILED_CHECKS[@]} -gt 0 ]; then
      names=$(printf '%s, ' "${FAILED_CHECKS[@]}"); names="failed: ${names%, }"
    fi
    if [ ${#TIMED_OUT_CHECKS[@]} -gt 0 ]; then
      # Each entry carries its own cap: a check the budget cut short already
      # names the seconds it got, the rest ran to the per-check cap.
      timed=""
      for entry in "${TIMED_OUT_CHECKS[@]}"; do
        case "$entry" in
          *"(at the gate budget, "*) timed+="$entry, " ;;
          *) timed+="$entry (after ${CHECK_CAP_SECONDS}s), " ;;
        esac
      done
      timed="timed out, result unknown: ${timed%, }"
      names="${names:+$names; }$timed"
    fi
    if [ ${#UNVERIFIABLE_CHECKS[@]} -gt 0 ]; then
      unver=$(printf '%s, ' "${UNVERIFIABLE_CHECKS[@]}"); unver="not run, unverifiable here: ${unver%, }"
      names="${names:+$names; }$unver"
    fi
    # A check the budget left unrun is not a pass (R13): name what ran and
    # what did not.
    if [ ${#NOT_RUN_CHECKS[@]} -gt 0 ]; then
      unrun=$(printf '%s, ' "${NOT_RUN_CHECKS[@]}"); unrun=${unrun%, }
      names="${names:+$names; }not run, gate budget of ${GATE_BUDGET_SECONDS}s spent: $unrun"
      ran="No check ran."
      if [ ${#RAN_CHECKS[@]} -gt 0 ]; then
        ran=$(printf '%s, ' "${RAN_CHECKS[@]}"); ran="Checks that ran: ${ran%, }."
      fi
      FAILED_OUTPUT+=("[gate budget] The stop gate's time budget, ${GATE_BUDGET_SECONDS}s for every check in every checkout, ran out before these checks started: $unrun. $ran A check that did not run is not a pass, and this is not a test failure. Run the checks that did not run directly and report their results; if the checks together take this long, reduce their runtime (paths, diffCommand). Do not raise the budget.")
    fi
    # Real newline-delimited separators: a multi-char IFS join uses only its
    # first character (4eb8ccb).
    for entry in "${FAILED_OUTPUT[@]}"; do
      details+="${entry}"$'\n---\n'
    done
    details=${details%$'\n---\n'}
    # A dependency directory with nothing installed comes first: it is the
    # likeliest reason for the failures under it (#239).
    notes=""
    for entry in ${DEPS_NOTES[@]+"${DEPS_NOTES[@]}"}; do
      notes+="${entry}"$'\n\n'
    done
    notes+="${scope:+$scope$'\n\n'}"
    for entry in ${WARN_NOTES[@]+"${WARN_NOTES[@]}"}; do
      notes+="${entry}"$'\n\n'
    done
    for entry in ${KNOWN_NOTES[@]+"${KNOWN_NOTES[@]}"}; do
      notes+="${entry}"$'\n\n'
    done
    if [ "$BLOCKING_FAILURE" -eq 0 ]; then
      # Non-blocking: no decision block, so the stop proceeds; systemMessage
      # surfaces the failure to the user. When the budget only left checks
      # unrun, nothing failed, and the headline says so.
      headline="Verification failing"
      if [ ${#FAILED_CHECKS[@]} -eq 0 ] && [ ${#TIMED_OUT_CHECKS[@]} -eq 0 ] && [ ${#UNVERIFIABLE_CHECKS[@]} -eq 0 ]; then
        headline="Verification incomplete"
      fi
      printf -v message "%s (%s).\n\n%s%s" "$headline" "$names" "$notes" "$details"
      message=$(json_str "$message")
      GATE_DECIDED=1
      echo "{\"decision\": \"approve\", \"systemMessage\": $message}"
      exit 0
    fi
    if [ "${#BLOCK_NOTES[@]}" -gt 0 ]; then
      for entry in "${BLOCK_NOTES[@]}"; do
        notes+="${entry}"$'\n\n'
      done
      notes+="Fix what your changes broke. Do not edit files changed outside this session to make a check pass: another session sharing this checkout may be working on them. If a failure comes from those changes, say so and stop. A Bash side effect may not be recorded as this session's write (a file git ignores, or one written while another session's Bash call ran), so if you made one of those changes, it is yours."$'\n\n'
    fi
    GATE_DECIDED=1
    decision_block "Verification did not pass (%s). Fix the failures your changes caused before completing; for a timeout or a check not run, get the real result first.\n\n%s%s" "$names" "$notes" "$details"
  fi

  if [ -n "$scope" ]; then
    headline="Verification passed."
    # A checkout left unrun (UNRUN_ROOTS) is not a pass, whatever ran elsewhere.
    [ -z "${UNRUN_ROOTS[0]:-}" ] || headline="Verification incomplete."
    [ "$CHECKS_RAN" -gt 0 ] || headline="Verification ran no check."
    message=$(json_str "$headline $scope")
    GATE_DECIDED=1
    echo "{\"decision\": \"approve\", \"systemMessage\": $message}"
    exit 0
  fi
  GATE_DECIDED=1
  echo '{"decision": "approve"}'
  exit 0
}
