#!/usr/bin/env bash
# session-log.sh
# Writes a session's live log for the skills that keep it. The log lives in
# the main checkout, and Claude Code refuses Edit and Write there while the
# session is in a worktree it entered with EnterWorktree (#908, #912). A
# script is not refused.
#
# Usage:
#   session-log.sh complete <log> <outcome-file> --topic <text> [--feature <name>]
#   session-log.sh new <slug> --topic <text> --mode <mode> --context <text> [--feature <name>]
#   session-log.sh refine <log> --topic <text> --mode <mode> [--feature <name>] [--context <text>]
#   session-log.sh row <log> --action <text> --result <✅|❌|💡> --type <P|S|E> [--files <text>] [--attempt <n>] [--note <text>]
#   session-log.sh abandon <log>
#
# complete  session-complete: sets `status: completed`, the topic and the
#           feature, and replaces the body of `## Outcome` with the file's text
# new       session-start: creates <slug>.md in the session directory from the
#           project's ${aiDir}/.templates/session-log.md (a built-in layout
#           when it has none), with `auto_created: false`; refuses a slug whose
#           log exists
# refine    session-start: sets the topic, mode and feature, `auto_created:
#           false`, and with --context replaces the body of `## Context`
# row       appends a numbered row to the table in `## Log`; a `|` in a value
#           is escaped
# abandon   session-clean: sets `status: abandoned` before it moves a swept
#           log to the archive; refuses a log whose status is not active
#           (abandoned again changes nothing)
#
# <log>     a live log, directly in the directory `session-event.sh dir`
#           prints; any other file is refused
# --topic   must not start with `auto:`, the hook's placeholder
# --mode    debugging, discovery or implementation
# --feature without it, the log's feature stays as it is
# Outcome and Context text must not hold a `# ` or `## ` heading line: it
# would end the section, and a second run would then leave the rest behind.
#
# Prints the log's path. complete and refine replace the same fields when run
# again. Everything else in the log, `## Files touched` included, stays as it
# was. Runs of this script on one log wait for each other (a `<log>.lock`
# file). A `>>` append by mark-code-changed.sh that reaches the replaced
# file is carried over until that file has been quiet for 2 checks 50 ms
# apart; see the comment at the write.
#
# Exit 1 on a bad argument, a log with no frontmatter (or no `## Log` for
# row), a status other than active or abandoned (for abandon), or outside a
# project; the log is unchanged then.
#
# bash 3.2 compatible (macOS /bin/bash).

set -euo pipefail

# shellcheck source=lib/session-event.sh
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/session-event.sh"

die() { echo "session-log: $*" >&2; exit 1; }
usage() {
  die "usage:
  session-log.sh complete <log> <outcome-file> --topic <text> [--feature <name>]
  session-log.sh new <slug> --topic <text> --mode <mode> --context <text> [--feature <name>]
  session-log.sh refine <log> --topic <text> --mode <mode> [--feature <name>] [--context <text>]
  session-log.sh row <log> --action <text> --result <✅|❌|💡> --type <P|S|E> [--files <text>] [--attempt <n>] [--note <text>]
  session-log.sh abandon <log>"
}

[ $# -ge 2 ] || usage
CMD="$1" LOG="$2" OUTCOME=""
shift 2
case "$CMD" in
  complete) [ $# -ge 1 ] || usage; OUTCOME="$1"; shift ;;
  new|refine|row) ;;
  abandon) [ $# -eq 0 ] || usage ;;
  *) usage ;;
esac
TOPIC="" FEATURE="" HAS_FEATURE=0 MODE="" CONTEXT="" HAS_CONTEXT=0
ACTION="" FILES="" RESULT="" TYPE="" ATTEMPT=1 NOTE=""
while [ $# -gt 0 ]; do
  [ $# -ge 2 ] || usage
  case "$CMD:$1" in
    complete:--topic|new:--topic|refine:--topic) TOPIC="$2" ;;
    complete:--feature|new:--feature|refine:--feature) FEATURE="$2" HAS_FEATURE=1 ;;
    new:--mode|refine:--mode) MODE="$2" ;;
    new:--context|refine:--context) CONTEXT="$2" HAS_CONTEXT=1 ;;
    row:--action) ACTION="$2" ;;
    row:--files) FILES="$2" ;;
    row:--result) RESULT="$2" ;;
    row:--type) TYPE="$2" ;;
    row:--attempt) ATTEMPT="$2" ;;
    row:--note) NOTE="$2" ;;
    *) usage ;;
  esac
  shift 2
done

