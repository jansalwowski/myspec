#!/usr/bin/env bash
# Regression fixture for bootstrap-scan.sh, the mechanical half of
# /myspec:bootstrap (#508).
#
# It must read the configured aiDir without a caller-set shell variable
# (#509), count stale session logs without moving them (#511), and print one
# summary line per finding: memory counts, both doctors, sessions, worktree
# health, branch lag only when asked and lagging, and the version line only
# when the versions differ. Also under macOS's bash 3.2 (lib/tests/old-bash.sh).
#
# Usage: bootstrap-scan.test.sh [path-to-script]

set -uo pipefail

SCRIPT="${1:-$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/../bootstrap-scan.sh}"
[ -x "$SCRIPT" ] || { echo "FATAL: script not executable: $SCRIPT" >&2; exit 1; }
# shellcheck source=lib/tests/old-bash.sh
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/old-bash.sh"
PLUGIN_VERSION=$(jq -r .frameworkVersion "$(dirname "$SCRIPT")/../framework-files/manifest.json")

ROOT=$(cd "$(mktemp -d)" && pwd -P)
trap 'rm -rf "$ROOT"' EXIT
REPO="$ROOT/repo"

PASS=0
FAIL=0
ok()   { PASS=$((PASS + 1)); }
fail() { FAIL=$((FAIL + 1)); printf 'FAIL  %s\n' "$1" >&2; }
has()  { grep -qF -- "$1" <<< "$OUT"; }

# ago <seconds> -> a touch -t stamp that long ago (BSD date, then GNU)
ago() { date -r $(( $(date +%s) - $1 )) +%Y%m%d%H%M 2>/dev/null || date -d "@$(( $(date +%s) - $1 ))" +%Y%m%d%H%M; }
git_() { git -c user.email=t@t -c user.name=t "$@"; }

mkdir -p "$REPO"
cd "$REPO" || exit 1
git_ init -q -b main .
printf '.claude/state/\n' > .gitignore
printf '{ "aiDir": "docs-ai", "frameworkVersion": "%s" }\n' "$PLUGIN_VERSION" > .myspec.json
M=docs-ai/memory
mkdir -p "$M/procedural" "$M/semantic" "$M/episodic"
printf '# Memory Index\n\n## Critical Procedural (What NOT to Do)\n- [P001](procedural/P001-x.md) never x\n- [S001](semantic/S001-y.md) y holds\n' > "$M/index.md"
printf '| ID | Hook | Anchor |\n|----|------|--------|\n| [P001](P001-x.md) | x | a |\n| [P002](P002-z.md) | z | a |\n' > "$M/procedural/index.md"
printf '| ID | Hook | Anchor |\n|----|------|--------|\n| [S001](S001-y.md) | y | a |\n' > "$M/semantic/index.md"
printf '| ID | Hook | Date |\n|----|------|------|\n' > "$M/episodic/index.md"
git_ add -A && git_ commit -q -m init

S="$REPO/.claude/state/sessions"
mkdir -p "$S"
printf -- '---\nstatus: active\ntopic: fresh-work\n---\n' > "$S/aaaaaaaa1111.md"
printf -- '---\nstatus: active\ntopic: midway\n---\n' > "$S/bbbbbbbb2222.md"
printf -- '---\nstatus: active\ntopic: old\n---\n' > "$S/cccccccc3333.md"
touch -t "$(ago 10800)" "$S/bbbbbbbb2222.md"
touch -t "$(ago 172800)" "$S/cccccccc3333.md"

