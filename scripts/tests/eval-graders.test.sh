#!/usr/bin/env bash
# Every deterministic grader in evals/ must be able to fail:
# scripts/evals/check-graders.mjs runs each regex, tool_order, file_exists and
# non-Skill tool_used grader against its case's grader-samples.json, and each
# Skill grader against synthetic calls; each llm grader must have samples, and
# with --llm a judge grades them (here a stub, so no model calls).
# This suite runs it on the real evals/ and proves the checker itself
# catches a grader of each type with no samples and a grader that accepts its
# fail sample.
#
# Usage: scripts/tests/eval-graders.test.sh

set -uo pipefail

SRC_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
CHECK="$SRC_ROOT/scripts/evals/check-graders.mjs"
TMP=$(cd "$(mktemp -d)" && pwd -P)
trap 'rm -rf "$TMP"' EXIT

pass=0 fail=0
ok() { pass=$((pass + 1)); echo "ok   $1"; }
nok() { fail=$((fail + 1)); echo "FAIL $1"; [ -n "${2:-}" ] && printf '%s\n' "$2" | sed 's/^/     /'; }

out=$(node "$CHECK" "$SRC_ROOT/evals" 2>&1); rc=$?
if [ "$rc" = 0 ]; then ok "real evals/: every deterministic grader passes its pass samples and fails its fail samples"; else nok "real evals/ grader checks" "$out"; fi

# The five feature-plan-coverage requirement graders carry one pattern each,
# copied per REQ ID: a fix that reaches only some of them reopens the gap for
# the others. They must be identical once the REQ ID is blanked.
cov="$SRC_ROOT/evals/feature-plan-coverage/graders"
cov_diff=$(for i in 2 3 4 5; do diff <(sed 's/REQ-001/REQ-00N/g' "$cov/coverage-req-001.md") <(sed "s/REQ-00$i/REQ-00N/g" "$cov/coverage-req-00$i.md"); done)
[ -z "$cov_diff" ] && ok "coverage-req-001..005 differ only in their REQ ID" || nok "coverage-req-001..005 differ only in their REQ ID" "$cov_diff"

