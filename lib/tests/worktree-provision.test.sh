#!/usr/bin/env bash
# Regression fixture for worktree-provision.sh: the per-entry lockfile guard,
# the provision record the Stop hook compares (.claude/state/provision.json),
# copy, clean and install.
#
# Each isolation.provision.symlink entry is skipped when the branch changes a
# lockfile that pins it, for any ecosystem: a vendor/ link survived a
# composer.lock change before, because the guard only knew node_modules. The
# entry-to-lockfile map lives in the script itself; the Stop hook knows none
# of it and reads the record instead.
#
# Usage: worktree-provision.test.sh [path-to-script]

set -uo pipefail
# shellcheck source=lib/tests/parts.sh
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/parts.sh"
parts "1 2 3" "$@"

HERE=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
SCRIPT="${1:-$HERE/../worktree-provision.sh}"
DOCTOR="$HERE/../setup-doctor.mjs"

ROOT=$(cd "$(mktemp -d)" && pwd -P)
trap 'rm -rf "$ROOT"' EXIT

PASS=0
FAIL=0
ok()   { PASS=$((PASS + 1)); }
fail() { FAIL=$((FAIL + 1)); printf 'FAIL  %s\n' "$1" >&2; }

# run_case <name> <dir> <lockfile> <symlink-json> -> checks link, then skip
run_case() {
  local main="$ROOT/$1" out
  mkdir -p "$main/$2/pkg"
  git init -q -b main "$main"
  git -C "$main" config user.email t@t
  git -C "$main" config user.name t
  printf '%s\n' "$2" > "$main/.gitignore"
  printf 'v1\n' > "$main/$3"
  printf '{"isolation":{"provision":{"symlink":%s}}}\n' "$4" > "$main/.myspec.json"
  git -C "$main" add -A
  git -C "$main" commit -q -m init

  git -C "$main" worktree add -q -b same "$ROOT/$1-same" main
  bash "$SCRIPT" "$ROOT/$1-same" --base main >/dev/null
  [ -L "$ROOT/$1-same/$2" ] && ok || fail "$1: $2 is linked when $3 is unchanged"
  grep -qxF -- "$2" "$(git -C "$ROOT/$1-same" rev-parse --git-path info/exclude)" && ok \
    || fail "$1: linked $2 is listed in info/exclude"

  git -C "$main" worktree add -q -b bump "$ROOT/$1-bump" main
  printf 'v2\n' > "$ROOT/$1-bump/$3"
  git -C "$ROOT/$1-bump" commit -q -am bump
  out=$(bash "$SCRIPT" "$ROOT/$1-bump" --base main)
  [ ! -e "$ROOT/$1-bump/$2" ] && ok || fail "$1: $2 is not linked when $3 changed"
  grep -qF "not linking $2" <<< "$out" && ok || fail "$1: output names the skipped $2"

  # Without --base the lockfiles are compared with the main checkout's copies.
  git -C "$main" worktree add -q -b nobase "$ROOT/$1-nobase" bump
  out=$(bash "$SCRIPT" "$ROOT/$1-nobase")
  [ ! -e "$ROOT/$1-nobase/$2" ] && ok || fail "$1: $2 is not linked without --base when $3 differs from the main checkout"
  grep -qF "$3 differs from the main checkout — not linking $2" <<< "$out" && ok \
    || fail "$1: output names the lockfile that differs from the main checkout (got: $out)"
}

# new_main <name> <myspec-json> -> an empty main checkout with that config
new_main() {
  local main="$ROOT/$1"
  mkdir -p "$main"
  git init -q -b main "$main"
  git -C "$main" config user.email t@t
  git -C "$main" config user.name t
  printf 'vendor\nnode_modules\n.venv\n' > "$main/.gitignore"
  printf '%s\n' "$2" > "$main/.myspec.json"
  printf '%s\n' "$main"
}
commit_all() { git -C "$1" add -A; git -C "$1" commit -q -m "$2"; }

# wt_for <main> <name> -> a fresh worktree of main
wt_for() {
  git -C "$1" worktree add -q -b "$2" "$ROOT/$2" main
  printf '%s\n' "$ROOT/$2"
}

sha() { if command -v sha256sum >/dev/null 2>&1; then sha256sum < "$1"; else shasum -a 256 < "$1"; fi | cut -d' ' -f1; }
rec() { jq -r "$2" "$1/.claude/state/provision.json" 2>/dev/null; }

# Clone fallback: where neither --reflink=auto nor -c works, a plain copy.
SHIMDIR="$ROOT/cp-shim"
mkdir -p "$SHIMDIR/lib"
# shellcheck disable=SC2016 # expanded by the shell that runs it, not here
printf '#!/bin/sh\nfor a in "$@"; do case "$a" in -c|--reflink*) echo "cp: illegal option" >&2; exit 64 ;; esac; done\nexec /bin/cp "$@"\n' > "$SHIMDIR/cp"
chmod +x "$SHIMDIR/cp"
sed "s#/bin/cp #$SHIMDIR/cp #g" "$SCRIPT" > "$SHIMDIR/lib/worktree-provision.sh"
cp "$(dirname "$SCRIPT")/myspec-config.sh" "$(dirname "$SCRIPT")/myspec-config.schema.json" "$(dirname "$SCRIPT")/glob-regex.sh" \
  "$(dirname "$SCRIPT")/hook-core.sh" "$(dirname "$SCRIPT")/dep-dir.sh" "$SHIMDIR/lib/"

if part 1; then
run_case php vendor composer.lock '["vendor"]'
run_case ruby vendor Gemfile.lock '["vendor/"]'
run_case py .venv uv.lock '[".venv"]'
run_case node node_modules pnpm-lock.yaml '["node_modules"]'
run_case obj deps deps.lock '[{"path":"deps","lockfiles":["deps.lock"]}]'
run_case objinfer vendor composer.lock '[{"path":"vendor"}]'

# --- a change to an unrelated lockfile does not skip the entry --------------
MAIN="$ROOT/mixed"
mkdir -p "$MAIN/vendor/pkg" "$MAIN/node_modules/pkg"
git init -q -b main "$MAIN"
git -C "$MAIN" config user.email t@t
git -C "$MAIN" config user.name t
printf 'vendor\nnode_modules\n' > "$MAIN/.gitignore"
printf 'v1\n' > "$MAIN/composer.lock"
printf 'v1\n' > "$MAIN/package-lock.json"
printf '{"isolation":{"provision":{"symlink":["vendor","node_modules"]}}}\n' > "$MAIN/.myspec.json"
git -C "$MAIN" add -A
git -C "$MAIN" commit -q -m init
git -C "$MAIN" worktree add -q -b bump "$ROOT/mixed-wt" main
printf 'v2\n' > "$ROOT/mixed-wt/package-lock.json"
git -C "$ROOT/mixed-wt" commit -q -am bump
bash "$SCRIPT" "$ROOT/mixed-wt" --base main >/dev/null
[ -L "$ROOT/mixed-wt/vendor" ] && ok || fail "mixed: vendor is linked when only package-lock.json changed"
[ ! -e "$ROOT/mixed-wt/node_modules" ] && ok || fail "mixed: node_modules is skipped when package-lock.json changed"

# --- one malformed entry does not drop the others ----------------------------
M=$(new_main malformed '{"isolation":{"provision":{"symlink":["node_modules",{"path":"vendor","lockfiles":"composer.lock"},42]}}}')
mkdir -p "$M/node_modules/pkg" "$M/vendor/pkg"; printf 'v1\n' > "$M/composer.lock"; commit_all "$M" init
git -C "$M" worktree add -q -b bump "$ROOT/malformed-wt" main
printf 'v2\n' > "$ROOT/malformed-wt/composer.lock"; git -C "$ROOT/malformed-wt" commit -q -am bump
bash "$SCRIPT" "$ROOT/malformed-wt" --base main >/dev/null
[ -L "$ROOT/malformed-wt/node_modules" ] && ok || fail "malformed: node_modules is still linked"
[ ! -e "$ROOT/malformed-wt/vendor" ] && ok || fail "malformed: a string lockfiles still guards vendor"

