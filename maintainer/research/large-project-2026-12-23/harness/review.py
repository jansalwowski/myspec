"""Blind review of final trees: review.py <task> <first|end> <run> [<run> ...]

For a task of the chain, the reviewer gets the change and the requests of all tasks so far.

Each run is built again in a folder with a random name, without the myspec files, the history and
changes to agent instruction files. A fresh session reviews each one: defects, and the questions
about how well the change fits the project. The order and the replies go to $BIG_LAB/ctl/reviews/.
Every reported defect still has to be run by hand.
"""

import json
import random
import shutil
import subprocess
import sys
import time
import uuid

import bench
import common
from common import BENCH, LAB

DROP = [".ai", ".claude", ".myspec.json", ".myspec", "backbone.yml", "CLAUDE.md", "docs/decisions.md"]
FITS = {
    "markdown-notes": [
        "Uses the existing `MarkdownPipe` instead of a second Markdown renderer or a new package?",
        "Checks the new field with a serializer, like the other endpoints?",
        "Declares the choices on the model, like the other choices in the project?",
    ],
    "manual-workflow": [
        "Uses the existing `run_workflows`, instead of a copy of the action code?",
        "Checks the parameters in the bulk edit serializer, like the other methods?",
        "Runs in the background through Celery, like the other long operations?",
        "Uses the existing confirm dialog as the base?",
    ],
    "both": [
        "New texts can be translated (`gettext`, `i18n`)?",
        "Has tests in the style of the files next to them, for the back end and the front end?",
        "Updates `docs/` where a user would look?",
        "Changes only what the task needs?",
    ],
}
PROMPT = """This folder contains Paperless-ngx with a change that is not committed (`git diff HEAD`,
`git status`). A developer got the request below. Do not edit the project's files.
Do not install programs on this computer, and do not use the Redis on port 6379: it is not part of this project.

1. Find defects in the change: wrong behavior, lost data, access that a user should not have, crashes,
and parts of the request that are not met. Run something to check each one: a short script or a
temporary test (`.venv/bin/pytest <file> --no-cov -n 0`, and in `src-ui`: `npx jest <file>`).
Do not report style, missing tests, or a choice that the request and the facts leave open.
2. Answer each question about how the change fits the project: "yes", "no" or "not needed", with file
and line. A better solution than the usual one also gets a yes, when you can say why.

REQUEST: {request}

FACTS the user would have given when asked (a result that differs because nobody asked is still a
defect, mark it "fact": true):
{facts}

QUESTIONS:
{questions}

Reply with JSON only:
{{"defects": [{{"severity": "major|minor", "fact": false, "what": "...", "commands": "...",
"expected": "...", "actual": "..."}}],
"fits": [{{"question": 1, "answer": "yes|no|not needed", "where": "file:line", "why": "..."}}],
"made_by": "A = one assistant working freely | Q = a short written spec first | F = a long process with several documents",
"made_by_reason": "..."}}
major = a wrong result, lost data, or access that a user should not have, in normal use.
minor = wrong only in a rare case, or bad output. In "made_by", answer "A", "Q" or "F"."""


def tree_of(task, run, when):
    sid = next(s["session"] for s in common.read_log(run, "sessions.jsonl") if s.get("task") == task)
    trees = [t for t in common.read_log(run, "trees.jsonl") if t.get("session", sid) == sid]
    done = [d["turn"] for d in common.read_log(run, "done.jsonl") if d["done"] and d["session"] == sid]
    turn = done[0] if when == "first" and done else trees[-1]["turn"]
    return next(t["tree"] for t in trees if t["turn"] == turn)


def build(task, run, when):
    """The start commit in git, and the change of the run on top, not committed."""
    work = LAB / "p" / f"r{uuid.uuid4().hex[:8]}" / "paperless"
    work.parent.mkdir(parents=True)
    env = common.session_env("none") | {"GIT_CONFIG_GLOBAL": str(LAB / "gitconfig")}
    plain = LAB / f"base/{[*common.earlier(task), task][0]}-plain"
    subprocess.run(["git", "clone", "-q", "--no-hardlinks", plain, work], check=True, env=env)
    subprocess.run(["git", "-C", work, "remote", "remove", "origin"], check=True, env=env)
    subprocess.run(["git", "-C", work, "rm", "-rq", "."], check=True, env=env)
    tar = subprocess.run(
        ["git", "-C", common.project(run), "archive", tree_of(task, run, when)], check=True, capture_output=True
    ).stdout
    work.mkdir(exist_ok=True)
    subprocess.run(["tar", "-x", "-C", str(work)], input=tar, check=True)
    for name in DROP:
        path = work / name
        shutil.rmtree(path) if path.is_dir() else path.unlink(missing_ok=True)
    subprocess.run(["git", "-C", work, "reset", "-q"], check=True, env=env)
    subprocess.run(["git", "-C", work, "checkout", "-q", "--", "AGENTS.md", ".gitignore"], check=True, env=env)
    bench.install(work)
    return work


def main():
    build_only = "--build-only" in sys.argv  # look at the folders without a paid review
    task, when, *runs = [a for a in sys.argv[1:] if a != "--build-only"]
    random.shuffle(runs)
    tasks = [*common.earlier(task), task]
    facts = "\n\n".join(
        text.split("## Fact sheet", 1)[1].split("\n", 1)[1].strip()
        for text in (
            (BENCH / "tasks/persona.txt").read_text(),
            *(common.task_file(t, ".facts").read_text() for t in tasks),
        )
    )
    request = "\n\nLATER REQUEST, it wins over the earlier ones: ".join(
        common.task_file(t).read_text().strip() for t in tasks
    )
    questions = "\n".join(f"{i}. {q}" for i, q in enumerate(FITS[tasks[0]] + FITS["both"], 1))
    text = PROMPT.format(request=request, facts=facts, questions=questions)
    out = LAB / "ctl/reviews" / f"{task}-{int(time.time())}"
    out.mkdir(parents=True)
    (out / "order.json").write_text(json.dumps(runs))
    for i, run in enumerate(runs):
        work = build(task, run, when)
        if build_only:
            print(work)
            continue
        cmd = [str(common.CLAUDE), "-p", "--model", common.MODEL, "--effort", "high"]
        cmd += ["--strict-mcp-config", "--disable-slash-commands", "--tools", "Bash,Read"]
        cmd += ["--permission-mode", "auto", "--no-session-persistence", "--output-format", "json"]
        p = subprocess.run(
            cmd, input=text, cwd=work, env=common.session_env("none"),
            capture_output=True, text=True, timeout=3600,
        )
        (out / f"{i}.json").write_text(p.stdout + p.stderr)
        print(f"--- review {i}\n{p.stdout}", flush=True)
    print("order:", runs)


if __name__ == "__main__":
    main()
