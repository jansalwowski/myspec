#!/usr/bin/env bash
# Function tests for lib/content-checks.sh (#263): the proposed content of a
# Write, Edit and MultiEdit (first occurrence, replace_all, an old_string the
# file lacks, trailing newlines kept, a create; one jq run, linear in the
# file under bash 3.2), the frontmatter region and
# issues, the reuse-audit state and issues with the per-file marker, the
# absolute-path findings and scope. The hooks and the Stop gate are tested
# end to end in hooks/tests/.
#
# Usage: content-checks.test.sh

set -uo pipefail

LIB=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
# shellcheck source=lib/hook-core.sh
. "$LIB/hook-core.sh"
# shellcheck source=lib/content-checks.sh
. "$LIB/content-checks.sh"

ROOT=$(cd "$(mktemp -d)" && pwd -P)
trap 'rm -rf "$ROOT"' EXIT

PASS=0
FAIL=0
ok()   { PASS=$((PASS + 1)); }
fail() { FAIL=$((FAIL + 1)); printf 'FAIL  %s\n' "$1" >&2; }
expect() {  # expect <want> <got> <desc>
  if [ "$1" = "$2" ]; then ok; else fail "$3 (want: $1; got: $2)"; fi
}

CUR="$ROOT/cur.md"
OUT="$ROOT/out.md"

# --- proposed_content ---------------------------------------------------------
printf 'a b a\nend\n' > "$CUR"
proposed_content '{"file_path":"x","content":"new\n"}' "$CUR" "$OUT"
expect write "$PROPOSED_KIND" "a Write is kind write"
expect "$(printf 'new\n' | od -c)" "$(od -c < "$OUT")" "a Write's content is written as is"

proposed_content '{"old_string":"a","new_string":"X"}' "$CUR" "$OUT"
expect edit "$PROPOSED_KIND" "an Edit is kind edit"
expect "X b a
end" "$(cat "$OUT")" "an Edit replaces the first occurrence"
expect "$(printf 'X b a\nend\n' | od -c)" "$(od -c < "$OUT")" "the trailing newline survives the round trip"

proposed_content '{"old_string":"a","new_string":"X","replace_all":true}' "$CUR" "$OUT"
expect "X b X
end" "$(cat "$OUT")" "replace_all replaces every occurrence"

proposed_content '{"old_string":"zzz","new_string":"X"}' "$CUR" "$OUT"
expect "a b a
end" "$(cat "$OUT")" "an old_string the file lacks leaves the content unchanged"

proposed_content '{"old_string":"a\nend","new_string":"a\nEND"}' "$CUR" "$OUT"
expect "a b a
END" "$(cat "$OUT")" "a multi-line old_string matches across lines"

proposed_content '{"old_string":"end\n","new_string":"end\n\n"}' "$CUR" "$OUT"
expect "$(printf 'a b a\nend\n\n' | od -c)" "$(od -c < "$OUT")" "trailing newlines in old and new strings are kept"

# shellcheck disable=SC2016 # the $1 is literal text inside the JSON string
proposed_content '{"old_string":"$1 & \\1","new_string":"[&]"}' "$CUR" "$OUT"
expect "a b a
end" "$(cat "$OUT")" "pattern characters in old_string are literal"
# shellcheck disable=SC2016 # literal $1 again
printf '$1 & \\1\n' > "$CUR"
# shellcheck disable=SC2016 # literal $1 again
proposed_content '{"old_string":"$1 & \\1","new_string":"[&] \\2"}' "$CUR" "$OUT"
expect '[&] \2' "$(cat "$OUT")" "pattern characters in new_string are literal"

printf 'a b a\nend\n' > "$CUR"
proposed_content '{"edits":[{"old_string":"a","new_string":"X"},{"old_string":"end","new_string":"END"}]}' "$CUR" "$OUT"
expect multi "$PROPOSED_KIND" "a MultiEdit is kind multi"
expect "X b a
END" "$(cat "$OUT")" "a MultiEdit applies its edits in order"

proposed_content '{"old_string":"","new_string":"made\n"}' "$ROOT/missing.md" "$OUT"
expect "made" "$(cat "$OUT")" "an empty old_string on a missing file creates the content"
proposed_content '{"old_string":"","new_string":"made\n"}' "$CUR" "$OUT"
expect "a b a
end" "$(cat "$OUT")" "an empty old_string on a non-empty file changes nothing"

