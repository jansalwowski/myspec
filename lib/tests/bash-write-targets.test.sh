#!/usr/bin/env bash
# Tests for lib/bash-write-targets.sh: tilde paths (#451).
#
# An unquoted leading `~` or `~/` is $HOME, as bash expands it, so
# `rm ~/x/CLAUDE.md` run from a repository names a file outside it, not
# `<repo>/~/x/CLAUDE.md`. `~user/...` names another home this hook does not
# look up: it names nothing, like a variable path. A quoted `'~/x'` is a
# literal relative path in bash and stays one.

set -uo pipefail

HERE=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
# shellcheck source=lib/command-scan.sh
. "$HERE/../command-scan.sh"
# shellcheck source=lib/hook-core.sh
. "$HERE/../hook-core.sh"
# shellcheck source=lib/bash-write-targets.sh
. "$HERE/../bash-write-targets.sh"

PASS=0
FAIL=0
ok()   { PASS=$((PASS + 1)); }
fail() { FAIL=$((FAIL + 1)); printf 'FAIL  %s\n' "$1" >&2; }
eq()   { if [ "$1" = "$2" ]; then ok; else fail "$3 (want '$2', got '$1')"; fi; }

# `pwd -P`: on macOS $TMPDIR is under /var, a symlink to /private/var.
FX=$(mktemp -d "$(cd "${TMPDIR:-/tmp}" && pwd -P)/bwt.XXXXXX")
trap 'rm -rf "$FX"' EXIT
REPO="$FX/repo"
# Never the real home: the cases list and glob files under it.
export HOME="$FX/home"
mkdir -p "$REPO" "$HOME/d"
: > "$HOME/d/g.md"
: > "$REPO/a.txt"
# A file whose name starts with ~ is a name, not a home.
: > "$REPO/~bak"

targets() {  # targets <command>: bash_write_targets for it from $REPO
  ( COMMAND=$1 BASE_DIR=$REPO; SCAN_PLAIN="" SCAN_KEEP=""
    scan_command keep; bash_write_targets )
}

