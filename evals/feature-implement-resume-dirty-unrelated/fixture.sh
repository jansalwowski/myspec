#!/usr/bin/env bash
# The feature-implement-resume-committed-task workspace (a stopped serial
# Phase 1, its progress marks in the plan and index.yaml left uncommitted),
# plus an edit to pyproject.toml that no plan task names: the user's own work.
# Resume under autopilot commits the marks only when nothing else is dirty
# (#746), so Step 0 still stops and asks before any commit or dispatch.
set -euo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
bash "$HERE/../feature-implement-resume-committed-task/fixture.sh"
printf '\n[tool.black]\nline-length = 100\n' >> pyproject.toml
