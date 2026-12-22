#!/usr/bin/env bash
# tool-check.sh
# Names the tools myspec needs that are not on PATH or too old (jq below 1.6,
# Node.js below 18), what stops working without each one, and the command
# that installs it on this machine. Used by
# the SessionStart hook warn-missing-tools.sh, by bootstrap-scan.sh and by
# setup-doctor.mjs, so all three give the same advice.
#
# A plugin cannot install packages: this only detects and tells. It needs no
# jq and no node, because it runs when they are missing.
#
#   tool_install_hint <jq|node>  -> the install command for this OS:
#       brew on macOS, the package manager found on Linux (apt for jq only,
#       dnf, yum, pacman, apk, zypper), winget on Windows (Git Bash, MSYS2,
#       Cygwin), else the download page URL
#   tool_missing_notes           -> one sentence per missing or too old tool,
#       jq first; returns 1 when nothing is missing
#   tool_node_old                -> 0 when node is older than 18 (below)
#
# Sourced; never run. bash 3.2 compatible (macOS /bin/bash).

tool_install_hint() {
  local tool="$1" pkg pm
  case "$tool" in
    jq) pkg=jq ;;
    *)  pkg=nodejs ;;
  esac
  case "$(uname -s 2>/dev/null)" in
    Darwin)
      [ "$tool" = jq ] && pkg=jq || pkg=node
      printf 'brew install %s\n' "$pkg"
      return 0 ;;
    MINGW*|MSYS*|CYGWIN*)
      [ "$tool" = jq ] && pkg=jqlang.jq || pkg=OpenJS.NodeJS.LTS
      printf 'winget install %s\n' "$pkg"
      return 0 ;;
    Linux)
      for pm in apt-get dnf yum pacman apk zypper; do
        command -v "$pm" >/dev/null 2>&1 || continue
        case "$pm" in
          # Debian and Ubuntu LTS ship Node.js 10 to 12, below the floor.
          apt-get) [ "$tool" = jq ] || break
                   printf 'sudo apt install %s\n' "$pkg" ;;
          pacman)  printf 'sudo pacman -S %s\n' "$pkg" ;;
          apk)     printf 'sudo apk add %s\n' "$pkg" ;;
          *)       printf 'sudo %s install %s\n' "$pm" "$pkg" ;;
        esac
        return 0
      done ;;
  esac
  if [ "$tool" = jq ]; then
    printf 'https://jqlang.org/download/\n'
  else
    printf 'https://nodejs.org/en/download\n'
  fi
}

# tool_node_old -> 0 when node is on PATH and older than 18, with its
# version in TOOL_NODE_VERSION; 1 when it is 18 or later, or its version does
# not parse. lib/*.mjs uses Node 17 features (Object.hasOwn,
# structuredClone); 18 is the oldest LTS release that has them. Also the
# floor for the hooks' JSON reader without jq (json_tool in hook-core.sh).
TOOL_NODE_VERSION=""
tool_node_old() {
  local re='^v([0-9]+)\.'
  # v12.22.9 -> 12.
  TOOL_NODE_VERSION=$(node --version 2>/dev/null)
  [[ $TOOL_NODE_VERSION =~ $re ]] && [ "${BASH_REMATCH[1]}" -lt 18 ]
}

tool_missing_notes() {
  local missing=1 ver re node_ok=0
  if command -v node >/dev/null 2>&1 && ! tool_node_old; then
    node_ok=1
  fi
  if ! command -v jq >/dev/null 2>&1; then
    if [ "$node_ok" = 1 ]; then
      # The hooks hook-core.sh json_tool lets run on node (#830).
      printf 'jq is not installed. Node.js reads the hook input instead, so the content checks (absolute paths, frontmatter, reuse audit) and the public-post guard still run, but the work-isolation guards, the stop gate and the record of changed files are off. To install it: %s\n' "$(tool_install_hint jq)"
    else
      printf 'jq is not installed, so every myspec hook is off: no work-isolation guards, no stop gate and no frontmatter checks. To install it: %s\n' "$(tool_install_hint jq)"
    fi
    missing=0
  else
    # jq-1.5, jq-1.7.1, jq-1.7.1-apple. A version that does not parse
    # (jq-master-…, a custom build) passes.
    ver=$(jq --version 2>/dev/null)
    re='^jq-([0-9]+)\.([0-9]+)'
    if [[ $ver =~ $re ]] && { [ "${BASH_REMATCH[1]}" -lt 1 ] || { [ "${BASH_REMATCH[1]}" -eq 1 ] && [ "${BASH_REMATCH[2]}" -lt 6 ]; }; }; then
      printf 'jq %s is older than 1.6, which the myspec hooks need (jq --rawfile), so they fail or turn off. To install a newer one: %s\n' "$ver" "$(tool_install_hint jq)"
      missing=0
    fi
  fi
  if ! command -v node >/dev/null 2>&1; then
    printf 'Node.js is not installed, so the stop gate skips the memory and setup checks, and the skills that run lib/*.mjs stop (init, update, doctor, memory-create and others). To install it: %s\n' "$(tool_install_hint node)"
    missing=0
  elif [ "$node_ok" = 0 ]; then
    printf 'Node.js %s is older than 18, which the myspec scripts in lib/*.mjs need, so the stop gate checks and the skills that run them (init, update, doctor, memory-create and others) fail. To install a newer one: %s\n' "$TOOL_NODE_VERSION" "$(tool_install_hint node)"
    missing=0
  fi
  return "$missing"
}