# --- a * in a lockfile stays in one directory, as in the Stop hook -----------
M=$(new_main globdir '{"isolation":{"provision":{"symlink":[".venv"]}}}')
mkdir -p "$M/.venv/lib" "$M/requirements"; printf 'v1\n' > "$M/requirements/dev.txt"
printf 'v1\n' > "$M/poetry.lock"; commit_all "$M" init
git -C "$M" worktree add -q -b bump "$ROOT/globdir-wt" main
printf 'v2\n' > "$ROOT/globdir-wt/requirements/dev.txt"; git -C "$ROOT/globdir-wt" commit -q -am bump
bash "$SCRIPT" "$ROOT/globdir-wt" --base main >/dev/null
[ -L "$ROOT/globdir-wt/.venv" ] && ok || fail "globdir: requirements*.txt does not match requirements/dev.txt"

# --- vendor/bundle is pinned by Gemfile.lock ---------------------------------
M=$(new_main bundle '{"isolation":{"provision":{"symlink":["vendor/bundle"]}}}')
mkdir -p "$M/vendor/bundle/gem"; printf 'v1\n' > "$M/Gemfile.lock"; commit_all "$M" init
git -C "$M" worktree add -q -b bump "$ROOT/bundle-wt" main
printf 'v2\n' > "$ROOT/bundle-wt/Gemfile.lock"; git -C "$ROOT/bundle-wt" commit -q -am bump
bash "$SCRIPT" "$ROOT/bundle-wt" --base main >/dev/null
[ ! -e "$ROOT/bundle-wt/vendor/bundle" ] && ok || fail "bundle: vendor/bundle is not linked when Gemfile.lock changed"

# --- a tree that loads the main checkout's own source is never linked --------
M=$(new_main selfsrc '{"isolation":{"provision":{"symlink":["vendor",".venv"]}}}')
mkdir -p "$M/vendor/composer" "$M/.venv/lib/python3.12/site-packages/app-0.1.dist-info"
printf "<?php\nreturn array('App\\\\\\\\' => array(\$baseDir . '/src'));\n" > "$M/vendor/composer/autoload_psr4.php"
printf '{"url":"file://%s","dir_info":{"editable":true}}\n' "$M" \
  > "$M/.venv/lib/python3.12/site-packages/app-0.1.dist-info/direct_url.json"
printf 'v1\n' > "$M/composer.lock"; printf 'v1\n' > "$M/uv.lock"; commit_all "$M" init
git -C "$M" worktree add -q -b same "$ROOT/selfsrc-wt" main
out=$(bash "$SCRIPT" "$ROOT/selfsrc-wt" --base main)
[ ! -e "$ROOT/selfsrc-wt/vendor" ] && ok || fail "selfsrc: a Composer vendor with \$baseDir rules is not linked"
[ ! -e "$ROOT/selfsrc-wt/.venv" ] && ok || fail "selfsrc: a .venv with an editable install of main is not linked"
grep -qF "own source — not linking vendor" <<< "$out" && ok || fail "selfsrc: output says why vendor was skipped"

# --- a tree whose workspace links leave it is never linked (#229) -------------
# A workspace package manager links each workspace package relatively
# (apps/web/node_modules/@acme/ui -> ../../../../packages/ui), so through a
# link the worktree would load the main checkout's packages. Links that stay
# inside the tree (a content store, a bin dir) are not workspace links.
M=$(new_main workspace '{"isolation":{"provision":{"symlink":["apps/web/node_modules","node_modules"]}}}')
mkdir -p "$M/packages/ui" "$M/apps/web/node_modules/@acme" "$M/node_modules/.store/dep/bin" "$M/node_modules/.bin"
ln -s ../../../../packages/ui "$M/apps/web/node_modules/@acme/ui"
ln -s .store/dep "$M/node_modules/dep"
ln -s ../.store/dep/bin "$M/node_modules/.bin/dep"
printf 'apps/web/node_modules\n' >> "$M/.gitignore"
printf 'v1\n' > "$M/lock.yaml"; commit_all "$M" init
git -C "$M" worktree add -q -b same "$ROOT/workspace-wt" main
out=$(bash "$SCRIPT" "$ROOT/workspace-wt" --base main)
[ ! -e "$ROOT/workspace-wt/apps/web/node_modules" ] && ok || fail "workspace: a tree with a workspace link into main is not linked"
grep -qF "own source — not linking apps/web/node_modules" <<< "$out" && ok || fail "workspace: output says why apps/web/node_modules was skipped"
[ -L "$ROOT/workspace-wt/node_modules" ] && ok || fail "workspace: a tree whose links stay inside it is still linked"

# The same for a Composer path repository (vendor/<vendor>/<name>).
M=$(new_main pathrepo '{"isolation":{"provision":{"symlink":["vendor"]}}}')
mkdir -p "$M/packages/lib" "$M/vendor/acme"
ln -s ../../packages/lib "$M/vendor/acme/lib"
printf 'v1\n' > "$M/composer.lock"; commit_all "$M" init
git -C "$M" worktree add -q -b same "$ROOT/pathrepo-wt" main
bash "$SCRIPT" "$ROOT/pathrepo-wt" --base main >/dev/null
[ ! -e "$ROOT/pathrepo-wt/vendor" ] && ok || fail "pathrepo: a vendor with a path-repository link into main is not linked"

# --- every link is resolved physically, whatever its text (PR #236 review) ---
# tree_loads_checkout is called directly (sourcing the script defines its
# functions and runs nothing), on a tree
# inside a checkout. Each link below leaves the tree for the checkout, but
# its text matches no ../-prefixed pattern, or it sits in pnpm's hidden
# hoist four levels down.
REAL_FIND=$(command -v find)
# tlc <tree> <checkout> [PATH prefix] -> tree_loads_checkout's exit status
tlc() {
  # shellcheck source=lib/worktree-provision.sh
  ( PATH="${3:+$3:}$PATH"; . "$SCRIPT"; tree_loads_checkout "$1" "$2" ) >/dev/null 2>&1
}
# link_case <desc> <link path, tree-relative> <link text>
link_case() {
  local c="$ROOT/lc-$((LC = ${LC:-0} + 1))"
  mkdir -p "$c/packages/ui" "$c/node_modules/@acme" "$c/node_modules/.store/x"
  mkdir -p "$(dirname "$c/node_modules/$2")"
  ln -s "$3" "$c/node_modules/$2"
  tlc "$c/node_modules" "$c" && ok || fail "links: $1 is caught"
}
link_case "depth 1 self -> .." self ..
link_case "depth 2 @acme/root -> ../.." @acme/root ../..
link_case "depth 1 ui -> ./../packages/ui" ui ./../packages/ui
link_case "depth 2 @acme/ui -> ../@acme/../../packages/ui" @acme/ui ../@acme/../../packages/ui
link_case "pnpm hidden hoist .pnpm/node_modules/@acme/ui" .pnpm/node_modules/@acme/ui ../../../../packages/ui
# An internal-looking hop that chains into a deeper link that escapes.
C="$ROOT/lc-chain"
mkdir -p "$C/packages/ui" "$C/node_modules/.store/x"
ln -s ../../../packages/ui "$C/node_modules/.store/x/ui"
ln -s .store/x/ui "$C/node_modules/ui"
tlc "$C/node_modules" "$C" && ok || fail "links: ui -> .store/x/ui chaining to ../../../packages/ui is caught"
# Links that stay inside the tree are still accepted.
C="$ROOT/lc-inside"
mkdir -p "$C/packages/ui" "$C/node_modules/.store/x/ui" "$C/node_modules/.pnpm/node_modules"
ln -s .store/x/ui "$C/node_modules/ui"
ln -s ../.store/x/ui "$C/node_modules/.pnpm/node_modules/ui"
ln -s ../.store/x/ui/bin.js "$C/node_modules/.store/bin"
tlc "$C/node_modules" "$C" && fail "links: a tree whose links stay inside it is accepted" || ok

