#!/usr/bin/env bash
# health-watch.sh
# Sourced, never run, after lib/hook-core.sh and lib/session-event.sh. The
# ledger of slow checks that every session and worktree of a checkout shares,
# and the questions asked of it (docs/health-watch.md).
#
# Writers: hooks/watch-slow-checks.sh, lib/verify-suite.sh and the stop gate
# (lib/stop-gate/run.sh). Readers: the same, and lib/bootstrap-scan.sh.
#
# Ledger: .claude/state/slow-checks.tsv in the main checkout (beside the
# sessions directory, session_dir). One line per event, in the session-state
# file's format (lib/session-event.sh): type, epoch seconds, key=value
# fields, a final ".".
#   check  key=<command key> ms=<duration> exit=<code|timeout|unknown> via=hook|suite|stop
#          session=<id> agent=<agent id> branch=<branch>
#   told   key=<command key> session=<id> agent=<agent id>
# An append is one short line to a file opened with O_APPEND, so concurrent
# writers do not mix. Past HW_MAX_BYTES the file becomes slow-checks.old.tsv,
# replacing the one before it; readers read both. Two writers that pass the
# limit in the same instant can rotate twice and lose old history, never a
# new line.
#
# bash 3.2 compatible (macOS /bin/bash).
# SC2034: the HW_* results are read by the sourcing scripts. SC2016: the
# single-quoted programs are awk.
# shellcheck disable=SC2034,SC2016

if ! declare -F scan_segments_to >/dev/null 2>&1; then
  # shellcheck source=lib/command-scan.sh
  . "$HOOK_LIB/command-scan.sh"
fi

HW_MAX_BYTES=262144
HW_WINDOW=604800   # 7 days: the runs a note and the bootstrap line count

# hw_init <home> <checkout> -> HW_FILE, and HW_LIMIT_MS, the time from which a
# check is slow. Fails when the watch is off: feedback.healthWatch false, or
# MYSPEC_DISABLE_HEALTH_WATCH=1 (its session override).
hw_init() {
  local on="" secs="" dir
  read_setting feedback "$2" || return 1
  payload_parse "$SETTING" on=.healthWatch secs=.slowCheckSeconds
  [ "$on" != false ] || return 1
  # A whole number from 30 up: the hook looks at no command under 30 s.
  secs=${secs%%.*}
  [[ "$secs" =~ ^[1-9][0-9]{0,5}$ ]] || secs=120
  [ "$secs" -ge 30 ] || secs=30
  HW_LIMIT_MS=$((secs * 1000))
  dir=$(session_dir "$1")
  HW_FILE="${dir%/*}/slow-checks.tsv"
}

# hw_duration_to <var> <ms> -> "45s", "17m 20s", "1h 12m".
hw_duration_to() {
  local _hd_s=$(( ($2 + 500) / 1000 )) _hd_out
  if [ "$_hd_s" -lt 60 ]; then _hd_out="${_hd_s}s"
  elif [ "$_hd_s" -lt 3600 ]; then _hd_out="$((_hd_s / 60))m $((_hd_s % 60))s"
  else _hd_out="$((_hd_s / 3600))h $((_hd_s % 3600 / 60))m"; fi
  printf -v "$1" '%s' "$_hd_out"
}

# --- the command key ----------------------------------------------------------

# A word that names a check in any stack: a test-like word on its own or as
# part of a script, target or path name, or a tool that only checks.
HW_CHECK_WORD='(^|[/:._-])([Tt]ests?|[Ss]pecs?|suites?|checks?|lint|typecheck|verify|e2e)([/:._-]|$)|[a-z]Tests?$'
HW_CHECK_TOOL='^(jest|vitest|mocha|ava|karma|cypress|playwright|pytest|tox|nox|unittest|phpunit|pest|paratest|behat|phpstan|psalm|rspec|rubocop|ctest|bats|shellcheck|eslint|stylelint|biome|oxlint|tsc|vue-tsc|mypy|pyright|ruff|flake8|pylint|golangci-lint|clippy|vet|ktlint|detekt|checkstyle|swiftlint|dialyzer|credo)$'
HW_SECRET='[Tt][Oo][Kk][Ee][Nn]|[Ss][Ee][Cc][Rr][Ee][Tt]|[Pp][Aa][Ss][Ss]|[Pp][Ww][Dd]|[Kk][Ee][Yy]|[Aa][Uu][Tt][Hh]|[Cc][Rr][Ee][Dd]|[Cc][Oo][Oo][Kk][Ii][Ee]|[Ss][Ii][Gg][Nn][Aa][Tt]|[Dd][Ss][Nn]'
# A redirection: the operator alone (its target is the next word), or with
# the target attached.
HW_REDIR_ALONE='^([0-9]*|&)(<|>|>>|<<<?|>[|])&?$'
HW_REDIR='^([0-9]*|&)[<>]'

