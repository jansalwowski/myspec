#!/usr/bin/env bash
# require-isolation-decision.sh
# PreToolUse hook (Write|Edit matcher) — gates the first SOURCE edit in the main
# checkout until an isolation decision (develop vs worktree) is recorded for the
# session. Contract: .claude/rules/work-isolation.md; the procedure the block
# messages cite: <aiDir>/work-isolation.md.
#
# Worktree detection: checkout_facts (lib/hook-core.sh). Inside a linked
# worktree the decision is already made, so its own files are approved.
#
# Decision: the session's last `isolation` event in
# .claude/state/sessions/<session_id>.tsv (gitignored), written by
# lib/set-isolation.sh and read through lib/session-event.sh. It has no age
# limit (#416), and a recorded worktree that is gone does not end it either:
# the block then routes the edit to a new worktree (#622). The block messages print the lib's resolved path: the model runs them through Bash,
# where CLAUDE_PLUGIN_ROOT is not set.
#
# Subagents cannot call AskUserQuestion. They share their parent's session_id
# (issue #225), so a subagent reads its parent's decision from the same file.
# No session is handed another session's answer (issue #146): there is no
# lookup across session files.
#
# Configuration (all optional, .myspec.json, read through lib/myspec-config.sh;
# the defaults are its schema's):
#   aiDir                       doc tree; edits there never trigger the prompt
#   isolation.worktreeRoot      where worktrees live
#   isolation.gateDocs          true: the exempt doc paths are asked too (#329)
#   isolation.protectedBranches more branches whose doc paths are asked (#348)
#
# Output contract: a block prints the PreToolUse deny form (pretool_deny in
# lib/hook-core.sh). An allowed edit prints NOTHING.

set -euo pipefail

