#!/usr/bin/env bash
# guard-worktree-context.sh
# PreToolUse hook (Bash matcher) — the Bash half of work isolation. Two gates,
# both scoped to the MAIN checkout (a linked worktree or a submodule is never
# guarded; checkout_facts in lib/hook-core.sh tells them apart):
#
#   A. Branch mutations are blocked always. `git checkout`, `switch`, `merge`,
#      `rebase`, `pull`, `branch -m/-c/-f` and `gh pr checkout` there are how a
#      parallel agent knocks the user's working tree out from under them.
#      (`git checkout -- <file>` is blocked too; use `git restore <file>`.)
#      `rebase`/`merge` with only `--continue`, `--abort` or `--skip` are
#      allowed: they can only advance or unwind an operation the user already
#      started, and blocking them strands the checkout mid-rebase.
#      `branch -d/-D` is blocked only when a named branch is checked out in
#      some worktree (`git worktree list --porcelain`): deleting one no tree
#      has checked out, or a remote-tracking ref (`-dr`), disturbs no working
#      tree. A name the hook cannot resolve (quoted, `$VAR`, `@{-1}`) blocks.
#      Blocking those deletes unconditionally only taught agents to reach for
#      the bypass (issue #126).
#      A session whose recorded decision is develop, on a branch that is not
#      protected (protected_checkout), may `git pull` and `git merge` the
#      branch's own upstream (own_upstream, #417): the branch stays checked
#      out, and the user chose this checkout. Outside that case the block
#      names the `!` route, a command the user runs themselves.
#   B. When the session has chosen WORKTREE isolation, tree-specific commands
#      are blocked as well: builds, installs, e2e runs, `lint:fix`,
#      `docker compose exec`, `git push` and `git worktree prune` (not its
#      `--dry-run`) silently target the wrong tree and are noticed
#      only when the output looks wrong. The list is the setting
#      `isolation.blockInMain` (anchored extended regexes over a command
#      segment): a default in the settings schema, which a project extends
#      there and trims with `isolation.ignoreBlockInMain`.
#   C. A Bash write is judged as the same write through the Write tool
#      (#348): each file the command names as written (redirects, `tee`,
#      `sed -i`, `mv`, `cp`, `rm`, `touch`, ...; lib/bash-write-targets.sh),
#      in the command and in its `bash -c` / `eval` payloads, goes through
#      require-isolation-decision.sh. So a session with no decision is asked
#      before writing source by redirect, or a doc on a protected branch, and
#      a worktree session cannot write the main checkout that way unless the
#      command carries MYSPEC_ALLOW_MAIN_CHECKOUT=1, gate B's escape. A file
#      the command does not name (an interpreter's write, a variable path) is
#      not seen before it lands; mark-code-changed.sh's status diff records
#      it afterwards when git status shows it. A relative path after a cd the
#      scan cannot resolve is judged from where the command stood before that
#      cd, and its block says so (#623).
#
# Until 2.0 gate A was its own hook, guard-git-branch.sh; folding the two keeps
# one root resolver, one scanner, one worktree lookup, one block message.
#
# MATCHING: the blocklists are applied at COMMAND POSITION only, over input
# whose quoted spans and heredoc bodies have been blanked (lib/command-scan.sh).
# A plain substring match fires on the verb wherever it appears — inside a
# commit message, a PR body, doc prose — and blocks a command that mutates
# nothing. Those false positives were the branch guard's dominant failure mode.
# The fixture, hooks/tests/guard-worktree-context.test.sh, lives in the myspec
# plugin repo and is not copied into adopting projects.
#
# WHERE a segment runs is decided per segment, not once per command: the
# payload's cwd, then every `cd <dir>` before it (scoped to its subshell), then
# `git -C <dir>` / `--git-dir` / a `GIT_DIR=` assignment, and a build tool's
# own directory flag (`make -C`, `mvn -f <pom>`, `gradle -p`). Launchers are looked through — `env`, `command`,
# `sudo`, `exec`, `nohup`, `time`, `nice`, `timeout` (and `gtimeout`),
# `stdbuf`, `caffeinate`, git's global options (`-c k=v`,
# `--no-pager`, ...) — and `bash -c '...'` / `eval` payloads are scanned as
# commands. So `cd <worktree> && git checkout x` (the sanctioned path both block
# messages point at) is allowed, while `ls <worktree>; git checkout x` from the
# main checkout, or `cd <main> && git checkout x` from a worktree, is not.
# A `cd` into a missing directory (`mkdir -p d && cd d`) is followed too,
# until its `&&` chain ends (cd_target_to in lib/hook-core.sh), and one `git
# worktree add` creates counts as a linked worktree; one the hook cannot
# resolve (a variable, a substitution, a missing path after a command it
# does not model, CD_OPAQUE) leaves the directory unchanged. A `git -C` into a created directory is followed
# under stricter rules (C_MADE). A path in a variable that a plain NAME=value
# statement earlier in the command assigns is followed too (#445, VAR_NAMES);
# a branch mutation whose path stays unresolved is blocked with a message
# that asks for a literal path.
#
# Escape hatches:
#   MYSPEC_ALLOW_BRANCH_OPS=1    gate A, also as `git -c myspec.allowBranchOps=1 ...`
#                               (git's first option). Deliberately NOT mentioned in the block
#                               reason: a hook cannot verify user confirmation,
#                               so advertising it would let any blocked agent
#                               wave itself through. Only flows whose skill
#                               documents it (feature-complete's merge) know it.
#   MYSPEC_ALLOW_MAIN_CHECKOUT=1 gate B, and gate C in worktree mode. Advertised:
#                               refreshing the symlinked node_modules in the main
#                               checkout is a legitimate mid-worktree action, so
#                               this gate is a speed bump.
#
# Sanctioned branch cleanup needs no bypass: lib/branch-cleanup.sh makes its
# git calls in a child process this hook never sees.
#
# Output contract: a block prints the PreToolUse deny form (pretool_deny in
# lib/hook-core.sh). An allowed command prints NOTHING and exits 0.

set -euo pipefail

MAX_DEPTH=3        # nested `bash -c` / `eval` payloads scanned

# The hook runs from the plugin (hooks.json), which exports CLAUDE_PLUGIN_ROOT,
# and its libs are the plugin's lib/. With no JSON reader (jq, or node 18+
# without it: json_tool in lib/hook-core.sh, #830) or a missing lib it fails
# open rather than block on an infra error.
command -v jq >/dev/null 2>&1 || command -v node >/dev/null 2>&1 || exit 0
# The lib is the plugin's lib/, under CLAUDE_PLUGIN_ROOT, which the harness
# exports to a hook the plugin's hooks.json declares. Without it the hook
# cannot load hook-core.sh, and approving in silence would hide a gate that
# is not running (a stale copy wired in .claude/settings.json, a harness that
# did not export the variable). Say so, naming the variable and the repair.
# The same preamble sits in every non-Stop hook: hook-core is what is missing.
HOOK_CORE="${CLAUDE_PLUGIN_ROOT:-/nonexistent}/lib/hook-core.sh"
if [ ! -f "$HOOK_CORE" ]; then
  LIB_MISSING="myspec lib missing: hook-core.sh not found under \${CLAUDE_PLUGIN_ROOT}/lib (CLAUDE_PLUGIN_ROOT is ${CLAUDE_PLUGIN_ROOT:-unset}). The hook did not run from the plugin's hooks.json; a copy wired in .claude/settings.json is retired by /myspec:update."
  printf '%s\n' "$LIB_MISSING" >&2
  # Before hook-core.sh, so no json_str: escape the plugin root here, control bytes as spaces.
  LC_ALL=C; LIB_MISSING=${LIB_MISSING//[[:cntrl:]]/ }; LIB_MISSING=${LIB_MISSING//\\/\\\\}; LIB_MISSING=${LIB_MISSING//\"/\\\"}
  printf '{"hookSpecificOutput": {"hookEventName": "PreToolUse", "permissionDecision": "deny", "permissionDecisionReason": "%s"}}\n' "$LIB_MISSING"
  exit 0
fi
if [ ! -f "$HOOK_CORE" ] || [ ! -f "${HOOK_CORE%/*}/command-scan.sh" ] \
    || [ ! -f "${HOOK_CORE%/*}/session-event.sh" ]; then
  exit 0
fi
# shellcheck source=lib/hook-core.sh
. "$HOOK_CORE"
# shellcheck source=lib/session-event.sh
. "$HOOK_LIB/session-event.sh"
# shellcheck source=lib/command-scan.sh
. "$HOOK_LIB/command-scan.sh"
json_tool_or_deny
# Gate C only; without it the gate is skipped, gates A and B still run.
if [ -f "$HOOK_LIB/bash-write-targets.sh" ]; then
  # shellcheck source=lib/bash-write-targets.sh
  . "$HOOK_LIB/bash-write-targets.sh"
fi

# `$(cat)` with no process for a payload up to 4096 characters. A longer one
# goes on in cat: from a pipe, read takes one byte per system call.
PAYLOAD=""
if IFS= read -r -d '' -n 4096 PAYLOAD; then PAYLOAD+=$(cat); fi
payload_parse "$PAYLOAD" COMMAND=.tool_input.command SESSION_ID=.session_id \
  AGENT_ID='.agent_id | strings' PROMPT_ID='.prompt_id | strings' CWDS="$HOOK_CWDS"
[ -n "$COMMAND" ] || exit 0

# The directory the command starts in: the payload's cwd, else the hook's own.
START_DIR=$(first_dir "$CWDS") || START_DIR="$PWD"
# Without jq, a session kept in the .jsonl format is left alone, as before
# #830 (session_needs_jq; session_mode checks each other checkout).
if [ "$JSON_TOOL" = node ] && START_HOME=$(session_home "$START_DIR" 2>/dev/null); then
  ! session_needs_jq "$START_HOME" "$SESSION_ID" || exit 0
fi

# Here-strings, not `printf | grep -q`, throughout: grep -q exits on the
# first match, a long input then kills printf with SIGPIPE, and under
# pipefail the match reads as a miss.
# The overrides are matched by bash, with no grep (#524). The blank after
# `=1` is any space but a newline, as grep read the command line by line:
# an assignment alone on its line applies to no command.
ALLOW_BLANK=$' \t\r\v\f'
ALLOW_RE="(^|[[:space:]])MYSPEC_ALLOW_BRANCH_OPS=1[$ALLOW_BLANK]"
ALLOW_BRANCH_OPS=0
if [[ "$COMMAND" =~ $ALLOW_RE ]]; then
  ALLOW_BRANCH_OPS=1
fi
# The same marker as git's first option, so the command still starts with
# `git` and a `Bash(git:*)` permission rule matches it (#779). git accepts
# the unknown key and ignores it.
ALLOW_RE="(^|[[:space:];&|(])git[$ALLOW_BLANK]+-c[$ALLOW_BLANK]+myspec\.allowBranchOps=1[$ALLOW_BLANK]"
if [[ "$COMMAND" =~ $ALLOW_RE ]]; then
  ALLOW_BRANCH_OPS=1
fi
ALLOW_RE="(^|[[:space:]])MYSPEC_ALLOW_MAIN_CHECKOUT=1[$ALLOW_BLANK]"
ALLOW_MAIN_CHECKOUT=0
if [[ "$COMMAND" =~ $ALLOW_RE ]]; then
  ALLOW_MAIN_CHECKOUT=1
fi

BRANCH_PATTERNS=(
  '^git[[:space:]]+checkout([[:space:]]|$)'
  '^git[[:space:]]+switch([[:space:]]|$)'
  '^git[[:space:]]+merge([[:space:]]|$)'
  '^git[[:space:]]+rebase([[:space:]]|$)'
  '^git[[:space:]]+pull([[:space:]]|$)'
  '^gh pr checkout( |$)'
  '^git[[:space:]]+branch[[:space:]]+(-[mMcC]|--move|--copy|--set-upstream)'
)

# Resuming or unwinding an operation already in progress, and a PR checked out
# into a worktree of its own.
BRANCH_CARVE_OUT='^git[[:space:]]+(rebase|merge)[[:space:]]+--(continue|abort|skip)[[:space:]]*$|^gh pr checkout .*--worktree[ =]'

# Commands whose result depends on which tree they run in, or which write to
# it, are data: `isolation.blockInMain`, read through the settings reader. Its
# default (lib/myspec-config.schema.json) covers builds, installs, e2e runs,
# lint:fix, `docker compose exec`, `git push` and `git worktree prune` across
# the common stacks; a project adds anchored EREs there and removes default
# entries, by their exact text, with `isolation.ignoreBlockInMain`.

# A read-only form the default patterns would otherwise trip.
# `git worktree prune -n` / `--dry-run` only reports (issue #223). Applied to
# the schema's default entries only: a project entry that matches the dry run
# blocks it, as the project wrote it to.
HEAVY_CARVE_OUT='^git[[:space:]]+worktree[[:space:]]+prune([[:space:]]+[^[:space:]]+)*[[:space:]]+(-v*nv*|--dry-run)([[:space:]]|$)'

# push_delete_only <segment> -> 0 for a `git push` that only deletes remote
# refs (#646): `--delete`/`-d` with plain ref names, or refspecs that are all
# `:<ref>`. It sends no commits and reads nothing from the tree, so it does
# the same from any checkout. Same scope as HEAVY_CARVE_OUT. Any other flag
# (--all, --mirror, --tags, --prune, -u, ...), a ref that is HEAD or not a
# literal, or a remote given as a relative path or a variable keeps the
# block. A quoted or escaped span reaches here as the scanner's placeholder Q
# (lib/command-scan.sh): one that starts a word could hide a flag, and one in
# the remote could hide a relative path, so those keep the block too. Out of
# scope: a remote whose configured URL is relative (`-c remote.x.url=..`).
# Trailing redirects to /dev/null and `2>&1` (a `2>` word) are skipped.
push_delete_only() {
  local -a w
  local i del=0 remote="" refs=() r
  read -ra w <<< "$1"
  [ "${w[0]:-}" = git ] && [ "${w[1]:-}" = push ] || return 1
  for ((i = 2; i < ${#w[@]}; i++)); do
    case "${w[i]}" in
      Q*|:Q*) return 1 ;;
      -d|--delete) del=1 ;;
      -f|--force|-q|--quiet|-v|--verbose|-n|--dry-run|--no-verify|--atomic|--porcelain|--force-with-lease|--force-with-lease=*|--) ;;
      -*) return 1 ;;
      [0-9]'>') [ "$((i + 1))" = "${#w[@]}" ] || return 1 ;;
      '>/dev/null'|[0-9]'>/dev/null') ;;
      *) if [ -z "$remote" ]; then remote="${w[i]}"; else refs+=("${w[i]}"); fi ;;
    esac
  done
  # A path relative to the cwd names another repository from each checkout.
  case "$remote" in ''|.*|*Q*|*'$'*|*'`'*) return 1 ;; /*|*:*) ;; */*) return 1 ;; esac
  [ "${#refs[@]}" -gt 0 ] || return 1
  for r in "${refs[@]}"; do
    [ "$del" = 1 ] || { [[ "$r" == :?* ]] || return 1; r="${r#:}"; }
    [[ "$r" =~ ^[A-Za-z0-9_./-]+$ ]] && [ "$r" != HEAD ] || return 1
  done
}