# hw_roots <checkout> -> HW_ROOTS: every worktree of the repository, linked
# ones before the main checkout that may hold them, then the checkout itself
# (git lists the git dir in its place with --separate-git-dir). In a submodule
# they are its superproject's, so its directory is part of its keys: the two
# share one ledger.
hw_roots() {
  local line root=$1
  ! outer_checkout_facts "$1" || root=$CF_ROOT
  HW_ROOTS=()
  while IFS= read -r line; do
    case "$line" in "worktree "*) HW_ROOTS=("${line#worktree }" ${HW_ROOTS[@]+"${HW_ROOTS[@]}"}) ;; esac
  done < <(git -C "$root" worktree list --porcelain 2>/dev/null)
  HW_ROOTS+=("$root" "$1")
}

# _hw_mask <word> <word before it> -> _HW_W, the word without worktree
# prefixes and secrets. A key is shown and stored, so a value that may be a
# secret goes: two commands that then share a key are the smaller harm.
_hw_mask() {
  local r re pre rest n=0 piece last out=""
  _HW_W=$1
  for r in "${HW_ROOTS[@]}"; do
    [ "$_HW_W" != "$r" ] || _HW_W=.
    r="$r/"
    _HW_W=${_HW_W//"$r"/}
  done
  # The value of the option before it: `--password x`, `-H x`, `-e NAME=x`.
  re="^--?[A-Za-z0-9_-]*($HW_SECRET)[A-Za-z0-9_-]*$"
  case "$2" in
    --passWithNoTests) ;;
    -H|--header) _HW_W='***'; return ;;
    -e|--env|--build-arg) _HW_W=${_HW_W%%=*} ;;
    -u|--user) case "$_HW_W" in *:*) _HW_W='***'; return ;; esac ;;
    *) if [[ "$2" =~ $re ]]; then _HW_W='***'; return; fi ;;
  esac
  case "$_HW_W" in
    --header=*) _HW_W='--header=***'; return ;;
    -p?*) _HW_W='-p***'; return ;;
  esac
  # NAME=value: every name before a "=" is looked at, and an option's own
  # NAME=value (`--env=NAME=x`, `-eNAME=x`) loses the value whatever its name.
  re='^-e[A-Za-z_]'
  [[ ! "$_HW_W" =~ $re ]] || n=1
  pre="" rest=$_HW_W
  while [ "$rest" != "${rest#*=}" ]; do
    pre="$pre${rest%%=*}=" rest=${rest#*=} n=$((n + 1))
    if [[ "$pre" =~ $HW_SECRET ]] || { [ "$n" -ge 2 ] && [ "${_HW_W#-}" != "$_HW_W" ]; }; then
      _HW_W="$pre***"
      break
    fi
  done
  # `Name: value`, `Api-Key:value`.
  re='^[A-Za-z][A-Za-z0-9_-]*:[[:space:]]'
  if [[ "$_HW_W" =~ $re ]]; then _HW_W="${_HW_W%%:*}: ***"; fi
  re="^[^:/]*($HW_SECRET)[^:/]*:."
  if [[ "$_HW_W" =~ $re ]]; then _HW_W="${_HW_W%%:*}:***"; fi
  # user:password@host, with and without a scheme.
  re=':[^[:space:]]*@'
  case "$_HW_W" in
    *://*@*) _HW_W="${_HW_W%%://*}://***@${_HW_W##*@}" ;;
    *) if [[ "$_HW_W" =~ $re ]]; then _HW_W="***@${_HW_W##*@}"; fi ;;
  esac
  re='(^|[^A-Za-z0-9])((gh[pousr]_|github_pat_|sk-|xox[a-z]-|AKIA|eyJ)[A-Za-z0-9_-]{12,}|[0-9a-f]{32,})|[Bb]earer '
  if [[ "$_HW_W" =~ $re ]]; then _HW_W='***'; fi
  # A quoted word that holds a command line: each of its words on its own.
  case "$_HW_W" in
    *' '*)
      rest=$_HW_W last=""
      while [ -n "$rest" ]; do
        piece=${rest%% *}
        case "$rest" in *' '*) rest=${rest#* } ;; *) rest="" ;; esac
        _hw_mask "$piece" "$last"
        out="$out${out:+ }$_HW_W" last=$piece
      done
      _HW_W=$out ;;
  esac
}