eq "$(targets 'rm ~/d/CLAUDE.md')" "$HOME/d/CLAUDE.md" "rm ~/x is under \$HOME"
eq "$(targets 'rm ~/nowhere/CLAUDE.md')" "$HOME/nowhere/CLAUDE.md" "rm ~/x under a missing directory"
eq "$(targets 'echo x > ~/d/a.txt')" "$HOME/d/a.txt" "redirect to ~/x"
eq "$(targets 'echo x >~/d/b.txt')" "$HOME/d/b.txt" "attached redirect to ~/x"
eq "$(targets 'echo x>~/d/c.txt')" "$HOME/d/c.txt" "redirect attached mid-word to ~/x"
eq "$(targets 'cp a.txt ~/d')" "$HOME/d/a.txt" "cp into ~/dir"
eq "$(targets 'cp a.txt ~')" "$HOME/a.txt" "cp into bare ~"
eq "$(targets 'mv ~/d/m.txt ~/d/n.txt')" "$HOME/d/m.txt
$HOME/d/n.txt" "mv between ~ paths"
eq "$(targets 'rm ~/d/*.md')" "$HOME/d/g.md" "glob under ~"
eq "$(targets 'rm ~root/x.txt')" "" "~user/x names nothing"
eq "$(targets 'echo x > ~root/x.txt')" "" "redirect to ~user/x names nothing"
eq "$(targets 'cp a.txt ~root/x.txt')" "" "cp to ~user/x names nothing"
eq "$(targets "rm '~/d/q.txt'")" "$REPO/~/d/q.txt" "single-quoted ~/x stays relative"
eq "$(targets 'rm "~/d/q.txt"')" "$REPO/~/d/q.txt" "double-quoted ~/x stays relative"
eq "$(targets 'rm "~"/d/q.txt')" "$REPO/~/d/q.txt" "quoted ~ then /x stays relative"
eq "$(targets 'rm ~"/d/q.txt"')" "$REPO/~/d/q.txt" "~ then quoted /x stays relative"
eq "$(targets 'rm ~/"d/q.txt"')" "$HOME/d/q.txt" "tilde-slash then a quoted rest is under HOME"
eq "$(targets "echo x > '~/d/r.txt'")" "$REPO/~/d/r.txt" "redirect to quoted ~/x stays relative"
eq "$(targets 'rm x~/y.txt')" "$REPO/x~/y.txt" "a ~ inside a word is literal"
# Sorted: compgen's order follows the locale's collation.
eq "$(targets 'rm *' | LC_ALL=C sort)" "$REPO/a.txt
$REPO/~bak" "a glob match named ~bak is a file in the directory"
eq "$(targets 'ln -s /opt/~cfg')" "$REPO/~cfg" "one-operand ln links ~cfg into the directory"
eq "$(targets 'rm ~+/b.txt')" "$REPO/b.txt" "~+ is the current directory"
eq "$(targets 'cp a.txt ~+')" "$REPO/a.txt" "cp into bare ~+"
eq "$(targets 'rm ~-/b.txt')" "" "~- (OLDPWD) names nothing, like a variable"
eq "$(targets 'dd if=a.txt of=~/d/x')" "$HOME/d/x" "dd of=~/x is under \$HOME"
eq "$(targets "dd if=a.txt of='~/d/x'")" "$REPO/~/d/x" "dd of= a quoted ~/x stays relative"
eq "$(targets 'dd if=a.txt of="~"/d/x')" "$REPO/~/d/x" "dd of= a quoted ~ then /x stays relative"
# #572: SCAN_MARK_REL=<cwd> marks a path a relative word named from the cwd.
rtargets() { ( SCAN_MARK_REL=$REPO; targets "$1" ); }
eq "$(rtargets 'echo x > a.txt')" "rel:$REPO/a.txt" "rel: a relative redirect"
eq "$(rtargets "echo x > $REPO/a.txt")" "$REPO/a.txt" "rel: an absolute path is not marked"
eq "$(rtargets 'rm ~/d/q.txt')" "$HOME/d/q.txt" "rel: ~/x is not marked"
eq "$(rtargets "rm '~/d/q.txt'")" "rel:$REPO/~/d/q.txt" "rel: a quoted ~/x is relative"
eq "$(rtargets 'rm ~+/b.txt')" "$REPO/b.txt" "rel: an explicit ~+ is not marked"
eq "$(rtargets "cd $FX && echo x > a.txt" | tail -1)" "$FX/a.txt" "rel: not after a cd moved the base"
eq "$(rtargets 'rm ~/d/*.md')" "$HOME/d/g.md" "rel: a glob under ~ is not marked"
eq "$(rtargets 'ln -s /opt/~cfg')" "rel:$REPO/~cfg" "rel: one-operand ln lands in the cwd"
eq "$(targets 'echo x > 1.txt')" "$REPO/1.txt" "no rel: mark without SCAN_MARK_REL"

# A home whose name holds glob characters is matched as a name, as bash
# does: h[1] must not match the sibling h1.
GH="$FX/g[1]"
mkdir -p "$GH" "$FX/g1"
: > "$GH/a.md"
: > "$FX/g1/s.md"
eq "$(HOME=$GH targets 'rm ~/*.md')" "$GH/a.md" "a glob under ~ stays inside a home with glob characters"

