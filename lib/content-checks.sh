#!/usr/bin/env bash
# content-checks.sh
# Sourced, never run. The three content gates in one place: absolute homedir
# paths (framework-files/rules/paths.md), frontmatter on ${aiDir} docs, and
# the reuse audit in a tech-spec. Each runs twice over the same functions:
#   - at PreToolUse, on the content a Write, Edit, MultiEdit or NotebookEdit
#     proposes (hooks/no-absolute-paths.sh, hooks/validate-frontmatter.sh,
#     hooks/require-reuse-audit.sh), which denies the call;
#   - at Stop, on the lines a Bash write added (lib/stop-gate/content.sh),
#     which those hooks never see.
# Neither rescans a file for what was already there: an Edit is judged by what
# it adds or changes, a Bash write by the diff between its before and after
# snapshots (#263). The
# reasons both print are built here, so the two paths say the same thing.
#
# Exit status of a check (absolute_path_findings, frontmatter_region,
# frontmatter_issues, reuse_audit_issues): 0 when it judged the file, and what
# it printed is the verdict (nothing is "no finding"); 2 when one of its own
# commands failed (grep exits 1 for no match and 2 or more for an error; awk,
# sed and head exit non-zero), so it could not judge. It prints what it always
# printed in that case, but that output is not a verdict: nothing printed is
# not "clean". The Stop gate never records such a pass. A caller under
# `set -e` reads the status (`|| ...`), or the assignment ends the script.
# Sourced after lib/hook-core.sh (HOOK_LIB, ai_dir, physical paths); it
# sources lib/markdown-section-check.sh beside it (the reuse-audit table
# checks). bash 3.2 compatible (macOS /bin/bash).
# shellcheck disable=SC2034 # PROPOSED_KIND is read by the callers

if ! declare -F assert_reuse_audit_rows >/dev/null 2>&1; then
  # shellcheck source=lib/markdown-section-check.sh
  . "${HOOK_LIB:-$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)}/markdown-section-check.sh"
fi

# --- proposed content ---------------------------------------------------------

# jq, over a tool_input with $cur (the file's content): the content an Edit
# or MultiEdit leaves. Splitting on old_string is linear in the file; bash's
# ${content/old/new} on the whole file is quadratic under bash 3.2 (macOS
# /bin/bash), a minute at 200 KB, past the hook timeout (PR #274 review).
# The first occurrence: the text before the first split point, new_string,
# and the rest joined back with old_string.
# shellcheck disable=SC2016 # a jq program: $cur, $e, $o are jq variables
PROPOSED_EDIT_JQ='
  (if has("edits") then (.edits | if type == "array" then . else [] end) else [.] end)
  | reduce .[] as $e ($cur;
      (($e.old_string | strings) // "") as $o
      | (($e.new_string | strings) // "") as $n
      | if $o == "" then (if . == "" then $n else . end)
        elif ($e.replace_all // false) == true then split($o) | join($n)
        else split($o) as $p
          | if ($p | length) < 2 then . else $p[0] + $n + ($p[1:] | join($o)) end
        end)'

# proposed_content <tool_input json> <current file> <out file> -> writes the
# content the call would leave in the file: a Write's `content` as is; an
# Edit or MultiEdit applied in memory to the current file (first occurrence,
# every occurrence with replace_all; an old_string the file does not hold
# leaves it unchanged, as the tool then fails; an empty old_string on an
# empty or missing file is a create), in one jq run, or one node run without
# jq (json_tool, lib/json-read.mjs). Sets PROPOSED_KIND to write, edit or
# multi. Fails, writing nothing, when the call carries no content.
proposed_content() {
  local input="$1" cur="$2" out="$3"
  local -a src=(--arg cur "")
  PROPOSED_KIND=""
  json_tool || return 1
  if [ "$JSON_TOOL" = node ]; then
    PROPOSED_KIND=$(printf '%s' "$input" | node "$HOOK_LIB/json-read.mjs" proposed "$cur" "$out" 2>/dev/null) || return 1
    return 0
  fi
  PROPOSED_KIND=$(printf '%s' "$input" | jq -r 'if type != "object" then "" elif has("content") then "write" elif has("edits") then "multi" elif has("new_string") then "edit" else "" end' 2>/dev/null || printf '')
  case "$PROPOSED_KIND" in
    write)
      printf '%s' "$input" | jq -j '.content | strings' > "$out" 2>/dev/null || return 1
      ;;
    edit|multi)
      [ ! -f "$cur" ] || src=(--rawfile cur "$cur")
      printf '%s' "$input" | jq -j "${src[@]}" "$PROPOSED_EDIT_JQ" > "$out" 2>/dev/null || return 1
      ;;
    *) return 1 ;;
  esac
}