# _hw_dir_to <var> <dir> -> the directory relative to its worktree ("" for the
# root). In none: its last name alone, or in a container (HW_IN_CONTAINER) the
# whole path, "" for the one the container starts in.
_hw_dir_to() {
  local _hd_r
  if [ "${HW_IN_CONTAINER:-0}" = 1 ]; then printf -v "$1" '%s' "${2#/-}"; return; fi
  for _hd_r in "${HW_ROOTS[@]}"; do
    case "$2/" in "$_hd_r/"*) _hd_r=${2#"$_hd_r"}; printf -v "$1" '%s' "${_hd_r#/}"; return ;; esac
  done
  printf -v "$1" '%s' "${2##*/}"
}

# _hw_is_check <word>... -> 0 when the command word and its arguments look
# like a check. Only the first 7 words count, options left out.
# verify-suite.sh is left out: it records each of its checks itself.
_hw_is_check() {
  local w n=0 tool
  case " $* " in *" install "*|*" add "*|*" upgrade "*|*"/verify-suite.sh "*) return 1 ;; esac
  case "${1##*/}" in
    docker|docker-compose|podman|podman-compose|kubectl)
      case " $* " in *" exec "*|*" run "*) ;; *) return 1 ;; esac ;;
  esac
  for w in "$@"; do
    case "$w" in -*) continue ;; esac
    n=$((n + 1))
    [ "$n" -le 7 ] || return 1
    tool=${w##*/}
    if [[ "$w" =~ $HW_CHECK_WORD ]] || [[ "${tool%.*}" =~ $HW_CHECK_TOOL ]]; then return 0; fi
  done
  return 1
}

# _hw_cd_to <var> <segment> -> the word a `cd` segment names ("" for `cd`
# alone). Fails when the segment is no cd.
_hw_cd_to() {
  local _hc_re='^(cd|pushd)([[:space:]]+(--[[:space:]]+)?([^[:space:]<>]+))?([[:space:]]|$)' _hc_w
  strip_command_prefix_to _hc_w "$2"
  [[ "$_hc_w" =~ $_hc_re ]] || return 1
  decode_word_to "$1" "${BASH_REMATCH[4]}"
}

