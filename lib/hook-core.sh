#!/usr/bin/env bash
# hook-core.sh
# Sourced, never run. The primitives every hook and the worktree libs used to
# copy: payload parsing, physical paths, checkout facts, the state TTL and the
# settings reader. One copy, one test file (lib/tests/hook-core.test.sh). The
# session-state file has its own lib, lib/session-event.sh.
#
# Found the way the hooks find every other lib: under CLAUDE_PLUGIN_ROOT, the
# plugin's installed directory, which the harness exports to every hook the
# plugin's hooks.json declares (since 3.0 nothing is copied into a project's
# .claude/). A hook that cannot find it fails open, as it does without jq.
# A lib run by a skill or by hand sources hook-core.sh beside itself.
# bash 3.2 compatible (macOS /bin/bash). git 2.31 or later
# is recommended: checkout_facts asks `git rev-parse --path-format=absolute`,
# and older git, which echoes the flag back, costs it a second call that
# resolves the relative git dirs itself (README "Installation").
#
# Every function reports through globals (CF_*, SETTING*) that only
# the sourcing scripts read.
# shellcheck disable=SC2034

case "${BASH_SOURCE[0]}" in
  */*) HOOK_LIB=$(cd "${BASH_SOURCE[0]%/*}/" && pwd) ;;
  *) HOOK_LIB=$PWD ;;
esac

# dirname_to <var> <path> / basename_to <var> <path>: dirname(1) and
# basename(1) without the process.
dirname_to() {
  local _dn_p="$2"
  while [ "${_dn_p%/}" != "$_dn_p" ] && [ "$_dn_p" != / ]; do _dn_p="${_dn_p%/}"; done
  case "$_dn_p" in
    */*) _dn_p="${_dn_p%/*}"
      while [ "${_dn_p%/}" != "$_dn_p" ]; do _dn_p="${_dn_p%/}"; done
      [ -n "$_dn_p" ] || _dn_p=/ ;;
    *) _dn_p=. ;;
  esac
  printf -v "$1" "%s" "$_dn_p"
}
basename_to() {
  local _bn_p="$2"
  while [ "${_bn_p%/}" != "$_bn_p" ] && [ "$_bn_p" != / ]; do _bn_p="${_bn_p%/}"; done
  [ "$_bn_p" = / ] || _bn_p="${_bn_p##*/}"
  printf -v "$1" "%s" "$_bn_p"
}

# A session's feature-implement run stays valid this long (8h;
# session_implement_active in lib/session-event.sh). The isolation decision
# has no age limit (#416).
HOOK_DECISION_TTL=28800

# jq expression for payload_parse: the payload's cwd candidates, one per line.
# `cwd` is what Claude Code sends; the tool's own `cwd`/`workdir`
# argument is the fallback.
HOOK_CWDS='[.cwd, .tool_input.cwd, .tool_input.workdir] | map(select(type == "string" and . != "")) | join("\n")'

# glob_regex: the one glob compiler (lib/glob-regex.sh), for the scripts that
# read glob settings.
if [ -f "$HOOK_LIB/glob-regex.sh" ]; then
  # shellcheck source=lib/glob-regex.sh
  . "$HOOK_LIB/glob-regex.sh"
fi

# json_tool -> sets JSON_TOOL to the JSON reader the hooks use: jq, else node
# when it is 18 or later (tool_node_old in lib/tool-check.sh), which runs
# lib/json-read.mjs; else empty, and fails (#830). Checked once per process.
# JSON_LIB_MISSING: when it fails because node is there but a file it needs
# in the lib is not, the "myspec lib missing" message naming them; else "".
JSON_TOOL=""
JSON_LIB_MISSING=""
_JSON_TOOL_SET=""
json_tool() {
  local f re missing=""
  if [ -z "$_JSON_TOOL_SET" ]; then
    _JSON_TOOL_SET=1
    if command -v jq >/dev/null 2>&1; then
      JSON_TOOL=jq
    elif command -v node >/dev/null 2>&1; then
      for f in json-read.mjs tool-check.sh; do
        [ -f "$HOOK_LIB/$f" ] || missing="${missing:+$missing, }$f"
      done
      if [ -n "$missing" ]; then
        # A node older than 18 keeps the hooks off in silence, as
        # tool_node_old would (tool-check.sh may be the missing file).
        re='^v([0-9]+)\.'
        [[ $(node --version 2>/dev/null) =~ $re ]] && [ "${BASH_REMATCH[1]}" -lt 18 ] && return 1
        JSON_LIB_MISSING="myspec lib missing: $missing not found under \${CLAUDE_PLUGIN_ROOT}/lib ($HOOK_LIB). Without jq the hooks read JSON with Node.js through them, so this hook checked nothing. Run /myspec:update, or install jq."
      else
        # shellcheck source=lib/tool-check.sh
        . "$HOOK_LIB/tool-check.sh"
        tool_node_old || JSON_TOOL=node
      fi
    fi
  fi
  [ -n "$JSON_TOOL" ]
}

# json_tool_or_deny -> json_tool, for a PreToolUse hook: when it fails, denies
# with JSON_LIB_MISSING if a lib file is missing, else exits 0 in silence
# (neither jq nor a Node.js 18 or later: the hooks are off).
json_tool_or_deny() {
  json_tool && return 0
  [ -z "$JSON_LIB_MISSING" ] || pretool_deny "$JSON_LIB_MISSING"
  exit 0
}

# json_tool_or_warn -> the same for a hook that cannot deny (PostToolUse
# recording, SessionStart): JSON_LIB_MISSING goes to stderr, as the
# hook-core.sh preamble says it.
json_tool_or_warn() {
  json_tool && return 0
  [ -z "$JSON_LIB_MISSING" ] || printf '%s\n' "$JSON_LIB_MISSING" >&2
  exit 0
}