# jq, or node 18+ without it (json_tool in lib/hook-core.sh, #830).
command -v jq >/dev/null 2>&1 || command -v node >/dev/null 2>&1 || exit 0
# The lib is the plugin's lib/, under CLAUDE_PLUGIN_ROOT, which the harness
# exports to a hook the plugin's hooks.json declares. Without it the hook
# cannot load hook-core.sh, and approving in silence would hide a gate that
# is not running (a stale copy wired in .claude/settings.json, a harness that
# did not export the variable). Say so, naming the variable and the repair.
# The same preamble sits in every non-Stop hook: hook-core is what is missing.
HOOK_CORE="${CLAUDE_PLUGIN_ROOT:-/nonexistent}/lib/hook-core.sh"
if [ ! -f "$HOOK_CORE" ]; then
  LIB_MISSING="myspec lib missing: hook-core.sh not found under \${CLAUDE_PLUGIN_ROOT}/lib (CLAUDE_PLUGIN_ROOT is ${CLAUDE_PLUGIN_ROOT:-unset}). The hook did not run from the plugin's hooks.json; a copy wired in .claude/settings.json is retired by /myspec:update."
  printf '%s\n' "$LIB_MISSING" >&2
  # Before hook-core.sh, so no json_str: escape the plugin root here, control bytes as spaces.
  LC_ALL=C; LIB_MISSING=${LIB_MISSING//[[:cntrl:]]/ }; LIB_MISSING=${LIB_MISSING//\\/\\\\}; LIB_MISSING=${LIB_MISSING//\"/\\\"}
  printf '{"hookSpecificOutput": {"hookEventName": "PreToolUse", "permissionDecision": "deny", "permissionDecisionReason": "%s"}}\n' "$LIB_MISSING"
  exit 0
fi
[ -f "$HOOK_CORE" ] && [ -f "${HOOK_CORE%/*}/session-event.sh" ] || exit 0
# shellcheck source=lib/hook-core.sh
. "$HOOK_CORE"
# shellcheck source=lib/session-event.sh
. "$HOOK_LIB/session-event.sh"
json_tool_or_deny

payload_parse "$(cat)" FILE_PATH='.tool_input.file_path // .tool_input.notebook_path' SESSION_ID=.session_id \
  PROMPT_ID='.prompt_id | strings' AGENT_ID='.agent_id | strings' \
  CWDS="$HOOK_CWDS"
[ -n "$FILE_PATH" ] || exit 0
hook_repo_root_to REPO_ROOT "$CWDS" || exit 0

# The cwd is a linked worktree. That says nothing about the edited file: an
# absolute path can still point into the main checkout, which is the edit a
# worktree answer forbids (issue #224). Judge it against the main checkout the
# worktree belongs to; a file inside the worktree is approved below by its own
# root. A submodule, or a worktree whose main checkout git cannot name (a bare
# repository), keeps the approve.
CWD_ROOT="$REPO_ROOT"
checkout_facts "$REPO_ROOT" || exit 0
if [ "$CF_SUBMODULE" = 1 ] || [ -z "$CF_MAIN" ]; then
  exit 0
fi
REPO_ROOT="$CF_MAIN"

# Only a myspec project carries the isolation contract.
[ -f "$REPO_ROOT/.myspec.json" ] || exit 0

# The session's decision, read before any setting: a subagent's is its
# parent's, by the shared session id (subagents cannot prompt, so they follow
# the parent). A develop answer allows every edit: from here to the two
# blocks at the end the hook only finds more reasons to approve, so no
# setting or path can turn that answer into a block. That session leaves
# here, before the settings reads and git calls, which cost it two thirds of
# the hook's time on every edit.
# Without jq, a session kept in the .jsonl format is left alone, as before
# #830: its decision cannot be read (session_needs_jq).
session_needs_jq "$REPO_ROOT" "$SESSION_ID" && exit 0
session_isolation "$REPO_ROOT" "$SESSION_ID"
isolation_for_prompt "$PROMPT_ID"
isolation_for_branch "$REPO_ROOT"
# A headless run (claude -p) cannot ask, and its tool list rarely allows
# set-isolation.sh (#778): MYSPEC_ISOLATION=develop is the person's answer
# at launch. A decision the session recorded wins.
isolation_from_env
[ "$ISO_MODE" != develop ] || exit 0

case "$FILE_PATH" in
  /*) ABS_PATH="$FILE_PATH" ;;
  *)  ABS_PATH="$CWD_ROOT/$FILE_PATH" ;;
esac

# Compare physical paths. The tool's file_path is the path as the session
# spelled it, which can run through a symlink (a linked home directory,
# macOS /tmp), while git reports the physical toplevel: the prefix strip
# below then failed and the edit was approved as outside the repo. An
# ancestor that cannot be entered keeps the path as spelled: under set -e an
# unguarded failure would exit 1, which the harness reads as allow.
if P=$(physical_path "$ABS_PATH"); then
  ABS_PATH="$P"
fi

# A linked worktree lives INSIDE the repo (<worktreeRoot>/<slug>/), so a file
# there is reached by a main-checkout-relative path and would otherwise be
# judged a main-checkout edit. Resolve the checkout from the FILE's own
# directory: a linked worktree there is the whole point of the session's
# isolation choice — approve it. So is a submodule.
if checkout_facts "$ABS_PATH" && { [ "$CF_LINKED" = 1 ] || [ "$CF_SUBMODULE" = 1 ]; }; then
  exit 0
fi

REL_PATH="${ABS_PATH#"$REPO_ROOT"/}"

# Prefix strip was a no-op → the file lives outside the repo (scratchpad, /tmp).
[ "$REL_PATH" != "$ABS_PATH" ] || exit 0

# The settings come through the one reader (lib/myspec-config.sh), whose schema
# holds the defaults. Each is read where it is first needed: aiDir here, for
# the path lists; isolation.worktreeRoot only for a block message.
AI_DIR=$(ai_dir "$REPO_ROOT")
# Installed by init/update from the manifest `files` entry work-isolation.md.
PROCEDURE="$AI_DIR/work-isolation.md"

# Paths that never need an isolation decision: agent infrastructure and docs.
# Everything else (source, config, tests, package.json, …) is gated.
EXEMPT_PREFIXES=(
  "$AI_DIR/"
  ".claude/"
  "docs/"
)

# Root-level agent configuration — same category as .claude/, not shipped code.
EXEMPT_FILES=(
  "CLAUDE.md"
  "AGENTS.md"
  ".mcp.json"
)

# Paths that must resolve to the MAIN CHECKOUT whatever the session answered.
#
# Distinct from EXEMPT_PREFIXES, which only suppress the ask (no decision) and
# are still subject to a worktree answer. These bypass the worktree block
# itself, so the list stays narrow: per-checkout state that another rule pins
# to the main checkout.
#
#   .claude/state/           gitignored harness state — live session logs,
#                            session-state files, the memory ID registry
#   <aiDir>/memory/sessions/ the session archive, written by session-complete
#                            in the main checkout whatever mode the session
#                            chose; a worktree session would otherwise have no
#                            legitimate place to archive itself
MAIN_CHECKOUT_ONLY_PREFIXES=(
  ".claude/state/"
  "$AI_DIR/memory/sessions/"
)

# Plugin-owned scratch that is never gated, whatever the session answered and
# on any branch, protected ones included (#360). Nothing here is shipped
# source: it is session output a plugin tool writes and a browser reads.
#
#   .myspec/brainstorm/  the visual companion's --project-dir session
#              directory (screens under <session>/content/). Asking
#              develop-vs-worktree for a throwaway screen, or blocking it
#              after a worktree answer, only pushes the agent to /tmp.
SCRATCH_PREFIXES=(
  ".myspec/brainstorm/"
)

# read_worktree_root -> WORKTREE_ROOT, isolation.worktreeRoot without a
# trailing slash. Read only when needed: a block message, or a gitignored path.
WORKTREE_ROOT=""
read_worktree_root() {
  if read_setting isolation.worktreeRoot "$REPO_ROOT"; then
    WORKTREE_ROOT=$(json_string "$SETTING")
    [ -z "$SETTING_NOTES" ] || printf '%s\n' "$SETTING_NOTES" | sed 's/^/myspec-config: /' >&2
  fi
  WORKTREE_ROOT="${WORKTREE_ROOT%/}"
  # An empty value, or a reader that failed, never opens the gate: the value
  # only names where worktrees go, so the schema default stands in for it.
  if [ -z "$WORKTREE_ROOT" ]; then
    WORKTREE_ROOT=$(schema_default isolation.worktreeRoot)
    WORKTREE_ROOT="${WORKTREE_ROOT:-.claude/worktrees}"
  fi
}

# Checked before the worktree block and the ask (a develop session has left
# already): these paths have exactly one correct location, so no isolation
# answer can redirect them; the scratch paths are never gated. Nor is a
# gitignored file (#563), the same kind of per-checkout state as
# .claude/state/: it never reaches a branch, and a worktree cannot stand in
# for it (the main checkout's .env that its dev stack reads). A tracked file
# an ignore rule matches is not ignored (git check-ignore), so it stays gated.
# Not exempt either: a link, which writes through to a target that may be
# tracked, and a path under the worktree root, usually ignored too, where a
# worktree not created yet would be written as a plain main-checkout dir.
# See the lists' comments above. A `..` segment is never matched: the part of
# the path below the nearest existing directory stays unresolved, so
# .myspec/brainstorm/../../src/foo.ts would pass a prefix test.
case "/$REL_PATH/" in
  */../*) ;;
  *)
    for PREFIX in "${MAIN_CHECKOUT_ONLY_PREFIXES[@]}" "${SCRATCH_PREFIXES[@]}"; do
      case "$REL_PATH" in
        "$PREFIX"*) exit 0 ;;
      esac
    done
    if git -C "$REPO_ROOT" check-ignore -q -- "$REL_PATH" 2>/dev/null \
      && [ ! -L "$ABS_PATH" ] && [ -z "$(find "$ABS_PATH" -prune -links +1 2>/dev/null)" ]; then
      read_worktree_root
      case "$REL_PATH" in
        "$WORKTREE_ROOT"/*) ;;
        *) exit 0 ;;
      esac
    fi
    ;;
esac

# Exemption is about the PROMPT, not about the tree. A doc edit never triggers
# the isolation question (the ask at the end), but once a session has answered
# "worktree", docs obey that answer like everything else — otherwise the guard
# is off for exactly the file types a docs-PR session edits.
IS_EXEMPT=0

for PREFIX in "${EXEMPT_PREFIXES[@]}"; do
  case "$REL_PATH" in
    "$PREFIX"*) IS_EXEMPT=1 ;;
  esac
done

for EXEMPT in "${EXEMPT_FILES[@]}"; do
  if [ "$REL_PATH" = "$EXEMPT" ]; then
    IS_EXEMPT=1
  fi
done

# isolation.gateDocs (#329, opt-in): the exempt paths are asked too. Read only
# for an exempt path, so a source edit's path through the hook is unchanged.
# Anything but a literal true keeps the default; the pinned paths above
# returned before this point and stay exempt.
if [ "$IS_EXEMPT" -eq 1 ] && read_setting isolation.gateDocs "$REPO_ROOT"; then
  [ -z "$SETTING_NOTES" ] || printf '%s\n' "$SETTING_NOTES" | sed 's/^/myspec-config: /' >&2
  [ "$SETTING" != "true" ] || IS_EXEMPT=0
fi

# No decision: ask, unless the file is exempt from prompting. On a protected
# HEAD (#348: a detached HEAD, the default branch, an
# isolation.protectedBranches entry) nothing is exempt from the question: a
# doc written there lands on the integration branch unasked. Asked only here,
# so a session with a decision never pays for these git calls (the one
# `git check-ignore` above runs for every main-checkout edit that gets there). A worktree
# answer skips this: the exemption is about the prompt, and that session is
# blocked below whatever the path.
WHAT="source files"
if [ "$ISO_MODE" != worktree ] && [ "$IS_EXEMPT" -eq 1 ]; then
  protected_checkout "$REPO_ROOT" || exit 0
  WHAT="files on $PROTECTED_HEAD"
fi

# Every path from here ends in a block, and only its message needs these.
[ -n "$WORKTREE_ROOT" ] || read_worktree_root
DEFAULT_BRANCH=$(git -C "$REPO_ROOT" symbolic-ref --quiet --short refs/remotes/origin/HEAD 2>/dev/null || printf '')
DEFAULT_BRANCH="${DEFAULT_BRANCH#origin/}"
DEFAULT_BRANCH="${DEFAULT_BRANCH:-main}"
# Without an `origin` remote there is no origin/<branch> to start from (#847):
# take the local default branch, and HEAD only when neither name exists.
HAS_ORIGIN=0 BASE_REF=HEAD
if git -C "$REPO_ROOT" remote get-url origin >/dev/null 2>&1; then
  HAS_ORIGIN=1 BASE_REF="origin/$DEFAULT_BRANCH"
else
  for B in main master; do
    git -C "$REPO_ROOT" show-ref --verify --quiet "refs/heads/$B" || continue
    BASE_REF=$B
    break
  done
fi

# A worktree that is gone (removed after its merge) does not end the
# session's worktree answer (#622): the block routes the edit to a new
# worktree and does not ask again.
if [ "$ISO_MODE" = worktree ]; then
  NOTE="" HOW=""
  if [ -n "$ISO_PATH" ]; then
    NOTE="
The session's worktree: $ISO_PATH"
  else
    [ -z "$ISO_GONE_PATH" ] || NOTE="
The session's worktree $ISO_GONE_PATH no longer exists. The session stays in worktree mode: do not ask the user again. Only if the user asks to leave worktree mode, run \"$HOOK_LIB/set-isolation.sh\" --reset $SESSION_ID and ask."
    HOW="
  \"$HOOK_LIB/set-isolation.sh\" $SESSION_ID worktree --worktree-path <abs worktree path>"
  fi
  pretool_deny "BLOCKED: this session chose WORKTREE isolation, but the edit targets the main checkout.$NOTE

Create the worktree if you have not already, then make every edit inside it:
  git worktree add -b <type>/<slug> \"\$(git rev-parse --show-toplevel)/$WORKTREE_ROOT/<slug>\" $BASE_REF
  \"$HOOK_LIB/worktree-provision.sh\" \"\$(git rev-parse --show-toplevel)/$WORKTREE_ROOT/<slug>\" --base $BASE_REF$HOW

Use absolute paths and \`git -C <worktree>\` for all git operations. Full procedure: $PROCEDURE

Blocked edit: $REL_PATH"
fi

# No `origin` remote: no PR is offered (#872). promote-to-worktree.sh and the
# worktree commands above take `origin` as the remote, as the rest of the
# plugin does, and promotion refuses a PR without it.
if [ "$HAS_ORIGIN" -eq 1 ]; then
  WORKTREE_END="PR opened when done."
  PR_NOTE="Do NOT ask about a PR now — that question belongs at the end of the work. In develop mode the answer yes runs \"$HOOK_LIB/promote-to-worktree.sh\" --branch <type>/<slug> --title <subject> --only <path>... (procedure in $PROCEDURE)."
else
  WORKTREE_END="the work stays on that local branch."
  PR_NOTE="Do NOT ask about a PR, now or at the end: this repository has no \`origin\` remote, so none can be opened."
fi

# A small change is not asked about (#847). Offered only where it can be kept
# to this one change: the payload names the user prompt, the installed rules
# define the route, and this is the main session (a subagent judges its own
# task, not the change, and its record would bind the parent).
SMALL_NOTE=""
PROMPT_ID=${PROMPT_ID//[!A-Za-z0-9._:-]/}
if [ -n "$PROMPT_ID" ] && [ -z "$AGENT_ID" ] \
    && grep -qF '**Small change:**' "$REPO_ROOT/.claude/rules/workflow.md" 2>/dev/null; then
  SMALL_NOTE="
If the user's whole request takes the \"Small change\" route of .claude/rules/workflow.md, do not ask, unless the user mentioned a branch or a worktree. Record develop for this request, and say so in one line before you edit, so the user can overrule it:
  \"$HOOK_LIB/set-isolation.sh\" --this-session develop \"small change, not asked\" --prompt $PROMPT_ID
It ends with this request: the next one is blocked and judged again. When the change outgrows the route, or the request also holds larger work, ask: no hook stops you before the next request.

For all other work:
"
fi

pretool_deny "BLOCKED: no work-isolation decision recorded for this session.
$SMALL_NOTE
Before editing $WHAT in the main checkout, ask where the work should happen. Call AskUserQuestion with ONE question:

  header:   \"Isolation\"
  question: \"This task edits $WHAT. Where should the work happen?\"
  options:
    - \"develop\"  — \"Edits land in your checkout; test immediately. No branch yet.\"
    - \"Worktree\" — \"Isolated branch in $WORKTREE_ROOT/; $WORKTREE_END\"

Mark ONE option \"(Recommended)\" using the task-shape heuristic in $PROCEDURE, which holds the full procedure — do not present them as equals.

Then record the answer (session id is already filled in):
  \"$HOOK_LIB/set-isolation.sh\" $SESSION_ID develop
  \"$HOOK_LIB/set-isolation.sh\" $SESSION_ID worktree
To see the recorded decisions, or force a re-ask after the user changed the answer:
  \"$HOOK_LIB/set-isolation.sh\" --show
  \"$HOOK_LIB/set-isolation.sh\" --reset $SESSION_ID

$PR_NOTE

If you are a SUBAGENT: do not prompt. Stop and report to your parent that no isolation decision exists.

In a headless run (claude -p) where you cannot ask, or where permissions refuse set-isolation.sh: stop and tell the user to start the run with MYSPEC_ISOLATION=develop, or to allow Bash($HOOK_LIB/set-isolation.sh:*).

Blocked edit: $REL_PATH"
