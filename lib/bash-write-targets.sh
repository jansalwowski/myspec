#!/usr/bin/env bash
# bash-write-targets.sh
# The files a Bash command names as written: redirect targets (`>`, `>>`,
# `>|`), the operands of `tee`, `sed -i`, `perl -i`, `rm`, `touch` and
# `truncate`, every operand of `mv`, the destination of `cp`, `rsync`,
# `install` and `ln`, `dd`'s `of=`, and the files `patch` edits and writes.
# A directory names nothing (`rm -r dir`): the recorder's status diff sees
# what went, and the gate does not. Read
# before the command runs, from its text alone (lib/command-scan.sh), so an
# interpreter's write (`python -c`, `node -e`) or a variable path names
# nothing here.
#
# Sourced by mark-code-changed.sh, which records the writes, and by
# guard-worktree-context.sh, which asks the isolation question before them
# (#348), so the two read the same targets. Needs hook-core.sh and
# command-scan.sh sourced first, and two globals set by the caller:
#   COMMAND    the Bash command
#   BASE_DIR   the physical directory relative paths start from (the
#              payload cwd); a `cd` in the command moves it, to a literal
#              path or one held in a variable the command assigns earlier
#              (#623); after a cd it cannot resolve, relative paths are
#              marked `unk:`
#
# Public API:
#   bash_may_write                 # 0 when a segment holds a write verb or redirect
#   scan_command                   # fills SCAN_PLAIN and SCAN_KEEP
#   segment_matches <ERE>...       # 0 when a segment matches one
#   bash_write_targets             # one physical path per line, plus `cd:<dir>`
#                                  # lines for each literal cd it follows
#                                  # and an empty `cd:` for one it cannot
#                                  # resolve;
#                                  # with SCAN_MARK_REL=<dir>, a path a
#                                  # relative word named while BASE_DIR was
#                                  # still <dir> is printed as `rel:<path>`;
#                                  # one after an unresolved cd, `unk:<path>`;
#                                  # one after a cd not followed because it
#                                  # may fail, `lost:<path>`

# Cheap gate before the full scan: a write verb at a command position, or a
# redirect to something other than a descriptor. Most Bash calls skip it.
BASH_WRITE_PATTERNS=(
  '^([^[:space:]]*/)?(sed|perl|tee|mv|cp|rsync|install|patch|rm|touch|ln|truncate|dd)([[:space:]]|$)'
  '>{1,2}[[:space:]]*[^&[:space:]]'
)

bash_may_write() {
  segment_matches "${BASH_WRITE_PATTERNS[@]}"
}

# emit_target <word> [must-exist] [no-glob] -> the physical path of a written
# file named by <word>, taken from BASE_DIR when relative (the payload cwd,
# moved by any literal `cd` earlier in a Bash command; physical_path in
# lib/hook-core.sh). Placeholders for quoted spans (Q), variables,
# substitutions, remote paths and devices name nothing this hook can resolve.
# A glob expands against BASE_DIR. With must-exist, a word that is not a
# file after the write is skipped: sed's and perl's script operand.
# SCAN_MARK_REL=<dir> prefixes `rel:` to a path from a relative word that
# resolved against <dir>, the payload cwd: no literal cd moved it (#572).
SCAN_MARK_REL=""
# BASE_UNKNOWN: 1 after a cd this scan cannot resolve (#623). A relative word
# then resolves against BASE_DIR, where the command stood before that cd, and
# is printed as `unk:<path>`: a guess, which the guard may judge but must say
# is one, and which the recorder does not record. 2 after a cd into a missing
# directory that this scan does not follow, as it may fail (#919): with
# SCAN_MARK_REL set, a relative word is printed as `lost:<path>`.
BASE_UNKNOWN=0

# base_to <unknown>:<dir> -> sets BASE_UNKNOWN and BASE_DIR, as
# bash_write_targets saves them.
base_to() {
  BASE_UNKNOWN="${1%%:*}" BASE_DIR="${1#*:}"
}

