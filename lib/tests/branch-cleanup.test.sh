#!/usr/bin/env bash
# Regression fixture for branch-cleanup.sh.
#
# The script is allowed to use `git branch -D`, which discards git's own
# unmerged-branch protection. Everything that keeps that safe lives in
# classify(), so classify() needs a fixture that models the ways a branch can
# look merged without being merged.
#
# Builds a synthetic repo with a squash-merge history and no network. Proof B
# (merged PR whose head contains the tip) runs against a stub `gh` on PATH
# that answers from JSON files; proofs A and C and every veto are exercised.
#
# Usage: branch-cleanup.test.sh [path-to-script]

set -uo pipefail

SCRIPT="${1:-$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/../branch-cleanup.sh}"
# shellcheck source=lib/tests/old-bash.sh
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/old-bash.sh"

if [ ! -x "$SCRIPT" ]; then
  echo "FATAL: script not executable: $SCRIPT" >&2
  exit 1
fi

ROOT=$(cd "$(mktemp -d)" && pwd -P)
REPO="$ROOT/repo"
mkdir -p "$REPO"
trap 'rm -rf "$ROOT"' EXIT

cd "$REPO" || exit 1
git init -q -b develop .
git config user.email t@t
git config user.name t

seed() { echo "$2" > "$1"; git add -A; git commit -qm "$3"; }
seed base.txt base init

git clone -q --bare . "$ROOT/origin.git"
git remote add origin "$ROOT/origin.git"
git push -q -u origin develop

mkbranch() { git checkout -q -b "$1" develop; }
squash_merge() {
  git checkout -q develop
  git merge -q --squash "$1" >/dev/null 2>&1 || true
  git commit -qm "squash: $1 (#999)"
}
# ago <seconds> -> that long before now, as touch -t takes it.
ago() { date -r $(( $(date +%s) - $1 )) +%Y%m%d%H%M 2>/dev/null || date -d "@$(( $(date +%s) - $1 ))" +%Y%m%d%H%M; }
# old_admin <worktree> [seconds ago] -> back-date the worktree and git's
# record of activity in it, HEAD's mtime and the time in each reflog entry
# (2020 unless given): `git worktree add` is itself git activity, which the
# in-use veto reads.
old_admin() {
  local admin t=202001010000 at=1577836800
  admin=$(git -C "$1" rev-parse --absolute-git-dir)
  if [ -n "${2:-}" ]; then t=$(ago "$2"); at=$(( $(date +%s) - $2 )); fi
  awk -v at="$at" 'BEGIN { FS = OFS = "\t" } {
      n = split($1, a, " "); a[n - 1] = at; l = a[1]
      for (i = 2; i <= n; i++) l = l " " a[i]
      $1 = l; print }' "$admin/logs/HEAD" > "$admin/logs/HEAD.tmp" && mv "$admin/logs/HEAD.tmp" "$admin/logs/HEAD"
  touch -t "$t" "$1" "$admin/HEAD" "$admin/logs/HEAD"
}

# 1. plain ancestor merge
mkbranch ff-merged;               seed a.txt A "add a"
git checkout -q develop; git merge -q --ff-only ff-merged

# 2. squash-merged, nothing after it
mkbranch squash-clean;            seed b.txt B1 b1; seed b2.txt B2 b2
squash_merge squash-clean

# 3. squash-merged, then more work pushed
mkbranch squash-then-more;        seed c.txt C1 c1
squash_merge squash-then-more
git checkout -q squash-then-more; seed c.txt C2-UNMERGED c2

# 4. never merged at all
mkbranch never-merged;            seed d.txt D d

# 5. squash-merged, then the base moved on over the same file
mkbranch base-moved;              seed e.txt E1 e1
squash_merge base-moved
git checkout -q develop;          seed e.txt E1-later "later edit"

# 6. content merged but the branch was never pushed
mkbranch unpushed;                seed f.txt F f
squash_merge unpushed

# 10. commits cherry-picked into the base, then the base moved on.
#     Neither A (content drifts) nor B (no PR in this fixture) can see this.
mkbranch picked;                  seed p.txt P1 "p1"
PICKED_SHA=$(git rev-parse HEAD)
git checkout -q develop
# Advance the base FIRST, so the branch is not merely an ancestor — otherwise
# the cheap ancestor test clears it and the case proves nothing about C.
seed diverge.txt D "base advances independently"
git cherry-pick "$PICKED_SHA" >/dev/null 2>&1
seed p.txt P1-later "later edit on the base"

# 11. one commit cherry-picked, one still only on the branch.
mkbranch picked-plus;             seed q.txt Q1 "q1"
PICKED_PLUS_SHA=$(git rev-parse HEAD)
git checkout -q develop
seed diverge2.txt D2 "base advances independently"
git cherry-pick "$PICKED_PLUS_SHA" >/dev/null 2>&1
git checkout -q picked-plus;      seed q2.txt Q2 "q2 never merged"