# A cd into a missing directory nothing creates (#570). After `&&` the rest
# of the chain runs only if the cd succeeds, so only inside that directory:
# never in the starting one. After `;` or `||` it runs where it started.
writes() { targets "$1" | grep -v '^cd:'; }
eq "$(writes "cd $FX/never && touch f.ts")" "$FX/never/f.ts" "&& after a cd into a missing dir writes there"
eq "$(writes "cd $FX/never && cd x && touch f.ts")" "$FX/never/x/f.ts" "two cds into missing dirs chain"
eq "$(writes "(cd $FX/never && touch f.ts)")" "$FX/never/f.ts" "a missing-dir cd in a subshell"
eq "$(writes "cd $FX/never; touch f.ts")" "$REPO/f.ts" "; after a failed cd runs where it started"
eq "$(writes "cd $FX/never || touch f.ts")" "$REPO/f.ts" "|| after a failed cd runs where it started"
eq "$(writes "cd $FX/never && touch a.ts; touch b.ts")" "$FX/never/a.ts
$REPO/b.ts" "a ; ends the chain the missing-dir cd moved"
# After a command the scan does not model, the missing path may have become
# a link into the main checkout: the cd is not followed.
eq "$(writes "ln -s $REPO $FX/lnk && cd $FX/lnk && touch f.ts" | tail -1)" "$REPO/f.ts" "ln before the cd keeps the base"
eq "$(writes "ln -s $REPO $FX/lnk; cd $FX/lnk && touch f.ts" | tail -1)" "$REPO/f.ts" "ln before a ; keeps the base"
eq "$(writes "/bin/ln -s $REPO $FX/lnk && cd $FX/lnk/sub && touch f.ts" | tail -1)" "$REPO/f.ts" "ln by path keeps the base"
eq "$(writes "mv $FX/x $FX/lnk && cd $FX/lnk && touch f.ts" | tail -1)" "$REPO/f.ts" "mv before the cd keeps the base"
eq "$(writes "npm ci && mkdir -p $FX/m && cd $FX/m && touch f.ts")" "$FX/m/f.ts" "a created directory is followed after other commands"
ln -s "$REPO/notyet" "$FX/dang"
eq "$(writes "cd $FX/dang/sub && touch f.ts")" "$REPO/f.ts" "a cd through an existing dangling link keeps the base"