# --- absolute homedir paths ---------------------------------------------------

# The detected shapes. The absolute forms (/Users, /home) must stand at a
# path ROOT, preceded by start-of-line or a non-path character, so a relative
# segment such as `components/home/HomeFoo.vue` (a `home/` directory followed
# by a Capitalized name) is not one. The root of a `file://` URL counts too;
# the path of an https URL does not. The encoded forms need a left boundary
# too (#325), so `--home-dir`, `feat/remove-home-tab` and `nav-home-link` are
# not ones; their boundary also admits `/`, as the encoded cwd follows
# `projects/`. grep ERE has no lookbehind, so the boundary is captured and
# stripped by absolute_path_findings.
#   /Users/<name>...        e.g. /Users/alice/work/foo   (root only)
#   /home/<name>...         e.g. /home/alice/work/foo     (root only)
#   -Users-<name>-...       the encoded form of /Users/<name>/... (leading - kept)
#   -home-<name>-...        the encoded form of /home/<name>/...   (leading - kept)
ABSOLUTE_PATH_RE='(^|[^A-Za-z0-9._/-]|file://(localhost)?)(/Users/[A-Za-z][A-Za-z0-9._-]*|/home/[A-Za-z][A-Za-z0-9._-]*)|(^|[^A-Za-z0-9._-])(-Users-[A-Za-z][A-Za-z0-9._-]+|-home-[A-Za-z][A-Za-z0-9._-]+)'

# absolute_paths_scope <repo root> <repo-relative path> [aiDir] -> 0 when the
# file is one the rule covers (#163): a doc kind anywhere (*.md, *.mdx,
# *.markdown, *.txt, *.rst, *.adoc), or any file under .claude/, docs/ or the
# project aiDir (.myspec.json; a repository without one has no aiDir in
# scope). A caller asking per file passes the aiDir it resolved once (ai_dir
# in hook-core.sh runs the settings reader). App code, Dockerfiles and CI
# workflows are out: a route such as /home/Dashboard or a container path such
# as /home/node/app is not a developer home. Also out: anything under .git/,
# a gitignored file (never committed), and the plugin's own files that define
# the shapes.
absolute_paths_scope() {
  if git -C "$1" check-ignore -q -- "$2" 2>/dev/null; then
    return 1
  fi
  absolute_paths_scope_unignored "$@"
}