# A find without -lname (BusyBox) still scans: the PR's own repro is caught.
SHIM="$ROOT/find-shim"
mkdir -p "$SHIM"
# shellcheck disable=SC2016 # the shim's own "$@", expanded when it runs
printf '#!/bin/sh\nfor a in "$@"; do [ "$a" = -lname ] && { echo "find: unrecognized: -lname" >&2; exit 1; }; done\nexec %s "$@"\n' "$REAL_FIND" > "$SHIM/find"
chmod +x "$SHIM/find"
C="$ROOT/lc-busybox"
mkdir -p "$C/packages/ui" "$C/apps/web/node_modules/@acme"
ln -s ../../../../packages/ui "$C/apps/web/node_modules/@acme/ui"
tlc "$C/apps/web/node_modules" "$C" "$SHIM" && ok || fail "links: a find without -lname still catches @acme/ui -> ../../../../packages/ui"
# A find that fails outright fails closed: the unscanned tree counts as loading.
FAILSHIM="$ROOT/find-fail"
mkdir -p "$FAILSHIM"
printf '#!/bin/sh\necho "find: bad option" >&2\nexit 1\n' > "$FAILSHIM/find"
chmod +x "$FAILSHIM/find"
tlc "$ROOT/lc-inside/node_modules" "$ROOT/lc-inside" "$FAILSHIM" && ok || fail "links: a failing find makes the tree count as loading the checkout"
# An unreadable directory makes find exit non-zero after it listed every link
# it could read: the tree is judged on that list, not counted as loading.
if [ "$(id -u)" -ne 0 ]; then
  C="$ROOT/lc-unreadable"
  mkdir -p "$C/packages/ui" "$C/node_modules/pkg" "$C/node_modules/.cache/locked"
  chmod 000 "$C/node_modules/.cache"
  tlc "$C/node_modules" "$C" && fail "links: an unreadable directory alone does not count as loading" || ok
  ln -s ../packages/ui "$C/node_modules/ui"
  tlc "$C/node_modules" "$C" && ok || fail "links: a workspace link beside an unreadable directory is still caught"
  chmod 755 "$C/node_modules/.cache"
  # The tree root itself unlistable (0311: enterable, not readable): the scan
  # sees nothing, so the tree counts as loading (#251 review). Same for an
  # unlistable NESTED_LINK_DIRS entry.
  C="$ROOT/lc-unlistable"
  mkdir -p "$C/node_modules/pkg"
  ln -s /etc "$C/node_modules/etc"
  chmod 0311 "$C/node_modules"
  tlc "$C/node_modules" "$C" && ok || fail "links: an unlistable tree root counts as loading"
  chmod 755 "$C/node_modules"
  C="$ROOT/lc-unlistable-nest"
  mkdir -p "$C/node_modules/.pnpm/node_modules/@acme" "$C/packages/ui"
  ln -s ../../../../packages/ui "$C/node_modules/.pnpm/node_modules/@acme/ui"
  chmod 0311 "$C/node_modules/.pnpm/node_modules"
  tlc "$C/node_modules" "$C" && ok || fail "links: an unlistable nested link directory counts as loading"
  chmod 755 "$C/node_modules/.pnpm/node_modules"
  # End to end: provision refuses the unlistable tree and says why.
  M=$(new_main unlistable '{"isolation":{"provision":{"symlink":["node_modules"]}}}')
  mkdir -p "$M/node_modules/dep"; commit_all "$M" init
  git -C "$M" worktree add -q -b unlistable-wt "$ROOT/unlistable-wt" main
  chmod 0311 "$M/node_modules"
  out=$(bash "$SCRIPT" "$ROOT/unlistable-wt" --base main 2>&1)
  chmod 755 "$M/node_modules"
  [ ! -e "$ROOT/unlistable-wt/node_modules" ] && grep -qF "cannot list node_modules" <<< "$out" && ok \
    || fail "unlistable: provision does not link a tree it cannot list, and says so (got: $out)"
fi
fi  # part 1

if part 2; then
# --- install, copy, clean (#230, #222, #193) ---------------------------------
# Install steps are fake commands that leave marker files, so no network is
# needed. Each fixture commits its .myspec.json, so the worktree carries it.

# A worktree in the main checkout's .claude/worktrees/ (rc.1 dogfood tests M
# and L): the folder is excluded, so the main checkout's status stays clean.
M=$(new_main nested '{"isolation":{"provision":{"symlink":[]}}}')
commit_all "$M" init
git -C "$M" worktree add -q -b nested-wt "$M/.claude/worktrees/nested-wt" main
out=$(bash "$SCRIPT" "$M/.claude/worktrees/nested-wt" --base main 2>&1); st=$?
[ "$st" -eq 0 ] && ok || fail "nested worktree: exits 0 (got $st: $out)"
[ -z "$(git -C "$M" status --porcelain)" ] && ok || fail "nested worktree: the main checkout's status is clean (got: $(git -C "$M" status --porcelain))"
bash "$SCRIPT" "$M/.claude/worktrees/nested-wt" --base main >/dev/null 2>&1
[ "$(grep -cxF /.claude/worktrees/ "$(git -C "$M" rev-parse --path-format=absolute --git-path info/exclude)")" = 1 ] && ok || fail "nested worktree: a rerun adds the line once"
M=$(new_main nested2 '{"isolation":{"provision":{"symlink":[]}}}')
printf '.claude/worktrees/\n' >> "$M/.gitignore"; commit_all "$M" init
git -C "$M" worktree add -q -b nested2-wt "$M/.claude/worktrees/nested2-wt" main
bash "$SCRIPT" "$M/.claude/worktrees/nested2-wt" --base main >/dev/null 2>&1
grep -qxF /.claude/worktrees/ "$(git -C "$M" rev-parse --path-format=absolute --git-path info/exclude)" && fail "nested worktree: no line when .gitignore already ignores the folder" || ok

# isolation.worktreeRoot set to another folder (review of #850).
M=$(new_main nested3 '{"isolation":{"worktreeRoot":"wt","provision":{"symlink":[]}}}')
commit_all "$M" init
git -C "$M" worktree add -q -b nested3-wt "$M/wt/nested3-wt" main
bash "$SCRIPT" "$M/wt/nested3-wt" --base main >/dev/null 2>&1
[ -z "$(git -C "$M" status --porcelain)" ] && ok || fail "worktreeRoot: the configured folder is excluded (got: $(git -C "$M" status --porcelain))"
# --main names a controller worktree outside the folder (task-worktree.sh).
M=$(new_main nested4 '{"isolation":{"provision":{"symlink":[]}}}')
commit_all "$M" init
git -C "$M" worktree add -q -b ctl "$ROOT/nested4-ctl" main
git -C "$M" worktree add -q -b task "$M/.claude/worktrees/task" main
bash "$SCRIPT" "$M/.claude/worktrees/task" --base main --main "$ROOT/nested4-ctl" >/dev/null 2>&1
[ -z "$(git -C "$M" status --porcelain)" ] && ok || fail "controller --main: the real main checkout's folder is excluded (got: $(git -C "$M" status --porcelain))"

