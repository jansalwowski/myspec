#!/usr/bin/env bash
# Regression fixture for guard-worktree-context.sh.
#
# Gate A (branch mutations) matches at command position over quote-blanked
# input — more machinery than a grep, and the failure that motivated it (a verb
# inside a commit message blocking the commit) is invisible until something
# exercises it. Gate B (tree-specific commands in worktree mode) reads the
# session's last isolation event from its state file (session_isolation in
# lib/session-event.sh); its cases prove the mode lookup, a decision whose worktree is gone, a
# subagent following its parent's session id and no other session's, the
# recorded-path naming, the blockInMain setting (its default, a project
# extension, the dry-run carve-out) and ignoreBlockInMain.
#
# Runs against a synthetic checkout with a real linked worktree, so the
# worktree-targeting cases exercise the actual `git worktree list` lookup.
# Usage: guard-worktree-context.test.sh [path-to-hook]

set -uo pipefail
# shellcheck source=lib/tests/parts.sh
. "$(cd "$(dirname "${BASH_SOURCE[0]}")/../../lib/tests" && pwd)/parts.sh"
parts "1 2 3 4 5" "$@"
# hooks/tests/no-jq.test.sh runs this suite again with jq hidden from the hook.
# shellcheck source=lib/tests/hide-jq.sh
. "$(cd "$(dirname "${BASH_SOURCE[0]}")/../../lib/tests" && pwd)/hide-jq.sh"
# shellcheck source=lib/tests/fewer-starts.sh
. "$(cd "$(dirname "${BASH_SOURCE[0]}")/../../lib/tests" && pwd)/fewer-starts.sh"
grep() { tgrep "$@"; }
hide_jq_from_hooks

HOOK="${1:-$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/../guard-worktree-context.sh}"
# The hooks find their lib through CLAUDE_PLUGIN_ROOT, as the harness exports it.
export CLAUDE_PLUGIN_ROOT="${CLAUDE_PLUGIN_ROOT:-$(cd "$(dirname "$HOOK")/.." && pwd)}"

if [ ! -x "$HOOK" ]; then
  echo "FATAL: hook not executable: $HOOK" >&2
  exit 1
fi

# `pwd -P`: on macOS mktemp returns /var/..., git reports /private/var/...
REPO=$(cd "$(mktemp -d)" && pwd -P)/checkout
STATE="$REPO/.claude/state/sessions"
mkdir -p "$STATE"
git init -q -b main "$REPO"
git -C "$REPO" config user.email t@t
git -C "$REPO" config user.name t
git -C "$REPO" commit -q --allow-empty -m init
printf '{"aiDir":".ai","frameworkVersion":"2.0.0","isolation":{"blockInMain":["^make[[:space:]]+deploy([[:space:]]|$)"]}}\n' > "$REPO/.myspec.json"
git -C "$REPO" worktree add -q "$REPO/.claude/worktrees/wt-a" -b wt-a
WT="$REPO/.claude/worktrees/wt-a"
# Recorded worktree paths exist here; one that is gone keeps worktree mode (#622).
ALT_WT="$(dirname "$REPO")/wt/feature-x"
OTHER_WT="$(dirname "$REPO")/wt/other"
mkdir -p "$ALT_WT" "$OTHER_WT"
trap 'rm -rf "$(dirname "$REPO")"' EXIT

mark() {  # mark <session-id> <mode> <age-seconds> [worktree-path]: an isolation event that old
  printf 'isolation\t%d\tmode=%s\tpath=%s\tnote=\t.\n' \
    "$(( $(date +%s) - $3 ))" "$2" "${4:-}" >> "$STATE/$1.tsv"
}

PASS=0
FAIL=0

run_hook() {  # run_hook <cwd> <session-id> <command> → stdout
  # A fork, not a new bash (fewer-starts.sh): the payload with no command and
  # the broken-install cases below start the hook as the harness does.
  local cmd_js cwd_js sid_js
  json_enc cmd_js "$3"; json_enc cwd_js "$1"; json_enc sid_js "$2"
  printf '{"tool_input":{"command":%s},"cwd":%s,"session_id":%s}' "$cmd_js" "$cwd_js" "$sid_js" | in_fork "$HOOK"
}

check_in() {  # check_in <cwd> <want> <desc> <session-id> <command>
  local cwd="$1" want="$2" desc="$3" sid="$4" cmd="$5" got out rc
  out=$(run_hook "$cwd" "$sid" "$cmd")
  rc=$?

  # An allow is exit 0 with EMPTY stdout. Anything printed on allow is a
  # defect: {"decision": "approve"} is the deprecated PreToolUse spelling of
  # "allow", which skips the user's permission prompt (issue #158).
  if [[ "$out" == *'"deny"'* ]]; then got=block
  elif [ "$rc" -eq 0 ] && [ -z "$out" ]; then got=allow
  else got="noisy"; fi

  if [ "$got" = "$want" ]; then
    PASS=$((PASS + 1))
  else
    FAIL=$((FAIL + 1))
    printf 'FAIL  want=%-5s got=%-5s  %s\n      cmd: %s\n      rc=%s stdout: %s\n' \
      "$want" "$got" "$desc" "$cmd" "$rc" "$out" >&2
  fi
}

check() {  # check <want> <desc> <command>   (main checkout, no isolation marker)
  check_in "$REPO" "$1" "$2" none-sess "$3"
}