# One jq run per call, however many edits (it was 3 per edit plus 2).
SHIM="$ROOT/shim"
mkdir -p "$SHIM"
REAL_JQ=$(command -v jq)
printf '#!/bin/sh\necho x >> "%s/jq.count"\nexec "%s" "$@"\n' "$ROOT" "$REAL_JQ" > "$SHIM/jq"
chmod +x "$SHIM/jq"
: > "$ROOT/jq.count"
PATH="$SHIM:$PATH" proposed_content '{"edits":[{"old_string":"a","new_string":"1"},{"old_string":"b","new_string":"2"},{"old_string":"end","new_string":"3"},{"old_string":"1","new_string":"4"},{"old_string":"2","new_string":"5"}]}' "$CUR" "$OUT"
expect "4 5 a
3" "$(cat "$OUT")" "a five-edit MultiEdit through the shim"
expect 2 "$(wc -l < "$ROOT/jq.count" | tr -d ' ')" "a MultiEdit costs two jq runs (the kind, the content), not 3n+2"

# Linear in the file under the bash the lib targets (macOS /bin/bash is 3.2,
# where ${content/old/new} on a 200 KB file took a minute; PR #274 review).
BIG="$ROOT/big.md"
awk 'BEGIN { printf "---\ntitle: Big\ncreated: 2026-01-01\n---\n"; for (i = 0; i < 3500; i++) printf "Lorem ipsum dolor sit amet, tempor incididunt ut labore %d\n", i }' > "$BIG"
SECS=0
/bin/bash -c '. "$1/hook-core.sh"; . "$1/content-checks.sh"
  proposed_content "{\"old_string\":\"tempor incididunt\",\"new_string\":\"TEMPOR\"}" "$2" "$3.first"
  proposed_content "{\"old_string\":\" \",\"new_string\":\"_\",\"replace_all\":true}" "$2" "$3.all"' _ "$LIB" "$BIG" "$OUT" &
PC=$!
while kill -0 "$PC" 2>/dev/null && [ "$SECS" -lt 10 ]; do sleep 1; SECS=$((SECS + 1)); done
if kill -0 "$PC" 2>/dev/null; then
  kill "$PC" 2>/dev/null
  fail "proposed_content on a $(wc -c < "$BIG" | tr -d ' ')-byte file takes under 10 s under /bin/bash"
else
  ok
  expect 1 "$(grep -c TEMPOR "$OUT.first")" "the large file's first occurrence is replaced, once"
  expect 0 "$(grep -c ' ' "$OUT.all")" "replace_all on the large file replaces every occurrence"
fi
wait "$PC" 2>/dev/null

proposed_content '{"file_path":"x"}' "$CUR" "$OUT" && fail "a call without content fails" || ok
proposed_content 'not json' "$CUR" "$OUT" && fail "unparseable input fails" || ok

# --- frontmatter --------------------------------------------------------------
printf -- '---\ntitle: T\nupdated: 2026-01-01\n---\nbody\n---\nmore\n' > "$CUR"
expect "---
title: T
updated: 2026-01-01
---" "$(frontmatter_region "$CUR")" "the region ends at the closing fence"
printf '# T\nbody\n' > "$CUR"
expect "" "$(frontmatter_region "$CUR")" "without a fence there is no region"
printf -- '---\ntitle: T\nnever closed\n' > "$CUR"
expect "---
title: T
never closed" "$(frontmatter_region "$CUR")" "an unclosed fence runs to the end"
expect "" "$(frontmatter_region "$ROOT/missing.md")" "a missing file has no region"

expect "" "$(printf -- '---\ntitle: T\nupdated: 2026-01-01\n---\n' > "$CUR"; frontmatter_issues "$CUR")" "valid frontmatter has no issues"
expect "missing frontmatter block entirely" "$(printf 'body\n' > "$CUR"; frontmatter_issues "$CUR")" "no fence at all"
expect "frontmatter must start on line 1 with '---' (a '---' block further down is not frontmatter)" "$(printf 'body\n---\ntitle: T\n---\n' > "$CUR"; frontmatter_issues "$CUR")" "a late block is not frontmatter"
printf -- '---\n---\n' > "$CUR"
expect "missing identity field: one of 'title', 'name', 'topic', 'id', 'type'
missing temporal field: one of 'updated', 'last_updated', 'created', 'started', 'date'" "$(frontmatter_issues "$CUR")" "an empty block reports both fields"
printf -- '---\ntitle: T\n' > "$CUR"
expect "frontmatter opened on line 1 is never closed with '---'
missing temporal field: one of 'updated', 'last_updated', 'created', 'started', 'date'" "$(frontmatter_issues "$CUR")" "an unclosed fence is reported with the fields it holds"
expect "Frontmatter issue in docs/a.md:
  - one
  - two