# --- the main checkout, under every bash at hand --------------------------------
old_bash_dirs "$ROOT"
for dir in "${TEST_BASH_DIRS[@]}"; do
  label="main checkout${dir:+ under /bin/bash}"
  OUT=$(PATH="${dir:+$dir:}$PATH" "$SCRIPT" 2>"$ROOT/stderr"); STATUS=$?
  ERR=$(cat "$ROOT/stderr")
  [ "$STATUS" -eq 0 ] && ok || fail "$label: exits 0 (got $STATUS): $OUT $ERR"
  [ -z "$ERR" ] && ok || fail "$label: stderr is empty (got: $ERR)"
  has '**Memory**: Layer 1 2 entries | Layer 2 2 procedural, 1 semantic, 0 episodic rows' && ok \
    || fail "$label: memory counts read from the configured aiDir (got: $OUT)"
  has '**Active sessions**: 2: aaaaaaaa (fresh-work), bbbbbbbb (midway)' && ok || fail "$label: active sessions listed (got: $OUT)"
  has '**Dangling**: 1 session(s) 1-6h stale, run /myspec:session-clean' && ok || fail "$label: the 1-6h log is dangling (got: $OUT)"
  has '**Stale sessions**: 1 log(s) older than 6h, run /myspec:session-clean' && ok || fail "$label: the old log is counted (got: $OUT)"
  has '**Memory health**: ' && has '**Setup health**: ' && ok || fail "$label: both doctors report (got: $OUT)"
  # The fixture has setup errors; the hint names a path the Bash tool can run.
  has "**Setup health**: " && has " error(s)" && has "run \`node \"$(cd "$(dirname "$SCRIPT")" && pwd)/setup-doctor.mjs\"\` for details" && ok \
    || fail "$label: the doctor hint names the resolved lib path (got: $OUT)"
  has 'CLAUDE_PLUGIN_ROOT' && fail "$label: no unresolved variable is printed (got: $OUT)" || ok
  has 'myspec version' && fail "$label: equal versions print no version line (got: $OUT)" || ok
  has 'Worktree health' && fail "$label: no worktrees, no worktree line (got: $OUT)" || ok
  has 'Branch lag' && fail "$label: no branch flags, no lag line (got: $OUT)" || ok
done
[ -f "$S/cccccccc3333.md" ] && ok || fail "the stale log is not moved (#511)"
[ ! -e "$REPO/$M/sessions" ] && ok || fail "nothing is archived"
[ -z "$(git_ status --porcelain)" ] && ok || fail "the scan writes nothing tracked"

# --- slow checks ------------------------------------------------------------------
has 'Check health' && fail "no slow checks, no line (got: $OUT)" || ok
LEDGER="$REPO/.claude/state/slow-checks.tsv"
slow() {  # slow <key> <ms> <session> <seconds ago>
  printf 'check\t%s\tkey=%s\tms=%s\texit=0\tvia=hook\tsession=%s\tagent=\tbranch=x\t.\n' $(( $(date +%s) - $4 )) "$1" "$2" "$3" >> "$LEDGER"
}
slow 'once only' 900000 a 60; slow 'fast one' 60000 a 60; slow 'fast one' 60000 b 60; slow 'long ago' 900000 a 700000; slow 'long ago' 900000 b 700000
OUT=$("$SCRIPT" 2>/dev/null)
has 'Check health' && fail "one slow run, fast runs and old runs give no line (got: $OUT)" || ok
slow 'make test' 900000 a 7200; slow 'make test' 1000000 b 7200; slow 'make lint' 130000 a 60; slow 'make lint' 130000 a 60
for dir in "${TEST_BASH_DIRS[@]}"; do
  OUT=$(PATH="${dir:+$dir:}$PATH" "$SCRIPT" 2>/dev/null)
  # shellcheck disable=SC2016 # literal backticks: the line's markdown
  has '**Check health**: slow in the last 7 days: `make test` takes 15m 50s (2 slow runs in 2 session(s), 31m 40s in total, last 2h 0m ago); `make lint` takes 2m 10s (2 slow runs in 1 session(s), 4m 20s in total, last 1m ' && ok \
    || fail "the worst checks are named, the costliest first (got: $OUT)"