# reason_has and lacks, called with no command, test the reason of the last
# command either one ran.
REASON=""
get_reason() {  # get_reason [<cwd> <session-id> <command>] → REASON
  [ $# -eq 0 ] || REASON=$(run_hook "$@" | jq -r '.hookSpecificOutput.permissionDecisionReason')
}
reason_has() {  # reason_has <needle> <desc> [<cwd> <session-id> <command>]
  get_reason "${@:3}"
  if [[ "$REASON" == *"$1"* ]]; then
    PASS=$((PASS + 1))
  else
    FAIL=$((FAIL + 1))
    echo "FAIL  $2: reason lacks $1" >&2
  fi
}

# A directory no command has made: part 3 and 4 have the hook judge a cd into it.
NEW="$(dirname "$REPO")/new-383"

if part 1; then
# --- gate A, must block: real branch mutations at command position ----------
check block "bare checkout"            'git checkout develop'
check block "switch"                   'git switch -c feat/x'
check block "merge"                    'git merge develop'
check block "rebase"                   'git rebase -i origin/develop'
check block "branch rename"            'git branch -m old new'
check block "branch force rename"      'git branch -M old new'
check block "branch copy"              'git branch -c old new'
check block "branch --move"            'git branch --move old new'
check block "branch --copy"            'git branch --copy old new'
check block "branch rename after -q"    'git branch -q -m old new'
check block "branch rename, clustered"  'git branch -vm old new'
check block "branch --move after a flag" 'git branch --quiet --move old new'
check block "branch copy after a flag"  'git branch -q -C old new'
check block "after && (cd inside main)"  'cd .claude && git checkout develop'
check block "after ;"                  'echo hi; git merge develop'
check block "after |"                  'true | git checkout develop'
check block "inside then"              'if true; then git checkout develop; fi'
check block "inside subshell"          '(git rebase origin/develop)'
check block "env prefix"               'GIT_PAGER=cat git checkout develop'
check block "checkout -- file"         'git checkout -- package.json'
check block "newline separated"        $'yarn lint\ngit merge develop'

# --- gate A, branch deletion: blocked only when a worktree has it checked out -
# main is checked out in the main checkout, wt-a in the linked worktree.
check allow "delete, not checked out"          'git branch -d feat/x'
check allow "force delete, not checked out"    'git branch -D feat/x'
check allow "--delete, not checked out"        'git branch --delete feat/x'
check allow "--delete --force"                 'git branch --delete --force feat/x'
check allow "-f -d, not checked out"           'git branch -f -d feat/x'
check allow "several names, none checked out"  'git branch -D feat/x feat/y'
check allow "delete after &&"                  'git fetch --prune && git branch -D feat/x'
check block "delete branch of linked worktree" 'git branch -d wt-a'
check block "force delete main-checkout HEAD"  'git branch -D main'
check block "--delete checked-out branch"      'git branch --delete wt-a'
check block "-f -d checked-out branch"         'git branch -f -d wt-a'
check block "one of several is checked out"    'git branch -D feat/x wt-a'
check block "case variant of checked-out name" 'git branch -D WT-A'
check block "names after --"                   'git branch -D -- wt-a'
check block "delete ok, then rename"           'git branch -D feat/x && git branch -m a b'
check block "quoted name cannot be resolved"   'git branch -D "wt-a"'
check block "#403 partly quoted name"           'git branch -D wt-"a"'
check block "#403 partly quoted, single"       "git branch -D wt-'a'"
check allow "#403 branch literally named Q"    'git branch -D Q'
# shellcheck disable=SC2016 # literal text, not an expansion
check block "variable name cannot be resolved" 'git branch -D $BR'
check block "@{-1} cannot be resolved"         'git branch -d @{-1}'
check block "delete with unknown flag"         'git branch -d --edit-description wt-a'
check allow "remote-tracking -dr"              'git branch -dr origin/feat/x'
check allow "remote-tracking -rd"              'git branch -rd origin/wt-a'
check allow "remote-tracking -Dr"              'git branch -Dr origin/main'
check allow "remote-tracking -d -r"            'git branch -d -r origin/feat/x'
check allow "--delete --remotes"               'git branch --delete --remotes origin/wt-a'

# --- gate A, #384: worktree removed earlier in the same && chain ------------
# The hook runs before the command, so the worktree is still listed. A literal
# `git worktree remove <path>` linked by && frees that worktree's branch only.
# wt-b exists for this block alone: other blocks count the linked worktrees.
WTB="$REPO/.claude/worktrees/wt-b"
git -C "$REPO" worktree add -q "$WTB" -b wt-b
check allow "#384 remove X && branch -D bX"        "git worktree remove $WT && git branch -D wt-a"
check allow "#384 remove --force X && -D bX"       "git worktree remove --force $WT && git branch -D wt-a"
check allow "#384 remove -f -f X && -d bX"         "git worktree remove -f -f $WT && git branch -d wt-a"
check allow "#384 relative path from the cwd"      'git worktree remove .claude/worktrees/wt-a && git branch -D wt-a'
check allow "#384 git -C <dir> worktree remove"    'git -C .claude worktree remove worktrees/wt-a && git branch -D wt-a'
check allow "#384 && chain through another step"   "git worktree remove $WT && git fetch --prune && git branch -D wt-a"
check allow "#384 both worktrees removed"          "git worktree remove $WT && git worktree remove $WTB && git branch -D wt-a wt-b"
check block "#384 remove X ; branch -D bX"         "git worktree remove $WT ; git branch -D wt-a"
check block "#384 remove X || branch -D bX"        "git worktree remove $WT || git branch -D wt-a"
check block "#384 remove X | ... && branch -D bX"  "git worktree remove $WT | cat && git branch -D wt-a"
check block "#384 remove X & branch -D bX"         "git worktree remove $WT & git branch -D wt-a"
check block "#384 removal broken by a ; earlier"   "git worktree remove $WT ; true && git branch -D wt-a"
check block "#384 remove X newline branch -D bX"   "git worktree remove $WT
git branch -D wt-a"
check block "#384 remove Y && branch -D bX"        "git worktree remove $WTB && git branch -D wt-a"
check block "#384 branch held by another worktree" "git worktree remove $WT && git branch -D wt-a wt-b"
check block "#384 main worktree is never freed"    "git worktree remove $REPO && git branch -D main"
check block "#384 quoted path"                     "git worktree remove \"$WT\" && git branch -D wt-a"
# The scanner blanks `\;` to a space, so it reads the path as $WT; git gets "$WT;".
check block "#384 escaped character in the path"   "git worktree remove $WT\\; && git branch -D wt-a"
check block "#384 unknown remove flag"             "git worktree remove --dry $WT && git branch -D wt-a"
check block "#384 removal inside bash -c"          "bash -c 'git worktree remove $WT' && git branch -D wt-a"
check block "#384 delete before the removal"       "git branch -D wt-a && git worktree remove $WT"
# Review of #387: each case below was allowed (or wrongly blocked) before.
check block "#384 negated removal"                 "! git worktree remove $WT && git branch -D wt-a"
check block "#384 removal reached through ||"      "false || git worktree remove $WT && git branch -D wt-a"
check allow "#384 || before an && removal"         "false || true && git worktree remove $WT && git branch -D wt-a"
check block "#384 worktree add re-checks it out"   "git worktree add $REPO/x wt-a && git branch -D wt-a"
check block "#384 worktree add after the removal"  "git worktree remove $WT && git worktree add $REPO/x wt-a && git branch -D wt-a"
check block "#384 checkout in another worktree"    "git worktree remove $WT && git -C $WTB checkout wt-a && git branch -D wt-a"
check block "#384 switch in another worktree"      "git worktree remove $WT && git -C $WTB switch wt-a && git branch -D wt-a"
check block "#384 a script between them"           "git worktree remove $WT && bash ./setup.sh && git branch -D wt-a"
check block "#384 checkout inside bash -c"         "git worktree remove $WT && bash -c 'git -C $WTB checkout wt-a' && git branch -D wt-a"
check allow "#384 read-only steps between them"    "git worktree remove $WT && echo done && git status && git branch -D wt-a"
check allow "#384 remove 2>&1 && delete"           "git worktree remove $WT 2>&1 && git branch -D wt-a"
check allow "#384 remove >/dev/null 2>&1"          "git worktree remove $WT >/dev/null 2>&1 && git branch -D wt-a"
check allow "#384 remove &>/dev/null"              "git worktree remove $WT &>/dev/null && git branch -D wt-a"
check block "#384 remove |& cat"                   "git worktree remove $WT |& cat && git branch -D wt-a"
check allow "#384 && then newline"                 "git worktree remove $WT &&
git branch -D wt-a"
check block "#384 || then newline"                 "git worktree remove $WT ||
git branch -D wt-a"
check allow "#384 remove -- <path>"                "git worktree remove -- $WT && git branch -D wt-a"
check allow "#384 remove by unique suffix"         'git worktree remove wt-a && git branch -D wt-a'
check block "#384 suffix of another worktree"      'git worktree remove wt-b && git branch -D wt-a'
check allow "#384 backslash elsewhere"             "echo 'a\\b'; git worktree remove $WT && git branch -D wt-a"
check allow "#384 payload before the removal"      "bash -c 'true' && git worktree remove $WT && git branch -D wt-a"
check allow "#384 payload between them"            "git worktree remove $WT && bash -c 'true' && git branch -D wt-a"
check allow "#384 delete inside a payload"         "git worktree remove $WT && bash -c 'git branch -D wt-a'"
git -C "$REPO" worktree remove --force "$WTB"
git -C "$REPO" branch -q -D wt-b

# --- gate A, must allow: the verb appears, but never as a command ------------
check allow "verb in commit message"   'git commit -m "docs: explain that git checkout is blocked"'
check allow "verb in PR body"          'gh pr create --body "then git merge into develop"'
check allow "verb in single quotes"    "grep -r 'git rebase' .claude/"
check allow "separator inside quotes"  'git commit -m "fix; git checkout foo"'
# Written to a file, as a doc heredoc is: a develop answer keeps gate C out of
# the way, so only gate A's reading of the body is under test.
mark prose-dev develop 60
check_in "$REPO" allow "heredoc prose"          prose-dev $'cat > x.md <<\'EOF\'\nUse git checkout carefully\nEOF'
check_in "$REPO" allow "unquoted heredoc prose" prose-dev $'cat > x.md <<EOF\nrun git merge here\nEOF'
check allow "echo of the verb"         'echo "git branch -d foo"'

# --- gate A, must allow: safe git usage --------------------------------------
check allow "restore"                  'git restore package.json'
check allow "branch listing"           'git branch --list'
check allow "branch show-current"      'git branch --show-current'
check allow "branch sort key with a dash" 'git branch --sort -committerdate'
check allow "branch -u with a glued name" 'git branch -uorigin/main'
check allow "branch -vv"               'git branch -vv --merged main'
check allow "status"                   'git status --porcelain'
check allow "push"                     'git push origin HEAD'
check allow "log"                      'git log --oneline -5'
check allow "worktree add"             'git worktree add -b feat/x /tmp/wt origin/develop'
check allow "merge-base query"         'git merge-base --is-ancestor abc develop'
check allow "cherry query"             'git cherry develop feat/x'
check allow "sanctioned cleanup"       '.claude/lib/branch-cleanup.sh --branch feat/x'

# --- commands that target a linked worktree are worktree work ----------------
check allow "cd into a worktree, then switch" "cd $WT && git checkout develop"
check allow "git -C a worktree, delete"       "git -C $WT branch -d feat/x"
check block "same verb, no worktree named"    'git checkout develop'

# --- resolved per segment: the cwd, then each cd, then git -C / --git-dir -----
check allow "cd outside any repo, then checkout"   'cd /tmp && git checkout develop'
check block "worktree only mentioned, then checkout" "ls $WT; git checkout develop"
check block "cd scoped to its subshell"            "(cd $WT && git status); git checkout develop"
check_in "$WT" block "cd from a worktree into main"   none-sess "cd $REPO && git checkout develop"
check_in "$WT" block "git -C main from a worktree"    none-sess "git -C $REPO checkout develop"
check_in "$WT" block "--git-dir of main from a worktree" none-sess "git --git-dir=$REPO/.git checkout develop"
check_in "$WT" allow "relative cd staying in the worktree" none-sess "cd . && git checkout develop"

# --- launchers and git global options are looked through ----------------------
check block "git -C main"               "git -C $REPO checkout develop"
check block "gh pr checkout"            'gh pr checkout 5'
check block "gh pr co, a flag first"    'gh pr -R o/r co 5'
check block "gh co, the default alias"  'gh co 5'
check block "cd into main, gh pr checkout" "cd $REPO && gh pr checkout 5"
check allow "cd into a worktree, gh pr checkout" "cd $WT && gh pr checkout 5"
check allow "gh pr checkout into its own worktree" 'gh pr checkout 5 --worktree /tmp/pr5'
check allow "gh pr view and checks"     'gh pr view 5 && gh pr checks 5'
check allow "gh pr checkout in a body"  'gh pr comment 5 --body "run gh pr checkout 5"'
check block "gh -R before pr"           'gh -R o/r pr checkout 5'
check block "gh --repo before pr, co"   'gh --repo o/r pr co 5'
check block "gh pr with a glued -R"     'gh pr -Ro/r checkout 5'
check block "gh --repo=, after the verb" 'gh pr checkout --repo=o/r 5'
check block "gh by its path"            '/opt/homebrew/bin/gh pr checkout 5'
check block "--worktree only in a comment" 'gh pr checkout 5 # --worktree x'
check block "gh pr checkout in bash -c" "bash -c 'gh pr checkout 5'"
check_in "$WT" block "GIT_DIR of main, gh pr checkout" none-sess "GIT_DIR=$REPO/.git gh pr checkout 5"
check_in "$WT" block "exported GIT_DIR of main, gh pr checkout" none-sess "export GIT_DIR=$REPO/.git && gh pr checkout 5"
check_in "$WT" allow "gh pr checkout in a worktree" none-sess 'gh pr checkout 5'
check block "git -c key=value"          'git -c core.x=1 checkout develop'
check block "git --no-pager"            'git --no-pager checkout develop'
check block "git -P and -c together"    'git -P -c a.b=c switch develop'
check block "env prefix command"        'env git checkout develop'
check block "env with assignment"       'env GIT_TRACE=1 git merge develop'
check block "command prefix"            'command git checkout develop'
check block "timeout"                   'timeout 5 git checkout develop'
check block "timeout with options"      'timeout -k 5 --signal=KILL -s INT 10m git merge develop'
check block "gtimeout, by its path"     '/opt/homebrew/bin/gtimeout --foreground 5 git checkout develop'
check block "timeout behind env"        'env A=1 timeout 5 git checkout develop'
check block "nohup behind timeout"      'timeout 5 nohup git checkout develop'
check block "timeout bash -c"           "timeout 5 bash -c 'git checkout develop'"
check block "stdbuf"                    'stdbuf -oL -e 0 git checkout develop'
check block "caffeinate"                'caffeinate -i -t 60 git checkout develop'
check allow "timeout of a read"         'timeout 5 git status'
check allow "timeout in a worktree"     "cd $WT && timeout 5 git checkout develop"
check allow "timeout alone"             'timeout --help'
check block "absolute git binary"       '/usr/bin/git checkout develop'
check block "bash -c payload"           "bash -c 'git checkout develop'"
check block "sh -lc payload after cd"   "sh -lc 'cd . && git rebase develop'"
check block "eval payload"              'eval "git checkout develop"'
check allow "bash -c payload in worktree" "bash -c 'cd $WT && git checkout develop'"
check allow "command -v is a lookup"    'command -v git'
check allow "bash -c prose only"        "bash -c 'echo git checkout develop'"

# --- an operation already in progress may be resumed or unwound -------------
check allow "rebase --continue"         'git rebase --continue'
check allow "rebase --abort"            'git rebase --abort'
check allow "rebase --skip"             'git rebase --skip'
check allow "merge --abort"             'git merge --abort'
check allow "merge --continue"          'git merge --continue'
check allow "editor-less continue"      'GIT_EDITOR=true git rebase --continue'
check allow "continue via -c"           'git -c core.editor=true rebase --continue'
check block "rebase --onto is not a resume" 'git rebase --onto main develop'
check block "continue plus a new rebase" 'git rebase --continue && git rebase main'

# --- pull and branch -f move the checked-out branch or a ref -----------------
check block "pull"                      'git pull'
check block "pull --rebase"             'git pull --rebase origin develop'
check block "branch -f"                 'git branch -f feat/x HEAD~1'
check block "branch --force"            'git branch --force feat/x origin/feat/x'
check allow "fetch is not pull"         'git fetch origin'

# --- output contract: silence on allow, deny on block -------------------------
OUT=$(run_hook "$REPO" none-sess 'git status')
if [ -z "$OUT" ]; then
  PASS=$((PASS + 1))
else
  FAIL=$((FAIL + 1))
  echo "FAIL  an allowed command must print nothing (approve would skip the permission prompt)" >&2
fi
OUT=$(printf '{"tool_input":{},"cwd":%s,"session_id":"none-sess"}' "$(printf '%s' "$REPO" | jq -Rs .)" | "$HOOK")
RC=$?
if [ "$RC" -eq 0 ] && [ -z "$OUT" ]; then
  PASS=$((PASS + 1))
else
  FAIL=$((FAIL + 1))
  echo "FAIL  a payload with no command must pass silently (rc=$RC, stdout: $OUT)" >&2
fi
# Since 3.0 the deny is the hookSpecificOutput form alone: the top-level
# decision/reason pair is the deprecated PreToolUse spelling, dropped with
# the host floor (#266).
OUT=$(run_hook "$REPO" none-sess 'git checkout develop')
if jq -e '.hookSpecificOutput.permissionDecision == "deny" and (.hookSpecificOutput.permissionDecisionReason | length > 0) and (has("decision") or has("reason") | not)' >/dev/null <<< "$OUT"; then
  PASS=$((PASS + 1))
else
  FAIL=$((FAIL + 1))
  echo "FAIL  a block must carry permissionDecision deny with its reason, and no legacy decision/reason pair" >&2
fi

# --- gate A escape hatch, and gate A holds in develop mode too ---------------
check allow "documented bypass"        'MYSPEC_ALLOW_BRANCH_OPS=1 git checkout develop'
check block "bypass alone on its line" "MYSPEC_ALLOW_BRANCH_OPS=1"$'\n''git checkout develop'
# #779: the marker as git's first option keeps the command starting with git.
check allow "bypass as git -c"                 'git -c myspec.allowBranchOps=1 checkout develop'
check block "git -c, another key"               'git -c myspec.allowBranchOps=0 checkout develop'
check block "git -c marker, not git's first option" 'git checkout develop -c myspec.allowBranchOps=1 x'
check_in "$WT" allow "feature-complete: git -c bypass, git -C main merge" none-sess "git -c myspec.allowBranchOps=1 -C $REPO merge wt-a"
# feature-complete Options 1 and 4 run from a linked worktree: git refuses to
# check out the base branch there while the main checkout holds it, so the
# skill merges with `git -C <main checkout>` and deletes the feature branch
# only after its worktree is removed.
check_in "$WT" allow "feature-complete: bypass, git -C main pull"     none-sess "MYSPEC_ALLOW_BRANCH_OPS=1 git -C $REPO pull"
check_in "$WT" allow "feature-complete: bypass, git -C main merge"    none-sess "MYSPEC_ALLOW_BRANCH_OPS=1 git -C $REPO merge wt-a"
check_in "$WT" block "feature-complete: git -C main pull, no bypass"  none-sess "git -C $REPO pull"
check_in "$WT" block "feature-complete: git -C main merge, no bypass" none-sess "git -C $REPO merge wt-a"
check_in "$WT" allow "feature-complete: git -C main branch -d, no tree holds it" none-sess "git -C $REPO branch -d feat/x"
check_in "$WT" allow "feature-complete: git -C main branch -D, no tree holds it" none-sess "git -C $REPO branch -D feat/x"
check_in "$WT" block "feature-complete: git -C main branch -d, worktree still holds it" none-sess "git -C $REPO branch -d wt-a"
mark dev-sess develop 60
check_in "$REPO" block "develop mode does not lift the branch guard" dev-sess 'git checkout main'

# --- inside a linked worktree everything is approved --------------------------
mark wt-sess worktree 60 "$WT"
check_in "$WT" allow "checkout inside the worktree" wt-sess 'git checkout -b feat/y'
check_in "$WT" allow "build inside the worktree"    wt-sess 'yarn build'
# feature-complete Option 1 from a worktree-mode session: the merge into the
# main checkout passes, and re-running verification there needs gate B's escape.
check_in "$WT" allow "feature-complete, worktree mode: bypass, git -C main merge" wt-sess "MYSPEC_ALLOW_BRANCH_OPS=1 git -C $REPO merge wt-a"
check_in "$WT" block "feature-complete, worktree mode: verify build in main"      wt-sess "cd $REPO && npm run build"
check_in "$WT" allow "feature-complete, worktree mode: verify build, escape"      wt-sess "cd $REPO && MYSPEC_ALLOW_MAIN_CHECKOUT=1 npm run build"
fi  # part 1

if part 2; then
# --- gate B, worktree mode: tree-specific work must not run in the main checkout
mark wt-sess worktree 60 "$ALT_WT"
check_in "$REPO" block "build"                wt-sess 'yarn build'
check_in "$REPO" block "npm run build"        wt-sess 'npm run build'
check_in "$REPO" block "pnpm install"         wt-sess 'pnpm install'
check_in "$REPO" block "install"              wt-sess 'yarn install'
check_in "$REPO" block "add a dep"            wt-sess 'yarn add lodash'
check_in "$REPO" block "e2e"                  wt-sess 'yarn test:e2e:mocked'
check_in "$REPO" block "lint:fix"             wt-sess 'yarn lint:fix'
check_in "$REPO" block "npm ci"               wt-sess 'npm ci'
check_in "$REPO" block "pip install"          wt-sess 'pip install -r requirements.txt'
check_in "$REPO" block "cargo build"          wt-sess 'cargo build --release'
check_in "$REPO" block "push"                 wt-sess 'git push origin HEAD'
check_in "$REPO" block "push under timeout"   wt-sess 'timeout 600 git push origin HEAD'
check_in "$REPO" block "build under caffeinate" wt-sess 'caffeinate -i npm run build'
check_in "$REPO" block "worktree prune"       wt-sess 'git worktree prune'
check_in "$REPO" block "after && (cd inside main)" wt-sess 'cd .claude && yarn build'
check_in "$REPO" block "project blockInMain"  wt-sess 'make deploy'

# The list is the setting isolation.blockInMain (#250): its schema default
# covers the JVM, .NET and Make stacks too, and a project trims it.
check_in "$REPO" block "gradle wrapper build"  wt-sess './gradlew build'
check_in "$REPO" block "gradle task path"      wt-sess 'gradle :app:assemble'
check_in "$REPO" block "maven package"         wt-sess 'mvn -q -pl api package'
check_in "$REPO" block "maven wrapper install" wt-sess './mvnw clean install'
check_in "$REPO" block "dotnet build"          wt-sess 'dotnet build'
check_in "$REPO" block "bare make"             wt-sess 'make'
check_in "$REPO" block "make install"          wt-sess 'make -j 4 install'
check_in "$REPO" allow "gradle test"           wt-sess './gradlew test'
check_in "$REPO" allow "dotnet test"           wt-sess 'dotnet test'
check_in "$REPO" allow "make lint"             wt-sess 'make lint'
# The directory flags of make, maven and gradle say where the build runs, like
# `cd` and `git -C`; a make dry run (-n, -q) only reports.
check_in "$REPO" allow "make -C worktree"      wt-sess 'make -C .claude/worktrees/wt-a build'
check_in "$REPO" allow "make --directory="     wt-sess 'make --directory=.claude/worktrees/wt-a install'
check_in "$REPO" allow "make -C after target"  wt-sess 'make build -C .claude/worktrees/wt-a'
check_in "$REPO" allow "mvn -f worktree pom"   wt-sess 'mvn -f .claude/worktrees/wt-a/pom.xml package'
check_in "$REPO" allow "mvnw --file worktree"  wt-sess './mvnw --file .claude/worktrees/wt-a clean install'
check_in "$REPO" allow "gradlew -p worktree"   wt-sess './gradlew -p .claude/worktrees/wt-a build'
check_in "$REPO" allow "gradle --project-dir"  wt-sess 'gradle --project-dir=.claude/worktrees/wt-a assemble'
check_in "$REPO" allow "make -n"               wt-sess 'make -n'
check_in "$REPO" allow "make --dry-run build"  wt-sess 'make --dry-run build'
check_in "$REPO" allow "make -q install"       wt-sess 'make -q install'
check_in "$REPO" block "make build in main"    wt-sess 'make build'
check_in "$REPO" block "make -C inside main"   wt-sess 'make -C .claude build'
check_in "$REPO" block "mvn -f main pom"       wt-sess 'mvn -f pom.xml package'
check_in "$REPO" block "gradlew -p main"       wt-sess './gradlew -p . build'
check_in "$REPO" block "make -j value not -n"  wt-sess 'make -j4 build'
# -C inside a short-option cluster names the directory too.
check_in "$REPO" allow "make -kC worktree"     wt-sess 'make -kC .claude/worktrees/wt-a build'
check_in "$REPO" allow "make -sC attached"     wt-sess 'make -sC.claude/worktrees/wt-a build'
check_in "$REPO" block "make -kC main dir"     wt-sess 'make -kC .claude build'
check_in "$WT"   block "make -kC main from wt" wt-sess "make -kC $REPO build"
# Only the options that take a value consume the next word; a target after
# any other flag is a target, not a value (`make -s test` is a test run).
check_in "$REPO" allow "make -s test"          wt-sess 'make -s test'
check_in "$REPO" allow "make -j4 lint"         wt-sess 'make -j4 lint'
check_in "$REPO" allow "make -k check"         wt-sess 'make -k check'
check_in "$REPO" allow "make -f file test"     wt-sess 'make -f Makefile.ci test'
check_in "$REPO" allow "make -j 4 lint"        wt-sess 'make -j 4 lint'
check_in "$REPO" block "make -s, default goal" wt-sess 'make -s'
check_in "$REPO" block "make -f file, default" wt-sess 'make -f Makefile.ci'
check_in "$REPO" block "make --file f all"     wt-sess 'make --file Makefile.ci all'
MYSPEC_JSON=$(cat "$REPO/.myspec.json")
jq '.isolation.ignoreBlockInMain = ["^git[[:space:]]+push([[:space:]]|$)"]' <<< "$MYSPEC_JSON" > "$REPO/.myspec.json"
check_in "$REPO" allow "ignoreBlockInMain drops a default entry" wt-sess 'git push origin HEAD'
check_in "$REPO" block "ignoreBlockInMain keeps the others"      wt-sess 'yarn build'
check_in "$REPO" block "ignoreBlockInMain keeps project entries" wt-sess 'make deploy'
printf '%s\n' "$MYSPEC_JSON" > "$REPO/.myspec.json"
# An ignore entry that names no blockInMain entry drops nothing: say so on
# stderr, once per entry, and still block.
jq '.isolation.ignoreBlockInMain = ["^git[[:space:]]+push", "^git[[:space:]]+worktree[[:space:]]+prune([[:space:]]|$)"]' <<< "$MYSPEC_JSON" > "$REPO/.myspec.json"
check_in "$REPO" block "a near-miss ignore entry drops nothing" wt-sess 'git push origin HEAD'
err=$(run_hook "$REPO" wt-sess 'git push origin HEAD' 2>&1 >/dev/null)
if [ "$(grep -c 'ignoreBlockInMain entry matches no isolation.blockInMain entry' <<< "$err")" = 1 ] \
    && grep -qF 'drops nothing: ^git[[:space:]]+push' <<< "$err"; then
  PASS=$((PASS + 1))
else
  FAIL=$((FAIL + 1)); echo "FAIL  an unmatched ignoreBlockInMain entry is named on stderr, the matched one is not (got: $err)" >&2
fi
printf '%s\n' "$MYSPEC_JSON" > "$REPO/.myspec.json"

# Issue #164: build targets and container execs run against the main tree too.
check_in "$REPO" block "yarn build:<target>"          wt-sess 'yarn build:web'
check_in "$REPO" block "npm run build:<target>"       wt-sess 'npm run build:prod'
check_in "$REPO" block "npm run-script build"         wt-sess 'npm run-script build'
check_in "$REPO" block "composer build script"        wt-sess 'composer build'
check_in "$REPO" block "composer run-script build:x"  wt-sess 'composer run-script build:prod'
check_in "$REPO" block "docker compose exec"          wt-sess 'docker compose exec app php artisan migrate'
check_in "$REPO" block "docker-compose exec"          wt-sess 'docker-compose exec app ls'
check_in "$REPO" block "docker compose -f f exec"     wt-sess 'docker compose -f compose.dev.yml exec app ls'
check_in "$REPO" block "docker compose --ansi never exec" wt-sess 'docker compose --ansi never exec -T app ls'
check_in "$REPO" allow "docker compose ps"            wt-sess 'docker compose ps'
check_in "$REPO" allow "docker compose logs"          wt-sess 'docker compose logs app'
check_in "$REPO" allow "exec named as an argument"    wt-sess 'docker compose logs exec'
check_in "$REPO" allow "a script merely named build-ish" wt-sess 'yarn builder'

# Issue #223: a dry-run prune only reports.
check_in "$REPO" allow "worktree prune --dry-run"     wt-sess 'git worktree prune --dry-run'
check_in "$REPO" allow "worktree prune -n"            wt-sess 'git worktree prune -n'
check_in "$REPO" allow "worktree prune -nv"           wt-sess 'git worktree prune -nv'
check_in "$REPO" allow "worktree prune -v --dry-run"  wt-sess 'git worktree prune -v --dry-run'
check_in "$REPO" block "worktree prune -v"            wt-sess 'git worktree prune -v'
check_in "$REPO" block "worktree prune --expire"      wt-sess 'git worktree prune --expire now'
check_in "$REPO" block "dry run, then a real prune"   wt-sess 'git worktree prune -n && git worktree prune'
# The carve-out loosens the default entries only: a project entry that
# matches the dry run blocks it.
MYSPEC_JSON=$(cat "$REPO/.myspec.json")
jq '.isolation.blockInMain += ["^git[[:space:]]+worktree[[:space:]]+prune"]' <<< "$MYSPEC_JSON" > "$REPO/.myspec.json"
check_in "$REPO" block "project prune entry blocks --dry-run" wt-sess 'git worktree prune --dry-run'
check_in "$REPO" block "project prune entry blocks -n"        wt-sess 'git worktree prune -n'
printf '%s\n' "$MYSPEC_JSON" > "$REPO/.myspec.json"
check_in "$REPO" allow "default entry keeps the carve-out"     wt-sess 'git worktree prune --dry-run'

# Issue #646: a push that only deletes remote refs sends nothing from the tree.
check_in "$REPO" allow "push --delete"                 wt-sess 'git push origin --delete fix/x'
check_in "$REPO" allow "push -d"                       wt-sess 'git push origin -d fix/x'
check_in "$REPO" allow "push --delete before remote, 2 refs" wt-sess 'git push --delete origin fix/x fix/y'
check_in "$REPO" allow "push :ref"                     wt-sess 'git push origin :fix/x'
check_in "$REPO" allow "push :ref :ref"                wt-sess 'git push origin :fix/x :refs/heads/fix/y'
check_in "$REPO" allow "push -q --force :ref"          wt-sess 'git push -q --force origin :fix/x'
check_in "$REPO" allow "push --delete, then branch -D" wt-sess 'git push origin --delete fix/x && git branch -D fix/x'
check_in "$REPO" block "push --delete, no ref"         wt-sess 'git push origin --delete'
check_in "$REPO" block "push :ref with a normal refspec" wt-sess 'git push origin :fix/x HEAD'
check_in "$REPO" block "push --delete, then a push"    wt-sess 'git push origin --delete fix/x && git push origin HEAD'
check_in "$REPO" block "push --delete --all"           wt-sess 'git push --delete --all origin'
check_in "$REPO" block "push --mirror :ref"            wt-sess 'git push --mirror origin :fix/x'
check_in "$REPO" block "push --prune :ref"             wt-sess 'git push --prune origin :fix/x'
check_in "$REPO" block "push --tags :ref"              wt-sess 'git push --tags origin :fix/x'
check_in "$REPO" block "push -u --delete"              wt-sess 'git push -u origin --delete fix/x'
check_in "$REPO" block "push : (matching refs)"        wt-sess 'git push origin :'
check_in "$REPO" block "push +:ref"                    wt-sess 'git push origin +:fix/x'
check_in "$REPO" block "push src: (not a delete)"      wt-sess 'git push origin fix/x:'
check_in "$REPO" block "push --delete src:dst"         wt-sess 'git push origin --delete fix/x:fix/y'
check_in "$REPO" block "push --delete HEAD"            wt-sess 'git push origin --delete HEAD'
check_in "$REPO" block "push :HEAD"                    wt-sess 'git push origin :HEAD'
# shellcheck disable=SC2016 # literal text, not an expansion
check_in "$REPO" block "push --delete, variable ref"   wt-sess 'git push origin --delete $B'
# A quoted word is blanked by the scanner and could hide a flag: fail closed.
check_in "$REPO" block "push --delete, quoted flag"    wt-sess 'git push origin "--all" --delete fix/x'
check_in "$REPO" block "push --delete, quoted ref"     wt-sess 'git push origin --delete "fix/x"'
check_in "$REPO" block "push to a relative path remote" wt-sess 'git push ../other :fix/x'
# shellcheck disable=SC2016 # literal text, not an expansion
check_in "$REPO" block "push to a variable remote"    wt-sess 'R=../other; git push $R :fix/x'
check_in "$REPO" block "push to a quoted remote"       wt-sess 'git push "../other" :fix/x'
check_in "$REPO" block "push --delete, stderr to a file" wt-sess 'git push origin --delete fix/x 2> log fix/y'
check_in "$REPO" allow "push --delete, ref with a Q"   wt-sess 'git push origin --delete fix/QA-1'
check_in "$REPO" allow "push --delete, 2>&1"           wt-sess 'git push origin --delete fix/x 2>&1'
check_in "$REPO" allow "push --delete, >/dev/null 2>&1" wt-sess 'git push origin --delete fix/x >/dev/null 2>&1'
check_in "$REPO" allow "push --delete --"              wt-sess 'git push origin --delete -- fix/x'
jq '.isolation.blockInMain += ["^git[[:space:]]+push[[:space:]]"]' <<< "$MYSPEC_JSON" > "$REPO/.myspec.json"
check_in "$REPO" block "project push entry blocks --delete" wt-sess 'git push origin --delete fix/x'
printf '%s\n' "$MYSPEC_JSON" > "$REPO/.myspec.json"

# #860: dev servers and unit tests are allowed by default only. A project
# entry blocks them, so work-isolation.md must not promise them (checked in
# lib/tests/work-isolation-split.test.sh).
check_in "$REPO" allow "default: a dev server"  wt-sess 'pnpm dev:api'
check_in "$REPO" allow "default: unit tests"    wt-sess 'pnpm test'
# shellcheck disable=SC2016 # the issue's patterns, not expansions
jq '.isolation.blockInMain += ["^pnpm[[:space:]]+(run[[:space:]]+)?dev(:[a-z]+)?([[:space:]]|$)", "^pnpm[[:space:]]+(run[[:space:]]+)?test(:[^[:space:]]+)?([[:space:]]|$)"]' \
  <<< "$MYSPEC_JSON" > "$REPO/.myspec.json"
check_in "$REPO" block "project entry blocks a dev server" wt-sess 'pnpm dev:api'
check_in "$REPO" block "project entry blocks unit tests"   wt-sess 'pnpm test'
printf '%s\n' "$MYSPEC_JSON" > "$REPO/.myspec.json"

# Project entries match as `grep -E` reads them (#524): GNU's \s \S \w \W,
# which bash gets as POSIX classes, \b, which only grep runs, and a leading
# `*`, which GNU grep reads as a literal where regcomp rejects it.
jq '.isolation.blockInMain += ["^terraform\\s+apply\\S*$", "^helm\\b.*\\bupgrade\\b", "^[\\s]x", "*cdk"]' \
  <<< "$MYSPEC_JSON" > "$REPO/.myspec.json"
check_in "$REPO" block "project entry with \\s"            wt-sess 'terraform  apply'
check_in "$REPO" allow "project entry with \\S, no match"  wt-sess 'terraform apply x'
check_in "$REPO" block "project entry with \\b"            wt-sess 'helm --debug upgrade app'
check_in "$REPO" allow "project entry with \\b, no match"  wt-sess 'helm upgrades'
check_in "$REPO" block "[\\s] in a bracket is \\ or s"     wt-sess 'sx'
# shellcheck disable=SC2063 # the ERE under test, not a glob
if grep -qE -- '*cdk' <<< 'x*cdk' 2>/dev/null; then want=block; else want=allow; fi
check_in "$REPO" "$want" "an ERE regcomp rejects, as grep reads it" wt-sess 'x*cdk'
# A malformed entry is named once and does not stop the grep of the others.
jq '.isolation.blockInMain += ["^helm\\b.*\\bupgrade\\b", "^npm["]' <<< "$MYSPEC_JSON" > "$REPO/.myspec.json"
check_in "$REPO" block "a malformed entry leaves the others" wt-sess 'helm upgrade app'
err=$(run_hook "$REPO" wt-sess 'echo a; echo b' 2>&1 >/dev/null)
if [ "$(grep -c 'no valid extended regex, so it blocks nothing: \^npm\[' <<< "$err")" = 1 ]; then
  PASS=$((PASS + 1))
else
  FAIL=$((FAIL + 1)); echo "FAIL  a malformed blockInMain entry is named once on stderr (got: $err)" >&2
fi
printf '%s\n' "$MYSPEC_JSON" > "$REPO/.myspec.json"

# --- gate B, worktree mode: these stay allowed on purpose --------------------
check_in "$REPO" allow "read-only lint"       wt-sess 'yarn lint'
check_in "$REPO" allow "dev server"           wt-sess 'yarn dev'
check_in "$REPO" allow "unit tests"           wt-sess 'yarn test:unit'
check_in "$REPO" allow "make test"            wt-sess 'make test'
check_in "$REPO" allow "git status"           wt-sess 'git status --porcelain'
check_in "$REPO" allow "git log"              wt-sess 'git log --oneline -5'
check_in "$REPO" allow "worktree list"        wt-sess 'git worktree list'
check_in "$REPO" allow "build named in prose" wt-sess 'git commit -m "chore: yarn build output"'
check_in "$REPO" allow "documented bypass"    wt-sess 'MYSPEC_ALLOW_MAIN_CHECKOUT=1 yarn install'

# --- gate B: a command that explicitly targets a worktree is already correct --
mark wt-sess worktree 60 "$WT"
check_in "$REPO" allow "cd into the worktree, build" wt-sess "cd $WT && yarn build"
check_in "$REPO" allow "git -C the worktree, push"   wt-sess "git -C $WT push origin HEAD"
check_in "$REPO" block "bare build still blocked"    wt-sess 'yarn build'

# --- develop mode: the main checkout IS the workplace ------------------------
mark dev-sess develop 60
check_in "$REPO" allow "develop mode, build"   dev-sess 'yarn build'
check_in "$REPO" allow "develop mode, install" dev-sess 'yarn install'
check_in "$REPO" allow "develop mode, push"    dev-sess 'git push origin HEAD'

# --- no decision: gate B stays out of the way ---------------------------------
rm -f "$STATE/"*.tsv
check_in "$REPO" allow "no decision recorded"  none-sess 'yarn build'
# A worktree removed after its merge keeps the session in worktree mode (#622).
mark gone-sess worktree 60 "$(dirname "$REPO")/wt/gone"
check_in "$REPO" block "worktree gone, still worktree mode (#622)" gone-sess 'yarn build'
# The block never sends it to a worktree left over, which is another session's.
OUT=$(run_hook "$REPO" gone-sess 'yarn build' | jq -r '.hookSpecificOutput.permissionDecisionReason')
case "$OUT" in
  *"cd "*) FAIL=$((FAIL + 1)); printf 'FAIL  worktree gone: block names another worktree: %s\n' "$OUT" >&2 ;;
  *"$(dirname "$REPO")/wt/gone no longer exists"*) PASS=$((PASS + 1)) ;;
  *) FAIL=$((FAIL + 1)); printf 'FAIL  worktree gone: block does not say so: %s\n' "$OUT" >&2 ;;