# A single command runs in the root with both variables exported.
# shellcheck disable=SC2016 # expanded by the shell that runs it, not here
M=$(new_main inst1 '{"isolation":{"provision":{"symlink":[],"install":"printf \"%s\\n%s\\n\" \"$MYSPEC_WORKTREE\" \"$MYSPEC_MAIN_CHECKOUT\" > env.marker; pwd -P > cwd.marker"}}}')
commit_all "$M" init
W=$(wt_for "$M" inst1-wt)
out=$(bash "$SCRIPT" "$W" --base main 2>&1); st=$?
[ "$st" -eq 0 ] && ok || fail "install: a passing command exits 0 (got $st: $out)"
[ "$(sed -n 1p "$W/env.marker" 2>/dev/null)" = "$W" ] && ok || fail "install: MYSPEC_WORKTREE is the worktree"
[ "$(sed -n 2p "$W/env.marker" 2>/dev/null)" = "$M" ] && ok || fail "install: MYSPEC_MAIN_CHECKOUT is the main checkout"
[ "$(cat "$W/cwd.marker" 2>/dev/null)" = "$W" ] && ok || fail "install: the default cwd is the worktree root"
grep -qF "1 installed" <<< "$out" && ok || fail "install: the summary counts the step"

# Steps with cwd and when, in a polyglot layout; a step whose when is missing is skipped.
M=$(new_main inst2 '{"isolation":{"provision":{"symlink":[],"install":[
  {"run":"pwd -P > api.marker","cwd":"api","when":["api/composer.lock"]},
  {"run":"touch web.marker","when":["pnpm-lock.yaml"]},
  {"run":"touch go.marker","cwd":"worker","when":"worker/go.sum"}]}}}')
mkdir -p "$M/api" "$M/worker"; printf 'v1\n' > "$M/api/composer.lock"; printf 'v1\n' > "$M/worker/go.sum"
commit_all "$M" init
W=$(wt_for "$M" inst2-wt)
out=$(bash "$SCRIPT" "$W" --base main 2>&1)
[ "$(cat "$W/api/api.marker" 2>/dev/null)" = "$W/api" ] && ok || fail "install: a step runs in its cwd"
[ -e "$W/worker/go.marker" ] && ok || fail "install: a string when is one path"
[ ! -e "$W/web.marker" ] && ok || fail "install: a step whose when path is missing does not run"
grep -qF "pnpm-lock.yaml not found — skipped install step 2" <<< "$out" && ok || fail "install: the skipped step is named (got: $out)"

# A failing step stops provisioning, reports, and runs nothing after it.
M=$(new_main inst3 '{"isolation":{"provision":{"symlink":[],"install":[{"run":"touch first.marker"},{"run":"exit 3"},{"run":"touch third.marker"}]}}}')
commit_all "$M" init
W=$(wt_for "$M" inst3-wt)
out=$(bash "$SCRIPT" "$W" --base main 2>&1); st=$?
[ "$st" -ne 0 ] && ok || fail "install: a failing step exits non-zero"
[ -e "$W/first.marker" ] && [ ! -e "$W/third.marker" ] && ok || fail "install: steps after a failure do not run"
grep -qF "install step 2 failed (exit 3)" <<< "$out" && ok || fail "install: the failure names the step and exit (got: $out)"

# A malformed step stops provisioning before anything runs.
M=$(new_main inst4 '{"isolation":{"provision":{"symlink":[],"install":[{"run":"touch ok.marker"},{"cwd":"api"}]}}}')
commit_all "$M" init
W=$(wt_for "$M" inst4-wt)
out=$(bash "$SCRIPT" "$W" --base main 2>&1); st=$?
[ "$st" -ne 0 ] && grep -qF "install step 2 is malformed" <<< "$out" && ok || fail "install: a malformed step stops provisioning (got $st: $out)"

# A step that reads stdin gets /dev/null, not the remaining step list (PR #242 review).
M=$(new_main inst-stdin '{"isolation":{"provision":{"symlink":[],"install":[{"run":"cat"},{"run":"touch second.marker"}]}}}')
commit_all "$M" init
W=$(wt_for "$M" inst-stdin-wt)
out=$(bash "$SCRIPT" "$W" --base main 2>&1)
[ -e "$W/second.marker" ] && ok || fail "install: a step reading stdin does not swallow the next step (got: $out)"
grep -qF "2 installed" <<< "$out" && ok || fail "install: both steps are counted (got: $out)"

# install set: the dependency tree is not linked (install builds it); other links are.
M=$(new_main inst5 '{"isolation":{"provision":{"symlink":["node_modules",".env"],"install":"mkdir node_modules && touch node_modules/built.marker"}}}')
mkdir -p "$M/node_modules/pkg"; printf 'X=1\n' > "$M/.env"; printf '.env\n' >> "$M/.gitignore"; printf 'v1\n' > "$M/package-lock.json"
commit_all "$M" init
W=$(wt_for "$M" inst5-wt)
out=$(bash "$SCRIPT" "$W" --base main 2>&1)
[ -d "$W/node_modules" ] && [ ! -L "$W/node_modules" ] && [ -e "$W/node_modules/built.marker" ] && ok \
  || fail "install: with install set, node_modules is built in the worktree, not linked"
[ ! -e "$M/node_modules/built.marker" ] && ok || fail "install: nothing is written into the main checkout"
[ -L "$W/.env" ] && ok || fail "install: a non-dependency entry is still linked"
grep -qF "install is set — not linking node_modules" <<< "$out" && ok || fail "install: the skipped link is named"

# --no-install prints each skipped step, runs none, and links as if install were unset.
W=$(wt_for "$M" inst5-noinst)
out=$(bash "$SCRIPT" "$W" --base main --no-install 2>&1)
[ ! -e "$W/node_modules/built.marker" ] && ok || fail "--no-install: no step runs"
grep -qF -- "--no-install — skipped install step 1 in .: mkdir node_modules" <<< "$out" && ok || fail "--no-install: the step is printed (got: $out)"
[ -L "$W/node_modules" ] && ok || fail "--no-install: node_modules is linked as before"

# A workspace config alone blocks no link (PR #242 review): a pnpm
# workspace's Composer vendor holds no workspace links, so it is linked like
# any other tree, as on main.
for marker in 'pnpm-workspace.yaml:packages: []' 'package.json:{"workspaces":["packages/*"]}' 'go.work:go 1.22'; do
  file="${marker%%:*}"
  M=$(new_main "ws-${file%%.*}" '{"isolation":{"provision":{"symlink":["node_modules","vendor"]}}}')
  mkdir -p "$M/node_modules/pkg" "$M/vendor/acme/lib"; printf '%s\n' "${marker#*:}" > "$M/$file"
  printf '<?php\n' > "$M/vendor/acme/lib/a.php"
  commit_all "$M" init
  W=$(wt_for "$M" "ws-${file%%.*}-wt")
  out=$(bash "$SCRIPT" "$W" --base main 2>&1)
  [ -L "$W/vendor" ] && ok || fail "workspace $file: a vendor without workspace links is linked (got: $out)"
  [ -L "$W/node_modules" ] && ok || fail "workspace $file: a node_modules without workspace links is linked (got: $out)"
done
# A tree that does hold workspace links is still skipped, with the install advice.
M=$(new_main ws-links '{"isolation":{"provision":{"symlink":["node_modules","vendor"]}}}')
mkdir -p "$M/packages/ui" "$M/node_modules/@acme" "$M/vendor/acme/lib"
printf 'packages: [packages/*]\n' > "$M/pnpm-workspace.yaml"
ln -s ../../packages/ui "$M/node_modules/@acme/ui"
printf '<?php\n' > "$M/vendor/acme/lib/a.php"
commit_all "$M" init
W=$(wt_for "$M" ws-links-wt)
out=$(bash "$SCRIPT" "$W" --base main 2>&1)
[ ! -e "$W/node_modules" ] && ok || fail "workspace: a node_modules with a workspace link into main is not linked"
grep -qF "node_modules loads the main checkout's own source — not linking node_modules; set isolation.provision.install or run a real install" <<< "$out" && ok \
  || fail "workspace: the skipped tree gets the install advice (got: $out)"