# 7 + 8. merged branches that own a worktree
mkbranch wt-clean;                seed g.txt G g
squash_merge wt-clean
mkbranch wt-dirty;                seed h.txt H h
squash_merge wt-dirty

git checkout -q develop
for b in ff-merged squash-clean squash-then-more never-merged base-moved wt-clean wt-dirty picked picked-plus; do
  git push -q origin "$b" 2>/dev/null || true
done

git worktree add -q "$ROOT/wt-clean" wt-clean
git worktree add -q "$ROOT/wt-dirty" wt-dirty
echo "scratch notes" > "$ROOT/wt-dirty/NOTES.txt"

# Creating a worktree is git activity in the last hour, which would mask the
# checks below; backdate both so the other rules are what decide.
old_admin "$ROOT/wt-clean"; old_admin "$ROOT/wt-dirty"

# 9. merged branches with clean worktrees, each with one sign of use or none.
# The top-level directory mtime is not a sign: a dependency re-link changes it.
for b in wt-live live-git live-session live-proc live-oldsession wt-gc; do
  mkbranch "$b"; seed "$b.txt" "$b" "$b"
  squash_merge "$b"
  git push -q origin "$b" 2>/dev/null || true
  git worktree add -q "$ROOT/$b" "$b"
  old_admin "$ROOT/$b"
done
git checkout -q develop
touch "$ROOT/wt-live"                                   # touched, nothing else
touch -t "$(ago 600)" "$(git -C "$ROOT/live-git" rev-parse --absolute-git-dir)/HEAD"  # HEAD moved 10min ago
mkdir -p .claude/state/sessions
jq -cn --arg r "$ROOT/live-session" --argjson at "$(date +%s)" \
  '{t:"write",root:$r,rel:"x.txt",kind:"code",via:"tool",at:$at}' > .claude/state/sessions/s0.jsonl
jq -cn --arg r "$ROOT/live-oldsession" --argjson at "$(( $(date +%s) - 7200 ))" \
  '{t:"write",root:$r,rel:"x.txt",kind:"code",via:"tool",at:$at}' >> .claude/state/sessions/s0.jsonl
(cd "$ROOT/live-proc/" && exec sleep 300) & LIVE_PROC=$!
# git gc rewrites every worktree's reflog, so its mtime is now; the entries
# keep their times. 2h old survives gc's reflog expiry and is outside 1h.
old_admin "$ROOT/wt-gc" 7200
git gc -q

RESULT=$("$SCRIPT" --base develop --no-fetch --no-fetch --json 2>/dev/null)
kill "$LIVE_PROC" 2>/dev/null; wait "$LIVE_PROC" 2>/dev/null

if [ -n "${DEBUG_VERDICTS:-}" ]; then
  printf '%s' "$RESULT" | jq -r '.[] | "\(.verdict)\t\(.branch)\t\(.proof)\(.detail)"' >&2
fi

PASS=0
FAIL=0

expect_detail() {  # expect_detail <branch> <substring> <description>
  local br="$1" want="$2" desc="$3" got
  got=$(printf '%s' "$RESULT" | jq -r --arg b "$br" '.[] | select(.branch==$b) | "\(.proof)\(.detail)"')
  case "$got" in
    *"$want"*) PASS=$((PASS + 1)) ;;
    *) FAIL=$((FAIL + 1))
       printf 'FAIL  %-24s %s\n      want text: %s\n      got:       %s\n' "$br" "$desc" "$want" "$got" >&2 ;;
  esac
}

expect() {  # expect <branch> <verdict> <description>
  local br="$1" want="$2" desc="$3" got
  got=$(printf '%s' "$RESULT" | jq -r --arg b "$br" '.[] | select(.branch==$b) | .verdict')

  if [ "$got" = "$want" ]; then
    PASS=$((PASS + 1))
  else
    FAIL=$((FAIL + 1))
    printf 'FAIL  %-24s want=%-6s got=%-6s  %s\n' "$br" "$want" "${got:-<none>}" "$desc" >&2
    printf '%s' "$RESULT" | jq -r --arg b "$br" '.[] | select(.branch==$b) | "      detail: \(.detail)"' >&2
  fi
}

expect ff-merged        DELETE "ancestor of base"
expect squash-clean     DELETE "squash-merged, content still equivalent"
expect squash-then-more KEEP   "work added after the squash merge"
expect never-merged     KEEP   "never merged"
expect base-moved       DELETE "single-commit squash keeps its patch-id, so C sees it"
expect unpushed         KEEP   "never pushed, no PR"
expect wt-clean         DELETE "merged, worktree clean and idle"
expect wt-dirty         KEEP   "worktree holds an untracked file"
expect wt-live          DELETE "worktree only touched within the hour: no sign of use"
expect live-git         KEEP   "git HEAD moved within the hour"
expect_detail live-git "may be in use: git activity in the last hour (otherwise DELETE: " "the 1h veto names the verdict it holds back"
expect live-session     KEEP   "a session wrote in the worktree within the hour"
expect_detail live-session "may be in use: a session worked in it in the last hour (otherwise DELETE: " "the session veto names the verdict it holds back"
expect live-proc        KEEP   "a process runs inside the worktree"
expect_detail live-proc "may be in use: a running process is inside it, PID $LIVE_PROC (sleep); close it to release the worktree (otherwise DELETE: " "the process veto names the process and the verdict it holds back"
expect wt-gc            DELETE "git gc moved the reflog mtime; its newest entry is 2h old"
expect live-oldsession  DELETE "a session event 2h old is outside the 1h window"
expect picked           DELETE "every commit cherry-picked into the base"
expect picked-plus      KEEP   "one commit still only on the branch"
expect develop          KEEP   "base and current branch"