esac
# No path recorded and no linked worktree left (#646): the block does not
# send the agent to a worktree that does not exist.
BARE="$(dirname "$REPO")/no-wt"
mkdir -p "$BARE/.claude/state/sessions"
git init -q -b main "$BARE"
printf 'isolation\t%d\tmode=worktree\tpath=\tnote=\t.\n' "$(date +%s)" \
  > "$BARE/.claude/state/sessions/nopath-sess.tsv"
OUT=$(run_hook "$BARE" nopath-sess 'git push origin HEAD' | jq -r '.hookSpecificOutput.permissionDecisionReason')
case "$OUT" in
  *"Run it in the session's worktree instead"*) FAIL=$((FAIL + 1)); printf 'FAIL  no worktree: block sends the agent to one: %s\n' "$OUT" >&2 ;;
  *"no linked worktree exists"*) PASS=$((PASS + 1)) ;;
  *) FAIL=$((FAIL + 1)); printf 'FAIL  no worktree: block does not say so: %s\n' "$OUT" >&2 ;;
esac
mark old-sess worktree 30000 "$ALT_WT"
check_in "$REPO" block "decision past 8 h still holds (#416)" old-sess 'yarn build'

# --- issue #146: no session inherits another session's answer ---------------
# A subagent shares its parent's session id (#225) and reads its decision
# from the same file; one with another id gets nothing (step 7 removed the
# newest-marker fallback).
check_as() {  # check_as <want> <desc> <session-id> <command> <extra input fields as JSON>
  local want="$1" desc="$2" sid="$3" cmd="$4" extra="$5" got out rc
  out=$(jq -cn --arg c "$REPO" --arg s "$sid" --arg k "$cmd" --argjson x "$extra" \
    '{tool_input: {command: $k}, cwd: $c, session_id: $s} + $x' | "$HOOK")
  rc=$?
  if [[ "$out" == *'"deny"'* ]]; then got=block
  elif [ "$rc" -eq 0 ] && [ -z "$out" ]; then got=allow
  else got="noisy"; fi
  if [ "$got" = "$want" ]; then
    PASS=$((PASS + 1))
  else
    FAIL=$((FAIL + 1))
    printf 'FAIL  want=%-5s got=%-5s  %s\n      cmd: %s\n      rc=%s stdout: %s\n' \
      "$want" "$got" "$desc" "$cmd" "$rc" "$out" >&2
  fi
}
rm -f "$STATE/"*.tsv
mark other-sess worktree 60 "$OTHER_WT"
check_as allow "top-level session ignores another session's worktree decision" fresh-sess 'yarn build' '{}'
check_as block "subagent sharing the parent id follows it"  other-sess 'yarn build' '{"agent_id":"a1","agent_type":"general-purpose"}'
check_as allow "subagent with another id inherits nothing"  child-sess 'yarn build' '{"agent_id":"a1","agent_type":"general-purpose"}'
check_as allow "subagent (agent_type only) with another id inherits nothing" child-sess 'yarn build' '{"agent_type":"Explore"}'
mark other-sess develop 30
check_as allow "the session's last decision wins"           other-sess 'yarn build' '{"agent_id":"a1"}'
rm -f "$STATE/"*.tsv

