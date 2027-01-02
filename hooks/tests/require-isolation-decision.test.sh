#!/usr/bin/env bash
# Regression fixture for require-isolation-decision.sh.
#
# The distinction under test: EXEMPT_PREFIXES suppress the isolation *prompt*,
# they do not exempt a path from an answer already given. Before that split,
# a worktree-mode session could edit the main checkout's doc tree unchallenged
# — which is the majority of the files a docs-PR session touches. The second
# property is the MAIN_CHECKOUT_ONLY carve-out: session state and the session
# archive have exactly one correct location, whatever the session answered.
# The third is SCRATCH_PREFIXES: plugin scratch (.myspec/brainstorm/, the visual
# companion's screens) is never gated, on any branch, after any answer (#360).
#
# Runs against a synthetic checkout in a temp dir; never touches a real repo.
# Usage: require-isolation-decision.test.sh [path-to-hook]

set -uo pipefail
# hooks/tests/no-jq.test.sh runs this suite again with jq hidden from the hook.
# shellcheck source=lib/tests/hide-jq.sh
. "$(cd "$(dirname "${BASH_SOURCE[0]}")/../../lib/tests" && pwd)/hide-jq.sh"
# shellcheck source=lib/tests/fewer-starts.sh
. "$(cd "$(dirname "${BASH_SOURCE[0]}")/../../lib/tests" && pwd)/fewer-starts.sh"
grep() { tgrep "$@"; }
hide_jq_from_hooks

HOOK="${1:-$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/../require-isolation-decision.sh}"
# The hooks find their lib through CLAUDE_PLUGIN_ROOT, as the harness exports it.
export CLAUDE_PLUGIN_ROOT="${CLAUDE_PLUGIN_ROOT:-$(cd "$(dirname "$HOOK")/.." && pwd)}"

if [ ! -x "$HOOK" ]; then
  echo "FATAL: hook not executable: $HOOK" >&2
  exit 1
fi

# `pwd -P` matters: on macOS mktemp hands back /var/..., git reports
# /private/var/..., and the hook's prefix strip would then treat every path as
# living outside the repo and approve it.
ROOT=$(cd "$(mktemp -d)" && pwd -P)
REPO="$ROOT/checkout"
STATE="$REPO/.claude/state/sessions"
mkdir -p "$STATE"
git init -q -b main "$REPO"
# A feature branch: on the default branch or a detached HEAD the doc paths are
# asked too (#348, its own section below), and the cases above it test the
# exemption itself.
git -C "$REPO" symbolic-ref HEAD refs/heads/feat/x
printf '{"aiDir":".ai","frameworkVersion":"2.0.0"}\n' > "$REPO/.myspec.json"
trap 'rm -rf "$ROOT"' EXIT

mark() {  # mark <session-id> <mode> <age-seconds>: an isolation event that old
  printf 'isolation\t%d\tmode=%s\tpath=\tnote=\t.\n' \
    "$(( $(date +%s) - $3 ))" "$2" >> "$STATE/$1.tsv"
}

PASS=0
FAIL=0

run_hook() {  # run_hook <cwd> <session-id> <file-path> → stdout
  # A fork, not a new bash (fewer-starts.sh): the cases that call "$HOOK"
  # directly below start it as the harness does.
  local file_js cwd_js sid_js
  json_enc file_js "$3"; json_enc cwd_js "$1"; json_enc sid_js "$2"
  printf '{"tool_input":{"file_path":%s},"cwd":%s,"session_id":%s}' "$file_js" "$cwd_js" "$sid_js" | in_fork "$HOOK"
}

check() {  # check <want> <desc> <session-id> <file-path>
  local want="$1" desc="$2" sid="$3" file="$4" got out rc
  out=$(run_hook "$REPO" "$sid" "$file")
  rc=$?

  # An allow is exit 0 with EMPTY stdout. Anything printed on allow is a
  # defect: {"decision": "approve"} is the deprecated PreToolUse spelling of
  # "allow", which skips the user's permission prompt (issue #158).
  if grep -q '"deny"' <<< "$out"; then got=block
  elif [ "$rc" -eq 0 ] && [ -z "$out" ]; then got=allow
  else got="noisy"; fi

  if [ "$got" = "$want" ]; then
    PASS=$((PASS + 1))
  else
    FAIL=$((FAIL + 1))
    printf 'FAIL  want=%-5s got=%-5s  %s (%s)\n      rc=%s stdout: %s\n' \
      "$want" "$got" "$desc" "$file" "$rc" "$out" >&2
  fi
}

# --- worktree mode: main-checkout edits are blocked, docs included -----------
mark wt-sess worktree 60
check block "worktree mode, source file"   wt-sess "$REPO/components/Foo.vue"
check block "worktree mode, aiDir doc"     wt-sess "$REPO/.ai/features/x/spec.md"
check block "worktree mode, .claude rule"  wt-sess "$REPO/.claude/rules/paths.md"
check block "worktree mode, CLAUDE.md"     wt-sess "$REPO/CLAUDE.md"
check allow "worktree mode, outside repo"  wt-sess "/tmp/scratch/notes.md"

# --- a file inside a LINKED WORKTREE is never a main-checkout edit ----------
git -C "$REPO" commit -q --allow-empty -m init
git -C "$REPO" worktree add -q "$REPO/.claude/worktrees/wt-a" -b wt-a
mkdir -p "$REPO/.claude/worktrees/wt-a/components"
mark wt-sess worktree 60
check allow "worktree file, source"        wt-sess "$REPO/.claude/worktrees/wt-a/components/Foo.vue"
check allow "worktree file, doc"           wt-sess "$REPO/.claude/worktrees/wt-a/.ai/features/x/spec.md"
check allow "worktree file, workflow"      wt-sess "$REPO/.claude/worktrees/wt-a/.github/workflows/ci.yml"
check block "main checkout still blocked"  wt-sess "$REPO/components/Foo.vue"

# --- develop mode: everything in the main checkout is fine ------------------
mark dev-sess develop 60
check allow "develop mode, source file"    dev-sess "$REPO/components/Foo.vue"
check allow "develop mode, aiDir doc"      dev-sess "$REPO/.ai/features/x/spec.md"

# --- MYSPEC_ISOLATION=develop: a headless run's answer at launch (#778) ------
check block "no decision, no env"                    env-sess "$REPO/components/Foo.vue"
MYSPEC_ISOLATION=develop  check allow "no decision, env develop"  env-sess "$REPO/components/Foo.vue"
MYSPEC_ISOLATION=worktree check block "no decision, env worktree" env-sess "$REPO/components/Foo.vue"
MYSPEC_ISOLATION=1        check block "no decision, env 1"        env-sess "$REPO/components/Foo.vue"
mark env-wt worktree 60
MYSPEC_ISOLATION=develop  check block "recorded worktree wins over env develop" env-wt "$REPO/components/Foo.vue"