# --- where does a segment run? -------------------------------------------------

# resolve_dir <base> <encoded word> -> physical directory, or failure when the
# word is not a literal path that exists now.
resolve_dir() {
  local word
  decode_word_to word "$2"
  # `~` and `~/` are expanded by hand (cd_word_to in lib/hook-core.sh).
  cd_word_to word "$1" "$word" || return 1
  (cd "$word" 2>/dev/null && pwd -P)
}

# resolve_file_dir <base> <encoded word> -> the directory a build-file
# argument names: the word itself when it is a directory, else its parent.
resolve_file_dir() {
  local word
  resolve_dir "$1" "$2" && return 0
  word=$(decode_word "$2")
  case "$word" in */*) ;; *) word=. ;; esac
  resolve_dir "$1" "${word%/*}"
}

# build_dir <dir> <tool> <sanitized word>... -- <encoded word>... -> sets
# BUILD_DIR to where a make, maven or gradle run builds: <dir> moved by
# `make -C`/`--directory`, `mvn -f`/`--file` (a pom's directory) or
# `gradle -p`/`--project-dir`, wherever among the arguments it appears. Sets
# BUILD_DRY=1 for a make run that only reports (-n, -q and their long forms).
# An unresolvable value leaves the directory unchanged.
build_dir() {
  local dir="$1" tool="$2" i n w v flag rest
  local -a sw=() rw=()
  shift 2
  while [ "$#" -gt 0 ] && [ "$1" != -- ]; do sw+=("$1"); shift; done
  [ "$#" -gt 0 ] && shift
  rw=("$@")
  n=${#sw[@]}
  BUILD_DIR="$dir" BUILD_DRY=0
  for ((i = 0; i < n; i++)); do
    w="${sw[i]}" v="" flag=""
    case "$tool:$w" in
      make:-C|make:--directory|mvn:-f|mvn:--file|gradle:-p|gradle:--project-dir)
        flag="$w" v="${rw[i+1]:-}"
        i=$((i + 1)) ;;
      make:--directory=*|mvn:--file=*|gradle:--project-dir=*)
        flag="${w%%=*}" v="${rw[i]#*=}" ;;
      make:-C?*|mvn:-f?*|gradle:-p?*)
        flag="${w:0:2}" v="${rw[i]:2}" ;;
      make:--just-print|make:--dry-run|make:--recon|make:--question)
        BUILD_DRY=1 ;;
      make:-[A-Za-z]*)
        # A short-option cluster: n or q before a letter that takes a value.
        # A C there takes the rest of the cluster, else the next word, as
        # the directory (`make -kC <dir>`).
        rest="${w#-}"
        while [ -n "$rest" ]; do
          case "${rest:0:1}" in
            n|q) BUILD_DRY=1 ;;
            C)
              flag=-C
              if [ -n "${rest:1}" ]; then
                v="${rw[i]:$(( ${#w} - ${#rest} + 1 ))}"
              else
                v="${rw[i+1]:-}"
                i=$((i + 1))
              fi
              break ;;
            f|I|o|W|l|j|E) break ;;
          esac
          rest="${rest:1}"
        done ;;
    esac
    [ -n "$flag" ] || continue
    case "$flag" in
      -f|--file) v=$(resolve_file_dir "$BUILD_DIR" "$v") || continue ;;
      *) v=$(resolve_dir "$BUILD_DIR" "$v") || continue ;;
    esac
    BUILD_DIR="$v"
  done
}

# classify <dir> <git-dir or empty> -> sets CLS_ROOT to the main checkout the
# segment would act on, or empty when it acts on a linked worktree, a
# submodule, or no repository at all (checkout_facts). One-entry cache: a
# command almost always runs in one place.
CLS_KEY=""
CLS_ROOT=""
classify() {
  local key="$1|$2" abs
  [ "$key" = "$CLS_KEY" ] && return 0
  CLS_KEY="$key"
  CLS_ROOT=""
  # A worktree `git worktree add` creates earlier in the command (cd_target_to)
  # is linked, wherever it sits.
  for abs in ${CD_NEW_WT[@]+"${CD_NEW_WT[@]}"} ${C_NEW_WT[@]+"${C_NEW_WT[@]}"}; do
    case "$1/" in "$abs/"*) [ -z "$2" ] && return 0 ;; esac
  done
  classify_at "$1" "$2"
  [ -z "$CLS_ROOT" ] || return 0
  # A path an earlier segment removes may not be what is on disk now (#404):
  # also judge it by the directory that holds it, where a later mkdir would
  # land. Either verdict naming a main checkout stands, since the removal
  # may fail. A worktree added again beneath a removed path is exempt.
  for abs in ${READDED[@]+"${READDED[@]}"}; do
    case "$1/" in "$abs/"*) return 0 ;; esac
  done
  for abs in ${GONE[@]+"${GONE[@]}"}; do
    case "$1/" in "$abs/"*) classify_at "${abs%/*}" "$2"; break ;; esac
  done
  return 0
}

# classify_at <dir> <git-dir> -> sets CLS_ROOT for that directory as on disk.
classify_at() {
  local abs
  CLS_ROOT=""
  if [ "${2:0:1}" = "$GD_UNKNOWN" ]; then
    # A git dir the hook cannot read (#407) may be any repository's: judge
    # it as the main checkout of the directory's repository, else of the
    # command's starting one.
    { checkout_facts "$1" && [ -n "$CF_MAIN" ]; } || checkout_facts "$START_DIR" || return 0
    CLS_ROOT="$CF_MAIN"
    return 0
  fi
  if [ -n "$2" ]; then
    # HEAD lives in the git dir, so it alone decides which checkout moves.
    # A `git -C` into a directory the command creates (#372) is read from
    # its longest existing prefix.
    abs=$(cd "$(existing_dir "$1")" 2>/dev/null && git --git-dir="$2" rev-parse --absolute-git-dir 2>/dev/null) || return 0
    case "$abs" in
      */worktrees/*)
        # With no work tree set, git takes the cwd as the work tree: a linked
        # worktree's git dir run from a main checkout rewrites its files.
        checkout_facts "$1" || return 0
        [ "$CF_LINKED" = 0 ] && [ "$CF_SUBMODULE" = 0 ] && CLS_ROOT="$CF_ROOT" ;;
      */.git) CLS_ROOT="${abs%/.git}" ;;
    esac
    return 0
  fi
  checkout_facts "$1" || return 0
  [ "$CF_LINKED" = 0 ] && [ "$CF_SUBMODULE" = 0 ] && CLS_ROOT="$CF_ROOT"
  return 0
}

# procedure_doc <main root> -> where init/update install the isolation
# procedure (manifest `files` entry work-isolation.md, under the aiDir). Block
# messages cite it so the full procedure is read only when a block fires.
procedure_doc() {
  printf '%s/work-isolation.md' "$(ai_dir "$1")"
}

# main_route <main root> <decoded segment> [<when>] -> the way forward a gate A
# block names. A develop session keeps its branch and gets one at promotion
# (#552): pointing it at a worktree contradicts its recorded decision. A
# develop for one branch (#825) has that branch already: feature-complete. <when>
# opens the `!` sentence. The command is quoted only when it appears verbatim
# in the typed one: a quoted word is scanned to a placeholder no decode undoes.
main_route() {
  # shellcheck disable=SC2016 # literal backticks: the message quotes a command
  local when="${3:-If the user wants this command run on the main checkout}" bang='the `!` prefix'
  session_mode "$1"
  # shellcheck disable=SC2016 # literal backticks: the message quotes a command
  [ "$ISO_MODE" != develop ] || [[ "$TOP_COMMAND" != *"$2"* ]] || bang=$(printf 'the `!` prefix (`! %s`)' "$2")
  if [ "$ISO_MODE" = develop ] && [ -n "$ISO_BRANCH" ]; then
    # A develop for one branch (#825, feature-implement's "Current branch"):
    # session_mode keeps it only while HEAD is that branch, and its commits
    # are on it already, so a promotion would refuse or open a second branch.
    printf 'This session chose to work on %s in the main checkout (/myspec:feature-implement), so the main checkout keeps that branch: it already holds the feature'"'"'s commits. To merge it or open its PR, run /myspec:feature-complete (options 1 to 4). %s, ask the user to run the command themselves with %s. Do not retry a variant of this command.' \
      "$ISO_BRANCH" "$when" "$bang"
  elif [ "$ISO_MODE" = develop ]; then
    printf 'This session chose develop isolation, so the main checkout keeps its current branch: keep editing here and do not commit. The feature branch and its PR come at the end of the work from "%s/promote-to-worktree.sh" --branch <type>/<slug> --title <subject> --only <path>... (procedure: %s). %s, ask the user to run the command themselves with %s. Do not retry a variant of this command.' \
      "$HOOK_LIB" "$(procedure_doc "$1")" "$when" "$bang"
  else
    printf 'Do the work in a linked worktree (procedure: %s) or pass isolation: "worktree" in your Agent tool call.' "$(procedure_doc "$1")"
  fi
}