# --- the block names the recorded worktree -----------------------------------
mark path-sess worktree 60 "$ALT_WT"
if grep -q "$ALT_WT" <<<"$(run_hook "$REPO" path-sess 'yarn build')"; then
  PASS=$((PASS + 1))
else
  FAIL=$((FAIL + 1))
  echo "FAIL  block reason did not name the recorded worktree path" >&2
fi

# --- every isolation block cites the installed procedure file (#226) ---------
cites() {  # cites <needle> <desc> <session-id> <command>
  if grep -qF -- "$1" <<<"$(run_hook "$REPO" "$3" "$4")"; then
    PASS=$((PASS + 1))
  else
    FAIL=$((FAIL + 1))
    echo "FAIL  $2 does not cite $1" >&2
  fi
}
cites '.ai/work-isolation.md' "gate A block" none-sess 'git checkout develop'
cites '.ai/work-isolation.md' "branch -f block" none-sess 'git branch -f feat/x HEAD~1'
cites 'Full procedure: .ai/work-isolation.md' "gate B block" path-sess 'yarn build'
cp "$REPO/.myspec.json" "$REPO/.myspec.json.bak"
printf '{"aiDir":"docs/ai/","frameworkVersion":"2.0.0"}\n' > "$REPO/.myspec.json"
cites 'docs/ai/work-isolation.md' "gate A block under a custom aiDir" none-sess 'git checkout develop'
mv "$REPO/.myspec.json.bak" "$REPO/.myspec.json"

# --- a settings reader that fails is not silent ---------------------------------
# A partial install (the schema missing) used to leave gate B with no list and
# no word. The guard denies the first main-checkout command of a worktree-mode
# session once, naming the reader's error, then fails open.
BROKEN=$(dirname "$REPO")/broken-install
mkdir -p "$BROKEN/hooks"
cp "$HOOK" "$BROKEN/hooks/"
cp -R "$CLAUDE_PLUGIN_ROOT/lib" "$BROKEN/lib"
rm -f "$BROKEN/lib/myspec-config.schema.json"
mark broken-sess worktree 60 "$WT"
out=$(printf '{"tool_input":{"command":"npm run build"},"cwd":%s,"session_id":"broken-sess"}' "$(printf '%s' "$REPO" | jq -Rs .)" \
  | CLAUDE_PLUGIN_ROOT="$BROKEN" "$BROKEN/hooks/guard-worktree-context.sh" 2>"$BROKEN/err")
if grep -q '"deny"' <<< "$out" && grep -q 'run /myspec:update' <<< "$out" \
    && grep -q 'schema not found' <<< "$out"; then
  PASS=$((PASS + 1))
else
  FAIL=$((FAIL + 1)); printf 'FAIL  a failed settings reader denies once, naming its error (stdout: %s)\n' "$out" >&2
fi
if grep -q 'schema not found' "$BROKEN/err"; then
  PASS=$((PASS + 1))
else
  FAIL=$((FAIL + 1)); printf 'FAIL  the reader error goes to stderr (stderr: %s)\n' "$(cat "$BROKEN/err")" >&2
fi
out=$(printf '{"tool_input":{"command":"npm run build"},"cwd":%s,"session_id":"broken-sess"}' "$(printf '%s' "$REPO" | jq -Rs .)" \
  | CLAUDE_PLUGIN_ROOT="$BROKEN" "$BROKEN/hooks/guard-worktree-context.sh" 2>/dev/null)
if [ -z "$out" ]; then
  PASS=$((PASS + 1))
else
  FAIL=$((FAIL + 1)); printf 'FAIL  the deny is once per session (stdout: %s)\n' "$out" >&2
fi

# --- the branch-guard reason never advertises its bypass ----------------------
if grep -q "MYSPEC_ALLOW_BRANCH_OPS" <<<"$(run_hook "$REPO" none-sess 'git checkout develop')"; then
  FAIL=$((FAIL + 1))
  echo "FAIL  gate A block reason advertises MYSPEC_ALLOW_BRANCH_OPS" >&2
else
  PASS=$((PASS + 1))
fi
fi  # part 2

if part 3; then
# --- gate C (#348): a Bash write is judged as a Write of the same file ---------
# The main checkout is on main, the default branch here (no origin/HEAD).
rm -f "$STATE/"*.tsv
mkdir -p "$REPO/.ai/ideas" "$REPO/src"
printf 'a\n' > "$REPO/.ai/ideas/PRIORITY-LISTING.md"
check block "no decision, redirect into source"        'echo x > src/a.js'
check block "no decision, heredoc into source"         $'cat > src/b.js <<EOF\nx\nEOF'
check block "on main, redirect into the aiDir"         'echo x >> .ai/ideas/new.md'
check block "on main, sed -i on the listing"           "sed -i.bak 's/a/b/' .ai/ideas/PRIORITY-LISTING.md"
check block "on main, tee into the aiDir"              'echo x | tee .ai/ideas/t.md'
check block "on main, cp into the aiDir"               'cp /etc/hosts .ai/ideas/hosts.md'
check allow "redirect to /dev/null"                    'ls > /dev/null 2>&1'
check allow "redirect outside the repo"                "echo x > $(dirname "$REPO")/scratch.txt"
check allow "session state stays pinned"               'echo x > .claude/state/sessions/note.md'
check allow "no decision, companion screen (#360)"   'mkdir -p .myspec/brainstorm/s/content && echo x > .myspec/brainstorm/s/content/x.html'
check block "no decision, .. out of the screen dir"   'echo x > .myspec/brainstorm/../../src/a.js'
check allow "read-only command"                        'cat .ai/ideas/PRIORITY-LISTING.md'
check block "bash -c payload"                          "bash -c 'echo x > src/a.js'"
check block "eval payload"                             "eval 'echo x > src/a.js'"
check block "bash -c after a cd"                       "cd src && bash -c 'echo x > a.js'"
check block "clobber redirect"                         'echo x >| src/a.js'
printf 'a\n' > "$REPO/src/old.js"
check block "rm"                                       'rm -f src/old.js'
check block "touch"                                    'touch src/new.js'
check block "ln -sf over a file"                       'ln -sf old.js src/old.js'
check block "truncate"                                 'truncate -s 0 src/old.js'
check block "dd of="                                   'dd if=/dev/null of=src/old.js'
check allow "a pipe is not a clobber"                  'ls | wc -l'
check allow "rm outside the repo"                      "rm -f $(dirname "$REPO")/scratch.txt"
check block "escape hatch never skips the question"    'MYSPEC_ALLOW_MAIN_CHECKOUT=1 echo x > src/a.js'
OUT=$(run_hook "$REPO" none-sess 'echo x > .ai/ideas/new.md' | jq -r '.hookSpecificOutput.permissionDecisionReason')
if grep -qF 'Bash write to' <<< "$OUT" && grep -qF 'edits files on branch main' <<< "$OUT"; then
  PASS=$((PASS + 1))
else
  FAIL=$((FAIL + 1)); echo "FAIL  gate C names the Bash write and carries the ask: $OUT" >&2
fi
mark c-dev develop 60
check_in "$REPO" allow "develop recorded, redirect into source" c-dev 'echo x > src/a.js'
check_in "$REPO" allow "develop recorded, aiDir doc"            c-dev 'echo x > .ai/ideas/new.md'
mark c-wt worktree 60
check_in "$REPO" block "worktree mode, redirect into main checkout" c-wt 'echo x > .ai/ideas/new.md'
check_in "$REPO" allow "worktree mode, companion screen (#360)"  c-wt 'echo x > .myspec/brainstorm/s/content/x.html'
check_in "$REPO" allow "worktree mode, cd into the worktree first"  c-wt "cd $WT && echo x > src.js"
check_in "$WT"   allow "worktree mode, cwd in the worktree"         c-wt 'echo x > src.js'
check_in "$REPO" allow "worktree mode, escape hatch"                c-wt 'MYSPEC_ALLOW_MAIN_CHECKOUT=1 echo x > .ai/ideas/new.md'
check_in "$REPO" block "worktree mode, bash -c into main checkout"  c-wt "bash -c 'echo x > .ai/ideas/new.md'"
# #563: a gitignored file never reaches a branch; the worktree cannot replace it.
printf '.env\n' > "$REPO/.git/info/exclude"
printf 'SKIP_INSTALL=1\n' > "$REPO/.env"; printf 'a\n' > "$REPO/src563.js"
check_in "$REPO" allow "#563 worktree mode, sed -i on the gitignored .env" c-wt "sed -i '' 's/^SKIP_INSTALL=1$/SKIP_INSTALL=0/' .env"
check_in "$REPO" block "#563 worktree mode, the same sed on source"       c-wt "sed -i '' 's/a/b/' src563.js"
: > "$REPO/.git/info/exclude"; rm -f "$REPO/.env" "$REPO/src563.js"
# #623: a cd into a variable the command assigns earlier moves where relative
# writes land, as #445 does for gates A and B; an unreadable cd names nothing.
S623="$(dirname "$REPO")/scratch623"
mkdir -p "$S623/sheets" "$S623/tools"
check_in "$REPO" allow "#623 cd \$P && write"            c-wt "P=$S623/proto; mkdir -p \$P; cd \$P && echo x > t.py"
check_in "$REPO" allow "#623 ; separators"               c-wt "D=$S623/sheets; mkdir -p \$D; cd \$D; printf x > b.graphql"
check_in "$REPO" allow "#623 \$S/sub suffix"             c-wt "S=$S623; cd \$S/sheets && sed -n 39p x.jsonl > mx.jsonl"
check_in "$REPO" allow "#623 split, then mv a chunk"     c-wt "S=$S623; cd \$S/sheets && split -l 12 a.jsonl c- && mv c-aa first.jsonl"
check_in "$WT"   allow "#623 .. after a cd by variable"  c-wt "T=$S623/tools; cd \$T && python3 x.py > ../sheets/c.txt"
check_in "$REPO" allow "#623 mkdir \$S/vec && cd \$S"     c-wt "S=$S623/rmrg; mkdir -p \$S/vec && cd \$S && node -e 1 > vec/list.txt"
check_in "$REPO" allow "#623 subshell group redirect"    c-wt "SH=$S623; cd \$SH; (grep -v x a.tsv; echo) > a-chk.tsv"
check_in "$REPO" block "#623 the variable names the main checkout" c-wt "P=$REPO/src; cd \$P && echo x > m.js"
check_in "$REPO" block "#623 an absolute write after an unreadable cd" c-wt "cd \$UNSET && echo x > $REPO/src/m.js"
# An unreadable cd: judged from where the command stood, and the block says so.
# shellcheck disable=SC2016 # literal text, not an expansion
check_in "$REPO" block "#623 an unreadable cd, from the main checkout" c-wt 'cd "$(git rev-parse --show-toplevel)" && echo x > u.js'
# shellcheck disable=SC2016 # literal text, not an expansion
check_in "$WT"   allow "#623 an unreadable cd, from the worktree" c-wt 'cd "$(git rev-parse --show-toplevel)" && echo x > u.js'
# shellcheck disable=SC2016 # literal text, not an expansion
check_in "$REPO" block "#623 no decision, an unreadable cd still asks" none-sess 'cd "$PWD" && echo x > src/u.js'
# shellcheck disable=SC2016 # literal text, not an expansion
OUT=$(run_hook "$REPO" c-wt 'cd $UNSET && echo x > u.js' | jq -r '.hookSpecificOutput.permissionDecisionReason // empty')
if grep -qF 'follows a cd the guard could not resolve' <<< "$OUT"; then
  PASS=$((PASS + 1))
else
  FAIL=$((FAIL + 1)); echo "FAIL  #623 the block names the unresolved cd: $OUT" >&2