# _hw_undo_cds <dir> -> HW_AFTER, for a command that ended in <dir>: entry k
# is the directory after its k-th `cd` outside a subshell, entry 0 the one it
# started in, as far back as the words tell. A `cd ..` came from a child git
# does not name: "<dir>/?". HW_AFTER is empty when <dir> is not where these
# cds lead (the shell was put back).
_hw_undo_cds() {
  local k depth=0 to cur=$1 part abs
  local -a cds=()
  HW_AFTER=()
  for ((k = 0; k < ${#segs[@]}; k++)); do
    case "${links[k]}" in '(') depth=$((depth + 1)) ;; ')') depth=$((depth - 1)) ;; esac
    if [ "$depth" -eq 0 ] && _hw_cd_to to "${segs[k]}"; then cds+=("x$to"); fi
  done
  k=${#cds[@]}
  HW_AFTER[k]=$cur
  while [ "$k" -gt 0 ]; do
    to=${cds[k - 1]#x}
    case "$to" in
      -|*'$'*|*'`'*|*[*?]*) return 0 ;;
      ''|/*|\~|\~/*)
        cd_word_to abs "$cur" "$to" && abs=$(physical_dir "$abs") && [ "$abs" = "$cur" ] || HW_AFTER=()
        return 0 ;;
    esac
    to=${to%/}
    while [ -n "$to" ]; do
      part=${to##*/}
      case "$to" in */*) to=${to%/*} ;; *) to="" ;; esac
      case "$part" in
        ''|.) ;;
        ..) cur="$cur/?" ;;
        "${cur##*/}") cur=${cur%/*} ;;
        *) case "$cur" in *'/?') cur=${cur%/*} ;; *) HW_AFTER=(); return 0 ;; esac ;;
      esac
    done
    k=$((k - 1))
    HW_AFTER[k]=$cur
  done
}

# hw_key <command> <dir> [after] -> reads the command (after hw_roots), run
# in <dir>, or with "after" ending there (_hw_undo_cds):
#   HW_ALL    its key: each segment that does work, without `cd`, output
#             filters, env assignments, redirections, launchers, secrets and
#             worktree prefixes, joined with " && ". A segment run below the
#             root is led by "(<dir>) "
#   HW_CHECK  the same, of the segments that look like a check, or ""
#   HW_WAIT   1 when the command waits or loops, so its time is not a check's
#   HW_MASKED 1 when exit 0 does not say that the check passed: something
#             runs after it whatever it returned (`| tail`, `; echo`, `|| true`)
hw_key() {
  local dir=$2 scan line link seg cur="" last='^' i n=0 depth=0 pipefail=0 seen=0 rest=""
  local -a segs=() links=() scopes=() HW_AFTER=()
  HW_ALL="" HW_CHECK="" HW_WAIT=0
  [ "${_HW_NESTED:-0}" != 0 ] || HW_MASKED=0
  scan_segments_to scan "$1" keep || return 1
  while IFS= read -r line; do
    link=${line%%$'\t'*} seg=${line#*$'\t'}
    case "$link" in
      +) cur="$cur$seg" ;;
      r) cur="$cur&$seg" ;;
      *) segs+=("$cur"); links+=("$last"); cur=$seg last=$link ;;
    esac
  done <<< "$scan"
  segs+=("$cur") links+=("$last")
  [ "${3:-}" != after ] || _hw_undo_cds "$dir"
  dir=${HW_AFTER[0]:-$dir}
  for ((i = 0; i < ${#segs[@]}; i++)); do
    seg=${segs[i]}
    case "${links[i]}" in
      '(') scopes[depth]=$dir; depth=$((depth + 1)) ;;
      ')') if [ "$depth" -gt 0 ]; then depth=$((depth - 1)); dir=${scopes[depth]}; fi ;;
    esac
    if [ "$seen" = 1 ]; then
      case "${links[i]}" in
        '|') [ "$pipefail" = 1 ] || HW_MASKED=1 ;;
        '||'|'&') HW_MASKED=1 ;;
        ';'|n) [[ ! "$seg" =~ ^[[:space:]]*[^[:space:]#] ]] || HW_MASKED=1 ;;
      esac
    fi
    if _hw_cd_to line "$seg"; then
      if [ "$depth" -eq 0 ]; then n=$((n + 1)); fi
      if [ "$depth" -eq 0 ] && [ -n "${HW_AFTER[n]:-}" ]; then dir=${HW_AFTER[n]}
      elif cd_word_to line "$dir" "$line"; then
        norm_path_to line "$line"
        if [ "${HW_IN_CONTAINER:-0}" = 1 ] || [ -d "$line" ]; then dir=$line; fi
      fi
      continue
    fi
    case "$seg" in *set*pipefail*) pipefail=1 ;; esac
    _hw_segment "$seg"
    [ -z "$HW_ALL" ] || seen=1
  done
  # A check of filters alone (`! grep -r x src`) is named by them.
  [ -n "$HW_ALL" ] || HW_ALL=$rest
  HW_ALL=${HW_ALL:0:400} HW_CHECK=${HW_CHECK:0:400}
}

# _hw_nested <text before> <command> <dir> -> adds the keys of a command line
# another one runs (`bash -c "<command>"`) to HW_ALL and HW_CHECK.
_hw_nested() {
  local all=$HW_ALL check=$HW_CHECK waits=$HW_WAIT
  local _HW_NESTED=$((${_HW_NESTED:-0} + 1))
  hw_key "$2" "$3" || HW_ALL="" HW_CHECK=""
  HW_ALL="$all${HW_ALL:+${all:+ && }$1$HW_ALL}"
  HW_CHECK="$check${HW_CHECK:+${check:+ && }$1$HW_CHECK}"
  [ "$waits" = 0 ] || HW_WAIT=1
}

# _hw_segment <segment> -> hw_key's work on one segment that is no cd; reads
# its dir and adds to its rest.
_hw_segment() {
  local w prev="" skip=0 text out here i name lead
  local -a raw=() words=() plain=()
  strip_command_prefix_to text "$1"
  IFS=$' \t' read -r -a raw <<< "$text"
  for w in ${raw[@]+"${raw[@]}"}; do
    if [ "$skip" = 1 ]; then skip=0; continue; fi
    if [[ "$w" =~ $HW_REDIR_ALONE ]]; then skip=1; continue; fi
    [[ ! "$w" =~ $HW_REDIR ]] || continue
    case "$w" in '#'*) break ;; esac
    decode_word_to w "$w"
    if [ "${#words[@]}" -eq 0 ]; then
      # Launchers, with their options and limits, lead to the command.
      case "$w" in
        time|nice|nohup|env|command|exec|timeout|gtimeout|caffeinate|stdbuf|!) prev=launcher; continue ;;
        -*|[0-9]*) [ "$prev" != launcher ] || continue ;;
        [A-Za-z_]*=*) continue ;;
      esac
      prev=""
    fi
    case "$w" in --watch|--watchAll|--watch=true|--watchAll=true|--follow) HW_WAIT=1 ;; esac
    plain+=("$w")
    w=${w//$'\n'/ }
    _hw_mask "$w" "$prev"
    words+=("$_HW_W")
    prev=$w
  done
  [ "${#words[@]}" -gt 0 ] || return 0
  # A system tool by its path is the tool; a project's script/test is not the
  # builtin of that name.
  name=${words[0]}
  case "$name" in /bin/*|/usr/*|/opt/*) name=${name##*/} ;; esac
  case "$name" in
    while|until|for|wait|watch) HW_WAIT=1; return 0 ;;
    sleep)
      # A short sleep lets a server start; a longer one is the wait itself.
      [[ "${words[1]:-}" =~ ^[0-9]([.][0-9]+)?s?$ ]] || HW_WAIT=1
      return 0 ;;
    bash|sh|zsh|docker|docker-compose|podman|podman-compose|kubectl)
      # `bash -c "<command>"`, also in a container: the command inside counts.
      for ((i = 0; i + 2 < ${#words[@]}; i++)); do
        case "${words[i]##*/}" in bash|sh|zsh|ash|dash) ;; *) continue ;; esac
        [[ "${words[i + 1]}" =~ ^-[a-z]*c$ ]] || break
        [ "${_HW_NESTED:-0}" -lt 3 ] || break
        if [ "$i" -eq 0 ]; then _hw_nested "" "${plain[2]}" "$dir"; return 0; fi
        lead="${words[*]:0:i+2} "
        local HW_IN_CONTAINER=1
        _hw_nested "$lead" "${plain[i + 2]}" /-
        return 0
      done ;;
    popd|export|set|source|.|true|false|:|echo|printf|cat|tail|head|tee|grep|rg|egrep|sed|awk|wc|sort|uniq|less|cut|tr|date|ls|find|git|gh|glab|cp|mv|rm|mkdir|touch|jq|curl|wget|ssh|rsync|test|'['|'[['|then|do|done|fi|if|else|kill|pkill|exit|claude)
      rest="$rest${rest:+ && }${words[*]}"
      return 0 ;;
  esac
  _hw_dir_to here "$dir"
  out="${here:+($here) }${words[*]}"
  HW_ALL="$HW_ALL${HW_ALL:+ && }$out"
  ! _hw_is_check "${plain[@]}" || HW_CHECK="$HW_CHECK${HW_CHECK:+ && }$out"
}