# absolute_paths_scope_unignored <repo root> <repo-relative path> [aiDir] ->
# absolute_paths_scope for a path the caller already knows is not gitignored:
# a hook judging many files asks git about all of them in one call
# (mark-code-changed.sh).
absolute_paths_scope_unignored() {
  local root="$1" rel="$2" ai="${3:-}"
  case "$rel" in
    .git/*|*/.git/*) return 1 ;;
    lib/path-normalize.sh|lib/content-checks.sh) return 1 ;;
  esac
  case "$rel" in
    *.md|*.mdx|*.markdown|*.txt|*.rst|*.adoc|.claude/*|docs/*) return 0 ;;
  esac
  if [ -f "$root/.myspec.json" ]; then
    [ -n "$ai" ] || ai=$(ai_dir "$root")
    case "$rel" in
      "$ai"/*) return 0 ;;
    esac
  fi
  return 1
}

# absolute_path_findings <file> -> at most ten `<line>\t<match>` lines, the
# line being the match's line in <file> and the match the path with its
# boundary (a character, or `file://`) stripped. Nothing when the file is
# clean. Status 2 when
# grep failed (see "Exit status of a check" above).
absolute_path_findings() {
  local line n m out rc=0 i=0
  # Ten matching lines hold at least ten matches. grep's output is taken
  # whole and cut here, so nothing closes a pipe under it (no SIGPIPE under
  # pipefail) and its status is its own.
  out=$(grep -m 10 -noE "$ABSOLUTE_PATH_RE" "$1" 2>/dev/null) || rc=$?
  while IFS= read -r line; do
    [ -n "$line" ] || continue
    [ "$i" -lt 10 ] || break
    i=$((i + 1))
    n="${line%%:*}"
    m="${line#*:}"
    case "$m" in
      /Users/*|/home/*|-Users-*|-home-*) : ;;
      file://*) m="${m#file://}" m="${m#localhost}" ;;
      *) m="${m#?}" ;;
    esac
    printf '%s\t%s\n' "$n" "$m"
  done <<< "$out"
  [ "$rc" -le 1 ] || return 2
}

# absolute_path_hint <match> <repo root> -> the replacement to suggest.
absolute_path_hint() {
  local match="$1" root="$2" rel rest first dir
  local hint="use <repo_root>/<relative-path> for repo-internal paths, or <config_dir>/projects/<encoded_cwd>/... for the harness memory store (<config_dir> is \$CLAUDE_CONFIG_DIR, default ~/.claude)"
  case "$match" in
    "$root"*)
      rel="${match#"$root"}"
      rel="${rel#/}"
      if [ -z "$rel" ]; then
        hint="replace with <repo_root>"
      else
        hint="replace with <repo_root>/$rel"
      fi
      ;;
  esac
  # The memory store under a Claude config dir: $CLAUDE_CONFIG_DIR, ~/.claude,
  # or ~/.claude-personal (config_projects_rest in path-normalize.sh).
  for dir in "${CLAUDE_CONFIG_DIR:-}" "${HOME:+$HOME/.claude}" "${HOME:+$HOME/.claude-personal}"; do
    dir="${dir%/}"
    [ -n "$dir" ] || continue
    case "$match" in
      "$dir"/projects/?*)
        rest="${match#"$dir"/projects/}"
        first="${rest%%/*}"
        rel=""
        [ "$first" = "$rest" ] || rel="/${rest#"$first"/}"
        hint="replace with <config_dir>/projects/<encoded_cwd>$rel"
        break
        ;;
    esac
  done
  printf '%s\n' "$hint"
}

# absolute_paths_reason <what> <rel path> <repo root> <findings> -> the
# reason, where <findings> are `<where>\t<match>` lines (<where> names the
# line: "line 3", "new text line 1") and <what> opens the sentence ("the
# content proposed for", "lines this session added to").
absolute_paths_reason() {
  local what="$1" rel="$2" root="$3" findings="$4" where match hint=""
  while IFS=$'\t' read -r where match; do
    [ -n "$match" ] || continue
    hint="${hint}  ${where}: ${match}
    → $(absolute_path_hint "$match" "$root")
"
  done <<< "$findings"
  cat <<EOF
BLOCKED: ${what} ${rel} contains absolute homedir paths. Committed docs and framework files must be portable across machines and users, so use the placeholders <repo_root> and <encoded_cwd> instead (helper: ${HOOK_LIB}/path-normalize.sh).

Findings:
${hint}
Checked by the myspec plugin hook no-absolute-paths.sh on doc files and on files under .claude/, docs/ or the aiDir that git does not ignore. To describe the pattern itself, write a placeholder such as /Users/<name>/ instead of a real name.
EOF
}

# --- frontmatter --------------------------------------------------------------

# frontmatter_scope <ai dir> <repo-relative path> -> 0 for a markdown file
# under the aiDir outside ideas/ (its seed docs ship frontmatter-less) and
# playbooks/ (a playbook's frontmatter is its graph, checked by
# playbook-check.mjs, which refuses any other key).
frontmatter_scope() {
  case "$2" in
    *.md) ;;
    *) return 1 ;;
  esac
  case "$2" in
    "$1"/ideas/* | "$1"/playbooks/*) return 1 ;;
    "$1"/*) return 0 ;;
  esac
  return 1
}

# frontmatter_region <file> -> the part of the file an edit must touch to
# change its frontmatter: line 1 through the closing `---` when line 1 opens
# a fence (through the end when it never closes), else nothing. A doc with no
# fence has no region, so retitling its first line is not a frontmatter
# change (PR #274 review); adding or removing a fence is. Status 2 when awk
# failed: what it printed is then not the region.
frontmatter_region() {
  [ -f "$1" ] || return 0
  awk 'NR == 1 { if ($0 !~ /^---[ \t\r]*$/) exit; print; next } { print } /^---[ \t\r]*$/ { exit }' "$1" 2>/dev/null || return 2
}

# frontmatter_issues <file> -> one issue per line; nothing when the
# frontmatter is valid. Frontmatter is a `---` fence on LINE 1 closed by the
# next `---` line, holding an identity field (any of title/name/topic/id/type,
# the framework's own templates) and a temporal one (any of updated/
# last_updated/created/started/date). The file is read directly: echoing it
# into grep -q/awk SIGPIPEs the writer past the 64 KiB pipe buffer, and
# under pipefail that read as "no frontmatter" (#33). Status 2 when a command
# failed: the issues printed are then what the failure left, as before, not
# the file's (a failed grep reads as a missing field).
frontmatter_issues() {
  local file="$1" first fm closed=1 rc=0 failed=0
  first=$(head -n 1 "$file") || failed=1
  first=${first//$'\r'/}
  grep -qE '^---' "$file" || rc=$?
  [ "$rc" -le 1 ] || failed=1
  if [ "$rc" -ne 0 ]; then
    printf 'missing frontmatter block entirely\n'
    [ "$failed" -eq 0 ] || return 2
    return 0
  fi
  if ! [[ "$first" =~ ^---[[:space:]]*$ ]]; then
    printf "frontmatter must start on line 1 with '---' (a '---' block further down is not frontmatter)\n"
    [ "$failed" -eq 0 ] || return 2
    return 0
  fi
  # 3 is the program's own "never closed"; any other status is awk's failure.
  rc=0
  fm=$(awk 'NR == 1 { next } /^---[ \t\r]*$/ { closed = 1; exit } { print } END { if (!closed) exit 3 }' "$file") || rc=$?
  if [ "$rc" -ne 0 ]; then
    closed=0
    [ "$rc" -eq 3 ] || failed=1
  fi
  [ "$closed" = 1 ] || printf "frontmatter opened on line 1 is never closed with '---'\n"
  _need_line '^(title|name|topic|id|type):' "$fm" "missing identity field: one of 'title', 'name', 'topic', 'id', 'type'" || failed=1
  _need_line '^(updated|last_updated|created|started|date):' "$fm" "missing temporal field: one of 'updated', 'last_updated', 'created', 'started', 'date'" || failed=1
  [ "$failed" -eq 0 ] || return 2
}

# _need_line <ERE> <text> <message> -> <message> when no line of <text>
# matches. Status 2 when grep failed (1 is its "no match").
_need_line() {
  local rc=0
  grep -qE "$1" <<< "$2" || rc=$?
  [ "$rc" -eq 0 ] || printf '%s\n' "$3"
  [ "$rc" -le 1 ] || return 2
}

# frontmatter_reason <rel path> <issues> <ai dir> -> the reason.
frontmatter_reason() {
  local rel="$1" issues="$2" ai="$3" reason issue
  reason="Frontmatter issue in ${rel}:"
  while IFS= read -r issue; do
    [ -n "$issue" ] || continue
    reason="${reason}
  - ${issue}"
  done <<< "$issues"
  printf '%s\nFix the frontmatter before continuing (templates: %s/.templates/).\n' "$reason" "$ai"
}

# --- reuse audit --------------------------------------------------------------

REUSE_AUDIT_HEADING="Reuse audit"
# The per-file opt-out: `<!-- myspec:reuse-audit skip: <reason> -->` anywhere
# in the tech-spec counts as a skip decision for the whole document.
REUSE_AUDIT_MARKER_RE='<!--[[:space:]]*myspec:reuse-audit[[:space:]]+skip:'

# reuse_audit_scope <ai dir> <repo-relative path> -> 0 for a file named
# exactly tech-spec.md under <ai dir>/features/, a sub-feature's included.
# A plans/ tree holds dated copies, and `old-tech-spec.md` or a tech-spec.md
# outside the aiDir (src/features/...) is not a feature's tech-spec (#165).
reuse_audit_scope() {
  case "$2" in
    "$1"/features/*/plans/*) return 1 ;;
    "$1"/features/*/tech-spec.md) return 0 ;;
  esac
  return 1
}