no_heading() {
  if grep -qE '^##?[[:space:]]' <<< "$1"; then
    die "the $2 text has a '# ' or '## ' heading; use '### ' or bold text"
  fi
}

if [ "$CMD" = row ]; then
  [[ "$ACTION" =~ [^[:space:]] ]] || die "--action is required"
  case "$RESULT" in ✅|❌|💡) ;; *) die "--result is one of ✅ ❌ 💡" ;; esac
  case "$TYPE" in P|S|E) ;; *) die "--type is one of P S E" ;; esac
  [[ "$ATTEMPT" =~ ^[1-9][0-9]*$ ]] || die "--attempt is a positive number"
  case "$ACTION$FILES$NOTE" in *$'\n'*) die "a table cell is one line" ;; esac
elif [ "$CMD" != abandon ]; then
  [[ "$TOPIC" =~ [^[:space:]] ]] || die "--topic is required"
  case "$TOPIC" in auto:*) die "the topic still starts with 'auto:'; name the work" ;; esac
  case "$TOPIC$FEATURE" in *$'\n'*) die "topic and feature are one line each" ;; esac
fi
if [ "$CMD" = new ] || [ "$CMD" = refine ]; then
  case "$MODE" in debugging|discovery|implementation) ;; *) die "--mode is debugging, discovery or implementation" ;; esac
  if [ "$HAS_CONTEXT" = 1 ] || [ "$CMD" = new ]; then
    [[ "$CONTEXT" =~ [^[:space:]] ]] || die "--context is empty"
    no_heading "$CONTEXT" context
  fi
fi

HOME_DIR=$(session_home "$PWD") || die "not inside a project"
SESSIONS=$(session_dir "$HOME_DIR")
if [ "$CMD" = new ]; then
  [[ "$LOG" =~ ^[a-z0-9][a-z0-9-]*$ ]] || die "the slug is lowercase letters, digits and hyphens: $LOG"
  LOG="$SESSIONS/$LOG.md"
  if [ -e "$LOG" ] || [ -L "$LOG" ]; then die "a log with that name exists: $LOG"; fi
  mkdir -p "$SESSIONS"
else
  [ -f "$LOG" ] || die "no such log: $LOG"
  [ ! -L "$LOG" ] || die "the log is a symlink: $LOG"
  case "$LOG" in *.md) ;; *) die "not a session log: $LOG" ;; esac
  [ "$(dirname "$LOG")" -ef "$SESSIONS" ] || die "$LOG is not a live log in $SESSIONS"
fi

if [ "$CMD" = complete ]; then
  [ -f "$OUTCOME" ] || die "no such outcome file: $OUTCOME"
  grep -q '[^[:space:]]' "$OUTCOME" || die "the outcome file is empty: $OUTCOME"
  no_heading "$(cat "$OUTCOME")" outcome
fi

# A double-quoted YAML scalar, the way the hook writes them.
yaml() {
  local v="${1//\\/\\\\}"
  printf '"%s"' "${v//\"/\\\"}"
}
# Frontmatter keys to set, in order. The values travel in the environment:
# awk -v would expand their backslashes.
SL_KEYS=""
set_key() { SL_KEYS="$SL_KEYS $1"; export "SL_V_$1=$2"; }

TMP="$LOG.tmp.$$" SNAP="$LOG.snap.$$" OLD="$LOG.old.$$"
LOCKED=0 BREAKING=0
trap 'rm -f "$TMP" "$TMP.in" "$SNAP" "$OLD"; [ "$BREAKING" = 0 ] || rm -f "$LOG.lock.break"; [ "$LOCKED" = 0 ] || rm -rf "$LOG.lock"' EXIT
SRC=""
SL_SECTION="" SL_BODY="" SL_BODY_FILE="" SL_FIRST=0 SL_NEW=0
case "$CMD" in
  complete)
    set_key status completed
    set_key topic "$(yaml "$TOPIC")"
    [ "$HAS_FEATURE" = 0 ] || set_key feature "$(yaml "$FEATURE")"
    SL_SECTION=Outcome SL_BODY_FILE="$OUTCOME"
    ;;
  abandon) set_key status abandoned ;;
  new|refine)
    if [ "$CMD" = new ]; then
      worktree=""
      if checkout_facts "$PWD" && [ "$CF_LINKED" = 1 ]; then worktree=$(basename "$CF_ROOT"); fi
      set_key session_id '""'
      set_key started "$(date '+%Y-%m-%d %H:%M')"
      set_key status active
      set_key worktree "$(yaml "$worktree")"
      SL_NEW=1
      # The project's template (a manifest file the user may pin and
      # customise), rendered: frontmatter filled, `{topic}` replaced, the
      # template's example rows dropped from the Log table. The built-in
      # layout below only when the project has none.
      SRC="$HOME_DIR/$(ai_dir "$HOME_DIR" 2>/dev/null || echo .ai)/.templates/session-log.md"
      if [ ! -f "$SRC" ]; then
        SRC="$TMP.in"
        cat > "$SRC" <<'EOF'