# payload_parse <json> NAME=<jq expr>... -> sets each NAME to its value, with
# one jq call, or one node call without jq (json_tool). A string is taken as
# is, less trailing newlines (as the per-field `$(jq ...)` calls it replaces
# read it), null or a missing field or a failing expression as empty,
# anything else as compact JSON (`true`, `[...]`). Unparseable input leaves
# every NAME empty. No jq regex: some jq builds lack it, and one failing call
# would empty every field. The node path knows only the forms the hooks
# pass (lib/json-read.mjs); another leaves every NAME empty and names the
# expression on stderr.
# The locals carry a _pp_ prefix so no NAME a caller picks is shadowed.
payload_parse() {
  local _pp_json="$1" _pp_spec _pp_name _pp_prog="" _pp_out
  shift
  for _pp_spec in "$@"; do
    _pp_name="${_pp_spec%%=*}"
    case "$_pp_name" in
      ''|[0-9]*|*[!A-Za-z0-9_]*) echo "hook-core: payload_parse: bad name '$_pp_name'" >&2; return 2 ;;
    esac
    printf -v "$_pp_name" '%s' ""
    _pp_prog="$_pp_prog\"$_pp_name=\" + ([try (${_pp_spec#*=})][0] | _str | @sh),"
  done
  [ -n "$_pp_prog" ] || return 0
  json_tool || return 0
  if [ "$JSON_TOOL" = node ]; then
    _pp_out=$(printf '%s' "$_pp_json" | node "$HOOK_LIB/json-read.mjs" fields "$@") || return 0
  else
    _pp_out=$(printf '%s' "$_pp_json" | jq -r "def _rt: if endswith(\"\\n\") then .[:-1] | _rt else . end; def _str: if type == \"string\" then _rt elif . == null then \"\" else tojson end; ${_pp_prog%,}" 2>/dev/null) || return 0
  fi
  eval "$_pp_out"
}

# json_strings <json> -> each string of a JSON array, one per line; nothing
# for any other value. jq, or node without it (json_tool).
json_strings() {
  json_tool || return 0
  if [ "$JSON_TOOL" = node ]; then
    printf '%s' "$1" | node "$HOOK_LIB/json-read.mjs" strings 2>/dev/null || true
  else
    printf '%s' "$1" | jq -r 'if type == "array" then .[] | strings else empty end' 2>/dev/null || true
  fi
}

# first_dir <candidates, one per line> -> the first that is a directory.
first_dir() {
  local c
  while IFS= read -r c; do
    if [ -n "$c" ] && [ -d "$c" ]; then
      printf '%s\n' "$c"
      return 0
    fi
  done <<< "$1"
  return 1
}

# existing_dir <path> -> the nearest directory at or above <path>.
existing_dir() {
  local d="$1"
  while [ -n "$d" ] && [ "$d" != "/" ] && [ "$d" != "." ] && [ ! -d "$d" ]; do
    dirname_to d "$d"
  done
  [ -d "$d" ] || return 1
  printf '%s\n' "$d"
}