# A synthetic suite with four broken cases.
mkdir -p "$TMP/evals/loose-agent/graders" "$TMP/evals/no-samples/graders" "$TMP/evals/loose-regex/graders" "$TMP/evals/loose-skill/graders" "$TMP/evals/stale-sibling/graders" "$TMP/evals/judge-only/graders"
for c in loose-agent no-samples loose-regex loose-skill stale-sibling judge-only; do printf -- '---\ntags: [x]\n---\n\nprompt\n' > "$TMP/evals/$c/prompt.md"; done
printf -- "---\ntype: regex\npattern: 'REQ-004'\n---\n" > "$TMP/evals/no-samples/graders/flags.md"
printf -- "---\ntype: regex\npattern: 'invoice-reminders'\n---\n" > "$TMP/evals/loose-regex/graders/entry.md"
printf '{"entry": {"pass": ["- name: invoice-reminders"], "fail": ["- name: invoice-reminders-v2"]}}\n' > "$TMP/evals/loose-regex/grader-samples.json"
printf -- "---\ntype: tool_used\ntool: Skill\ninput_match: '\"skill\"\\\\s*:\\\\s*\"(?:[\\\\w-]+:)?doctor'\n---\n" > "$TMP/evals/loose-skill/graders/fired.md"
# code-review is a Claude Code built-in alone since 3.0, called bare; a sibling
# grader still written against myspec:code-review guards nothing.
printf -- "---\ntype: tool_used\ntool: Skill\ninput_match: '\"skill\"\\\\s*:\\\\s*\"myspec:code-review\"'\nmin: 0\nmax: 0\n---\n" > "$TMP/evals/stale-sibling/graders/not-code-review.md"
printf -- "---\ntype: llm\n---\n\nPASS if good.\n" > "$TMP/evals/judge-only/graders/judge.md"
# An Agent grader whose pattern also matches an implementer prompt ("Verify at phase review").
printf -- "---\ntype: tool_used\ntool: Agent\ninput_match: '(?i:phase review)'\n---\n" > "$TMP/evals/loose-agent/graders/reviewer.md"
printf '{"reviewer": {"pass": [[{"tool": "Agent", "input": {"description": "Phase review for Phase 1", "prompt": "You are reviewing Phase 1."}}]], "fail": [[{"tool": "Agent", "input": {"prompt": "You are implementing Task 1. Verify at phase review: pytest"}}]]}}\n' > "$TMP/evals/loose-agent/grader-samples.json"
# Graders of the other deterministic types with no samples: nothing shows they can fail.
mkdir -p "$TMP/evals/no-samples-tools/graders" "$TMP/evals/loose-order/graders" "$TMP/evals/loose-file/graders"
for c in no-samples-tools loose-order loose-file; do printf -- '---\ntags: [x]\n---\n\nprompt\n' > "$TMP/evals/$c/prompt.md"; done
printf -- "---\ntype: tool_used\ntool: Agent\nmin: 0\nmax: 0\n---\n" > "$TMP/evals/no-samples-tools/graders/no-dispatch.md"
printf -- "---\ntype: file_exists\npath: \"docs/plan.md\"\n---\n" > "$TMP/evals/no-samples-tools/graders/written.md"
printf -- "---\ntype: tool_order\nbefore:\n  tool: Agent\nafter:\n  tool: Write\n---\n" > "$TMP/evals/no-samples-tools/graders/order.md"
# A tool_order grader whose `before` also matches an Explore dispatch, and one run with the calls reversed.
printf -- "---\ntype: tool_order\nbefore:\n  tool: Agent\nafter:\n  tool: Write\n  input_match: 'app/'\n---\n" > "$TMP/evals/loose-order/graders/order.md"
printf '{"order": {"pass": [[{"tool": "Agent", "input": {"prompt": "You are implementing Task 1"}}, {"tool": "Write", "input": {"file_path": "app/a.py"}}], [{"tool": "Write", "input": {"file_path": "app/a.py"}}, {"tool": "Agent", "input": {"prompt": "You are implementing Task 1"}}]], "fail": [[{"tool": "Agent", "input": {"subagent_type": "Explore"}}, {"tool": "Write", "input": {"file_path": "app/a.py"}}], [{"tool": "Agent", "input": {"prompt": "You are implementing Task 1"}}, {"tool": "Write", "input": {"file_path": "docs/a.md"}}]]}}\n' > "$TMP/evals/loose-order/grader-samples.json"
# A file_exists glob that also accepts a spec outside a feature folder, and an `exists: false` grader.
printf -- "---\ntype: file_exists\npath: \".ai/*/spec.md\"\n---\n" > "$TMP/evals/loose-file/graders/spec.md"
printf -- "---\ntype: file_exists\npath: \".ai/features/a/plan.md\"\nexists: false\n---\n" > "$TMP/evals/loose-file/graders/no-plan.md"
printf '{"spec": {"pass": [[".ai/features/spec.md"]], "fail": [[".ai/ideas/spec.md"], [".ai/features/a/spec.md"]]}, "no-plan": {"pass": [[".ai/features/a/spec.md"]], "fail": [[".ai/features/a/plan.md"], [".ai/features/b/plan.md"]]}}\n' > "$TMP/evals/loose-file/grader-samples.json"

out=$(node "$CHECK" "$TMP/evals" 2>&1); rc=$?
[ "$rc" = 1 ] && ok "broken suite: exit 1" || nok "broken suite: exit 1 (got $rc)" "$out"
for want in "no-samples/flags: grader-samples.json needs" \
            "no-samples-tools/no-dispatch: grader-samples.json needs" \
            "no-samples-tools/written: grader-samples.json needs" \
            "no-samples-tools/order: grader-samples.json needs" \
            "loose-order/order: rejects its pass sample" \
            "loose-order/order: accepts its fail sample" \
            "loose-file/spec: accepts its fail sample" \
            "loose-file/no-plan: accepts its fail sample" \
            "loose-agent/reviewer: accepts its fail sample" \
            "loose-regex/entry: accepts its fail sample" \
            "loose-skill/fired: accepts a skill that only shares the prefix" \
            "loose-skill/fired: accepts the built-in doctor skill" \
            "stale-sibling/not-code-review: sibling grader passes although code-review was called" \
            "judge-only: no deterministic grader" \
            "judge-only/judge: grader-samples.json needs"; do
  if grep -qF -- "$want" <<< "$out"; then ok "catches: $want"; else nok "catches: $want" "$out"; fi
done

# Exactly the planted problems, one per line of the loop above: a sample the
# checker should accept is not reported.
want_n=15
got_n=$(printf '%s\n' "$out" | grep -c ': ')
[ "$got_n" = "$want_n" ] && ok "broken suite: $want_n problems reported, no more" || nok "broken suite: $want_n problems reported (got $got_n)" "$out"

