#!/usr/bin/env bash
# Regression fixture for scripts/lint-skills.mjs.
#
# The linter runs on every commit through .githooks/pre-commit, so each rule
# has to earn its place twice: it fires on the defect it exists for, and it
# stays quiet on the look-alikes real skills contain (sibling names that are
# prefixes of other names, pointers inside code fences, placeholder links,
# manual-only stubs). Every rule below gets one violating and one clean
# fixture, and the real repo has to lint clean.
#
# Usage: lint-skills.test.sh [path-to-script]

set -uo pipefail

HERE=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
REPO_ROOT=$(cd "$HERE/../.." && pwd)
SCRIPT="${1:-$REPO_ROOT/scripts/lint-skills.mjs}"
[ -f "$SCRIPT" ] || { echo "FATAL: script not found: $SCRIPT" >&2; exit 1; }

TMP=$(cd "$(mktemp -d)" && pwd -P)
trap 'rm -rf "$TMP"' EXIT

PASS=0
FAIL=0
ok()   { PASS=$((PASS + 1)); }
fail() { FAIL=$((FAIL + 1)); printf 'FAIL  %s\n' "$1" >&2; }
expect_line()    { if grep -Eq -- "$1" <<<"$OUTPUT"; then ok; else fail "$2 (no line matching: $1)"; fi; }
expect_no_line() { if grep -Eq -- "$1" <<<"$OUTPUT"; then fail "$2 (unexpected line matching: $1)"; else ok; fi; }
expect_exit()    { if [ "$STATUS" -eq "$1" ]; then ok; else fail "$2 (exit $STATUS, want $1)"; fi; }
run() { OUTPUT=$(cd "$FIX" && node "$SCRIPT" --root "$FIX" "$@" 2>&1); STATUS=$?; [ -z "${DEBUG:-}" ] || printf "%s\n" "$OUTPUT" >&2; }

# fresh: start an empty fixture repo. skill <dir>: write stdin to its SKILL.md.
N=0
fresh() { N=$((N + 1)); FIX="$TMP/fx$N"; mkdir -p "$FIX/skills"; }
skill() { mkdir -p "$FIX/skills/$1"; cat > "$FIX/skills/$1/SKILL.md"; }

GOOD='description: "Use when a demo needs linting. Keywords: demo. Do NOT use for real work."'

# A body that satisfies every body rule, reused by the frontmatter cases.
body() {
  cat <<'MD'

# Demo

## Workflow

### Step 1: Read

Read things. If nothing is there, skip to Step 2.

### Step 2: Write

Write things.
MD
}

# ── clean baseline ──────────────────────────────────────────────────────────
fresh
{ printf -- '---\nname: demo\n%s\n---\n' "$GOOD"; body; } | skill demo
run
expect_exit 0 "a clean skill exits 0"
expect_line "1 file\(s\), 0 error\(s\), 0 warning\(s\)" "a clean skill reports no findings"

# ── FM-MISSING ──────────────────────────────────────────────────────────────
fresh
body | skill demo
run
expect_exit 1 "no frontmatter exits 1"
expect_line "^skills/demo/SKILL\.md:1: FM-MISSING " "no frontmatter is FM-MISSING at line 1"

fresh
{ printf -- '---\nname: demo\n%s\n' "$GOOD"; body; } | skill demo
run
expect_line "FM-MISSING .*never closed" "unclosed frontmatter is FM-MISSING"

fresh
{ printf -- '\xef\xbb\xbf---  \nname: demo\n%s\n--- \t\n' "$GOOD"; body; } | skill demo
run
expect_exit 0 "a BOM and trailing whitespace on the --- fences are tolerated"
expect_no_line "FM-" "BOM / fence whitespace raise no frontmatter finding"

# ── FM-UNKNOWN-KEY (ced9dba, 4f189a8) ───────────────────────────────────────
fresh
{ printf -- '---\nname: demo\n%s\nload_when: [path_matches]\nupdated: 2026-01-01\nfoo: bar\n---\n' "$GOOD"; body; } | skill demo
run
expect_exit 1 "unknown keys exit 1"
expect_line "SKILL\.md:4: FM-UNKNOWN-KEY .*load_when.*paths:" "load_when is rejected and points at paths:"
expect_line "SKILL\.md:5: FM-UNKNOWN-KEY .*updated" "updated is rejected"
expect_line "SKILL\.md:6: FM-UNKNOWN-KEY .*foo.*allowlist" "an arbitrary key is rejected"

