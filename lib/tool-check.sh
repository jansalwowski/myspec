#!/usr/bin/env bash
# tool-check.sh
# Names the tools myspec needs that are not on PATH, what stops working
# without each one, and the command that installs it on this machine. Used by
# the SessionStart hook warn-missing-tools.sh, by bootstrap-scan.sh and by
# setup-doctor.mjs, so all three give the same advice.
#
# A plugin cannot install packages: this only detects and tells. It needs no
# jq and no node, because it runs when they are missing.
#
#   tool_install_hint <jq|node>  -> the install command for this OS:
#       brew on macOS, the package manager found on Linux (apt, dnf, yum,
#       pacman, apk, zypper), winget on Windows (Git Bash, MSYS2, Cygwin),
#       else the download page URL
#   tool_missing_notes           -> one sentence per missing tool, jq first;
#       returns 1 when nothing is missing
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
          apt-get) printf 'sudo apt install %s\n' "$pkg" ;;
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

tool_missing_notes() {
  local missing=1
  if ! command -v jq >/dev/null 2>&1; then
    printf 'jq is not installed, so every myspec hook is off: no work-isolation guards, no stop gate and no frontmatter checks. To install it: %s\n' "$(tool_install_hint jq)"
    missing=0
  fi
  if ! command -v node >/dev/null 2>&1; then
    printf 'Node.js is not installed, so the stop gate skips the memory and setup checks, and the skills that run lib/*.mjs stop (init, update, doctor, memory-create and others). To install it: %s\n' "$(tool_install_hint node)"
    missing=0
  fi
  return "$missing"
}