# --- the ledger ----------------------------------------------------------------

# hw_append <type> [key=value...]: one line, after a rotation when due.
hw_append() {
  local size=0
  [ ! -f "$HW_FILE" ] || size=$(wc -c < "$HW_FILE")
  [ "$size" -le "$HW_MAX_BYTES" ] || mv -f "$HW_FILE" "${HW_FILE%.tsv}.old.tsv" 2>/dev/null || true
  _SE_FMT=tsv _SE_AT=$(date +%s)
  _session_line "$@" && _session_write "$HW_FILE" "$_SE_LINE"
}

# hw_record <checkout> <key> <ms> <exit> <via> [session] [agent]
hw_record() {
  hw_append check "key=$2" "ms=$3" "exit=$4" "via=$5" "session=${6:-}" "agent=${7:-}" \
    "branch=$(git -C "$1" symbolic-ref --quiet --short HEAD 2>/dev/null || printf detached)"
}

# The start of each awk program below: f[] holds a complete line's fields.
HW_AWK='
  BEGIN { FS = "\t" }
  function fields(  i, p) {
    split("", f)
    for (i = 3; i < NF; i++) { p = index($i, "="); f[substr($i, 1, p - 1)] = substr($i, p + 1) }
  }
  function median(a, n,  i, j, v) {
    for (i = 2; i <= n; i++) {
      v = a[i]
      for (j = i - 1; j > 0 && a[j] > v; j--) a[j + 1] = a[j]
      a[j + 1] = v
    }
    return n % 2 ? a[(n + 1) / 2] : int((a[n / 2] + a[n / 2 + 1]) / 2)
  }
  $NF != "." { next }
  { fields() }
