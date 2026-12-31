#!/usr/bin/env bash
# command-scan.sh
# Shared helpers for PreToolUse Bash hooks that need to decide "does this
# command RUN X?" rather than "does this string CONTAIN X?".
#
# The distinction is the whole point. A substring match fires on a verb inside
# a commit message, a PR body, or doc prose in a heredoc, and blocks a command
# that mutates nothing. Sourced by guard-worktree-context.sh and
# mark-code-changed.sh so the two cannot drift apart.
#
# Public API:
#   sanitize_command <<< "$cmd"        # blanks quoted spans + heredoc bodies
#   sanitize_command keep <<< "$cmd"   # same shape, quoted text kept (encoded)
#   split_segments                     # one "<link><TAB><segment>" line each
#   scan_segments_to VAR "$cmd" [keep] # both, into VAR; no awk for a plain command
#   scan_both_to PLAIN KEEP "$cmd"     # the same, the plain and the keep segments
#   decode_word "$word"                # undoes the keep-mode encoding
#   strip_command_prefix "$segment"    # drops then/do/else, FOO=bar, sudo
#   decode_word_to VAR "$word"         # the same two, into VAR: no subshell
#   strip_command_prefix_to VAR "$segment"
#   find_matching_segment "$cmd" pattern...   # echoes offending segment, if any
#   braces_to VAR "$cmd"               # ${NAME} written $NAME, before a scan
#   var_assign / var_taint / var_words / var_get_to / expand_vars_to
#                                      # variables assigned earlier (#445)
#
# Quoting nests through command substitution, as in the shell: in `x="$(echo
# "a > b")"` the inner quotes pair up inside the `$( … )`, at any depth
# (#382). A `$( … )` or backtick substitution inside double quotes is split
# open like an unquoted one, so the command in it is still scanned
# (`"$(git branch -D x)"`, `"$(bash -c "…")"`), while its own quoted text is
# blanked. `$(( … ))` and the rest of the double-quoted word stay one span.