# --- an old decision of the same session still holds (#416) -----------------
# A session resumed under the same id the next day keeps its answer: there is
# no other session's answer to leak (#146), so age alone ends nothing.
mark old-sess develop 28801
check allow "develop decision past 8 h"    old-sess "$REPO/server/api/foo.js"
mark old-sess2 develop $(( 4 * 86400 ))
check allow "develop decision 4 days old"  old-sess2 "$REPO/server/api/foo.js"
mkdir -p "$ROOT/wt-old"
printf 'isolation\t%d\tmode=worktree\tpath=%s\tnote=\t.\n' \
  "$(( $(date +%s) - 86400 ))" "$ROOT/wt-old" >> "$STATE/old-wt.tsv"
OUT=$(run_hook "$REPO" old-wt "$REPO/server/api/foo.js")
case "$OUT" in
  *"chose WORKTREE isolation"*) PASS=$((PASS + 1)) ;;
  *) FAIL=$((FAIL + 1)); printf 'FAIL  a day-old worktree decision whose worktree exists still holds: %s\n' "$OUT" >&2 ;;
esac

# --- a decision whose worktree is gone keeps worktree mode (#622) -----------
# feature-complete removes the worktree after its merge. The session chose
# worktree mode, not that one tree: the main checkout stays blocked, docs
# included, and the block routes the edit to a new worktree instead of
# asking the question again. The pinned paths stay writable.
printf 'isolation\t%d\tmode=worktree\tpath=%s\tnote=\t.\n' \
  "$(( $(date +%s) - 60 ))" "$ROOT/wt-removed" >> "$STATE/gone-sess.tsv"
check block "worktree removed, source"          gone-sess "$REPO/server/api/foo.js"
check block "worktree removed, aiDir doc"       gone-sess "$REPO/.ai/features/x/spec.md"
check block "worktree removed, memory"          gone-sess "$REPO/.ai/memory/semantic/S001-x.md"
check allow "worktree removed, session archive" gone-sess "$REPO/.ai/memory/sessions/archive/2026-12-01-x.md"
check allow "worktree removed, session state"   gone-sess "$REPO/.claude/state/sessions/gone-sess.md"
check allow "worktree removed, new worktree"    gone-sess "$REPO/.claude/worktrees/wt-a/components/Foo.vue"
OUT=$(run_hook "$REPO" gone-sess "$REPO/server/api/foo.js" | jq -r '.hookSpecificOutput.permissionDecisionReason')
for needle in "chose WORKTREE isolation" "$ROOT/wt-removed" "no longer exists" "git worktree add" \
    "\"$CLAUDE_PLUGIN_ROOT/lib/set-isolation.sh\" gone-sess worktree --worktree-path"; do
  if grep -qF -- "$needle" <<< "$OUT"; then PASS=$((PASS + 1)); else FAIL=$((FAIL + 1)); echo "FAIL  gone-worktree block does not mention: $needle" >&2; fi
done
for needle in "AskUserQuestion" "no work-isolation decision recorded" "Ask again"; do
  if grep -qF -- "$needle" <<< "$OUT"; then FAIL=$((FAIL + 1)); echo "FAIL  gone-worktree block asks again: $needle" >&2; else PASS=$((PASS + 1)); fi
done
if grep -qF -- "set-isolation.sh\" --reset gone-sess" <<< "$OUT"; then PASS=$((PASS + 1)); else FAIL=$((FAIL + 1)); echo "FAIL  gone-worktree block names no way out of worktree mode" >&2; fi
# A live recorded worktree is named, and no new path is offered: set-isolation
# would refuse to repoint it.
mkdir -p "$ROOT/wt-live"
printf 'isolation\t%d\tmode=worktree\tpath=%s\tnote=\t.\n' \
  "$(( $(date +%s) - 60 ))" "$ROOT/wt-live" >> "$STATE/live-sess.tsv"
OUT=$(run_hook "$REPO" live-sess "$REPO/server/api/foo.js" | jq -r '.hookSpecificOutput.permissionDecisionReason')
if grep -qF -- "The session's worktree: $ROOT/wt-live" <<< "$OUT"; then PASS=$((PASS + 1)); else FAIL=$((FAIL + 1)); echo "FAIL  live-worktree block does not name it" >&2; fi
if grep -qF -- "--worktree-path" <<< "$OUT"; then FAIL=$((FAIL + 1)); echo "FAIL  live-worktree block offers a repoint set-isolation refuses" >&2; else PASS=$((PASS + 1)); fi

# --- no decision: exempt paths never prompt, source paths do ----------------
rm -f "$STATE/"*.tsv
check allow "no decision, aiDir doc"       new-sess "$REPO/.ai/features/x/spec.md"
check allow "no decision, .claude file"    new-sess "$REPO/.claude/settings.json"
check allow "no decision, docs/ file"      new-sess "$REPO/docs/guide.md"
check allow "no decision, CLAUDE.md"       new-sess "$REPO/CLAUDE.md"
check block "no decision, source file"     new-sess "$REPO/components/Foo.vue"
check block "no decision, config file"     new-sess "$REPO/vite.config.js"

# The ask names the session id, the worktree root, and the detected base branch
# (a remote without origin/HEAD, so the documented fallback). The recorder is named by its
# path under the plugin's lib/: the model runs the line through Bash, where
# CLAUDE_PLUGIN_ROOT is not set, so a variable or a project path would fail.
git -C "$REPO" remote add origin "$ROOT/origin.git"
OUT=$(run_hook "$REPO" new-sess "$REPO/components/Foo.vue" | jq -r '.hookSpecificOutput.permissionDecisionReason')
for needle in "\"$CLAUDE_PLUGIN_ROOT/lib/set-isolation.sh\" new-sess develop" "\"$CLAUDE_PLUGIN_ROOT/lib/set-isolation.sh\" --show" "\"$CLAUDE_PLUGIN_ROOT/lib/set-isolation.sh\" --reset new-sess" "\"$CLAUDE_PLUGIN_ROOT/lib/promote-to-worktree.sh\" --branch" '.claude/worktrees/' '.ai/work-isolation.md'; do
  if grep -qF -- "$needle" <<< "$OUT"; then PASS=$((PASS + 1)); else FAIL=$((FAIL + 1)); echo "FAIL  ask does not mention: $needle" >&2; fi