# --help prints the whole header, Usage included.
if grep -q '^# Usage:' <<< "$("$SCRIPT" --help 2>/dev/null)"; then PASS=$((PASS + 1)); else FAIL=$((FAIL + 1)); echo "FAIL  --help omits the Usage section" >&2; fi

# A flag missing its value is a usage error, not an endless loop.
"$SCRIPT" --no-fetch --branch >/dev/null 2>&1 & BC=$!
( sleep 10; kill "$BC" 2>/dev/null ) & WD=$!
wait "$BC"; BC_STATUS=$?
kill "$WD" 2>/dev/null
if [ "$BC_STATUS" -eq 2 ]; then PASS=$((PASS + 1)); else FAIL=$((FAIL + 1)); echo "FAIL  --branch with no value should exit 2 (got $BC_STATUS)" >&2; fi

# --apply must refuse to act without an explicit branch list.
if "$SCRIPT" --base develop --no-fetch --apply >/dev/null 2>&1; then
  FAIL=$((FAIL + 1))
  echo "FAIL  --apply without --branch should refuse" >&2
else
  PASS=$((PASS + 1))
fi

# --apply on a vetoed branch must skip it and leave it in place.
"$SCRIPT" --base develop --no-fetch --apply --branch squash-then-more >/dev/null 2>&1
if git rev-parse --verify --quiet squash-then-more >/dev/null; then
  PASS=$((PASS + 1))
else
  FAIL=$((FAIL + 1))
  echo "FAIL  --apply deleted a branch that had work after the merge" >&2
fi

# --apply on a proven branch removes branch and worktree together, and runs
# the project's isolation.beforeRemove first, while the worktree is still
# there (#726).
if command -v jq >/dev/null 2>&1; then
  jq -n --arg l "$ROOT/before-remove.log" \
    '{isolation: {beforeRemove: ("[ -d {path} ] && echo \"$MYSPEC_BRANCH {path}\" >> \"" + $l + "\"")}}' > "$REPO/.myspec.json"
fi
"$SCRIPT" --base develop --no-fetch --apply --branch wt-clean >/dev/null 2>&1
if command -v jq >/dev/null 2>&1; then
  rm -f "$REPO/.myspec.json"
  if [ "$(cat "$ROOT/before-remove.log" 2>/dev/null)" = "wt-clean $ROOT/wt-clean" ]; then
    PASS=$((PASS + 1))
  else
    FAIL=$((FAIL + 1))
    echo "FAIL  --apply did not run isolation.beforeRemove before removing the worktree (log: $(cat "$ROOT/before-remove.log" 2>/dev/null))" >&2
  fi
fi
if git rev-parse --verify --quiet wt-clean >/dev/null || [ -d "$ROOT/wt-clean" ]; then
  FAIL=$((FAIL + 1))
  echo "FAIL  --apply left a provably-contained branch or its worktree behind" >&2
else
  PASS=$((PASS + 1))
fi

# --- Proof B: a merged PR whose head contains the tip ------------------------
# The stub gh answers `pr list --head <br>` from head-<br>.json and
# `api .../commits/<sha>/pulls` from commit-<sha>.json, and logs each call.
# `pr list` without --head is the listing of every PR: all head-*.json rows
# with headRefName added, newest first, cut at --limit; GH_LIST_FAIL fails
# it and GH_LIST_OMIT="<br>..." leaves those branches out.
# It answers only for origin's repository (-R / repos/ and --hostname), as
# gh resolving a fork to its upstream would not; a commit with no file is one
# GitHub never received (HTTP 422), and GH_FAIL fails like an offline or
# unauthenticated gh. Origin's URL names that repository, rewritten to the
# local bare repo by insteadOf. Each PR is squash-merged and the base then
# edits the same file, so proofs A and C both miss and only B can decide.
# PR heads are built in a second clone and published as refs/pull/<n>/head,
# so whether the head object is in this repo is up to each case.
GH_STUB="$ROOT/gh-stub"
mkdir -p "$GH_STUB/bin"
cat > "$GH_STUB/bin/gh" <<'STUB'
#!/usr/bin/env bash
echo "$*" >> "$GH_STUB/calls"
[ -z "${GH_FAIL:-}" ] || { echo "gh: offline" >&2; exit 1; }
f="" state=all repo="" host="" limit=30 listing=1
case "$1 $2" in
  "pr list")
    while [ "$#" -gt 0 ]; do
      case "$1" in --head) f="$GH_STUB/head-$2.json"; listing="" ;; --state) state="$2" ;; -R) repo="$2" ;; --limit) limit="$2" ;; esac
      shift
    done
    [ "$repo" = github.example/acme/widget ] || { echo '[]'; exit 0; }
    if [ -n "$listing" ]; then
      [ -z "${GH_LIST_FAIL:-}" ] || { echo "gh: listing failed" >&2; exit 1; }
      for j in "$GH_STUB"/head-*.json; do
        [ -f "$j" ] || continue
        b="${j##*/head-}"; b="${b%.json}"
        case " ${GH_LIST_OMIT:-} " in *" $b "*) continue ;; esac
        jq -c --arg b "$b" '.[] | .headRefName = $b' "$j"
      done | jq -sc --argjson n "$limit" 'sort_by(-.number) | .[:$n]'
      exit 0
    fi ;;
  api\ *)
    shift
    while [ "$#" -gt 0 ]; do
      case "$1" in
        --hostname) host="$2"; shift ;;
        repos/acme/widget/commits/*/pulls) sha="${1%/pulls}"; f="$GH_STUB/commit-${sha##*/}.json" ;;
      esac
      shift
    done
    [ "$host" = github.example ] && [ -n "$f" ] || { echo '[]'; exit 0; }
    [ -f "$f" ] || { echo '{"message":"No commit found for SHA"}'; echo "gh: HTTP 422" >&2; exit 1; } ;;