fresh
{ printf -- '---\nname: demo\n%s\nallowed-tools: [Read, Grep]\ntags: [a, b]\nargument-hint: "<x>"\nwhen_to_use: "short"\ndependencies:\n  packages:\n    - left-pad\n  paths:\n    - src/app.ts\n---\n' "$GOOD"; body; } | skill demo
run
expect_exit 0 "allowlisted keys (spec, Claude Code, convention tiers) pass"
expect_no_line "FM-" "allowlisted keys raise nothing"

# ── NAME-MISSING / NAME-FORMAT / NAME-MISMATCH ──────────────────────────────
fresh
{ printf -- '---\n%s\n---\n' "$GOOD"; body; } | skill demo
run
expect_line "NAME-MISSING" "missing name is reported"

fresh
{ printf -- '---\nname: Demo--x\n%s\n---\n' "$GOOD"; body; } | skill Demo--x
run
expect_line "SKILL\.md:2: NAME-FORMAT " "uppercase / doubled hyphen name is NAME-FORMAT"
expect_no_line "NAME-MISMATCH" "a bad name matching its directory is not also a mismatch"

fresh
{ printf -- '---\nname: claude-helper\n%s\n---\n' "$GOOD"; body; } | skill claude-helper
run
expect_line "NAME-FORMAT .*reserved" "reserved word in name is NAME-FORMAT"

fresh
{ printf -- '---\nname: other\n%s\n---\n' "$GOOD"; body; } | skill demo
run
expect_exit 1 "name/directory mismatch exits 1"
expect_line "SKILL\.md:2: NAME-MISMATCH .*other.*demo" "name/directory mismatch is reported"

fresh
{ printf -- '---\nname: "demo"\n%s\n---\n' "$GOOD"; body; } | skill demo
run
expect_exit 0 "a quoted name equal to the directory passes"

# ── INVOCATION-NONE ─────────────────────────────────────────────────────────
fresh
{ printf -- '---\nname: demo\ndescription: "Retired."\ndisable-model-invocation: true\nuser-invocable: false\n---\n'; body; } | skill demo
run
expect_line "SKILL\.md:5: INVOCATION-NONE " "invocable-by-nobody is reported"

fresh
{ printf -- '---\nname: demo\ndescription: "Retired in 2.0 — renamed."\ndisable-model-invocation: true\nallowed-tools: [Read]\n---\n'; body; } | skill demo
run
expect_exit 0 "a manual-only stub passes without Use-when or Do-NOT"

# ── DESC-MISSING / DESC-LENGTH ──────────────────────────────────────────────
fresh
{ printf -- '---\nname: demo\ndescription: ""\n---\n'; body; } | skill demo
run
expect_line "DESC-MISSING" "empty description is reported"

# DESC-CAP: the repo cap is 250 (the 2.0 description diet set 350, #264; 3.12
# lowered it), not the spec's 1,024: 251 chars must fail, 250 must pass, and a 400-char description
# that the spec would allow must fail too.
LONG="Use when $(printf 'x%.0s' $(seq 1 1020)). Do NOT use for y."
fresh
{ printf -- '---\nname: demo\ndescription: "%s"\n---\n' "$LONG"; body; } | skill demo
run
expect_exit 1 "an over-cap description exits 1"
expect_line "DESC-CAP .*is 1048 chars; the cap is 250" "an over-cap description is reported with the 250 cap"

SPEC_OK="Use when $(printf 'x%.0s' $(seq 1 372)). Do NOT use for y."
fresh
{ printf -- '---\nname: demo\ndescription: "%s"\n---\n' "$SPEC_OK"; body; } | skill demo
run
expect_exit 1 "a description under the spec's 1024 but over 250 exits 1 (len ${#SPEC_OK})"
expect_line "DESC-CAP .*is 400 chars; the cap is 250" "the 400-char description is reported against the 250 cap"

OVER="Use when $(printf 'x%.0s' $(seq 1 223)). Do NOT use for y."
fresh
{ printf -- '---\nname: demo\ndescription: "%s"\n---\n' "$OVER"; body; } | skill demo
run
expect_exit 1 "a description of 251 chars exits 1 (len ${#OVER})"
expect_line "DESC-CAP .*is 251 chars; the cap is 250" "a 251-char description is reported"

AT="Use when $(printf 'x%.0s' $(seq 1 222)). Do NOT use for y."
fresh
{ printf -- '---\nname: demo\ndescription: "%s"\n---\n' "$AT"; body; } | skill demo
run
expect_exit 0 "a description of exactly 250 chars passes (len ${#AT})"
expect_no_line "DESC-CAP" "a description of exactly 250 chars raises no DESC-CAP"