---
session_id: ""
topic: ""
feature: ""
mode: ""
started: ""
status: active
auto_created: false
worktree: ""
---

# Session: {topic}

## Context

## Log

| # | Action | File(s) | Result | Attempt | Type | Note |
|---|--------|---------|--------|---------|------|------|

## Insights

## Outcome
<!-- Fill on /myspec:session-complete -->
- **What worked**:
- **Root cause**:
- **Key insights**:

## Extraction Candidates
<!-- Fill on /myspec:session-complete -->

## Files touched
<!-- Appended by mark-code-changed.sh; this is how a skill recognises its own session -->
EOF
      fi
    fi
    set_key topic "$(yaml "$TOPIC")"
    [ "$HAS_FEATURE" = 0 ] || set_key feature "$(yaml "$FEATURE")"
    set_key mode "$MODE"
    set_key auto_created false
    [ "$HAS_CONTEXT" = 0 ] || SL_SECTION=Context SL_BODY="$CONTEXT" SL_FIRST=1
    ;;
esac

# build <src> -> the new log in $TMP; fails, writing nothing else, when <src>
# lacks what the subcommand needs.
cell() { local v="$1"; printf '%s' "${v//|/\\|}"; }
build() {
  if [ "$CMD" = row ]; then
    SL_ROW="$(cell "$ACTION") | $(cell "$FILES") | $RESULT | $ATTEMPT | $TYPE | $(cell "$NOTE") |" \
    awk '
      FNR == 1 { pass++ }
      /^## / { inlog = ($0 ~ /^## Log[ \t]*$/); if (pass == 1 && inlog) { found = 1; head = FNR } }
      pass == 1 {
        if (inlog && /^\|/) { last = FNR; if ($0 !~ /^[|: \t-]*$/) cells++ }
        next
      }
      { print }
      found && FNR == (last ? last : head) {
        if (!last) { print ""; print "| # | Action | File(s) | Result | Attempt | Type | Note |"; print "|---|--------|---------|--------|---------|------|------|"; cells = 1 }
        print "| " cells " | " ENVIRON["SL_ROW"]
      }
      END { if (!found) exit 3 }
    ' "$1" "$1" > "$TMP" || die "$LOG has no '## Log' section; nothing changed"
    return 0
  fi
  SL_TOPIC="$TOPIC" SL_KEYS="$SL_KEYS" SL_SECTION="$SL_SECTION" SL_BODY="$SL_BODY" \
  SL_BODY_FILE="$SL_BODY_FILE" SL_FIRST="$SL_FIRST" SL_NEW="$SL_NEW" \
  awk '
    function body(  f, line) {
      f = ENVIRON["SL_BODY_FILE"]
      if (f != "") { while ((getline line < f) > 0) print line; close(f) }
      else print ENVIRON["SL_BODY"]
      print ""
      written = 1
    }
    BEGIN {
      n = split(ENVIRON["SL_KEYS"], ks, " ")
      for (i = 1; i <= n; i++) want[ks[i]] = ENVIRON["SL_V_" ks[i]]
      sec = ENVIRON["SL_SECTION"]
      if (sec == "") written = 1
      fresh = (ENVIRON["SL_NEW"] == 1)
    }
    # The first pass only looks for the heading of the section.
    FNR == 1 { pass++ }
    pass == 1 { if (sec != "" && $0 ~ ("^## " sec "[ \t]*$")) has = 1; next }
    FNR == 1 { if ($0 != "---") exit 3; front = 1; print; next }
    front && $0 == "---" {
      for (i = 1; i <= n; i++) if (!(ks[i] in set)) print ks[i] ": " want[ks[i]]
      front = 0; closed = 1; print; next
    }
    front {
      k = $0; sub(/:.*/, "", k)
      if (k in want) { if (!(k in set)) print k ": " want[k]; set[k] = 1; next }
      print; next
    }
    # new: render the template. Its Log rows past the header and separator
    # are examples; {topic} is the topic, unexpanded.
    fresh {
      if ($0 ~ /^## /) { inlog = ($0 ~ /^## Log[ \t]*$/); rows = 0 }
      else if (inlog && $0 ~ /^\|/ && ++rows > 2) next
      s = $0; out = ""
      while ((i = index(s, "{topic}")) > 0) { out = out substr(s, 1, i - 1) ENVIRON["SL_TOPIC"]; s = substr(s, i + 7) }
      $0 = out s
    }
    /^## / {
      skip = 0
      if (!written && $0 ~ ("^## " sec "[ \t]*$")) { print; body(); skip = 1; next }
      if (!written && !has && ENVIRON["SL_FIRST"] == 1) { print "## " sec; body() }
    }
    !skip { print }
    END {
      if (!closed) exit 3
      if (!written) { print ""; print "## " sec; body() }
    }
  ' "$1" "$1" > "$TMP" || die "$LOG has no frontmatter block; nothing changed"
}
export SL_KEYS