done
OUT=$(MYSPEC_DISABLE_HEALTH_WATCH=1 "$SCRIPT" 2>/dev/null)
has 'Check health' && fail "switched off, no line (got: $OUT)" || ok
rm "$LEDGER"

# --- versions -------------------------------------------------------------------
printf '{ "aiDir": "docs-ai", "frameworkVersion": "0.0.1" }\n' > .myspec.json
OUT=$("$SCRIPT" 2>/dev/null)
has "**myspec version**: plugin v$PLUGIN_VERSION ahead of project v0.0.1, run /myspec:update" && ok || fail "plugin ahead (got: $OUT)"
printf '{ "aiDir": "docs-ai", "frameworkVersion": "999.0.0" }\n' > .myspec.json
OUT=$("$SCRIPT" 2>/dev/null)
has "**myspec version**: plugin v$PLUGIN_VERSION behind project v999.0.0, update your plugin" && ok || fail "plugin behind (got: $OUT)"

# Pre-release versions (3.17.0-beta.1): the X.Y.Z core decides, then a
# pre-release sorts before its release.
eval "$(sed -n '/^semver_cmp() {/,/^}/p' "$SCRIPT")"
for c in "3.17.0-beta.1 3.16.0 1" "3.16.0 3.17.0-beta.1 -1" "3.17.0-beta.1 3.17.0-beta.1 0" \
         "3.17.0 3.17.0-rc.1 1" "3.17.0-rc.1 3.17.0 -1" "3.17.0-beta.1 3.17.0-rc.1 fail" "x.1.0 3.1.0 fail"; do
  read -r a b want <<EOF
$c
EOF
  got=$(semver_cmp "$a" "$b") || got=fail
  [ "$got" = "$want" ] && ok || fail "semver_cmp $a $b: want $want, got $got"
done
printf '{ "aiDir": "docs-ai", "frameworkVersion": "next" }\n' > .myspec.json
OUT=$("$SCRIPT" 2>/dev/null)
has "**myspec version**: project on vnext, plugin has v$PLUGIN_VERSION" && ok || fail "non-semver (got: $OUT)"
git_ checkout -q -- .myspec.json

# --- Layer 1 counts memory IDs, not every bullet --------------------------------
cp "$M/index.md" "$ROOT/index.bak"
printf '# Memory Index\n\n- procedural/index.md\n- semantic/index.md\n- episodic/index.md\n' > "$M/index.md"
OUT=$("$SCRIPT" 2>/dev/null)
has '**Memory**: Layer 1 0 entries' && has '**Layer 1**: empty while Layer 2 has 3 rows' && ok \
  || fail "pointer bullets are not entries (got: $OUT)"
printf '# Memory Index\n\n- **P001** never x\n' > "$M/index.md"
OUT=$("$SCRIPT" 2>/dev/null)
has '**Memory**: Layer 1 1 entries' && ok || fail "the bold-ID form is an entry (got: $OUT)"
cp "$ROOT/index.bak" "$M/index.md"

# --- without jq: the Node reader's aiDir is used, not .ai --------------------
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
# Without jq most hooks are off: the scan says so with the install command
# (#828), and says nothing about tools when both are there.
OUT=$("$SCRIPT" 2>/dev/null)
has '**Tools**' && fail "jq and node present: no Tools line (got: $OUT)" || ok
OUT=$(PATH="$(nojq_path)" "$SCRIPT" 2>/dev/null)
has '**Tools**: jq is not installed. Node.js reads the hook input instead' && has 'To install it: ' && ok \
  || fail "without jq, a Tools line says which hooks run on node and how to install jq (got: $OUT)"
[ "$(grep -c '^\*\*Tools\*\*' <<< "$OUT")" = 1 ] && ok || fail "without jq, one Tools line (got: $OUT)"
if command -v node >/dev/null 2>&1; then
  OUT=$(PATH="$(nojq_path)" "$SCRIPT" 2>/dev/null)
  has '**Memory**: Layer 1 2 entries | Layer 2 2 procedural, 1 semantic, 0 episodic rows' && ok \
    || fail "without jq, memory counts read from the configured aiDir (got: $OUT)"