# code-review is exempt from DESC-CAP until #258 removes it — only from the
# cap: the listing truncation still applies to it. No other skill is exempt.
WTU="$(printf 'w%.0s' $(seq 1 1300))"
fresh
{ printf -- '---\nname: code-review\ndescription: "%s spec.md (feature-spec-review), tech-spec.md (feature-tech-spec-review), SKILL.md (skill-verify)."\nwhen_to_use: "%s"\n---\n' "$SPEC_OK" "$WTU"; body; } | skill code-review
run
expect_no_line "DESC-CAP" "code-review is exempt from DESC-CAP (EXEMPT, #258)"
expect_line "DESC-LENGTH .*when_to_use.*1536" "code-review is not exempt from the listing truncation"
fresh
{ printf -- '---\nname: doctor\ndescription: "%s (code-review), (feature-verify), (skill-verify)."\n---\n' "$SPEC_OK"; body; } | skill doctor
run
expect_line "DESC-CAP .*the cap is 250" "the exemption is per skill: doctor over the cap is reported"

# Repo-local maintainer skills (.claude/skills/) never enter a consumer's
# listing, so the cap skips them; the listing truncation does not.
fresh
mkdir -p "$FIX/.claude/skills/triage"
{ printf -- '---\nname: triage\ndescription: "%s"\n---\n' "$SPEC_OK"; body; } > "$FIX/.claude/skills/triage/SKILL.md"
run --files .claude/skills/triage/SKILL.md
expect_exit 0 "a .claude/skills skill over 250 passes"
expect_no_line "DESC-CAP" "a .claude/skills skill is not reported against the cap"
{ printf -- '---\nname: triage\ndescription: "%s"\nwhen_to_use: "%s"\n---\n' "$SPEC_OK" "$WTU"; body; } > "$FIX/.claude/skills/triage/SKILL.md"
run --files .claude/skills/triage/SKILL.md
expect_line "DESC-LENGTH .*when_to_use.*1536" "a .claude/skills skill over the listing truncation is still reported"

fresh
{ printf -- '---\nname: demo\ndescription: "%s"\nwhen_to_use: "%s"\n---\n' "$AT" "$WTU"; body; } | skill demo
run
expect_line "DESC-LENGTH .*when_to_use.*1536" "description + when_to_use over the listing cap is reported"

# ── DESC-TOTAL ──────────────────────────────────────────────────────────────
# All model-invocable descriptions together are capped at 8,000 chars: 33
# skills at 245 chars (8,085) fail, 32 (7,840) pass. A manual-only skill's
# description is not in the listing, so it does not count, and a --files run
# sees only some skills, so it never reports the total.
D245="Use when $(printf 'x%.0s' $(seq 1 217)). Do NOT use for y."
fresh
for i in $(seq 1 33); do { printf -- '---\nname: s%s\ndescription: "%s"\n---\n' "$i" "$D245"; body; } | skill "s$i"; done
run
expect_exit 1 "33 descriptions of 245 chars exceed the total (len ${#D245})"
expect_line "^skills:1: DESC-TOTAL .*33 model-invocable descriptions total 8085 chars; the cap is 8000" "the total is reported once, on skills/"
run --files skills/s1/SKILL.md
expect_no_line "DESC-TOTAL" "a --files run does not report the total"
{ printf -- '---\nname: s33\ndescription: "%s"\ndisable-model-invocation: true\n---\n' "$D245"; body; } | skill s33
run
expect_exit 0 "a manual-only skill does not count toward the total"
expect_no_line "DESC-TOTAL" "32 model-invocable descriptions of 245 chars stay under the total"

# ── DESC-USE-WHEN (d60997b) ─────────────────────────────────────────────────
fresh
{ printf -- '---\nname: demo\ndescription: "Use to lint demos. Do NOT use for real work."\n---\n'; body; } | skill demo
run
expect_exit 1 "a model-invocable description not opening Use-when exits 1"
expect_line "SKILL\.md:3: DESC-USE-WHEN " "Use-to opening is DESC-USE-WHEN"

fresh
{ printf -- '---\nname: demo\ndescription: >\n  Use when a demo needs linting.\n  Do NOT use for real work.\n---\n'; body; } | skill demo
run
expect_exit 0 "a folded block-scalar description that opens Use-when passes"

fresh
{ printf -- '---\nname: demo\ndescription: "Use when a demo needs linting,\n  over two lines. Do NOT use for real work."\n---\n'; body; } | skill demo
run
expect_exit 0 "a multi-line double-quoted description parses and passes"

