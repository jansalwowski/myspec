"""Score every session of the given runs, in parallel.

  score_all.py <adapters.json> <run> [<run> ...]

Two trees per session: `first`, when the assistant first said that the work was done, and `end`.
adapters.json maps a run to the command names that the request leaves open. Needs PYTEST.
"""

import json
import os
import subprocess
import sys
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

import common

TESTS = {
    "small-undone": ["test_small_undone.py"],
    "small-duplicates": ["test_small_duplicates.py"],
    "medium-due-dates": ["test_medium_due_dates.py"],
    "followup-snooze": ["test_followup_snooze.py", "test_medium_due_dates.py"],
}


def jobs(run):
    for snaps in sorted((common.ctl(run) / "snap").iterdir()):
        task, turns = snaps.name, sorted(p.name for p in snaps.iterdir())
        said = [d["turn"] for d in common.read_log(run, "done.jsonl") if d["task"] == task]
        done = [
            d["turn"]
            for d in common.read_log(run, "done.jsonl")
            if d["task"] == task and d["done"]
        ]
        if not said:
            continue  # the session still runs
        yield run, task, "end", snaps / turns[-1]
        if done and done[0] < int(turns[-1]):
            yield run, task, "first", snaps / f"{done[0]:02d}"


def score(job, adapters):
    run, task, when, tree = job
    adapter = json.dumps(adapters.get(run, {}))
    cmd = [common.HERE / "score.sh", run, f"{task}-{when}", adapter, *TESTS[task]]
    env = os.environ | {"SRC": str(tree)}
    p = subprocess.run(cmd, env=env, capture_output=True, text=True, check=False)
    return f"{run} {task} {when} ({tree.name}): " + " | ".join(p.stdout.split("\n")) + p.stderr


def main():
    adapters = json.loads(Path(sys.argv[1]).read_text())
    todo = [j for run in sys.argv[2:] for j in jobs(run)]
    with ThreadPoolExecutor(6) as pool:
        for line in pool.map(lambda j: score(j, adapters), todo):
            print(line, flush=True)


main()