fi

# --- worktrees ------------------------------------------------------------------
git_ worktree add -q -b fresh "$ROOT/fresh" >/dev/null 2>&1
OUT=$("$SCRIPT" 2>/dev/null)
has '**Worktree health**: clean (1 active)' && ok || fail "a fresh worktree is clean (got: $OUT)"
git_ -C "$ROOT/fresh" commit -q --allow-empty -m old --date "@$(( $(date +%s) - 864000 ))"
GIT_COMMITTER_DATE="@$(( $(date +%s) - 864000 ))" git_ -C "$ROOT/fresh" commit -q --amend --no-edit --allow-empty
git_ worktree add -q -b gone "$ROOT/gone" >/dev/null 2>&1
rm -rf "$ROOT/gone"
OUT=$("$SCRIPT" 2>/dev/null)
has '**Worktree health**: WARNING, 2 of 2 stale or orphaned; run /myspec:worktree-clean' && ok \
  || fail "an old and a missing worktree are flagged (got: $OUT)"
git_ worktree prune
# A prunable worktree whose directory is still there (its .git file gone):
# git log inside it would read the parent repository's fresh commit.
git_ -C "$ROOT/fresh" commit -q --allow-empty -m fresh
mkdir -p "$REPO/.claude/worktrees"
git_ worktree add -q -b kept "$REPO/.claude/worktrees/kept" >/dev/null 2>&1
rm -f "$REPO/.claude/worktrees/kept/.git"
OUT=$("$SCRIPT" 2>/dev/null)
has '**Worktree health**: WARNING, 1 of 2 stale or orphaned; run /myspec:worktree-clean' && ok \
  || fail "a prunable worktree with its directory is flagged (got: $OUT)"
git_ worktree prune
rm -rf "$REPO/.claude/worktrees"

# --- from a linked worktree: the main checkout's sessions ---------------------
OUT=$(cd "$ROOT/fresh" && "$SCRIPT" 2>/dev/null)
has '**Active sessions**: 2: ' && ok || fail "a linked worktree reads the main checkout's session logs (got: $OUT)"

# --- branch lag -------------------------------------------------------------------
git_ clone -q --bare "$REPO" "$ROOT/origin.git"
git_ remote add origin "$ROOT/origin.git"
git_ branch develop
git_ commit -q --allow-empty -m hotfix
git_ push -q origin main develop
OUT=$("$SCRIPT" --integration develop --release main 2>/dev/null)
has '**Branch lag**: develop is missing 1 commit(s) from main, merge main into develop before planning' && ok \
  || fail "the lag is reported with its count (got: $OUT)"
git_ push -q origin main:develop
OUT=$("$SCRIPT" --integration develop --release main 2>/dev/null)
has 'Branch lag' && fail "no lag, no line (got: $OUT)" || ok
OUT=$("$SCRIPT" --integration develop --release nosuch 2>/dev/null)
has '**Branch lag**: not checked, git fetch exited' && ok || fail "a failed fetch is reported (got: $OUT)"

# --- usage and outside a project ------------------------------------------------
"$SCRIPT" --bogus >/dev/null 2>&1; STATUS=$?
[ "$STATUS" -eq 2 ] && ok || fail "an unknown flag exits 2 (got $STATUS)"
mkdir -p "$ROOT/nowhere"
(cd "$ROOT/nowhere" && "$SCRIPT" >/dev/null 2>&1); STATUS=$?
[ "$STATUS" -eq 2 ] && ok || fail "outside git and any project exits 2 (got $STATUS)"

printf '\nbootstrap-scan: %d passed, %d failed\n' "$PASS" "$FAIL"
[ "$FAIL" -eq 0 ]
