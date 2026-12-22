#!/usr/bin/env bash
# validate-frontmatter.sh
# PreToolUse hook (Write|Edit|MultiEdit|NotebookEdit matcher) — validates the
# frontmatter a Write or Edit of a ${aiDir}/**/*.md file would leave, and
# denies the call when it is wrong, so the agent fixes it before it lands.
# Reads aiDir from .myspec.json (required since 2.0; .ai when absent).
# Accepted fields mirror the framework's own templates: identity is any of
# title/name/topic/id/type; temporal is any of updated/last_updated/created/
# started/date. ${aiDir}/ideas/ is exempt (its seed docs ship frontmatter-less),
# and so is ${aiDir}/playbooks/ (playbook-check.mjs owns that frontmatter).
#
# What is judged (#263, lib/content-checks.sh): a Write that creates the doc
# by its whole content; any other Write, Edit or MultiEdit by the content it
# would leave, and only when that changes the frontmatter region (line 1
# through the closing `---`; a doc with no fence has none, so only adding one
# changes it). A body edit or a body rewrite of a doc whose frontmatter is
# already wrong is not blocked for it: the file is never rescanned for what
# was there before. A Bash write (a heredoc) never reaches this hook: the
# Stop gate validates a doc it created or whose frontmatter region it changed
# (lib/stop-gate/content.sh).
#
# Output contract: a block prints the PreToolUse deny form (pretool_deny in
# lib/hook-core.sh). An allowed call prints NOTHING.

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
# hook-core.sh alone is not enough: the checks live in content-checks.sh,
# which sources markdown-section-check.sh. Name what is missing, as above,
# rather than approve in silence.
LIB_MISSING=""
for f in content-checks.sh markdown-section-check.sh; do
  [ -f "${HOOK_CORE%/*}/$f" ] || LIB_MISSING="${LIB_MISSING:+$LIB_MISSING, }$f"