fi
# #572: a subagent's cd does not carry over to its next Bash call, so its
# relative path lands in the main checkout. The block says so first.
hint_572() {  # hint_572 <want yes|no> <desc> <session-id> <agent-id> <command>
  local out cmd_js cwd_js sid_js agent_js
  json_enc cmd_js "$5"; json_enc cwd_js "$REPO"; json_enc sid_js "$3"; json_enc agent_js "$4"
  out=$(printf '{"tool_input":{"command":%s},"cwd":%s,"session_id":%s,"agent_id":%s}' \
    "$cmd_js" "$cwd_js" "$sid_js" "$agent_js" | "$HOOK" \
    | jq -r '.hookSpecificOutput.permissionDecisionReason // empty')
  if [ -z "$out" ]; then
    FAIL=$((FAIL + 1)); echo "FAIL  #572 $2: not blocked" >&2
  elif grep -qF "does not carry over to its next Bash call" <<< "$out"; then
    if [ "$1" = yes ]; then PASS=$((PASS + 1)); else FAIL=$((FAIL + 1)); echo "FAIL  #572 $2: hint shown" >&2; fi
  elif [ "$1" = no ]; then PASS=$((PASS + 1))
  else FAIL=$((FAIL + 1)); echo "FAIL  #572 $2: no hint: $out" >&2; fi
}
hint_572 yes "subagent, relative ln target"       none-sess ag1 "ln -s $REPO/src/old.js .env"
hint_572 yes "subagent, relative redirect"        none-sess ag1 'echo x > src/a.js'
hint_572 yes "subagent, ln with no link name"     none-sess ag1 "ln -s $(dirname "$REPO")/x.js"
hint_572 yes "subagent, relative glob"            none-sess ag1 'rm src/*.js'
hint_572 yes "subagent, worktree mode, relative"  c-wt      ag1 'echo x > .ai/ideas/new.md'
hint_572 no  "subagent, absolute path"            none-sess ag1 "echo x > $REPO/src/a.js"
hint_572 no  "main session, relative path"        none-sess ''  'echo x > src/a.js'
hint_572 no  "subagent, relative after a cd"      none-sess ag1 "cd $REPO/src && echo x > a.js"
hint_572 no  "subagent, bash -c after a cd"       none-sess ag1 "cd $REPO/src && bash -c 'echo x > a.js'"
rm -f "$REPO/.env"
# A feature branch: the doc paths are exempt again, source still asks.
git -C "$REPO" symbolic-ref HEAD refs/heads/feat/c
check allow "feature branch, aiDir doc"                'echo x > .ai/ideas/new.md'
check block "feature branch, source"                   'echo x > src/a.js'
git -C "$REPO" symbolic-ref HEAD refs/heads/main
rm -f "$STATE/"*.tsv

# --- a cd into a directory the command creates first (#383) -------------------
# The hook reads the command before it runs: none of these directories exist.
check allow "mkdir -p <outside> && cd <it>, then a branch op" \
  "mkdir -p $NEW/r && cd $NEW/r && git init -q && git checkout -q -b main"
check allow "relative mkdir -p d && cd d outside the repo" \
  'mkdir -p ../r2-383 && cd ../r2-383 && git checkout -q -b main'
check block "mkdir -p d && cd d inside main stays in main" \
  'mkdir -p sub && cd sub && git checkout develop'
check_in "$WT" block "cd .. out of a created directory lands in main" none-sess \
  "mkdir -p $NEW/a/b && cd $NEW/a/b && cd ../../../checkout && git checkout develop"
check block "a cd into a directory nothing creates leaves the cwd" \
  "cd $NEW/never; git checkout develop"
check block "a variable cd target is not guessed" \
  "mkdir -p $NEW/v && cd \$V && git checkout develop"
check block "a missing directory only named earlier is not created" \
  "ls $NEW/out; cd $NEW/out; git checkout develop"
check allow "a quoted created directory is followed" \
  "mkdir -p '$(dirname "$REPO")/my r383' && cd '$(dirname "$REPO")/my r383' && git checkout -q -b main"
check allow "a worktree created inside the repo is linked" \
  'git worktree add .claude/worktrees/w3 -b w3 && cd .claude/worktrees/w3 && git checkout -b w3b'
check block "a plain directory created inside the repo is still main" \
  'mkdir -p .claude/worktrees/w4 && cd .claude/worktrees/w4 && git checkout -b w4b'
HOME="$(dirname "$REPO")" check allow "a ~/ cd into a created directory" \
  'mkdir -p ~/h383 && cd ~/h383 && git checkout -q -b main'
# The cd enters s1 whether or not the mkdir ran: if it fails, && stops git.
check allow "a creation a ; separates from the cd is still entered (#570)" \
  "mkdir -p $NEW/s1; cd $NEW/s1 && git checkout develop"
check block "a ; after a cd into a created directory drops it" \
  "mkdir -p $NEW/s2 && cd $NEW/s2; git checkout develop"
mark c-wt2 worktree 60
check_in "$REPO" allow "worktree mode, git worktree add d && cd d, then a write" c-wt2 \
  "git worktree add $NEW/wt2 --detach && cd $NEW/wt2 && echo x > src.js"
check_in "$REPO" block "worktree mode, cd .. from a created directory into main" c-wt2 \
  "mkdir -p $NEW/c/d && cd $NEW/c/d && cd ../../../checkout && echo x > src.js"
# #570: after `&&`, a cd into a directory nothing creates either fails and
# stops the chain, or enters that directory: the write never lands in main.
check_in "$REPO" allow "#570 worktree mode, cd <missing outside> && write" c-wt2 \
  "cd $NEW/never && touch foo.ts"
check_in "$REPO" block "#570 worktree mode, cd <missing inside main> && write" c-wt2 \
  "cd $REPO/never && touch foo.ts"
check_in "$REPO" block "#570 worktree mode, cd <missing>; write lands in main" c-wt2 \
  "cd $NEW/never; touch foo.ts"