emit_target() {
  local w="$1" p
  case "$w" in
    ''|Q|-|*'$'*|*'`'*|*:*|/dev/*) return 0 ;;
  esac
  if [ -z "${3:-}" ] && [[ "$w" == *[\*\?\[]* ]]; then
    # compgen -G does not expand a tilde. The home it names is a name, not a
    # pattern: bash does not glob the text a tilde expands to.
    tilde_to w "$w" glob || return 0
    # A failed cd or an empty glob both mean no targets. A match is a name
    # in the directory, ~bak included: `./` keeps it from reading as a tilde.
    while IFS= read -r p; do
      case "$p" in \~*) p="./$p" ;; esac
      emit_target "$p" "${2:-}" no-glob
    done < <(cd "$BASE_DIR" 2>/dev/null && { compgen -G "$w" || true; })
    return 0
  fi
  target_path_to p "$w" || return 0
  if [ -d "$p" ]; then
    return 0
  fi
  if [ -n "${2:-}" ] && [ ! -f "$p" ]; then
    return 0
  fi
  if [ "$BASE_UNKNOWN" = 1 ]; then
    case "$w" in /*|\~|\~/*) ;; *) p="unk:$p" ;; esac
  elif [ -n "$SCAN_MARK_REL" ] && [ "$BASE_UNKNOWN" = 2 ]; then
    case "$w" in /*|\~*) ;; *) p="lost:$p" ;; esac
  elif [ -n "$SCAN_MARK_REL" ] && [ "$BASE_DIR" = "$SCAN_MARK_REL" ]; then
    case "$w" in /*|\~*) ;; *) p="rel:$p" ;; esac
  fi
  printf '%s\n' "$p"
}

# operand_to <var> <keep-scan word> -> decode_word_to into <var>. A word that
# decodes to a leading `~` the shell would not expand, because a character up
# to the first unquoted `/` was quoted ('~/x', "~"/x, ~"/x"), gets a `./` so
# target_path_to keeps it relative. The keep scan marks a quoted span with
# \035 (lib/command-scan.sh).
operand_to() {
  local _op_w _op_pre="${2%%/*}"
  decode_word_to _op_w "$2"
  if [[ "$_op_w" == '~'* ]] && [[ "$2" != '~'* || "$_op_pre" == *$'\035'* ]]; then
    _op_w="./$_op_w"
  fi
  printf -v "$1" '%s' "$_op_w"
}

# tilde_to <var> <word> [glob] -> <word> with an unquoted leading tilde
# expanded as bash does, into <var>: `~` and `~/` to $HOME, `~+` and `~+/` to
# BASE_DIR. With glob, the expanded directory's glob characters are escaped
# for compgen -G. Returns 1 for a tilde this hook cannot resolve: `~user/...`
# (another home), `~-` ($OLDPWD), or no $HOME. Any other word is copied as is.
tilde_to() {
  local _tt_w="$2" _tt_d _tt_e="" _tt_c
  case "$_tt_w" in
    \~|\~/*) _tt_d="${HOME:-}" _tt_w="${_tt_w#\~}" ;;
    \~+|\~+/*) _tt_d="${BASE_DIR:-$PWD}" _tt_w="${_tt_w#\~+}" ;;
    \~*) return 1 ;;
    *) printf -v "$1" '%s' "$_tt_w"; return 0 ;;
  esac
  [ -n "$_tt_d" ] || return 1
  if [ -n "${3:-}" ]; then
    while [ -n "$_tt_d" ]; do
      _tt_c="${_tt_d:0:1}" _tt_d="${_tt_d:1}"
      case "$_tt_c" in
        [\*\?\[\\]) _tt_e="$_tt_e\\$_tt_c" ;;
        *) _tt_e="$_tt_e$_tt_c" ;;
      esac
    done
    _tt_d="$_tt_e"
  fi
  printf -v "$1" '%s%s' "$_tt_d" "$_tt_w"
}

# Directories target_path_to resolved, for this run: RES_DIRS[i] is
# RES_PHYS[i] physically.
RES_DIRS=()
RES_PHYS=()

# target_path_to <var> <word> -> physical_path "<word>" "$BASE_DIR" into
# <var>, with each directory resolved once per run: a long command names the
# same few directories over and over, and the subshells physical_path spends
# per call cost seconds on one (#277). A path ending in / takes physical_path
# itself. A leading `~` is $HOME (tilde_to; #451), and returns 1 when it names
# a home this hook cannot resolve.
target_path_to() {
  local _tp_p _tp_dir _tp_rest _tp_phys="" _tp_i
  tilde_to _tp_p "$2" || return 1
  case "$_tp_p" in
    /*) ;;
    *) _tp_p="${BASE_DIR:-$PWD}/$_tp_p" ;;
  esac
  case "$_tp_p" in
    */)
      _tp_p=$(physical_path "$_tp_p") || return 1
      printf -v "$1" '%s' "$_tp_p"
      return 0
      ;;
  esac
  _tp_dir="${_tp_p%/*}"
  _tp_rest="${_tp_p##*/}"
  [ -n "$_tp_dir" ] || _tp_dir=/
  while [ ! -d "$_tp_dir" ]; do
    _tp_rest="${_tp_dir##*/}/$_tp_rest"
    _tp_dir="${_tp_dir%/*}"
    [ -n "$_tp_dir" ] || _tp_dir=/
  done
  for ((_tp_i = 0; _tp_i < ${#RES_DIRS[@]}; _tp_i++)); do
    if [ "${RES_DIRS[$_tp_i]}" = "$_tp_dir" ]; then
      _tp_phys="${RES_PHYS[$_tp_i]}"
      break
    fi
  done
  if [ -z "$_tp_phys" ]; then
    _tp_phys=$(cd "$_tp_dir" 2>/dev/null && pwd -P) || return 1
    RES_DIRS+=("$_tp_dir")
    RES_PHYS+=("$_tp_phys")
  fi
  # A `..` behind a directory that does not exist yet: read as the path will
  # be once it does.
  case "/$_tp_rest/" in
    */../*)
      norm_path_to _tp_p "${_tp_phys%/}/$_tp_rest"
      target_path_to "$1" "$_tp_p"
      return ;;
  esac
  printf -v "$1" '%s/%s' "${_tp_phys%/}" "$_tp_rest"
}

# SCAN_PLAIN and SCAN_KEEP: the command's segments (split_segments) from the
# blanking and the keep scan of lib/command-scan.sh, made together, once per
# hook call (scan_command), and read by bash_may_write, bash_write_targets and
# mark-code-changed.sh's implement_requests alike.
SCAN_PLAIN=""
SCAN_KEEP=""
# SCAN_FAILED: 1 when a scan of $COMMAND failed (#883). Its segments then
# name nothing, so they prove nothing either: segment_matches answers "may
# match", and a caller that trusts an empty answer checks this first.
SCAN_FAILED=0

# scan_command: fills SCAN_PLAIN and SCAN_KEEP from $COMMAND, once.
scan_command() {
  local cmd
  [ -z "$SCAN_PLAIN" ] || return 0
  # `${NAME}` read as `$NAME`, as the guard's walk reads it (#623).
  braces_to cmd "$COMMAND"
  scan_both_to SCAN_PLAIN SCAN_KEEP "$cmd" || SCAN_FAILED=1
}

# segment_matches <pattern>... -> 0 when a segment of $COMMAND, its prefix
# stripped, matches one of the anchored EREs. 0 too when the scan failed (SCAN_FAILED).
segment_matches() {
  local line seg pattern
  scan_command
  [ "$SCAN_FAILED" = 0 ] || return 0
  while IFS= read -r line; do
    strip_command_prefix_to seg "${line#*$'\t'}"
    for pattern in "$@"; do
      [[ "$seg" =~ $pattern ]] && return 0
    done
  done <<< "$SCAN_PLAIN"
  return 1
}

# cd_or_exits <k> -> 0 when the command up to link <k> is a plain list ending
# in `<chain> || exit [n]`, so what follows runs only where the chain's cds
# went (#919). Reads seps and plains of bash_write_targets. Only statements of
# assignments, `set`, `mkdir` and `cd <dir>` may come first, joined by `&&`,
# `;` or newlines: anything else (a group, a loop, a comment, an earlier `||`)
# may skip the cd or the exit. `set -e` stops nothing by itself: Claude Code
# runs a command inside `eval ... && ...`, where zsh ignores it.
cd_or_exits() {
  local k="$1" i w
  local -a ws
  # shellcheck disable=SC2154 # seps and plains are the caller's
  [ "${seps[k]}" = '||' ] || return 1
  # The scans blank an escaped character, so they do not see `\cd` later on.
  [[ ! "$COMMAND" =~ [\\](cd|chdir|pushd|popd|eval|source|ln|\.)[[:space:]] ]] || return 1
  for ((i = 0; i < k; i++)); do
    case "${seps[i]}" in '^'|n|';'|'&&'|+|r) ;; *) return 1 ;; esac
    read -r -a ws <<< "${plains[i]}" || true
    [ "${#ws[@]}" -gt 0 ] || continue
    case "${plains[i]}" in *'#'*) return 1 ;; esac
    case "${ws[0]}" in
      mkdir|set) ;;
      # Two operands: zsh's `cd <old> <new>` goes elsewhere.
      cd) [ "${#ws[@]}" = 2 ] || return 1 ;;
      *)
        for w in "${ws[@]}"; do
          [[ "$w" =~ ^[A-Za-z_][A-Za-z0-9_]*= && "$w" != HOME=* ]] || return 1
        done ;;
    esac
  done
  # The second `|` starts a segment of its own, and so does a newline after it.
  while [[ ! "${plains[i]}" =~ [^[:space:]] ]]; do
    i=$((i + 1))
    [ "${seps[i]:-}" = + ] || return 1
  done
  [[ "${plains[i]}" =~ ^[[:space:]]*exit([[:space:]]+[0-9]+)?[[:space:]]*$ ]] || return 1
  # Not `&&`: a later `&` would put the whole list in the background.
  case "${seps[i+1]:-n}" in n|';') return 0 ;; esac
  return 1
}

# unread_cd_base -> bash_write_targets' state after a cd it cannot follow: back
# to the directory before the cd that set held, once a chain ended since
# (cd_lost).
unread_cd_base() {
  cd_lost && [ -n "$held" ] || return 0
  base_to "$held"
  [ "$BASE_UNKNOWN" = 1 ] || BASE_UNKNOWN=2
  held="" old="$held_old"
}

# bash_write_targets -> the files $COMMAND writes, one physical
# path per line. Every segment is scanned for redirects; a segment's operands
# count only when a write verb stands at its command position. A literal `cd`
# moves BASE_DIR for the segments after it, and a subshell restores it on exit,
# so `cd <worktree> && echo x > a.ts` records the worktree's file. A cd into a
# directory an earlier segment creates (`mkdir -p d && cd d`) follows it too
# (cd_target_to in lib/hook-core.sh), and so does `pushd <dir>`.
# Two scans of the command run in step: the plain one (quoted spans blanked to
# Q) decides what is a verb, an option or a redirect; the `keep` one supplies
# the operand's text, so a quoted literal path ("src/a.ts") resolves too. Both
# split into the same segments and words (lib/command-scan.sh).
#
# A cd word built from variables the command assigns earlier (`P=<dir>; cd
# $P/sub`) resolves as the guard's walk resolves it (#445, var_assign in
# lib/command-scan.sh). A cd this scan still cannot read (an unknown variable,
# a substitution, a glob) sets BASE_UNKNOWN until the subshell it runs in
# ends or a cd to an absolute path: relative words are then marked `unk:`
# (#623). A cd in a pipeline stage or a background job runs in a subshell
# and moves nothing. A cd into a missing directory is followed until its `&&`
# chain ends, as it may fail, and past it after `|| exit` (cd_or_exits, #919).
bash_write_targets() {
  local line kline sep seg kseg verb word skip i last dest next inplace dw
  # Directories as `<BASE_UNKNOWN>:<BASE_DIR>` (base_to). held: the one
  # before a cd into a missing directory, until the chain ends; old: the one
  # before the last cd, for `cd -` (OLDPWD); held_old: old when held was set.
  # home: where the command stood before the first cd followed past its chain
  # (cd_or_exits). A later cd this scan cannot follow may lead back there.
  # home_old: home before a cd that settled it, for `cd -`.
  local held="" held_old="" old="" home="" home_old=""
  local -a words kwords ops dws scopes=() helds=() held_olds=() olds=() homes=() cd_keeps=()
  # Per command scanned: what its segments create (cd_note_made).
  # shellcheck disable=SC2034 # read by cd_target_to in lib/hook-core.sh
  local -a CD_MADE=() CD_NEW_WT=()
  local CD_OPAQUE=0 CD_KEEP=0 fresh
  # Per command scanned: the variables it assigns, and the link state that
  # decides whether an assignment runs whenever the command does (vun, as in
  # guard-worktree-context.sh's walk).
  # shellcheck disable=SC2034 # read by the var_* helpers in lib/command-scan.sh
  local -a VAR_NAMES=() VAR_VALS=() seps=() plains=() keeps=()
  # shellcheck disable=SC2034 # read by the var_* helpers in lib/command-scan.sh
  local VAR_TAINT=$'\n'
  local BASE_UNKNOWN=0 chain="" blk=0 kw=0 prevasg=0 bt=0 vun n k j
  n=0
  while IFS= read -r line && IFS= read -r kline <&3; do
    seps[n]="${line%%$'\t'*}" plains[n]="${line#*$'\t'}" keeps[n]="${kline#*$'\t'}"
    n=$((n + 1))
  done <<< "$SCAN_PLAIN" 3<<< "$SCAN_KEEP"
  for ((k = 0; k < n; k++)); do
    sep="${seps[k]}"
    # A backtick substitution is a subshell too: its links open and close it.
    next="$sep"
    if [ "$sep" = '`' ]; then
      if [ "$bt" = 0 ]; then next='(' bt=1; else next=')' bt=0; fi
    fi
    case "$next" in
      '(') scopes+=("$BASE_UNKNOWN:$BASE_DIR") helds+=("$held") held_olds+=("$held_old") olds+=("$old") homes+=("$home") cd_keeps+=("$CD_KEEP") ;;
      ')')
        if [ "${#scopes[@]}" -gt 0 ]; then
          i=$((${#scopes[@]} - 1))
          base_to "${scopes[i]}"
          held="${helds[i]}" held_old="${held_olds[i]}" old="${olds[i]}" home="${homes[i]}" CD_KEEP="${cd_keeps[i]}"
          unset "scopes[i]" "helds[i]" "held_olds[i]" "olds[i]" "homes[i]" "cd_keeps[i]"
        fi
        ;;
    esac
    case "$sep" in
      '('|'{') blk=$((blk + 1)) ;;
      ')'|'}') [ "$blk" = 0 ] || blk=$((blk - 1)) ;;
    esac
    case "$sep" in +|r) ;; *) chain="$chain$sep" ;; esac
    cd_step "$next"
    if ! cd_link "$sep" && [ -n "$held" ] && ! cd_sure "$sep"; then
      # `cd <dir> || exit`: the script goes on only inside <dir> (#919).
      if [ "$BASE_UNKNOWN" = 1 ] || ! cd_or_exits "$k"; then
        # Past home, only a cd further down is known to leave it behind.
        if [ -n "$home" ] && [[ "$held" == 1:* || "$BASE_DIR/" != "${held#*:}/"* ]]; then
          held="1:$home"
        fi
        base_to "$held"
        [ "$BASE_UNKNOWN" = 1 ] || BASE_UNKNOWN=2
        old="$held_old"
      else
        home="${home:-${held#*:}}"
      fi
      held=""
    fi

    # Variables (#623). The raw words: strip_command_prefix_to drops assignments.
    set -f
    # shellcheck disable=SC2206 # word splitting is the point; globbing is off
    words=(${plains[k]}) kwords=(${keeps[k]})
    set +f
    [ "${#words[@]}" -gt 0 ] || continue
    case " ${plains[k]}" in *[[:space:]]'#'*) cd_lost || : ;; esac
    [ "${#kwords[@]}" -eq "${#words[@]}" ] || kwords=("${words[@]}")
    case "${words[0]}" in
      'if'|'while'|'until'|'for'|'case'|'select') kw=$((kw + 1)) ;;
      'fi'|'done'|'esac') [ "$kw" = 0 ] || kw=$((kw - 1)) ;;
    esac
    vun=0
    if [ "$blk" = 0 ] && [ "$kw" = 0 ] && [ "$sep" != r ]; then
      case "$chain" in
        '&&') vun="$prevasg" ;;
        *[!\;n^]*|'') ;;
        *) vun=1 ;;
      esac
      case "${seps[k+1]:-}" in '|'|'&') vun=0 ;; esac
    fi
    prevasg=0
    [ "$sep" = r ] || chain=""
    j=0
    while [ "$j" -lt "${#words[@]}" ] && [[ "${words[j]}" =~ ^[A-Za-z_][A-Za-z0-9_]*= ]]; do j=$((j + 1)); done
    if [ "$j" -ge "${#words[@]}" ]; then
      # A statement of assignments. A value cut off by a substitution
      # (`W=$(pwd)`) is not the whole value.
      for ((i = 0; i < j; i++)); do
        word="${words[i]%%=*}"
        if [ "$i" = $((j - 1)) ]; then
          case "${seps[k+1]:-}" in '`'|'(') var_taint "$word"; continue ;; esac
        fi
        if [ "$vun" = 1 ]; then var_assign "$word" "${kwords[i]#*=}"; else var_taint "$word"; fi
      done
      prevasg="$vun"
      continue
    fi
    case "${words[j]##*/}" in
      export|declare|typeset|local|readonly)
        # An option may change what the value means (`-n`, `-i`, `-a`).
        for ((i = j + 1; i < ${#words[@]}; i++)); do
          case "${words[i]}" in [-+]*) vun=0 ;; esac
        done
        for ((i = j + 1; i < ${#words[@]}; i++)); do
          if [[ ! "${words[i]}" =~ ^[A-Za-z_][A-Za-z0-9_]*= ]]; then
            var_words "${kwords[i]}"
          elif [ "$vun" = 1 ]; then
            var_assign "${words[i]%%=*}" "${kwords[i]#*=}"
          else
            var_taint "${words[i]%%=*}"
          fi
        done ;;
      *) var_words "${kwords[@]:j}" ;;
    esac

    strip_command_prefix_to seg "${plains[k]}"
    [ -n "$seg" ] || continue
    strip_command_prefix_to kseg "${keeps[k]}"

    # Split as `read -a` does, without a here-string per segment (a temp
    # file each in bash 3.2) and with no glob expansion.
    set -f
    # shellcheck disable=SC2206 # word splitting is the point; globbing is off
    words=($seg) kwords=($kseg)
    set +f
    [ "${#words[@]}" -gt 0 ] || continue
    if [ "${#kwords[@]}" -ne "${#words[@]}" ]; then
      kwords=("${words[@]}")
    fi
    # A redirect before the command name, or after a brace group or subshell
    # (`{ ...; } >> f` leaves `>> f` as a segment of its own): its target is
    # written whatever runs, and the word after it is the command name.
    while [ "${#words[@]}" -gt 0 ] && [[ "${words[0]}" =~ ^[0-9]*\>{1,2} ]]; do
      if [[ "${words[0]}" =~ ^[0-9]*\>{1,2}$ ]]; then
        if [ "${#words[@]}" -ge 2 ]; then
          operand_to dw "${kwords[1]}"
          emit_target "$dw"
        fi
        words=("${words[@]:2}")
        kwords=("${kwords[@]:2}")
      else
        [[ "${kwords[0]}" =~ ^[0-9]*\>{1,2}(.*)$ ]]
        operand_to dw "${BASH_REMATCH[1]}"
        emit_target "$dw"
        words=("${words[@]:1}")
        kwords=("${kwords[@]:1}")
      fi
    done
    [ "${#words[@]}" -gt 0 ] || continue
    case "${words[0]}" in
      popd) unread_cd_base ;;
      cd|pushd)
        # In a pipeline or a background job: a subshell's cd.
        if [ "$sep" = '|' ]; then
          # zsh runs the last stage in this shell.
          unread_cd_base
          [ -z "$home" ] || base_to "1:$home"
          continue
        fi
        case "${seps[k+1]:-}" in '|'|'&') continue ;; esac
        i=1
        while [ "$i" -lt "${#words[@]}" ] && [[ "${words[$i]}" == -?* ]]; do i=$((i + 1)); done
        # next: where the cd goes, as base_to reads it; empty when it stays.
        next="" fresh=0
        if [ "$i" -lt "${#words[@]}" ]; then
          decode_word_to dw "${kwords[$i]}"
          # A variable assigned earlier (#623). One left unresolved, a
          # substitution or a glob: the directory is unknown.
          if [[ "$dw" == *'$'* ]] && ! expand_vars_to dw "$dw" "${kwords[$i]}"; then
            next="1:$BASE_DIR"
          elif [ "${words[0]}:$dw" = cd:- ]; then
            # $OLDPWD: where the last cd started, unknown before the first.
            next="${old:-1:$BASE_DIR}"
            home="${home:-$home_old}"
            [ -z "$home" ] || next=""
          else
            case "$dw" in *'`'*|*[\*\?\[]*) next="1:$BASE_DIR" ;; esac
          fi
          # From an unknown directory, a relative one is unknown too.
          if [ -z "$next" ] && [ "$BASE_UNKNOWN" = 1 ]; then
            case "$dw" in /*|\~|\~/*) ;; *) next="1:$BASE_DIR" ;; esac
          fi
          # `pushd +N` rotates the stack: no literal directory.
          if [ -z "$next" ] && [[ "$dw" != +* ]] && cd_target_to dest "$BASE_DIR" "$dw"; then
            if [ "$CD_LEXICAL" = 1 ] && [ -z "$held" ]; then
              held="$BASE_UNKNOWN:$BASE_DIR" held_old="$old" fresh=1
            fi
            next="0:$dest"
            # An existing directory named in full: no doubt is left.
            case "$held$CD_LEXICAL$dw" in 0/*) home_old="${home:-$home_old}" home="" ;; esac
            # Not a target: a checkout this command reaches, for the status diff.
            printf 'cd:%s\n' "$dest"
          elif [ -z "$next" ] && [ "$BASE_UNKNOWN" = 0 ] && [[ "$dw" != +* ]]; then
            BASE_UNKNOWN=2
          fi
        elif [ "${seps[k+1]:-}" = '`' ]; then
          # cd `...`: a substitution names the directory.
          next="1:$BASE_DIR"
        fi
        case "$next" in
          0:*) cd_ran "${plains[k]}" "$fresh" ;;
          *)
            unread_cd_base
            next="${next:+1:$BASE_DIR}" ;;
        esac
        # Unresolved: the command may reach any checkout (#978).
        case "$next" in 1:*) printf 'cd:\n' ;; esac
        if [ -n "$home" ]; then case "$next" in ''|1:*) next="1:$home" ;; esac; fi
        if [ -n "$next" ]; then
          old="$BASE_UNKNOWN:$BASE_DIR"
          base_to "$next"
          # The chain's end cannot undo an unknown cd that ran in it.
          if [ "$BASE_UNKNOWN" = 1 ] && [ -n "$held" ]; then held="1:${held#*:}"; fi
        fi
        continue ;;
      mkdir|git)
        # From an unknown directory, a relative path it creates is unknown.
        if [ "$BASE_UNKNOWN" != 1 ] && { [ "${words[0]}" = mkdir ] || [ "${words[1]:-}" = worktree ]; }; then
          dws=()
          for ((i = 0; i < ${#kwords[@]}; i++)); do
            decode_word_to dw "${kwords[$i]}"
            if [[ "$dw" == *'$'* ]] && ! expand_vars_to dw "$dw" "${kwords[$i]}"; then :; fi
            dws+=("$dw")
          done
          cd_note_made "$BASE_DIR" "${dws[@]}"
        fi ;;
    esac

    verb="${words[0]##*/}"
    # Past home: any other way to change the directory, a command name the
    # scan cannot read (Q, a variable), or a link, which a later word may name.
    if [ -n "$home" ]; then
      case "$verb" in *Q*|*'$'*|chdir) base_to "1:$home" ;; esac
      case " ${words[*]} " in
        ' . '*|*' time . '*|*' command . '*|*' builtin . '*|*' eval '*|*' source '*|*' cd '*|*' pushd '*|*' popd '*|*' ln '*)
          base_to "1:$home" ;;
      esac
    fi
    # shellcheck disable=SC2034 # read by cd_target_to in lib/hook-core.sh
    case "$verb" in
      mkdir) ;;
      git) [ "${words[1]:-} ${words[2]:-}" = "worktree add" ] || CD_OPAQUE=1 ;;
      *) CD_OPAQUE=1 ;;
    esac
    ops=()
    skip=0
    inplace=0
    for ((i = 1; i < ${#words[@]}; i++)); do
      word="${words[$i]}"
      if [ "$skip" -eq 1 ]; then
        skip=0
        continue
      fi
      # Redirects: `>` or `2>>` alone takes the next word as its target, an
      # attached one (`>out.ts`) the rest of the word. `2>&1` and `>&2` never
      # get here with a target: the split on `&` leaves nothing after `>`.
      if [[ "$word" =~ ^[0-9]*\>{1,2}$ ]]; then
        if [ $((i + 1)) -lt "${#words[@]}" ]; then
          operand_to dw "${kwords[$((i + 1))]}"
          emit_target "$dw"
        fi
        skip=1
        continue
      fi
      if [[ "$word" =~ ^[0-9]*\>{1,2}(.+)$ ]]; then
        [[ "${kwords[$i]}" =~ ^[0-9]*\>{1,2}(.*)$ ]]
        operand_to dw "${BASH_REMATCH[1]}"
        emit_target "$dw"
        continue
      fi
      case "$word" in
        *'>'*)
          # Attached mid-word (`x>out.ts`): only an unquoted target is readable.
          [[ "${word##*>}" == *Q* ]] || emit_target "${word##*>}"
          continue
          ;;
        '<'|*'<') skip=1; continue ;;
        *'<'*) continue ;;
        -*)
          # -i anywhere among the options, alone or bundled (-ni, -pi,
          # -i.bak). Perl's -M/-m take a module name, which may hold an i.
          if { [ "$verb" = sed ] && { [[ "$word" =~ ^-[a-zA-Z]*i ]] || [[ "$word" == --in-place* ]]; }; } \
              || { [ "$verb" = perl ] && [[ ! "$word" =~ ^-[Mm] ]] && [[ "$word" =~ ^-[a-zA-Z]*i ]]; }; then
            inplace=1
          fi
          case "$verb:$word" in
            # Options that take the next word as their value. patch -o names
            # the file it writes.
            patch:-o|patch:--output)
              if [ $((i + 1)) -lt "${#words[@]}" ]; then
                operand_to dw "${kwords[$((i + 1))]}"
                emit_target "$dw"
              fi
              skip=1
              ;;
            patch:-[idprBDFVYzg]|install:-[mogS]|touch:-[rtd]|truncate:-[sr]|ln:-S) skip=1 ;;
          esac
          continue
          ;;
      esac
      # bash expands a tilde after the `=` of dd's of= (an assignment-shaped
      # word); a quoted one stays literal.
      if [ "$verb" = dd ] && [[ "${kwords[$i]}" == of=* ]]; then
        operand_to dw "${kwords[$i]#of=}"
        ops+=("of=$dw")
        continue
      fi
      operand_to dw "${kwords[$i]}"
      ops+=("$dw")
    done
    [ "${#ops[@]}" -gt 0 ] || continue
    last="${ops[${#ops[@]}-1]}"

    case "$verb" in
      sed|perl)
        # The script is an operand too unless -e gave it; it is not a file.
        [ "$inplace" -eq 1 ] || continue
        for word in "${ops[@]}"; do emit_target "$word" must-exist; done
        ;;
      tee|rm|touch|truncate)
        for word in "${ops[@]}"; do emit_target "$word"; done
        ;;
      dd)
        for word in "${ops[@]}"; do
          case "$word" in of=*) emit_target "${word#of=}" ;; esac
        done
        ;;
      ln)
        # One operand links into the current directory, under its name.
        if [ "${#ops[@]}" -eq 1 ]; then
          # `./`: a name like ~cfg is a file here, not a home.
          emit_target "./$(basename "$last")"
          continue
        fi
        target_path_to dest "$last" || continue
        if [ -d "$dest" ] && [ ! -L "$dest" ]; then
          for ((i = 0; i < ${#ops[@]} - 1; i++)); do
            emit_target "$last/$(basename "${ops[$i]}")"
          done
        else
          emit_target "$last"
        fi
        ;;
      mv|cp|rsync|install)
        # A move deletes its sources: those are changes too.
        if [ "$verb" = mv ]; then
          for word in "${ops[@]}"; do emit_target "$word"; done
        fi
        target_path_to dest "$last" || continue
        if [ -d "$dest" ]; then
          for ((i = 0; i < ${#ops[@]} - 1; i++)); do
            emit_target "$last/$(basename "${ops[$i]}")"
          done
        elif [ "$verb" != mv ]; then
          emit_target "$last"
        fi
        ;;
      patch)
        # patch [options] [originalfile [patchfile]]
        emit_target "${ops[0]}" must-exist
        ;;
    esac
  done
  return 0
}