[ -L "$W/vendor" ] && ok || fail "workspace: the vendor beside it is still linked"

# The worktree's own .myspec.json wins over the main checkout's uncommitted one.
M=$(new_main ownsettings '{"isolation":{"provision":{"symlink":[]}}}')
commit_all "$M" init
printf '{"isolation":{"provision":{"symlink":[],"install":"touch main-setting.marker"}}}\n' > "$M/.myspec.json"
W=$(wt_for "$M" ownsettings-wt)
bash "$SCRIPT" "$W" --base main >/dev/null 2>&1
[ ! -e "$W/main-setting.marker" ] && ok || fail "settings: the worktree's own .myspec.json is read"

# A directory copies; clone mode clones or copies, never links.
M=$(new_main copydir '{"isolation":{"provision":{"symlink":[],"copy":[".cache-dir",{"path":"vendor","mode":"clone"},{"path":"deps","mode":"bogus"}]}}}')
mkdir -p "$M/.cache-dir/sub" "$M/vendor/acme/lib" "$M/deps"
printf 'c\n' > "$M/.cache-dir/sub/f"; printf '<?php\n' > "$M/vendor/acme/lib/a.php"; printf 'd\n' > "$M/deps/x"
printf '.cache-dir\ndeps\n' >> "$M/.gitignore"; commit_all "$M" init
W=$(wt_for "$M" copydir-wt)
out=$(bash "$SCRIPT" "$W" --base main 2>&1)
[ -f "$W/.cache-dir/sub/f" ] && [ ! -L "$W/.cache-dir" ] && ok || fail "copy: a directory entry is copied"
[ -f "$W/vendor/acme/lib/a.php" ] && [ ! -L "$W/vendor" ] && ok || fail "copy: a clone-mode tree is a real directory"
grep -qE "(cloned vendor|no copy-on-write clone on this filesystem — copied vendor)" <<< "$out" && ok || fail "copy: clone mode says what it did (got: $out)"
[ -f "$W/deps/x" ] && grep -qF "unknown copy mode 'bogus' for deps — copying it" <<< "$out" && ok || fail "copy: an unknown mode copies and says so"
grep -qxF vendor "$(git -C "$W" rev-parse --git-path info/exclude)" && ok || fail "copy: a copied tree is listed in info/exclude"
printf '<?php // edited\n' > "$W/vendor/acme/lib/a.php"
[ "$(cat "$M/vendor/acme/lib/a.php")" = "<?php" ] && ok || fail "copy: editing the clone leaves the main checkout alone"

W=$(wt_for "$M" copydir-fallback)
out=$(bash "$SHIMDIR/lib/worktree-provision.sh" "$W" --base main 2>&1)
[ -f "$W/vendor/acme/lib/a.php" ] && grep -qF "no copy-on-write clone on this filesystem — copied vendor" <<< "$out" && ok \
  || fail "copy: clone mode falls back to a plain copy (got: $out)"

# clean deletes untracked matches, keeps tracked ones, and never touches a link.
M=$(new_main clean '{"isolation":{"provision":{"symlink":["node_modules"],"copy":["build"],"clean":["**/*.tsbuildinfo",".mypy_cache/**","./tmp-cache"]}}}')
mkdir -p "$M/build/app" "$M/node_modules/pkg" "$M/packages/ui"
printf 'x\n' > "$M/build/app/tsconfig.tsbuildinfo"; printf 'x\n' > "$M/build/keep.txt"
printf 'x\n' > "$M/node_modules/pkg/linked.tsbuildinfo"
printf 'x\n' > "$M/packages/ui/tracked.tsbuildinfo"
printf 'build\n' >> "$M/.gitignore"; commit_all "$M" init
W=$(wt_for "$M" clean-wt)
mkdir -p "$W/.mypy_cache/3.12" "$W/tmp-cache"; printf 'x\n' > "$W/.mypy_cache/3.12/m.json"; printf 'x\n' > "$W/root.tsbuildinfo"
out=$(bash "$SCRIPT" "$W" --base main 2>&1)
[ ! -e "$W/build/app/tsconfig.tsbuildinfo" ] && [ -e "$W/build/keep.txt" ] && ok || fail "clean: a copied match is deleted, the rest kept"
[ ! -e "$W/root.tsbuildinfo" ] && ok || fail "clean: ** matches at the root"
[ ! -e "$W/.mypy_cache/3.12/m.json" ] && ok || fail "clean: dir/** deletes what is under it"
[ ! -e "$W/tmp-cache" ] && ok || fail "clean: a directory glob deletes the directory"
[ -e "$W/packages/ui/tracked.tsbuildinfo" ] && grep -qF "not cleaning packages/ui/tracked.tsbuildinfo — it is tracked" <<< "$out" && ok \
  || fail "clean: a tracked match is kept and named (got: $out)"
[ -L "$W/node_modules" ] && [ -e "$M/node_modules/pkg/linked.tsbuildinfo" ] && ok || fail "clean: never deletes through a link"
[ -z "$(git -C "$W" status --porcelain)" ] && ok || fail "clean: the worktree stays clean"

# Without lib/glob-regex.sh the script refuses to start, before any link,
# rather than die at the first `clean` glob with the worktree half provisioned.
NOGLOB="$ROOT/noglob-lib"
mkdir -p "$NOGLOB"
cp "$SCRIPT" "$(dirname "$SCRIPT")/myspec-config.sh" "$(dirname "$SCRIPT")/myspec-config.schema.json" \
  "$(dirname "$SCRIPT")/hook-core.sh" "$NOGLOB/"
W=$(wt_for "$M" noglob-wt)
rc=0
out=$(bash "$NOGLOB/worktree-provision.sh" "$W" --base main 2>&1) || rc=$?
[ "$rc" = 1 ] && grep -qF "glob-regex.sh missing" <<< "$out" && [ ! -e "$W/node_modules" ] && ok \
  || fail "a missing glob-regex.sh stops provisioning before any link (rc=$rc, got: $out)"
fi  # part 2

if part 1; then
# --- the provision record (.claude/state/provision.json) -----------------------
# The Stop hook compares this record and knows nothing else about
# dependencies, so what it holds is the contract: the source, each link with
# its physical target and the hash of each lockfile that pins it, the copies
# and the install steps that ran.
M=$(new_main record '{"isolation":{"provision":{"symlink":["node_modules",".env","apps/web/node_modules"],"copy":[".eslintcache",{"path":"build","mode":"clone"}]}}}')
mkdir -p "$M/node_modules/dep" "$M/apps/web/node_modules/dep" "$M/build"
printf 'X=1\n' > "$M/.env"; printf 'c\n' > "$M/.eslintcache"; printf 'b\n' > "$M/build/out"
printf 'v1\n' > "$M/package-lock.json"; printf 'w1\n' > "$M/apps/web/package-lock.json"
printf '.env\n.eslintcache\nbuild\napps/web/node_modules\n' >> "$M/.gitignore"; commit_all "$M" init
W=$(wt_for "$M" record-wt)
bash "$SCRIPT" "$W" --base main >/dev/null 2>&1
[ -f "$W/.claude/state/provision.json" ] && ok || fail "record: provision writes .claude/state/provision.json"
[ "$(rec "$W" '.source')" = "$M" ] && ok || fail "record: source is the main checkout"
[ "$(rec "$W" '.provisionedAt | type')" = number ] && ok || fail "record: provisionedAt is a number"
[ "$(rec "$W" '.links[] | select(.path == "node_modules") | .target')" = "$M/node_modules" ] && ok \
  || fail "record: a link records its physical target"