Fix the frontmatter before continuing (templates: .ai/.templates/)." "$(frontmatter_reason docs/a.md "one
two" .ai)" "the reason lists the issues and the templates"

frontmatter_scope .ai .ai/features/x/spec.md && ok || fail "an aiDir doc is in scope"
frontmatter_scope .ai .ai/ideas/x.md && fail "ideas/ is exempt" || ok
frontmatter_scope .ai .ai/playbooks/x.md && fail "playbooks/ is exempt" || ok
frontmatter_scope .ai docs/x.md && fail "a doc outside the aiDir is out" || ok
frontmatter_scope .ai .ai/features/x/seed.json && fail "a non-markdown aiDir file is out" || ok

# --- reuse audit --------------------------------------------------------------
SECTION='### Reuse audit

| Candidate | Surface | Decision | Reason |
|-----------|---------|----------|--------|
| Foo | lib | reuse | fits |'
printf '# T\n\n## Architecture\nx\n\n%s\n\n### Steps\n1. one\n' "$SECTION" > "$CUR"
expect "$SECTION" "$(reuse_audit_state "$CUR")" "the state is the section through the line before the next heading of its level"
printf '# T\n\n## Architecture\nx\n' > "$CUR"
expect "" "$(reuse_audit_state "$CUR")" "no section, no marker: empty state"
printf '# T\n<!-- myspec:reuse-audit skip: legacy -->\n## Architecture\nx\n' > "$CUR"
expect "<!-- myspec:reuse-audit skip: legacy -->" "$(reuse_audit_state "$CUR")" "the marker is part of the state"
expect "" "$(reuse_audit_issues "$CUR")" "a marker with a reason is valid"
printf '# T\n<!-- myspec:reuse-audit skip: -->\n' > "$CUR"
expect 'the <!-- myspec:reuse-audit skip: ... --> marker needs a reason after "skip:"' "$(reuse_audit_issues "$CUR")" "a marker without a reason is reported"
printf '# T\n\n%s\n' "$SECTION" > "$CUR"
expect "" "$(reuse_audit_issues "$CUR")" "a valid section passes"
printf '# T\n\n## Architecture\n' > "$CUR"
expect 'missing required section: "## Reuse audit" (or ### )' "$(reuse_audit_issues "$CUR")" "a missing section is reported"
printf '# T\n\n### Reuse audit\n\n| a | b | c | d |\n|---|---|---|---|\n| Foo | lib | skip | - |\n' > "$CUR"
expect "row 1: skip rows require a non-empty Reason" "$(reuse_audit_issues "$CUR")" "a skip row without a reason is reported"
printf '# T\n\n## Reuse audit\n\n| a | b | c | d |\n|---|---|---|---|\n| Foo | lib | reuse | - |\n| Bar | ui | extend | new size prop |\n' > "$CUR"
expect 'row 2: Decision must be reuse or skip, got "extend"; a component reused with changes is reuse, with the change in Reason' "$(reuse_audit_issues "$CUR")" "an extend row names the accepted spelling"
reuse_audit_scope .ai .ai/features/pay/tech-spec.md && ok || fail "a tech-spec is in scope"
reuse_audit_scope .ai .ai/features/pay/sub/tech-spec.md && ok || fail "a nested tech-spec is in scope"
reuse_audit_scope docs/ai docs/ai/features/pay/tech-spec.md && ok || fail "a tech-spec under a configured aiDir is in scope"
reuse_audit_scope .ai .ai/features/pay/spec.md && fail "a spec.md is out" || ok
# #165: only a file named tech-spec.md, under the aiDir, outside plans/.
for p in .ai/features/pay/old-tech-spec.md .ai/features/pay/draft-tech-spec.md \
    .ai/features/pay/plans/2026-01-01-tech-spec.md .ai/features/pay/plans/tech-spec.md \
    src/features/login/tech-spec.md src/features/login/a-tech-spec.md docs/ai/features/pay/tech-spec.md; do
  reuse_audit_scope .ai "$p" && fail "$p is out of scope" || ok
done
expect_in() { case "$2" in *"$1"*) ok ;; *) fail "$3" ;; esac; }
expect_in 'BLOCKED: x/tech-spec.md is missing a valid "## Reuse audit" section.' "$(reuse_audit_reason x/tech-spec.md diag)" "the reason opens with the friction-scan line"
expect_in "myspec:reuse-audit skip: <reason>" "$(reuse_audit_reason x/tech-spec.md diag)" "the reason names the marker"
# #412: when only rows are wrong, the section exists; the reason names the
# rows and leaves out the add-a-section template.
ROWS_REASON=$(reuse_audit_reason x/tech-spec.md 'row 2: Decision must be reuse or skip, got "extend"')
expect_in 'BLOCKED: x/tech-spec.md has invalid rows in its "## Reuse audit" table.' "$ROWS_REASON" "a row-only finding opens with the row line"
expect_in 'row 2: Decision must be reuse or skip' "$ROWS_REASON" "a row-only reason carries the finding"
case "$ROWS_REASON" in *'is missing a valid'*|*'| Candidate |'*) fail "a row-only reason drops the missing-section opener and the template" ;; *) ok ;; esac
case "$(reuse_audit_reason x/tech-spec.md "$(printf 'row 1: expected 4 columns, found 3: x\nsection "Reuse audit" has no data rows')")" in
  *'is missing a valid'*) ok ;; *) fail "a section-level finding keeps the full reason" ;;
