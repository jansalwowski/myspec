#!/usr/bin/env bash
# fewer-starts.sh
# Sourced by the slow suites. Not a suite. A Mac starts about 750 programs a
# second in all (measured, 14 cores), and 2 to 4 processes side by side reach
# that, so in a full run the number of programs the suites start sets the
# time. These helpers do the same work in the shell. For one suite on its
# own, running its parts side by side saves more: parts.sh.
#
#   in_fork <script> [arg...] -> `bash <script> [arg...]` without starting
#       bash: a fork of the suite sources the script, after it drops what a
#       new bash would not have (the suite's unexported variables, functions
#       and shell options). $0 stays the suite's and $$ its process id, so a
#       script that reads either needs a real bash. Each suite keeps a check
#       that runs the script as the harness does. Not in an `if`, `||` or
#       `&&`, where bash ignores the script's `set -e`:
#       `out=$(… | in_fork "$HOOK")`.
#   tgrep <grep args> -> grep, in the shell for the forms the checks use:
#       -q or -c, with or without F, E or x, one pattern, and stdin or one
#       file. Anything else (another option, a pattern bash may read its own
#       way) goes to grep. A suite that only runs scripts as processes writes
#       `grep() { tgrep "$@"; }`; one that sources a lib must not, or the lib
#       would use it too.
#   json_enc <var> <text> -> sets <var> to the text as a JSON string, as
#       `jq -Rs .` prints it
#
# bash 3.2 compatible (macOS /bin/bash).

in_fork() (
  _if_script="$1"
  shift
  set +e +u +o pipefail
  IFS=$' \t\n'
  # shellcheck disable=SC2046 # one name per word
  unset -f $(compgen -A function)
  # shellcheck disable=SC2046
  _if_env=" "$(printf '%s ' $(compgen -e))
  for _if_n in $(compgen -v); do
    case "$_if_n" in
      # What bash sets itself, and this function's own.
      BASH*|COMP_*|DIRSTACK|EUID|FUNCNAME|GROUPS|HIST*|HOSTNAME|HOSTTYPE|IFS|LINENO|MACHTYPE|OPTERR|OPTIND|OSTYPE) continue ;;
      PATH|PIPESTATUS|PPID|PS4|PWD|RANDOM|SECONDS|EPOCH*|SRANDOM|SHELLOPTS|SHLVL|TERM|UID|_|_if_*) continue ;;
    esac
    case "$_if_env" in *" $_if_n "*) ;; *) unset "$_if_n" ;; esac
  done
  unset _if_env _if_n
  # shellcheck source=/dev/null
  . "$_if_script" "$@"
)

tgrep() {
  local mode=${1-} re=B line n=0 text="" pat
  # $mode ends as q or c, $re as F (string), X (whole line) or E (regex).
  case "$mode" in
    -q|-c) ;;
    -qF|-Fq|-cF) re=F ;;
    -qxF|-qFx|-cxF|-xqF) re=X ;;
    -qE|-Eq|-cE|-Ec) re=E ;;
    *) command grep "$@"; return ;;
  esac
  case "$mode" in *q*) mode=q ;; *) mode=c ;; esac
  if [ "${2-}" = -- ]; then
    [ $# -ge 3 ] && [ $# -le 4 ] || { command grep "$@"; return; }
    pat=$3 line=${4-}
  else
    case "${2-}" in -*) command grep "$@"; return ;; esac
    [ $# -ge 2 ] && [ $# -le 3 ] || { command grep "$@"; return; }
    pat=$2 line=${3-}
  fi
  case "$re$pat" in
    *$'\n'*|?) command grep "$@"; return ;;
    # A basic regex of plain characters, after an optional ^.
    B*[][\\.*$^]*) case "${pat#^}" in *[][\\.*$^]*) command grep "$@"; return ;; esac ;;
    E*\\[a-zA-Z0-9\<\>]*) command grep "$@"; return ;;
  esac
  if [ "$re" = E ]; then
    [[ "" =~ $pat ]]
    [ $? -ne 2 ] || { command grep "$@"; return; }  # not a valid regex
  fi
  if [ "$re" = B ]; then case "$pat" in ^*) re=S pat=${pat#^} ;; *) re=F ;; esac; fi
  if [ -n "$line" ]; then
    [ -f "$line" ] && [ -r "$line" ] || { command grep "$@"; return; }
    IFS= read -r -d '' text < "$line"
  else
    IFS= read -r -d '' text
  fi
  # A string on any line is a string in the text.
  if [ "$mode$re" = qF ]; then
    [ -n "$text" ] || return 1
    case "$text" in *"$pat"*) return 0 ;; *) return 1 ;; esac
  fi
  if [ -n "$text" ]; then
    text=${text%$'\n'}
    while IFS= read -r line; do
      case "$re" in
        F) case "$line" in *"$pat"*) ;; *) continue ;; esac ;;
        S) case "$line" in "$pat"*) ;; *) continue ;; esac ;;
        X) [ "$line" = "$pat" ] || continue ;;
        E) [[ "$line" =~ $pat ]] || continue ;;
      esac
      n=$((n + 1))
      [ "$mode" = c ] || return 0
    done <<< "$text"
  fi
  [ "$mode" = q ] || printf '%s\n' "$n"
  [ "$n" -gt 0 ]
}

json_enc() {
  local _je_s="$2"
  _je_s=${_je_s//\\/\\\\}; _je_s=${_je_s//\"/\\\"}; _je_s=${_je_s//$'\n'/\\n}
  _je_s=${_je_s//$'\t'/\\t}; _je_s=${_je_s//$'\r'/\\r}
  case "$_je_s" in *[[:cntrl:]]*) echo "FATAL: json_enc: control character in: $2" >&2; exit 1 ;; esac
  printf -v "$1" '"%s"' "$_je_s"
}
