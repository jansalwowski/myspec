#!/usr/bin/env bash
# Regression fixture for promote-to-worktree.sh and worktree-provision.sh.
#
# A promoted worktree has to be verifiable the moment it exists, because the
# Stop hook runs lint and tests in whatever tree the session sits in: a bare
# worktree has no node_modules and no lint cache, so verification fails on a
# branch that is otherwise clean (issue #11). The safety property beside it:
# provisioning happens AFTER the commit, so nothing it links or copies can
# reach the branch, and a branch that changes a lockfile gets no node_modules
# link at all — a linked tree would then describe the wrong dependencies.
#
# Builds a synthetic repo with a local bare origin; no network, no gh (--no-pr).
# Usage: promote-to-worktree.test.sh [path-to-script]

set -uo pipefail

SCRIPT="${1:-$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/../promote-to-worktree.sh}"

if [ ! -x "$SCRIPT" ]; then
  echo "FATAL: script not executable: $SCRIPT" >&2
  exit 1
fi

# `pwd -P` matters: macOS mktemp hands back /var/..., git reports /private/var/...
ROOT=$(cd "$(mktemp -d)" && pwd -P)
REPO="$ROOT/repo"
mkdir -p "$REPO"
trap 'rm -rf "$ROOT"' EXIT

cd "$REPO" || exit 1
git init -q -b main .
git config user.email t@t
git config user.name t

printf '.eslintcache\nnode_modules\n.claude/state/\n' > .gitignore
printf '{"aiDir":".ai","frameworkVersion":"2.0.0"}\n' > .myspec.json
echo "original" > tracked.js
echo '{"lockfileVersion": 1}' > package-lock.json
git add -A
git commit -qm init

git clone -q --bare . "$ROOT/origin.git"
git remote add origin "$ROOT/origin.git"
git push -q -u origin main >/dev/null 2>&1

# Stand in for a main checkout that has been installed and linted at least once.
mkdir -p node_modules
echo "cache" > .eslintcache

PASS=0
FAIL=0

ok() {  # ok <condition-desc> <0|1>
  if [ "$2" -eq 0 ]; then
    PASS=$((PASS + 1))
  else
    FAIL=$((FAIL + 1))
    printf 'FAIL  %s\n' "$1" >&2
  fi
}

# --- promotion 1: a tracked edit plus an untracked file -----------------------

echo "changed" > tracked.js
echo "new" > added.js

OUT=$("$SCRIPT" --branch fix/provisioning --title "fix(x): y" \
        --only tracked.js --only added.js --no-pr \
        --trailer "Co-Authored-By: Test Agent <t@t>" 2>&1)
RC=$?

ok "script exits 0 (output: ${OUT})" "$RC"

WT="$REPO/.claude/worktrees/provisioning"
[ -d "$WT" ]; ok "worktree was created under the default worktree root" $?

# --- what verification needs --------------------------------------------------
[ -L "$WT/node_modules" ]; ok "node_modules is symlinked" $?
[ -f "$WT/.eslintcache" ] && [ ! -L "$WT/.eslintcache" ]; ok "lint cache is copied, not linked" $?
EXCLUDE=$(git -C "$WT" rev-parse --git-path info/exclude)
grep -qxF node_modules "$EXCLUDE" 2>/dev/null; ok "node_modules listed in the worktree's info/exclude" $?
grep -qxF .eslintcache "$EXCLUDE" 2>/dev/null; ok ".eslintcache listed in the worktree's info/exclude" $?

# --- nothing provisioned reaches the branch -----------------------------------
git -C "$WT" ls-files --error-unmatch .eslintcache >/dev/null 2>&1
[ $? -ne 0 ]; ok "lint cache is not committed" $?
git -C "$WT" ls-files --error-unmatch added.js >/dev/null 2>&1
ok "the promoted untracked file IS committed" $?
[ "$(git -C "$WT" show HEAD:tracked.js)" = "changed" ]; ok "the tracked edit is on the branch" $?

# --- commit message and remote --------------------------------------------------
grep -qF "Co-Authored-By: Test Agent <t@t>" <<< "$(git -C "$WT" log -1 --format=%B)"; ok "trailer reaches the commit message" $?
[ "$(git -C "$WT" log -1 --format=%s)" = "fix(x): y" ]; ok "title is the commit subject" $?
git -C "$ROOT/origin.git" show-ref --verify --quiet refs/heads/fix/provisioning; ok "branch was pushed to origin" $?