# physical_path <path> [base] -> absolute, every directory above the last
# component resolved physically (symlinks, `..`); the last component is kept
# as named, so a symlinked file is not followed. A relative path is taken from
# <base> (default $PWD). The part below the nearest existing directory is
# appended unresolved: there is nothing on disk to resolve.
physical_path() {
  local p="$1" dir rest phys bn
  case "$p" in
    /*) ;;
    *) p="${2:-$PWD}/$p" ;;
  esac
  dirname_to dir "$p"
  basename_to rest "$p"
  while [ ! -d "$dir" ]; do
    if [ "$dir" = "/" ] || [ "$dir" = "." ]; then
      printf '%s\n' "$p"
      return 0
    fi
    basename_to bn "$dir"
    rest="$bn/$rest"
    dirname_to dir "$dir"
  done
  phys=$(cd "$dir" 2>/dev/null && pwd -P) || return 1
  printf '%s/%s\n' "${phys%/}" "$rest"
}

# physical_dir <dir> -> the directory resolved physically.
physical_dir() {
  (cd "$1" 2>/dev/null && pwd -P)
}

# A literal `cd` into a directory the command creates first (#383). The hooks
# read a command before it runs, so `mkdir -p d && cd d` and
# `git worktree add d && cd d` name a directory that is not there yet.
# cd_note_made records what each segment creates, cd_target_to follows a cd
# into it, and cd_link keeps both inside one `&&` chain. A cd into a missing
# directory nothing creates moves too (#570) while CD_OPAQUE is 0: the rest
# of its `&&` chain runs only if the cd succeeds, so only inside that
# directory. Once a segment ran a command whose effects the scan does not
# model, that path may have become a link into the main checkout (`ln`,
# `mv`, `cp -P`, `tar x`), so the cd is not followed. Neither is one through
# an existing link: its target may be created first. When the chain ends
# (`;`, `||`, ...) the caller returns to the directory before the cd, where
# what follows a failed cd runs, unless the cd surely succeeded (cd_stands).
#
# CD_MADE: "<flag>:<path>" per directory an earlier segment creates, the path
# absolute and normalised (norm_path_to), with flag p when its parents are
# created too (`mkdir -p`), w for `git worktree add` (parents too, and a
# linked worktree), d for a plain `mkdir`. CD_NEW_WT: the directories a cd
# entered that `git worktree add` creates, as cd_target_to printed them. A
# caller resets both once per command it scans.
CD_MADE=()
CD_NEW_WT=()
# CD_OPAQUE: 1 once a segment of the command ran anything but cd, pushd,
# mkdir or `git worktree add`. A caller resets it once per command it scans.
CD_OPAQUE=0
# CD_LEXICAL: 1 when the last cd_target_to followed a missing directory.
CD_LEXICAL=0

# cd_link <link> -> 0 while a segment's link (split_segments' first column in
# lib/command-scan.sh) continues the `&&` chain a creation and a cd into it
# run in: `&&`, the start, a continuation, a redirect's &, a subshell or group
# boundary. Any other link (`;`, a newline, `||`, `|`, `&`) ends the chain:
# CD_MADE is emptied and it returns 1, and the caller drops a directory a cd
# into a created one set, as that cd ran only if the creation did.
cd_link() {
  case "$1" in
    '^'|'&&'|+|r|'('|')'|'{'|'}') return 0 ;;
  esac
  CD_MADE=()
  return 1
}

# cd_stands <k> <last cd> <command> <array> -> 0 when segment <k>'s link
# ends an `&&` chain (cd_link), but the directory the cd in segment <last cd>
# set still holds, as the segment runs only after that cd succeeded (#999): in
# a later pipeline of the cd's own chain, or in a subshell or `$( )` entered
# after the `&&` behind it. <array> names the command's segments, plain scan;
# the caller's `seps` holds their links. The caller keeps CD_UNTIL_OF local
# per command, empty at the start: the scan runs once per cd.
cd_stands() {
  [ -n "$2" ] || return 1
  # By name: passing every segment on each call is quadratic.
  local segs="$4[@]"
  if [ "$CD_UNTIL_OF" != "$2" ]; then
    CD_UNTIL=0 CD_UNTIL_OF="$2"
    cd_until "$2" "$3" "${!segs}" || CD_UNTIL=0
  fi
  [ "$1" -lt "$CD_UNTIL" ]
}
CD_UNTIL=0
CD_UNTIL_OF=""

# cd_until <last cd> <command> <segment>... -> CD_UNTIL, the first segment the
# cd's directory is not sure for. Fails when it is sure for none.
#
# The scan knows links, not grammar, so this holds only for a command made of
# simple commands, `$( )` and subshells, with no cd after that one. A compound
# command, a function, a comment, a `!`, a paren that opens no subshell
# (`${x-(}`, a case pattern), or a command that may hide a cd (popd, eval, a
# quoted or escaped name) turns it off, and so does a `||` in front of the cd,
# which may skip it. A group or a backtick on the cd's level ends it.
cd_until() {
  local cd="$1" cmd="$2" i=0 link depth=0 cdepth="" sure=0 pipe=0 seg prev="" w
  local word='^[[:space:]]*([A-Za-z_][A-Za-z0-9_]*=[^[:space:]]*[[:space:]]+)*([^[:space:]]+)'
  local cdre='(^|[[:space:]])(cd|pushd)([[:space:]]|$)' note='(^|[[:space:]])#'
  # What may follow a redirect's &: its target.
  local tail='^[[:space:]]*>?[[:space:]]*[^[:space:]]*[[:space:]]*$'
  # `\cd`, or a name continued on the next line.
  local esc=$'[\\\\][A-Za-z]|[A-Za-z][\\\\]\n'
  shift 2
  [[ ! "$cmd" =~ $esc ]] || return 1
  for seg in "$@"; do
    # shellcheck disable=SC2154 # the caller's array
    link="${seps[i]}"
    case "$link" in
      '(')
        [[ "$prev" == *'$' || ! "$prev" =~ [^[:space:]] ]] || return 1
        depth=$((depth + 1)) ;;
      ')') depth=$((depth - 1)) ;;
      '||') [ "$i" -gt "$cd" ] || return 1 ;;
    esac
    case "$link" in +|r) ;; '|') pipe=1 ;; *) pipe=0 ;; esac
    if [ -n "$cdepth" ]; then
      case "$link" in
        +|r) ;;
        '&&') [ "$depth" != "$cdepth" ] || sure=1 ;;
        *)
          # The end: before the && behind the cd, out of the cd's subshell,
          # or a link of its own list other than a pipe.
          if [ "$sure" = 0 ] || [ "$depth" -lt "$cdepth" ]; then cdepth=""
          elif [ "$depth" = "$cdepth" ]; then
            case "$link" in '|'|')') ;; *) cdepth="" ;; esac
          fi
          [ -n "$cdepth" ] || CD_UNTIL="$i" ;;
      esac
    fi
    if [[ "$seg" =~ $cdre ]]; then
      [ "$i" -le "$cd" ] || return 1
      if [ "$i" = "$cd" ]; then
        [ "$pipe" = 0 ] || return 1
        cdepth="$depth"
      fi
    fi
    [[ ! "$seg" =~ $note ]] || return 1
    # The command word must be plain text. Glued to a `)` or `}`, or behind a
    # redirect's &, it is not the first word.
    case "$link$seg" in
      ')'[![:space:]]*|'}'[![:space:]]*) return 1 ;;
      r*) [[ "$seg" =~ $tail ]] || return 1 ;;
      *)
        w=""
        if [[ "$seg" =~ $word ]]; then w="${BASH_REMATCH[2]}"; fi
        if [ "$i" = "$cd" ]; then
          # `nohup cd` moves nothing, `echo $(ls) cd` is no cd.
          case "$link$w" in ')'*|'}'*) return 1 ;; esac
          [ "$w" = cd ] || [ "$w" = pushd ] || return 1
        fi
        [[ ! "$w" =~ ^[A-Za-z_][A-Za-z0-9_]*= ]] || w=""
        case "$w" in
          *[!A-Za-z0-9_./+-]*|*Q*) return 1 ;;
          'if'|'then'|'else'|'elif'|'fi'|'for'|foreach|'while'|'until'|repeat|'do'|'done'|'case'|'esac'|'select'|'function'|coproc|'time') return 1 ;;
          popd|chdir|eval|source|.|-|trap|alias|builtin|command|exec|noglob|nocorrect|emulate) return 1 ;;
        esac ;;
    esac
    prev="$seg"
    i=$((i + 1))
  done
  [ -z "$cdepth" ] || CD_UNTIL="$i"
}

# cd_word_to <var> <base> <word> -> the absolute path a literal directory word
# names from <base>: `~` and `~/` expanded, nothing (`cd` alone) is $HOME.
# Fails for a word it cannot read: `-`, a variable, a substitution, a glob.
cd_word_to() {
  local _cw_w="$3"
  case "$_cw_w" in
    '') _cw_w="${HOME:-}" ;;
    -|*'$'*|*'`'*|*[\*\?\[]*) return 1 ;;
    \~) _cw_w="${HOME:-}" ;;
    \~/*) _cw_w="${HOME:-}/${_cw_w#\~/}" ;;
    /*) ;;
    *) _cw_w="$2/$_cw_w" ;;
  esac
  [ -n "$_cw_w" ] || return 1
  printf -v "$1" '%s' "$_cw_w"
}

# norm_path_to <var> <absolute path> -> <path> with `.`, `..` and repeated
# slashes resolved lexically, as bash's logical cd does.
norm_path_to() {
  local _np_in="$2/" _np_out="" _np_c
  while [ -n "$_np_in" ]; do
    _np_c="${_np_in%%/*}"
    _np_in="${_np_in#*/}"
    case "$_np_c" in
      ''|.) ;;
      ..) _np_out="${_np_out%/*}" ;;
      *) _np_out="$_np_out/$_np_c" ;;
    esac
  done
  printf -v "$1" '%s' "${_np_out:-/}"
}