done
if grep -qF -- '.claude/lib/' <<< "$OUT"; then FAIL=$((FAIL + 1)); echo "FAIL  the ask names a project-local lib copy" >&2; else PASS=$((PASS + 1)); fi
# The always-loaded rule is only the contract since #226; the heuristic and the
# procedure live in the aiDir reference file, so no block may send the model
# back to the rule for them.
if grep -qF '.claude/rules/work-isolation.md' <<< "$OUT"; then FAIL=$((FAIL + 1)); echo "FAIL  ask cites the rule, not the procedure file" >&2; else PASS=$((PASS + 1)); fi
mark wt-sess worktree 60
OUT=$(run_hook "$REPO" wt-sess "$REPO/components/Foo.vue")
if grep -qF 'origin/main' <<< "$OUT"; then PASS=$((PASS + 1)); else FAIL=$((FAIL + 1)); echo "FAIL  worktree block does not name the base branch fallback" >&2; fi
if grep -qF 'Full procedure: .ai/work-isolation.md' <<< "$OUT"; then PASS=$((PASS + 1)); else FAIL=$((FAIL + 1)); echo "FAIL  worktree block does not cite the procedure file" >&2; fi
git -C "$REPO" remote remove origin

# --- per-checkout state and the session archive are pinned to the main checkout
mark wt-sess worktree 60
mark dev-sess develop 60
check allow "worktree mode, live session log"   wt-sess "$REPO/.claude/state/sessions/abc123.md"
check allow "worktree mode, session-state file" wt-sess "$REPO/.claude/state/sessions/abc123.jsonl"
check allow "worktree mode, archived session"   wt-sess "$REPO/.ai/memory/sessions/archive/2026-08-31-x.md"
check allow "develop mode, live session log"    dev-sess "$REPO/.claude/state/sessions/abc123.md"

# The carve-out is narrow — every other memory path is a committed doc and
# still obeys a worktree answer.
check block "worktree mode, memory entry"        wt-sess "$REPO/.ai/memory/semantic/S090-thing.md"
check block "worktree mode, memory index"        wt-sess "$REPO/.ai/memory/index.md"
check block "worktree mode, sessions lookalike"  wt-sess "$REPO/.ai/memory/sessions-notes.md"
check block "worktree mode, other .claude file"  wt-sess "$REPO/.claude/rules/paths.md"

# --- plugin scratch (#360): companion screens are never gated ----------------
check allow "worktree mode, companion screen"    wt-sess "$REPO/.myspec/brainstorm/s1/content/screen.html"
check allow "no decision, companion screen"      scr-sess "$REPO/.myspec/brainstorm/s1/content/screen.html"
check block "no decision, source file"           scr-sess "$REPO/src/foo.ts"
check block "no decision, .myspec lookalike"     scr-sess "$REPO/.myspec-notes/x.html"
check block "no decision, other .myspec path"     scr-sess "$REPO/.myspec/notes.md"

# --- gitignored files (#563): never on a branch, so never gated --------------
# A worktree cannot stand in for the main checkout's local config (.env).
printf '.env*\ndist/\n' > "$REPO/.gitignore"
mkdir -p "$REPO/cfg" && : > "$REPO/cfg/forced.env"
git -C "$REPO" add -f cfg/forced.env
check allow "worktree mode, gitignored .env"       wt-sess  "$REPO/.env"
check allow "worktree mode, new gitignored file"   wt-sess  "$REPO/dist/out/app.js"
check allow "no decision, gitignored .env.local"   scr-sess "$REPO/.env.local"
check block "worktree mode, tracked file an ignore rule matches" wt-sess "$REPO/cfg/forced.env"
check block "worktree mode, .gitignore itself"     wt-sess  "$REPO/.gitignore"
check block "worktree mode, .. out of an ignored dir" wt-sess "$REPO/dist/../src/foo.ts"
# Probe artifacts (#855): implement-state.sh probe-run writes this .gitignore.
mkdir -p "$REPO/.myspec/probes" && printf '*\n' > "$REPO/.myspec/probes/.gitignore"
check allow "worktree mode, a probe artifact"      wt-sess  "$REPO/.myspec/probes/f/milestone-1/run-1/p1-phone.png"
check allow "no decision, a probe artifact"        scr-sess "$REPO/.myspec/probes/f/milestone-1/run-1/demo.pids"
rm -rf "$REPO/.myspec/probes"
# The worktree root is often gitignored: a write to a worktree not created
# yet is still blocked with the create-it-first message.
printf '.claude/worktrees/\n' >> "$REPO/.gitignore"
check block "worktree mode, missing worktree under an ignored root" wt-sess "$REPO/.claude/worktrees/typo/src/a.ts"
# A link writes through to its target, which may be tracked.
mkdir -p "$REPO/config" && : > "$REPO/config/app.env" && git -C "$REPO" add config/app.env
ln -s config/app.env "$REPO/.env"
check block "worktree mode, ignored symlink to a tracked file" wt-sess "$REPO/.env"
rm "$REPO/.env" && ln "$REPO/config/app.env" "$REPO/.env"
check block "worktree mode, ignored hard link to a tracked file" wt-sess "$REPO/.env"
rm -f "$REPO/.env"
git -C "$REPO" rm -q --cached config/app.env
rm -rf "$REPO/config"
git -C "$REPO" rm -q --cached cfg/forced.env
rm -rf "$REPO/.gitignore" "$REPO/cfg"

# --- a configured aiDir moves the exemption with it ---------------------------
rm -f "$STATE/"*.tsv
printf '{"aiDir":"docs/ai","frameworkVersion":"2.0.0"}\n' > "$REPO/.myspec.json"
check allow "no decision, configured aiDir doc"  new-sess "$REPO/docs/ai/features/x/spec.md"
check block "no decision, the old .ai path is source now" new-sess "$REPO/.ai/thing.js"

# --- output contract: silence on allow, deny on block -------------------------
rm -f "$STATE/"*.tsv
# Since 3.0 the deny is the hookSpecificOutput form alone: the top-level
# decision/reason pair is the deprecated PreToolUse spelling, dropped with
# the host floor (#266).
OUT=$(run_hook "$REPO" new-sess "$REPO/components/Foo.vue")
if jq -e '.hookSpecificOutput.permissionDecision == "deny" and (.hookSpecificOutput.permissionDecisionReason | length > 0) and (has("decision") or has("reason") | not)' >/dev/null <<< "$OUT"; then
  PASS=$((PASS + 1))
else
  FAIL=$((FAIL + 1)); echo "FAIL  a block must carry permissionDecision deny with its reason, and no legacy decision/reason pair" >&2