# --- the main checkout is restored, still on main -------------------------------
[ "$(git -C "$REPO" branch --show-current)" = "main" ]; ok "main checkout never changed branch" $?
[ "$(cat "$REPO/tracked.js")" = "original" ]; ok "tracked edit restored in the main checkout" $?
[ ! -e "$REPO/added.js" ]; ok "promoted untracked file removed from the main checkout" $?
grep -qF "base main" <<< "$OUT"; ok "output names the detected base branch" $?

# --- promotion 2: a lockfile change gets no node_modules link -------------------

echo '{"lockfileVersion": 2}' > package-lock.json
OUT2=$("$SCRIPT" --branch chore/lockfile --title "chore(deps): bump" \
        --only package-lock.json --no-pr 2>&1)
ok "lockfile promotion exits 0 (output: ${OUT2})" $?

WT2="$REPO/.claude/worktrees/lockfile"
[ -d "$WT2" ]; ok "second worktree was created" $?
[ ! -e "$WT2/node_modules" ]; ok "node_modules is NOT linked when the branch changes a lockfile" $?
grep -qF "not linking node_modules" <<< "$OUT2"; ok "provisioning says why it skipped the link" $?
[ -f "$WT2/.eslintcache" ]; ok "the lint cache is still copied" $?

# --- --append: a second promotion adds a commit to the branch it made (#603) ---

echo "setup" > setup.txt
"$SCRIPT" --branch feat/app --title "chore: set up myspec" --only setup.txt --no-pr >/dev/null 2>&1
ok "first promotion of feat/app exits 0" $?
echo "feature" > feature.txt
OUT4=$("$SCRIPT" --branch feat/app --append --title "feat(app): add spec" --only feature.txt --no-pr 2>&1)
ok "--append exits 0 (output: ${OUT4})" $?
[ "$(git rev-list --count main..feat/app)" = 2 ]; ok "--append leaves two commits on the branch" $?
[ "$(git log -1 --format=%s feat/app)" = "feat(app): add spec" ]; ok "--append commits with its own title" $?
[ "$(git -C "$ROOT/origin.git" rev-parse feat/app)" = "$(git rev-parse feat/app)" ]; ok "--append pushes the new commit" $?
[ ! -e feature.txt ]; ok "--append clears the promoted file from the main checkout" $?
[ "$(git worktree list --porcelain | grep -c 'branch refs/heads/feat/app')" = 1 ]; ok "--append reuses the branch's worktree" $?
# The branch already has its PR (or gets one later): --append never opens one.
mkdir -p "$ROOT/failgh"; printf '#!/bin/sh\necho "gh must not run" >&2\nexit 1\n' > "$ROOT/failgh/gh"; chmod +x "$ROOT/failgh/gh"
echo "more" > more.txt
PATH="$ROOT/failgh:$PATH" "$SCRIPT" --branch feat/app --append --title "feat(app): more" --only more.txt >/dev/null 2>&1
ok "--append without --no-pr opens no PR and exits 0" $?
[ ! -e more.txt ]; ok "--append without --no-pr still clears the main checkout" $?
# Worktrees under the root are not the main checkout's untracked files.
echo "unscoped" > unscoped.txt
OUT5=$("$SCRIPT" --branch feat/app --append --title "feat(app): unscoped" --no-pr --clear 2>&1)
ok "unscoped --append skips the worktree root (output: ${OUT5})" $?
[ "$(git show --format= --name-only feat/app)" = "unscoped.txt" ]; ok "unscoped --append commits only the main checkout's own file" $?
echo "x" > orphan.txt
git branch feat/noworktree main
"$SCRIPT" --branch feat/noworktree --append --title "x" --only orphan.txt --no-pr >/dev/null 2>&1
[ $? -ne 0 ]; ok "--append refuses a branch no worktree has checked out" $?
echo "dirt" > "$REPO/.claude/worktrees/app/dirt.txt"
"$SCRIPT" --branch feat/app --append --title "x" --only orphan.txt --no-pr >/dev/null 2>&1
[ $? -ne 0 ]; ok "--append refuses a worktree with uncommitted changes" $?
rm -f "$REPO/.claude/worktrees/app/dirt.txt" orphan.txt
grep -qF "does not exist" <<< "$("$SCRIPT" --branch feat/fresh --append --title "x" --only tracked.js --no-pr 2>&1)"
ok "--append refuses a branch that does not exist, and says so" $?

# --- refusals -----------------------------------------------------------------
"$SCRIPT" --branch fix/provisioning --title "dup" --only tracked.js --no-pr >/dev/null 2>&1
[ $? -ne 0 ]; ok "an existing branch is refused" $?
"$SCRIPT" --branch "Bad Name" --title "x" --no-pr >/dev/null 2>&1
[ $? -ne 0 ]; ok "a malformed branch name is refused" $?
"$SCRIPT" --branch fix/empty --title "x" --only tracked.js --no-pr >/dev/null 2>&1
[ $? -ne 0 ]; ok "nothing to promote is refused" $?