esac
[ -n "$f" ] && [ -f "$f" ] || { echo '[]'; exit 0; }
jq -c --arg s "$state" '[.[] | select($s == "all" or ((.state // "") | ascii_downcase) == $s)]' "$f"
STUB
chmod +x "$GH_STUB/bin/gh"
export GH_STUB
# gh_head <branch> <head sha> <STATE> <number> [base]
gh_head()   { printf '[{"state":"%s","headRefOid":"%s","number":%s,"baseRefName":"%s"}]\n' "$3" "$2" "$4" "${5:-develop}" > "$GH_STUB/head-$1.json"; }
# gh_commit <sha> <head sha> <number>: a PR merged into develop
gh_commit() { printf '[{"state":"closed","merged_at":"2026-01-01T00:00:00Z","number":%s,"head":{"sha":"%s"},"base":{"ref":"develop"}}]\n' "$3" "$2" > "$GH_STUB/commit-$1.json"; }
FORGE_URL=https://github.example/acme/widget.git
git config "url.$ROOT/origin.git.insteadOf" "$FORGE_URL"
git remote set-url origin "$FORGE_URL"

OTHER="$ROOT/other"
git checkout -q develop; git push -q origin develop
git clone -q "$ROOT/origin.git" "$OTHER"
git -C "$OTHER" config user.email t@t; git -C "$OTHER" config user.name t
oseed() { echo "$2" > "$OTHER/$1"; git -C "$OTHER" add -A; git -C "$OTHER" commit -qm "$3"; }
# other_merge <ref> <n> <file>: publish <ref> as PR <n>'s head, squash-merge it,
# then edit <file> on the base so content and patch-ids both drift.
other_merge() {
  git -C "$OTHER" push -q -f origin "$1:refs/pull/$2/head"
  git -C "$OTHER" checkout -q develop
  git -C "$OTHER" pull -q --ff-only origin develop
  git -C "$OTHER" merge -q --squash "$1" >/dev/null 2>&1
  git -C "$OTHER" commit -qm "squash (#$2)"
  oseed "$3" "$3-later" "later edit to $3"
  git -C "$OTHER" push -q origin develop
}
sync_develop() { git fetch -q --prune origin; git checkout -q develop; git merge -q --ff-only origin/develop; }

# pb-behind, pb-fetch: pushed at the local tip; a review fix was pushed to the
# PR from elsewhere, so the local tip is behind the merged head. pb-behind has
# the head object locally; pb-fetch must fetch it.
for spec in pb-behind:21 pb-fetch:22; do
  b="${spec%:*}" n="${spec#*:}"
  mkbranch "$b"; seed "$b.txt" "$b-1" "$b one"; git push -q -u origin "$b"
  git -C "$OTHER" fetch -q origin
  git -C "$OTHER" checkout -q -b "$b" "origin/$b"
  oseed "$b.txt" "$b-2" "$b review fix"
  gh_head "$b" "$(git -C "$OTHER" rev-parse HEAD)" MERGED "$n"
  other_merge "$b" "$n" "$b.txt"
  git -C "$OTHER" push -q origin --delete "$b"
done

# pr-31, pr-32: a local name apart from the PR's head branch
# (`fetch pull/N/head:pr-N`), no upstream, then the PR got one more commit.
# Only the commit lookup finds it. pr-32's name also matches an older merged
# PR that does not contain it, which must not stop the commit lookup.
for n in 31 32; do
  git -C "$OTHER" checkout -q -b "feat-$n" develop; oseed "pr$n.txt" one "pr$n one"
  git -C "$OTHER" push -q origin "HEAD:refs/pull/$n/head"
  git fetch -q origin "refs/pull/$n/head:pr-$n"
  oseed "pr$n.txt" two "pr$n two"
  gh_commit "$(git rev-parse "pr-$n")" "$(git -C "$OTHER" rev-parse HEAD)" "$n"
  other_merge "feat-$n" "$n" "pr$n.txt"