fi
mark dev-sess develop 60
OUT=$(run_hook "$REPO" dev-sess "$REPO/components/Foo.vue")
if [ -z "$OUT" ]; then
  PASS=$((PASS + 1))
else
  FAIL=$((FAIL + 1)); echo "FAIL  an allowed edit must print nothing (approve would skip the permission prompt)" >&2
fi

# --- not a myspec project: the hook stays out of the way ----------------------
OTHER="$ROOT/other"
git init -q -b main "$OTHER"
OUT=$(printf '{"tool_input":{"file_path":%s},"cwd":%s,"session_id":"x"}' \
     "$(printf '%s' "$OTHER/src/a.ts" | jq -Rs .)" "$(printf '%s' "$OTHER" | jq -Rs .)" | "$HOOK")
RC=$?
if [ "$RC" -eq 0 ] && [ -z "$OUT" ]; then
  PASS=$((PASS + 1))
else
  FAIL=$((FAIL + 1)); echo "FAIL  a repo without .myspec.json must pass silently (rc=$RC, stdout: $OUT)" >&2
fi

# --- cwd and agent identity ---------------------------------------------------
# check_as <want> <desc> <cwd> <session-id> <file> [extra input fields as JSON]
check_as() {
  local want="$1" desc="$2" cwd="$3" sid="$4" file="$5" extra='{}' got out rc
  [ "$#" -lt 6 ] || extra="$6"
  out=$(jq -cn --arg f "$file" --arg c "$cwd" --arg s "$sid" --argjson x "$extra" \
    '{tool_input: {file_path: $f}, cwd: $c, session_id: $s} + $x' | "$HOOK")
  rc=$?
  if grep -q '"deny"' <<< "$out"; then got=block
  elif [ "$rc" -eq 0 ] && [ -z "$out" ]; then got=allow
  else got="noisy"; fi
  if [ "$got" = "$want" ]; then
    PASS=$((PASS + 1))
  else
    FAIL=$((FAIL + 1))
    printf 'FAIL  want=%-5s got=%-5s  %s (%s)\n      rc=%s stdout: %s\n' \
      "$want" "$got" "$desc" "$file" "$rc" "$out" >&2
  fi
}

printf '{"aiDir":".ai","frameworkVersion":"2.0.0"}\n' > "$REPO/.myspec.json"
cp "$REPO/.myspec.json" "$REPO/.claude/worktrees/wt-a/.myspec.json"
WTA="$REPO/.claude/worktrees/wt-a"

# Issue #224: a cwd inside a linked worktree says nothing about the edited
# file. A main-checkout path is still judged against the session's answer.
rm -f "$STATE/"*.tsv
mark wt-sess worktree 60
check_as block "cwd in worktree, worktree mode, main-checkout file" "$WTA" wt-sess "$REPO/components/Foo.vue"
check_as block "cwd in worktree, worktree mode, main-checkout doc"  "$WTA" wt-sess "$REPO/.ai/features/x/spec.md"
check_as allow "cwd in worktree, worktree mode, worktree file"      "$WTA" wt-sess "$WTA/components/Foo.vue"
check_as allow "cwd in worktree, relative path stays in the worktree" "$WTA" wt-sess "components/Foo.vue"
check_as allow "cwd in worktree, main-checkout session log"         "$WTA" wt-sess "$REPO/.claude/state/sessions/abc.md"
mark dev-sess develop 60
check_as allow "cwd in worktree, develop mode, main-checkout file"  "$WTA" dev-sess "$REPO/components/Foo.vue"
rm -f "$STATE/"*.tsv
check_as block "cwd in worktree, no decision, main-checkout source" "$WTA" new-sess "$REPO/components/Foo.vue"

# Issue #146: no session is handed another session's decision. A subagent
# shares its parent's session id (#225), so it reads the parent's decision
# from the same file; one with another id has no decision either.
rm -f "$STATE/"*.tsv
mark other-sess worktree 60
check_as allow "top-level, another session chose worktree, doc edit" "$REPO" fresh-sess "$REPO/.ai/features/x/spec.md"
check_as block "top-level, another session chose worktree, source asks"  "$REPO" fresh-sess "$REPO/components/Foo.vue"
if grep -qF 'no work-isolation decision' <<<"$(jq -cn --arg f "$REPO/components/Foo.vue" --arg c "$REPO" '{tool_input: {file_path: $f}, cwd: $c, session_id: "fresh-sess"}' | "$HOOK")"; then
  PASS=$((PASS + 1))
else
  FAIL=$((FAIL + 1)); echo "FAIL  a top-level session without a decision must get the ask, not an inherited block" >&2
fi
check_as block "subagent sharing the parent id follows worktree"  "$REPO" other-sess "$REPO/.ai/features/x/spec.md" '{"agent_id":"a1","agent_type":"general-purpose"}'
check_as allow "subagent with another id inherits nothing (doc)" "$REPO" child-sess "$REPO/.ai/features/x/spec.md" '{"agent_id":"a1","agent_type":"general-purpose"}'
if grep -qF 'no work-isolation decision' <<<"$(jq -cn --arg f "$REPO/components/Foo.vue" --arg c "$REPO" '{tool_input: {file_path: $f}, cwd: $c, session_id: "child-sess", agent_id: "a1"}' | "$HOOK")"; then
  PASS=$((PASS + 1))
else
  FAIL=$((FAIL + 1)); echo "FAIL  a subagent with another session id must not inherit the newest decision (step 7)" >&2
fi
rm -f "$STATE/"*.tsv
mark other-sess develop 60
check_as block "top-level, another session chose develop, source asks" "$REPO" fresh-sess "$REPO/components/Foo.vue"
check_as block "subagent with another id does not inherit develop" "$REPO" child-sess "$REPO/components/Foo.vue" '{"agent_type":"myspec:probe-executor"}'
check_as allow "subagent sharing the parent id uses it"     "$REPO" other-sess "$REPO/components/Foo.vue" '{"agent_id":"a1"}'
check_as block "empty agent_id is not a subagent"           "$REPO" fresh-sess "$REPO/components/Foo.vue" '{"agent_id":""}'