# The git dir a `GIT_DIR=` assignment or `--git-dir` names (#407). One the
# hook cannot read (a variable, a substitution, a glob) is GD_UNKNOWN, which
# classify_at judges as a main checkout. GIT_DIR_INH is the one a command
# inherits: an `export GIT_DIR=` earlier in it (kept to its end, subshells
# included), or the assignment in front of the `bash -c` / `eval` running it.
GD_UNKNOWN=$'\001'
GIT_DIR_INH=""
# GD_ALLEXPORT: 1 after `set -a` / `set -o allexport`, which exports a bare
# GIT_DIR= assignment as `export` would.
GD_ALLEXPORT=0

# git_dir_word_to <var> <encoded word> <assignment: 1|0> -> the decoded git
# dir, or GD_UNKNOWN. The shell expands a leading `~` only in an assignment.
git_dir_word_to() {
  local _gd_w
  decode_word_to _gd_w "$2"
  # A variable assigned earlier in the command (#445). One that stays
  # unresolved is carried after GD_UNKNOWN for the block message.
  if [[ "$_gd_w" == *'$'* ]] && ! expand_vars_to _gd_w "$_gd_w" "$2"; then
    printf -v "$1" '%s' "$GD_UNKNOWN$_gd_w"
    return 0
  fi
  case "$_gd_w" in
    *'$'*|*'`'*|*[\*\?\[]*) _gd_w="$GD_UNKNOWN" ;;
    \~|\~/*) [ "$3" = 0 ] || cd_word_to _gd_w / "$_gd_w" || _gd_w="$GD_UNKNOWN" ;;
  esac
  printf -v "$1" '%s' "$_gd_w"
}

# Variables assigned earlier in the command (#445): VAR_NAMES, var_assign,
# expand_vars_to and braces_to live in lib/command-scan.sh, shared with
# lib/bash-write-targets.sh (#623).

# --- gate A: pull or merge of HEAD's own upstream (#417) -----------------------

# own_upstream <normalized segment> <main root> -> 0 for a `git pull` or
# `git merge` that only brings HEAD's own upstream into HEAD: `git pull`
# (bare, `<remote>` or `<remote> <branch>` of the upstream) and
# `git merge <ref>` where <ref> is `@{u}`, `@{upstream}`, the upstream's name,
# or origin/<HEAD branch>. Allowed flags: -q, -v, --ff-only and --no-edit
# (merge: -q, --ff-only, --no-edit). Anything else (`--rebase`, `--no-ff`, a
# second ref, a quoted word) is not this case. It keeps HEAD on its branch;
# a develop session may run it (check_segment).
# Nor is a git with a global option other than -C or a git dir (UP_PLAIN: `-c
# pull.rebase=true`, `--work-tree`), a pull that the repository configures to
# rebase, or a command that may change, before the pull or merge runs, which
# ref or repository it reads (GIT_CONFIG_*, `git config`, `git branch -u`,
# `git remote set-url`, a `git tag` that shadows the ref).
UP_PLAIN=1
own_upstream() {
  local verb head remote merge up full w
  local -a words refs=()
  [ "$UP_PLAIN" = 1 ] || return 1
  case "$TOP_COMMAND" in *GIT_CONFIG*|*--config-env*|*GIT_WORK_TREE*|*.git/config*) return 1 ;; esac
  w=$(printf '%s' "$TOP_COMMAND" | sanitize_command) || return 1
  [[ ! "$w" =~ (^|[[:space:]])(config|remote|branch|tag|update-ref|symbolic-ref)([[:space:]]|$) ]] || return 1
  read -r -a words <<< "$1"
  verb="${words[1]:-}"
  case "$verb" in pull|merge) ;; *) return 1 ;; esac
  for w in ${words[@]+"${words[@]:2}"}; do
    decode_word_to w "$w"
    case "$verb:$w" in
      pull:-q|pull:--quiet|pull:-v|pull:--verbose|pull:--ff-only|pull:--no-edit) ;;
      merge:-q|merge:--quiet|merge:--ff-only|merge:--no-edit) ;;
      *:-*) return 1 ;;
      *) refs+=("$w") ;;
    esac
  done
  head=$(git -C "$2" symbolic-ref --quiet --short HEAD 2>/dev/null) || return 1
  remote=$(git -C "$2" config --get "branch.$head.remote" 2>/dev/null) || remote=""
  merge=$(git -C "$2" config --get "branch.$head.merge" 2>/dev/null) || merge=""
  merge="${merge#refs/heads/}"
  if [ "$verb" = pull ]; then
    [ -n "$remote" ] && [ -n "$merge" ] || return 1
    w=$(git -C "$2" config --get "branch.$head.rebase" 2>/dev/null) \
      || w=$(git -C "$2" config --get pull.rebase 2>/dev/null) || w=""
    case "$w" in ''|false|0|no|off) ;; *) return 1 ;; esac
    case "${#refs[@]}" in
      0) return 0 ;;
      1) [ "${refs[0]}" = "$remote" ] ;;
      2) [ "${refs[0]}" = "$remote" ] && [ "${refs[1]}" = "$merge" ] ;;
      *) return 1 ;;
    esac
    return
  fi
  [ "${#refs[@]}" = 1 ] || return 1
  # The ref as git resolves it: a tag or branch that shadows the name, or a
  # revision suffix (`~1`, `@{1}`), does not resolve to the upstream.
  case "${refs[0]}" in
    @\{[uU]\}|@\{[uU][pP][sS][tT][rR][eE][aA][mM]\}) ;;
    *[~^:@]*) return 1 ;;
  esac
  full=$(git -C "$2" rev-parse --symbolic-full-name "${refs[0]}" 2>/dev/null) || return 1
  # origin/<HEAD branch> only for a branch with no upstream.
  if up=$(git -C "$2" rev-parse --symbolic-full-name '@{u}' 2>/dev/null); then
    [ -n "$full" ] && [ "$full" = "$up" ]
  else
    [ "$full" = "refs/remotes/origin/$head" ]
  fi
}

# --- gate A: `git branch` delete / force ---------------------------------------

# branch_verdict <normalized segment> <main root> -> block reason, or nothing.
# Short flags may be clustered (-dr, -Df); any flag outside the known set
# blocks a delete, so an unrecognised combination fails closed. A rename or
# copy flag counts wherever it stands (`-q -m`, `-vm`), as BRANCH_PATTERNS
# only sees it as the first word.
branch_verdict() {
  local segment="$1" root="$2" checked_out word flags ch is_delete is_remote is_force is_move unknown end_opts skip
  local -a words names

  [[ "$segment" =~ ^git[[:space:]]+branch[[:space:]]+(.*)$ ]] || return 0
  read -r -a words <<< "${BASH_REMATCH[1]}"

  is_delete=0 is_remote=0 is_force=0 is_move=0 unknown="" end_opts=0 skip=0
  names=()
  for word in ${words[@]+"${words[@]}"}; do
    if [ "$end_opts" = 1 ]; then names+=("$word"); continue; fi
    # The value of --sort can start with a dash (`-committerdate`).
    if [ "$skip" = 1 ]; then skip=0; continue; fi
    case "$word" in
      --) end_opts=1 ;;
      --sort|--format) unknown="$word" skip=1 ;;
      --move|--copy) is_move=1 ;;
      --delete) is_delete=1 ;;
      --remotes) is_remote=1 ;;
      --force) is_force=1 ;;
      --quiet) ;;
      --*) unknown="$word" ;;
      -?*)
        flags="${word#-}"
        while [ -n "$flags" ]; do
          ch="${flags:0:1}"
          flags="${flags:1}"
          case "$ch" in
            d|D) is_delete=1 ;;
            r) is_remote=1 ;;
            f) is_force=1 ;;
            m|M|c|C) is_move=1 ;;
            q) ;;
            # The rest of the word is the upstream's name (`-uorigin/main`).
            u) unknown="$word"; break ;;
            *) unknown="$word" ;;
          esac
        done
        ;;
      *) names+=("$word") ;;
    esac
  done

  if [ "$is_move" = 1 ]; then
    branch_op_verdict "$segment" "$root" ""
    return 0
  fi

  if [ "$is_delete" != 1 ]; then
    # `branch -f <name> [<start>]` moves an existing branch ref.
    if [ "$is_force" = 1 ]; then
      local shown
      decode_word_to shown "${segment:0:200}"
      printf 'BLOCKED: git branch -f rewrites a branch ref on the main checkout. %s Blocked: %s' "$(main_route "$root" "$shown")" "$shown"
    fi
    return 0
  fi

  if [ -n "$unknown" ]; then
    printf 'BLOCKED: git branch delete combined with an unrecognised flag (%s) on the main checkout. Run the delete on its own. Blocked: %s' "$unknown" "${segment:0:200}"
    return 0
  fi

  # Remote-tracking refs are never checked out in any working tree.
  [ "$is_remote" = 1 ] && return 0

  checked_out=$(held_branches "$root")

  # A quoted span anywhere in the segment may sit inside a name (wt-"a" scans
  # as wt-Q), so the name cannot be read back. WT_QUOTED comes from the
  # keep-mode marker, not the Q placeholder, which a real name can hold (#403).
  if [ "$WT_QUOTED" = 1 ]; then
    printf 'BLOCKED: git branch delete names a branch the guard cannot resolve: a quoted name. Write the branch name literally so the guard can confirm no worktree has it checked out. Blocked: %s' "${segment:0:200}"
    return 0
  fi

  for word in ${names[@]+"${names[@]}"}; do
    if [ "$word" = - ] || [[ "$word" == *[\$@*?[]* ]]; then
      printf 'BLOCKED: git branch delete names a branch the guard cannot resolve (%s): a variable, glob or @{-N}. Write the branch name literally so the guard can confirm no worktree has it checked out. Blocked: %s' "$word" "${segment:0:200}"
      return 0
    fi
    # -i: on a case-insensitive filesystem (macOS default) git resolves
    # WT-A to the ref file of wt-a, so a case-variant name deletes it too.
    if grep -qixF -- "$word" <<< "$checked_out"; then
      # shellcheck disable=SC2016 # literal backticks: the message quotes a command
      printf 'BLOCKED: branch %s is checked out in a worktree (see `git worktree list`), and deleting it would leave that working tree on a missing branch. Remove the worktree first: `git worktree remove <path>` as its own call, or chained with && before the delete, with the path written literally. Then delete the branch, or clean up with %s/branch-cleanup.sh. Blocked: %s' "$word" "$HOOK_LIB" "${segment:0:200}"
      return 0
    fi
  done
}

# A worktree that an earlier segment of the same `&&` chain removes is gone by
# the time a later `git branch -d/-D` runs: the delete only runs if the removal
# succeeded (#384). REMOVED_WT holds those worktrees' physical paths, one per
# line. walk keeps it across a segment only when the link in front of that
# segment is `&&` (a newline right after `&&` continues the line; the `&` of
# `2>&1` or `&>` is a redirect, not a link), and empties it at any other link
# (`;`, `||`, `|`, `&`, newline, subshell, group or substitution boundary).
# A removal is recorded only when it cannot be skipped or have its failure
# masked: no `|` or `||` link in front of it, no `!`, a literal path (no
# quote, variable, glob, or backslash in the removal text, since the scanner
# blanks escapes and the word it sees is not the path git gets), and no flag
# but -f, --force and --. Any command between the removal and the delete that
# is not on a short read-only list (wt_chain_safe) empties the list, since it
# could check the branch out again: `git worktree add`, `checkout`, `switch`,
# a script.
REMOVED_WT=$'\n'
WT_LINK_OK=0   # walk, per segment: may a removal in this segment count?
WT_GLUE=0      # walk, per segment: 1 for the tail of a redirect (`1` of 2>&1)
# walk, per segment: 1 when it holds a quoted span. The keep-mode scan marks
# each with \035, which no command text holds; the plain scan's placeholder
# Q is also a letter a path can hold (#403).
WT_QUOTED=0

# note_segment <normalized segment> <dir> -> updates REMOVED_WT for one
# segment: adds the worktree a `git worktree remove` removes, or empties the
# list for a command that might check a branch out.
note_segment() {
  local word path="" wt skip=0 end_opts=0
  local -a words
  [ "$WT_GLUE" = 0 ] || return 0
  if [[ "$1" =~ ^git[[:space:]]+worktree[[:space:]]+remove([[:space:]]+(.*))?$ ]]; then
    [ "$WT_LINK_OK" = 1 ] && [ "$WT_QUOTED" = 0 ] || return 0
    read -r -a words <<< "${BASH_REMATCH[2]}"
    for word in ${words[@]+"${words[@]}"}; do
      if [ "$skip" = 1 ]; then skip=0; continue; fi
      case "$word" in
        '>'|'>>'|'<'|[0-9]'>'|[0-9]'>>'|[0-9]'<') skip=1; continue ;;
        '>'*|'<'*|[0-9]'>'*|[0-9]'<'*) continue ;;
      esac
      if [ "$end_opts" = 0 ]; then
        case "$word" in
          --) end_opts=1; continue ;;
          --force|-f|-ff) continue ;;
          -*) return 0 ;;
        esac
      fi
      [ -z "$path" ] || return 0
      path="$word"
    done
    [ -n "$path" ] || return 0
    wt=$(removed_worktree "$2" "$path") || return 0
    REMOVED_WT="$REMOVED_WT$wt"$'\n'
    return 0
  fi
  wt_chain_safe "$1" || REMOVED_WT=$'\n'
}

# removed_worktree <dir> <word> -> the physical path of the worktree that
# `git worktree remove <word>` run in <dir> removes. Like git: a word that is
# the trailing path components of exactly one listed worktree names it,
# otherwise the word is a path relative to <dir>.
removed_worktree() {
  local word="$2" line p hit="" count=0
  while [ "${word%/}" != "$word" ] && [ "$word" != / ]; do word="${word%/}"; done
  while IFS= read -r line; do
    case "$line" in 'worktree '*) ;; *) continue ;; esac
    p="${line#worktree }"
    if [ "$p" = "$word" ] || [ "${p%/"$word"}" != "$p" ]; then
      hit="$p" count=$((count + 1))
    fi
  done < <(git -C "$1" worktree list --porcelain 2>/dev/null)
  if [ "$count" = 1 ]; then
    (cd "$hit" 2>/dev/null && pwd -P)
    return
  fi
  resolve_dir "$1" "$2"
}

# read_only_cmd <normalized segment> -> 0 for a few shell builtins and
# read-only git: what wt_chain_safe and c_read_only both let through.
read_only_cmd() {
  [[ "$1" =~ ^(echo|printf|true|:|pwd|ls|test)([[:space:]]|$) ]] && return 0
  [[ "$1" =~ ^git[[:space:]]+(fetch|status|log|show|diff|rev-parse|ls-remote|for-each-ref|worktree[[:space:]]+list)([[:space:]]|$) ]]
}

# wt_chain_safe <normalized segment> -> 0 for a command that cannot check a
# branch out: read_only_cmd, a worktree removal or prune, or another branch
# delete.
wt_chain_safe() {
  local w del=0
  local -a words
  read_only_cmd "$1" && return 0
  [[ "$1" =~ ^git[[:space:]]+worktree[[:space:]]+(remove|prune)([[:space:]]|$) ]] && return 0
  [[ "$1" =~ ^git[[:space:]]+branch[[:space:]]+(.*)$ ]] || return 1
  read -r -a words <<< "${BASH_REMATCH[1]}"
  for w in ${words[@]+"${words[@]}"}; do
    case "$w" in
      --delete) del=1 ;;
      --force|--remotes|--quiet|--) ;;
      -*[!dDrfq]*) return 1 ;;
      -*[dD]*) del=1 ;;
      -*) ;;
    esac
  done
  [ "$del" = 1 ]
}

# held_branches <main root> -> the branches checked out in that repository's
# worktrees, one per line, less the branch of each linked worktree in
# REMOVED_WT. The main worktree is never dropped: git refuses to remove it.
held_branches() {
  local line wt="" first=1 phys
  while IFS= read -r line; do
    case "$line" in
      'worktree '*)
        [ -z "$wt" ] || first=0
        wt="${line#worktree }" ;;
      'branch refs/heads/'*)
        if [ "$first" = 0 ] && [ "$REMOVED_WT" != $'\n' ] \
            && phys=$(cd "$wt" 2>/dev/null && pwd -P); then
          case "$REMOVED_WT" in *$'\n'"$phys"$'\n'*) continue ;; esac
        fi
        printf '%s\n' "${line#branch refs/heads/}" ;;
    esac
  done < <(git -C "$1" worktree list --porcelain 2>/dev/null)
}

# --- gate B: the session's isolation mode --------------------------------------

# session_mode <main root> -> sets ISO_MODE and ISO_PATH for that checkout:
# the session's decision, which a subagent shares with its parent through the
# session id (session_isolation in lib/session-event.sh).
MODE_ROOT=""
session_mode() {
  [ "$1" = "$MODE_ROOT" ] && return 0
  MODE_ROOT="$1"
  # Without jq, a session kept in the .jsonl format is left alone, as
  # before #830: its decision cannot be read (session_needs_jq).
  ! session_needs_jq "$1" "$SESSION_ID" || exit 0
  session_isolation "$1" "$SESSION_ID"
  isolation_for_prompt "$PROMPT_ID"
  isolation_for_branch "$1"
  isolation_from_env
}

# delete_literal_ok <segment> -> 0 when a `git push` is blocked only because a
# word is no literal (#1001): with plain names in place of its variables,
# globs and quoted words, it is a delete-only push that no pattern blocks.
delete_literal_ok() {
  local -a w
  local i plain="git push"
  [[ "$1" =~ ^git[[:space:]]+push[[:space:]] ]] || return 1
  read -ra w <<< "$1"
  for ((i = 2; i < ${#w[@]}; i++)); do
    case "${w[i]}" in
      # A flag, a relative remote or a redirect: a plain name is no help.
      [-.]*|*'>'*) plain="$plain ${w[i]}" ;;
      :*[\$\`Q*?[]*) plain="$plain :x" ;;
      *[\$\`Q*?[]*) plain="$plain x" ;;
      *) plain="$plain ${w[i]}" ;;
    esac
  done
  push_delete_only "$plain" && ! heavy_match "$plain"
}

block_heavy() {  # block_heavy <main root> <segment> [<unresolved word>]
  local root="$1" target="$ISO_PATH" candidates="" listed=0 list where hint=""
  # The block stays; the reason says what to write instead (#1000, #1001).
  if delete_literal_ok "$2"; then
    hint="A push that only deletes remote branches is allowed here when the remote and every branch name are written literally, without variables, globs or quotes. Several names fit in one command: git push origin --delete one two

"
  elif [ -n "${3:-}" ]; then
    hint="The guard could not follow the path $3, so it judges the command from the directory before it. It does not work out loop variables or substitutions. Write literal paths, one command per directory: cd <path> && <command>

"
  fi
  # Name the worktree if we can: recorded path first, then a lone linked
  # worktree. Not when the recorded one is gone (#622): a lone worktree left
  # then is another session's.
  if [ -z "$target" ] && [ -z "$ISO_GONE_PATH" ] \
      && list=$(git -C "$root" worktree list --porcelain 2>/dev/null); then
    listed=1
    candidates=$(awk '/^worktree /{print $2}' <<< "$list" | grep -v "^${root}$" || printf '')
    if [ "$(printf '%s\n' "$candidates" | grep -c .)" = "1" ]; then
      target="$candidates"
    fi
  fi

  if [ -n "$target" ]; then
    where="Run it in the session's worktree instead:
  cd $target"
  elif [ -n "$ISO_GONE_PATH" ]; then
    where="The session's worktree $ISO_GONE_PATH no longer exists. The session stays in worktree mode: create a new worktree and run it there (the procedure below says how)."
  elif [ "$listed" = 1 ] && [ -z "$candidates" ]; then
    where="No worktree path was recorded for this session, and no linked worktree exists. The session stays in worktree mode: create a new worktree and run it there (the procedure below says how)."
  else
    where="Run it in the session's worktree instead (see \`git worktree list\`); no worktree path was recorded for this session."
  fi

  pretool_deny "BLOCKED: this session chose WORKTREE isolation, but this command is about to run in the main checkout.

$hint$where

Blocked: ${2:0:160}

If the main checkout really is the right place (refreshing the symlinked node_modules, for example), re-run it prefixed with MYSPEC_ALLOW_MAIN_CHECKOUT=1.

Full procedure: $(procedure_doc "$root")"
}

# heavy_patterns <main root> -> sets HEAVY to that checkout's
# isolation.blockInMain minus isolation.ignoreBlockInMain, read once per root,
# and HEAVY_DEFAULT[i] to 1 when HEAVY[i] is one of the schema's defaults
# (myspec-config.schema.json, beside the reader). HEAVY holds what bash can
# match (ere_for_bash), HEAVY_GREP an `-e <entry>` pair for each other entry.
# The reader's notes go to stderr. When the reader fails (a partial install)
# there is no list: the first such command of the session is denied with the
# reader's error, recorded as a `notice` event, and later ones pass, as the
# Stop gate blocks once on a missing lib rather than guess.
HEAVY_ROOT=""
HEAVY=()
HEAVY_DEFAULT=()
HEAVY_GREP=()
heavy_patterns() {
  local p schema="$HOOK_LIB/myspec-config.schema.json"
  [ "$1" != "$HEAVY_ROOT" ] || return 0
  HEAVY_ROOT="$1"
  HEAVY=()
  HEAVY_DEFAULT=()
  HEAVY_GREP=()
  [ -f "$schema" ] || schema=/dev/null
  if ! read_setting isolation "$1"; then
    [ -z "$SETTING_NOTES" ] || printf 'guard-worktree-context: %s\n' "$SETTING_NOTES" >&2
    if [ -n "$SESSION_ID" ] && [ "$(session_notice_count "$1" "$SESSION_ID" guard-settings)" = 0 ] \
        && session_append "$1" "$SESSION_ID" notice what=guard-settings; then
      pretool_deny "myspec lib missing, run /myspec:update. The settings reader (lib/myspec-config.sh) could not read isolation.blockInMain, so this session's worktree guard cannot tell which commands to keep out of the main checkout: ${SETTING_NOTES:-no reason given}. This command is denied once; later ones are not checked until the install is repaired."
    fi
    return 0
  fi
  [ -z "$SETTING_NOTES" ] || printf 'guard-worktree-context: %s\n' "$SETTING_NOTES" >&2
  # One line per entry: 1 or 0 (a schema default or not), a tab, the
  # pattern; then x, a tab, and each ignoreBlockInMain entry that names no
  # blockInMain entry (it drops nothing: a typo, or a changed default).
  while IFS= read -r p; do
    [ -n "${p#?$'\t'}" ] || continue
    case "$p" in
      x*) printf 'guard-worktree-context: isolation.ignoreBlockInMain entry matches no isolation.blockInMain entry, so it drops nothing: %s\n' "${p#?$'\t'}" >&2 ;;
      *)
        # An entry grep rejects matched nothing: name it once and drop it,
        # so that it cannot fail the one grep of the others.
        if ere_for_bash "${p#?$'\t'}"; then
          HEAVY+=("$ERE_BASH")
          HEAVY_DEFAULT+=("${p%%$'\t'*}")
        elif grep -qE -- "${p#?$'\t'}" <<< "" 2>/dev/null || [ $? -ne 2 ]; then
          HEAVY_GREP+=(-e "${p#?$'\t'}")
        else
          printf 'guard-worktree-context: isolation.blockInMain entry is no valid extended regex, so it blocks nothing: %s\n' "${p#?$'\t'}" >&2
        fi ;;
    esac
  done < <(isolation_block_entries "$SETTING" "$schema")
}

# ere_for_bash <ERE> -> sets ERE_BASH to the ERE for bash's own `[[ =~ ]]`,
# which spares a grep per pattern per segment (#524), with GNU grep's `\s`
# `\S` `\w` `\W` outside a bracket expression rewritten as POSIX classes,
# since the macOS regex library lacks them. Fails when only grep runs the
# entry as the project wrote it: another backslash before a letter, digit,
# `<` or `>` (`\b`, `\<`, a back-reference), or an ERE this platform's
# regcomp rejects while grep may read it (`a{1`, a leading `*`) or report it
# (`^npm[`).
ERE_BASH=""
ere_for_bash() {
  local re="$1" c n rest tail i=0
  ERE_BASH=""
  case "$re" in
    *\\*) ;;
    *) ERE_BASH="$re"; i=${#re} ;;
  esac
  while [ "$i" -lt "${#re}" ]; do
    c=${re:i:1}
    i=$((i + 1))
    case "$c" in
      \\)
        n=${re:i:1}
        i=$((i + 1))
        case "$n" in
          s) ERE_BASH="${ERE_BASH}[[:space:]]" ;;
          S) ERE_BASH="${ERE_BASH}[^[:space:]]" ;;
          w) ERE_BASH="${ERE_BASH}[[:alnum:]_]" ;;
          W) ERE_BASH="${ERE_BASH}[^[:alnum:]_]" ;;
          [A-Za-z0-9\<\>]) return 1 ;;
          *) ERE_BASH="$ERE_BASH\\$n" ;;
        esac ;;
      '[')
        # A bracket expression, copied as is: a backslash is literal in it,
        # a leading `]` (after an optional `^`) is a member, and `[:`, `[.`
        # and `[=` run to their own closing pair.
        ERE_BASH="${ERE_BASH}["
        [ "${re:i:1}" != '^' ] || { ERE_BASH="$ERE_BASH^"; i=$((i + 1)); }
        [ "${re:i:1}" != ']' ] || { ERE_BASH="$ERE_BASH]"; i=$((i + 1)); }
        while [ "$i" -lt "${#re}" ]; do
          c=${re:i:1}
          i=$((i + 1))
          ERE_BASH="$ERE_BASH$c"
          [ "$c" != ']' ] || break
          n=${re:i:1}
          case "$c$n" in
            '[:' | '[.' | '[=')
              rest=${re:i+1}
              tail=${rest#*"$n]"}
              [ "$tail" != "$rest" ] || return 1
              ERE_BASH="$ERE_BASH$n${rest:0:${#rest}-${#tail}}"
              i=$((i + 1 + ${#rest} - ${#tail})) ;;
          esac
        done ;;
      *) ERE_BASH="$ERE_BASH$c" ;;
    esac
  done
  # Status 2: this platform's regcomp rejects the ERE.
  c=0
  # shellcheck disable=SC2319 # the status of `[[ =~ ]]` is the one wanted
  [[ "" =~ $ERE_BASH ]] || c=$?
  [ "$c" != 2 ]
}

# heavy_match <segment> -> 0 when an entry of HEAVY matches the segment, the
# dry-run and delete-only push carve-outs excepted for the default entries, or one grep finds an
# entry of HEAVY_GREP in it (a project's own: no carve-out).
heavy_match() {
  local i
  for ((i = 0; i < ${#HEAVY[@]}; i++)); do
    [[ "$1" =~ ${HEAVY[i]} ]] || continue
    if [ "${HEAVY_DEFAULT[i]}" = 1 ] \
        && { [[ "$1" =~ $HEAVY_CARVE_OUT ]] || push_delete_only "$1"; }; then
      continue
    fi
    return 0
  done
  [ "${#HEAVY_GREP[@]}" -gt 0 ] && grep -qE "${HEAVY_GREP[@]}" <<< "$1"
}

matches_any() {  # matches_any <segment> <pattern>...
  local segment="$1" pattern
  shift
  for pattern in "$@"; do
    if [[ "$segment" =~ $pattern ]]; then
      return 0
    fi
  done
  return 1
}

# A `git -C <dir>` into a directory an earlier segment creates (#372). `cd`
# needs only the `&&` chain (cd_link), because a cd that fails stops it. A
# `git -C` names its directory afresh, so what runs between the creation and
# the use could turn a new worktree back into a plain directory of the main
# checkout. C_MADE holds the CD_MADE entries a `git -C` may follow: those of a
# creation with no `|` or `||` link in front of it and no `!` (WT_LINK_OK).
# It is emptied with CD_MADE at the end of the chain, and by any segment in
# between that is not a creation, a cd, a git command whose final -C is a
# created directory (`git worktree` excepted), a redirect's tail, or
# read-only (c_read_only). A variable or substituted path is never followed.
# C_NEW_WT is the -C counterpart of CD_NEW_WT, kept apart so that forgetting
# what a -C entered never drops what a cd entered.
C_MADE=()
C_NEW_WT=()    # the created worktrees a `git -C` entered
C_KEEP=0       # walk, per segment: 1 when the segment cannot empty C_MADE

# c_forget -> empties C_MADE and C_NEW_WT, so a later classify reads a
# directory a -C names as it is.
c_forget() {
  C_MADE=() C_NEW_WT=() CLS_KEY=""
}

# c_read_only <normalized segment> -> 0 for read_only_cmd with no output
# redirect but to /dev/null (`echo … > new/.git` rewrites a worktree). A
# trailing `>` is the first half of `2>&1`.
c_read_only() {
  c_no_write "$1" && read_only_cmd "$1"
}

# c_no_write <segment> -> 0 when it redirects output nowhere but /dev/null.
# Also run on a redirect's tail segment (the `> f` of `&> f`), which is
# never a command of its own but still writes.
c_no_write() {
  local s="${1%>}"
  s="${s//>>\/dev\/null/}"
  s="${s//>\/dev\/null/}"
  case "$s" in *'>'*) return 1 ;; esac
}

# c_glue_no_write <tail segment> -> c_no_write, and the tail's first word is
# a descriptor (`1` of 2>&1, `-`), not the file `>& f` writes to.
c_glue_no_write() {
  local first="${1%%[[:space:]]*}"
  case "$first" in
    [0-9]|[0-9][0-9]|[0-9]-|-|/dev/null|">"*) ;;
    *) return 1 ;;
  esac
  c_no_write "$1"
}

# git_c_target_to <var> <base> <word> -> the directory `git -C <word>` from
# <base> enters: an existing one physically, else cd_target_to with C_MADE as
# the record of created directories and C_NEW_WT for the worktrees it enters.
git_c_target_to() {
  local _gc_p _gc_rc=0
  local -a _gc_made _gc_wt
  CD_LEXICAL=0
  cd_word_to _gc_p "$2" "$3" || return 1
  if _gc_p=$(cd "$_gc_p" 2>/dev/null && pwd -P); then
    printf -v "$1" '%s' "$_gc_p"
    return 0
  fi
  [ "${#C_MADE[@]}" -gt 0 ] || return 1
  # Only a directory a creation names: git fails on any other missing one.
  local CD_OPAQUE=1
  _gc_made=(${CD_MADE[@]+"${CD_MADE[@]}"})
  _gc_wt=(${CD_NEW_WT[@]+"${CD_NEW_WT[@]}"})
  CD_MADE=("${C_MADE[@]}")
  CD_NEW_WT=(${C_NEW_WT[@]+"${C_NEW_WT[@]}"})
  cd_target_to "$1" "$2" "$3" || _gc_rc=1
  # `new/..` lands where a directory exists: not a created one.
  [ "$_gc_rc" = 1 ] || [ ! -d "${!1}" ] || CD_LEXICAL=0
  C_NEW_WT=(${CD_NEW_WT[@]+"${CD_NEW_WT[@]}"})
  CD_MADE=(${_gc_made[@]+"${_gc_made[@]}"})
  CD_NEW_WT=(${_gc_wt[@]+"${_gc_wt[@]}"})
  return "$_gc_rc"
}

# branch_op_verdict <normalized segment> <main root> <unresolved word> -> the
# gate A block reason for a branch mutation on the main checkout, or nothing.
branch_op_verdict() {
  local segment="$1" root="$2" why shown
  # Printed as typed: the scan encodes the braces of @{u} (braces_to).
  decode_word_to shown "${segment:0:200}"
  if [ -z "$3" ] && own_upstream "$segment" "$root"; then
    session_mode "$root"
    if [ "$ISO_MODE" = develop ]; then
      protected_checkout "$root" || return 0
      printf 'BLOCKED: this pull or merge only brings the own upstream of the current branch into it, but it runs on %s, which is protected. %s Blocked: %s' \
        "$PROTECTED_HEAD" "$(main_route "$root" "$shown" 'If the main checkout really should be updated here')" "$shown"
      return 0
    fi
    why="this session has not chosen develop isolation for this checkout"
    # shellcheck disable=SC2016 # literal backticks: the message quotes a command
    printf 'BLOCKED: this pull or merge only brings the own upstream of the current branch into it, but %s. If the main checkout really should be updated here, ask the user to run the command themselves with the `!` prefix (`! %s`). Otherwise do the work in a linked worktree (procedure: %s). Blocked: %s' \
      "$why" "$shown" "$(procedure_doc "$root")" "$shown"
    return 0
  fi
  if [ -n "$3" ]; then
    printf 'BLOCKED: the guard could not resolve the path %s, so it judges this branch-mutating git command as run on the main checkout. A variable resolves only when the same command assigns it earlier, once, as NAME=value with a literal value or one built from such variables, and uses it outside single quotes. Otherwise use a literal path for git -C, --git-dir or cd. Blocked: %s' \
      "$3" "$shown"
    return 0
  fi
  # shellcheck disable=SC2016 # literal backticks: the message quotes a command
  printf 'BLOCKED: Branch-mutating git commands are not allowed on the main checkout. %s If you need to restore a file, use `git restore <file>` not `git checkout`. Blocked: %s' \
    "$(main_route "$root" "$shown")" "$shown"
}

# check_segment <normalized segment> <dir> <git-dir> [<unresolved word>] —
# applies both gates. <unresolved word> is the variable path the segment's
# directory could not be resolved from (#445), if any.
check_segment() {
  local segment="$1" dir="$2" gitdir="$3" unres="${4:-}" verdict
  # The scan cuts a substitution off its word: name it in the messages.
  case "$unres" in *'$') unres="$unres(...)" ;; esac

  note_segment "$segment" "$dir"
  if [ "$WT_GLUE" = 1 ]; then
    c_glue_no_write "$segment" || c_forget
  elif [ "$C_KEEP" = 0 ]; then
    c_read_only "$segment" || c_forget
  fi

  if [ "$ALLOW_BRANCH_OPS" = 0 ]; then
    if matches_any "$segment" "${BRANCH_PATTERNS[@]}" \
        && ! [[ "$segment" =~ $BRANCH_CARVE_OUT ]]; then
      classify "$dir" "$gitdir"
      if [ -n "$CLS_ROOT" ]; then
        verdict=$(branch_op_verdict "$segment" "$CLS_ROOT" "$unres")
        [ -z "$verdict" ] || pretool_deny "$verdict"
      fi
    fi

    if [[ "$segment" =~ ^git[[:space:]]+branch[[:space:]] ]]; then
      classify "$dir" "$gitdir"
      if [ -n "$CLS_ROOT" ]; then
        verdict=$(branch_verdict "$segment" "$CLS_ROOT")
        [ -z "$verdict" ] || pretool_deny "$verdict"
      fi
    fi
  fi

  [ "$ALLOW_MAIN_CHECKOUT" = 0 ] || return 0
  [ -n "$segment" ] || return 0

  classify "$dir" "$gitdir"
  [ -n "$CLS_ROOT" ] || return 0
  session_mode "$CLS_ROOT"
  [ "$ISO_MODE" = "worktree" ] || return 0

  heavy_patterns "$CLS_ROOT"
  if heavy_match "$segment"; then
    block_heavy "$CLS_ROOT" "$segment" "$unres"
  fi
}

# join_words <start> <word>... -> words from index <start> joined by spaces.
join_words() {
  local start="$1" out="" i=0 w
  shift
  for w in "$@"; do
    if [ "$i" -ge "$start" ]; then
      out="${out:+$out }$w"
    fi
    i=$((i + 1))
  done
  printf '%s' "$out"
}

# --- gate C: the files the command writes ------------------------------------

# Each named target as a Write of that file, judged by the Write|Edit hook
# itself: one rule for both tools, and its block message carries the ask.
ISO_HOOK="${BASH_SOURCE[0]%/*}/require-isolation-decision.sh"
C_SEEN=$'\n'

# gate_c <command> <dir> — blocks (and exits) on the first target the hook
# denies. walk calls it for the command and for every `bash -c` / `eval`
# payload, each from the directory it starts in. Cost: the hook runs once per
# distinct target, and not at all when the session's answer lets every one
# through.
gate_c() {
  local target verdict hint reply decision
  declare -F bash_write_targets >/dev/null && [ -f "$ISO_HOOK" ] && [ -n "$SESSION_ID" ] || return 0
  # The scanner's globals, per command scanned.
  COMMAND="$1" SCAN_PLAIN="" SCAN_KEEP="" SCAN_FAILED=0
  # A directory the command creates before it cds there does not exist yet
  # (cd_target_to); its existing prefix is already physical.
  BASE_DIR=$(physical_dir "$2") || BASE_DIR="$2"
  # The scans walk already made of this very command.
  if [ $# -ge 4 ] && [ -n "$3" ]; then SCAN_PLAIN="$3" SCAN_KEEP="$4"; fi
  bash_may_write || return 0
  # develop lets every write through, as the hook would. In worktree mode
  # MYSPEC_ALLOW_MAIN_CHECKOUT=1, gate B's advertised escape, lifts the same
  # block here; it never skips the first question.
  if checkout_facts "$BASE_DIR" && [ -n "$CF_MAIN" ]; then
    session_mode "$CF_MAIN"
    case "$ISO_MODE" in
      develop) return 0 ;;
      worktree) [ "$ALLOW_MAIN_CHECKOUT" = 0 ] || return 0 ;;
    esac
  fi
  scan_command
  while IFS= read -r target; do
    case "$target" in ''|cd:*) continue ;; esac
    # A subagent's cd does not carry over to its next Bash call (only the
    # main session's does), so its relative path often lands in the main
    # checkout when it meant its worktree (#572). The block says so first.
    hint=""
    case "$target" in
      rel:*)
        target="${target#rel:}"
        [ -z "$AGENT_ID" ] || hint="This relative path resolved into the main checkout: $target. A subagent's cd does not carry over to its next Bash call. If you meant your worktree, use an absolute path inside it, or run \`cd <worktree> && <command>\` in one call.

"
        ;;
      unk:*)
        # A cd the scan could not resolve came first (#623): judged from where
        # the command stood before it, and the block says so.
        target="${target#unk:}"
        hint="This relative path follows a cd the guard could not resolve, so it was judged from the directory before that cd: $target. Use an absolute path, a literal cd, or a variable assigned earlier in the same command as NAME=value (not in a subshell, pipeline or loop).

"
        ;;
      lost:*)
        # A cd into a directory that does not exist yet came first (#919).
        target="${target#lost:}"
        hint="This relative path follows a cd into a directory that does not exist yet. If that cd fails, the path is this one, so it was judged as such: $target. If you meant the new directory, use absolute paths, or start the command with \`mkdir -p <dir> && cd <dir> || exit 1\`.

"
        ;;
    esac
    case "$C_SEEN" in *$'\n'"$target"$'\n'*) continue ;; esac
    C_SEEN="$C_SEEN$target"$'\n'
    # The isolation hook replies with a deny or nothing; built and read
    # without jq when node reads JSON (json_tool, #830).
    reply=$(printf '{"tool_name": "Write", "tool_input": {"file_path": %s}, "cwd": %s, "session_id": %s, "prompt_id": %s, "agent_id": %s}' \
        "$(json_str "$target")" "$(json_str "$2")" "$(json_str "$SESSION_ID")" "$(json_str "$PROMPT_ID")" "$(json_str "$AGENT_ID")" \
      | bash "$ISO_HOOK" 2>/dev/null) || reply=""
    payload_parse "$reply" decision=.hookSpecificOutput.permissionDecision \
      verdict=.hookSpecificOutput.permissionDecisionReason
    [ "$decision" = deny ] || verdict=""
    [ -z "$verdict" ] || pretool_deny "${hint}Bash write to $target, judged as a Write of that file:

$verdict"
  done < <(SCAN_MARK_REL=$(physical_dir "$START_DIR" 2>/dev/null) bash_write_targets)
}

# GONE: the paths earlier segments remove (#404): the operands of `rm`,
# `rmdir`, a `mv` source, the path of `git worktree remove` and the source of
# `git worktree move`, absolute and physical; for a removed `.git`, the
# directory holding it (#408). They count for the whole command, whatever
# the links: a removal that runs makes the path something
# the hook did not see. A worktree or directory a removed path held stops
# counting as created or linked; a `git worktree add` of the same path counts
# again. A variable or substituted operand is not followed, and neither is a
# path whose parent is in no checkout (note_gone).
GONE=()
# READDED: paths a `git worktree add` creates after an earlier segment removed
# them or a directory above them (note_readded).
READDED=()

# note_gone <dir> <decoded word>... -> adds each literal path word to GONE.
note_gone() {
  local dir="$1" w p e
  local -a keep
  shift
  for w in "$@"; do
    [ -n "$w" ] || continue
    cd_word_to p "$dir" "$w" || continue
    # rm and mv act on a symlink itself, not its target.
    if [ -d "$p" ] && [ ! -L "${p%/}" ]; then p=$(cd "$p" 2>/dev/null && pwd -P) || continue
    else norm_path_to p "${p%/}"; p=$(physical_path "$p") || continue; fi
    # Judged by its parent only where that is no laxer: the parent lies in a
    # checkout. A main checkout root, or a directory holding one, is skipped,
    # so a removal that fails (`rm` without -r, then `;`) cannot free it.
    checkout_facts "${p%/*}" || continue
    # Without its .git a worktree is a plain directory of what holds it (#408).
    case "$p" in */.git) p="${p%/.git}" ;; esac
    GONE+=("$p")
    keep=()
    for e in ${READDED[@]+"${READDED[@]}"}; do
      case "$e/" in "$p/"*) ;; *) keep+=("$e") ;; esac
    done
    READDED=(${keep[@]+"${keep[@]}"})
    keep=()
    for e in ${CD_NEW_WT[@]+"${CD_NEW_WT[@]}"}; do
      case "$e/" in "$p/"*) ;; *) keep+=("$e") ;; esac
    done
    CD_NEW_WT=(${keep[@]+"${keep[@]}"})
    keep=()
    for e in ${C_NEW_WT[@]+"${C_NEW_WT[@]}"}; do
      case "$e/" in "$p/"*) ;; *) keep+=("$e") ;; esac
    done
    C_NEW_WT=(${keep[@]+"${keep[@]}"})
    # A removed worktree path stays creatable (cd follows it) but not linked.
    keep=()
    for e in ${CD_MADE[@]+"${CD_MADE[@]}"}; do
      case "${e#w:}/" in "$p/"*) keep+=("p:${e#?:}") ;; *) keep+=("$e") ;; esac
    done
    CD_MADE=(${keep[@]+"${keep[@]}"})
    keep=()
    for e in ${C_MADE[@]+"${C_MADE[@]}"}; do
      case "${e#w:}/" in "$p/"*) keep+=("p:${e#?:}") ;; *) keep+=("$e") ;; esac
    done
    C_MADE=(${keep[@]+"${keep[@]}"})
  done
  CLS_KEY=""
}