done
gh_head pr-32 "$(git rev-parse develop)" MERGED 12

# pb-extra, pr-41: the merged head is in the branch, plus one commit that never
# reached any PR. pb-extra is found by name; pr-41's tip was never pushed, so
# GitHub knows no PR for it.
mkbranch pb-extra; seed pb-extra.txt x "pb-extra"; git push -q -u origin pb-extra
gh_head pb-extra "$(git rev-parse pb-extra)" MERGED 23
git -C "$OTHER" fetch -q origin
other_merge origin/pb-extra 23 pb-extra.txt
git -C "$OTHER" push -q origin --delete pb-extra
git -C "$OTHER" checkout -q -b feat-41 develop; oseed pr41.txt one "pr41"
git -C "$OTHER" push -q origin "HEAD:refs/pull/41/head"
git fetch -q origin "refs/pull/41/head:pr-41"
gh_commit "$(git rev-parse pr-41)" "$(git rev-parse pr-41)" 41
other_merge feat-41 41 pr41.txt
sync_develop
git checkout -q pb-extra; seed pb-extra-2.txt y "never in a PR"
git checkout -q pr-41;    seed pr41-2.txt y "never in a PR"

# pb-closed: pushed, its PR closed without merging.
mkbranch pb-closed; seed pb-closed.txt z "pb-closed"; git push -q -u origin pb-closed
gh_head pb-closed "$(git rev-parse pb-closed)" CLOSED 51
# pb-stack: its PR merged into feature-a, whose own PR never merged, so none
# of it reached develop.
mkbranch pb-stack; seed pb-stack.txt s "pb-stack"; git push -q -u origin pb-stack
gh_head pb-stack "$(git rev-parse pb-stack)" MERGED 61 feature-a
git checkout -q develop
git fetch -q origin refs/pull/21/head

PB="--branch pb-behind --branch pb-fetch --branch pr-31 --branch pr-32 --branch pb-extra --branch pr-41 --branch pb-closed --branch pb-stack"
# shellcheck disable=SC2086 # PB is a word list
RESULT=$(PATH="$GH_STUB/bin:$PATH" "$SCRIPT" --base develop --no-fetch --json $PB 2>/dev/null)
expect        pb-behind DELETE "tip behind the merged PR head, head present"
expect_detail pb-behind "tip contained in merged PR #21 head" "proof names the PR"
expect        pb-fetch  KEEP   "--no-fetch: head object absent, so no proof"
expect_detail pb-fetch  "is not available locally" "says the head is missing, not that work was added"
expect        pr-31     KEEP   "--no-fetch: renamed branch, head object absent"
expect        pb-extra  KEEP   "a commit after the merged head"
expect_detail pb-extra  "work added after the merge" "names the unmerged work"
expect        pr-41     KEEP   "renamed branch whose tip GitHub never received"
expect_detail pr-41     "local-only work" "an unknown commit finds no PR"
expect        pb-closed KEEP   "PR closed unmerged"
expect_detail pb-closed "PR #51 closed unmerged" "names the closed PR"
expect        pb-stack  KEEP   "PR merged into a branch that never reached the base"
expect_detail pb-stack  "PR #61 merged into feature-a, not develop" "names where it merged"

# shellcheck disable=SC2086 # PB is a word list
RESULT=$(PATH="$GH_STUB/bin:$PATH" "$SCRIPT" --base develop --json $PB 2>/dev/null)
expect        pb-fetch  DELETE "head fetched from refs/pull/22/head"
expect        pr-31     DELETE "renamed branch found by commit, head fetched"
expect_detail pr-31     "tip contained in merged PR #31 head" "proof names the PR"
expect        pr-32     DELETE "a name match that proves nothing falls through to the commit lookup"
expect_detail pr-32     "tip contained in merged PR #32 head" "proof names the commit's PR"
expect        pb-extra  KEEP   "still KEEP when fetching is allowed"
expect        pr-41     KEEP   "still KEEP when fetching is allowed"

# --- one PR listing instead of one gh call per branch ------------------------
# With 4 or more candidates the names are looked up in one `gh pr list`
# (no --head), newest first. pb_run <env...> runs the PB set under it.
# shellcheck disable=SC2086 # PB is a word list
pb_run() { : > "$GH_STUB/calls"; RESULT=$(env "$@" PATH="$GH_STUB/bin:$PATH" "$SCRIPT" --base develop --no-fetch --json $PB 2>/dev/null); }
called() { grep -qx -- "$1" <<< "$(sed 's/ --state.*//' "$GH_STUB/calls")"; }
check() {  # check <0|1 want> <description> <command...>
  local want="$1" desc="$2" got; shift 2
  if "$@"; then got=0; else got=1; fi
  if [ "$got" = "$want" ]; then PASS=$((PASS + 1)); else FAIL=$((FAIL + 1)); printf 'FAIL  %s\n      calls: %s\n' "$desc" "$(tr '\n' '|' < "$GH_STUB/calls")" >&2; fi
}
LIST="pr list -R github.example/acme/widget"