# A file_path spelled through a symlink (a linked home directory, macOS /tmp)
# is the same file. Git reports the physical toplevel, so the hook used to
# miss the repo prefix and approve the edit as outside the repo.
LINKED="$ROOT/linked-checkout"
ln -s "$REPO" "$LINKED"
rm -f "$STATE/"*.tsv
check_as block "symlinked path, no decision, source asks"       "$LINKED" link-sess "$LINKED/components/Foo.vue"
check_as block "symlinked path, cwd physical, no decision"      "$REPO"   link-sess "$LINKED/components/Foo.vue"
mark link-sess worktree 60
check_as block "symlinked path, worktree mode, main-checkout file" "$LINKED" link-sess "$LINKED/components/Foo.vue"
check_as allow "symlinked path, worktree mode, worktree file"   "$LINKED" link-sess "$LINKED/.claude/worktrees/wt-a/components/Foo.vue"
rm -f "$STATE/"*.tsv
mark link-sess develop 60
check_as allow "symlinked path, develop mode"                  "$LINKED" link-sess "$LINKED/components/Foo.vue"
check_as allow "symlinked path outside the repo"               "$LINKED" link-sess "$ROOT/elsewhere/a.ts"

# An ancestor directory that cannot be entered (mode 0644): physical_path
# fails, and under set -e the hook exited 1, which lets the edit through.
mkdir -p "$REPO/locked/sub"
chmod 0644 "$REPO/locked"
rm -f "$STATE/"*.tsv
check_as block "unenterable ancestor, no decision, source asks" "$REPO" lock-sess "$REPO/locked/sub/x.ts"
chmod 0755 "$REPO/locked"

# The 2.x isolation marker (.claude/state/isolation/<sid>.json, written by
# the 2.x set-isolation.sh) is not read since 3.0 (#266: no import shim):
# a session that spans the upgrade is asked again, and the marker is left
# where it is for the user to delete.
rm -f "$STATE/"*.tsv
mkdir -p "$REPO/.claude/state/isolation"
printf '{"mode":"develop","decided_at":%d,"note":"","worktree_path":""}\n' "$(date +%s)" > "$REPO/.claude/state/isolation/old-sess.json"
check_as block "2.x isolation marker, develop: not read, the hook asks" "$REPO" old-sess "$REPO/components/Foo.vue"
if grep -qF 'no work-isolation decision' <<<"$(jq -cn --arg f "$REPO/components/Foo.vue" --arg c "$REPO" '{tool_input: {file_path: $f}, cwd: $c, session_id: "old-sess"}' | "$HOOK")"; then
  PASS=$((PASS + 1))
else
  FAIL=$((FAIL + 1)); echo "FAIL  a 2.x marker blocks with the ask, not with an imported decision" >&2
fi
if [ -f "$REPO/.claude/state/isolation/old-sess.json" ] && [ ! -e "$REPO/.claude/state/isolation/old-sess.json.imported" ]; then
  PASS=$((PASS + 1))
else
  FAIL=$((FAIL + 1)); echo "FAIL  the 2.x marker is left in place, not renamed .imported" >&2
fi

# The real writer: set-isolation.sh records, --reset re-asks.
SET_ISO="$(cd "$(dirname "$HOOK")" && pwd)/../lib/set-isolation.sh"
rm -f "$STATE/"*.tsv
(cd "$REPO" && bash "$SET_ISO" real-sess worktree >/dev/null)
check_as block "set-isolation worktree: main-checkout source blocked" "$REPO" real-sess "$REPO/components/Foo.vue"
check_as block "set-isolation worktree, from a subagent of the session" "$WTA" real-sess "$REPO/components/Foo.vue" '{"agent_id":"a9"}'
(cd "$REPO" && bash "$SET_ISO" --reset real-sess >/dev/null)
if grep -qF 'no work-isolation decision' <<<"$(jq -cn --arg f "$REPO/components/Foo.vue" --arg c "$REPO" '{tool_input: {file_path: $f}, cwd: $c, session_id: "real-sess"}' | "$HOOK")"; then
  PASS=$((PASS + 1))
else
  FAIL=$((FAIL + 1)); echo "FAIL  after --reset the next source edit asks again" >&2
fi

# --- an empty worktreeRoot never opens the gate (#275 review) ------------------
# The value only names where worktrees go; the schema default stands in.
cp "$REPO/.myspec.json" "$ROOT/myspec.saved"
printf '{"aiDir":".ai","frameworkVersion":"3.0.0","isolation":{"worktreeRoot":""}}\n' > "$REPO/.myspec.json"
rm -f "$STATE/"*.tsv
check block "worktreeRoot \"\", no decision, source file" empty-root "$REPO/components/Foo.vue"
if grep -qF '.claude/worktrees/' <<<"$(run_hook "$REPO" empty-root "$REPO/components/Foo.vue" | jq -r '.hookSpecificOutput.permissionDecisionReason')"; then
  PASS=$((PASS + 1))
else
  FAIL=$((FAIL + 1)); echo "FAIL  with worktreeRoot \"\" the ask names the default root" >&2
fi
cp "$ROOT/myspec.saved" "$REPO/.myspec.json"

# --- isolation.gateDocs (#329): opt-in, the doc paths are asked too -----------
cp "$REPO/.myspec.json" "$ROOT/myspec.saved"
rm -f "$STATE/"*.tsv
# false, spelled out, is the default: the doc paths stay exempt.
printf '{"aiDir":".ai","frameworkVersion":"3.0.0","isolation":{"gateDocs":false}}\n' > "$REPO/.myspec.json"
check allow "gateDocs false, aiDir doc"      gd-off "$REPO/.ai/features/x/spec.md"
check allow "gateDocs false, .claude file"   gd-off "$REPO/.claude/settings.json"
check allow "gateDocs false, docs/ file"     gd-off "$REPO/docs/guide.md"
check allow "gateDocs false, AGENTS.md"      gd-off "$REPO/AGENTS.md"
check block "gateDocs false, source file"    gd-off "$REPO/components/Foo.vue"
# A value of the wrong type is not true: the reader drops it, the default stands.
printf '{"aiDir":".ai","frameworkVersion":"3.0.0","isolation":{"gateDocs":"yes"}}\n' > "$REPO/.myspec.json"
check allow "gateDocs \"yes\", aiDir doc"   gd-off "$REPO/.ai/features/x/spec.md"