# ── DESC-WORKFLOW (886a3ab) — warning only ──────────────────────────────────
fresh
{ printf -- '---\nname: demo\ndescription: "Use when a demo is ready. Analyzes the code, then generates a report. Do NOT use for real work."\n---\n'; body; } | skill demo
run
expect_line "DESC-WORKFLOW warning:" "a workflow-summary description warns"
expect_exit 0 "DESC-WORKFLOW is a warning and does not fail the run"

# ── DESC-DO-NOT (d60997b) ───────────────────────────────────────────────────
fresh
{ printf -- '---\nname: demo\ndescription: "Use when a demo needs linting."\n---\n'; body; } | skill demo
run
expect_exit 1 "a model-invocable description with no Do-NOT clause exits 1"
expect_line "DESC-DO-NOT .*no \"Do NOT" "missing Do-NOT clause is reported"

fresh
{ printf -- '---\nname: feature-spec-sync\ndescription: "Use when docs drifted. Do NOT use for topology (backbone-sync)."\n---\n'; body; } | skill feature-spec-sync
run
expect_exit 1 "a sibling dropped from the Do-NOT clause exits 1"
expect_line "DESC-DO-NOT .*feature-status-audit" "the dropped sibling is named"
expect_no_line "DESC-DO-NOT .*backbone-sync" "kept siblings are not reported"

fresh
{ printf -- '---\nname: feature-spec\ndescription: "Use when starting a feature. Do NOT use for tech design (feature-tech-spec-review)."\n---\n'; body; } | skill feature-spec
run
expect_line "DESC-DO-NOT .*feature-tech-spec" "a longer name containing the sibling does not count as naming it"

fresh
{ printf -- '---\nname: feature-spec-sync\ndescription: "Use when docs drifted (not feature-status-audit). Do NOT use for topology (backbone-sync)."\n---\n'; body; } | skill feature-spec-sync
run
expect_line "DESC-DO-NOT .*feature-status-audit" "a sibling named before the Do-NOT clause does not count"

fresh
{ printf -- '---\nname: feature-spec-sync\ndescription: "Use when docs drifted. Do NOT use for topology (backbone-sync) or the manifest (feature-status-audit)."\n---\n'; body; } | skill feature-spec-sync
run
expect_exit 0 "a Do-NOT clause naming every sibling passes"

fresh
{ printf -- '---\nname: feature-spec\ndescription: "Use when starting a feature. Do not use for tech design (feature-tech-spec)."\n---\n'; body; } | skill feature-spec
run
expect_exit 0 "a lower-case \"Do not use\" clause naming the sibling passes"

fresh
{ printf -- '---\nname: feature-spec\ndescription: "Use when starting a feature. Do not use for tech design."\n---\n'; body; } | skill feature-spec
run
expect_line "DESC-DO-NOT .*no longer names .*feature-tech-spec" "a lower-case clause still has to name the sibling"

# ── DEP-PLUGIN-PATH (AGENTS.md, v1.20.0) ────────────────────────────────────
fresh
mkdir -p "$FIX/skills/demo/references" "$FIX/src"
touch "$FIX/src/app.ts"
{ printf -- '---\nname: demo\n%s\ndependencies:\n  paths:\n    - src/app.ts\n    - skills/demo/references\n    - skills/not-here/x.md\n---\n' "$GOOD"; body; } | skill demo
run
expect_exit 1 "a plugin-internal dependency path exits 1"
expect_line "SKILL\.md:7: DEP-PLUGIN-PATH .*skills/demo/references" "the plugin-internal path is reported on its own line"
expect_no_line "DEP-PLUGIN-PATH .*src/app\.ts" "a consumer path is not reported"
expect_no_line "DEP-PLUGIN-PATH .*not-here" "a path that does not exist in the plugin is not reported"

fresh
{ printf -- '---\nname: demo\n%s\ndependencies:\n  paths: [src/app.ts]\n---\n' "$GOOD"; body; } | skill demo
run
expect_exit 0 "an inline-list consumer dependency passes"

# ── STEP-REF (a3562ed) ──────────────────────────────────────────────────────
fresh
{ printf -- '---\nname: demo\n%s\n---\n' "$GOOD"; cat <<'MD'

# Demo

All gates pass → proceed to Workflow Step 0.

## Workflow

### Step 1: Read

If empty, skip to step 9. For the fields, see Step 7.

### Step 2: Write
MD
} | skill demo
run
expect_exit 1 "dangling step pointers exit 1"
expect_line "SKILL\.md:8: STEP-REF .*proceed to Workflow Step 0" "a gate exit past a removed Step 0 is reported (a3562ed)"
expect_line "SKILL\.md:14: STEP-REF .*skip to step 9" "skip-to a missing step is reported"
expect_line "SKILL\.md:14: STEP-REF .*see Step 7" "see a missing step is reported"