# (a) + (d): every name answered from the listing; the head checks still run.
pb_run GH_X=1
check 0 "the listing is read once" [ "$(grep -c -- '--limit 1000' "$GH_STUB/calls")" = 1 ]
check 1 "a branch in the listing is not asked about by name" grep -q -- '--head' "$GH_STUB/calls"
expect        pb-behind DELETE "listing: tip behind the merged head"
expect_detail pb-behind "tip contained in merged PR #21 head" "listing: proof names the PR"
expect        pb-extra  KEEP   "listing: a commit after the merged head is still unmerged work"
expect_detail pb-extra  "work added after the merge" "listing: names the unmerged work"
expect_detail pb-closed "PR #51 closed unmerged" "listing: names the closed PR"
expect_detail pb-stack  "PR #61 merged into feature-a, not develop" "listing: names where it merged"
expect        pr-32     DELETE "listing: a name match that proves nothing still falls through to the commit lookup"

# A complete listing is the whole answer: a branch absent from it has no PR.
pb_run GH_LIST_OMIT=pb-behind
check 1 "a branch absent from a complete listing is not asked about by name" called "$LIST --head pb-behind"
expect        pb-behind KEEP   "absent from a complete listing: no PR"

# (b) A listing cut at its limit: an absent branch is asked about by name.
pb_run BRANCH_CLEANUP_PR_LIMIT=3
check 0 "a branch absent from a cut listing is asked about by name" called "$LIST --head pb-behind"
expect        pb-behind DELETE "absent from a cut listing: found by name"
expect        pb-extra  KEEP   "cut listing: still unmerged work"

# A cut listing that holds only a newer PR of the branch: its rows prove
# nothing, so the branch is asked about by name and the older merged PR found.
cp "$GH_STUB/head-pb-behind.json" "$GH_STUB/head-pb-behind.saved"
jq -c '[{state:"CLOSED",headRefOid:"0000000000000000000000000000000000000000",number:70,baseRefName:"develop"}] + .' \
  "$GH_STUB/head-pb-behind.saved" > "$GH_STUB/head-pb-behind.json"
pb_run BRANCH_CLEANUP_PR_LIMIT=1
check 0 "a branch whose cut-listing rows prove nothing is asked about by name" called "$LIST --head pb-behind"
expect        pb-behind DELETE "older merged PR past the listing's limit"
mv "$GH_STUB/head-pb-behind.saved" "$GH_STUB/head-pb-behind.json"

# (c) The listing fails: every name is asked about on its own.
pb_run GH_LIST_FAIL=1
check 0 "a failed listing falls back to per-branch calls" called "$LIST --head pb-behind"
check 0 "a failed listing falls back for every branch" [ "$(grep -c -- '--head' "$GH_STUB/calls")" = 8 ]
expect        pb-behind DELETE "failed listing: found by name"
expect        pb-extra  KEEP   "failed listing: still unmerged work"

# An empty listing is not trusted as "no PR anywhere": asked by name.
pb_run GH_LIST_OMIT="pb-behind pb-fetch pr-32 pb-extra pb-closed pb-stack"
check 0 "an empty listing falls back to per-branch calls" called "$LIST --head pb-behind"
expect        pb-behind DELETE "empty listing: found by name"

RESULT=$(GH_FAIL=1 PATH="$GH_STUB/bin:$PATH" "$SCRIPT" --base develop --no-fetch --json --branch pr-31 2>/dev/null)
expect        pr-31     KEEP   "gh failing (offline, unauthenticated) fails open to KEEP"

# --apply classifies twice (audit, then re-verify); gh is asked once per key.
# One named branch is under the listing's 4-candidate floor: asked by name.
: > "$GH_STUB/calls"
PATH="$GH_STUB/bin:$PATH" "$SCRIPT" --base develop --no-fetch --apply --branch pr-32 >/dev/null 2>&1
if git rev-parse --verify --quiet pr-32 >/dev/null; then
  FAIL=$((FAIL + 1)); echo "FAIL  --apply kept pr-32, proven by its commit's PR" >&2
elif [ "$(grep -c '' "$GH_STUB/calls")" -eq 2 ]; then
  PASS=$((PASS + 1))
else
  FAIL=$((FAIL + 1)); printf 'FAIL  --apply repeated gh calls:\n%s\n' "$(cat "$GH_STUB/calls")" >&2
fi

git remote set-url origin "$ROOT/origin.git"
git config --unset "url.$ROOT/origin.git.insteadOf"