printf '{"aiDir":".ai","frameworkVersion":"3.0.0","isolation":{"gateDocs":true}}\n' > "$REPO/.myspec.json"
check block "gateDocs true, aiDir doc"       gd-on "$REPO/.ai/features/x/spec.md"
check block "gateDocs true, .claude file"    gd-on "$REPO/.claude/settings.json"
check block "gateDocs true, docs/ file"      gd-on "$REPO/docs/guide.md"
check block "gateDocs true, CLAUDE.md"       gd-on "$REPO/CLAUDE.md"
check block "gateDocs true, AGENTS.md"       gd-on "$REPO/AGENTS.md"
check block "gateDocs true, .mcp.json"       gd-on "$REPO/.mcp.json"
# The pinned paths keep their exemption.
check allow "gateDocs true, live session log" gd-on "$REPO/.claude/state/sessions/abc123.md"
check allow "gateDocs true, archived session" gd-on "$REPO/.ai/memory/sessions/archive/2026-08-31-x.md"
check allow "gateDocs true, companion screen" gd-on "$REPO/.myspec/brainstorm/s1/content/screen.html"
# Done when: the first aiDir edit in the main checkout is blocked with the ask,
# and passes once a decision is recorded.
if grep -qF 'no work-isolation decision recorded' <<<"$(run_hook "$REPO" gd-done "$REPO/.ai/features/x/spec.md" | jq -r '.hookSpecificOutput.permissionDecisionReason')"; then
  PASS=$((PASS + 1))
else
  FAIL=$((FAIL + 1)); echo "FAIL  gateDocs true: the first aiDir edit is not blocked with the ask" >&2
fi
mark gd-done develop 60
check allow "gateDocs true, develop recorded, aiDir doc" gd-done "$REPO/.ai/features/x/spec.md"
cp "$ROOT/myspec.saved" "$REPO/.myspec.json"

# --- a protected HEAD (#348): the doc paths are asked with no setting ----------
cp "$REPO/.myspec.json" "$ROOT/myspec.saved"
printf '{"aiDir":".ai","frameworkVersion":"3.0.0"}\n' > "$REPO/.myspec.json"
rm -f "$STATE/"*.tsv
git -C "$REPO" symbolic-ref HEAD refs/heads/main
check block "on main, no decision, aiDir doc"      pb-main "$REPO/.ai/ideas/new.md"
check block "on main, no decision, docs/ file"     pb-main "$REPO/docs/guide.md"
check block "on main, no decision, AGENTS.md"      pb-main "$REPO/AGENTS.md"
check allow "on main, live session log"            pb-main "$REPO/.claude/state/sessions/abc123.md"
check allow "on main, archived session"            pb-main "$REPO/.ai/memory/sessions/archive/2026-08-31-x.md"
check allow "on main, companion screen"            pb-main "$REPO/.myspec/brainstorm/s1/content/screen.html"
# A `..` segment is never scratch or pinned: below the nearest existing
# directory the path stays unresolved, so a prefix test would let it out.
check block "on main, .. out of a missing .myspec"  pb-main "$REPO/.myspec/../src/foo.ts"
check block "on main, .. out of the screen dir"     pb-main "$REPO/.myspec/brainstorm/x/../../../src/foo.ts"
check block "on main, .. out of .claude/state"      pb-main "$REPO/.claude/state/nope/../../../src/foo.ts"
check block "on main, no decision, source file"    pb-main "$REPO/src/foo.ts"
if grep -qF 'edits files on branch main' <<<"$(run_hook "$REPO" pb-main "$REPO/.ai/ideas/new.md" | jq -r '.hookSpecificOutput.permissionDecisionReason')"; then
  PASS=$((PASS + 1))
else
  FAIL=$((FAIL + 1)); echo "FAIL  the protected-branch ask names the branch" >&2
fi
mark pb-main develop 60
check allow "on main, develop recorded, aiDir doc" pb-main "$REPO/.ai/ideas/new.md"
git -C "$REPO" symbolic-ref HEAD refs/heads/master
check block "on master, no remote HEAD, aiDir doc" pb-master "$REPO/.ai/ideas/new.md"
# origin/HEAD names the default branch when there is one; main is then just a branch.
git -C "$REPO" remote add origin "$ROOT/origin.git"
git -C "$REPO" symbolic-ref refs/remotes/origin/HEAD refs/remotes/origin/develop
git -C "$REPO" symbolic-ref HEAD refs/heads/develop
check block "on origin/HEAD's branch, aiDir doc"   pb-dev "$REPO/.ai/ideas/new.md"
git -C "$REPO" symbolic-ref HEAD refs/heads/main
check allow "on main, origin/HEAD is develop"      pb-dev "$REPO/.ai/ideas/new.md"
git -C "$REPO" symbolic-ref --delete refs/remotes/origin/HEAD
git -C "$REPO" remote remove origin
# The reported case: a detached HEAD at the integration branch.
# A commit of its own, with an identity: CI's git has none configured.
git -C "$REPO" -c user.name=t -c user.email=t@t commit -q --allow-empty -m detach
git -C "$REPO" update-ref --no-deref HEAD "$(git -C "$REPO" rev-parse HEAD)"
if git -C "$REPO" symbolic-ref -q HEAD >/dev/null; then
  FAIL=$((FAIL + 1)); echo "FAIL  fixture: HEAD did not detach" >&2
fi
check block "detached HEAD, aiDir doc"             pb-det "$REPO/.ai/features/index.yaml"
if grep -qF 'a detached HEAD' <<<"$(run_hook "$REPO" pb-det "$REPO/.ai/features/index.yaml" | jq -r '.hookSpecificOutput.permissionDecisionReason')"; then
  PASS=$((PASS + 1))
else
  FAIL=$((FAIL + 1)); echo "FAIL  the detached-HEAD ask says so" >&2
fi
# isolation.protectedBranches: globs, extending the default.
git -C "$REPO" symbolic-ref HEAD refs/heads/release/1.2
check allow "release branch, unconfigured, aiDir doc" pb-rel "$REPO/.ai/ideas/new.md"
printf '{"aiDir":".ai","frameworkVersion":"3.0.0","isolation":{"protectedBranches":["develop","release/*"]}}\n' > "$REPO/.myspec.json"
check block "release/* configured, aiDir doc"     pb-rel "$REPO/.ai/ideas/new.md"
git -C "$REPO" symbolic-ref HEAD refs/heads/feat/x
check allow "feature branch, configured list, aiDir doc" pb-rel "$REPO/.ai/ideas/new.md"
printf '{"aiDir":".ai","frameworkVersion":"3.0.0","isolation":{"protectedBranches":"develop"}}\n' > "$REPO/.myspec.json"
git -C "$REPO" symbolic-ref HEAD refs/heads/develop
check allow "protectedBranches not a list: dropped, aiDir doc" pb-rel "$REPO/.ai/ideas/new.md"
git -C "$REPO" symbolic-ref HEAD refs/heads/feat/x
cp "$ROOT/myspec.saved" "$REPO/.myspec.json"