'
_hw_awk() {  # _hw_awk <program>
  local file
  local -a files=()
  for file in "${HW_FILE%.tsv}.old.tsv" "$HW_FILE"; do [ ! -f "$file" ] || files+=("$file"); done
  [ "${#files[@]}" -gt 0 ] || files=(/dev/null)
  LC_ALL=C awk -v now="$(date +%s)" -v window="$HW_WINDOW" -v limit="$HW_LIMIT_MS" "$HW_AWK$1" "${files[@]}"
}

# hw_history <key> [session] [agent] -> what the ledger says of the key
# before this run: HW_RUNS slow runs in the window, by HW_AGENTS agents in
# HW_SESSIONS sessions, HW_TOTAL_MS together; HW_USUAL_MS, the median of
# HW_COUNTED earlier runs (HW_BASIS says which): the passing ones, or with
# fewer than 2 of them also those with an unknown result (`| tail` hides it)
# that took at least half as long as the longest, so a run that failed early
# does not make the usual time short; HW_TOLD, 1 when this session
# and agent had the note; HW_OTHER_AGO, the seconds since another one had it
# (-1 for none in the last day).
hw_history() {
  _session_esc "$1"
  read -r HW_RUNS HW_AGENTS HW_SESSIONS HW_TOTAL_MS HW_USUAL_MS HW_COUNTED HW_TOLD HW_OTHER_AGO HW_BASIS < <(
    export HW_K=$_SE_ESC HW_WHO="${2:-}/${3:-}"
    _hw_awk '
      f["key"] != ENVIRON["HW_K"] { next }
      { who = f["session"] "/" f["agent"] }
      $1 == "told" && who == ENVIRON["HW_WHO"] { told = 1 }
      $1 == "told" && who != ENVIRON["HW_WHO"] && now - $2 < 86400 { other = $2 }
      $1 != "check" { next }
      f["exit"] == "0" { ok[++n] = f["ms"] + 0 }
      f["exit"] == "0" || f["exit"] == "unknown" { any[++m] = f["ms"] + 0; if (any[m] > longest) longest = any[m] }
      f["ms"] + 0 >= limit && now - $2 < window {
        runs++; total += f["ms"]
        if (!(who in seen)) { seen[who] = 1; agents++ }
        if (!(f["session"] in s)) { s[f["session"]] = 1; sessions++ }
      }
      END {
        basis = "earlier passing runs"
        if (n < 2) {
          n = 0; basis = "earlier runs, some with an unknown result"
          for (i = 1; i <= m; i++) if (any[i] * 2 >= longest) ok[++n] = any[i]
        }
        printf "%d %d %d %.0f %.0f %d %d %d %s\n", runs, agents, sessions, total, n ? median(ok, n) : 0, n, told, other ? now - other : -1, basis
      }
    ')
}

# hw_slower <ms> <least difference in ms> -> 0 when the run took at least
# twice the usual time of 2 or more earlier runs (hw_history); HW_RATIO is "2.8".
hw_slower() {
  [ "$HW_COUNTED" -ge 2 ] && [ "$HW_USUAL_MS" -gt 0 ] || return 1
  [ "$1" -ge $((HW_USUAL_MS * 2)) ] && [ $(($1 - HW_USUAL_MS)) -ge "$2" ] || return 1
  HW_RATIO="$(($1 / HW_USUAL_MS)).$(($1 * 10 / HW_USUAL_MS % 10))"
}

# hw_worst -> up to 3 lines, the keys with 2 or more slow runs in the window
# that cost the most time: runs, sessions, median ms, total ms, seconds since
# the last, key (escaped), tab-separated.
hw_worst() {
  _hw_awk '
    $1 != "check" || f["ms"] + 0 < limit || now - $2 >= window { next }
    { k = f["key"]; runs[k]++; total[k] += f["ms"]; last[k] = $2; ms[k, runs[k]] = f["ms"] + 0
      if (!((k, f["session"]) in s)) { s[k, f["session"]] = 1; sessions[k]++ } }
    END {
      for (r = 0; r < 3; r++) {
        best = ""
        for (k in runs) if (runs[k] > 1 && (best == "" || total[k] > total[best])) best = k
        if (best == "") exit
        split("", a)
        for (i = 1; i <= runs[best]; i++) a[i] = ms[best, i]
        printf "%d\t%d\t%.0f\t%.0f\t%d\t%s\n", runs[best], sessions[best], median(a, runs[best]), total[best], now - last[best], best
        delete runs[best]
      }
    }
  '
}