# --- --unattended: the vetoes for a caller that removes without asking ------
# Merged, pushed branches, each with a clean worktree idle past the 1h veto;
# one condition each that only --unattended honours.
printf '*.local\nnode_modules/\n__pycache__/\n.idea/\n.env\nout/\n.claude/state/\n' > .gitignore; git add .gitignore; git commit -qm ignore; git push -q origin develop
for b in uw-git uw-session uw-proc uw-ignored uw-idle uw-deps uw-nested uw-outenv uw-link uw-state uw-statefile; do
  mkbranch "$b"; seed "$b.txt" "$b" "$b"
  squash_merge "$b"
  git push -q origin "$b"
  git worktree add -q "$ROOT/$b" "$b"
  touch -t 202001010000 "$ROOT/$b"
done
git checkout -q develop
for b in uw-session uw-proc uw-ignored uw-idle uw-deps uw-nested uw-outenv uw-link uw-state uw-statefile; do old_admin "$ROOT/$b"; done
old_admin "$ROOT/uw-git" 7200   # inside 24h, outside 1h
mkdir -p .claude/state/sessions
jq -cn --arg r "$ROOT/uw-session" --argjson at "$(date +%s)" \
  '{t:"write",root:$r,rel:"x.txt",kind:"code",via:"tool",at:$at}' > .claude/state/sessions/s1.jsonl
(cd "$ROOT/uw-proc/" && exec sleep 300) & PROC=$!
echo secret > "$ROOT/uw-ignored/dev.local"; touch -t 202001010000 "$ROOT/uw-ignored"
# Dependencies and caches are rebuilt by an install: they do not hold it.
mkdir -p "$ROOT/uw-deps/node_modules/pkg" "$ROOT/uw-deps/src/__pycache__"
touch "$ROOT/uw-deps/node_modules/pkg/index.js" "$ROOT/uw-deps/src/__pycache__/m.pyc"
mkdir -p "$ROOT/uw-deps/.idea"; touch "$ROOT/uw-deps/.idea/workspace.xml"
touch -t 202001010000 "$ROOT/uw-deps"
# A secret under a directory named like build output is still a secret.
mkdir -p "$ROOT/uw-nested/docker/build"; echo s > "$ROOT/uw-nested/docker/build/.env"
touch -t 202001010000 "$ROOT/uw-nested"
# A secret put directly in an ignored output directory.
mkdir -p "$ROOT/uw-outenv/out"; echo s > "$ROOT/uw-outenv/out/.env"
touch -t 202001010000 "$ROOT/uw-outenv"
# implement-state.sh's link to the main checkout's state holds nothing; a
# real file next to it does.
mkdir -p "$ROOT/run-state/f"; echo t > "$ROOT/run-state/f/task-1.md"
for b in uw-state uw-statefile; do
  mkdir -p "$ROOT/$b/.claude/state/implement"
  ln -s "$ROOT/run-state/f" "$ROOT/$b/.claude/state/implement/f"
done
mkdir "$ROOT/uw-statefile/.claude/state/implement/g"; echo t > "$ROOT/uw-statefile/.claude/state/implement/g/task-1.md"
touch -t 202001010000 "$ROOT/uw-state" "$ROOT/uw-statefile"
# An isolation decision recorded through a symlink to the worktree.
ln -s "$ROOT/uw-link" "$ROOT/uw-link-alias"
jq -cn --arg p "$ROOT/uw-link-alias" --argjson at "$(date +%s)" \
  '{t:"isolation",mode:"worktree",path:$p,at:$at}' > .claude/state/sessions/s2.jsonl
sleep 1

RESULT=$("$SCRIPT" --base develop --no-fetch --json --unattended 2>/dev/null)
expect uw-git     KEEP   "--unattended: git activity in the worktree in the last 24h"
expect_detail uw-git "may be in use: git activity in the last 24h (otherwise DELETE: " "the unattended veto names the verdict it holds back"
expect uw-session KEEP   "--unattended: a session wrote in the worktree in the last 24h"
expect uw-proc    KEEP   "--unattended: a process runs inside the worktree"
expect uw-ignored KEEP   "--unattended: the worktree holds an ignored file"
expect uw-idle    DELETE "--unattended: none of the above"
expect uw-deps    DELETE "--unattended: only regenerable ignored files (node_modules, __pycache__, .idea)"
expect uw-nested  KEEP   "--unattended: docker/build/.env is not build output"
expect uw-outenv  KEEP   "--unattended: a .env directly inside ignored out/"
expect uw-link    KEEP   "--unattended: an isolation path recorded through a symlink"
expect uw-state   DELETE "--unattended: only implement-state.sh's link to the run state"
expect uw-statefile KEEP "--unattended: a real file beside that link"
kill "$PROC" 2>/dev/null; wait "$PROC" 2>/dev/null

RESULT=$("$SCRIPT" --base develop --no-fetch --json 2>/dev/null)
expect uw-git     DELETE "without --unattended the 24h vetoes do not apply"
expect uw-ignored DELETE "without --unattended an ignored file does not hold it"

