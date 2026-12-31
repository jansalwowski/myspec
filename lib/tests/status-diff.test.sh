#!/usr/bin/env bash
# Tests for lib/status-diff.sh (#276): what a Bash call wrote, from the
# working tree's changes before (status_capture) and after (status_changes)
# it, whatever the command text looked like.

set -uo pipefail

HERE=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
# shellcheck source=lib/hook-core.sh
. "$HERE/../hook-core.sh"
# shellcheck source=lib/status-diff.sh
. "$HERE/../status-diff.sh"

ROOT=$(cd "$(mktemp -d)" && pwd -P)
trap 'rm -rf "$ROOT"' EXIT

PASS=0
FAIL=0
ok()   { PASS=$((PASS + 1)); }
fail() { FAIL=$((FAIL + 1)); printf 'FAIL  %s\n' "$1" >&2; }
eq()   { if [ "$1" = "$2" ]; then ok; else fail "$3 (got '$1', want '$2')"; fi; }

REPO="$ROOT/repo"
mkdir -p "$REPO/docs"
git init -q -b main "$REPO"
git -C "$REPO" config user.email t@t
git -C "$REPO" config user.name t
printf 'a\n' > "$REPO/docs/a.md"
printf 'b\n' > "$REPO/docs/b.md"
printf 'c\n' > "$REPO/docs/c.md"
printf 'ignored/\n' > "$REPO/.gitignore"
git -C "$REPO" add -A
git -C "$REPO" commit -qm init

# changes <capture> -> status_changes as `<rel>=<before>` words, sorted.
changes() {
  status_changes "$1" | while IFS= read -r -d '' rel && IFS= read -r -d '' before; do
    printf '%s=%s\n' "$rel" "$before"
  done | LC_ALL=C sort | tr '\n' ' '
}
blob() { git -C "$REPO" hash-object -- "$1"; }
head_blob() { git -C "$REPO" rev-parse "HEAD:$1"; }

keep_md() { case "$2" in *.md) return 0 ;; esac; return 1; }

# --- a clean tree: what the call changes, with HEAD's content before -------------
status_capture "$REPO" > "$ROOT/cap1" && ok || fail "capture of a clean tree"
printf 'x\n' >> "$REPO/docs/a.md"
printf 'n\n' > "$REPO/docs/new.md"
mkdir -p "$REPO/ignored"
printf 'i\n' > "$REPO/ignored/x.md"
eq "$(changes "$ROOT/cap1")" "docs/a.md=$(head_blob docs/a.md) docs/new.md=- " \
  "a modified file (HEAD's blob before) and a new one (no file before); a gitignored one is not seen"

# --- a dirty tree: only what this call changed ------------------------------------
status_capture "$REPO" keep_md > "$ROOT/cap2"
A_BEFORE=$(blob docs/a.md)
git -C "$REPO" cat-file -e "$A_BEFORE" 2>/dev/null && ok || fail "keep: a kept file's capture is in the object store"
printf 'y\n' >> "$REPO/docs/a.md"
git -C "$REPO" add docs/new.md
eq "$(changes "$ROOT/cap2")" "docs/a.md=$A_BEFORE " \
  "a file dirty before and written again is one; one only staged (content unchanged) is not"

# --- deletion, revert, commit -----------------------------------------------------
status_capture "$REPO" keep_md > "$ROOT/cap3"
NEW_BEFORE=$(blob docs/new.md)
A_DIRTY=$(blob docs/a.md)
rm "$REPO/docs/new.md"
git -C "$REPO" checkout -q -- docs/a.md
printf 'c2\n' >> "$REPO/docs/c.md"
C_BEFORE=$(head_blob docs/c.md)
git -C "$REPO" commit -qam "commit c"
eq "$(changes "$ROOT/cap3")" "docs/a.md=$A_DIRTY docs/c.md=$C_BEFORE docs/new.md=$NEW_BEFORE " \
  "a deleted file and a reverted one are writes; so is a file changed and committed in the call (#977)"

# --- commits the call makes (#977) --------------------------------------------------
# A second repository, so that its reflog holds only these cases. `in_call
# <commands>` runs them between a capture and its changes, in $GIT.
GIT="$ROOT/commits"
git init -q -b main "$GIT"
git -C "$GIT" config user.email t@t
git -C "$GIT" config user.name t
in_call() {
  status_capture "$GIT" keep_md > "$ROOT/capc"
  (cd "$GIT" && eval "$1") > /dev/null 2>&1
  changes "$ROOT/capc"
}
at() { git -C "$GIT" rev-parse "$1"; }
eq "$(in_call 'echo 1 > a; echo 1 > "b c"; git add -A; git commit -m init')" "a=- b c=- " "the first commit of a repository"
B=$(at HEAD:a)
eq "$(in_call 'echo 2 >> a; git commit -am two')" "a=$B " "a file written and committed, with its content before"
B=$(at HEAD:a)
eq "$(in_call 'echo 3 >> a; git commit -am three; echo 4 >> a; echo n > n; git add n; git commit -am four')" \
  "a=$B n=- " "two commits: each file once, with its content before the first"