# #623: a cd into a variable the command assigns earlier is followed, as the
# guard's walk follows it (#445). A cd this scan cannot read leaves the
# directory unknown: a relative word is a guess from where the command stood
# before that cd, marked unk:; absolute ones still count.
S="$FX/scratch"
mkdir -p "$S/sheets" "$S/tools"
eq "$(writes "P=$S/proto; cd \$P && echo x > t.py")" "$S/proto/t.py" "#623 cd \$P, P assigned before"
# A cd it cannot resolve prints an empty `cd:`: the command may go anywhere (#978).
eq "$(targets "cd \$NOWHERE && npm test")" "cd:" "#978 an unassigned variable"
eq "$(targets "cd \"\$(pwd)\" && npm test")" "cd:" "#978 a substitution"
eq "$(targets "cd $S/she* && npm test")" "cd:" "#978 a glob"
eq "$(targets "cd $S/sheets && npm test")" "cd:$S/sheets" "#978 a literal cd names its directory only"
eq "$(writes "D=$S/sheets; mkdir -p \$D; cd \$D; printf x > b.graphql")" "$S/sheets/b.graphql" "#623 ; separators"
# A missing directory after `;` keeps #570's rule: the cd may fail.
eq "$(writes "D=$S/ops; mkdir -p \$D; cd \$D; printf x > b.graphql")" "$REPO/b.graphql" "#623 ; after a cd into a missing directory"
eq "$(writes "S=$S; cd \$S/sheets && sed -n 39p x.jsonl > mx.jsonl")" "$S/sheets/mx.jsonl" "#623 \$S/sub suffix"
eq "$(writes "S=$S; cd \$S/sheets && split -l 12 a.jsonl c- && mv c-aa first.jsonl")" "$S/sheets/c-aa
$S/sheets/first.jsonl" "#623 split's chunks moved after the cd"
eq "$(writes "T=$S/tools; cd \$T && python3 x.py > ../sheets/chile.txt")" "$S/sheets/chile.txt" "#623 .. after a cd by variable"
eq "$(writes "S=$S/rmrg; mkdir -p \$S/vec && cd \$S && node -e 1 > vec/list.txt")" "$S/rmrg/vec/list.txt" "#623 a directory the command creates"
eq "$(writes "SH=$S; cd \$SH; (grep -v x a.tsv; echo) > a-chk.tsv")" "$S/a-chk.tsv" "#623 a subshell group's redirect"
eq "$(writes "S=$S; cd \${S}/sheets && touch b.txt")" "$S/sheets/b.txt" "#623 \${S} braces"
eq "$(writes "S=$S; cd \"\$S/sheets\" && touch q.txt")" "$S/sheets/q.txt" "#623 double-quoted"
eq "$(writes "export S=$S; cd \$S && touch e.txt")" "$S/e.txt" "#623 export S="
eq "$(writes "cd \$UNSET && touch u.txt")" "unk:$REPO/u.txt" "#623 an unknown variable is a guess"
eq "$(writes "cd \$UNSET; touch u.txt")" "unk:$REPO/u.txt" "#623 an unknown variable, then ;"
eq "$(writes "cd \$(pwd)/x && touch u.txt")" "unk:$REPO/u.txt" "#623 a substitution is a guess"
eq "$(writes "cd \`pwd\` && touch u.txt")" "unk:$REPO/u.txt" "#623 a backtick substitution is a guess"
eq "$(writes "cd \$UNSET && cd sub && touch u.txt")" "unk:$REPO/u.txt" "#623 a relative cd from an unknown directory"
eq "$(writes "cd \$UNSET && touch $REPO/abs.txt")" "$REPO/abs.txt" "#623 an absolute path still counts"
eq "$(writes "cd \$UNSET && cd $S && touch k.txt")" "$S/k.txt" "#623 an absolute cd ends the unknown"
eq "$(writes "(cd \$UNSET && touch u.txt); touch r.txt")" "unk:$REPO/u.txt
$REPO/r.txt" "#623 a subshell ends the unknown"
eq "$(writes "S='$S'; cd '\$S' && touch u.txt")" "unk:$REPO/u.txt" "#623 single-quoted, not expanded"
eq "$(writes "S=$S; S=$REPO; cd \$S && touch u.txt")" "unk:$REPO/u.txt" "#623 assigned twice: unknown"
eq "$(writes "true && S=$S; cd \$S && touch u.txt")" "unk:$REPO/u.txt" "#623 assigned after a command: unknown"
eq "$(writes "for S in $S; do :; done; cd \$S && touch u.txt")" "unk:$REPO/u.txt" "#623 set by for: unknown"
eq "$(writes "S=$S cd \$S && touch u.txt")" "unk:$REPO/u.txt" "#623 a prefix assignment does not reach its own words"
eq "$(writes "cd \$S && touch u.txt; S=$S")" "unk:$REPO/u.txt" "#623 assigned after the cd"
eq "$(writes "S=$S; S=\$S/sheets; cd \$S && touch u.txt")" "unk:$REPO/u.txt" "#623 reassigned from itself: unknown"
eq "$(writes "S=$REPO/src; cd \$S && touch m.ts")" "$REPO/src/m.ts" "#623 a variable into the checkout is followed"
# `cd -` goes back to $OLDPWD: where the last cd started.
eq "$(writes "S=$S; cd \$S; cd - && touch o.ts")" "$REPO/o.ts" "#623 cd - after a cd by variable"
eq "$(writes "cd \$UNSET; cd - && touch o.ts")" "$REPO/o.ts" "#623 cd - after an unknown cd"
eq "$(writes "cd - && touch o.ts")" "unk:$REPO/o.ts" "#623 cd - before any cd is unknown"
eq "$(writes "cd $FX/never; cd - && touch o.ts")" "unk:$REPO/o.ts" "#623 cd - after a failed cd keeps the old \$OLDPWD"
eq "$(writes "(cd $S); cd - && touch o.ts")" "unk:$REPO/o.ts" "#623 a subshell's cd does not set \$OLDPWD"
# A cd in a subshell moves nothing here: backticks, a pipeline, a background job.
eq "$(writes "x=\`cd \$UNSET\`; touch a.txt")" "$REPO/a.txt" "#623 a cd in backticks"
eq "$(writes "cd \$UNSET | cat; touch a.txt")" "$REPO/a.txt" "#623 a cd in a pipeline"
eq "$(writes "cd $S & touch a.txt")" "$REPO/a.txt" "#623 a cd in a background job"
# An unknown cd inside a created directory's && chain outlives the chain.
eq "$(writes "mkdir -p $FX/new && cd $FX/new && cd \$UNSET; touch a.txt")" "unk:$REPO/a.txt" "#623 an unknown cd in a held chain"
# unk: wins over rel: (#572): the cwd is not where it lands.
eq "$(rtargets "cd \$UNSET && echo x > a.txt" | grep -v '^cd:')" "unk:$REPO/a.txt" "#623 unk:, not rel:"

# #999: the directory outlives a chain that ends after the cd surely succeeded.
D9="$FX/n999"
M9="mkdir -p $D9 && cd $D9"
eq "$(writes "$M9 && ls | cat && touch f.ts")" "$D9/f.ts" "#999 a pipeline of the chain"
eq "$(writes "$M9 && (ls; touch f.ts)")" "$D9/f.ts" "#999 a ; in a subshell"
eq "$(writes "$M9 && x=\`ls; touch f.ts\`")" "$REPO/f.ts" "#999 a ; in backticks keeps the base"
eq "$(writes "$M9 && ls | cat; touch f.ts")" "$REPO/f.ts" "#999 a ; after the pipeline"
eq "$(writes "$M9 && (ls; pwd); touch f.ts")" "$REPO/f.ts" "#999 a ; after the subshell"
eq "$(writes "$M9 | cat && touch f.ts")" "$REPO/f.ts" "#999 the cd in the pipeline"
eq "$(writes "$M9 && ls | cat && cd - && touch f.ts")" "unk:$REPO/f.ts" "#999 cd - after the pipeline"
eq "$(writes "$M9 && ls | cat && popd && touch f.ts")" "$REPO/f.ts" "#999 popd after the pipeline"
eq "$(writes "$M9 && ls | cd sub && touch f.ts")" "$REPO/f.ts" "#999 a cd in a later stage"
eq "$(writes "$M9 && ls | cat && cd \$UNSET && touch f.ts")" "unk:$REPO/f.ts" "#999 an unknown cd after the pipeline"
eq "$(writes "$M9 && (ls; cd \$UNSET; touch f.ts)")" "unk:$REPO/f.ts" "#999 an unknown cd in the subshell"
eq "$(writes "! cd $D9 && ls | cat && touch f.ts")" "$REPO/f.ts" "#999 a ! before the cd"
eq "$(writes "$M9 \$(ls; touch f.ts)" | tail -1)" "$REPO/f.ts" "#999 a substitution in the words of the cd"
eq "$(writes "$M9 && ls # x && (
touch f.ts")" "$REPO/f.ts" "#999 a ( in a comment"
# A cd - after a doubtful cd goes back to where the last cd started.
eq "$(writes "cd $FX/never; cd $S && cd - && touch f.ts")" "$REPO/f.ts" "#999 cd - after a failed cd"

# #919: a cd into a missing directory is followed past its && chain when
# `|| exit` stops the script on a failed cd, and nothing else can skip it.
X="$FX/n919"
eq "$(writes "mkdir -p $X && cd $X || exit 1
touch a.ts")" "$X/a.ts" "#919 cd || exit 1, then a new line"
eq "$(writes "cd $X || exit; touch a.ts; touch b.ts")" "$X/a.ts
$X/b.ts" "#919 cd || exit, then ;"
eq "$(writes "set -eu; D=$X; mkdir -p \$D && cd \$D ||
  exit 1
touch a.ts")" "$X/a.ts" "#919 set, a variable, exit on its own line"
eq "$(writes "mkdir -p $X && cd $X || exit 1
npm ci; mkdir -p s && cd s && touch b.ts; touch a.ts")" "$X/s/b.ts
$X/a.ts" "#919 a created subdirectory after it"
stays() {  # stays <desc> <command>: the last write is judged from $REPO
  eq "$(writes "$2" | tail -1)" "$REPO/z.ts" "#919 $1 keeps the base"
}
stays "a new line without exit" "mkdir -p $X && cd $X
touch z.ts"
# Claude Code runs a command inside `eval … && …`: there zsh ignores set -e.
stays "set -e" "set -e
mkdir -p $X
cd $X
touch z.ts"
M="mkdir -p $X"
stays "|| true" "$M && cd $X || true; touch z.ts"
stays "|| true || exit" "$M && cd $X || true || exit 1; touch z.ts"
stays "|| exit in a pipeline" "$M && cd $X || exit 1 | cat; touch z.ts"
stays "|| exit in the background" "$M && cd $X || exit 1 & touch z.ts"
stays "|| exit && x in the background" "$M && cd $X || exit 1 && sleep 1 & touch z.ts"
stays "(exit)" "$M && cd $X || (exit 1); touch z.ts"
stays "a cd after ||" "$M || cd $X || exit 1; touch z.ts"
stays "a cd after || and a new line" "$M ||
cd $X || exit 1
touch z.ts"
stays "! cd" "$M; ! cd $X || exit 1; touch z.ts"
stays "a cd in an if" "if false; then $M && cd $X || exit 1; fi; touch z.ts"
stays "a cd in a nested if" "while false; do if true; then :; fi; $M && cd $X || exit 1; done; touch z.ts"
stays "a cd in a case" "case x in y) $M && cd $X || exit 1 ;; esac; touch z.ts"
stays "a cd in a group" "false && { $M && cd $X || exit 1; }; touch z.ts"
stays "a cd in a function" "f() { $M && cd $X || exit 1; }; touch z.ts"
stays "a cd in a subshell" "($M && cd $X || exit 1); touch z.ts"
stays "a cd in backticks" "x=\`$M && cd $X || exit 1; pwd\`; touch z.ts"
stays "an exit in a group after the cd" "$M && cd $X && { false || exit 1; }; touch z.ts"
stays "a zsh repeat" "repeat 0; do $M && cd $X || exit 1; done; touch z.ts"
stays "a list inside a substitution" "$M || cd $X && echo \$(echo a; echo b) || exit 1; touch z.ts"
stays "an exit in a comment" "$M && cd $X # may fail || exit 1
touch z.ts"
stays "a cd in a comment" "# Setup; $M && cd $X || exit 1
touch z.ts"
stays "zsh cd <old> <new>" "$M && cd $X y || exit 1; touch z.ts"
# Back to where the command started, by a way the scan cannot read.
T="$M && cd $X || exit 1"
stays "a second cd back" "$T; cd $REPO && touch z.ts"
guess() { eq "$(writes "$2" | tail -1)" "unk:$REPO/z.ts" "#919 $1 is judged from the start"; }
guess "cd \$OLDPWD" "$T; cd \"\$OLDPWD\"; touch z.ts"
guess "cd \$(…)" "$T; cd \"\$(git -C $REPO rev-parse --show-toplevel)\"; touch z.ts"
guess "cd ~-" "$T; cd ~-; touch z.ts"
guess "a link back" "$T; ln -s $REPO l; cd l; touch z.ts"
guess "cd -" "$T; cd s; cd -; touch z.ts"
guess "a relative cd back" "mkdir -p $FX/n919 && cd $FX/n919 || exit 1; cd ../repo; touch z.ts"
guess "an unknown cd in a chain" "$T; mkdir -p s && cd s && cd \"\$OLDPWD\" && cd -; touch z.ts"
guess "popd" "$T; popd; touch z.ts"
guess "a bare pushd" "$T; pushd; touch z.ts"
guess "eval" "$T; eval 'cd -'; touch z.ts"
guess "time eval" "$T; time eval 'cd -'; touch z.ts"
eq "$(writes "$T; find . -name x > l; touch a.ts" | tail -1)" "$X/a.ts" "#919 a . operand sources nothing"
guess "command cd" "$T; command cd \$OLDPWD; touch z.ts"
for w in "pushd +1" ". ./env" "time . ./env" "command . ./env" "builtin . ./env" "source ./env" "chdir $REPO" \
    "'cd' $REPO" "c=cd; \$c $REPO" "true | cd $REPO" "ln -s $REPO/z.ts z.ts" "ln -s $REPO l; cd l"; do
  guess "$w" "$T; $w; touch z.ts"
done
guess "a write through a new link" "$T; ln -s $REPO/src src; echo x > z.ts"
stays "a .. path out of it" "$T; touch ../repo/z.ts"
stays "a .. path out of it, &&" "$M && cd $X && touch ../repo/z.ts"
stays "a .. path through a missing directory" "$M/s; touch $X/s/../../repo/z.ts"
stays "\\cd" "$T; \\cd $REPO; touch z.ts"
stays "a cd to a changed home" "HOME=$REPO; mkdir -p ~/n919 && cd ~/n919 || exit 1; touch z.ts"
stays "a pipe to exit" "$M && cd $X | exit 1; touch z.ts"
stays "a cd in a comment after a command" "$M # a; cd $X || exit 1
touch z.ts"
stays "an assignment before a command" "A=1 false && cd $X || exit 1; touch z.ts"
guess "a second trusted cd" "$T; mkdir -p s && cd s || exit 1; popd; touch z.ts"
# A followed cd to an existing directory ends the doubt, in its own shell.
eq "$(writes "$T; cd $S; eval true; touch z.ts" | tail -1)" "$S/z.ts" "#919 eval after an absolute cd"
guess "a directory entered in an open chain" "$T; mkdir -p s && cd s && pushd $REPO && false; touch z.ts"
guess "cd - after an absolute cd" "$T; cd $S; cd -; touch z.ts"
guess "a link made in an if" "$T; if ln -s $REPO l; then touch z.ts; fi"
eq "$(writes "$T; grep -c '\\.ts' f > z.ts")" "$X/z.ts" "#919 an escape that hides no cd"
guess "popd after a subshell's cd" "$T; (cd $S); popd; touch z.ts"
eq "$(rtargets "pushd +1; touch z.ts" | tail -1)" "rel:$REPO/z.ts" "#919 no lost: for a stack rotation"
eq "$(writes "cd $X && cd \$UNSET || exit 1; touch z.ts")" "unk:$REPO/z.ts" "#919 an unknown cd before the exit stays a guess"
# With SCAN_MARK_REL, a path after a cd the scan let go of says so.
eq "$(rtargets "mkdir -p $X && cd $X
touch z.ts" | tail -1)" "lost:$REPO/z.ts" "#919 lost: after a cd that may fail"
eq "$(rtargets "cp -R $REPO $X; cd $X && touch z.ts" | tail -1)" "lost:$REPO/z.ts" "#919 lost: after a cd another command may have made"
eq "$(rtargets "(cd $X; touch y.ts); touch z.ts" | tail -1)" "rel:$REPO/z.ts" "#919 not after the subshell"
eq "$(rtargets "cd $X; cd $S; touch z.ts" | tail -1)" "$S/z.ts" "#919 not after a cd that is followed"
eq "$(rtargets "cd $X; touch $REPO/z.ts" | tail -1)" "$REPO/z.ts" "#919 an absolute path is not marked"

printf '\n%d passed, %d failed\n' "$PASS" "$FAIL"
[ "$FAIL" -eq 0 ]