# note_removal <dir> <encoded word>... -> note_gone over the paths a segment
# (its words from the command on) removes.
note_removal() {
  local dir="$1" w opts=1 sub=""
  local -a ops=()
  shift
  for w in "$@"; do
    decode_word_to w "$w"
    case "$w" in [0-9]'>'*|'>'*|'<'*|[0-9]'<'*|'&>'*) continue ;; esac
    if [ "$opts" = 1 ]; then
      case "$w" in --) opts=0; continue ;; -*) continue ;; esac
    fi
    ops+=("$w")
  done
  [ "${#ops[@]}" -gt 0 ] || return 0
  case "${ops[0]##*/}" in
    rm|rmdir|unlink) [ "${#ops[@]}" -lt 2 ] || note_gone "$dir" "${ops[@]:1}" ;;
    mv) [ "${#ops[@]}" -gt 2 ] && note_gone "$dir" "${ops[@]:1:${#ops[@]}-2}" ;;
    git)
      case "${ops[1]:-} ${ops[2]:-}" in
        'worktree remove'|'worktree move') [ -n "${ops[3]:-}" ] && note_gone "$dir" "${ops[3]}" ;;
      esac ;;
  esac
  return 0
}

# note_readded <dir> <encoded word>... -> drops from GONE the path a
# `git worktree add` (its words from git on) creates again.
note_readded() {
  local n="${#CD_MADE[@]}" e p
  local -a keep=()
  note_made "$@"
  [ "${#CD_MADE[@]}" -gt "$n" ] || return 0
  e="${CD_MADE[n]}"
  p=$(physical_path "${e#?:}") || return 0
  for e in ${GONE[@]+"${GONE[@]}"}; do
    [ "$e" = "$p" ] || keep+=("$e")
  done
  GONE=(${keep[@]+"${keep[@]}"})
  READDED+=("$p")
  CD_MADE=("${CD_MADE[@]:0:n}")
  CLS_KEY=""
}