B=$(at HEAD:a)
eq "$(in_call 'echo 5 >> a; git commit -am five; echo 6 >> a')" "a=$B " "committed, then written again: once"
eq "$(in_call 'git commit -am six')" "" "a commit of an earlier edit writes nothing"
echo 7 >> "$GIT/a"
B=$(at HEAD:n)
eq "$(in_call 'echo 7 >> n; git commit -am seven')" "n=$B " "a file dirty before is not written by the commit that takes it"
B=$(at HEAD:n)
eq "$(in_call 'echo 8 >> n; git commit -a --amend --no-edit')" "n=$B " "an amend: only what it adds"
B=$(at HEAD:n)
eq "$(in_call 'git rm -q n; git commit -m gone')" "n=$B " "a file deleted and committed"
eq "$(in_call 'git commit --allow-empty -m empty')" "" "an empty commit writes nothing"
eq "$(in_call 'echo 1 > zażółć.md; git add -A; git commit -m utf')" "zażółć.md=- " "a non-ASCII name"
# HEAD moved by something else: what came in is not the call's write.
git -C "$GIT" switch -qc side
echo s > "$GIT/s"; git -C "$GIT" add s; git -C "$GIT" commit -qm s
eq "$(in_call 'git switch main')" "" "a branch switch"
eq "$(in_call 'git merge side')" "" "a fast-forward merge"
git -C "$GIT" switch -q side
echo s2 > "$GIT/s2"; git -C "$GIT" add s2; git -C "$GIT" commit -qm s2
git -C "$GIT" switch -q main
eq "$(in_call 'echo m > m; git add m; git commit -m m; git merge --no-edit side')" "m=- " "a commit, then a merge: only the commit"
git -C "$GIT" switch -q side
echo s3 > "$GIT/s3"; git -C "$GIT" add s3; git -C "$GIT" commit -qm s3
git -C "$GIT" switch -q main
eq "$(in_call 'git merge --no-commit --no-ff side; git commit --no-edit')" "" "a merge finished by git commit"
git -C "$GIT" switch -q side
echo s4 > "$GIT/s4"; git -C "$GIT" add s4; git -C "$GIT" commit -qm s4
git -C "$GIT" switch -q main
eq "$(in_call 'git cherry-pick side')" "" "a cherry-pick"
git -C "$GIT" switch -q side
echo s5 > "$GIT/s5"; git -C "$GIT" add s5; git -C "$GIT" commit -qm s5
git -C "$GIT" switch -q main
eq "$(in_call 'echo r > r; git add r; git commit -m r; git rebase side')" "r=- " "a commit, then a rebase: only the commit"
eq "$(in_call 'git reset --hard HEAD~1')" "" "a reset to an older commit"
eq "$(in_call 'git switch side; echo x >> s; git commit -am x; git switch main')" "" "a commit on a branch the call left again: the tree is as it was"
B=$(at side:s)
eq "$(in_call 'git switch side; echo y >> s; git commit -am y')" "s=$B " "a commit on a branch the call switched to, with that branch's content before"
git -C "$GIT" switch -q main
# The capture's states (`d` for a link, `-` for a deleted file) are not paths.
ln -s a "$GIT/link"; rm "$GIT/s"
eq "$(in_call 'echo 1 > d; echo 1 > ./-; git add ./d ./-; git commit -m names')" "-=- d=- " "files named like a state"
rm "$GIT/link"; git -C "$GIT" checkout -q -- s
# Same content in new commits: nothing was written (review of #996).
eq "$(in_call 'git reset --soft HEAD~3; git commit -m squash')" "" "a squash of older commits"
echo p >> "$GIT/a"; git -C "$GIT" commit -qam p
B=$(at HEAD:a)
eq "$(in_call 'echo q >> a; git add a; git reset --soft HEAD~1; git commit -m squash2')" "a=$B " "an edit in a squash, with its content before the call"
eq "$(in_call 'git checkout --orphan same; git commit -m same')" "" "an orphan branch with the same files"
git -C "$GIT" switch -q main
eq "$(in_call 'echo u >> a; git commit -am u; git revert --no-edit HEAD')" "" "a commit the call reverts"
echo h > "$GIT/HEAD"; git -C "$GIT" add HEAD; git -C "$GIT" commit -qm HEAD
B=$(at HEAD:a)
eq "$(in_call 'echo v >> a; git commit -am v')" "a=$B " "a file named HEAD"
# shellcheck disable=SC2016  # in_call expands it
eq "$(in_call 'for n in "q\"b" "e\\" "e\\\"f" "t	b"; do echo 1 > "$n"; done; git add -A; git commit -m odd')" \
  "e\\\"f=- e\\=- q\"b=- t	b=- " "names git quotes: a quote, a backslash, a tab"
