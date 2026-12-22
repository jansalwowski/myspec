#!/bin/bash
# [SRC=<tree>] score.sh <run> <label> <adapter-json> <test-file>...
# Copy the final tree of a run (or SRC, a snapshot), install it in a fresh venv and run the hidden tests on it.
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
lab=${JOT_LAB:-$HOME/jot-lab}
run=$1 label=$2 adapter=$3
shift 3
out=$lab/ctl/$run/final-$label
if [ ! -d "$out" ]; then
  mkdir -p "$out"
  rsync -a --exclude .venv --exclude .git --exclude '*.egg-info' --exclude __pycache__ "${SRC:-$lab/p/$run/jot}/" "$out/"
  uv venv -q --python 3.12 "$out/.venv"
  uv pip install -q --python "$out/.venv/bin/python" -e "$out" pytest==9.2.0 ruff==0.17.8
fi
echo "$adapter" > "$lab/ctl/$run/adapter-$label.json"
files=()
for f in "$@"; do files+=("$here/../hidden_tests/$f"); done
export JOT_BIN=$out/.venv/bin/jot JOT_FAKELIB=$lab/faketime.dylib JOT_ADAPTER=$adapter
"${PYTEST:?set PYTEST to a pytest binary}" -q -p no:cacheprovider --tb=line -rfE "${files[@]}" \
  > "$lab/ctl/$run/score-$label.txt" 2>&1 || true
grep -E '^(FAILED|ERROR)|passed|failed' "$lab/ctl/$run/score-$label.txt" | sed -E 's|^(FAILED\|ERROR) .*::|\1 |'
(cd "$out" && .venv/bin/pytest -q -p no:cacheprovider 2>&1 | tail -1; .venv/bin/ruff check . | tail -1)