[ "$(rec "$W" '.links[] | select(.path == "node_modules") | .lockfiles["package-lock.json"]')" = "$(sha "$M/package-lock.json")" ] && ok \
  || fail "record: a link records the SHA-256 of the main checkout's lockfile"
[ "$(rec "$W" '.links[] | select(.path == "apps/web/node_modules") | .lockfiles | with_entries(select(.value != null)) | keys | join(",")')" = "apps/web/package-lock.json,package-lock.json" ] && ok \
  || fail "record: a nested link records the lockfile beside it and the root one"
[ "$(rec "$W" '.links[] | select(.path == ".env") | .lockfiles | length')" = 0 ] && ok \
  || fail "record: an unguarded link records no lockfiles"
[ "$(rec "$W" '[.copies[] | .path + ":" + .mode] | join(",")')" = ".eslintcache:copy,build:clone" ] && ok \
  || fail "record: copies are recorded with their mode"
[ "$(rec "$W" '.install | length')" = 0 ] && ok || fail "record: no install steps, none recorded"
[ -z "$(git -C "$W" status --porcelain)" ] && ok || fail "record: the record is excluded from git"

# A rerun decides each recorded link again: a lockfile that changed drops it,
# and once both sides match again it is linked with the new hash.
printf 'v2\n' > "$W/package-lock.json"
out=$(bash "$SCRIPT" "$W" --base main 2>&1)
[ ! -e "$W/node_modules" ] && ok || fail "record rerun: a link whose lockfile now differs is dropped"
grep -qF "package-lock.json differs from the main checkout — not linking node_modules" <<< "$out" && ok \
  || fail "record rerun: the dropped link is named (got: $out)"
[ "$(rec "$W" '[.links[].path] | index("node_modules")')" = null ] && ok || fail "record rerun: the dropped link leaves the record"
[ "$(rec "$W" '[.copies[].path] | join(",")')" = ".eslintcache,build" ] && ok || fail "record rerun: earlier copies stay on record"
printf 'v2\n' > "$M/package-lock.json"
bash "$SCRIPT" "$W" --base main >/dev/null 2>&1
[ -L "$W/node_modules" ] && ok || fail "record rerun: matching lockfiles link again"
[ "$(rec "$W" '.links[] | select(.path == "node_modules") | .lockfiles["package-lock.json"]')" = "$(sha "$M/package-lock.json")" ] && ok \
  || fail "record rerun: the new hash is recorded"

# A rerun drops an earlier link whatever spelling of the main checkout the
# first run got (#256 review): the first run reaches main through a symlinked
# alias, the Stop hook's rerun passes no --main, and the link text differs
# from the physical path. Compared as text, the link survived as "already
# exists" and the record lost it.
M=$(new_main alias '{"isolation":{"provision":{"symlink":["node_modules"]}}}')
mkdir -p "$M/node_modules/dep"; printf 'v1\n' > "$M/package-lock.json"; commit_all "$M" init
ln -s "$M" "$ROOT/alias-link"
W=$(wt_for "$M" alias-wt)
bash "$SCRIPT" "$W" --base main --main "$ROOT/alias-link" >/dev/null 2>&1
[ "$(readlink "$W/node_modules")" = "$ROOT/alias-link/node_modules" ] && ok || fail "alias: the first run links through the alias (got: $(readlink "$W/node_modules"))"
printf 'v2\n' > "$M/package-lock.json"
out=$(bash "$SCRIPT" "$W" --base main 2>&1)
[ ! -e "$W/node_modules" ] && [ ! -L "$W/node_modules" ] && ok || fail "alias rerun: the link through the alias is dropped (got: $out)"
grep -qF "package-lock.json differs from the main checkout — not linking node_modules" <<< "$out" && ok \
  || fail "alias rerun: the drop is named (got: $out)"
[ "$(rec "$W" '.links | length')" = 0 ] && ok || fail "alias rerun: the dropped link leaves the record"
printf 'v2\n' > "$W/package-lock.json"
bash "$SCRIPT" "$W" --base main >/dev/null 2>&1
[ "$(readlink "$W/node_modules")" = "$M/node_modules" ] && ok || fail "alias rerun: matching lockfiles link again, physically"
[ "$(rec "$W" '.links[] | select(.path == "node_modules") | .lockfiles["package-lock.json"]')" = "$(sha "$M/package-lock.json")" ] && ok \
  || fail "alias rerun: the record holds the link with the new hash"

# A lockfile pattern that matches nothing in the main checkout is recorded
# with a null hash, so the gate can see one appear later (#256 review): only
# the root lockfile exists for apps/web/node_modules here.
M=$(new_main absent '{"isolation":{"provision":{"symlink":["apps/web/node_modules",".venv"]}}}')
mkdir -p "$M/apps/web/node_modules/dep" "$M/.venv/lib"; printf 'v1\n' > "$M/package-lock.json"
printf 'apps/web/node_modules\n' >> "$M/.gitignore"; commit_all "$M" init
W=$(wt_for "$M" absent-wt)
bash "$SCRIPT" "$W" --base main >/dev/null 2>&1
[ "$(rec "$W" '.links[] | select(.path == "apps/web/node_modules") | .lockfiles | has("apps/web/package-lock.json") and .["apps/web/package-lock.json"] == null')" = true ] && ok \
  || fail "absent: an unmatched lockfile pattern is recorded with a null hash (got: $(rec "$W" '.links[0].lockfiles'))"
[ "$(rec "$W" '.links[] | select(.path == "apps/web/node_modules") | .lockfiles["package-lock.json"]')" = "$(sha "$M/package-lock.json")" ] && ok \
  || fail "absent: the matched lockfile keeps its hash"
[ "$(rec "$W" '.links[] | select(.path == ".venv") | .lockfiles | has("requirements*.txt") and .["requirements*.txt"] == null')" = true ] && ok \
  || fail "absent: a glob pattern is recorded with a null hash"

# Install steps that ran are recorded.
M=$(new_main record-inst '{"isolation":{"provision":{"symlink":[],"install":[{"run":"true","cwd":"."},{"run":"true","when":["nope"]}]}}}')
commit_all "$M" init
W=$(wt_for "$M" record-inst-wt)
bash "$SCRIPT" "$W" --base main >/dev/null 2>&1
[ "$(rec "$W" '.install | map(.run + "@" + .cwd) | join(",")')" = "true@." ] && ok || fail "record: the install steps that ran are recorded"

# allowLinkedModules links despite a lockfile difference and records no hashes.
M=$(new_main record-allow '{"isolation":{"allowLinkedModules":true,"provision":{"symlink":["node_modules"]}}}')
mkdir -p "$M/node_modules/dep"; printf 'v1\n' > "$M/package-lock.json"; commit_all "$M" init
W=$(wt_for "$M" record-allow-wt)
printf 'v2\n' > "$W/package-lock.json"
bash "$SCRIPT" "$W" >/dev/null 2>&1
[ -L "$W/node_modules" ] && ok || fail "allowLinkedModules: links despite a lockfile that differs from the main checkout"
[ "$(rec "$W" '.links[0].lockfiles | length')" = 0 ] && ok || fail "allowLinkedModules: the link is recorded without lockfile hashes"
W=$(wt_for "$M" record-allow-env)
printf '{"isolation":{"provision":{"symlink":["node_modules"]}}}\n' > "$W/.myspec.json"
printf 'v2\n' > "$W/package-lock.json"
MYSPEC_ALLOW_LINKED_MODULES=1 bash "$SCRIPT" "$W" >/dev/null 2>&1
[ "$(rec "$W" '.links[0].lockfiles | length')" = 0 ] && ok || fail "MYSPEC_ALLOW_LINKED_MODULES=1: the link is recorded without lockfile hashes"
fi  # part 1