# cd_note_made <base> <word>... -> adds to CD_MADE the directories a segment
# (its decoded words, launchers stripped) creates: the operands of `mkdir`
# and the path of `git worktree add`. Anything else adds nothing.
cd_note_made() {
  local base="$1" flag="" w p skip=0 opts=1
  local -a ops=()
  shift
  case "${1##*/}" in
    mkdir)
      flag=d
      shift
      for w in "$@"; do
        if [ "$skip" = 1 ]; then skip=0; continue; fi
        if [ "$opts" = 1 ]; then
          case "$w" in
            --) opts=0; continue ;;
            --parents) flag=p; continue ;;
            --mode) skip=1; continue ;;
            --*) continue ;;
            -?*)
              case "$w" in *p*) flag=p ;; esac
              case "$w" in *m) skip=1 ;; esac
              continue ;;
          esac
        fi
        ops+=("$w")
      done ;;
    git)
      [ "${2:-}" = worktree ] && [ "${3:-}" = add ] || return 0
      flag=w
      shift 3
      for w in "$@"; do
        if [ "$skip" = 1 ]; then skip=0; continue; fi
        case "$w" in
          -b|-B|--reason) skip=1 ;;
          -*) ;;
          *) ops+=("$w"); break ;;
        esac
      done ;;
    *) return 0 ;;
  esac
  for w in ${ops[@]+"${ops[@]}"}; do
    cd_word_to p "$base" "$w" || continue
    norm_path_to p "$p"
    CD_MADE+=("$flag:$p")
  done
}

# cd_target_to <var> <base> <word> -> the directory a literal `cd <word>` from
# <base> enters. A directory that exists resolves physically; a missing one
# only when each missing directory on its path is no link and CD_MADE
# creates it or CD_OPAQUE is 0, and then with its longest existing prefix
# resolved physically (physical_path), so a tmp dir behind a symlink still
# compares against a checkout root. One that
# `git worktree add` creates is added to CD_NEW_WT.
cd_target_to() {
  local _ct_p _ct_d _ct_e
  cd_word_to _ct_p "$2" "$3" || return 1
  CD_LEXICAL=0
  if _ct_d=$(cd "$_ct_p" 2>/dev/null && pwd -P); then
    printf -v "$1" '%s' "$_ct_d"
    return 0
  fi
  norm_path_to _ct_p "$_ct_p"
  _ct_d="$_ct_p"
  while [ ! -d "$_ct_d" ]; do
    [ ! -e "$_ct_d" ] && [ ! -L "$_ct_d" ] || return 1
    cd_made "$_ct_d" || [ "$CD_OPAQUE" = 0 ] || return 1
    _ct_d="${_ct_d%/*}"
    [ -n "$_ct_d" ] || _ct_d=/
  done
  _ct_d=$(physical_path "$_ct_p") || return 1
  # The worktree itself, or a directory inside it the same command makes.
  for _ct_e in ${CD_MADE[@]+"${CD_MADE[@]}"}; do
    case "$_ct_e" in w:*) ;; *) continue ;; esac
    case "$_ct_p/" in "${_ct_e#w:}/"*) CD_NEW_WT+=("$_ct_d"); break ;; esac
  done
  CD_LEXICAL=1
  printf -v "$1" '%s' "$_ct_d"
}