# --- the decision is read before the settings ---------------------------------
# The hook runs on every Write and Edit. A develop session, a file in a linked
# worktree and a file outside the repo are approved whatever the settings
# say, so they must not pay for the settings reader (two thirds of the hook's
# time). Observed through a bash on PATH that logs what it is started with:
# read_setting starts the reader as `bash <lib>/myspec-config.sh`, or as
# `node <lib>/myspec-config.mjs` without jq (a node shim beside the bash one).
SHIM="$ROOT/shim"
BASH_LOG="$ROOT/bash.log"
mkdir -p "$SHIM"
printf '#!/bin/sh\nprintf "%%s\\n" "$*" >> "%s"\nexec "%s" "$@"\n' "$BASH_LOG" "$(command -v bash)" > "$SHIM/bash"
chmod +x "$SHIM/bash"
if command -v node >/dev/null 2>&1; then
  printf '#!/bin/sh\nprintf "%%s\\n" "$*" >> "%s"\nexec "%s" "$@"\n' "$BASH_LOG" "$(command -v node)" > "$SHIM/node"
  chmod +x "$SHIM/node"
fi
setting_reads() {  # setting_reads <session-id> <file-path> -> how often the hook started the settings reader
  : > "$BASH_LOG"
  PATH="$SHIM:$PATH" run_hook "$REPO" "$1" "$2" >/dev/null 2>&1
  grep -cE 'myspec-config\.(sh|mjs)' "$BASH_LOG"
}
expect_reads() {  # expect_reads <none|some> <desc> <session-id> <file-path>
  local n
  n=$(setting_reads "$3" "$4")
  if { [ "$1" = none ] && [ "$n" -eq 0 ]; } || { [ "$1" = some ] && [ "$n" -gt 0 ]; }; then
    PASS=$((PASS + 1))
  else
    FAIL=$((FAIL + 1)); echo "FAIL  $2: want $1 settings reads, got $n" >&2
  fi
}
rm -f "$STATE/"*.tsv
mark fast-dev develop 60
mark fast-wt worktree 60
# The control: the log sees the reader when the hook does need a setting.
expect_reads some "no decision, source file (the ask names worktreeRoot)" fast-none "$REPO/components/Foo.vue"
expect_reads some "worktree mode, main-checkout source (the block names worktreeRoot)" fast-wt "$REPO/components/Foo.vue"
expect_reads none "develop mode, source file"          fast-dev "$REPO/components/Foo.vue"
expect_reads none "develop mode, aiDir doc"            fast-dev "$REPO/.ai/features/x/spec.md"
expect_reads none "worktree mode, file in the linked worktree" fast-wt "$REPO/.claude/worktrees/wt-a/components/Foo.vue"
expect_reads none "no decision, file outside the repo" fast-none "/tmp/scratch/notes.md"
# No setting the develop exit skips can turn its allow into a block: every
# isolation setting at its strictest, on the default branch.
cp "$REPO/.myspec.json" "$ROOT/myspec.saved"
printf '{"aiDir":"docs/ai","frameworkVersion":"3.0.0","isolation":{"gateDocs":true,"protectedBranches":["*"],"worktreeRoot":"wt"}}\n' > "$REPO/.myspec.json"
git -C "$REPO" symbolic-ref HEAD refs/heads/main
check allow "develop, strictest settings, source file" fast-dev "$REPO/components/Foo.vue"
check allow "develop, strictest settings, aiDir doc"   fast-dev "$REPO/docs/ai/features/x/spec.md"
check allow "develop, strictest settings, old aiDir"   fast-dev "$REPO/.ai/features/x/spec.md"
check allow "develop, strictest settings, CLAUDE.md"   fast-dev "$REPO/CLAUDE.md"
check block "worktree, strictest settings, aiDir doc"  fast-wt "$REPO/docs/ai/features/x/spec.md"
check allow "worktree, strictest settings, session archive under the configured aiDir" fast-wt "$REPO/docs/ai/memory/sessions/archive/x.md"
check block "no decision, strictest settings, aiDir doc" fast-none "$REPO/docs/ai/features/x/spec.md"
# A settings file the reader rejects changes nothing for a develop session,
# and the others are still asked or blocked.
printf '{not json\n' > "$REPO/.myspec.json"
check allow "develop, unreadable settings, source file"  fast-dev "$REPO/components/Foo.vue"
check block "worktree, unreadable settings, source file" fast-wt "$REPO/components/Foo.vue"
check block "no decision, unreadable settings, source file" fast-none "$REPO/components/Foo.vue"
# The worktree block still names the configured root and the default branch,
# which are now read after the decision.
printf '{"aiDir":".ai","frameworkVersion":"3.0.0","isolation":{"worktreeRoot":"wt/"}}\n' > "$REPO/.myspec.json"
git -C "$REPO" remote add origin "$ROOT/origin.git"
git -C "$REPO" symbolic-ref refs/remotes/origin/HEAD refs/remotes/origin/develop
R=$(run_hook "$REPO" fast-wt "$REPO/components/Foo.vue" | jq -r '.hookSpecificOutput.permissionDecisionReason')
if grep -qF '/wt/<slug>" origin/develop' <<< "$R" && grep -qF 'Full procedure: .ai/work-isolation.md' <<< "$R"; then
  PASS=$((PASS + 1))
else
  FAIL=$((FAIL + 1)); echo "FAIL  the worktree block names the configured root, the default branch and the procedure (got: ${R:0:300})" >&2
fi
git -C "$REPO" symbolic-ref --delete refs/remotes/origin/HEAD
git -C "$REPO" remote remove origin
git -C "$REPO" symbolic-ref HEAD refs/heads/feat/x
cp "$ROOT/myspec.saved" "$REPO/.myspec.json"

# --- no `origin` remote (#847): no pull request is possible, so none is named --
# The base ref in the worktree commands must exist too: origin/main does not.
reason() {  # reason <session-id> → the deny text for a source edit
  run_hook "$REPO" "$1" "$REPO/components/Foo.vue" | jq -r '.hookSpecificOutput.permissionDecisionReason'
}
says() {  # says <yes|no> <desc> <text> <fixed string>
  local got=no
  if grep -qF -- "$4" <<< "$3"; then got=yes; fi
  if [ "$got" = "$1" ]; then
    PASS=$((PASS + 1))
  else
    FAIL=$((FAIL + 1)); echo "FAIL  $2: wanted $1 for '$4'" >&2
  fi
}
rm -f "$STATE/"*.tsv
mark pr-wt worktree 60
git -C "$REPO" update-ref -d refs/heads/main  # left by a section above
R=$(reason pr-none)
says no  "no remote, the Worktree option promises no PR"  "$R" 'PR opened when done'
says no  "no remote, the ask names no promotion"          "$R" 'promote-to-worktree.sh'
says yes "no remote, the ask says that no PR is possible" "$R" 'remote, so none can be opened'
R=$(reason pr-wt)
says no  "no remote, the worktree commands name no origin ref" "$R" 'origin/'
says yes "no remote, the worktree starts from HEAD"            "$R" '/<slug>" HEAD'
# The worktree starts from the default branch, not from the feature branch that
# is checked out (feat/x here): its commits do not belong to the new work.
for B in master main; do
  git -C "$REPO" update-ref "refs/heads/$B" \
    "$(git -C "$REPO" -c user.name=t -c user.email=t@example.com commit-tree -m base "$(git -C "$REPO" mktree < /dev/null)")"
  says yes "no remote, the worktree starts from the local $B" "$(reason pr-wt)" "/<slug>\" $B"