fresh
{ printf -- '---\nname: demo\n%s\n---\n' "$GOOD"; cat <<'MD'

# Demo

All gates pass → proceed to Workflow Step 0.

## Workflow

### Step 0: Choose mode

Go to Step 4b when done, or continue to Step 4.5; see Step 3.

1. **Numbered** item one
2. **Numbered** item two
3. **Numbered** item three

#### 5. Heading-numbered step

If done, skip to step 5. The task's Step 9 answers come from the plan.
Also see memory-create Step 8 and the `skip to step 42` example.

```
When the template says "go to Step 99", that is the output's own step.
```

### Step 4b: Checkpoint
### Step 4.5: Coverage
MD
} | skill demo
run
expect_exit 0 "pointers resolving to headings, sub-steps, numbered items, or unchecked contexts pass"
expect_no_line "STEP-REF" "no STEP-REF on bare mentions, other skills' steps, inline code, or fenced code"

fresh
{ printf -- '---\nname: demo\n%s\n---\n' "$GOOD"; cat <<'MD'

# Demo

### Step 1: Only step

For the fields, see Step 4 of /myspec:memory-create.
Then proceed to Step 3 in feature-implement, or return to step 3 of the installer wizard.
Sub-steps too: see Step 4.5 of the plan template, and go to Step 7b from the other doc.
But see Step 9. and skip to Step 12 — these are ours and missing.
MD
} | skill demo
run
expect_no_line "STEP-REF .*Step (4|3|4\.5|7b)\"" "pointers qualified with of/in/from another document are not checked"
expect_line "SKILL\.md:13: STEP-REF .*see Step 9\"" "an unqualified pointer on the same text is still checked"
expect_line "SKILL\.md:13: STEP-REF .*skip to Step 12\"" "a multi-digit pointer is checked whole"

