#!/usr/bin/env bash
# Regression fixture for framework-files/manifest.json and hooks.json (#262).
#
#   710b715  command-scan.sh, branch-cleanup.sh and memory-claim-id.sh were
#            referenced as .claude/lib/<name> by hooks, skills and shipped rules
#            but had no manifest entry, so init/update never copied them. The
#            branch guard sources command-scan.sh and fails open without it:
#            every command was approved with no error.
#   4788851  memory-index.mjs, the fourth such helper, was missed the same way.
#   #262     3.0 stopped copying hooks and lib into projects: the hooks run
#            from the plugin's hooks.json and every helper is reached through
#            CLAUDE_PLUGIN_ROOT. The failure mode inverts: shipped content
#            that still names .claude/lib/<x> or .claude/hooks/<x> points at a
#            file no 3.0 project has, and a hook missing from hooks.json
#            never runs anywhere.
#
# The rules:
#   1. The manifest has no hooks or lib group, and every hook and lib helper
#      the 2.x manifest copied is a `removed` entry since 3.0.0, so update
#      retires the copy.
#   2. Every hooks/*.sh the plugin ships is a command in hooks.json, and every
#      hooks.json command names a shipped hook.
#   3. No shipped content names a .claude/lib/<x> or .claude/hooks/<x> that
#      the plugin has as lib/<x> or hooks/<x>. Paths the plugin does not ship
#      (a placeholder x.sh, a project hook in an example) are out of scope.
#   4. Every lib the hooks or hook-core source through $HOOK_LIB exists.
#
# Usage: manifest-regression.test.sh [plugin-root]

set -uo pipefail

PLUGIN="${1:-$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)}"
MANIFEST="$PLUGIN/framework-files/manifest.json"
HOOKS_JSON="$PLUGIN/hooks.json"

if [ ! -f "$MANIFEST" ]; then
  echo "FATAL: manifest not found: $MANIFEST" >&2
  exit 1
fi

PASS=0
FAIL=0
ok()   { PASS=$((PASS + 1)); }
fail() { FAIL=$((FAIL + 1)); printf 'FAIL  %s\n' "$1" >&2; }

# --- 1. the manifest copies no hook or lib; each is retired ------------------
if [ "$(jq -r 'has("hooks") or has("lib")' "$MANIFEST")" = false ]; then ok; else fail "the manifest still has a hooks or lib group: 3.0 copies neither"; fi
if jq -e '.migrations | index("3.0.0-plugin-hooks")' "$MANIFEST" >/dev/null; then ok; else fail "the manifest lists the 3.0.0-plugin-hooks migration"; fi
# The registry normalisation (#266 review): memory-claim-id.sh reads only the
# one-line registry since 3.0, so update must rewrite a pre-1.28 one first.
if jq -e '.migrations | index("3.0.0-memory-registry")' "$MANIFEST" >/dev/null; then ok; else fail "the manifest lists the 3.0.0-memory-registry migration"; fi

RETIRED=$(jq -r '.removed | to_entries[] | select(.value.since == "3.0.0") | select(.key | startswith("hooks/") or startswith("lib/")) | "\(.key)\t\(.value.dest)"' "$MANIFEST")
# The hooks 2.x copied. A hook added since 3.0 was never copied, so it has
# nothing to retire.
for name in guard-worktree-context.sh require-isolation-decision.sh validate-frontmatter.sh mark-code-changed.sh \
    verify-before-stop.sh no-absolute-paths.sh require-reuse-audit.sh record-session-metrics.sh; do
  if grep -qxF -- "hooks/$name"$'\t'".claude/hooks/$name" <<< "$RETIRED"; then ok; else fail "hooks/$name has no removed entry since 3.0.0 with dest .claude/hooks/$name"; fi