# note_made <dir> <encoded word>... -> cd_note_made over the decoded words.
note_made() {
  local dir="$1" w
  local -a d=()
  shift
  for w in "$@"; do
    decode_word_to w "$w"
    d+=("$w")
  done
  cd_note_made "$dir" ${d[@]+"${d[@]}"}
}

# c_note_made <count before> -> copies the CD_MADE entries the segment just
# added to C_MADE when its links allow (WT_LINK_OK), and keeps C_MADE through
# the segment: a creation does not change what another directory is.
c_note_made() {
  local i="$1"
  C_KEEP=1
  [ "$WT_LINK_OK" = 1 ] || return 0
  while [ "$i" -lt "${#CD_MADE[@]}" ]; do
    C_MADE+=("${CD_MADE[i]}")
    i=$((i + 1))
  done
}

# scan_failed <command> <dir> — walk's scan of <command> failed (#883): no
# segments, so no telling what runs where. The raw text is judged instead,
# and only a command that could reach a gate is blocked, unless that gate's
# escape is on: words of a branch operation (gate A); in a worktree-mode
# session, anything run in the main checkout or that may move there (gate
# B); a redirect or write verb when the session has no decision (gate C).
# Any other command runs, as before: a broken awk must not stop `ls | head`.
SF_GIT_RE='(^|[^[:alnum:]_.-])git([^[:alnum:]_.-]|$)'
SF_BRANCH_RE='(^|[^[:alnum:]_-])(checkout|switch|merge|rebase|pull|branch)([^[:alnum:]_-]|$)'
SF_GH_RE='(^|[^[:alnum:]_.-])gh[[:space:]](.*[[:space:]])?(checkout|co)([^[:alnum:]_-]|$)'
SF_MOVE_RE='(^|[^[:alnum:]_-])(cd|pushd)([^[:alnum:]_-]|$)|(^|[[:space:]])(-C|--git-dir)|GIT_DIR='
SF_WRITE_RE='>|(^|[^[:alnum:]_.-])(sed|perl|tee|mv|cp|rsync|install|patch|rm|touch|ln|truncate|dd)([^[:alnum:]_-]|$)'
scan_failed() {
  local cmd="$1" why="" main=0
  ISO_MODE=""
  if checkout_facts "$2" && [ -n "$CF_MAIN" ]; then
    [ "$CF_LINKED" = 1 ] || [ "$CF_SUBMODULE" = 1 ] || main=1
    session_mode "$CF_MAIN"
  fi
  [[ ! "$cmd" =~ $SF_MOVE_RE ]] || main=1
  if [ "$ALLOW_BRANCH_OPS" = 0 ] && { [[ "$cmd" =~ $SF_GH_RE ]] || { [[ "$cmd" =~ $SF_GIT_RE ]] && [[ "$cmd" =~ $SF_BRANCH_RE ]]; }; }; then
    why="it may change a branch"
  elif [ "$ISO_MODE" = worktree ] && [ "$main" = 1 ] && [ "$ALLOW_MAIN_CHECKOUT" = 0 ]; then
    why="this session chose WORKTREE isolation and the command may run in the main checkout"
  elif [ -z "$ISO_MODE" ] && [ -n "$SESSION_ID" ] && [ -f "$ISO_HOOK" ] && [[ "$cmd" =~ $SF_WRITE_RE ]]; then
    why="it may write a file and this session has no work-isolation decision yet"
  fi
  [ -z "$why" ] || pretool_deny "BLOCKED: the worktree guard could not read this command, and $why. Its scanner (lib/command-scan.sh, an awk script) failed, so the guard cannot tell which commands run where. Most often the quotes or \$( ) substitutions nest deeper than this system's awk can follow. Write the command with less nesting, for example put an inner result in a variable first, or run it as several Bash calls."
}