eq "$(in_call 'git init -q sub; git -C sub -c user.name=t -c user.email=t@t commit -q --allow-empty -m s; echo g > g; git add sub g; git commit -m link')" "g=- " "a gitlink is not a file"
rm -rf "$GIT/sub"; git -C "$GIT" rm -q --cached sub; git -C "$GIT" commit -qm nosub
# A rebase stopped by a conflict: only the file the call resolved.
B=$(at HEAD:a)
git -C "$GIT" switch -qc pick
echo pick >> "$GIT/a"; echo o > "$GIT/other"; git -C "$GIT" add -A; git -C "$GIT" commit -qm pick
git -C "$GIT" switch -q main
echo main >> "$GIT/a"; git -C "$GIT" commit -qam conflict
git -C "$GIT" switch -q pick
B=$(at main:a)
eq "$(in_call 'git rebase main; echo both > a; git add a; git commit -m res; GIT_EDITOR=true git rebase --continue')" "a=$B " "a rebase conflict: the resolved file, not the rest of the commit"
git -C "$GIT" switch -q main
# shellcheck disable=SC2016  # in_call expands it
eq "$(STATUS_DIFF_MAX=2 in_call 'for n in 1 2 3; do echo 1 > "m$n"; done; git add -A; git commit -m many')" "m1=- m2=- " "at most STATUS_DIFF_MAX files"
# The start commit is not in the reflog: earlier entries are another call's.
status_capture "$GIT" keep_md > "$ROOT/capc"
for n in 1 2; do echo "$n" >> "$GIT/a"; git -C "$GIT" commit -qam "x$n"; done
git -C "$GIT" reflog delete 'HEAD@{2}'
eq "$(changes "$ROOT/capc")" "" "the start commit gone from the reflog"
# An orphan branch: the reflog above it is another history.
eq "$(in_call 'git switch --orphan bare')" "" "an orphan branch, nothing committed"
eq "$(in_call 'echo o > o; git add o; git commit -m o')" "o=- " "the first commit of an orphan branch"
git -C "$GIT" switch -q main
# No reflog: nothing says which commits the call made.
git -C "$GIT" config core.logAllRefUpdates false
rm -rf "$GIT/.git/logs"
eq "$(in_call 'echo z >> a; git commit -am z')" "" "without a reflog a committed write is not seen"
git -C "$GIT" config --unset core.logAllRefUpdates
# A linked worktree has its own HEAD and reflog.
git -C "$GIT" worktree add -q -b lw "$ROOT/lw"
B=$(at HEAD:a)
status_capture "$ROOT/lw" > "$ROOT/capw"
echo w >> "$ROOT/lw/a"; git -C "$ROOT/lw" commit -qam w
eq "$(changes "$ROOT/capw")" "a=$B " "a commit in a linked worktree"

# --- files outside the keep set: compared by stat, never read (#305 review) ------
# field <capture> <rel> -> the state the capture holds for <rel>.
field() {
  tr '\0' '\n' < "$1" | awk -v r="$2" 'NR > 3 && (NR - 3) % 2 == 1 && $0 == r { getline; print; exit }'
}
printf 'data1\n' > "$REPO/big.bin"
printf 'kept\n' > "$REPO/docs/k.md"
status_capture "$REPO" keep_md > "$ROOT/cap8"
case "$(field "$ROOT/cap8" big.bin)" in
  s:*) ok ;;
  *) fail "an unkept file is captured as its stat signature (got '$(field "$ROOT/cap8" big.bin)')" ;;
esac
case "$(field "$ROOT/cap8" docs/k.md)" in
  "$(blob docs/k.md) s:"*) ok ;;
  *) fail "a kept file is captured as its blob and its signature (got '$(field "$ROOT/cap8" docs/k.md)')" ;;