if part 3; then
# --- a tracked placeholder in a directory to link is an error (#239) ------------
M=$(new_main placeholder '{"isolation":{"provision":{"symlink":["node_modules"]}}}')
mkdir -p "$M/node_modules/dep"; printf 'v1\n' > "$M/package-lock.json"
: > "$M/node_modules/.gitkeep"; git -C "$M" add -f node_modules/.gitkeep; commit_all "$M" init
W=$(wt_for "$M" placeholder-wt)
out=$(bash "$SCRIPT" "$W" --base main 2>&1); st=$?
[ "$st" -ne 0 ] && ok || fail "placeholder: a tracked file in node_modules stops provisioning (got $st)"
grep -qF "node_modules holds a tracked file (node_modules/.gitkeep)" <<< "$out" && ok \
  || fail "placeholder: the error names the tracked file (got: $out)"
grep -qF "git rm --cached node_modules/.gitkeep" <<< "$out" && grep -qF "isolation.provision.copy" <<< "$out" && ok \
  || fail "placeholder: the error gives both fixes (got: $out)"
# The copy fix: a directory holding only tracked files is filled.
printf '{"isolation":{"provision":{"symlink":[],"copy":["node_modules"]}}}\n' > "$W/.myspec.json"
out=$(bash "$SCRIPT" "$W" --base main 2>&1); st=$?
[ "$st" -eq 0 ] && [ -d "$W/node_modules/dep" ] && [ -e "$W/node_modules/.gitkeep" ] && ok \
  || fail "placeholder: copy fills a directory that holds only tracked files (got $st: $out)"
# Clone mode fills by clone, and the record says what was done (#256 review).
printf '{"isolation":{"provision":{"symlink":[],"copy":[{"path":"node_modules","mode":"clone"}]}}}\n' > "$W/.myspec.json"
git -C "$W" clean -qfdx -e .myspec.json -- node_modules
out=$(bash "$SCRIPT" "$W" --base main 2>&1); st=$?
[ "$st" -eq 0 ] && [ -d "$W/node_modules/dep" ] && grep -qE "filled node_modules by clone|no copy-on-write clone on this filesystem — copied node_modules" <<< "$out" && ok \
  || fail "placeholder: clone mode fills by clone, or says it copied (got $st: $out)"
want=clone; grep -qF "filled node_modules by clone" <<< "$out" || want=copy
[ "$(jq -r '.copies[] | select(.path == "node_modules") | .mode' "$W/.claude/state/provision.json")" = "$want" ] && ok \
  || fail "placeholder: the record says what the fill did ($want)"
git -C "$W" clean -qfdx -e .myspec.json -- node_modules
out=$(bash "$SHIMDIR/lib/worktree-provision.sh" "$W" --base main 2>&1); st=$?
[ "$st" -eq 0 ] && [ -d "$W/node_modules/dep" ] && grep -qF "no copy-on-write clone on this filesystem — copied node_modules" <<< "$out" && ok \
  || fail "placeholder: without a clone flag the fill copies and says so (got $st: $out)"
[ "$(jq -r '.copies[] | select(.path == "node_modules") | .mode' "$W/.claude/state/provision.json")" = copy ] && ok \
  || fail "placeholder: a fill that copied is recorded as copy, not clone"
# An untracked directory already there is skipped, and the skip is named.
M=$(new_main exists '{"isolation":{"provision":{"symlink":["node_modules"]}}}')
mkdir -p "$M/node_modules/dep"; commit_all "$M" init
W=$(wt_for "$M" exists-wt)
mkdir -p "$W/node_modules/own"
out=$(bash "$SCRIPT" "$W" --base main 2>&1); st=$?
[ "$st" -eq 0 ] && grep -qF "node_modules already exists in the worktree — not linking node_modules" <<< "$out" && ok \
  || fail "exists: an untracked directory in the worktree is skipped by name (got $st: $out)"
# A dependency directory holding only tool caches (a test run's cache
# before provisioning, #373) has nothing installed: it is moved aside, never
# deleted, and the link is made. Any dependency directory, not only node_modules.
M=$(new_main cacheonly '{"isolation":{"provision":{"symlink":["node_modules","vendor","shared"]}}}')
mkdir -p "$M/node_modules/dep" "$M/vendor/pkg" "$M/shared/x"
printf 'shared\n' >> "$M/.gitignore"; commit_all "$M" init
W=$(wt_for "$M" cacheonly-wt)
mkdir -p "$W/node_modules/.vite/deps" "$W/node_modules/.vitest-cache" "$W/vendor/.cache" "$W/shared/.cache"
printf 'kept\n' > "$W/node_modules/.vite/deps/a.js"
out=$(bash "$SCRIPT" "$W" --base main 2>&1); st=$?
[ "$st" -eq 0 ] && [ -L "$W/node_modules" ] && [ -L "$W/vendor" ] && ok \
  || fail "cache-only: a dependency directory holding only dot-prefixed entries is linked (got $st: $out)"
grep -qF "node_modules held only tool caches (.vite, .vitest-cache), nothing installed — moved it to .claude/state/provision-displaced/node_modules and linked node_modules" <<< "$out" && ok \
  || fail "cache-only: the output says what was moved where (got: $out)"
[ "$(cat "$W/.claude/state/provision-displaced/node_modules/.vite/deps/a.js" 2>/dev/null)" = kept ] && [ -d "$W/.claude/state/provision-displaced/vendor/.cache" ] && ok \
  || fail "cache-only: the moved entries are kept, not deleted"
[ ! -L "$W/shared" ] && [ -d "$W/shared/.cache" ] && grep -qF "shared already exists in the worktree — not linking shared" <<< "$out" && ok \
  || fail "cache-only: an entry that is not a dependency directory is left alone (got: $out)"
[ -z "$(git -C "$W" status --porcelain -- .claude)" ] && ok \
  || fail "cache-only: the moved directory is excluded from git (got: $(git -C "$W" status --porcelain))"
# A second cache-only directory at the same path does not overwrite the first move.
rm "$W/node_modules"; mkdir -p "$W/node_modules/.vite"
out=$(bash "$SCRIPT" "$W" --base main 2>&1); st=$?
[ "$st" -eq 0 ] && [ -L "$W/node_modules" ] && [ -f "$W/.claude/state/provision-displaced/node_modules/.vite/deps/a.js" ] \
  && [ -d "$W/.claude/state/provision-displaced/node_modules.2/.vite" ] && ok \
  || fail "cache-only: a later move takes a fresh name (got $st: $out)"
# A real entry beside the cache is an install: skipped by name, as before.
W=$(wt_for "$M" cacheown-wt)
mkdir -p "$W/node_modules/.vite" "$W/node_modules/own"
out=$(bash "$SCRIPT" "$W" --base main 2>&1); st=$?
[ "$st" -eq 0 ] && [ -d "$W/node_modules/own" ] && [ ! -L "$W/node_modules" ] \
  && grep -qF "node_modules already exists in the worktree — not linking node_modules" <<< "$out" && ok \
  || fail "cache-only: a directory with a non-dot entry beside the cache is not moved (got $st: $out)"
# A lockfile that differs keeps the cache where it is: nothing moves for a link not made.
W=$(wt_for "$M" cachelock-wt)
mkdir -p "$W/node_modules/.vite"; printf 'v2\n' > "$W/package-lock.json"
out=$(bash "$SCRIPT" "$W" 2>&1); st=$?
[ -d "$W/node_modules/.vite" ] && [ ! -e "$W/.claude/state/provision-displaced" ] && ok \
  || fail "cache-only: nothing is moved when the link is not made (got $st: $out)"