# --- a failed push rolls back; no origin keeps the branch local (#710) ----------
# A rejected push used to stop the script after the commit: the worktree and
# branch stayed, the main checkout kept the files, and a rerun was refused.
printf '#!/bin/sh\nexit 1\n' > "$ROOT/origin.git/hooks/pre-receive"; chmod +x "$ROOT/origin.git/hooks/pre-receive"
echo "rejected" > rejected.txt
"$SCRIPT" --branch fix/rejected --title "x" --only rejected.txt --no-pr >/dev/null 2>&1
[ $? -ne 0 ]; ok "a rejected push exits non-zero" $?
! git show-ref --verify --quiet refs/heads/fix/rejected; ok "a rejected push removes the new branch" $?
[ ! -e "$REPO/.claude/worktrees/rejected" ]; ok "a rejected push removes the new worktree" $?
[ -f rejected.txt ]; ok "a rejected push leaves the file in the main checkout" $?
APP_TIP=$(git rev-parse feat/app)
"$SCRIPT" --branch feat/app --append --title "x" --only rejected.txt --no-pr >/dev/null 2>&1
[ $? -ne 0 ]; ok "a rejected --append push exits non-zero" $?
[ "$(git rev-parse feat/app)" = "$APP_TIP" ]; ok "a rejected --append push undoes its commit" $?
[ -z "$(git -C "$REPO/.claude/worktrees/app" status --porcelain)" ]; ok "a rejected --append push leaves its worktree clean" $?
[ -f rejected.txt ]; ok "a rejected --append push leaves the file in the main checkout" $?
rm -f "$ROOT/origin.git/hooks/pre-receive" rejected.txt

LOCAL="$ROOT/local"
git init -q -b main "$LOCAL"
git -C "$LOCAL" config user.email t@t; git -C "$LOCAL" config user.name t
printf '.claude/state/\n' > "$LOCAL/.gitignore"; printf '{"aiDir":".ai"}\n' > "$LOCAL/.myspec.json"
git -C "$LOCAL" add -A; git -C "$LOCAL" commit -qm init
echo "plan" > "$LOCAL/plan.md"
OUT6=$(cd "$LOCAL" && "$SCRIPT" --branch feat/local --title "feat(local): plan" --only plan.md --no-pr 2>&1)
ok "no origin with --no-pr exits 0 (output: ${OUT6})" $?
[ "$(git -C "$LOCAL" log -1 --format=%s feat/local 2>/dev/null)" = "feat(local): plan" ]; ok "no origin: the commit is on the local branch" $?
[ ! -e "$LOCAL/plan.md" ]; ok "no origin: the main checkout is cleared" $?
grep -q "not pushed" <<< "$OUT6"; ok "no origin: the output says the branch was not pushed" $?
echo "spec" > "$LOCAL/spec.md"
(cd "$LOCAL" && "$SCRIPT" --branch feat/withpr --title "x" --only spec.md >/dev/null 2>&1)
[ $? -ne 0 ]; ok "no origin with a PR asked is refused" $?
! git -C "$LOCAL" show-ref --verify --quiet refs/heads/feat/withpr && [ -f "$LOCAL/spec.md" ]
ok "no origin with a PR asked changes nothing" $?

# nojq_path -> a PATH holding every command on this one but jq, in a
# directory of symlinks (jq can sit in /usr/bin, so dropping PATH entries is
# not enough).
nojq_path() {
  local bin="$ROOT/nojq-bin" d f
  if [ ! -d "$bin" ]; then
    mkdir -p "$bin"
    local IFS=:
    for d in $PATH; do
      for f in "$d"/*; do
        [ -x "$f" ] && [ ! -d "$f" ] || continue
        [ "${f##*/}" != jq ] || continue
        [ -e "$bin/${f##*/}" ] || ln -s "$f" "$bin/${f##*/}"
      done
    done
  fi
  printf '%s' "$bin"
}

# --- without jq: the Node reader resolves worktreeRoot (#275 review) ----------
if command -v node >/dev/null 2>&1; then
  NOJQ=$(nojq_path)
  echo "nojq" > nojq.js
  OUT3=$(PATH="$NOJQ" "$SCRIPT" --branch fix/nojq --title "fix(x): nojq" --only nojq.js --no-pr 2>&1)
  ok "promote without jq exits 0 (output: $OUT3)" $?
  [ -d "$REPO/.claude/worktrees/nojq" ]; ok "promote without jq creates the worktree under the default root" $?
fi

printf '\n%d passed, %d failed\n' "$PASS" "$FAIL"
[ "$FAIL" -eq 0 ]