# cd_made <dir> -> 0 when CD_MADE creates <dir> (normalised): named itself,
# or below it by an entry whose parents are created too.
cd_made() {
  local e
  for e in ${CD_MADE[@]+"${CD_MADE[@]}"}; do
    case "$e" in
      ?:"$1") return 0 ;;
      [pw]:"$1"/*) return 0 ;;
    esac
  done
  return 1
}

# file_sha256 <file> -> the file's SHA-256, hex. Fails when the file is not
# a readable regular file or no hash tool exists (sha256sum on Linux and
# BusyBox, shasum on macOS, openssl as the last resort).
file_sha256() {
  local out
  [ -f "$1" ] && [ -r "$1" ] || return 1
  if command -v sha256sum >/dev/null 2>&1; then
    out=$(sha256sum < "$1") || return 1
  elif command -v shasum >/dev/null 2>&1; then
    out=$(shasum -a 256 < "$1") || return 1
  elif command -v openssl >/dev/null 2>&1; then
    out=$(openssl dgst -sha256 < "$1") || return 1
    out="${out##* }"
  else
    return 1
  fi
  printf '%s\n' "${out%% *}"
}

# checkout_facts <path> -> facts about the checkout holding <path> (or its
# nearest existing directory), from one `git rev-parse` call:
#   CF_ROOT        its toplevel, physical
#   CF_GIT_DIR     its git dir; CF_COMMON_DIR the repository's common dir
#   CF_LINKED      1 in a linked worktree (git dir differs from common dir)
#   CF_SUBMODULE   1 in a submodule; CF_SUPER is the superproject's toplevel
#   CF_MAIN        the main checkout of this checkout's repository: the working
#                  tree attached to the common dir. Outside a linked worktree
#                  that is CF_ROOT itself (a plain repo, a `--separate-git-dir`
#                  checkout, a submodule: each is its own repository's main
#                  checkout). In a linked worktree it is the parent of a common
#                  dir named `.git` that is not bare. It is empty when the
#                  common dir is bare (`git clone --bare` plus worktrees) or
#                  stands apart from its working tree (`--separate-git-dir`
#                  seen from a linked worktree): git records no path back to
#                  that tree, and `git worktree list` then names the git dir.
# Fails, clearing them all, outside a work tree (no repository, a bare git
# dir). One-entry cache: a hook asks about the same place repeatedly.
CF_KEY="" CF_ROOT="" CF_GIT_DIR="" CF_COMMON_DIR="" CF_SUPER="" CF_MAIN=""
CF_LINKED=0 CF_SUBMODULE=0
checkout_facts() {
  local dir out bare line i
  local -a f
  dir=$(existing_dir "$1") || dir=""
  [ "$dir" = "$CF_KEY" ] && [ -n "$CF_KEY" ] && [ -n "$CF_ROOT" ] && return 0
  # Below the cached toplevel with no .git and no link on the way: git would
  # find the same repository from there. A link may lead into another one,
  # and a `..` or `.` step out of it, so such a path is asked of git.
  if [ -n "$CF_ROOT" ] && [ -n "$dir" ]; then
    case "$dir/" in
      */.git/*|*/../*|*/./*|*//*) ;;
      "$CF_ROOT"/*)
        local _cf_d="$dir"
        while [ "$_cf_d" != "$CF_ROOT" ] && [ ! -e "$_cf_d/.git" ] && [ ! -L "$_cf_d" ]; do
          _cf_d="${_cf_d%/*}"
        done
        if [ "$_cf_d" = "$CF_ROOT" ]; then CF_KEY="$dir"; return 0; fi ;;
    esac
  fi
  CF_KEY="$dir" CF_ROOT="" CF_GIT_DIR="" CF_COMMON_DIR="" CF_SUPER="" CF_MAIN=""
  CF_LINKED=0 CF_SUBMODULE=0
  [ -n "$dir" ] || return 1
  out=$(git -C "$dir" rev-parse --path-format=absolute --show-toplevel --git-dir \
    --git-common-dir 2>/dev/null) || return 1
  f=()
  while IFS= read -r line; do f+=("$line"); done <<< "$out"
  if [ "${f[0]:-}" = --path-format=absolute ]; then
    # git < 2.31 echoes the flag it does not know and prints the git dirs
    # relative to <dir>: ask again without it and resolve them here.
    out=$(git -C "$dir" rev-parse --show-toplevel --git-dir --git-common-dir 2>/dev/null) || return 1
    f=()
    while IFS= read -r line; do f+=("$line"); done <<< "$out"
    for i in 0 1 2; do
      case "${f[i]:-}" in
        ''|/*) ;;
        *) f[i]=$(cd "$dir" 2>/dev/null && cd "${f[i]}" 2>/dev/null && pwd -P) || return 1 ;;
      esac
    done
  fi
  case "${f[0]:-}|${f[1]:-}|${f[2]:-}" in
    /*'|'/*'|'/*) ;;
    *) return 1 ;;
  esac
  CF_ROOT="${f[0]}" CF_GIT_DIR="${f[1]}" CF_COMMON_DIR="${f[2]}"
  # --show-superproject-working-tree runs `git ls-files` in the parent
  # directory's repository, an extra process that walks a whole outer index
  # (a dotfiles home, a monorepo of repos). Asked only where a submodule can
  # be: git keeps a submodule's git dir under the superproject's
  # .git/modules/, so a repository whose common dir is named .git (a plain
  # checkout, a linked worktree of one) is none. A submodule whose .git directory sits
  # inside it (an existing clone added in place and never absorbed, see
  # `git submodule absorbgitdirs`) therefore reads as a plain repository.
  if [ "${CF_COMMON_DIR##*/}" != .git ]; then
    CF_SUPER=$(git -C "$dir" rev-parse --show-superproject-working-tree 2>/dev/null) || CF_SUPER=""
  fi
  [ -z "$CF_SUPER" ] || CF_SUBMODULE=1
  if [ "$CF_GIT_DIR" = "$CF_COMMON_DIR" ]; then
    CF_MAIN="$CF_ROOT"
  else
    CF_LINKED=1
    if [ "${CF_COMMON_DIR##*/}" = ".git" ]; then
      bare=$(git config --file "$CF_COMMON_DIR/config" --type=bool --get core.bare 2>/dev/null || printf 'false')
      [ "$bare" = true ] || CF_MAIN="${CF_COMMON_DIR%/*}"
    fi
  fi
  return 0
}