done
if [ -n "$LIB_MISSING" ]; then
  LIB_MISSING="myspec lib missing: $LIB_MISSING not found under \${CLAUDE_PLUGIN_ROOT}/lib (${CLAUDE_PLUGIN_ROOT}), so validate-frontmatter.sh checked nothing. The hook runs from the plugin's hooks.json since 3.0; a copy wired in .claude/settings.json is retired by /myspec:update."
  printf '%s\n' "$LIB_MISSING" >&2
  # Before hook-core.sh, so no json_str: escape the plugin root here, control bytes as spaces.
  LC_ALL=C; LIB_MISSING=${LIB_MISSING//[[:cntrl:]]/ }; LIB_MISSING=${LIB_MISSING//\\/\\\\}; LIB_MISSING=${LIB_MISSING//\"/\\\"}
  printf '{"hookSpecificOutput": {"hookEventName": "PreToolUse", "permissionDecision": "deny", "permissionDecisionReason": "%s"}}\n' "$LIB_MISSING"
  exit 0
fi
# COST: the hook runs on every Write and Edit, and only a markdown path can
# be its business (frontmatter_scope wants file_path to end in .md). The
# payload is read with a builtin and matched with [[ =~ ]], so any other call
# exits here, before jq starts or a lib is sourced. The checks above start no
# process either and stay first: a missing lib is still reported on every
# call. The filter reads the raw JSON, where the path ends at its closing
# quote: `.md"`. It also lets through what could hide that ending from a raw
# match: trailing `\n` in the path (payload_parse strips them) and any `\u`
# escape (a letter of `.md` may be written as one). A match in the content
# only costs the full check below, which reads the real file_path. The
# ending is matched as frontmatter_scope matches it, case and all.
# The loop is `$(cat)` without the process: read stops at a NUL, which
# `$(cat)` drops.
PAYLOAD="" CHUNK=""
while IFS= read -r -d '' CHUNK; do PAYLOAD+=$CHUNK; done
PAYLOAD+=$CHUNK
FAST_RE='\.md(\\n)*"|\\u'
# Matched as bytes (LC_ALL=C): in the hook's own locale [[ =~ ]] decodes the
# payload first, and bytes that locale cannot decode (a UTF-8 path under an
# SJIS or Big5 locale, a stray byte in the content) make the match fail on a
# payload that does hold the path. Only a plain no-match (1) exits: a status
# of 2, a pattern that did not compile, goes on to the full check.
fast_match() {
  local LC_ALL=C
  [[ $PAYLOAD =~ $FAST_RE ]]
}
FAST_RC=0
fast_match || FAST_RC=$?
[ "$FAST_RC" -ne 1 ] || exit 0

# shellcheck source=lib/hook-core.sh
. "$HOOK_CORE"
# shellcheck source=lib/content-checks.sh
. "$HOOK_LIB/content-checks.sh"
json_tool || exit 0

payload_parse "$PAYLOAD" FILE_PATH=.tool_input.file_path TOOL_INPUT=.tool_input CWDS="$HOOK_CWDS"
[ -n "$FILE_PATH" ] || exit 0
hook_repo_root_to REPO_ROOT "$CWDS" myspec || exit 0

# Resolve to absolute path
if [[ "$FILE_PATH" != /* ]]; then
  FILE_PATH="$REPO_ROOT/$FILE_PATH"
fi

# Re-root on the FILE, not the cwd. A linked worktree lives inside the repo, so
# a doc written there arrives as <main>/.claude/worktrees/<slug>/<aiDir>/... and
# the aiDir prefix test below never matches — validation silently skipped every
# file written in a worktree, which for doc-heavy projects is most of them.
# Matches how mark-code-changed.sh and require-reuse-audit.sh already resolve.
if checkout_facts "$FILE_PATH"; then
  REPO_ROOT="$CF_ROOT"
fi

# aiDir from .myspec.json (ai_dir in lib/hook-core.sh). The trailing slash is
# stripped: the prefix test builds the glob ${AI_DIR}/*, and a configured
# ".ai/" would make that ".ai//*", which matches nothing and silently
# disables this hook — the same derived-pattern break the doctor flags as
# aidir-trailing-slash. No configured value: the documented default, never a
# guess from disk. aiDir is required since 2.0; the setup doctor reports its
# absence and `update` writes it. memory-files.mjs resolves the same way.
AI_DIR=$(ai_dir "$REPO_ROOT")

# Only markdown inside the AI documentation directory, ideas/ excepted (pure-
# shell prefix strip — no python3 dependency, no quote-injection via the path)
RELATIVE="${FILE_PATH#"$REPO_ROOT"/}"
frontmatter_scope "$AI_DIR" "$RELATIVE" || exit 0

TMP=$(mktemp "${TMPDIR:-/tmp}/.myspec-fm.XXXXXX")
trap 'rm -f "$TMP"' EXIT
proposed_content "$TOOL_INPUT" "$FILE_PATH" "$TMP" || exit 0

# A call to an existing doc, a Write included, is judged only when it changes
# the frontmatter region: a Write that keeps an already-broken header and
# rewrites the body adds no defect. A Write that creates the doc always is.
# A region that could not be read (status 2) is no proof the call left it
# alone, so the call is judged.
if [ -f "$FILE_PATH" ]; then
  if OLD_REGION=$(frontmatter_region "$FILE_PATH") && NEW_REGION=$(frontmatter_region "$TMP"); then
    [ "$OLD_REGION" != "$NEW_REGION" ] || exit 0
  fi
elif [ "$PROPOSED_KIND" != write ]; then
  exit 0
fi

# A check that could not run (status 2, lib/content-checks.sh) is read by its
# output alone, as before it had a status.
ISSUES=$(frontmatter_issues "$TMP") || true
[ -n "$ISSUES" ] || exit 0

pretool_deny "$(frontmatter_reason "$RELATIVE" "$ISSUES" "$AI_DIR")"