esac
eq "$(changes "$ROOT/cap8")" "" "files dirty before and untouched by the call are not written"
touch "$REPO/docs/k.md"
eq "$(changes "$ROOT/cap8")" "" "a kept file whose stat moved but whose content did not is not written"
printf 'data2\n' > "$REPO/big.bin"
eq "$(changes "$ROOT/cap8")" "big.bin= " "an unkept file rewritten with the same size is written, with no before blob"
status_capture "$REPO" keep_md > "$ROOT/cap9"
touch "$REPO/big.bin"
eq "$(changes "$ROOT/cap9")" "big.bin= " "an unkept file is not read: a touch counts as a write"

# --- a kept file above the byte cap: stat only, no blob written ---------------------
printf 'a long doc\n' > "$REPO/docs/k.md"
K_BLOB=$(blob docs/k.md)
STATUS_DIFF_KEEP_MAX_BYTES=4 status_capture "$REPO" keep_md > "$ROOT/cap10"
case "$(field "$ROOT/cap10" docs/k.md)" in
  s:*) ok ;;
  *) fail "a kept file above STATUS_DIFF_KEEP_MAX_BYTES is captured by stat (got '$(field "$ROOT/cap10" docs/k.md)')" ;;
esac
git -C "$REPO" cat-file -e "$K_BLOB" 2>/dev/null && fail "a kept file above the cap is not written to the object store" || ok
printf 'more\n' >> "$REPO/docs/k.md"
eq "$(changes "$ROOT/cap10")" "docs/k.md= " "a write to a kept file above the cap is found, with no before blob"

# --- a stat that cannot answer: the paths are hashed instead ----------------------
STATUS_STAT=(false)
status_capture "$REPO" keep_md > "$ROOT/cap11"
eq "$(field "$ROOT/cap11" big.bin)" "$(blob big.bin)" "stat fallback: an unkept file is hashed"
K_BLOB=$(blob docs/k.md)
git -C "$REPO" cat-file -e "$K_BLOB" 2>/dev/null && ok || fail "stat fallback: a kept file's blob is still written"
eq "$(changes "$ROOT/cap11")" "" "stat fallback: nothing written, nothing found"
printf 'x\n' >> "$REPO/docs/k.md"
eq "$(changes "$ROOT/cap11")" "docs/k.md=$K_BLOB " "stat fallback: a write to a kept file is found with its blob"
unset STATUS_STAT
# shellcheck source=lib/status-diff.sh
. "$HERE/../status-diff.sh"
rm -f "$REPO/big.bin" "$REPO/docs/k.md"

# --- nothing changed --------------------------------------------------------------
status_capture "$REPO" > "$ROOT/cap4"
eq "$(changes "$ROOT/cap4")" "" "a call that changes nothing writes nothing"

# --- a tree too dirty to capture ---------------------------------------------------
for i in 1 2 3; do printf 'u\n' > "$REPO/u$i.txt"; done
STATUS_DIFF_MAX=2 status_capture "$REPO" > "$ROOT/cap5"
eq "$(tr '\0' '\n' < "$ROOT/cap5" | sed -n 3p)" "1" "a tree above STATUS_DIFF_MAX is marked, not hashed"
printf 'z\n' >> "$REPO/docs/b.md"
status_changes "$ROOT/cap5" > /dev/null && fail "a capped capture gives no changes" || ok
rm -f "$REPO"/u?.txt
git -C "$REPO" checkout -q -- docs/b.md

# --- an untracked file with an odd name -------------------------------------------
status_capture "$REPO" > "$ROOT/cap6"
printf 'q\n' > "$REPO/docs/sp ace.md"
printf 'q\n' > "$REPO/docs/new"$'\n'"line.md"
eq "$(status_changes "$ROOT/cap6" | tr '\0\n' '|^')" "docs/new^line.md|-|docs/sp ace.md|-|" "paths with a newline and a space"
rm -f "$REPO/docs/sp ace.md" "$REPO/docs/new"$'\n'"line.md"

# --- not a work tree, a missing capture, an unborn branch ------------------------
mkdir -p "$ROOT/plain"
status_capture "$ROOT/plain" > /dev/null && fail "outside a work tree there is no capture" || ok
status_changes "$ROOT/missing" > /dev/null && fail "a missing capture gives no changes" || ok
git init -q "$ROOT/unborn"
status_capture "$ROOT/unborn" > "$ROOT/cap7" && ok || fail "an unborn branch is captured"
printf 'x\n' > "$ROOT/unborn/f.md"
eq "$(status_changes "$ROOT/cap7" | tr '\0' ' ')" "f.md - " "on an unborn branch a new file had no content before"

printf '\n%d passed, %d failed\n' "$PASS" "$FAIL"
[ "$FAIL" -eq 0 ]