# llm graders (#722). Without --llm the samples are only counted: no judge
# call. With --llm a stub judge (MYSPEC_EVAL_CLAUDE) passes a reply that holds
# GOOD and fails any other, and logs what it was sent.
STUB="$TMP/stub-claude"
cat > "$STUB" <<'SH'
#!/usr/bin/env bash
[ "${1:-}" = -p ] || exit 0
[ -n "${STUB_BROKEN:-}" ] && { echo "boom" >&2; exit 1; }
in=$(cat)
printf '%s\n=====\n' "$in" >> "$STUB_LOG"
if grep -q GOOD <<< "$in"; then v='{"reason":"ok","score":0.9,"pass":true}'; else v='{"reason":"misses","score":0.2,"pass":false}'; fi
printf '{"type":"result","total_cost_usd":0.01,"structured_output":%s}\n' "$v"
SH
chmod +x "$STUB"
export MYSPEC_EVAL_CLAUDE="$STUB" STUB_LOG="$TMP/judge.log"
llm_case() { # <dir> <grader-samples.json>
  mkdir -p "$1/judged/graders"
  printf -- '---\ntags: [x]\n---\n\nprompt\n' > "$1/judged/prompt.md"
  printf -- "---\ntype: regex\npattern: 'x'\n---\n" > "$1/judged/graders/det.md"
  printf -- '---\ntype: llm\nfocus: trace\n---\n\nPASS if the reply is RUBRIC-TEXT.\n' > "$1/judged/graders/judge.md"
  printf '%s\n' "$2" > "$1/judged/grader-samples.json"
}
llm_case "$TMP/llm-ok" '{"det": {"pass": ["x"], "fail": ["y"]}, "judge": {"pass": ["a GOOD reply"], "fail": ["a weak reply"]}}'
llm_case "$TMP/llm-bad" '{"det": {"pass": ["x"], "fail": ["y"]}, "judge": {"pass": ["a weak reply"], "fail": ["a GOOD reply"]}}'
llm_case "$TMP/llm-shape" '{"det": {"pass": ["x"], "fail": ["y"]}, "judge": {"pass": [["Agent"]], "fail": ["a weak reply"]}}'

: > "$STUB_LOG"
out=$(node "$CHECK" "$TMP/llm-ok" 2>&1); rc=$?
[ "$rc" = 0 ] && [ ! -s "$STUB_LOG" ] && ok "llm samples present, no --llm: exit 0 and no judge call" || nok "llm samples, no --llm: exit 0, no judge call (rc $rc)" "$out"$'\n'"$(cat "$STUB_LOG")"
out=$(node "$CHECK" "$TMP/llm-shape" 2>&1); rc=$?
[ "$rc" = 1 ] && grep -qF "judged/judge: an llm sample is the text the judge reads" <<< "$out" && ok "llm sample that is not text: reported" || nok "llm sample that is not text: reported (rc $rc)" "$out"

: > "$STUB_LOG"
out=$(node "$CHECK" "$TMP/llm-ok" --llm 2>&1); rc=$?
[ "$rc" = 0 ] && ok "--llm, judge agrees with both samples: exit 0" || nok "--llm, judge agrees: exit 0 (rc $rc)" "$out"
grep -qF "llm: 2 judge call(s)" <<< "$out" && ok "--llm reports its judge calls" || nok "--llm reports its judge calls" "$out"
[ "$(grep -c '^=====$' "$STUB_LOG")" = 2 ] && grep -qF "PASS if the reply is RUBRIC-TEXT." "$STUB_LOG" && grep -qF "a weak reply" "$STUB_LOG" \
  && ok "--llm sends the grader body as the rubric, and each sample" || nok "--llm sends rubric and samples" "$(cat "$STUB_LOG")"

out=$(node "$CHECK" "$TMP/llm-bad" --llm 2>&1); rc=$?
[ "$rc" = 1 ] && grep -qF "judged/judge: the judge fails its pass sample" <<< "$out" && grep -qF "judged/judge: the judge passes its fail sample" <<< "$out" \
  && ok "--llm, judge disagrees: both samples reported, exit 1" || nok "--llm, judge disagrees: reported, exit 1 (rc $rc)" "$out"

out=$(STUB_BROKEN=1 node "$CHECK" "$TMP/llm-ok" --llm 2>&1); rc=$?
[ "$rc" = 2 ] && grep -qF "judge call failed" <<< "$out" && ok "--llm, judge call fails: exit 2, not a grader verdict" || nok "--llm, judge call fails: exit 2 (rc $rc)" "$out"

echo
echo "$pass passed, $fail failed"
[ "$fail" -eq 0 ]