# Blank out every span whose contents can never be a command: single-quoted
# spans, double-quoted spans, escaped characters, and heredoc bodies. Each
# becomes a placeholder token, so separators inside them (`;`, `&&`) cannot
# split a segment open and expose their text as a command position.
#
# `keep` mode is for reading ARGUMENTS (a `cd` target, a `bash -c` payload),
# never for matching verbs. It keeps each quoted span's text instead of the Q
# placeholder, but encodes whitespace and separator characters inside it as
# control bytes and prefixes the span with \035. Both modes therefore split
# into the same segments and the same words, so word N of a segment in one
# stream is word N in the other; decode_word turns an encoded word back into
# its text. A `$` inside a single-quoted span is encoded as \034, so a
# reader of the raw word can tell it from a `$` the shell expands.
#
# Past MAXLVL nested quotes and substitutions the scan stops and prints the
# command with its quote characters blanked, every word exposed: it fails
# closed instead of recursing until awk crashes with no output. MAXLVL must
# come before every awk's own limit (#883): mawk 1.3.4 up to 20240123 (Ubuntu
# 20.04 to 24.04, Debian 11 and 12) has a fixed eval stack and crashed at
# level 95 of `"$(` (dq and scan in turn, the deepest frames per level) and
# at level 165 of `"${x:-"` (dq alone). gawk, busybox, BWK awk (macOS
# 20200816: level 5738) and mawk 1.3.3 and 20260129 went past 4000. 50 keeps
# about half of mawk's stack free. A caller still checks the status: a
# crashed scan prints nothing (scan_segments_to).
#
# SCAN_AWK holds both scans as functions, so one awk can run them all:
# sanitized(mode) is this one, print_segments(text) is split_segments.
# shellcheck disable=SC2016 # an awk program: its $ is not the shell's
SCAN_AWK='
    function enc(ch) {
      if (ch == " " || ch == "\t") return "\037"
      if (ch == "\n") return "\036"
      if (ch == "|") return "\021"
      if (ch == "&") return "\022"
      if (ch == ";") return "\023"
      if (ch == "(") return "\024"
      if (ch == ")") return "\025"
      if (ch == "{") return "\026"
      if (ch == "}") return "\027"
      if (ch == "`") return "\030"
      return ch
    }
    # has_term(s, from, term): a line after <from> is <term>, trimmed.
    function has_term(s, from, term,    rest, ln, m, q) {
      rest = substr(s, from)
      m = split(rest, ln, "\n")
      for (q = 2; q <= m; q++) {
        gsub(/^[ \t]+|[ \t]+$/, "", ln[q])
        if (ln[q] == term) return 1
      }
      return 0
    }
    # A quoted span collects its text in span (keep mode only) and ends in
    # flush, which prints the placeholder: Q, or \035 and the encoded text.
    function addspan(ch) { if (keep != "") span = span enc(ch) }
    function flush() {
      if (keep != "") { out = out "\035" span } else { out = out "Q" }
      span = ""
    }
    # sq(i, esc): a single-quoted span from just after its quote; <esc> for
    # $'"'"'…'"'"', where a backslash escapes the next character.
    function sq(i, esc,    c) {
      span = ""
      while (i <= n) {
        c = substr(buf, i, 1)
        if (c == "'"'"'") { i++; break }
        if (esc && c == "\\") { addspan(c); i++; c = substr(buf, i, 1) }
        # A $ the shell keeps literal: \034, which decode_word turns back.
        if (c == "$" && keep != "") { span = span "\034"; i++; continue }
        addspan(c)
        i++
      }
      flush()
      return i
    }
    # dq(i, lvl, nested): a double-quoted span from just after its quote.
    # A ${ } in it may hold a nested double-quoted span (<nested>: same
    # span, no placeholder of its own), and a single quote is literal
    # there. A $( ) or backtick substitution ends the span so far, is
    # printed and scanned as commands, and a new span starts after it.
    function dq(i, lvl, nested,    c, bd) {
      if (lvl > MAXLVL) { ovf = 1; return n + 1 }
      if (!nested) span = ""
      bd = 0
      while (i <= n) {
        c = substr(buf, i, 1)
        if (c == "\"") {
          if (bd == 0) { i++; break }
          addspan(c)
          i = dq(i + 1, lvl + 1, 1)
          if (ovf) return n + 1
          addspan(c)
          continue
        }
        if (c == "\\") { addspan(substr(buf, i + 1, 1)); i += 2; continue }
        if (c == "$" && substr(buf, i + 1, 2) == "((") { i = arith(i); continue }
        if ((c == "$" && substr(buf, i + 1, 1) == "(") || c == "`") {
          flush()
          if (c == "`") { out = out c; i = scan(i + 1, c, lvl + 1) }
          else { out = out "$("; i = scan(i + 2, ")", lvl + 1) }
          if (ovf) return n + 1
          out = out substr(buf, i, 1)
          i++
          continue
        }
        if (c == "$" && substr(buf, i + 1, 1) == "{") { bd++; addspan(c); addspan("{"); i += 2; continue }
        if (c == "}" && bd > 0) { bd-- }
        addspan(c)
        i++
      }
      if (!nested) flush()
      return i
    }
    # arith(i): $(( … )) inside double quotes stays in the span: `>` and
    # `<<` there are operators, not redirects.
    function arith(i,    c, d) {
      addspan("$")
      i++
      d = 0
      while (i <= n) {
        c = substr(buf, i, 1)
        addspan(c)
        i++
        if (c == "(") { d++ } else if (c == ")") { d--; if (d == 0) break }
      }
      return i
    }
    # scan(i, closer, lvl): command text from <i>, printed to out, up to
    # <closer> (")" for $( ), a backtick, or "" for the whole command).
    # Returns the index of the closer, which the caller prints. Inside $( )
    # a case pattern`s ")" is printed as ";" and a comment is dropped, so
    # neither closes the substitution early.
    function scan(i, closer, lvl,    c, depth, incase, b, j, spaced, delim, term, p, line, k) {
      if (lvl > MAXLVL) { ovf = 1; return n + 1 }
      depth = 0
      incase = 0
      while (i <= n) {
        c = substr(buf, i, 1)

        if (closer == "`" && c == "`") return i
        if (closer == ")") {
          b = (index(" \t\n;|&()", substr(buf, i - 1, 1)) > 0)
          if (b && substr(buf, i, 4) == "case" && substr(buf, i + 4, 1) ~ /[ \t\n]/) { incase++ }
          if (b && incase > 0 && substr(buf, i, 4) == "esac" && substr(buf, i + 4, 1) !~ /[A-Za-z0-9_]/) { incase-- }
          if (b && c == "#") {
            while (i <= n && substr(buf, i, 1) != "\n") { i++ }
            continue
          }
          if (c == "(") { depth++ }
          if (c == ")") {
            if (depth == 0 && incase == 0) return i
            if (depth == 0) { out = out ";"; i++; continue }
            depth--
          }
        }

        if (c == "\\") { out = out " "; i += 2; continue }

        if (c == "$" && substr(buf, i + 1, 1) == "'"'"'") { out = out c; i = sq(i + 2, 1); continue }
        if (c == "'"'"'") { i = sq(i + 1, 0); continue }

        if (c == "\"") {
          i = dq(i + 1, lvl + 1, 0)
          if (ovf) return n + 1
          continue
        }

        # A here-string (`<<<word`) has no body.
        if (substr(buf, i, 3) == "<<<") { out = out "<<<"; i += 3; continue }

        # A heredoc marker becomes Q and the rest of its line is scanned like
        # any other text, so a redirect or pipe after the marker (`cat <<EOF
        # > f`, `cat <<EOF | tee f`) is still seen. The body is skipped at
        # the end of the line, one per pending marker, in order, at any
        # substitution depth.
        if (substr(buf, i, 2) == "<<") {
          j = i + 2
          if (substr(buf, j, 1) == "-") { j++ }
          spaced = 0
          while (substr(buf, j, 1) == " " || substr(buf, j, 1) == "\t") { j++; spaced = 1 }
          delim = substr(buf, j, 1)
          term = ""
          if (delim == "'"'"'" || delim == "\"") {
            j++
            while (j <= n && substr(buf, j, 1) != delim) { term = term substr(buf, j, 1); j++ }
            j++
          } else {
            if (delim == "\\") { j++ }
            while (j <= n && substr(buf, j, 1) ~ /[A-Za-z0-9_]/) { term = term substr(buf, j, 1); j++ }
          }

          # A bare `<<` with no word is a shift operator, not a heredoc; so
          # is `a << b` in arithmetic when no line ends the body.
          if (term == "" || (spaced && !has_term(buf, j, term))) { out = out c; i++; continue }

          pend[++npend] = term
          out = out " Q "
          i = j
          continue
        }

        if (c == "\n" && npend > 0) {
          out = out "\n"
          j = i + 1
          for (p = 1; p <= npend; p++) {
            while (j <= n) {
              line = ""
              k = j
              while (k <= n && substr(buf, k, 1) != "\n") { line = line substr(buf, k, 1); k++ }
              gsub(/^[ \t]+|[ \t]+$/, "", line)
              j = k + 1
              if (line == pend[p]) { break }
            }
          }
          npend = 0
          i = j
          continue
        }

        out = out c
        i++
      }
      return i
    }
    # sanitized(mode): the text of buf, scanned; <mode> "" or "keep".
    function sanitized(mode) {
      keep = mode
      n = length(buf)
      MAXLVL = 50
      out = ""
      span = ""
      npend = 0
      ovf = 0
      scan(1, "", 0)
      if (ovf) { out = buf; gsub(/["'"'"']/, " ", out) }
      return out
    }
    # print_segments(buf): see split_segments.
    function print_segments(buf,    n, i, c, p, q, sep, cur, glue, last, lastpos, gap) {
      n = length(buf)
      sep = "^"
      cur = ""
      glue = 0
      last = ""
      lastpos = 0
      for (i = 1; i <= n; i++) {
        c = substr(buf, i, 1)
        # `>|` (clobber) is a redirect, not a pipe: drop the bar so the
        # target stays in the segment as `> file`.
        if (c == "|" && i > 1 && substr(buf, i - 1, 1) == ">") continue
        if (index("|&;(){}`\n", c) > 0) {
          print sep "\t" cur
          cur = ""
          p = (i > 1) ? substr(buf, i - 1, 1) : ""
          q = substr(buf, i + 1, 1)
          if (glue) { sep = "+"; glue = 0 }
          else if (c == "&" && (p == ">" || p == "<" || q == ">")) sep = "r"
          else if (c == "&" && q == "&") { sep = "&&"; glue = 1 }
          else if (c == "|" && q == "|") { sep = "||"; glue = 1 }
          else if (c == "|" && q == "&") { sep = "|"; glue = 1 }
          else if (c == "\n") {
            gap = substr(buf, lastpos + 1, i - lastpos - 1)
            if (lastpos > 0 && gap ~ /^[ \t]*$/ && (last == "&&" || last == "||" || last == "|")) sep = "+"
            else sep = "n"
          }
          else sep = c
          if (sep != "+") last = sep
          lastpos = i
          continue
        }
        cur = cur c
      }
      print sep "\t" cur
    }
    { buf = buf $0 "\n" }
'
# shellcheck disable=SC2120 # the keep argument is optional; the hooks that source this pass it
sanitize_command() {
  awk -v mode="${1:-}" "$SCAN_AWK"'END { print sanitized(mode) }'
}

# Reads sanitized text on stdin and prints one line per command segment:
# "<link><TAB><segment>", where <link> is the separator in front of the
# segment, as written:
#   ^                 the first segment
#   && || | & ;       a list or pipeline operator
#   ( ) { } `         a subshell, group or backtick boundary (a caller
#                     tracking `cd` scopes pushes and pops on ( and ))
#   n                 a newline
#   r                 the & of a redirect (2>&1, >&2, &>, <&0): no link
#   +                 a split that is no link of its own: the second
#                     character of && || |&, or a newline right after
#                     && || | (the command continues on the next line)
# The segment after a + or r continues the command before it. Splits exactly
# where find_matching_segment's `tr` does, so both see the same segments, and
# the keep scan gives the same links as the plain one.
split_segments() {
  awk "$SCAN_AWK"'END { print_segments(buf) }'
}

# scan_segments_to <var> <command> [keep] — into <var>, what
# `$(printf '%s' "$command" | sanitize_command [keep] | split_segments)`
# holds. A non-empty command made only of the characters below has nothing
# either scan changes or splits at, and both modes give one segment and the
# two empty newline segments of the scans' trailing newlines: no awk (#750).
# The set lists every character, no range, so no locale widens it;
# lib/tests/command-scan.test.sh checks it against the awk scans.
# Fails when an awk scan fails (#883): its segments then hide the command,
# and the caller must not read them as the command's. Under set -e, call it
# behind `||` or `if`, or the caller exits with the failure.
scan_segments_to() {
  local _sst_out _sst_rc=0
  if scan_plain "$2"; then
    printf -v "$1" '^\t%s\nn\t\nn\t' "$2"
    return 0
  fi
  _sst_out=$(set -o pipefail; printf '%s' "$2" | awk -v mode="${3:-}" "$SCAN_AWK"'
    END { print_segments(sanitized(mode) "\n") }') || _sst_rc=1
  printf -v "$1" '%s' "$_sst_out"
  return "$_sst_rc"
}

# scan_both_to <plain var> <keep var> <command> — scan_segments_to in both
# modes, from one awk. A line "=" parts the two: every segment line holds a
# tab, so none reads like it. When that awk fails, each mode runs on its own,
# so a failure leaves what two scans leave.
scan_both_to() {
  local _sbt_out _sbt_keep _sbt_rc=0
  if scan_plain "$3"; then
    printf -v "$1" '^\t%s\nn\t\nn\t' "$3"
    printf -v "$2" '%s' "${!1}"
    return 0
  fi
  if ! _sbt_out=$(set -o pipefail; printf '%s' "$3" | awk "$SCAN_AWK"'
    END {
      print_segments(sanitized("") "\n")
      print "="
      print_segments(sanitized("keep") "\n")
    }' 2>/dev/null); then
    scan_segments_to "$1" "$3" || _sbt_rc=1
    scan_segments_to "$2" "$3" keep || _sbt_rc=1
    return "$_sbt_rc"
  fi
  # Bytes, and the plain part by length: ${x%%y*} on a 200 KB scan takes a
  # second.
  local LC_ALL=C
  _sbt_keep="${_sbt_out#*$'\n=\n'}"
  printf -v "$1" '%s' "${_sbt_out:0:${#_sbt_out}-${#_sbt_keep}-3}"
  printf -v "$2" '%s' "$_sbt_keep"
}

# scan_plain <command> -> 0 when no awk is needed (scan_segments_to).
scan_plain() {
  case "$1" in
    ''|*[!abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789\ _./,:=+@%~!*?#\>-]*) return 1 ;;
  esac
}

# decode_word <word> — the text of a word from `sanitize_command keep`.
decode_word() {
  local _dw
  decode_word_to _dw "$1"
  printf '%s' "$_dw"
}

# decode_word_to <var> <word> — decode_word into <var>. Parameter expansion,
# not `tr`: a hook decodes every operand of a long command, and a pipeline
# per word cost seconds on a 200-statement one (#277).
decode_word_to() {
  local _dw_w="$2"
  # Every replacement is quoted: from bash 5.2 an unquoted & in it stands
  # for the matched text (patsub_replacement), and a backslash escapes.
  _dw_w=${_dw_w//$'\037'/' '}
  _dw_w=${_dw_w//$'\036'/$'\n'}
  _dw_w=${_dw_w//$'\021'/'|'}
  _dw_w=${_dw_w//$'\022'/'&'}
  _dw_w=${_dw_w//$'\023'/';'}
  _dw_w=${_dw_w//$'\024'/'('}
  _dw_w=${_dw_w//$'\025'/')'}
  _dw_w=${_dw_w//$'\026'/'{'}
  _dw_w=${_dw_w//$'\027'/'}'}
  _dw_w=${_dw_w//$'\030'/'`'}
  _dw_w=${_dw_w//$'\035'/}
  _dw_w=${_dw_w//$'\034'/'$'}
  printf -v "$1" '%s' "$_dw_w"
}

# Strips whatever can precede a command name without changing which command
# runs: leading whitespace, `then`/`do`/`else`, env assignments, and `sudo`.
# Done in bash rather than sed — BSD sed rejects inline labels (`:a; ...; ta`)
# and lacks `\b`, so the portable sed for this is unreadable.
strip_command_prefix() {
  local _sp
  strip_command_prefix_to _sp "$1"
  printf '%s' "$_sp"
}

# strip_command_prefix_to <var> <segment> — strip_command_prefix into <var>,
# for a caller looping over every segment of a command.
# Its locals carry a _scp_ prefix so no <var> a caller picks is shadowed.
strip_command_prefix_to() {
  local _scp_seg="$2" _scp_prev=""

  while [ "$_scp_seg" != "$_scp_prev" ]; do
    _scp_prev="$_scp_seg"
    _scp_seg="${_scp_seg#"${_scp_seg%%[![:space:]]*}"}"

    if [[ "$_scp_seg" =~ ^(then|do|else)[[:space:]]+(.*)$ ]]; then
      _scp_seg="${BASH_REMATCH[2]}"
    fi

    if [[ "$_scp_seg" =~ ^[A-Za-z_][A-Za-z0-9_]*=[^[:space:]]*[[:space:]]+(.*)$ ]]; then
      _scp_seg="${BASH_REMATCH[1]}"
    fi

    if [[ "$_scp_seg" =~ ^sudo[[:space:]]+(.*)$ ]]; then
      _scp_seg="${BASH_REMATCH[1]}"
    fi
  done

  printf -v "$1" '%s' "$_scp_seg"
}

# find_matching_segment <command> <pattern>...
# Echoes the first command segment matching any pattern; empty output = clean.
# Patterns are anchored extended regexes tested against the segment's start.
find_matching_segment() {
  local command="$1"
  shift
  local sanitized segment pattern

  # `tr` maps each separator character to a newline, so `&&` and `||` split the
  # same way single separators do.
  # shellcheck disable=SC2119,SC2020 # blanking mode takes no argument; tr maps each separator character to a newline, as intended
  sanitized=$(printf '%s' "$command" | sanitize_command | tr '|&;(){}`' '\n\n\n\n\n\n\n\n')

  while IFS= read -r segment; do
    strip_command_prefix_to segment "$segment"

    # [[ =~ ]] is the same POSIX ERE as `grep -E`, without a process per
    # segment and pattern.
    for pattern in "$@"; do
      if [[ "$segment" =~ $pattern ]]; then
        printf '%s' "$segment"
        return 0
      fi
    done
  done <<EOF
$sanitized
EOF

  return 0
}

# --- variables assigned earlier in the command (#445) --------------------------

# `W=<worktree>; git -C $W pull` is how agents write multi-step commands, and
# judging $W as unreadable sent a worktree session to the worktree procedure
# it was already following. A plain NAME=value statement (or `export`,
# `declare`, `local`, ... NAME=value) is recorded when its value is literal or
# built only from names already recorded, and substituted into the -C,
# --git-dir, GIT_DIR= and cd words that follow (guard-worktree-context.sh's
# walk; lib/bash-write-targets.sh for cd, #623). Needs hook-core.sh sourced
# for cd_word_to. A prefix assignment
# (`W=x git -C $W`) is not recorded: the shell expands $W before it applies.
# Only an assignment that runs in this shell whenever the command does is
# recorded (the callers' vun). One in `( )`, `{ }`, a pipeline, a background job,
# an if/loop/case body or a payload, after `||`, or after `&&` behind another
# command taints its name instead, and so do an empty value and a `declare`
# with options. A name assigned twice to different values, or written any
# other way (`for W`, `read W`, `W+=x`, `W[0]=x`: a word that starts with the
# name, var_words), or by `source`, is tainted for the rest of the command.
# A `$` in a single-quoted span (\034 in the raw word) is never substituted.
# An unresolved path still blocks, with a message that says so.
VAR_NAMES=()
VAR_VALS=()
VAR_TAINT=$'\n'

# var_get_to <var> <name> -> the recorded value; fails for an unknown name.
var_get_to() {
  local _vg_i
  case "$VAR_TAINT" in *$'\n'"$2"$'\n'*) return 1 ;; esac
  for ((_vg_i = 0; _vg_i < ${#VAR_NAMES[@]}; _vg_i++)); do
    if [ "${VAR_NAMES[_vg_i]}" = "$2" ]; then
      printf -v "$1" '%s' "${VAR_VALS[_vg_i]}"
      return 0
    fi
  done
  return 1
}

# var_taint <name> -> the name stays unknown for the rest of the command.
var_taint() {
  case "$VAR_TAINT" in *$'\n'"$1"$'\n'*) ;; *) VAR_TAINT="$VAR_TAINT$1"$'\n' ;; esac
}

# var_assign <name> <encoded value> -> records NAME=value, or taints NAME.
var_assign() {
  local val old
  decode_word_to val "$2"
  if [[ "$val" == *'$'* ]] && ! expand_vars_to val "$val" "$2"; then var_taint "$1"; return 0; fi
  # `git -C ""` and `cd ""` stay where they are; cd_word_to reads "" as $HOME.
  case "$val" in ''|*'`'*) var_taint "$1"; return 0 ;; esac
  # The shell expands a leading ~ in an assignment.
  case "$val" in \~|\~/*) cd_word_to val / "$val" || { var_taint "$1"; return 0; } ;; esac
  if var_get_to old "$1"; then
    [ "$old" = "$val" ] || var_taint "$1"
    return 0
  fi
  case "$VAR_TAINT" in *$'\n'"$1"$'\n'*) return 0 ;; esac
  VAR_NAMES+=("$1")
  VAR_VALS+=("$val")
}

# var_words <encoded word>... -> taints each recorded name that one of the
# words starts with (`W`, `W+=x`, `W[0]=x`, `W<f`): a command that may write
# the variable some other way. `source` and `.` taint every name.
var_words() {
  local w n
  [ "${#VAR_NAMES[@]}" -gt 0 ] || return 0
  case "${1##*/}" in source|.) for n in "${VAR_NAMES[@]}"; do var_taint "$n"; done; return 0 ;; esac
  for w in "$@"; do
    decode_word_to w "$w"
    for n in "${VAR_NAMES[@]}"; do
      case "$w" in "$n"|"$n"[!A-Za-z0-9_]*) var_taint "$n" ;; esac
    done
  done
}

# expand_vars_to <var> <decoded word> <raw word> -> the word with each $NAME
# replaced by its recorded value. Fails, setting <var> to the word unchanged,
# when any `$` is not a recorded name or sits in a single-quoted span.
expand_vars_to() {
  local _ev_in="$2" _ev_out="" _ev_n _ev_v
  printf -v "$1" '%s' "$2"
  case "$3" in *$'\034'*) return 1 ;; esac
  while [[ "$_ev_in" == *'$'* ]]; do
    _ev_out="$_ev_out${_ev_in%%\$*}"
    _ev_in="${_ev_in#*\$}"
    [[ "$_ev_in" =~ ^([A-Za-z_][A-Za-z0-9_]*)(.*)$ ]] || return 1
    _ev_n="${BASH_REMATCH[1]}" _ev_in="${BASH_REMATCH[2]}"
    var_get_to _ev_v "$_ev_n" || return 1
    _ev_out="$_ev_out$_ev_v"
  done
  printf -v "$1" '%s' "$_ev_out$_ev_in"
}

# braces_to <var> <command> -> the command with `${NAME}` written `$NAME`
# where no name character follows (the same expansion), and the braces of
# `@{u}` / `@{upstream}` encoded as a quoted span's are, so the scanner does
# not split the word at them as at a group. The scans read the result (walk
# in guard-worktree-context.sh, scan_command in lib/bash-write-targets.sh);
# a block message quotes the command as written.
braces_to() {
  # One sed pass: a bash loop over the whole command per match cost seconds
  # on a long heredoc. The next character is consumed with each match, so
  # `${A}${B}` keeps its second braces: unresolved, never wrong.
  case "$2" in
    *[\$@]\{*) ;;
    *) printf -v "$1" '%s' "$2"; return 0 ;;
  esac
  printf -v "$1" '%s' "$(printf '%s\n' "$2" | sed -E \
    -e 's/\$\{([A-Za-z_][A-Za-z0-9_]*)\}([^A-Za-z0-9_]|$)/$\1\2/g' \
    -e 's/@\{([uU]|[uU][pP][sS][tT][rR][eE][aA][mM])\}/@'$'\026''\1'$'\027''/g')"
}
