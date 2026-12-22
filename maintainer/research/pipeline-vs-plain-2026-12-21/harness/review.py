"""Blind review of final trees: review.py <task> <label> <run> [<run> ...]

Copies final-<label> of each run (made by score.sh) to a shuffled folder without documents,
agent files and git history, and lets a fresh session review each copy. The order and the replies
go to $JOT_LAB/ctl/reviews/<task>-<time>/. Every reported defect still has to be run by hand.
"""

import json
import random
import shutil
import subprocess
import sys
import time
import uuid
from concurrent.futures import ThreadPoolExecutor

import common
from common import BENCH, LAB

DROP = [".ai", ".claude", ".myspec.json", ".myspec", "CLAUDE.md", "AGENTS.md", "backbone.yml"]
DROP += [".venv", ".git", ".pytest_cache", ".ruff_cache", "__pycache__", "*.egg-info"]
PROMPT = """The folder contains `jot`, a small Python todo list. A developer got the request below.
Find defects in the result: wrong behavior, lost data, crashes, and requests that are not met.
Run the program to check each one (`JOT_DB=<temp file> python3 -m jot.cli ...`; python3 here is
{python}). `tests/fixtures/v1.sql` builds a database from before the change. Do not edit files.
Do not report style, missing tests, or a choice that the request and the facts leave open.

REQUEST: {request}

FACTS the user would have given when asked (a result that differs because nobody asked is still a
defect, mark it "fact": true):
{facts}

Reply with JSON only:
{{"defects": [{{"severity": "major|minor", "fact": false, "what": "...", "commands": "...",
"expected": "...", "actual": "..."}}],
"made_by": "A = one assistant working freely | B = a process with written specifications",
"made_by_reason": "..."}}
major = wrong result or lost data in normal use. minor = wrong only in a rare case, or bad output.
In "made_by", answer "A" or "B"."""


def main():
    task, label, *runs = sys.argv[1:]
    random.shuffle(runs)
    persona = (BENCH / "tasks/persona.txt").read_text()
    facts = persona.split("## Fact sheet")[1].split("| Where to work")[0].strip()
    request = (BENCH / f"tasks/{task}.txt").read_text().strip()
    out = LAB / "ctl/reviews" / f"{task}-{int(time.time())}"
    out.mkdir(parents=True)
    (out / "order.json").write_text(json.dumps(runs))

    def one(i):
        work = LAB / "p" / f"r{uuid.uuid4().hex[:8]}" / "jot"
        source = common.ctl(runs[i]) / f"final-{label}"
        shutil.copytree(source, work, ignore=shutil.ignore_patterns(*DROP))
        python = sys.executable
        cmd = [str(common.CLAUDE), "-p", "--model", common.MODEL, "--effort", "high"]
        cmd += ["--strict-mcp-config", "--disable-slash-commands", "--tools", "Bash,Read"]
        cmd += ["--permission-mode", "auto", "--no-session-persistence"]
        env = common.session_env("none") | {"JOT_DB": str(work.parent / "jot.db")}
        text = PROMPT.format(request=request, facts=facts, python=python)
        p = subprocess.run(
            cmd, input=text, cwd=work, env=env, capture_output=True, text=True, timeout=1200
        )
        (out / f"{i}.txt").write_text(p.stdout + p.stderr)
        return p.stdout

    with ThreadPoolExecutor(5) as pool:
        for i, reply in enumerate(pool.map(one, range(len(runs)))):
            print(f"--- review {i}\n{reply}")
    print("order:", runs)


main()