if [ "$CMD" = new ]; then
  build "$SRC"
  # link(2) fails when the name exists: a log made since the test above stays.
  # A filesystem without hard links falls back to mv when the name is free.
  if ! ln "$TMP" "$LOG" 2>/dev/null; then
    if [ -e "$LOG" ]; then die "a log with that name exists: $LOG"; fi
    mv "$TMP" "$LOG"
  fi
  printf '%s\n' "$LOG"
  exit 0
fi

# Writers of this script take a lock beside the log, so one never builds on a
# copy another has already replaced. The lock is a file claim_file creates,
# not a directory: uutils coreutils (Ubuntu 26.04's mkdir) reports success to
# two processes that make one directory at once (#953). A lock whose owner is
# gone is broken, and so is one that names no owner (a directory an older
# version left included) once it is older than 30 s. A live owner keeps its
# lock however long it takes: it may be paused, and would go on to replace the
# log from its old copy.
LOCK="$LOG.lock"
lock_stale() {
  local pid mtime
  pid=$(cat "$LOCK" 2>/dev/null) || pid=""
  if [ -n "$pid" ] && ! kill -0 "$pid" 2>/dev/null; then
    # Read it again: the owner may have released the lock and exited since,
    # and another writer taken it.
    [ "$(cat "$LOCK" 2>/dev/null)" = "$pid" ]
    return
  fi
  [ -z "$pid" ] || return 1
  mtime=$(mtime_of "$LOCK")
  [ "$mtime" -gt 0 ] && [ $(($(date +%s) - mtime)) -gt 30 ]
}
tries=0
until claim_file "$LOCK" "$$"; do
  tries=$((tries + 1))
  [ "$tries" -le 200 ] || die "another write holds $LOCK; nothing changed"
  # Break it inside a second lock, and look again there: the stale lock may
  # have been broken and taken anew since the first look.
  if lock_stale && claim_file "$LOCK.break" "$$"; then
    BREAKING=1
    if lock_stale; then rm -rf "$LOCK"; fi
    rm -f "$LOCK.break"
    BREAKING=0
    continue
  fi
  sleep 0.05
done
LOCKED=1

# mark-code-changed.sh appends to the log with `>>` and takes no lock, while
# this script replaces the file. A hard link keeps the old inode after the
# mv, and every byte it gains past the snapshot is appended to the new log,
# until it has not grown for 2 checks 50 ms apart. An append written to the
# old inode after that is lost. Without hard links it is a plain replace.
cp "$LOG" "$SNAP"
if [ "$CMD" = abandon ]; then
  # Read under the lock, so a `complete` that ran first is seen.
  st=$(awk 'NR == 1 && $0 != "---" { exit } NR > 1 && $0 == "---" { exit }
    NR > 1 && sub(/^status:[ \t]*/, "") { sub(/[ \t]+#.*/, ""); gsub(/["\047 \t\r]/, ""); print; exit }' "$SNAP")
  case "$st" in
    active|abandoned) ;;
    *) die "$LOG has status '$st', not active; nothing changed" ;;
  esac
fi
build "$SNAP"
if ! ln "$LOG" "$OLD" 2>/dev/null; then
  mv "$TMP" "$LOG"
  printf '%s\n' "$LOG"
  exit 0
fi
mv "$TMP" "$LOG"
copied=$(wc -c < "$SNAP" | tr -d ' ') settled=0
while [ "$settled" -lt 2 ]; do
  tail -c +"$((copied + 1))" "$OLD" > "$SNAP"
  n=$(wc -c < "$SNAP" | tr -d ' ')
  if [ "$n" -gt 0 ]; then
    cat "$SNAP" >> "$LOG"
    copied=$((copied + n)) settled=0
  else
    settled=$((settled + 1))
  fi
  [ "$settled" -ge 2 ] || sleep 0.05
done
printf '%s\n' "$LOG"