done
git -C "$REPO" update-ref -d refs/heads/main
git -C "$REPO" update-ref -d refs/heads/master
# A remote with another name takes no PR (#872): promote-to-worktree.sh
# pushes to `origin` and refuses a PR without it, so nothing promises one.
git -C "$REPO" remote add github "$ROOT/origin.git"
R=$(reason pr-none)
says no  "a remote with another name, the Worktree option promises no PR" "$R" 'PR opened when done'
says no  "a remote with another name, the ask names no promotion"         "$R" 'promote-to-worktree.sh'
says yes "a remote with another name, the ask says that no PR is possible" "$R" 'remote, so none can be opened'
says no  "a remote with another name, the worktree names no origin ref"  "$(reason pr-wt)" 'origin/'
git -C "$REPO" remote remove github
git -C "$REPO" remote add origin "$ROOT/origin.git"
R=$(reason pr-none)
says yes "a remote, the Worktree option promises a PR" "$R" 'PR opened when done'
says yes "a remote, the ask names the promotion"       "$R" 'promote-to-worktree.sh'
says no  "a remote, no word of a missing one"          "$R" 'remote, so none can be opened'
says yes "a remote, the worktree starts from origin"   "$(reason pr-wt)" '/<slug>" origin/main'
git -C "$REPO" remote remove origin

# --- a small change is not asked about (#847) ----------------------------------
# The agent records develop itself, for one user prompt. The payload's
# prompt_id, which subagents share, is what ends it: nothing for the model to
# remember. The exception is offered only where that holds.
SMALL='"Small change" route of .claude/rules/workflow.md'
SET="$CLAUDE_PLUGIN_ROOT/lib/set-isolation.sh"
hook_p() {  # hook_p <prompt-id> [agent-id] → the deny text for a source edit, empty when allowed
  jq -nc --arg f "$REPO/components/Foo.vue" --arg c "$REPO" --arg p "$1" --arg a "${2:-}" \
    '{tool_input: {file_path: $f}, cwd: $c, session_id: "small"} + (if $p == "" then {} else {prompt_id: $p} end) + (if $a == "" then {} else {agent_id: $a} end)' \
    | "$HOOK" | jq -r '.hookSpecificOutput.permissionDecisionReason // empty'
}
is() {  # is <allow|block> <desc> <deny text>
  local got=allow
  [ -z "$3" ] || got=block
  if [ "$got" = "$1" ]; then PASS=$((PASS + 1)); else FAIL=$((FAIL + 1)); echo "FAIL  $2: wanted $1, got $got" >&2; fi
}
rm -f "$STATE/"small.*
says no "rules without the route: no exception" "$(hook_p p1)" 'Small change'
mkdir -p "$REPO/.claude/rules"
cp "$CLAUDE_PLUGIN_ROOT/framework-files/rules/workflow.md" "$REPO/.claude/rules/workflow.md"
R=$(hook_p p1)
says yes "the ask names the exception" "$R" "$SMALL"
says yes "the exception is tied to the prompt" "$R" '--prompt p1'
says yes "all other work is still asked about" "$R" 'AskUserQuestion'
says no "a subagent gets no exception" "$(hook_p p1 agent-1)" 'Small change'
says no "no prompt id: no exception" "$(hook_p '')" 'Small change'
# The command the message prints, run as printed. It holds no typed id (#987):
# the script reads the id Claude Code gives the Bash tool.
CMD=$(grep -F -- '--prompt p1' <<< "$R")
says yes "the command names this session, not its id" "$CMD" 'set-isolation.sh" --this-session develop'
(cd "$REPO" && CLAUDE_CODE_SESSION_ID=small eval "$CMD") > /dev/null
is allow "small change, same prompt" "$(hook_p p1)"
is allow "small change, a subagent of the same prompt" "$(hook_p p1 agent-1)"
is block "small change, the next prompt" "$(hook_p p2)"
is block "small change, a payload without a prompt id" "$(hook_p '')"
# The answer to the question then holds for the session.
(cd "$REPO" && "$SET" small develop) > /dev/null
is allow "an answer replaces it" "$(hook_p p2)"
is allow "an answer holds for later prompts" "$(hook_p p3)"
rm -rf "$REPO/.claude/rules"

# NotebookEdit names its file notebook_path.
nb() { printf '{"tool_name":"NotebookEdit","tool_input":{"notebook_path":"%s"},"cwd":"%s","session_id":"%s"}' "$REPO/src/n.ipynb" "$REPO" "$1" | "$HOOK"; }
is block "a notebook edit with no decision" "$(nb nb-none)"
(cd "$REPO" && "$SET" nb-dev develop) > /dev/null
is allow "a notebook edit in develop" "$(nb nb-dev)"

# --- #825: develop for one branch (feature-implement Step 0, --this-branch) --
# The answer "Current branch feat/x" covers that branch only: after HEAD
# moves, the next main-checkout edit is asked again, on main as on another
# feature branch.
git -C "$REPO" symbolic-ref HEAD refs/heads/feat/x
(cd "$REPO" && CLAUDE_CODE_SESSION_ID=br-sess "$SET" --this-session develop "feature-implement on feat/x" --this-branch) > /dev/null
check allow "a develop for feat/x allows a source edit on feat/x" br-sess src/branch.ts
check allow "a develop for feat/x, a subagent's edit" br-sess src/branch2.ts
git -C "$REPO" symbolic-ref HEAD refs/heads/main
check block "a develop for feat/x does not cover main" br-sess src/branch.ts
git -C "$REPO" symbolic-ref HEAD refs/heads/feat/y
check block "a develop for feat/x does not cover feat/y" br-sess src/branch.ts
git -C "$REPO" symbolic-ref HEAD refs/heads/feat/x
check allow "back on feat/x it holds again" br-sess src/branch.ts

printf '\n%d passed, %d failed\n' "$PASS" "$FAIL"
[ "$FAIL" -eq 0 ]