# outer_checkout_facts <path> -> checkout_facts for the outermost checkout
# holding <path>: a submodule climbs into its superproject, repeatedly, so
# the CF_* globals describe the checkout that owns the project's state.
# Fails, like checkout_facts, outside a work tree, and also when a
# superproject on the way cannot be read (CF_* are cleared then).
outer_checkout_facts() {
  checkout_facts "$1" || return 1
  while [ "$CF_SUBMODULE" = 1 ] && [ -n "$CF_SUPER" ]; do
    checkout_facts "$CF_SUPER" || return 1
  done
  return 0
}

# hook_repo_root <cwd candidates> [myspec] -> the checkout the hook runs for:
# the toplevel of the first candidate inside a work tree (with `myspec`, a
# candidate holding .myspec.json counts too, for a project without git), else
# that of $PWD, else that of CLAUDE_PROJECT_DIR, the project the harness
# started in (exported to hooks like CLAUDE_PLUGIN_ROOT).
# hook_repo_root_to <var> <cwd candidates> [myspec] -> hook_repo_root into
# <var>, through checkout_facts in this shell, so the answer stays cached.
hook_repo_root_to() {
  local _hr_c
  while IFS= read -r _hr_c; do
    [ -d "$_hr_c" ] || continue
    if checkout_facts "$_hr_c"; then printf -v "$1" "%s" "$CF_ROOT"; return 0; fi
    if [ -n "${3:-}" ] && [ -f "$_hr_c/.myspec.json" ]; then printf -v "$1" "%s" "$_hr_c"; return 0; fi
  done <<< "$2"
  for _hr_c in "$PWD" "${CLAUDE_PROJECT_DIR:-}"; do
    [ -d "$_hr_c" ] || continue
    if checkout_facts "$_hr_c"; then printf -v "$1" "%s" "$CF_ROOT"; return 0; fi
  done
  return 1
}

hook_repo_root() {
  local c top
  while IFS= read -r c; do
    [ -n "$c" ] || continue
    if top=$(git -C "$c" rev-parse --show-toplevel 2>/dev/null); then
      printf '%s\n' "$top"
      return 0
    fi
    if [ -n "${2:-}" ] && [ -f "$c/.myspec.json" ]; then
      printf '%s\n' "$c"
      return 0
    fi
  done <<< "$1"
  for c in "$PWD" "${CLAUDE_PROJECT_DIR:-}"; do
    [ -n "$c" ] || continue
    if top=$(git -C "$c" rev-parse --show-toplevel 2>/dev/null); then
      printf '%s\n' "$top"
      return 0
    fi
  done
  return 1
}

# ai_dir <root> -> the doc tree configured in <root>/.myspec.json, without a
# leading ./ or trailing /, read through the one settings reader (read_setting
# below), whose schema holds the default: no hook carries one of its own. A
# value the reader rejects (not a string, a file that is not JSON) is named on
# stderr and replaced by the schema default inside the reader; an empty
# string is unset and takes the same default here, read from the schema. A
# caller that asks per file (the content checks) resolves once per root and
# passes the value on.
ai_dir() {
  local ai="" dflt
  if read_setting aiDir "$1"; then
    ai=$(json_string "$SETTING")
    [ -z "$SETTING_NOTES" ] || printf '%s\n' "$SETTING_NOTES" | sed 's/^/myspec-config: /' >&2
  fi
  ai="${ai#./}"
  while [ "${ai%/}" != "$ai" ]; do ai="${ai%/}"; done
  if [ -z "$ai" ]; then
    dflt=""
    [ ! -f "$HOOK_LIB/myspec-config.schema.json" ] \
      || payload_parse "$(cat "$HOOK_LIB/myspec-config.schema.json")" dflt=.keys.aiDir.default
    ai="${dflt:-.ai}"
  fi
  printf '%s\n' "$ai"
}

# protected_checkout <checkout root> -> 0 when the checkout's HEAD is one no
# write should land on before the isolation question (#348): a detached HEAD,
# the default branch (origin/HEAD, else main or master), or a branch matching
# an isolation.protectedBranches glob. PROTECTED_HEAD names it for a block
# message ("a detached HEAD", "branch main"). Fails outside a repository.
PROTECTED_HEAD=""
protected_checkout() {
  local branch dflt pat rc=0
  PROTECTED_HEAD=""
  branch=$(git -C "$1" symbolic-ref --quiet --short HEAD 2>/dev/null) || rc=$?
  case "$rc" in
    0) ;;
    1) PROTECTED_HEAD="a detached HEAD"; return 0 ;;
    *) return 1 ;;
  esac
  dflt=$(git -C "$1" symbolic-ref --quiet --short refs/remotes/origin/HEAD 2>/dev/null || printf '')
  dflt="${dflt#origin/}"
  if [ -n "$dflt" ]; then
    [ "$branch" != "$dflt" ] || PROTECTED_HEAD="branch $branch"
  else
    case "$branch" in main|master) PROTECTED_HEAD="branch $branch" ;; esac
  fi
  if [ -z "$PROTECTED_HEAD" ] && read_setting isolation.protectedBranches "$1"; then
    [ -z "$SETTING_NOTES" ] || printf '%s\n' "$SETTING_NOTES" | sed 's/^/myspec-config: /' >&2
    while IFS= read -r pat; do
      [ -n "$pat" ] || continue
      # shellcheck disable=SC2254 # the entry is a glob on purpose
      case "$branch" in $pat) PROTECTED_HEAD="branch $branch"; break ;; esac
    done < <(json_strings "$SETTING")
  fi
  [ -n "$PROTECTED_HEAD" ]
}