done
for key in path-normalize.sh markdown-section-check.sh command-scan.sh glob-regex.sh hook-core.sh session-event.sh \
    stop-gate/arm.sh stop-gate/provision.sh stop-gate/run.sh stop-gate/attribute.sh stop-gate/report.sh \
    branch-cleanup.sh memory-claim-id.sh memory-index.mjs memory-files.mjs memory-doctor.mjs setup-doctor.mjs \
    set-isolation.sh worktree-provision.sh promote-to-worktree.sh task-worktree.sh myspec-config.sh myspec-config.mjs \
    myspec-config.schema.json plan-checkbox.sh friction-scan/scan.mjs friction-scan/metrics.mjs; do
  if grep -qxF -- "lib/$key"$'\t'".claude/lib/$key" <<< "$RETIRED"; then ok; else fail "lib/$key (copied by 2.x) has no removed entry since 3.0.0 with dest .claude/lib/$key"; fi
done

# --- 1b. the memory index headers are scaffolding, not framework files -------
# 2.x installed templates/index-{procedural,semantic,episodic}.md to
# ${aiDir}/.templates/ and nothing read them: init copies the header once
# (scaffolding/memory/<type>/index.md) and lib/memory-index.mjs keeps the
# table. 3.0 retires the copies (#266).
for kind in procedural semantic episodic; do
  key="templates/index-$kind.md"
  if [ "$(jq -r --arg k "$key" '.files | has($k)' "$MANIFEST")" = false ]; then ok; else fail "$key is still a files entry: update would keep installing it"; fi
  # shellcheck disable=SC2016 # the dest holds a literal ${aiDir} placeholder
  if [ "$(jq -r --arg k "$key" '.removed[$k] | "\(.since) \(.dest)"' "$MANIFEST")" = "3.0.0 \${aiDir}/.templates/index-$kind.md" ]; then ok; else fail "$key has no removed entry since 3.0.0 with dest \${aiDir}/.templates/index-$kind.md"; fi
  if [ ! -e "$PLUGIN/framework-files/$key" ] && [ -f "$PLUGIN/scaffolding/memory/$kind/index.md" ]; then ok; else fail "$key did not move to scaffolding/memory/$kind/index.md"; fi
done