esac

# --- absolute paths -----------------------------------------------------------
printf 'see /Users/alice/x and /home/bob/y\nrel home/HomeFoo.vue\n-Users-alice-work\n' > "$CUR"
# The shapes match the home segment (what identifies the author); the rest
# of the path is the agent's to read in the file.
expect "1	/Users/alice
1	/home/bob
3	-Users-alice-work" "$(absolute_path_findings "$CUR")" "findings carry the line and the stripped match"
printf 'clean\n' > "$CUR"
expect "" "$(absolute_path_findings "$CUR")" "a clean file has no findings"
# The root of a file:// URL is one; the path of an https URL is not.
printf '%s\n' '[a](file:///Users/alice/x)' 'file://localhost/home/bob/y' 'https://example.com/home/Foo' > "$CUR"
expect "1	/Users/alice
2	/home/bob" "$(absolute_path_findings "$CUR")" "a file:// URL is found, stripped of its scheme and host"
# The encoded forms need a left boundary (#325): a flag, a branch name or a
# kebab-case word holding `-home-` is not one; after `/`, a space, a quote or a
# backtick it is, reported without the boundary character.
printf 'run --home-dir x\nfeat/remove-home-tab\nnav-home-link\n' > "$CUR"
expect "" "$(absolute_path_findings "$CUR")" "a -home- inside a word, flag or branch name is no finding"
printf '%s\n' 'projects/-Users-alice-proj' 'see -home-bob-x' '"-Users-a-b"' "\`-Users-c-d\`" > "$CUR"
expect "1	-Users-alice-proj
2	-home-bob-x
3	-Users-a-b
4	-Users-c-d" "$(absolute_path_findings "$CUR")" "an encoded form after a boundary is found and stripped of it"
expect "replace with <repo_root>/src/a.ts" "$(absolute_path_hint /r/src/a.ts /r)" "a repo-internal path suggests <repo_root>"
expect "replace with <repo_root>" "$(absolute_path_hint /r /r)" "the root itself suggests <repo_root>"
expect "replace with <config_dir>/projects/<encoded_cwd>/memory" "$(HOME=/Users/h absolute_path_hint /Users/h/.claude-personal/projects/-Users-h-proj/memory /r)" "a ~/.claude-personal memory path suggests <config_dir>"
# #161: the default store is ~/.claude/projects, and CLAUDE_CONFIG_DIR moves it.
expect "replace with <config_dir>/projects/<encoded_cwd>/memory/a.md" "$(HOME=/Users/h CLAUDE_CONFIG_DIR='' absolute_path_hint /Users/h/.claude/projects/-Users-h-proj/memory/a.md /r)" "a ~/.claude memory path suggests <config_dir>"
expect "replace with <config_dir>/projects/<encoded_cwd>/memory" "$(HOME=/Users/h CLAUDE_CONFIG_DIR=/opt/cc/ absolute_path_hint /opt/cc/projects/-Users-h-proj/memory /r)" "a CLAUDE_CONFIG_DIR memory path suggests <config_dir>"
case "$(HOME=/Users/h CLAUDE_CONFIG_DIR='' absolute_path_hint /Users/h/.claudex/projects/p /r)" in "use <repo_root>"*) ok ;; *) fail "a look-alike config dir gets the generic hint" ;; esac
R=$(absolute_paths_reason "the content proposed for" docs/a.md /r "line 2	/r/src/a.ts
")
expect_in "BLOCKED: the content proposed for docs/a.md contains absolute homedir paths" "$R" "the reason opens with the subject and the signature"
expect_in "  line 2: /r/src/a.ts" "$R" "the reason lists the finding"
expect_in "→ replace with <repo_root>/src/a.ts" "$R" "the reason carries the hint"

REPO="$ROOT/repo"
mkdir -p "$REPO"
git init -q -b main "$REPO"
printf '{"aiDir":"ai"}\n' > "$REPO/.myspec.json"
printf 'ignored/\n' > "$REPO/.gitignore"
absolute_paths_scope "$REPO" README.md && ok || fail "a doc at the root is in scope"
absolute_paths_scope "$REPO" ai/x.json && ok || fail "a file under the aiDir is in scope"
absolute_paths_scope "$REPO" .claude/x.sh && ok || fail "a file under .claude/ is in scope"
absolute_paths_scope "$REPO" docs/x.html && ok || fail "a file under docs/ is in scope"
absolute_paths_scope "$REPO" src/a.ts && fail "app code is out" || ok
absolute_paths_scope "$REPO" ignored/x.md && fail "a gitignored file is out" || ok
absolute_paths_scope "$REPO" .git/x.md && fail ".git/ is out" || ok
absolute_paths_scope "$REPO" lib/content-checks.sh && fail "the lib defining the shapes is out" || ok
printf '{}\n' > "$REPO/.myspec.json"
absolute_paths_scope "$REPO" .ai/x.json && ok || fail "no aiDir configured means .ai"
rm -f "$REPO/.myspec.json"
absolute_paths_scope "$REPO" .ai/x.json && fail "no .myspec.json means no aiDir tree" || ok

# --- a check whose own command failed says so, apart from "no finding" ------------
# Status 2 is "could not judge": the Stop gate recorded such a pass as judged
# clean and never looked at the file again.
# shellcheck source=lib/tests/failing-tool.sh
. "$LIB/tests/failing-tool.sh"
failing() { failing_tool "$ROOT/$1" "$2" "$3"; }
# with <dir> <function> <file> -> ST, the function's status with $ROOT/<dir>
# first on PATH, and GOT, what it printed.
with() {
  ST=0
  GOT=$(PATH="$ROOT/$1:$PATH" "$2" "$3") || ST=$?
}
failing f-paths grep 'A-Za-z0-9._/-'
failing f-region awk 'NR == 1 { if ('
failing f-head head '-n'
failing f-fence grep '^---'
failing f-fm awk 'closed = 1'
failing f-identity grep '^(title'
failing f-temporal grep '^(updated'
failing f-marker grep 'myspec:reuse-audit'
failing f-sed sed 'myspec:reuse-audit'
failing f-heading awk 'tolower(h)'
failing f-table awk 'intable'
failing f-count grep '-c'
failing f-rows awk 'function trim'

printf 'see /Users/alice/work\n' > "$CUR"
with f-paths absolute_path_findings "$CUR"
expect "2:" "$ST:$GOT" "absolute_path_findings: a failed grep is status 2, not a clean file"
with none absolute_path_findings "$CUR"
expect "0:1	/Users/alice" "$ST:$GOT" "absolute_path_findings: a finding is status 0"
printf 'clean\n' > "$CUR"
with none absolute_path_findings "$CUR"
expect "0:" "$ST:$GOT" "absolute_path_findings: no match (grep exits 1) is status 0"
for i in 1 2 3 4 5 6 7 8 9 10 11 12; do printf 'a /Users/u%s/x b /home/h%s/y\n' "$i" "$i"; done > "$CUR"
with none absolute_path_findings "$CUR"
expect "0:10:5	/home/h5" "$ST:$(printf '%s\n' "$GOT" | wc -l | tr -d ' '):$(printf '%s\n' "$GOT" | tail -1)" "absolute_path_findings: the first ten matches, two to a line"

printf -- '---\ntitle: T\nupdated: 2026-01-01\n---\nbody\n' > "$CUR"
with f-region frontmatter_region "$CUR"
expect "2:" "$ST:$GOT" "frontmatter_region: a failed awk is status 2, not a doc without a region"
with none frontmatter_region "$CUR"
expect 0 "$ST" "frontmatter_region: status 0 when awk ran"
with f-region frontmatter_region "$ROOT/missing.md"
expect "0:" "$ST:$GOT" "frontmatter_region: a missing file has no region and runs nothing"

for d in f-head f-fence f-fm f-identity f-temporal; do
  with "$d" frontmatter_issues "$CUR"
  expect 2 "$ST" "frontmatter_issues: a failed command is status 2 ($d)"
done
with none frontmatter_issues "$CUR"
expect "0:" "$ST:$GOT" "frontmatter_issues: valid frontmatter is status 0"
printf -- '---\ntitle: T\nupdated: 2026-01-01\n' > "$CUR"
with none frontmatter_issues "$CUR"
expect "0:frontmatter opened on line 1 is never closed with '---'" "$ST:$GOT" "frontmatter_issues: an unclosed fence (the awk program's own exit 3) is a finding, status 0"
printf 'body\n' > "$CUR"
with none frontmatter_issues "$CUR"
expect "0:missing frontmatter block entirely" "$ST:$GOT" "frontmatter_issues: no fence (grep exits 1) is a finding, status 0"

printf '# T\n<!-- myspec:reuse-audit skip: nothing shared -->\n' > "$CUR"
for d in f-marker f-sed; do
  with "$d" reuse_audit_issues "$CUR"
  expect 2 "$ST" "reuse_audit_issues: a failed command on a marker is status 2 ($d)"
done
with none reuse_audit_issues "$CUR"
expect "0:" "$ST:$GOT" "reuse_audit_issues: a marker with a reason is status 0"
printf '# T\n\n## Reuse audit\n\n| Candidate | Surface | Decision | Reason |\n|---|---|---|---|\n| a | b | maybe | c |\n' > "$CUR"
for d in f-heading f-table f-count f-rows; do
  with "$d" reuse_audit_issues "$CUR"
  expect 2 "$ST" "reuse_audit_issues: a failed command in a section check is status 2 ($d)"
done
with f-rows reuse_audit_issues "$CUR"
expect "2:" "$ST:$GOT" "reuse_audit_issues: a failed row check prints no row and is not a pass"
with none reuse_audit_issues "$CUR"
expect '0:row 1: Decision must be reuse or skip, got "maybe"; a component reused with changes is reuse, with the change in Reason' "$ST:$GOT" "reuse_audit_issues: a bad row is a finding, status 0"
# $() strips the newline the bug printed, so count the bytes in the pipe.
N=$(PATH="$ROOT/f-rows:$PATH" reuse_audit_issues "$CUR" | wc -c | tr -d ' ')
expect 0 "$N" "reuse_audit_issues: a failed check that printed nothing prints no blank line"
printf '# T\n\n## Reuse audit\n\n| a | b | reuse | c |\n' > "$CUR"
with f-heading reuse_audit_state "$CUR"
expect 2 "$ST" "reuse_audit_state: a failed heading awk is status 2, not a file without the section"
with f-marker reuse_audit_state "$CUR"
expect 2 "$ST" "reuse_audit_state: a failed marker grep is status 2"
with none reuse_audit_state "$CUR"
expect 0 "$ST" "reuse_audit_state: status 0 when its commands ran, no marker included"
printf '# T\n' > "$CUR"
with none reuse_audit_issues "$CUR"
expect '0:missing required section: "## Reuse audit" (or ### )' "$ST:$GOT" "reuse_audit_issues: a missing section (assert status 1) is a finding, status 0"

printf '\n%d passed, %d failed\n' "$PASS" "$FAIL"
[ "$FAIL" -eq 0 ]