# pretool_deny <reason> -> prints the PreToolUse deny and exits 0. Only the
# hookSpecificOutput form: the top-level decision/reason pair is the
# deprecated PreToolUse spelling, and the host floor (README) reads this one.
# An allowed call prints nothing: {"decision": "approve"} is the deprecated
# spelling of permissionDecision "allow", which would skip the user's
# permission prompt.
pretool_deny() {
  printf '{"hookSpecificOutput": {"hookEventName": "PreToolUse", "permissionDecision": "deny", "permissionDecisionReason": '
  json_str "$1"
  printf '}}\n'
  exit 0
}

# decision_block <printf format> [arg...] -> prints the formatted reason as
# {"decision": "block", "reason": ...}, the PostToolUse and Stop form the
# harness shows the agent, and exits 0.
decision_block() {
  local reason
  # shellcheck disable=SC2059 # the format is the caller's
  printf -v reason "$@"
  # Read by EXIT traps (stop-gate/arm.sh: a blocked subagent keeps working).
  HOOK_BLOCKED=1
  printf '{"decision": "block", "reason": '
  json_str "$reason"
  printf '}\n'
  exit 0
}

# json_str <string> -> prints the string as a JSON string literal, quotes
# included, so a hook can reply without jq (#829). Escapes \ and ", \n \t \r
# \b \f, and every other byte below 0x20 as \u00XX. Bytes from 0x80 up pass
# as they are: a JSON reader decodes the UTF-8, and turns a byte that is not
# UTF-8 (check output cut by tail -c) into U+FFFD, as jq -Rs did. A bash
# string holds no NUL. One ${s//x/y} over a long string is quadratic in the
# number of matches (100 KB of log took minutes under bash 3.2 and 5.2), so
# the string goes through in 256-byte pieces. LC_ALL=C makes every offset
# and pattern work on bytes.
_JS_CTRL=$'\001\002\003\004\005\006\007\010\011\012\013\014\015\016\017\020\021\022\023\024\025\026\027\030\031\032\033\034\035\036\037'
json_str() {
  local LC_ALL=C _js_s="$1" _js_out="" _js_c _js_ch _js_e _js_i _js_o=0 _js_b=\\ _js_q='"'
  case $_js_s in
    *[\\\"$_JS_CTRL]*) ;;
    *) printf '"%s"' "$_js_s"; return 0 ;;
  esac
  while [ "$_js_o" -lt "${#_js_s}" ]; do
    _js_c=${_js_s:_js_o:256}
    _js_o=$((_js_o + 256))
    case $_js_c in
      *[\\\"]*) _js_c=${_js_c//"$_js_b"/"$_js_b$_js_b"}; _js_c=${_js_c//"$_js_q"/"$_js_b$_js_q"} ;;
    esac
    case $_js_c in
      *[$_JS_CTRL]*)
        # $'\n' inside ${s//} is not expanded by bash 3.2: take the byte from the table.
        _js_c=${_js_c//"${_JS_CTRL:9:1}"/"${_js_b}n"}
        _js_c=${_js_c//"${_JS_CTRL:8:1}"/"${_js_b}t"}
        _js_c=${_js_c//"${_JS_CTRL:12:1}"/"${_js_b}r"}
        _js_i=1
        while [ "$_js_i" -lt 32 ]; do
          case $_js_c in *[$_JS_CTRL]*) ;; *) break ;; esac
          _js_ch=${_JS_CTRL:_js_i-1:1}
          case $_js_i in
            8) _js_e="${_js_b}b" ;;
            12) _js_e="${_js_b}f" ;;
            *) printf -v _js_e '\\u%04x' "$_js_i" ;;
          esac
          case $_js_c in *"$_js_ch"*) _js_c=${_js_c//"$_js_ch"/"$_js_e"} ;; esac
          _js_i=$((_js_i + 1))
        done ;;
    esac
    _js_out=$_js_out$_js_c
  done
  printf '"%s"' "$_js_out"
}