# ── LINK-DEAD / LINK-ANCHOR ─────────────────────────────────────────────────
fresh
mkdir -p "$FIX/skills/_shared" "$FIX/skills/demo/references"
printf '# Shared\n\n## Real Section\n' > "$FIX/skills/_shared/helper.md"
printf '# Ref\n' > "$FIX/skills/demo/references/ref.md"
{ printf -- '---\nname: demo\n%s\n---\n' "$GOOD"; cat <<'MD'

# Demo

## Hard Rules

Read [helper](../_shared/helper.md), [ref](references/ref.md), [section](../_shared/helper.md#real-section) and [rules](#hard-rules).
Placeholders are template output: [x](./{sub}/spec.md), [y](plans/<name>.md), [z]($DIR/a.md), [w](…).
External: [docs](https://example.com/a/b/c.md), [mail](mailto:a@b.c).

```markdown
[inside fence](gone-in-fence.md)
```
Inline code `[not a link](gone-inline.md)` is not a link.
MD
} | skill demo
run
expect_exit 0 "resolving, placeholder, external and fenced links pass"
expect_no_line "LINK-" "no LINK finding on valid or skipped links"

# Anchors are GitHub slugs of the raw heading: inline code keeps its text.
fresh
mkdir -p "$FIX/skills/demo/references"
printf '# Ref\n\n## Using `plan.md` templates\n' > "$FIX/skills/demo/references/ref.md"
{ printf -- '---\nname: demo\n%s\n---\n' "$GOOD"; cat <<'MD'

# Demo

### Step 3: Update `spec.md`
## _Draft_ rules
## Café au lait
## Repeat
## Repeat
## snake_case_name

Links: [a](#step-3-update-specmd) [b](#_draft_-rules) [c](#draft-rules) [d](#caf%C3%A9-au-lait)
[e](#repeat-1) [f](#snake_case_name) [g](references/ref.md#using-planmd-templates)
MD
} | skill demo
run
expect_exit 0 "anchors to headings with inline code, emphasis, accents, duplicates and underscores pass"
expect_no_line "LINK-ANCHOR" "no LINK-ANCHOR false positive on GitHub-slugged headings"

fresh
mkdir -p "$FIX/skills/_shared"
printf '# Shared\n' > "$FIX/skills/_shared/helper.md"
{ printf -- '---\nname: demo\n%s\n---\n' "$GOOD"; cat <<'MD'

# Demo

## Rules

See [gone](../_shared/autopilot.md) and [ref](references/missing.md).
See [guards](#hard-guards) and [section](../_shared/helper.md#no-such-section).
MD
} | skill demo
run
expect_exit 1 "dead links exit 1"
expect_line "SKILL\.md:10: LINK-DEAD .*\.\./_shared/autopilot\.md" "a dead ../_shared link is reported"
expect_line "SKILL\.md:10: LINK-DEAD .*references/missing\.md" "a dead references/ link is reported"
expect_line "SKILL\.md:11: LINK-ANCHOR .*#hard-guards" "an anchor to a renamed heading is reported"
expect_line "SKILL\.md:11: LINK-ANCHOR .*no-such-section" "a cross-file anchor with no heading is reported"

# ── SIZE-BUDGET — warning only ──────────────────────────────────────────────
fresh
{ printf -- '---\nname: demo\n%s\n---\n' "$GOOD"; body; for _ in $(seq 1 520); do echo "Line of text."; done; } | skill demo
run
expect_line "SIZE-BUDGET warning: .*lines" "a body over 500 lines warns"
expect_exit 0 "SIZE-BUDGET does not fail the run"

fresh
{ printf -- '---\nname: demo\n%s\n---\n' "$GOOD"; body; printf '%s\n' "$(printf 'abcdefghij%.0s' $(seq 1 2100))"; } | skill demo
run
expect_line "SIZE-BUDGET warning: body is ~5[0-9]{3} tokens" "a body over 5000 estimated tokens warns"

# ── ARG-SUBST — Claude Code fills $0, $1, … with the skill's arguments ───────
fresh
{ printf -- '---\nname: demo\n%s\n---\n' "$GOOD"; body; printf '%s\n' '```bash' "git worktree list | awk '{print \$1}'" '```'; } | skill demo
run
expect_exit 1 "a bare \$1 in a command exits 1"
expect_line "ARG-SUBST .*\\\$1" "a bare \$1 is reported"

fresh
{ printf -- '---\nname: demo\n%s\n---\n' "$GOOD"; body; printf '%s\n' "awk '{print \\\$1}'" 'Use $ARGUMENTS and ${aiDir}.'; } | skill demo
run
expect_exit 0 "an escaped \\\$1, \$ARGUMENTS and \${aiDir} pass"

# ── CLI: --files, --json, exit 2 ────────────────────────────────────────────
fresh
{ printf -- '---\nname: demo\n%s\n---\n' "$GOOD"; body; } | skill demo
{ printf -- '---\nname: bad\ndescription: "Use to x."\n---\n'; body; } | skill bad
mkdir -p "$FIX/with space/skills/spaced"
{ printf -- '---\nname: spaced\n%s\n---\n' "$GOOD"; body; } > "$FIX/with space/skills/spaced/SKILL.md"
run --files skills/demo/SKILL.md "with space/skills/spaced/SKILL.md"
expect_exit 0 "--files lints only the named files"
expect_line "2 file\(s\)" "--files counts only the named files"
run --files skills/bad/SKILL.md
expect_exit 1 "--files on a bad skill exits 1"
expect_line "^skills/bad/SKILL\.md:3: DESC-USE-WHEN" "--files reports cwd-relative paths"
run
expect_exit 1 "no --files lints every skill"
run --json
expect_line '"rule": "DESC-USE-WHEN"' "--json emits findings"
expect_line '"errors": 2' "--json carries the error count"
run --files
expect_exit 2 "--files with no paths exits 2"
run --files skills/nope/SKILL.md
expect_exit 2 "--files with a missing path exits 2"
expect_line "no such file" "a missing --files path is named"
run --bogus
expect_exit 2 "an unknown flag exits 2"

# ── PLUGIN-ROOT-REF: the variable outside a SKILL.md body (#313) ────────────
# Only SKILL.md bodies are substituted. A reference, prompt template or
# _shared file the model opens with Read keeps the variable literal, and the
# Bash tool expands it to empty.
fresh
{ printf -- '---\nname: demo\n%s\n---\n' "$GOOD"; body; printf '\nRun `"${CLAUDE_PLUGIN_ROOT}/lib/x.sh"`.\n'; } | skill demo
mkdir -p "$FIX/skills/demo/references" "$FIX/skills/_shared"
printf '# Ref\n\n```bash\n"${CLAUDE_PLUGIN_ROOT}/lib/x.sh" run\n```\n' > "$FIX/skills/demo/references/ref.md"
printf '# Shared\n\nThen $CLAUDE_PLUGIN_ROOT/lib/y.sh.\n' > "$FIX/skills/_shared/recipe.md"
printf '# Clean\n\nRun `<plugin lib>/x.sh`.\n' > "$FIX/skills/demo/clean.md"
run
expect_exit 1 "PLUGIN-ROOT-REF fails the run"
expect_line "skills/demo/references/ref\.md:4: PLUGIN-ROOT-REF" "PLUGIN-ROOT-REF fires in a references/ file, inside a code fence"
expect_line "skills/_shared/recipe\.md:3: PLUGIN-ROOT-REF" "PLUGIN-ROOT-REF fires in _shared/, unbraced form"
expect_no_line "skills/demo/SKILL\.md:[0-9]+: PLUGIN-ROOT-REF" "PLUGIN-ROOT-REF is quiet in a SKILL.md body"
expect_no_line "clean\.md" "PLUGIN-ROOT-REF is quiet on <plugin lib>"
run --files skills/demo/references/ref.md
expect_exit 1 "--files routes a reference file to PLUGIN-ROOT-REF"
expect_line "^skills/demo/references/ref\.md:4: PLUGIN-ROOT-REF" "--files reports the reference finding"

# ── SKILL-XREF: /myspec:<name> and its step pointers across files (#513, #519)
# The base demo skill defines Steps 1 and 2. A blueprint routed to a renamed
# skill (#513) and a rule cited a renumbered step (#519); neither is in the file
# STEP-REF reads.
fresh
{ printf -- '---\nname: demo\n%s\n---\n' "$GOOD"; body; printf '\nThen run `/myspec:gone`.\n'; } | skill demo
mkdir -p "$FIX/blueprints" "$FIX/framework-files/rules"
printf '# BP\n\n```markdown\n| Plan | `/myspec:spec-review` |\n```\n\nUse `/myspec:demo`, `/myspec:<name>`.\n' > "$FIX/blueprints/wf.md"
printf '# Rule\n\n`/myspec:demo` step 4.5 validates it.\n`/myspec:demo` step 2 writes. /myspec:demo Step 1.\n' > "$FIX/framework-files/rules/r.md"
run
expect_exit 1 "SKILL-XREF fails the run"
expect_line "skills/demo/SKILL\.md:[0-9]+: SKILL-XREF .*/myspec:gone" "a dead skill name in a SKILL.md body is reported"
expect_line "^blueprints/wf\.md:4: SKILL-XREF .*/myspec:spec-review" "a dead skill name inside a blueprint code fence is reported (#513)"
expect_line "^framework-files/rules/r\.md:3: SKILL-XREF .*step 4\.5" "a cross-file pointer to a missing step is reported (#519)"
expect_no_line "r\.md:4:" "pointers to defined steps are quiet"
expect_no_line "wf\.md:7:" "a live name and a <name> placeholder are quiet"
expect_no_line "PLUGIN-ROOT-REF|FM-MISSING" "blueprints and framework files get SKILL-XREF only"

# ── GIT-STATE-SOURCE / SPEC-TEMPLATE-SOURCE: point to the shared source ─────
# feature-spec kept the separate git-helpers commands after lib/git-state.sh
# landed (#534); feature-update and feature-discover kept the old spec shape
# after _shared/spec-template.md landed (#531).
fresh
mkdir -p "$FIX/skills/_shared" "$FIX/skills/demo/references" "$FIX/skills/runs"
printf '# Git\n\n1. `git symbolic-ref --short refs/remotes/origin/HEAD` (main vs master)\n' > "$FIX/skills/_shared/git-helpers.md"
printf '# Template\n\n## spec.md\n\n| Section | Content |\n|---|---|\n| Overview | x |\n| Goals | x |\n| Requirements | x |\n| Acceptance Criteria | x |\n\n## dependencies.md\n\n```markdown\n## Feature Dependencies\n## Dependent Features\n```\n' > "$FIX/skills/_shared/spec-template.md"
{ printf -- '---\nname: demo\n%s\n---\n' "$GOOD"; body; printf '\nDetection ([git-helpers](../_shared/git-helpers.md)): resolve the default branch (main vs master).\n'; } | skill demo
{ printf -- '---\nname: runs\n%s\n---\n' "$GOOD"; body; printf '\nRun `"${CLAUDE_PLUGIN_ROOT}/lib/git-state.sh"` once ([git-helpers](../_shared/git-helpers.md)).\n'; } | skill runs
printf '# Ref\n\nRequired sections: Overview, Goals, Requirements, Out of Scope.\n\n- **Upstream Dependencies**: x\n\n```markdown\n## Overview\n\n## Goals\n\n## Acceptance Criteria\n```\n\nSections: Feature Dependencies and Dependent Features.\n' > "$FIX/skills/demo/references/tpl.md"
printf '# Ok\n\nThe Overview, Goals and Requirements are the ones in `_shared/spec-template.md`.\n' > "$FIX/skills/runs/ok.md"
run
expect_exit 1 "shared-source findings fail the run"
expect_line "skills/demo/SKILL\.md:[0-9]+: GIT-STATE-SOURCE .*cascade" "a restated default-branch cascade is reported (#534)"
expect_line "skills/demo/SKILL\.md:[0-9]+: GIT-STATE-SOURCE .*never gives" "citing git-helpers without git-state.sh is reported (#534)"
expect_no_line "skills/runs/SKILL\.md:[0-9]+: GIT-STATE" "a skill that runs git-state.sh is quiet"
expect_no_line "^skills/_shared/" "the shared sources themselves are quiet"
expect_line "tpl\.md:3: SPEC-TEMPLATE-SOURCE .*Overview, Goals, Requirements" "a one-line list of spec sections is reported (#531)"
expect_line "tpl\.md:5: SPEC-TEMPLATE-SOURCE .*Upstream Dependencies.*retired" "a retired dependencies heading is reported (#531)"
expect_line "tpl\.md:7: SPEC-TEMPLATE-SOURCE .*Acceptance Criteria" "a fenced spec template is reported once, at its fence"
expect_line "tpl\.md:15: SPEC-TEMPLATE-SOURCE .*Feature Dependencies, Dependent Features" "a list of dependencies headings is reported"
expect_no_line "ok\.md" "a file citing spec-template.md is quiet"

# The rules' advice must pass the other rules, fences follow unfencedLines, and
# a citation excuses only its own section (PR #538 review).
cat > "$FIX/skills/demo/references/git.md" <<'MD'
# Git

Resolve the default branch (main vs master).
MD
cat > "$FIX/skills/demo/references/git-ok.md" <<'MD'
# Git

Run `"<plugin lib>/git-state.sh"` once.
MD
cat > "$FIX/skills/demo/references/migrate.md" <<'MD'
# Migrate

Rename the old ## Upstream Dependencies heading to ## Feature Dependencies (see spec-template.md).
MD
cat > "$FIX/skills/demo/references/other-tpl.md" <<'MD'
# Tech spec

```markdown
## Overview

Goals of the refactor.

## Requirements traced
```
MD
cat > "$FIX/skills/demo/references/nested.md" <<'MD'
# Nested

````markdown
## Overview

```yaml
title: x
```

## Goals

## Requirements
````
MD
cat > "$FIX/skills/demo/references/steps.md" <<'MD'
# Steps

## Step 1

Read the template in skills/_shared/spec-template.md.

## Step 2

Write the sections Overview, Goals, Requirements, Acceptance Criteria.
MD
run
expect_line "git\.md:3: GIT-STATE-SOURCE .*<plugin lib>/git-state\.sh" "a reference file is told to use <plugin lib>"
expect_no_line "git\.md:3: GIT-STATE-SOURCE .*CLAUDE_PLUGIN_ROOT" "a reference file is not told to use \${CLAUDE_PLUGIN_ROOT}"
expect_no_line "git-ok\.md" "a reference file that follows the advice is quiet"
expect_no_line "migrate\.md" "a retired name on a line that cites the template is quiet"
expect_no_line "other-tpl\.md" "section names that are not whole headings in a fence are quiet"
expect_line "nested\.md:3: SPEC-TEMPLATE-SOURCE .*Overview, Goals, Requirements" "a nested fence does not split the outer block"
expect_line "steps\.md:9: SPEC-TEMPLATE-SOURCE .*Acceptance Criteria" "a citation in another section does not excuse a list"

# Template names go into a RegExp escaped, and the template parser keeps a
# nested fence inside its dependencies.md block.
fresh
mkdir -p "$FIX/skills/_shared" "$FIX/skills/demo/references"
printf '# Template\n\n## dependencies.md\n\n````markdown\n```yaml\ntitle: x\n```\n\n## Feature Dependencies\n## Services (C++)\n````\n' > "$FIX/skills/_shared/spec-template.md"
printf '# Ref\n\nSections: Feature Dependencies and Services (C++).\n' > "$FIX/skills/demo/references/deps.md"
run --files skills/demo/references/deps.md
expect_line "deps\.md:3: SPEC-TEMPLATE-SOURCE .*Feature Dependencies, Services \(C\+\+\)" "a section name with RegExp characters is matched literally"

# ── the real repo lints clean ───────────────────────────────────────────────
OUTPUT=$(cd "$REPO_ROOT" && node "$SCRIPT" 2>&1); STATUS=$?
expect_exit 0 "the real repo has no error findings"

printf '\n%s passed, %s failed\n' "$PASS" "$FAIL"
[ "$FAIL" -eq 0 ]