# --- 2. hooks.json runs every shipped hook, and nothing else -----------------
if [ -f "$HOOKS_JSON" ]; then ok; else fail "hooks.json is missing: the plugin declares its hooks there"; fi
WIRED=$(jq -r '.. | objects | select(has("command")) | .command' "$HOOKS_JSON" 2>/dev/null | sed -E 's#.*/hooks/##; s/"//g' | sort -u)
for h in "$PLUGIN"/hooks/*.sh; do
  name=$(basename "$h")
  if grep -qxF -- "$name" <<< "$WIRED"; then ok; else fail "hooks/$name is not a command in hooks.json, so it runs nowhere"; fi
done
while IFS= read -r name; do
  [ -n "$name" ] || continue
  if [ -f "$PLUGIN/hooks/$name" ]; then ok; else fail "hooks.json runs hooks/$name, which the plugin does not ship"; fi
done <<< "$WIRED"
# `bash` in front: a bare script path starts /usr/bin/env from its shebang,
# one process more on every hook call.
if jq -e '.. | objects | select(has("command")) | .command | select(startswith("bash \"${CLAUDE_PLUGIN_ROOT}\"/hooks/") | not)' "$HOOKS_JSON" >/dev/null 2>&1; then
  fail "a hooks.json command does not start with bash \"\${CLAUDE_PLUGIN_ROOT}\"/hooks/"
else
  ok
fi
# shellcheck disable=SC2016 # literal text, not an expansion
if jq -e '.hooks.SessionEnd[].hooks[] | select(.command | endswith("record-session-metrics.sh"))' "$HOOKS_JSON" >/dev/null 2>&1; then ok; else fail "SessionEnd runs record-session-metrics.sh"; fi
if [ "$(jq -r '.hooks.Stop[0].hooks[0].timeout' "$HOOKS_JSON")" = 330 ]; then ok; else fail "the Stop entry keeps its 330 s timeout (docs/stop-gate.md R13)"; fi
if [ "$(jq -r '.hooks.SubagentStop[0].hooks[0] | "\(.command | endswith("/hooks/verify-before-stop.sh")) \(.timeout)"' "$HOOKS_JSON")" = "true 330" ]; then ok; else fail "SubagentStop runs the stop gate with the same 330 s timeout (docs/stop-gate.md R16)"; fi

# --- 3. shipped content names no project-local copy of a shipped file --------
SHIPPED=()
for d in skills framework-files templates blueprints hooks lib; do
  [ -d "$PLUGIN/$d" ] && SHIPPED+=("$PLUGIN/$d")
done
REFS=$(grep -rnoE '\.claude/(lib|hooks)/[A-Za-z0-9._/-]+' \
    --exclude-dir=tests --exclude=manifest.json "${SHIPPED[@]}" 2>/dev/null \
  | sed -E 's/[.]+$//' | sort -u)
CHECKED=0
OFFENDERS=""
while IFS= read -r line; do
  [ -n "$line" ] || continue
  ref="${line##*:}"
  rel="${ref#.claude/}"            # lib/<name> or hooks/<name>
  [ -f "$PLUGIN/$rel" ] || continue
  CHECKED=$((CHECKED + 1))
  OFFENDERS="$OFFENDERS$line"$'\n'
done <<< "$REFS"
if [ -z "$OFFENDERS" ]; then
  ok
else
  while IFS= read -r line; do
    [ -n "$line" ] && fail "shipped content names a project-local copy the plugin no longer installs: ${line#"$PLUGIN"/}"
  done <<< "$OFFENDERS"
fi
[ "$CHECKED" -eq 0 ] && ok || fail "$CHECKED reference(s) to retired copies remain"

# --- 4. every lib a hook sources exists --------------------------------------
# shellcheck disable=SC2016 # a literal $HOOK_LIB, matched in the scripts' text
SOURCED=$(grep -hoE '\$HOOK_LIB/[A-Za-z0-9._/-]+' "$PLUGIN"/hooks/*.sh "$PLUGIN"/lib/hook-core.sh "$PLUGIN"/lib/stop-gate/*.sh 2>/dev/null \
  | sed -E 's#^\$HOOK_LIB/##; s/[.]+$//' | sort -u)
N=0
while IFS= read -r lib; do
  [ -n "$lib" ] || continue
  N=$((N + 1))
  if [ -f "$PLUGIN/lib/$lib" ]; then ok; else fail "a hook sources \$HOOK_LIB/$lib, which the plugin does not ship"; fi
done <<< "$SOURCED"
[ "$N" -gt 0 ] && ok || fail "the scan found at least one sourced lib"

# The upgrade floor (RELEASING.md, "Upgrade base"). `update` refuses a project
# below `upgradeFrom`, so every consumer arrives having run the floor minor's
# update. A migration or removal dated at or below the floor already ran
# everywhere and is dead weight; 3.0 cleared five removals and four migrations
# that had outlived the whole 2.x line.
version_le() {  # version_le <a> <b>: a <= b, numeric per dot-separated part
  local IFS=. i
  # shellcheck disable=SC2206 # splitting on dots is the point
  local a=($1) b=($2)
  for i in 0 1 2; do
    [ "${a[i]:-0}" -lt "${b[i]:-0}" ] && return 0
    [ "${a[i]:-0}" -gt "${b[i]:-0}" ] && return 1
  done
  return 0
}

FLOOR=$(jq -r '.upgradeFrom // empty' "$MANIFEST")
if grep -Eq '^[0-9]+\.[0-9]+\.[0-9]+$' <<< "$FLOOR"; then ok; else fail "the manifest names upgradeFrom as X.Y.Z (got '$FLOOR')"; fi
FLOOR=${FLOOR:-0.0.0}
version_le "$FLOOR" "$(jq -r .frameworkVersion "$MANIFEST")" && ok || fail "upgradeFrom $FLOOR is above frameworkVersion"

# `upgradeChain` holds the earlier majors' floors, oldest first; the refusal
# (lib/upgrade-route.mjs) sends a project through each one above it, then
# `upgradeFrom`. Out of order or at/above the floor, it would misroute. A
# string or number made the jq below fail inside `<<< "$(…)"`, which swallowed
# the error and ran the loop zero times: the test passed (PR #281 review).
if jq -e '(.upgradeChain // []) | type == "array"' "$MANIFEST" >/dev/null; then ok; else fail "upgradeChain is an array (got $(jq -c '.upgradeChain' "$MANIFEST"))"; fi
if CHAIN=$(jq -r '(.upgradeChain // [])[]' "$MANIFEST" 2>&1); then ok; else fail "upgradeChain can be read as a list: $CHAIN"; CHAIN=; fi
PREV=0.0.0
while IFS= read -r step; do
  [ -n "$step" ] || continue
  if grep -Eq '^[0-9]+\.[0-9]+\.[0-9]+$' <<< "$step" && ! version_le "$step" "$PREV" && ! version_le "$FLOOR" "$step"; then
    ok
  else
    fail "upgradeChain entry '$step' is not X.Y.Z, ascending and below upgradeFrom $FLOOR"
  fi
  PREV=$step
done <<< "$CHAIN"

while IFS=$'\t' read -r what version; do
  [ -n "$what" ] || continue
  if grep -Eq '^[0-9]+\.[0-9]+\.[0-9]+$' <<< "$version" && ! version_le "$version" "$FLOOR"; then
    ok
  else
    fail "$what is dated $version, at or below the upgrade floor $FLOOR: every consumer already ran it, so drop it"
  fi
done <<EOF
$(jq -r '(.migrations // [])[] | "migration \(.)\t\(split("-")[0])"' "$MANIFEST")
$(jq -r '(.removed // {}) | to_entries[] | "removed \(.key)\t\(.value.since // "")"' "$MANIFEST")
EOF

# The floor is the release the 3.0.0-plugin-hooks migration hashed: it sorts
# each retired copy by comparing it with retired-hashes.json, the files as the
# floor release installed them. A floor older than that tag would let a
# project arrive with copies of a release nothing hashed, and every one of
# them would read as locally modified.
HASHED=$(jq -r '.tag // empty' "$(dirname "$MANIFEST")/retired-hashes.json" 2>/dev/null)
if [ -z "$HASHED" ] || [ "v$FLOOR" = "$HASHED" ]; then ok; else fail "upgradeFrom $FLOOR is not the release retired-hashes.json hashed ($HASHED)"; fi

# --- 5. a `when` condition names real settings --------------------------------
# A files or rules entry may carry `when: {"<setting key>": <value>}` and is
# installed only while each setting has that effective value. A key the
# settings schema does not define, or a value of a type it does not allow,
# reads as its default (or null) forever: the entry would never install, or
# never leave, and nothing would say why.
SCHEMA="$PLUGIN/lib/myspec-config.schema.json"
WHEN_BAD=$(jq -r --slurpfile schema "$SCHEMA" '
  def jtype: if type == "number" then (if . == floor then ["integer","number"] else ["number"] end) else [type] end;
  [(.files // {}), (.rules // {})] | map(to_entries[]) | .[] | select(.value | has("when")) | .key as $k | .value.when as $w |
  if ($w | type) != "object" or ($w | length) == 0 then "\($k): when is not a non-empty object"
  else ($w | to_entries[] | . as $c | $schema[0].keys[$c.key] as $def |
    if $def == null then "\($k): when names \($c.key), which lib/myspec-config.schema.json does not define"
    elif ([$c.value | jtype[]] - $def.type | length) == ($c.value | jtype | length) then "\($k): when \($c.key) = \($c.value | tojson) is not of type \($def.type | join("|"))"
    else empty end)
  end' "$MANIFEST")
if [ -z "$WHEN_BAD" ]; then ok; else fail "manifest when conditions: $WHEN_BAD"; fi
WHEN_COUNT=$(jq '[(.files // {}), (.rules // {})] | map(to_entries[] | select(.value | has("when"))) | length' "$MANIFEST")
if [ "$WHEN_COUNT" -ge 1 ]; then ok; else fail "the manifest has no conditional entry, so check 5 checks nothing"; fi

# --- 6. a `renamedFrom` names a key update can resolve (#473) -----------------
# `renamedFrom` is a .myspec.json frameworkFiles key: `rules/<name>` for a
# rule, bare for an ${aiDir} file, so a rename may cross blocks.
# lib/manifest-keys.mjs derives the old key's dest from its spelling alone,
# because the old entry is gone: a rule's is .claude/rules/<name>. A rules
# entry installed anywhere else, or a files key spelled like another block,
# would make that derivation wrong. An old key that is still live, retired in
# `removed`, a hooks/lib copy, or claimed by two entries has no single meaning.
RENAME_BAD=$(jq -r '
  ([(.files // {}) | keys[]] + [(.rules // {}) | keys[] | "rules/\(.)"]) as $live |
  ([(.files // {}), (.rules // {})] | map(to_entries[] | select(.value | has("renamedFrom")) | {key, from: .value.renamedFrom})) as $ren |
  ((.rules // {}) | to_entries[] | select(.value.dest != ".claude/rules/\(.key)") | "rules \(.key): dest is \(.value.dest), not .claude/rules/\(.key)"),
  ((.files // {}) | keys[] | select(test("^(rules|hooks|lib)/")) | "files \(.): a files key spelled as another block"),
  ($ren[] | select((.from | type) != "string" or (.from | test("^(hooks|lib)/"))) | "\(.key): renamedFrom \(.from | tojson) is not a files or rules key"),
  ($ren[] | select(.from as $f | $live | index($f)) | "\(.key): renamedFrom \(.from) is still a live manifest key"),
  ($ren[] | .key as $k | .from as $f | select($ren | map(select(.from == $f)) | length > 1) | "\($k): renamedFrom \($f) is claimed by another entry too"),
  (.removed // {} | keys[] as $r | $ren[] | select(.from == $r) | "\(.key): renamedFrom \(.from) is also a removed entry")
' "$MANIFEST")
if [ -z "$RENAME_BAD" ]; then ok; else fail "manifest renamedFrom: $RENAME_BAD"; fi
# The first cross-block rename: #459 moved the auto-memory style guide from an
# always-loaded rule to an ${aiDir} file. Shipped in 3.8.0 as a removal, which
# deleted a customised copy and left a pinned one loaded every turn.
if [ "$(jq -r '.files["auto-memory-style.md"].renamedFrom // empty' "$MANIFEST")" = "rules/auto-memory-style.md" ]; then ok; else fail "auto-memory-style.md carries renamedFrom rules/auto-memory-style.md"; fi
if [ "$(jq -r '.removed | has("rules/auto-memory-style.md")' "$MANIFEST")" = false ]; then ok; else fail "rules/auto-memory-style.md is a rename, not a removed entry"; fi

# --- 7. each migration's procedure is its own reference file (#506) -----------
# update reads skills/update/references/migrations/<id>.md only for an id the
# project has not recorded, so a new migration adds a file instead of growing
# the SKILL.md body every run loads. An id without a file cannot run; a file
# without an id is a dropped migration's prose nothing reads.
MIG_DIR="$PLUGIN/skills/update/references/migrations"
while IFS= read -r id; do
  [ -n "$id" ] || continue
  if [ -f "$MIG_DIR/$id.md" ]; then ok; else fail "migration $id has no skills/update/references/migrations/$id.md"; continue; fi
  # Step 1.5 records an id only once its *Done when* line holds.
  if grep -q '^Done when: ' "$MIG_DIR/$id.md"; then ok; else fail "skills/update/references/migrations/$id.md has no 'Done when:' line"; fi
done <<< "$(jq -r '(.migrations // [])[]' "$MANIFEST")"
for f in "$MIG_DIR"/*.md; do
  [ -e "$f" ] || continue
  id=$(basename "$f" .md)
  if jq -e --arg id "$id" '(.migrations // []) | index($id)' "$MANIFEST" >/dev/null; then ok; else fail "skills/update/references/migrations/$id.md names no manifest migration"; fi
done

printf '%d passed, %d failed\n' "$PASS" "$FAIL"
[ "$FAIL" -eq 0 ]
