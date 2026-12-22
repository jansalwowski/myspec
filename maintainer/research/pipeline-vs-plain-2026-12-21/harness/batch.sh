#!/bin/bash
# batch.sh <run>:<arm>:<task>[,<task>] ...
# Run sessions one after another. Tasks after a comma are new sessions on the same project.
# PYTHON is an interpreter with pyte.
set -uo pipefail
here=$(cd "$(dirname "$0")" && pwd)
lab=${JOT_LAB:-$HOME/jot-lab}
for item in "$@"; do
  IFS=: read -r run arm tasks <<< "$item"
  "$PYTHON" "$here/bench.py" new "$run" "$arm" || { echo "BROKEN new $run"; continue; }
  for task in ${tasks//,/ }; do
    "$PYTHON" "$here/bench.py" go "$run" "$arm" "$task"; status=$?
    # The line counts need the tree as this session left it.
    "$PYTHON" "$here/measure.py" "$run" | tail -1 > "$lab/ctl/$run/measure-$task.json"
    [ $status -eq 0 ] || { echo "BROKEN $run $task"; break; }
  done
done
echo "BATCH DONE"