# reuse_audit_state <file> -> the part of the file the gate reads: the
# `## Reuse audit` (or ###) section, heading through the line before the
# next heading of its level or higher, plus every marker line. Two files
# with the same state would get the same verdict, so an edit that leaves it
# unchanged is never judged. Status 2 when its awk or grep failed: what it
# printed is then not the state.
reuse_audit_state() {
  local ln rc=0 failed=0
  [ -f "$1" ] || return 0
  ln=$(_heading_lineno "$1" "$REUSE_AUDIT_HEADING") || failed=1
  if [ -n "$ln" ]; then
    awk -v start="$ln" '
      NR == start { match($0, /^#+/); lvl = RLENGTH; print; next }
      NR > start { if ($0 ~ /^#+[ \t]/) { match($0, /^#+/); if (RLENGTH <= lvl) exit } print }' "$1" 2>/dev/null || failed=1
  fi
  grep -E "$REUSE_AUDIT_MARKER_RE" "$1" 2>/dev/null || rc=$?
  [ "$rc" -le 1 ] || failed=1
  [ "$failed" -eq 0 ] || return 2
}

# reuse_audit_issues <file> -> the diagnostics, one per line; nothing when
# the file carries a skip marker with a reason or a valid section: the
# heading, a table after it with at least one data row, four cells per row,
# Decision in {reuse, skip}, a Reason on every skip row. Status 2 when a
# command failed, here or in an assert_* helper (which then returns 2 or
# more, 1 being a failed assertion): a failed marker grep reads as no marker,
# and a failed row check prints no row.
reuse_audit_issues() {
  local file="$1" marker reason out="" rc=0 failed=0
  marker=$(grep -m1 -E "$REUSE_AUDIT_MARKER_RE" "$file" 2>/dev/null) || rc=$?
  if [ "$rc" -eq 0 ]; then
    reason=$(printf '%s' "$marker" | sed -E 's/.*myspec:reuse-audit[[:space:]]+skip:[[:space:]]*//; s/[[:space:]]*-->.*$//; s/[[:space:]]+$//') || failed=1
    [ -n "$reason" ] || printf 'the <!-- myspec:reuse-audit skip: ... --> marker needs a reason after "skip:"\n'
    [ "$failed" -eq 0 ] || return 2
    return 0
  fi
  [ "$rc" -le 1 ] || failed=1
  rc=0
  out=$(assert_section_present "$file" "$REUSE_AUDIT_HEADING") || rc=$?
  if [ "$rc" -eq 0 ]; then
    out=$(assert_table_after_heading "$file" "$REUSE_AUDIT_HEADING" 1) || rc=$?
  fi
  if [ "$rc" -eq 0 ]; then
    out=$(assert_reuse_audit_rows "$file" "$REUSE_AUDIT_HEADING") || rc=$?
  fi
  [ "$rc" -eq 0 ] || [ -z "$out" ] || printf '%s\n' "$out"
  [ "$rc" -le 1 ] || failed=1
  [ "$failed" -eq 0 ] || return 2
}

# reuse_audit_reason <path> <diagnostics> -> the reason. When every
# diagnostic is a row's, the section and its table exist: the reason names
# only those rows, not the how-to-add-a-section template (#412).
reuse_audit_reason() {
  if ! printf '%s\n' "$2" | grep -qvE '^row [0-9]+: '; then
    cat <<EOF
BLOCKED: $1 has invalid rows in its "## Reuse audit" table.

$2
Fix only these rows; the rest of the section is valid.
EOF
    return 0
  fi
  cat <<EOF
BLOCKED: $1 is missing a valid "## Reuse audit" section.

Every tech-spec must enumerate reuse candidates from the shared surfaces of
this project (see the topology file named in .myspec.json, or the shared
library/utility directories) before introducing new code. Add a
"### Reuse audit" section with a table:

| Candidate | Surface | Decision | Reason |
|-----------|---------|----------|--------|
| {existing component} | {shared surface} | reuse | matches need in REQ-12 |
| {existing helper} | {shared surface} | skip | needs multi-step state |

Decision must be "reuse" or "skip"; every "skip" row needs a Reason.

Findings:
$2
To opt this tech-spec out, put <!-- myspec:reuse-audit skip: <reason> --> in it; that counts as a skip decision for the whole document. A tech-spec written before this gate is not re-checked: only its creation and an edit that touches the section are.
EOF
}