# #999: a chain that ends after the cd surely succeeded leaves it standing: a
# later pipeline of the chain, and a subshell entered after the cd.
N999="git worktree add $NEW/w999 --detach && cd $NEW/w999"
while IFS='~' read -r want desc cmd; do
  [ -n "$want" ] || continue
  # Not ${cmd//NEW/…}: bash 5.2 reads the & in the replacement as the match.
  case "$cmd" in *NEW*) cmd="${cmd%%NEW*}$N999${cmd#*NEW}" ;; esac
  check_in "$REPO" "$want" "#999 $desc" c-wt2 "$(printf '%b' "${cmd//MAIN/$REPO}")"
done <<'T'
allow~a pipeline of the chain, then a write~NEW && ls | cat && touch foo.ts
allow~a |& pipeline~NEW && ls |& cat && touch foo.ts
allow~a pipeline with 2>&1, then a heavy command~NEW && pnpm install 2>&1 | tail -1 && pnpm install
allow~a ; in a subshell~NEW && (ls; touch foo.ts)
allow~a newline in a subshell~NEW && (ls\ntouch foo.ts)
allow~a || in a subshell~NEW && (ls || touch foo.ts)
allow~nested subshells~NEW && (ls; (pwd; touch foo.ts))
allow~a ; in a substitution~NEW && x=$(ls; touch foo.ts) && touch foo.ts
allow~a missing directory outside~cd /nonexistent/w999 && ls | cat && touch foo.ts
block~a ; after the pipeline~NEW && ls | cat; touch src/foo.js
block~a newline after the pipeline~NEW && ls | cat\ntouch src/foo.js
block~a || after the pipeline~NEW && ls | cat || touch src/foo.js
block~a & after the pipeline~NEW && ls | cat & touch src/foo.js
block~a ; after the subshell~NEW && (ls; pwd); touch src/foo.js
block~a ; in a brace group~NEW && { ls; touch src/foo.js; }
block~the cd in the pipeline~NEW | cat && touch src/foo.js
block~the cd in the pipeline, then a subshell~NEW | cat && (ls; touch src/foo.js)
block~a subshell not behind the cd~NEW; (ls; touch src/foo.js)
block~a ! before the cd~mkdir -p /nonexistent/w999 && ! cd /nonexistent/w999 && ls | cat && pnpm install
block~a ! before the cd, then a subshell~! cd /nonexistent/w999 && (ls; pnpm install)
block~a substitution in the words of the cd~NEW $(ls; pnpm install)
block~a cd - after the pipeline~NEW && ls | cat && cd - && touch src/foo.js
block~a cd - in the subshell~NEW && (ls; cd -; touch src/foo.js)
block~a popd after the pipeline~NEW && ls | cat && popd && touch src/foo.js
block~a cd in a later stage of the pipeline~NEW && ls | cd $X999 && touch src/foo.js
block~a variable cd in the subshell, heavy~NEW && (ls; cd $X999 && pnpm install)
block~a cd - after the pipeline, heavy~NEW && ls | cat && cd - && pnpm install
block~a popd after the pipeline, heavy~NEW && ls | cat && popd && pnpm install
block~a popd in the subshell, heavy~NEW && (ls; popd; pnpm install)
block~a cd back to main~NEW && ls | cat && cd MAIN && pnpm install
block~a ( in a comment~NEW && ls # x && (\ntouch src/foo.js
block~a ( in a comment behind the cd~NEW # && (\ntouch src/foo.js
block~a ( in a comment, heavy~NEW # && (\npnpm install
block~a ( in a later comment, heavy~NEW && ls # x && (\npnpm install
block~an escaped (~NEW && echo \\( ; touch src/foo.js
block~a case pattern~NEW && case x in (y) ls;; esac; touch src/foo.js
allow~two pipelines, heavy~NEW && ls | cat && ls | cat && pnpm install
allow~a cd before the creation~cd MAIN && NEW && ls | cat && pnpm install
allow~the whole chain in a subshell~(NEW && ls | cat && pnpm install)
block~a ; after the subshell, heavy~NEW && (ls; pwd); pnpm install
block~a ; after the subshell the cd is in~(NEW && ls | cat); pnpm install
block~a || in front of the cd~mkdir -p /nonexistent/w999 || cd /nonexistent/w999 && ls | cat && pnpm install
block~an open ( in a parameter~NEW && (ls ${x-(}); pnpm install
block~parens in two parameters~NEW && (ls ${x-(}); pnpm install; ls ${x-)}
block~parens in two comments~NEW && ls # x && (\npnpm install # )
block~a cd in a subshell, then a ; outside~NEW && (cd /nonexistent/w998 && ls); pnpm install
block~a nested substitution in the words of the cd~NEW $(true && (ls; pnpm install))
block~a group as a pipeline stage~{ NEW && (ls; pwd) } 2>&1 | tail -1 && pnpm install
block~an if as a pipeline stage~if true; then NEW && (ls) fi | cat && pnpm install
block~a ( in a parameter expansion~NEW && n=${x%%(*}; pnpm install
block~a ) in a comment~NEW && ( (cd MAIN; ls # step 1)\n pnpm install) )
block~a cd in the last stage~mkdir -p /nonexistent/w999 | cd /nonexistent/w999 && ls | cat && pnpm install
block~an escaped cd~NEW && (\\cd MAIN; pnpm install)
block~a cd continued on the next line~NEW && (c\\\nd MAIN; pnpm install)
block~a quoted cd~NEW && ("cd" MAIN; pnpm install)
block~a partly quoted cd~NEW && (c"d" MAIN; pnpm install)
block~an eval~NEW && (eval "cd MAIN"; pnpm install)
block~chdir~NEW && ls | cat && chdir MAIN && pnpm install
block~a loop~NEW && (for i in 1 2; do pnpm install; cd MAIN; done)
block~a function~NEW && f() (ls; pnpm install); cd MAIN; f
allow~an &> redirect and an assignment~NEW && A=1 ls &> /dev/null && x=$(ls) && ls | cat && pnpm install
block~an eval behind a glued substitution~NEW && (a=$(pwd)/x eval "cd MAIN"; pnpm install)
block~an eval behind a +=~NEW && (a+=x eval "cd MAIN"; pnpm install)
block~an eval behind &>~NEW && (&>/dev/null eval "cd MAIN"; pnpm install)
block~a cd with an expansion in its name~NEW && (cd$x MAIN; pnpm install)
block~a cd named by a substitution~NEW && ($(echo c)d MAIN; pnpm install)
block~a cd named by a whole substitution~NEW && ($(echo cd) MAIN; pnpm install)
block~a cd named by a parameter~NEW && (${x-cd} MAIN; pnpm install)
block~a cd in a child process~nohup cd /nonexistent/w999 && ls | cat && pnpm install
T
check allow "#570 cd <missing outside> && a branch op" \
  "cd $NEW/never && git checkout develop"
# #919: `|| exit` stops the script when the cd fails.
check_in "$REPO" allow "#919 mkdir && cd || exit 1, then a write" c-wt2 \
  "mkdir -p $NEW/e && cd $NEW/e || exit 1
echo x > src.js"
check allow "#919 no decision, the same" "mkdir -p $NEW/e && cd $NEW/e || exit 1
echo x > src.js"
# Gate A stays strict: git reaches the main checkout in more ways than a cd.
check block "#919 mkdir && cd || exit 1, then a branch op" "mkdir -p $NEW/e && cd $NEW/e || exit 1
git -C \"\$OLDPWD\" checkout develop"
check block "#919 a write back in the main checkout" "mkdir -p $NEW/e && cd $NEW/e || exit 1
cd \"\$OLDPWD\"
echo x > src.js"
check block "#919 mkdir && cd, a new line, then a branch op" "mkdir -p $NEW/e && cd $NEW/e
git checkout -q -b main"
check block "#919 cd || exit 1 inside main" "mkdir -p src/e && cd src/e || exit 1
echo x > src.js"
check block "#919 cd || true" "cd $NEW/e || true
echo x > src.js"
OUT=$(run_hook "$REPO" none-sess "mkdir -p $NEW/e && cd $NEW/e
echo x > src.js" | jq -r '.hookSpecificOutput.permissionDecisionReason // empty')
if grep -qF '|| exit 1' <<< "$OUT" && grep -qF 'Bash write to' <<< "$OUT"; then
  PASS=$((PASS + 1))
else
  FAIL=$((FAIL + 1)); echo "FAIL  #919 the block names || exit 1: $OUT" >&2
fi
check_in "$REPO" block "#570 worktree mode, ln -s <main> <missing> && cd it && write" c-wt2 \
  "ln -s $REPO $NEW/lnk && cd $NEW/lnk && touch foo.ts"
check block "#570 ln -s <main> <missing> && cd it && a branch op" \
  "ln -s $REPO $NEW/lnk && cd $NEW/lnk && git checkout develop"
check_in "$REPO" block "#570 worktree mode, ln before a ; then cd it && write" c-wt2 \
  "ln -s $REPO $NEW/lnk; cd $NEW/lnk && touch foo.ts"
check block "#570 mv a link into place, cd it && a branch op" \
  "mv $NEW/dangling $NEW/lnk4 && cd $NEW/lnk4 && git checkout develop"
mkdir -p "$NEW"; ln -s "$REPO/notyet" "$NEW/dang570"
check block "#570 cd through a dangling link whose target the chain creates" \
  "mkdir -p $REPO/notyet && cd $NEW/dang570 && git checkout develop"
check block "#570 git -C through a dangling link whose target the chain creates" \
  "mkdir -p $REPO/notyet && git -C $NEW/dang570 checkout develop"
check block "#570 git -C a missing directory no creation names" \
  "mkdir -p $NEW/zz && git -C $NEW/never checkout develop"
rm -f "$STATE/"*.tsv
fi  # part 3

if part 4; then
# --- a git -C into a directory the command creates first (#372) --------------
# The -C form of #383, with stricter links: none of these directories exist.
C372="$REPO/.claude/worktrees"
check block "#372 a plain branch op in main"            'git switch -q develop'
check allow "#372 git -C an existing worktree"          "git -C $WT merge --no-edit main"
check block "#372 git -C a worktree nothing creates"    "git -C $C372/missing merge --no-edit main"
check allow "#372 git -C <repo> worktree add, then git -C it" \
  "git -C $REPO worktree add -q $C372/n1 main && git -C $C372/n1 merge --no-edit main"
check allow "#372 relative worktree add, then git -C it" \
  'git worktree add -q .claude/worktrees/n2 -b n2 && git -C .claude/worktrees/n2 switch -q -c n2b'
check allow "#372 the add's relative path is read from its own -C" \
  'git -C .claude worktree add worktrees/n3 -b n3 && git -C .claude/worktrees/n3 checkout -b n3b'
check block "#372 ... and not from the cwd" \
  'git -C .claude worktree add worktrees/n9 -b n9 && git -C worktrees/n9 checkout -b n9b'
check allow "#372 two -C words compose"                 \
  'git worktree add .claude/worktrees/n4 -b n4 && git -C .claude -C worktrees/n4 switch -c n4b'
check allow "#372 cd into the created worktree still works" \
  'git worktree add -q .claude/worktrees/n5 -b n5 && cd .claude/worktrees/n5 && git merge --no-edit main'
check allow "#372 a read-only segment between"          \
  'git worktree add .claude/worktrees/n6 -b n6 && git status && git -C .claude/worktrees/n6 switch -c n6b'
check allow "#372 two uses of the created worktree"     \
  'git worktree add .claude/worktrees/n7 -b n7 && git -C .claude/worktrees/n7 merge main && git -C .claude/worktrees/n7 switch -c n7b'
check allow "#372 mkdir outside the repo, then git -C it" \
  "mkdir -p $NEW/g1 && git -C $NEW/g1 init -q && git -C $NEW/g1 checkout -q -b main"
check block "#372 a plain directory created inside main is main" \
  'mkdir -p sub372 && git -C sub372 checkout develop'
check block "#372 --git-dir of main after git -C a created worktree" \
  "git worktree add .claude/worktrees/n8 -b n8 && git -C .claude/worktrees/n8 --git-dir=$REPO/.git switch develop"
check block "#372 a variable -C path is not guessed"    \
  "git worktree add .claude/worktrees/v1 -b v1 && git -C \$W switch -c v1b"
check block "#372 a variable assigned on an earlier line" \
  "W=$C372/v2
git worktree add \$W -b v2 && git -C \$W switch -c v2b"
check block "#372 a creation a ; separates"             \
  'git worktree add .claude/worktrees/s1 -b s1; git -C .claude/worktrees/s1 switch -c s1b'
check block "#372 a creation after ||"                  \
  'false || git worktree add .claude/worktrees/o1 -b o1 && git -C .claude/worktrees/o1 switch -c o1b'
check block "#372 a creation after |"                   \
  'true | git worktree add .claude/worktrees/p1 -b p1 && git -C .claude/worktrees/p1 switch -c p1b'
check block "#372 a negated creation"                   \
  '! git worktree add .claude/worktrees/x1 -b x1 && git -C .claude/worktrees/x1 switch -c x1b'
check block "#372 a removal and a mkdir between"        \
  'git worktree add .claude/worktrees/r1 -b r1 && git worktree remove --force .claude/worktrees/r1 && mkdir -p .claude/worktrees/r1 && git -C .claude/worktrees/r1 switch -c r1b'
check block "#372 a git worktree command in the created worktree" \
  'git worktree add .claude/worktrees/r2 -b r2 && git -C .claude/worktrees/r2 worktree remove --force . && mkdir -p .claude/worktrees/r2 && git -C .claude/worktrees/r2 switch -c r2b'
check block "#372 an rm between"                        \
  'git worktree add .claude/worktrees/r3 -b r3 && rm -rf .claude/worktrees/r3 && mkdir .claude/worktrees/r3 && git -C .claude/worktrees/r3 switch -c r3b'
check block "#372 a script between"                     \
  'git worktree add .claude/worktrees/r4 -b r4 && bash ./setup.sh && git -C .claude/worktrees/r4 switch -c r4b'
# Review of #402.
check allow "#372 a redirect's & does not end the creation" \
  'git worktree add .claude/worktrees/g1 -b g1 2>&1 && git -C .claude/worktrees/g1 switch -c g1b'
check allow "#372 a read-only git -C . keeps what a cd entered" \
  'git worktree add .claude/worktrees/g2 -b g2 && cd .claude/worktrees/g2 && git -C . status && sleep 0 && git switch -c g2b'
check block "#372 only the last -C decides the segment's directory" \
  'git worktree add .claude/worktrees/g3 -b g3 && git -C .claude/worktrees/g3 -C ../../.. clean -ffdx && mkdir -p .claude/worktrees/g3 && git -C .claude/worktrees/g3 switch -c g3b'
# develop: gate C lets the write through, so gate A alone decides.
mark f4-dev develop 60
check_in "$REPO" block "#372 a builtin with an output redirect is not read-only" f4-dev \
  "git worktree add .claude/worktrees/g4 -b g4 && echo gitdir: $REPO/.git > .claude/worktrees/g4/.git && git -C .claude/worktrees/g4 switch -c g4b"
for r in '&>' '>&' '&>>' '2>&1 >' '>&'; do
  check_in "$REPO" block "#372 a write through $r is not read-only" f4-dev \
    "git worktree add .claude/worktrees/g6 -b g6 && echo gitdir: $REPO/.git $r.claude/worktrees/g6/.git && git -C .claude/worktrees/g6 switch -c g6b"
done
rm -f "$STATE/"*.tsv
check allow "#372 &>/dev/null stays read-only" \
  'git worktree add .claude/worktrees/g7 -b g7 && git status &>/dev/null && git -C .claude/worktrees/g7 switch -c g7b'
check allow "#372 a redirect to /dev/null stays read-only" \
  'git worktree add .claude/worktrees/g5 -b g5 && git status >/dev/null 2>&1 && git -C .claude/worktrees/g5 switch -c g5b'
HOME="$(dirname "$REPO")" check block "#372 an empty -C leaves the directory unchanged" \
  'git -C "" switch develop'

# --- a capital Q in a removed worktree's path (#403) -------------------------
# Q is the plain scan's quoted-span placeholder, and also a letter a path can
# hold: a mktemp name with one made the #384 cases flake.
WTQ="$REPO/.claude/worktrees/wt-Q"
git -C "$REPO" worktree add -q "$WTQ" -b wt-q
check allow "#403 a Q in the removed path"            "git worktree remove $WTQ && git branch -D wt-q"
check allow "#403 a Q in a relative removed path"     'git worktree remove .claude/worktrees/wt-Q && git branch -D wt-q'
check block "#403 a quoted removed path still counts as quoted" \
  "git worktree remove \"$WTQ\" && git branch -D wt-q"
check block "#403 a partly quoted removed path"       \
  "git worktree remove $REPO/.claude/worktrees/\"wt-Q\" && git branch -D wt-q"
git -C "$REPO" worktree remove --force "$WTQ"
# --- a removed worktree path is not the worktree any more (#404) ------------
# The hook reads the disk before the command runs: $WT is still a worktree.
check block "#404 cd into a removed and re-made worktree" \
  "cd $WT && cd $REPO && git worktree remove --force $WT && mkdir -p $WT && cd $WT && git switch -c zz"
check block "#404 git -C a removed and re-made worktree" \
  "git worktree remove --force $WT && mkdir -p $WT && git -C $WT switch -c zz"
check block "#404 a ; does not undo the removal" \
  "git worktree remove --force $WT; mkdir -p $WT; cd $WT && git switch -c zz"
check block "#404 rm -rf counts as a removal" \
  "rm -rf $WT && mkdir -p $WT && cd $WT && git switch -c zz"
check block "#404 a moved-away worktree" \
  "git worktree move $WT $REPO/elsewhere && mkdir -p $WT && cd $WT && git switch -c zz"
check block "#404 a created worktree removed and re-made" \
  'git worktree add .claude/worktrees/q1 -b q1 && cd .claude/worktrees/q1 && cd ../../.. && git worktree remove --force .claude/worktrees/q1 && mkdir -p .claude/worktrees/q1 && cd .claude/worktrees/q1 && git switch -c q1b'
check allow "#404 an existing worktree is still one"  "cd $WT && git switch -c ok1"
check allow "#404 removing a directory inside it"     "rm -rf $WT/build && cd $WT && git switch -c ok2"
check allow "#404 removed and added again"            \
  "git worktree remove --force $WT && git worktree add $WT wt-a && cd $WT && git switch -c ok3"
check allow "#404 a variable removal is not followed" \
  "rm -rf \$X && cd $WT && git switch -c ok4"
check block "#404 a failed rm of the main checkout does not free it" \
  "rm $REPO; git switch develop"
# Review of #405: a nested main checkout, and a symlink to it.
git init -q "$WT/inner"
ln -s "$WT/inner" "$WT/lnk"
check block "#404 a failed rm of a nested main checkout does not free it" \
  "rm $WT/inner; cd $WT/inner && git switch -c zz1"
check block "#404 a failed rmdir, then git -C the nested checkout" \
  "rmdir $WT/inner; git -C $WT/inner switch -c zz2"
check block "#404 removing a symlink does not remove its target" \
  "rm -f $WT/lnk && cd $WT/inner && git switch -c zz3"
check block "#404 a symlink with a trailing slash" \
  "rm -rf $WT/lnk/ && cd $WT/inner && git switch -c zz4"
rm -rf "$WT/inner" "$WT/lnk"
check allow "#404 a worktree added beneath a removed directory" \
  "rm -rf $REPO/.claude/worktrees && git worktree add $WT -b ok5 && cd $WT && git switch -c ok6"

# --- a GIT_DIR= prefix names the repository, like --git-dir (#407) ----------
check block "#407 --git-dir of main with git -C a worktree" \
  "git --git-dir=$REPO/.git -C $WT switch -c zz"
check block "#407 GIT_DIR= of main with git -C a worktree" \
  "GIT_DIR=$REPO/.git git -C $WT switch develop"
check block "#407 GIT_DIR= of main after cd into a worktree" \
  "cd $WT && GIT_DIR=$REPO/.git git switch -c zz"
check block "#407 env GIT_DIR= of main"                  \
  "env GIT_DIR=$REPO/.git git -C $WT switch -c zz"
check block "#407 env with flags and other assignments"  \
  "env -u FOO A=1 GIT_DIR=$REPO/.git B=2 git -C $WT switch -c zz"
check block "#407 a quoted GIT_DIR= value"               \
  "GIT_DIR=\"$REPO/.git\" git -C $WT switch -c zz"
check block "#407 a variable GIT_DIR= is not guessed"    \
  "GIT_DIR=\$X git -C $WT switch -c zz"
check block "#407 a substituted GIT_DIR= is not guessed" \
  "GIT_DIR=\$(git -C $REPO rev-parse --absolute-git-dir) git -C $WT switch -c zz"
check block "#407 a substitution inside the GIT_DIR= word" \
  "GIT_DIR=\$(pwd)/.git git -C $WT switch -c zz"
check block "#407 a nested substitution inside it"       \
  "GIT_DIR=\$(dirname \$(pwd))/.git git -C $WT switch -c zz"
check block "#407 a backtick substitution inside it"     \
  "GIT_DIR=\`pwd\`/.git git -C $WT switch -c zz"
check block "#407 a variable --git-dir is not guessed"   \
  "git --git-dir=\$X -C $WT switch -c zz"
check block "#407 a substituted --git-dir= word"         \
  "git --git-dir=\$(pwd)/.git -C $WT switch -c zz"
check block "#407 a substituted --git-dir value word"    \
  "git -C $WT --git-dir \`pwd\`/.git switch -c zz"
check block "#407 an exported GIT_DIR="                  \
  "export GIT_DIR=$REPO/.git; cd $WT && git switch -c zz"
check block "#407 GIT_DIR= then a bare export"           \
  "GIT_DIR=$REPO/.git; export GIT_DIR; cd $WT && git switch -c zz"
check block "#407 GIT_DIR= in front of bash -c"          \
  "GIT_DIR=$REPO/.git bash -c 'cd $WT && git switch -c zz'"
check block "#407 GIT_DIR= in front of eval"             \
  "GIT_DIR=$REPO/.git eval 'cd $WT && git switch -c zz'"
check_in "$WT" block "#407 a variable GIT_DIR= from a worktree cwd" none-sess \
  "GIT_DIR=\$X git switch -c zz"
check allow "#407 GIT_DIR= of the worktree itself"       \
  "GIT_DIR=$WT/.git git -C $WT switch -c ok"
check allow "#407 GIT_DIR= of main on a read-only git"   \
  "GIT_DIR=$REPO/.git git -C $WT status"
check allow "#407 GIT_DIR= outside a git command"        \
  "GIT_DIR=\$X make build && cd $WT && git switch -c ok"
check allow "#407 a GIT_DIR= prefix ends with its command" \
  "GIT_DIR=$REPO/.git git log -1 && cd $WT && git switch -c ok"
check allow "#407 a bash -c prefix does not outlive it"  \
  "GIT_DIR=$REPO/.git bash -c 'true' && cd $WT && git switch -c ok"
check allow "#407 a substitution elsewhere is not a git dir" \
  "X=\$(pwd) && cd $WT && git switch -c ok"

# --- removing a worktree's .git leaves a plain directory (#408) --------------
check block "#408 rm -rf the worktree's .git"            \
  "rm -rf $WT/.git && cd $WT && git switch -c zz"
check block "#408 with a trailing slash"                 \
  "rm -rf $WT/.git/ && cd $WT && git switch -c zz"
check block "#408 rm -f, then ; and git -C"              \
  "rm -f $WT/.git; git -C $WT switch -c zz"
check block "#408 the .git moved away"                   \
  "mv $WT/.git $WT/.git.bak && cd $WT && git switch -c zz"
check block "#408 a path through .."                     \
  "rm -rf $WT/sub/../.git && cd $WT && git switch -c zz"
check_in "$WT" block "#408 a relative .git from the worktree" none-sess \
  "rm -rf .git && git switch -c zz"
# develop: gate C lets the rm through, so gate A alone decides.
mark q8-dev develop 60
check_in "$REPO" block "#408 a created worktree's .git" q8-dev \
  'git worktree add .claude/worktrees/q8 -b q8 && rm .claude/worktrees/q8/.git && cd .claude/worktrees/q8 && git switch -c q8b'
check_in "$REPO" allow "#408 ... but not another file in it" q8-dev \
  'git worktree add .claude/worktrees/q9 -b q9 && rm .claude/worktrees/q9/x && cd .claude/worktrees/q9 && git switch -c q9b'
rm -f "$STATE/"*.tsv
check allow "#408 a sibling name is not .git"            \
  "rm -rf $WT/.github && cd $WT && git switch -c ok"
check allow "#408 a variable removal is not followed"    \
  "rm -rf \$X/.git && cd $WT && git switch -c ok"
check allow "#408 the worktree added again"              \
  "rm -rf $WT/.git && git worktree add --force $WT wt-a && cd $WT && git switch -c ok"
# Review of #409.
check block "#407 a linked git dir with git run in the main checkout" \
  "GIT_DIR=$REPO/.git/worktrees/wt-a git -C $REPO switch -c rv1"
check block "#407 ... spelled --git-dir"                  \
  "git --git-dir=$REPO/.git/worktrees/wt-a -C $REPO switch -c rv2"
check allow "#407 a linked git dir run in its worktree"  \
  "GIT_DIR=$REPO/.git/worktrees/wt-a git -C $WT switch -c rv3"
check block "#407 declare -x exports"                    \
  "declare -x GIT_DIR=$REPO/.git; cd $WT && git switch -c rv4"
check block "#407 typeset -gx exports"                   \
  "typeset -gx GIT_DIR=$REPO/.git; cd $WT && git switch -c rv5"
check block "#407 set -a exports a bare assignment"      \
  "set -a; GIT_DIR=$REPO/.git; cd $WT && git switch -c rv6"
check block "#407 set -o allexport"                      \
  "set -o allexport; GIT_DIR=$REPO/.git; cd $WT && git switch -c rv7"
check allow "#407 a declare without -x does not export"  \
  "declare GIT_DIR=$REPO/.git; cd $WT && git switch -c rv8"
check allow "#407 set -e is not allexport"               \
  "set -e; GIT_DIR=$REPO/.git; cd $WT && git switch -c rv9"
check block "#408 unlink counts as a removal"            \
  "unlink $WT/.git && cd $WT && git switch -c rv10"

# --- #445: a path held in a variable assigned earlier in the command ---------
# A plain NAME=value statement before the use is substituted into -C,
# --git-dir, GIT_DIR= and cd targets; anything else stays unresolvable.
check allow "#445 git -C \$W, W assigned before"         \
  "W1=$WT; git -C \$W1 pull -q --ff-only"
check allow "#445 cd \$R/<rel>, R assigned before"       \
  "R=$REPO; cd \$R/.claude/worktrees/wt-a && git pull -q --ff-only"
check allow "#445 built from a tracked variable, quoted" \
  "R=$REPO; W=\$R/.claude/worktrees/wt-a; git -C \"\$W\" pull"
check allow "#445 \${W} braces"                          \
  "W=$WT; cd \${W} && git switch -c v1"
check allow "#445 linked by &&"                          \
  "W=$WT && cd \$W && git switch -c v2"
check allow "#445 export W="                             \
  "export W=$WT; git -C \$W pull"
check allow "#445 GIT_DIR= from a variable"              \
  "G=$REPO/.git/worktrees/wt-a; GIT_DIR=\$G git -C $WT switch -c v3"
check allow "#445 --git-dir from a variable"             \
  "G=$REPO/.git/worktrees/wt-a; git --git-dir=\$G -C $WT switch -c v4"
check block "#445 the variable names the main checkout"  \
  "W=$REPO; git -C \$W pull"
check block "#445 cd into the main checkout by variable" \
  "R=$REPO; cd \$R && git pull"
check block "#445 a prefix assignment does not reach its own words" \
  "W=$WT git -C \$W pull"
check block "#445 assigned twice"                        \
  "W=$WT; W=$REPO; git -C \$W pull"
check block "#445 also set by for"                       \
  "W=$WT; for W in $REPO; do git -C \$W pull; done"
check block "#445 a substituted value"                   \
  "W=\$(pwd); git -C \$W pull"
check block "#445 single-quoted, not expanded"           \
  "W=$WT; cd '\$W'; git pull"
check block "#445 never assigned"                        \
  "git -C \$NOPE pull"
# An assignment the shell may not run, or runs in another shell, is not
# recorded: with W empty, git -C "" and cd "" stay in the main checkout.
check block "#445 assigned in a subshell"                \
  "(W=$WT); git -C \"\$W\" switch -c v9"
check block "#445 assigned after a failing &&"           \
  "false && W=$WT; git -C \"\$W\" switch -c v9"
check block "#445 assigned after ||"                     \
  "true || W=$WT; git -C \"\$W\" switch -c v9"
check block "#445 assigned in an if body"                \
  "if false; then W=$WT; fi; git -C \"\$W\" switch -c v9"
check block "#445 assigned in a pipeline"                \
  "echo | W=$WT; cd \"\$W\"; git switch -c v9"
check block "#445 assigned in a background job"          \
  "W=$WT & git -C \"\$W\" switch -c v9"
check block "#445 assigned in a function body"           \
  "f() { W=$WT; }; cd \"\$W\" && git switch -c v9"
check block "#445 assigned in a bash -c payload"         \
  "bash -c \"W=$WT\"; git -C \"\$W\" switch -c v9"
check block "#445 assigned in a case body"               \
  "case a in b) W=$WT;; esac; git -C \"\$W\" switch -c v9"
check block "#445 an empty value"                        \
  "W=; git -C \"\$W\" switch -c v9"
check block "#445 an empty value, cd"                    \
  "W=; cd \"\$W\" && git switch -c v9"
check block "#445 appended with +="                      \
  "W=$WT; W+=/../../..; git -C \"\$W\" switch -c v9"
check block "#445 appended with export +="               \
  "W=$WT; export W+=/../../..; git -C \"\$W\" switch -c v9"
check block "#445 array element 0 is the variable"       \
  "W=$WT; W[0]=$REPO; git -C \"\$W\" switch -c v9"
check block "#445 read into a quoted name"               \
  "W=$WT; read -r \"W\" <<< $REPO; git -C \"\$W\" switch -c v9"
check block "#445 a sourced file may set it"             \
  "W=$WT; . ./env.sh; git -C \"\$W\" switch -c v9"
check block "#445 declare with an option"                \
  "declare -n W=$WT; git -C \"\$W\" switch -c v9"
check block "#445 a quote in a heredoc, then '\$W'"      \
  "W=$WT"$'\n'"cat <<EOF"$'\n'"don't"$'\n'"EOF"$'\n'"cd '\$W'; git switch -c v9"
check allow "#445 && behind another assignment"          \
  "A=1 && W=$WT && git -C \"\$W\" switch -c v5"
check allow "#445 a quoted \$ elsewhere in the command"  \
  "W=$WT; echo '\$HOME'; git -C \"\$W\" switch -c v6"
reason_has 'use a literal path' "#445 an unresolved -C says so" "$REPO" none-sess "git -C \$NOPE pull"
reason_has 'use a literal path' "#445 an unresolved cd says so" "$REPO" none-sess "cd \$NOPE && git pull"
fi  # part 4

if part 5; then
# --- #417: a develop session may update its branch from its own upstream -----
# A second checkout on a non-protected branch with an upstream.
R2=$(dirname "$REPO")/r2
ORIGIN2=$(dirname "$REPO")/r2-origin.git
git init -q --bare -b main "$ORIGIN2"
git init -q -b main "$R2"
git -C "$R2" config user.email t@t
git -C "$R2" config user.name t
git -C "$R2" commit -q --allow-empty -m init
git -C "$R2" remote add origin "$ORIGIN2"
git -C "$R2" push -q -u origin main
git -C "$R2" remote set-head origin main
git -C "$R2" push -q origin main:other
git -C "$R2" checkout -q -b feat
git -C "$R2" push -q -u origin feat
mkdir -p "$R2/.claude/state/sessions"
printf '{"aiDir":".ai","frameworkVersion":"2.0.0"}\n' > "$R2/.myspec.json"
mark2() {  # mark2 <session-id> <mode>: a fresh isolation event in R2
  printf 'isolation\t%d\tmode=%s\tpath=\tnote=\t.\n' \
    "$(date +%s)" "$2" >> "$R2/.claude/state/sessions/$1.tsv"
}
mark2 dev2 develop
mark2 wt2 worktree
check_in "$R2" allow "#417 develop: pull"                   dev2 'git pull'
# #778: MYSPEC_ISOLATION=develop counts as develop while nothing is recorded.
check_in "$R2" block "#778 no decision: pull"               none2 'git pull'
MYSPEC_ISOLATION=develop check_in "$R2" allow "#778 env develop, no decision: pull" none2 'git pull'
MYSPEC_ISOLATION=develop check_in "$R2" block "#778 recorded worktree wins over env" wt2 'git pull'
check_in "$R2" allow "#417 develop: pull --ff-only"         dev2 'git pull --ff-only'
check_in "$R2" allow "#417 develop: pull -q --ff-only"      dev2 'git pull -q --ff-only'
check_in "$R2" allow "#417 develop: pull <remote> <own>"    dev2 'git pull origin feat'
check_in "$R2" allow "#417 develop: merge origin/<HEAD>"    dev2 'git merge --no-edit origin/feat'
check_in "$R2" allow "#417 develop: merge @{u}"             dev2 'git merge @{u}'
check_in "$R2" allow "#417 develop: merge --ff-only @{upstream}" dev2 'git merge --ff-only @{upstream}'
check_in "$R2" allow "#417 develop: fetch && merge"         dev2 'git fetch -q && git merge --no-edit origin/feat'
check_in "$R2" block "#417 develop: pull --rebase"          dev2 'git pull --rebase'
check_in "$R2" block "#417 develop: pull another ref"       dev2 'git pull origin other'
check_in "$R2" block "#417 develop: merge another ref"      dev2 'git merge origin/other'
check_in "$R2" block "#417 develop: merge the default"      dev2 'git merge origin/main'
check_in "$R2" block "#417 develop: merge two refs"         dev2 'git merge origin/feat origin/other'
check_in "$R2" block "#417 develop: merge --no-ff"          dev2 'git merge --no-ff origin/feat'
check_in "$R2" block "#417 develop: rebase @{u}"            dev2 'git rebase @{u}'
check_in "$R2" block "#417 develop: checkout"               dev2 'git checkout other'
check_in "$R2" block "#417 develop: switch"                 dev2 'git switch other'
check_in "$R2" block "#417 no decision: pull"               none-sess 'git pull'
check_in "$R2" block "#417 worktree: pull"                  wt2 'git pull'
# A pull or merge whose ref, repository or mode the command can change.
check_in "$R2" block "#417 develop: git -c pull.rebase"     dev2 'git -c pull.rebase=true pull'
check_in "$R2" block "#417 develop: git -c branch merge"    dev2 'git -c branch.feat.merge=refs/heads/other pull'
check_in "$R2" block "#417 develop: --work-tree"            dev2 "git --work-tree=$REPO pull"
check_in "$R2" block "#417 develop: an unreadable git dir"  dev2 "git --git-dir=$REPO/.gi* pull"
check_in "$R2" block "#417 develop: GIT_CONFIG_* env"       dev2 'export GIT_CONFIG_COUNT=1 GIT_CONFIG_KEY_0=pull.rebase GIT_CONFIG_VALUE_0=true; git pull'
check_in "$R2" block "#417 develop: git config, then pull"  dev2 'git config pull.rebase true && git pull'
check_in "$R2" block "#417 develop: branch -u, then pull"   dev2 'git branch -u origin/other && git pull'
check_in "$R2" block "#417 develop: set-url, then pull"     dev2 'git remote set-url origin /x && git pull'
check_in "$R2" block "#417 develop: tag, then merge"        dev2 'git tag origin/feat HEAD && git merge origin/feat'
check_in "$R2" block "#417 develop: merge origin/feat~1"    dev2 'git merge origin/feat~1'
check_in "$R2" allow "#417 develop: merge the full name"    dev2 'git merge refs/remotes/origin/feat'
git -C "$R2" config pull.rebase true
check_in "$R2" block "#417 develop: pull configured to rebase" dev2 'git pull'
git -C "$R2" config --unset pull.rebase
git -C "$R2" tag origin/feat main
check_in "$R2" block "#417 develop: a tag shadows origin/feat" dev2 'git merge origin/feat'
git -C "$R2" tag -d origin/feat >/dev/null
git -C "$R2" remote add fork "$ORIGIN2"
git -C "$R2" fetch -q fork
git -C "$R2" branch -q -u fork/feat feat
check_in "$R2" block "#417 develop: origin/feat, upstream on fork" dev2 'git merge origin/feat'
git -C "$R2" branch -q -u origin/feat feat
reason_has "\`!\`" "#417 an own-upstream pull outside develop names the ! route" "$R2" none-sess 'git pull'
reason_has "\`!\`" "#417 an own-upstream merge outside develop names the ! route" "$R2" wt2 'git merge origin/feat'
printf '{"aiDir":".ai","frameworkVersion":"2.0.0","isolation":{"protectedBranches":["fea*"]}}\n' > "$R2/.myspec.json"
check_in "$R2" block "#417 develop on a protectedBranches branch" dev2 'git pull'
reason_has "\`!\`" "#417 a protected branch names the ! route" "$R2" dev2 'git pull'
printf '{"aiDir":".ai","frameworkVersion":"2.0.0"}\n' > "$R2/.myspec.json"
git -C "$R2" checkout -q main
check_in "$R2" block "#417 develop on the default branch"  dev2 'git pull --ff-only'
git -C "$R2" checkout -q feat

# --- #552: a develop session's gate A block names the develop route ----------
mark d552 develop 60
mark w552 worktree 60 "$WT"
lacks() {  # lacks <needle> <desc> [<cwd> <session-id> <command>]
  get_reason "${@:3}"
  if [[ "$REASON" == *"$1"* ]]; then
    FAIL=$((FAIL + 1))
    echo "FAIL  $2: reason has $1" >&2
  else
    PASS=$((PASS + 1))
  fi
}

# #1000, #1001: a heavy command stays blocked, and the reason says what to
# write instead. A `lacks` follows a check that the command is blocked.
mark m1000 worktree 60 "$WT"
# shellcheck disable=SC2016 # literal text, not an expansion
{
reason_has "could not follow the path \$w" "#1000 a loop variable is named" "$REPO" m1000 \
  "cd $(dirname "$WT"); for w in a b; do cd \$w; pnpm install; cd ..; done"
reason_has 'one command per directory' "#1000 it asks for literal paths"
reason_has 'about to run in the main checkout' "#1000 it keeps the headline"
reason_has "could not follow the path $(dirname "$WT")/\$w" "#1000 a path with a loop variable" "$REPO" m1000 \
  "for w in a b; do cd $(dirname "$WT")/\$w && pnpm install; done"
reason_has "could not follow the path \$W" "#1000 a git -C" "$REPO" m1000 'git -C $W push origin HEAD'
reason_has 'could not follow the path $(...),' "#1000 a substitution" "$REPO" m1000 'cd "$(git rev-parse --show-toplevel)" && pnpm install'
reason_has 'about to run in the main checkout' "#1000 no cd at all" "$REPO" m1000 'pnpm install'
lacks 'could not follow' "#1000 no cd at all"
reason_has 'about to run in the main checkout' "#1000 a literal cd after it" "$REPO" m1000 "cd \$X; cd $REPO && pnpm install"
lacks 'could not follow' "#1000 a literal cd after it"
reason_has 'about to run in the main checkout' "#1000 a cd in a closed subshell" "$REPO" m1000 '(cd $X && ls); pnpm install'
lacks 'could not follow' "#1000 a cd in a closed subshell"
reason_has 'deletes remote branches is allowed' "#1001 a variable branch" "$REPO" m1000 'b=x; git push -q origin --delete $b'
reason_has 'git push origin --delete one two' "#1001 it shows several names in one command"
reason_has 'deletes remote branches is allowed' "#1001 a loop variable" "$REPO" m1000 \
  'for b in x y; do git push -q origin --delete $b; done'
reason_has 'deletes remote branches is allowed' "#1001 a quoted branch" "$REPO" m1000 'git push origin --delete "fix/x"'
reason_has 'deletes remote branches is allowed' "#1001 a :ref" "$REPO" m1000 'git push origin :$b'
reason_has 'deletes remote branches is allowed' "#1001 a substitution" "$REPO" m1000 'git push origin --delete $(cat list)'
reason_has 'about to run in the main checkout' "#1001 a push of a variable" "$REPO" m1000 'git push origin $b'
lacks 'deletes remote' "#1001 a push of a variable"
reason_has 'about to run in the main checkout' "#1001 a delete that literal names do not help" "$REPO" m1000 'git push --tags origin --delete $b'
lacks 'deletes remote' "#1001 a delete that literal names do not help"
reason_has 'about to run in the main checkout' "#1001 HEAD" "$REPO" m1000 'git push origin --delete HEAD'
lacks 'deletes remote' "#1001 HEAD"
reason_has 'deletes remote branches is allowed' "#1001 a glob" "$REPO" m1000 'git push origin --delete fix/*'
reason_has 'deletes remote branches is allowed' "#1001 a variable branch after an unresolved cd" "$REPO" m1000 'cd $w; git push origin --delete $b'
for c in 'git push ./$r --delete one' 'git push --repo=$r --delete one' 'git push origin --delete $b 2>$log'; do
  reason_has 'about to run in the main checkout' "#1001 no plain name helps: $c" "$REPO" m1000 "$c"
  lacks 'deletes remote' "#1001 no plain name helps: $c"
done
# A project's own entry blocks a literal delete too.
cp "$REPO/.myspec.json" "$REPO/.myspec.json.1001"
jq '.isolation.blockInMain = ["^git[[:space:]]+push"]' "$REPO/.myspec.json.1001" > "$REPO/.myspec.json"
reason_has 'about to run in the main checkout' "#1001 a project pattern" "$REPO" m1000 'git push origin --delete $b'
lacks 'deletes remote' "#1001 a project pattern"
mv "$REPO/.myspec.json.1001" "$REPO/.myspec.json"
reason_has 'about to run in the main checkout' "#1001 another command" "$REPO" m1000 'pnpm install $b'
lacks 'deletes remote' "#1001 another command"
}
reason_has 'promote-to-worktree.sh' "#552 develop: switch -c names promotion"     "$REPO" d552 'git switch -c feat/x'
reason_has "\`! git switch -c feat/x\`" "#552 develop: switch -c names the ! route"
lacks 'linked worktree'            "#552 develop: switch -c names no worktree"
reason_has 'promote-to-worktree.sh' "#552 develop: branch -f names promotion"     "$REPO" d552 'git branch -f feat/x HEAD'
lacks 'linked worktree'            "#552 develop: branch -f names no worktree"
printf '{"aiDir":".ai","frameworkVersion":"2.0.0","isolation":{"protectedBranches":["fea*"]}}\n' > "$R2/.myspec.json"
reason_has 'promote-to-worktree.sh' "#552 develop: protected pull names promotion" "$R2" dev2 'git pull'
lacks 'linked worktree'            "#552 develop: protected pull names no worktree"
reason_has 'really should be updated here' "#552 develop: protected pull keeps the update wording"
printf '{"aiDir":".ai","frameworkVersion":"2.0.0"}\n' > "$R2/.myspec.json"
reason_has '--only <path>'         "#552 develop: the promotion usage passes --only" "$REPO" d552 'git switch -c feat/x'
reason_has "\`! git branch -f feat/x @{u}\`" "#552 develop: branch -f quotes @{u} as typed" "$REPO" d552 'git branch -f feat/x @{u}'
lacks "\`! git branch -f"          "#552 develop: a quoted word is not quoted back as a placeholder" "$REPO" d552 'git branch -f "feat/x" HEAD'
reason_has "with the \`!\` prefix" "#552 develop: a quoted word still names the ! route"
lacks 'another branch'             "#552 develop: a rebase is not told about switching branches" "$REPO" d552 'git rebase origin/main'
reason_has 'linked worktree'       "#552 no decision keeps the worktree route"    "$REPO" none-sess 'git switch -c feat/x'
reason_has 'linked worktree'       "#552 worktree mode keeps the worktree route"  "$REPO" w552 'git switch -c feat/x'
lacks 'promote-to-worktree.sh'     "#552 worktree mode names no promotion"

# --- #825: develop for one branch (feature-implement's "Current branch") -------
# Its work is committed on that branch already: a block names feature-complete
# and the ! route, never a promotion, which would refuse or open a second branch.
BR825=$(git -C "$REPO" symbolic-ref -q --short HEAD)
printf 'isolation\t%d\tmode=develop\tpath=\tnote=feature-implement\tbranch=%s\t.\n' "$(( $(date +%s) - 60 ))" "$BR825" >> "$STATE/b825.tsv"
lacks 'promote-to-worktree.sh'     "#825 branch develop: switch -c names no promotion" "$REPO" b825 'git switch -c feat/y'
reason_has '/myspec:feature-complete' "#825 branch develop: switch -c names feature-complete"
reason_has "already holds" "#825 branch develop: the branch holds the commits"
reason_has "\`! git switch -c feat/y\`" "#825 branch develop: the ! route"
lacks 'linked worktree'            "#825 branch develop: no worktree route"
lacks 'promote-to-worktree.sh'     "#825 branch develop: branch -f names no promotion" "$REPO" b825 'git branch -f feat/y HEAD'
# On another branch the record decides nothing: the no-decision route.
printf 'isolation\t%d\tmode=develop\tpath=\tnote=feature-implement\tbranch=%s\t.\n' "$(( $(date +%s) - 60 ))" "not-$BR825" >> "$STATE/b825o.tsv"
reason_has 'linked worktree'       "#825 develop for another branch: the worktree route" "$REPO" b825o 'git switch -c feat/y'
lacks 'feature-complete'           "#825 develop for another branch: no feature-complete"

# --- a develop decision for one user prompt (#847) -----------------------------
# A Bash write follows it like a Write: allowed for that prompt, asked for the
# next. The ids go on to the Write hook, whose message offers the exception.
bash_p() {  # bash_p <prompt-id> [agent-id] → the deny text for a Bash write of a source file
  jq -nc --arg c "$REPO" --arg p "$1" --arg a "${2:-}" \
    '{tool_input: {command: "echo x > src-847.js"}, cwd: $c, session_id: "one-prompt", prompt_id: $p} + (if $a == "" then {} else {agent_id: $a} end)' \
    | "$HOOK" | jq -r '.hookSpecificOutput.permissionDecisionReason // empty'
}
expect_text() {  # expect_text <yes|no> <desc> <text> <fixed string>
  local got=no
  if grep -qF -- "$4" <<< "$3"; then got=yes; fi
  if [ "$got" = "$1" ]; then PASS=$((PASS + 1)); else FAIL=$((FAIL + 1)); echo "FAIL  $2: wanted $1 for '$4'" >&2; fi
}
mkdir -p "$REPO/.claude/rules"
cp "$CLAUDE_PLUGIN_ROOT/framework-files/rules/workflow.md" "$REPO/.claude/rules/workflow.md"
expect_text yes "Bash write: the exception, for this prompt" "$(bash_p p1)" '--prompt p1'
expect_text no  "Bash write of a subagent: no exception" "$(bash_p p1 agent-1)" '--prompt'
(cd "$REPO" && "$CLAUDE_PLUGIN_ROOT/lib/set-isolation.sh" one-prompt develop "small change, not asked" --prompt p1) > /dev/null
expect_text no  "Bash write, same prompt: allowed" "$(bash_p p1)" 'BLOCKED'
expect_text yes "Bash write, next prompt: asked"   "$(bash_p p2)" 'no work-isolation decision'
rm -rf "$REPO/.claude/rules"

# --- a substitution names the directory (#1018) ------------------------------
# Backticks are judged like `$( )`: the directory is unknown, not $HOME, and
# not the literal text in front of the substitution.
mark m1018 worktree 60 "$WT"
# shellcheck disable=SC2016 # literal substitutions: the hook reads them
for sub in '`cat x`' '$(cat x)'; do
  for c in "cd $sub && pnpm install" "cd \"$sub\" && pnpm install" "cd $sub/app && pnpm install" \
    "cd /tmp/$sub && pnpm install" "cd -P $sub; pnpm install" "pushd $sub && pnpm install" \
    "(cd $sub && pnpm install)" "bash -c 'cd $sub && pnpm install'" "echo $sub; cd $sub && pnpm install" \
    "cd $sub && git push origin HEAD" "make deploy -C $sub" "env -C $sub pnpm install" \
    "git -C $sub push origin HEAD" "git -C \"$sub\" push origin HEAD" "git -C $sub/app push origin HEAD" \
    "git -C /tmp/$sub push origin HEAD" "git -C $sub/$sub push origin HEAD" "git -c a=b -C $sub push origin HEAD"; do
    check_in "$REPO" block "#1018 worktree mode, from the main checkout" m1018 "$c"
    check_in "$WT" allow "#1018 worktree mode, from the worktree" m1018 "$c"
  done
  check block "#1018 a branch switch after cd" "cd $sub && git checkout develop"
  check block "#1018 a branch switch, git -C" "git -C $sub checkout develop"
  check allow "#1018 git -C, read-only" "git -C $sub status"
  check allow "#1018 a literal branch name after a quoted git -C" "git -C \"$sub\" branch -d merged"
  check block "#1018 a quoted branch name after it" "git -C \"$sub\" branch -D \"wt-a\""
  check allow "#1018 a command inside the substitution keeps its words" "echo ${sub/cat x/git branch -D zz}"
  check_in "$REPO" block "#1018 git by its path" m1018 "/usr/bin/git -C $sub push origin HEAD"
  check_in "$REPO" block "#1018 an assignment before an empty command" m1018 "W=$WT; W=$REPO $sub; cd \$W && pnpm install"
  reason_has 'could not resolve the path $(...),' "#1018 a branch block names it after cd" "$REPO" none-sess "cd $sub && git switch foo"
  reason_has 'could not resolve the path $(...)/app,' "#1018 a branch block names the whole word" "$REPO" none-sess "git -C \"$sub/app\" switch foo"
  check_in "$REPO" allow "#1018 a literal cd after it" m1018 "cd $sub; cd $WT && pnpm install"
  check_in "$REPO" allow "#1018 an absolute git -C after it" m1018 "git -C $sub -C $WT push origin HEAD"
  check_in "$REPO" allow "#1018 a substitution as an argument" m1018 "cd $WT && echo $sub && pnpm install $sub"
  check_in "$REPO" allow "#1018 cd alone is still \$HOME" m1018 "cd && echo $sub && pnpm install"
done
# shellcheck disable=SC2016 # literal substitutions: the hook reads them
for c in 'cd `cat x` && pnpm install' 'git -C `cat x` push origin HEAD' 'git -C $(cat x) push origin HEAD'; do
  reason_has 'could not follow the path $(...),' "#1018 the block names the substitution" "$REPO" m1018 "$c"
done
# shellcheck disable=SC2016 # a literal process id
reason_has 'could not follow the path /tmp/x-$$/y,' "#1018 a process id is no substitution" "$REPO" m1018 'cd /tmp/x-$$/y && pnpm install'

# --- a command nested past mawk's limit, and a scan that fails (#883) ------------
# mawk 1.3.4 up to 20240123 ran out of eval stack at 48 levels of `echo "$(`:
# awk printed nothing, and the guard saw no command and allowed it.
nest_sub() {  # nest_sub <depth> <inner>
  local o="" e="" i=0
  while [ "$i" -lt "$1" ]; do o="${o}echo \"\$(" e=")\"$e"; i=$((i + 1)); done
  printf '%s' "$o$2$e"
}
mark wt-883 worktree 60 "$WT"
for d in 50 60; do
  check block "#883 git checkout -b inside $d nested substitutions" "$(nest_sub "$d" 'git checkout -b x')"
  check_in "$REPO" block "#883 worktree mode, $d nested substitutions" wt-883 "$(nest_sub "$d" 'git checkout -b x')"
done
# shellcheck source=lib/tests/failing-tool.sh
. "$CLAUDE_PLUGIN_ROOT/lib/tests/failing-tool.sh"
failing_tool "$(dirname "$REPO")/broken-awk" awk MAXLVL
# A failed scan blocks only a command whose text could reach a gate, and the
# gate's escape lifts it: an ordinary command still runs.
broken() {  # broken <cwd> <want> <desc> <session-id> <command>: check_in with the broken awk
  PATH="$(dirname "$REPO")/broken-awk:$PATH" check_in "$@"
}
mark dev-883 develop 60
broken "$REPO" allow "#883 failed scan: a pipe runs"                none-sess 'ls | head'
broken "$REPO" allow "#883 failed scan: a quoted echo runs"         none-sess 'echo "a b" | cat'
broken "$REPO" allow "#883 failed scan: git status runs"            none-sess 'git status && echo ok'
broken "$REPO" allow "#883 failed scan: a command with no scan runs" none-sess 'ls -la'
broken "$REPO" block "#883 failed scan: a branch op is blocked"     none-sess 'git checkout -b x && echo ok'
broken "$REPO" block "#883 failed scan: a quoted branch op too"     dev-883 'bash -c "git switch -c y"; true'
broken "$REPO" allow "#883 failed scan: MYSPEC_ALLOW_BRANCH_OPS=1"  none-sess 'MYSPEC_ALLOW_BRANCH_OPS=1 git checkout x && echo ok'
broken "$REPO" block "#883 failed scan, no decision: a write asks"  none-sess 'echo x > out.js; true'
broken "$REPO" allow "#883 failed scan, develop: a write runs"      dev-883 'echo x > out.js; true'
broken "$REPO" block "#883 failed scan, worktree mode: main is out" wt-883 'ls | head'
broken "$REPO" allow "#883 failed scan, worktree mode: the escape"  wt-883 'MYSPEC_ALLOW_MAIN_CHECKOUT=1 ls | head'
broken "$WT"   allow "#883 failed scan, worktree mode: in the worktree" wt-883 'ls | head'
broken "$WT"   block "#883 failed scan, worktree mode: cd to main"  wt-883 "cd $REPO && ls | head"
PATH="$(dirname "$REPO")/broken-awk:$PATH" reason_has 'could not read this command' "#883 the block says the scan failed" "$REPO" none-sess 'git checkout -b x && echo ok'
broken "$REPO" block "a failed scan, gh pr co" none-sess 'gh pr co 5'
broken "$REPO" block "a failed scan, gh co" none-sess 'gh co 5'
broken "$REPO" allow "a failed scan, gh pr comment" none-sess 'gh pr comment 5 --body ok'
fi  # part 5


printf '\n%d passed, %d failed\n' "$PASS" "$FAIL"
[ "$FAIL" -eq 0 ]