# read_setting <dotted key> <root> -> sets SETTING to the value as JSON and
# SETTING_NOTES to the reader's notes (what it ignored, or why it failed),
# through the one settings reader beside this file: lib/myspec-config.sh,
# which needs jq, or its Node twin lib/myspec-config.mjs when jq is absent,
# so a lib script that otherwise runs without jq keeps doing so. Fails
# without a reader that can run, or when it fails.
read_setting() {
  local out rc reader nl=$'\n'
  SETTING="" SETTING_NOTES=""
  if command -v jq >/dev/null 2>&1 && [ -f "$HOOK_LIB/myspec-config.sh" ]; then
    reader=(bash "$HOOK_LIB/myspec-config.sh")
  elif command -v node >/dev/null 2>&1 && [ -f "$HOOK_LIB/myspec-config.mjs" ]; then
    reader=(node "$HOOK_LIB/myspec-config.mjs")
  else
    SETTING_NOTES="reading a setting needs jq with $HOOK_LIB/myspec-config.sh, or node with $HOOK_LIB/myspec-config.mjs"
    return 1
  fi
  # Both streams of one call, with no temp file: the reader's stdout passes
  # through on fd 3, then come "=<status>" and its stderr. The value is one
  # line of JSON, so the first "=" at a line start is that marker.
  out=$(
    {
      rc=0
      err=$("${reader[@]}" get "$1" --root "$2" 2>&1 >&3 3>&-) || rc=$?
    } 3>&1
    printf '\n=%s\n%s' "$rc" "$err"
  )
  SETTING=${out%%"$nl="*}
  SETTING=${SETTING%"$nl"}
  out=${out#*"$nl="}
  rc=${out%%"$nl"*}
  case "$out" in
    *"$nl"*)
      out="$nl${out#*"$nl"}"
      out=${out//"${nl}myspec-config: "/$nl}
      SETTING_NOTES=${out#"$nl"} ;;
  esac
  return "${rc:-1}"
}

# json_string <json> -> the string a JSON string value holds; nothing for
# any other value. jq, or node without it (json_tool); with neither, sed,
# which undoes only \" and \\ (enough for a path setting).
json_string() {
  # A plain string (quoted, no escape, no inner quote) needs no jq.
  case "$1" in
    \"*\") case "${1:1:${#1}-2}" in *[\\\"]*) ;; *) printf "%s\n" "${1:1:${#1}-2}"; return 0 ;; esac ;;
  esac
  if json_tool && [ "$JSON_TOOL" = node ]; then
    printf '%s' "$1" | node "$HOOK_LIB/json-read.mjs" string 2>/dev/null || printf ''
  elif [ "$JSON_TOOL" = jq ]; then
    printf '%s' "$1" | jq -r 'if type == "string" then . else empty end' 2>/dev/null || printf ''
  else
    printf '%s\n' "$1" | sed -n 's/^"\(.*\)"$/\1/p' | sed 's/\\"/"/g; s/\\\\/\\/g'
  fi
}

# json_key_strings <json> <key> -> each string of the array at <key> of a
# JSON object, one per line (jq: `(.[$k] // [])[] | strings`); nothing for
# any other shape. jq, or node without it (json_tool).
json_key_strings() {
  json_tool || return 0
  if [ "$JSON_TOOL" = node ]; then
    printf '%s' "$1" | node "$HOOK_LIB/json-read.mjs" key-strings "$2" 2>/dev/null || true
  else
    printf '%s' "$1" | jq -r --arg k "$2" '(.[$k] // [])[] | strings' 2>/dev/null || true
  fi
}

# schema_default <key> -> the default of a string setting in
# myspec-config.schema.json beside this file; nothing when it has none, or
# with no reader. jq, or node without it (json_tool).
schema_default() {
  local schema="$HOOK_LIB/myspec-config.schema.json"
  json_tool || return 0
  if [ "$JSON_TOOL" = node ]; then
    node "$HOOK_LIB/json-read.mjs" schema-default "$schema" "$1" 2>/dev/null || true
  else
    jq -r --arg k "$1" '.keys[$k].default | strings' "$schema" 2>/dev/null || true
  fi
}

# isolation_block_entries <isolation setting JSON> <schema file> -> one line
# per isolation.blockInMain string that isolation.ignoreBlockInMain does not
# drop: 1 or 0 (a schema default or not), a tab, the pattern; then x, a tab,
# and each ignoreBlockInMain string that names no blockInMain entry.
# Nothing when the setting is not an object or the schema does not parse.
# jq, or node without it (json_tool).
isolation_block_entries() {
  json_tool || return 0
  if [ "$JSON_TOOL" = node ]; then
    printf '%s' "$1" | node "$HOOK_LIB/json-read.mjs" block-entries "$2" 2>/dev/null || true
    return 0
  fi
  jq -r --slurpfile schema "$2" '
    ($schema[0].keys["isolation.blockInMain"].default // []) as $def
    | (.ignoreBlockInMain // [] | if type == "array" then . else [] end) as $skip
    | (.blockInMain // [] | if type == "array" then . else [] end) as $all
    | ($all[] | select(type == "string") | select(. as $p | $skip | index([$p]) | not)
       | (if . as $p | $def | index([$p]) then "1" else "0" end) + "\t" + .),
      ($skip[] | strings | select(. as $p | $all | index([$p]) | not) | "x\t" + .)' <<< "$1" 2>/dev/null || true
}

# mtime_of <path> -> its mtime as epoch seconds, or 0. GNU stat first:
# chaining `stat -f %m || stat -c %Y` does not work, because on GNU -f is
# --file-system, which succeeds on a directory and prints text. The ||
# never fires, the text reaches $(( )), and set -u aborts the caller. So
# try the GNU form, then BSD, and keep only a number.
mtime_of() {
  local t
  t=$(stat -c %Y "$1" 2>/dev/null) || t=""
  case "$t" in ''|*[!0-9]*) t=$(stat -f %m "$1" 2>/dev/null) || t="" ;; esac
  case "$t" in ''|*[!0-9]*) t=0 ;; esac
  printf '%s' "$t"
}

# claim_file <path> <text> -> creates <path> holding <text>, failing when it
# already exists. bash opens a noclobber redirection with O_EXCL, which the
# kernel makes atomic, whatever the coreutils.
claim_file() {
  ( set -C; printf '%s\n' "$2" > "$1" ) 2>/dev/null
}

# lock_paths_for <dir> <pattern>... -> the <dir>-relative regular files the
# lockfile patterns match there, one per line, in pattern order. A pattern
# is a shell glob: * and ? stay within one directory, [...] is a class. The
# one matcher for worktree-provision.sh, which records what a pattern
# matched, and the Stop hook's provision check (stop-gate/provision.sh),
# which compares it, so the two cannot drift on what a pattern matches.
lock_paths_for() {
  local dir="$1" pat f IFS=''
  shift
  for pat in "$@"; do
    for f in "$dir"/$pat; do
      [ -f "$f" ] && printf '%s\n' "${f#"$dir"/}"
    done
  done
  return 0
}