# A real install that keeps its packages in dot directories (pnpm: .pnpm/,
# .bin/, .modules.yaml, no direct dependency at the top) is never moved, nor
# is an unlisted installer's dot directory without a marker.
W=$(wt_for "$M" cachepnpm-wt)
mkdir -p "$W/node_modules/.pnpm/x@1/node_modules/x" "$W/node_modules/.bin"; : > "$W/node_modules/.modules.yaml"
mkdir -p "$W/vendor/.bun/x"
out=$(bash "$SCRIPT" "$W" --base main 2>&1); st=$?
[ "$st" -eq 0 ] && [ -d "$W/node_modules/.pnpm/x@1" ] && [ ! -L "$W/node_modules" ] && [ -d "$W/vendor/.bun/x" ] && [ ! -L "$W/vendor" ] \
  && [ ! -e "$W/.claude/state/provision-displaced" ] && ok \
  || fail "cache-only: a pnpm install or an unlisted dot directory is kept, not moved (got $st: $out)"
# An empty dependency directory has nothing to keep: removed and linked.
W=$(wt_for "$M" cacheempty-wt)
mkdir -p "$W/node_modules"
out=$(bash "$SCRIPT" "$W" --base main 2>&1); st=$?
[ "$st" -eq 0 ] && [ -L "$W/node_modules" ] && grep -qF "node_modules was empty, nothing installed — removed it and linked node_modules" <<< "$out" && ok \
  || fail "cache-only: an empty dependency directory is replaced by the link (got $st: $out)"
# A move that fails skips that entry by name; earlier links stay recorded.
M2=$(new_main cachemvfail '{"isolation":{"provision":{"symlink":["vendor","node_modules"]}}}')
mkdir -p "$M2/node_modules/dep" "$M2/vendor/pkg"; commit_all "$M2" init
W=$(wt_for "$M2" cachemvfail-wt)
mkdir -p "$W/node_modules/.cache" "$W/.claude/state"; : > "$W/.claude/state/provision-displaced"
out=$(bash "$SCRIPT" "$W" --base main 2>&1); st=$?
[ "$st" -eq 0 ] && [ -d "$W/node_modules/.cache" ] && [ ! -L "$W/node_modules" ] \
  && grep -qF "cannot move node_modules aside" <<< "$out" \
  && [ "$(jq -r '[.links[].path] | join(",")' "$W/.claude/state/provision.json" 2>/dev/null)" = vendor ] && ok \
  || fail "cache-only: a failed move names the entry and the record keeps the other links (got $st: $out)"
# Copy mode applies the same rule: a placeholder plus a tool cache is filled,
# anything else already there is skipped by name, not silently.
M2=$(new_main cachecopy '{"isolation":{"provision":{"symlink":[],"copy":["node_modules"]}}}')
mkdir -p "$M2/node_modules/dep"; : > "$M2/node_modules/.gitkeep"; git -C "$M2" add -f node_modules/.gitkeep; commit_all "$M2" init
W=$(wt_for "$M2" cachecopy-wt)
mkdir -p "$W/node_modules/.vite"; : > "$W/node_modules/.vite/deps.json"
out=$(bash "$SCRIPT" "$W" --base main 2>&1); st=$?
[ "$st" -eq 0 ] && [ -d "$W/node_modules/dep" ] && grep -qF "filled node_modules" <<< "$out" && ok \
  || fail "cache-only: copy fills a placeholder directory that also holds a tool cache (got $st: $out)"
W=$(wt_for "$M2" cachecopyown-wt)
mkdir -p "$W/node_modules/own"; : > "$W/node_modules/own/index"
out=$(bash "$SCRIPT" "$W" --base main 2>&1); st=$?
[ "$st" -eq 0 ] && [ ! -e "$W/node_modules/dep" ] && grep -qF "node_modules already exists in the worktree — not copying node_modules" <<< "$out" && ok \
  || fail "cache-only: copy names a directory it keeps (got $st: $out)"

# --- a glob symlink entry expands against the main checkout (R8) -------------
# vendor-bin/*/vendor, the Composer bin-plugin layout: each match is its own
# link with its own lockfile record. Read as a literal path it matched nothing
# and was skipped without a word.
M=$(new_main binglob '{"isolation":{"provision":{"symlink":["vendor-bin/*/vendor"]}}}')
for t in a b; do
  mkdir -p "$M/vendor-bin/$t/vendor/pkg"
  printf '{}\n' > "$M/vendor-bin/$t/composer.json"; printf '%s1\n' "$t" > "$M/vendor-bin/$t/composer.lock"
done
printf 'vendor-bin/*/vendor\n' >> "$M/.gitignore"; commit_all "$M" init
W=$(wt_for "$M" binglob-wt)
out=$(bash "$SCRIPT" "$W" --base main 2>&1); st=$?
[ "$st" -eq 0 ] && [ -L "$W/vendor-bin/a/vendor" ] && [ -L "$W/vendor-bin/b/vendor" ] && ok \
  || fail "glob: vendor-bin/*/vendor links each match (got $st: $out)"
[ "$(rec "$W" '[.links[].path] | sort | join(",")')" = "vendor-bin/a/vendor,vendor-bin/b/vendor" ] && ok \
  || fail "glob: each match is recorded as its own link (got: $(rec "$W" '[.links[].path]'))"
[ "$(rec "$W" '.links[] | select(.path == "vendor-bin/b/vendor") | .lockfiles["vendor-bin/b/composer.lock"]')" = "$(sha "$M/vendor-bin/b/composer.lock")" ] && ok \
  || fail "glob: each match records the lockfile beside it"
out=$(node "$DOCTOR" --root "$W" link-unrecorded 2>&1)
grep -q 'link-unrecorded' <<< "$out" && fail "glob: doctor reports a recorded glob-expanded link as unrecorded (got: $out)" || ok
# The control: without the record, doctor does see the link.
mv "$W/.claude/state/provision.json" "$ROOT/binglob-record.json"
out=$(node "$DOCTOR" --root "$W" link-unrecorded 2>&1)
grep -q 'link-unrecorded: vendor-bin/a/vendor' <<< "$out" && ok || fail "glob: doctor scans vendor-bin/<tool>/vendor at all (got: $out)"
mv "$ROOT/binglob-record.json" "$W/.claude/state/provision.json"
# No match at all is said, and provisioning goes on.
M=$(new_main binnone '{"isolation":{"provision":{"symlink":["vendor-bin/*/vendor","node_modules"]}}}')
mkdir -p "$M/node_modules/dep"; commit_all "$M" init
W=$(wt_for "$M" binnone-wt)
out=$(bash "$SCRIPT" "$W" --base main 2>&1); st=$?
[ "$st" -eq 0 ] && grep -qF "no match for vendor-bin/*/vendor" <<< "$out" && [ -L "$W/node_modules" ] && ok \
  || fail "glob: a glob with no match is named and provisioning goes on (got $st: $out)"

# Globs compile through lib/glob-regex.sh (its own fixture covers the rules).
# The scripts that read a glob setting source it and keep no copy, so one
# glob means one thing in clean, ignorePaths and checks[].paths.
# shellcheck disable=SC2031 # tlc's subshell sources the script, whose own HERE stays there
for f in "$SCRIPT" "$HERE/../../hooks/mark-code-changed.sh" "$HERE/../stop-gate/run.sh"; do
  grep -qE '^(glob_regex|glob_ere)\(\)' "$f" && fail "$(basename "$f") keeps its own glob compiler" || ok
  grep -qF 'glob-regex.sh' "$f" && ok || fail "$(basename "$f") uses lib/glob-regex.sh"
done
fi  # part 3

printf '\n%d passed, %d failed\n' "$PASS" "$FAIL"
[ "$FAIL" -eq 0 ]