# The process list is read once per run, not once per worktree it checks.
mkdir -p "$ROOT/lsof-stub"
printf '#!/bin/sh\necho call >> "%s/lsof-calls"\n' "$ROOT" > "$ROOT/lsof-stub/lsof"; chmod +x "$ROOT/lsof-stub/lsof"
PATH="$ROOT/lsof-stub:$PATH" "$SCRIPT" --base develop --no-fetch --json >/dev/null 2>&1
CALLS=$(wc -l < "$ROOT/lsof-calls" 2>/dev/null | tr -d ' ')
if [ "$CALLS" = 1 ]; then PASS=$((PASS + 1)); else FAIL=$((FAIL + 1)); echo "FAIL  lsof should run once per audit (ran ${CALLS:-0} times)" >&2; fi

# --- a branch that shares its name with a tag or a remote ref ------------------
# Git reads a bare name as the tag first, and lists such a branch as
# "heads/<name>", which matches no worktree and cannot be deleted.
AMB="$ROOT/ambiguous"
git init -q -b develop "$AMB"
amb() { git -C "$AMB" -c user.email=t@t -c user.name=t "$@"; }
amb_seed() { echo "$1" > "$AMB/$1.txt"; amb add -A; amb commit -qm "$1"; }
amb_seed base
for b in amb-remote amb-wt amb-tag; do
  amb checkout -q -b "$b" develop; amb_seed "$b"
  amb config "branch.$b.remote" origin
done
amb checkout -q develop
amb merge -q --no-edit amb-remote >/dev/null; amb merge -q --no-edit amb-wt >/dev/null
amb update-ref refs/remotes/amb-remote develop   # as in a remote of that name
amb update-ref refs/remotes/amb-wt develop
amb tag amb-tag develop                          # the tag is merged, the branch is not
amb worktree add -q "$ROOT/amb-wt" amb-wt 2>/dev/null; echo x > "$ROOT/amb-wt/NOTES.txt"

RESULT=$(cd "$AMB" && "$SCRIPT" --base develop --no-fetch --json 2>/dev/null)
expect amb-remote DELETE "listed by its bare name despite a remote ref of that name"
expect amb-wt     KEEP   "its dirty worktree is still found"
expect_detail amb-wt "uncommitted or untracked" "the hold names the dirty worktree"
expect amb-tag    KEEP   "unmerged branch, merged tag of the same name"
(cd "$AMB" && "$SCRIPT" --base develop --no-fetch --apply --branch amb-remote --branch amb-tag >/dev/null 2>&1)
if amb show-ref --verify --quiet refs/heads/amb-remote; then FAIL=$((FAIL + 1)); echo "FAIL  --apply kept amb-remote, merged, sharing its name with a remote ref" >&2; else PASS=$((PASS + 1)); fi
if amb show-ref --verify --quiet refs/heads/amb-tag; then PASS=$((PASS + 1)); else FAIL=$((FAIL + 1)); echo "FAIL  --apply deleted unmerged amb-tag on the strength of the tag" >&2; fi

# The base and the current branch, each shadowed by a tag.
amb tag develop refs/heads/amb-tag
RESULT=$(cd "$AMB" && "$SCRIPT" --base develop --no-fetch --json 2>/dev/null)
expect amb-tag    KEEP   "contained in the tag named develop, not in the branch"
expect_detail develop "current branch" "current branch recognized despite a tag of that name"

# --- #378: empty arrays under bash < 4.4 ---------------------------------------
# --json with no row to print, under every bash at hand (lib/tests/old-bash.sh).
old_bash_dirs "$ROOT"
# No local branch at all: a detached HEAD with the base a tag.
E378="$ROOT/no-branches-378"
git init -q -b main "$E378"
git -C "$E378" -c user.email=t@t -c user.name=t commit -q --allow-empty -m init
git -C "$E378" tag v1; git -C "$E378" checkout -q --detach; git -C "$E378" branch -q -D main
for dir in "${TEST_BASH_DIRS[@]}"; do
  on="${dir:+ under /bin/bash}"
  OUT=$(PATH="${dir:+$dir:}$PATH" "$SCRIPT" --base develop --no-fetch --json --unattended --branch nope 2>"$ROOT/err-378" | jq -c . 2>/dev/null)
  if [ "$OUT" = "[]" ] && ! grep -q 'unbound variable' "$ROOT/err-378"; then PASS=$((PASS + 1)); else FAIL=$((FAIL + 1)); echo "FAIL  --json with every named branch missing prints []$on (got: $OUT; $(cat "$ROOT/err-378"))" >&2; fi
  OUT=$(cd "$E378" && PATH="${dir:+$dir:}$PATH" "$SCRIPT" --base v1 --no-fetch --json 2>"$ROOT/err-378" | jq -c . 2>/dev/null)
  if [ "$OUT" = "[]" ] && ! grep -q 'unbound variable' "$ROOT/err-378"; then PASS=$((PASS + 1)); else FAIL=$((FAIL + 1)); echo "FAIL  --json with no local branch prints []$on (got: $OUT; $(cat "$ROOT/err-378"))" >&2; fi
done

printf '\n%d passed, %d failed\n' "$PASS" "$FAIL"
[ "$FAIL" -eq 0 ]