# walk <command> <start dir> <depth> — checks every segment of <command>.
# Blocks (and exits) on the first offending segment; returns when clean.
walk() {
  local cmd="$1" dir="$2" depth="$3" start="$2" unres="${4:-}" scan
  local -a seps segs_s segs_r sw rw stack helds ustack assigns
  local line i k n j c w sub gdir gitdir norm payload held="" last_cd="" CD_UNTIL=0 CD_UNTIL_OF="" chain="" link esc=0
  local made clex envgd inh gd_export gunres vun blk=0 kw=0 prevasg=0
  local saved_wt="$REMOVED_WT"
  local wplain wkeep

  braces_to scan "$cmd"

  if ! scan_both_to wplain wkeep "$scan"; then
    scan_failed "$cmd" "$dir"
    return 0
  fi
  k=0
  while IFS= read -r line; do
    seps[k]="${line%%$'\t'*}"
    segs_s[k]="${line#*$'\t'}"
    k=$((k + 1))
  done < <(printf "%s" "$wplain${wplain:+$'\n'}")
  n=$k
  k=0
  while IFS= read -r line; do
    segs_r[k]="${line#*$'\t'}"
    k=$((k + 1))
  done < <(printf "%s" "$wkeep${wkeep:+$'\n'}")
  # A backslash in a removal's text: the scanner blanked it, so the path it
  # reads is not the one git gets (note_segment).
  # shellcheck disable=SC1003 # an ERE: the backslashes are literal
  if [[ "$cmd" == *worktree* ]] \
      && grep -qE 'worktree[[:space:]\\]+remove[^;&|()]*\\' <<< "$cmd"; then esc=1; fi
  # `$(` leaves its `$` on the word it cuts, which keeps the word unresolved.
  # An opening backtick leaves nothing: `cd `...`` would read as `cd`, $HOME
  # (#1018). Add the `$`.
  c=0
  for ((k = 1; k < n; k++)); do
    [ "${seps[k]}" = '`' ] || continue
    c=$((1 - c))
    [ "$c" = 1 ] || continue
    segs_s[k-1]="${segs_s[k-1]}\$"
    segs_r[k-1]="${segs_r[k-1]:-}\$"
  done
  # A git dir or `git -C` directory substituted into a word
  # (`GIT_DIR=$(...)/.git git switch`, `git -C $(...) switch`) splits that
  # word across segments: the git before the substitution is seen with no
  # command, the one after it with no git dir, or not as git at all. Glue the
  # word's head onto the segment after the closing link, with a `$(...)` that
  # keeps the value unresolvable (#407, #1018), and without its quote marks: a
  # branch name after it is not a quoted one (WT_QUOTED).
  for ((k = 0; k + 1 < n; k++)); do
    case "${seps[k+1]}" in
      '(') [[ "${segs_s[k]}" == *'$' ]] || continue ;;
      '`') ;;
      *) continue ;;
    esac
    [[ "${segs_s[k]}" =~ (^|[[:space:]])(GIT_DIR=|--git-dir=|--git-dir[[:space:]]+)[^[:space:]]*$ ]] \
      || [[ "${segs_s[k]}" =~ (^|[[:space:]/])git[[:space:]](.*[[:space:]])?-C[[:space:]]+[^[:space:]]*$ ]] || continue
    c=0
    for ((j = k + 1; j < n; j++)); do
      case "${seps[k+1]}${seps[j]}" in
        '((') c=$((c + 1)) ;;
        '()') c=$((c - 1)) ;;
        '``') [ "$j" = $((k + 1)) ] && c=1 || c=0 ;;
      esac
      [ "$c" = 0 ] || continue
      segs_s[j]="${segs_s[k]}(...)${segs_s[j]}"
      line="${segs_r[j]:-}"
      w="${line%%[[:space:]]*}"
      line="${line#"$w"}"
      w="${segs_r[k]:-}(...)$w"
      segs_r[j]="${w//$'\035'/}$line"
      break
    done
  done

  # A payload (`bash -c`) sees what the command around it creates.
  if [ "$depth" = 0 ]; then
    CD_MADE=() CD_NEW_WT=() C_MADE=() C_NEW_WT=() GONE=() READDED=() GIT_DIR_INH="" GD_ALLEXPORT=0 CD_OPAQUE=0
    VAR_NAMES=() VAR_VALS=() VAR_TAINT=$'\n'
  fi
  stack=() helds=() ustack=()
  for ((k = 0; k < n; k++)); do
    link="${seps[k]}"
    case "$link" in
      +|r) ;;
      *) chain="$chain$link" ;;
    esac
    case "${seps[k]}" in
      '(') stack+=("$dir") helds+=("$held") ustack+=("$unres") ;;
      ')')
        if [ "${#stack[@]}" -gt 0 ]; then
          dir="${stack[${#stack[@]}-1]}" held="${helds[${#helds[@]}-1]}"
          unres="${ustack[${#ustack[@]}-1]}"
          unset "stack[${#stack[@]}-1]" "helds[${#helds[@]}-1]" "ustack[${#ustack[@]}-1]"
        fi
        ;;
    esac
    case "${seps[k]}" in
      '('|'{') blk=$((blk + 1)) ;;
      ')'|'}') [ "$blk" = 0 ] || blk=$((blk - 1)) ;;
    esac
    # held: the directory before a cd into a created one, until the `&&`
    # chain ends (cd_link) where the cd may have failed (cd_stands).
    if ! cd_link "${seps[k]}"; then
      c_forget
      if [ -n "$held" ] && ! cd_stands "$k" "$last_cd" "$cmd" segs_s; then dir="$held" held=""; fi
    fi

    sw=()
    rw=()
    read -r -a sw <<< "${segs_s[k]}" || true
    read -r -a rw <<< "${segs_r[k]:-}" || true
    [ "${#sw[@]}" -gt 0 ] || continue
    # vun: 1 when an assignment here runs in this shell whenever the command
    # does (#445): at the top level of the command, not in a group, a
    # compound command, a pipeline or a background job, and linked only by
    # `;`, a newline or `&&` behind another such assignment.
    case "${sw[0]}" in
      'if'|'while'|'until'|'for'|'case'|'select') kw=$((kw + 1)) ;;
      'fi'|'done'|'esac') [ "$kw" = 0 ] || kw=$((kw - 1)) ;;
    esac
    vun=0
    if [ "$depth" = 0 ] && [ "$blk" = 0 ] && [ "$kw" = 0 ] && [ "$link" != r ]; then
      case "$chain" in
        '&&') vun="$prevasg" ;;
        *[!\;n^]*|'') ;;
        *) vun=1 ;;
      esac
      case "${seps[k+1]:-}" in '|'|'&') vun=0 ;; esac
    fi
    prevasg=0
    # A worktree removal carries over only through an unbroken && link; ^ is
    # the start of a payload, which runs where its bash -c / eval segment does.
    WT_GLUE=0 WT_QUOTED=0
    case "${segs_r[k]:-}" in *$'\035'*) WT_QUOTED=1 ;; esac
    if [ "$link" = r ]; then
      WT_GLUE=1
    else
      case "$chain" in '^'|'&&') ;; *) REMOVED_WT=$'\n' ;; esac
      WT_LINK_OK=1
      case "$chain" in *'|'*) WT_LINK_OK=0 ;; esac
      [ "$esc" = 0 ] || WT_LINK_OK=0
      case " ${segs_s[k]} " in *[[:space:]]'!'[[:space:]]*) WT_LINK_OK=0 ;; esac
      chain=""
    fi
    # The two streams split identically by construction; if they ever do not,
    # arguments fall back to their blanked form (unresolvable, never guessed).
    [ "${#rw[@]}" = "${#sw[@]}" ] || rw=("${sw[@]}")

    # Launchers and prefixes that do not change which command runs.
    j=0
    envgd=""
    assigns=()
    while [ "$j" -lt "${#sw[@]}" ]; do
      w="${sw[j]}"
      case "$w" in
        then|do|else|if|elif|while|until|'!'|time|nohup|exec|builtin)
          j=$((j + 1)) ;;
        sudo|doas)
          j=$((j + 1))
          while [ "$j" -lt "${#sw[@]}" ] && [[ "${sw[j]}" == -* ]]; do j=$((j + 1)); done ;;
        env)
          j=$((j + 1))
          while [ "$j" -lt "${#sw[@]}" ]; do
            case "${sw[j]}" in
              -C|--chdir)
                if sub=$(resolve_dir "$dir" "${rw[j+1]:-}"); then dir="$sub"; fi
                j=$((j + 2)) ;;
              -u|--unset|-S|--split-string) j=$((j + 2)) ;;
              -*) j=$((j + 1)) ;;
              *) break ;;
            esac
          done ;;
        command)
          j=$((j + 1))
          # `command -v git` looks git up; it does not run it.
          case "${sw[j]:-}" in
            -v|-V) j="${#sw[@]}" ;;
            -p) j=$((j + 1)) ;;
          esac ;;
        nice)
          j=$((j + 1))
          case "${sw[j]:-}" in
            -n) j=$((j + 2)) ;;
            -*) j=$((j + 1)) ;;
          esac ;;
        timeout|gtimeout|*/timeout|*/gtimeout)
          # Options, then the duration, then the command.
          j=$((j + 1))
          while [ "$j" -lt "${#sw[@]}" ]; do
            case "${sw[j]}" in
              -s|-k|--signal|--kill-after) j=$((j + 2)) ;;
              -*) j=$((j + 1)) ;;
              *) break ;;
            esac
          done
          j=$((j + 1)) ;;
        stdbuf|gstdbuf|caffeinate)
          j=$((j + 1))
          while [ "$j" -lt "${#sw[@]}" ]; do
            case "$w:${sw[j]}" in
              *stdbuf:-[ioe]|*stdbuf:--input|*stdbuf:--output|*stdbuf:--error|caffeinate:-[tw]) j=$((j + 2)) ;;
              *:-*) j=$((j + 1)) ;;
              *) break ;;
            esac
          done ;;
        *)
          if [[ "$w" =~ ^[A-Za-z_][A-Za-z0-9_]*= ]]; then
            case "$w" in GIT_DIR=?*) git_dir_word_to envgd "${rw[j]#GIT_DIR=}" 1 ;; esac
            assigns+=("$j")
            j=$((j + 1))
          else
            break
          fi ;;
      esac
    done
    if [ "$j" -ge "${#sw[@]}" ]; then
      # A bare assignment under `set -a` is exported.
      [ "$GD_ALLEXPORT" = 0 ] || [ -z "$envgd" ] || GIT_DIR_INH="$envgd"
      # A statement of assignments sets shell variables (#445). A value cut
      # off by a substitution (`W=`pwd``) is not the whole value.
      for i in ${assigns[@]+"${assigns[@]}"}; do
        w="${sw[i]%%=*}"
        if [ "$i" = $((${#sw[@]} - 1)) ] && [ $((k + 1)) -lt "$n" ]; then
          case "${seps[k+1]}" in '`'|'(') var_taint "$w"; continue ;; esac
        fi
        if [ "$vun" = 1 ]; then var_assign "$w" "${rw[i]#*=}"; else var_taint "$w"; fi
      done
      prevasg="$vun"
      continue
    fi

    # A command named by a substitution that prints nothing leaves its
    # assignments standing (`W=x $(true)`).
    if [[ "${sw[j]}" == *'$' ]]; then
      for i in ${assigns[@]+"${assigns[@]}"}; do var_taint "${sw[i]%%=*}"; done
    fi
    c="${sw[j]##*/}"
    case "$c" in
      cd|pushd|mkdir) ;;
      git) [ "${sw[j+1]:-} ${sw[j+2]:-}" = "worktree add" ] || CD_OPAQUE=1 ;;
      *) CD_OPAQUE=1 ;;
    esac
    if [ "$c" = set ]; then
      for ((i = j + 1; i < ${#sw[@]}; i++)); do
        case "${sw[i]}" in
          allexport) [ "${sw[i-1]}" = -o ] && GD_ALLEXPORT=1 ;;
          --*) ;;
          -*a*) GD_ALLEXPORT=1 ;;
        esac
      done
    fi
    # `export GIT_DIR=<dir>` (or a bare `export GIT_DIR`) reaches every git
    # after it, and so does `declare -x` / `typeset -x`.
    gd_export=0
    case "$c" in
      export) gd_export=1 ;;
      declare|typeset|local|readonly)
        for ((i = j + 1; i < ${#sw[@]}; i++)); do
          case "${sw[i]}" in --*) ;; -*x*) gd_export=1 ;; esac
        done ;;
    esac
    case "$c" in
      export|declare|typeset|local|readonly)
        # An option may change what the value means (`-n`, `-i`, `-a`).
        for ((i = j + 1; i < ${#sw[@]}; i++)); do
          case "${sw[i]}" in [-+]*) vun=0 ;; esac
        done
        for ((i = j + 1; i < ${#sw[@]}; i++)); do
          if [[ ! "${sw[i]}" =~ ^[A-Za-z_][A-Za-z0-9_]*= ]]; then
            var_words "${rw[i]}"
          elif [ "$vun" = 1 ]; then
            var_assign "${sw[i]%%=*}" "${rw[i]#*=}"
          else
            var_taint "${sw[i]%%=*}"
          fi
        done ;;
      *) var_words "${rw[@]:j}" ;;
    esac
    if [ "$gd_export" = 1 ]; then
      for ((i = j + 1; i < ${#sw[@]}; i++)); do
        case "${sw[i]}" in
          GIT_DIR=?*) git_dir_word_to GIT_DIR_INH "${rw[i]#GIT_DIR=}" 1 ;;
          GIT_DIR) GIT_DIR_INH="$GD_UNKNOWN" ;;
        esac
      done
    fi
    # What the segment creates, for a later cd into it.
    C_KEEP=0
    if [ "$c" = mkdir ]; then
      made="${#CD_MADE[@]}"
      note_made "$dir" "${rw[@]:j}"
      c_note_made "$made"
    fi
    case "$c" in rm|rmdir|unlink|mv) note_removal "$dir" "${rw[@]:j}" ;; esac
    case "$c" in
      cd|pushd)
        j=$((j + 1))
        while [ "$j" -lt "${#sw[@]}" ] && [[ "${sw[j]}" == -?* ]]; do j=$((j + 1)); done
        decode_word_to sub "${rw[j]:-}"
        # A variable assigned earlier (#445); one left unresolved is kept
        # for the block message until a later cd resolves.
        if [[ "$sub" == *'$'* ]] && ! expand_vars_to sub "$sub" "${rw[j]:-}"; then
          unres="$sub"
          continue
        fi
        # `pushd +N` rotates the stack: no literal directory.
        if [[ "$sub" != +* ]] && cd_target_to sub "$dir" "$sub"; then
          [ "$CD_LEXICAL" = 0 ] || [ -n "$held" ] || held="$dir"
          dir="$sub" unres="" last_cd="$k"
        fi
        continue ;;
      bash|sh|zsh|dash|ksh)
        j=$((j + 1))
        payload=""
        while [ "$j" -lt "${#sw[@]}" ] && [[ "${sw[j]}" == -* ]]; do
          case "${sw[j]}" in
            --*) ;;
            -*c*) payload=1 ;;
          esac
          j=$((j + 1))
        done
        if [ -n "$payload" ] && [ "$j" -lt "${#sw[@]}" ] && [ "$depth" -lt "$MAX_DEPTH" ]; then
          # A child shell: what it exports stays in it.
          inh="$GIT_DIR_INH"
          GIT_DIR_INH="${envgd:-$GIT_DIR_INH}"
          walk "$(decode_word "${rw[j]}")" "$dir" $((depth + 1)) "$unres"
          GIT_DIR_INH="$inh"
        else
          REMOVED_WT=$'\n'; c_forget   # a script, or a payload not scanned (#384)
        fi
        continue ;;
      eval)
        if [ "$depth" -lt "$MAX_DEPTH" ]; then
          inh="$GIT_DIR_INH"
          GIT_DIR_INH="${envgd:-$GIT_DIR_INH}"
          walk "$(decode_word "$(join_words $((j + 1)) "${rw[@]}")")" "$dir" $((depth + 1)) "$unres"
          # Only what the payload exports outlives it; the prefix does not.
          [ -z "$envgd" ] || [ "$GIT_DIR_INH" != "$envgd" ] || GIT_DIR_INH="$inh"
        else
          REMOVED_WT=$'\n'; c_forget
        fi
        continue ;;
      git)
        gdir="$dir"
        gitdir="${envgd:-$GIT_DIR_INH}"
        clex=0   # 1 while the last -C entered a created directory
        gunres="$unres"
        UP_PLAIN=1
        [ -z "$gitdir" ] || UP_PLAIN=0
        j=$((j + 1))
        while [ "$j" -lt "${#sw[@]}" ]; do
          case "${sw[j]}" in
            -C)
              decode_word_to sub "${rw[j+1]:-}"
              # git ignores an empty -C; cd_word_to would read it as $HOME.
              if [ -z "$sub" ]; then
                :
              elif [[ "$sub" == *'$'* ]] && ! expand_vars_to sub "$sub" "${rw[j+1]:-}"; then
                gunres="$sub" clex=0
              elif w="$sub" && git_c_target_to sub "$gdir" "$sub"; then
                gdir="$sub" clex="$CD_LEXICAL"
                # An absolute -C does not depend on an unresolved cd before it.
                case "$w" in /*|\~|\~/*) gunres="" ;; esac
              else
                clex=0
              fi
              j=$((j + 2)) ;;
            -c|--namespace|--config-env|--work-tree|--attr-source)
              UP_PLAIN=0
              j=$((j + 2)) ;;
            --git-dir)
              git_dir_word_to gitdir "${rw[j+1]:-}" 1
              UP_PLAIN=0
              j=$((j + 2)) ;;
            --git-dir=*)
              git_dir_word_to gitdir "${rw[j]#--git-dir=}" 0
              UP_PLAIN=0
              j=$((j + 1)) ;;
            -*) UP_PLAIN=0; j=$((j + 1)) ;;
            *) break ;;
          esac
        done
        norm="git $(join_words "$j" "${sw[@]}")"
        norm="${norm% }"
        C_KEEP="$clex"
        # `git worktree` other than add can remove a created worktree.
        if [ "${sw[j]:-}" = worktree ]; then
          C_KEEP=0
          if [ "${sw[j+1]:-}" = add ]; then
            [ "${#GONE[@]}" = 0 ] || note_readded "$gdir" git "${rw[@]:j}"
            made="${#CD_MADE[@]}"
            note_made "$gdir" git "${rw[@]:j}"
            c_note_made "$made"
          else
            note_removal "$gdir" git "${rw[@]:j}"
          fi
        fi
        # A git dir left unresolved by a variable (git_dir_word_to).
        [ "${gitdir:0:1}" != "$GD_UNKNOWN" ] || [ -z "${gitdir:1}" ] || gunres="${gitdir:1}"
        check_segment "$norm" "$gdir" "$gitdir" "$gunres"
        ;;
      gh)
        # As git above: gh by its path, `-R <repo>` in any place and a
        # trailing comment must not hide `gh pr checkout` (`co` is gh's
        # default alias). The git it runs inherits GIT_DIR.
        gitdir="${envgd:-$GIT_DIR_INH}" gunres="$unres" norm=gh
        for ((i = j + 1; i < ${#sw[@]}; i++)); do
          case "${sw[i]}" in
            '#'*) break ;;
            -R|--repo) i=$((i + 1)) ;;
            -R*|--repo=*) ;;
            *) norm="$norm ${sw[i]}" ;;
          esac
        done
        if [[ "$norm" =~ ^gh\ (co|pr\ co|pr\ checkout)(\ .*)?$ ]]; then
          norm="gh pr checkout${BASH_REMATCH[2]}"
        else
          norm="gh $(join_words $((j + 1)) "${sw[@]}")"
        fi
        [ "${gitdir:0:1}" != "$GD_UNKNOWN" ] || [ -z "${gitdir:1}" ] || gunres="${gitdir:1}"
        check_segment "$norm" "$dir" "$gitdir" "$gunres"
        ;;
      make|mvn|mvnw|gradle|gradlew)
        case "$c" in mvnw) c=mvn ;; gradlew) c=gradle ;; esac
        build_dir "$dir" "$c" "${sw[@]:j+1}" -- "${rw[@]:j+1}"
        [ "$BUILD_DRY" = 0 ] || continue
        check_segment "$(join_words "$j" "${sw[@]}")" "$BUILD_DIR" "" "$unres"
        ;;
      *)
        check_segment "$(join_words "$j" "${sw[@]}")" "$dir" "" "$unres"
        ;;
    esac
  done
  # A payload's own removals stay inside it. One that emptied the list (a
  # link, or a command that might check a branch out) leaves it empty.
  if [ "$depth" -gt 0 ] && [ "$REMOVED_WT" != $'\n' ]; then REMOVED_WT="$saved_wt"; fi
  # After gates A and B: a branch or worktree block names the real problem.
  # walk's scans are gate_c's own only when braces_to left the text alone.
  if [ "$scan" = "$cmd" ]; then
    gate_c "$cmd" "$start" "$wplain" "$wkeep"
  else
    gate_c "$cmd" "$start"
  fi
}

# gate_c sets COMMAND to each payload; own_upstream reads the whole command.
TOP_COMMAND="$COMMAND"
walk "$COMMAND" "$START_DIR" 0
exit 0
