"""Score the tree of a run: hidden tests, the project's own suites and its code checks.

  score.py baseline <task>              tests that fail on the start commit, back end 3 times
  score.py run <run> [first|end]        the tree at the first "done", or at the end (default)
  score.py chain <run> <task>           the end of one task of a chain, with the tests of all tasks so far
  score.py chain <run> <task> first     the same at the first "done" of the task, hidden tests only
  score.py tree <task> <label> <git dir> <tree>   any other tree, such as the real solution

The tree is built fresh in $BIG_LAB/score/<label>. The result is <label>.json next to it.
"""

import json
import os
import shutil
import subprocess
import sys

import bench
import common
from common import BENCH, HERE, LAB, TASKS

PY_HIDDEN = {
    "markdown-notes": "test_hidden_markdown_notes.py",
    "manual-workflow": "test_hidden_manual_workflow.py",
}
UI_HIDDEN = {"markdown-notes": "hidden-markdown-notes.spec.ts"}
CHAIN_HIDDEN = {t: f"test_hidden_{t.replace('-', '_')}.py" for t in common.CHAIN[1:]}
# The last task of the chain replaces the rule that these tests check.
REPLACED = ("test_only_the_author_may_edit", "test_pinning_does_not_open_the_text_to_others")
UI_TARGET = "src/app/components/document-notes/hidden-markdown-notes.spec.ts"


def env():
    keep = {k: v for k, v in os.environ.items() if k not in ("VIRTUAL_ENV", "PYTHONDONTWRITEBYTECODE")}
    # Nothing listens on port 1: a test that needs Redis fails here in the same way for every tree.
    return keep | {
        "PAPERLESS_REDIS": "redis://127.0.0.1:1",
        "MAGIC": str(LAB / "magic/pylibmagic/magic.mgc"),
        "PAPERLESS_SECRET_KEY": "only-for-this-test-project",
        "NG_CLI_ANALYTICS": "false",
        "CI": "1",
        "PYTHONPATH": str(HERE),  # for the plugin nodeids.py
    }


def build(label, git_dir, tree):
    out = LAB / "score" / label
    shutil.rmtree(out, ignore_errors=True)
    out.mkdir(parents=True)
    tar = subprocess.run(["git", "-C", git_dir, "archive", tree], check=True, capture_output=True).stdout
    subprocess.run(["tar", "-x", "-C", str(out)], input=tar, check=True)
    bench.install(out)
    return out


def run(cmd, cwd, minutes=20, extra=None):
    try:
        p = subprocess.run(
            cmd, cwd=cwd, env=env() | (extra or {}), capture_output=True, text=True, timeout=minutes * 60
        )
        return p.returncode, p.stdout + p.stderr
    except subprocess.TimeoutExpired as exc:
        return "timeout", (exc.stdout or b"").decode()


def pytest(out, paths, jobs=8):
    """{test: "passed" | "failed"}. A collection error counts as a failed file."""
    report = out / "score-nodeids.json"
    report.unlink(missing_ok=True)
    cmd = [out / ".venv/bin/pytest", *paths, "--no-cov", "-q", "-n", str(jobs), "-p", "no:sugar"]
    extra = {"SCORE_NODEIDS": str(report)}
    _, text = run([*map(str, cmd), "-p", "nodeids", "-rA", "--tb=line"], out, extra=extra)
    (out / "score-pytest.txt").write_text(text)
    return json.loads(report.read_text())


def jest(out, *paths):
    """The same for the front end. A skipped test is left out, so it is reported as gone."""
    report = out / "score-jest.json"
    report.unlink(missing_ok=True)
    cmd = ["npx", "--no-install", "jest", *paths, "--coverage=false", "-w", "8", "--json"]
    _, text = run([*cmd, f"--outputFile={report}"], out / "src-ui")
    (out / "score-jest.txt").write_text(text)
    result = {}
    for file in json.loads(report.read_text())["testResults"]:
        name = file["name"].split("/src-ui/")[-1]
        if not file["assertionResults"]:  # the file does not compile
            result[name] = "failed"
        for t in file["assertionResults"]:
            if t["status"] in ("passed", "failed"):
                result[f"{name} > {t['fullName']}"] = t["status"]
    return result


def failed(result):
    return sorted(k for k, v in result.items() if v == "failed")


def checks(out, base):
    """The project's own checks: ok, or the end of the output."""
    python = str(out / ".venv/bin/python")
    ui = out / "src-ui"
    (out / "consume").mkdir(exist_ok=True)  # manage.py refuses to start without it
    changed = [
        f
        for f in sh_lines("git", "diff", "--no-index", "--name-only", "--diff-filter=d", base, out)
        if f.endswith(".py") and "/.venv/" not in f and "/node_modules/" not in f
    ]
    todo = {
        "migrations": ([python, "manage.py", "makemigrations", "--check", "--dry-run"], out / "src"),
        "ruff": ([str(out / ".venv/bin/ruff"), "check", "--no-fix", *changed], out),
        "format": ([str(out / ".venv/bin/ruff"), "format", "--check", *changed], out),
        "types and templates": (["npx", "--no-install", "ngc", "-p", "tsconfig.app.json", "--noEmit"], ui),
        "lint": (["npx", "--no-install", "ng", "lint"], ui),
    }
    result = {}
    for name, (cmd, cwd) in todo.items():
        if name in ("ruff", "format") and not changed:
            result[name] = "ok"
            continue
        code, text = run(cmd, cwd)
        result[name] = "ok" if code == 0 else text.strip()[-800:]
    return result


def sh_lines(*cmd):
    return subprocess.run([str(c) for c in cmd], capture_output=True, text=True).stdout.splitlines()


def baseline(task):
    out = build(f"base-{task}", LAB / f"base/{task}-plain", "HEAD")
    runs = [pytest(out, []) for _ in range(3)]
    data = {
        "py": sorted(set().union(*map(failed, runs))),
        "py_always": sorted(set.intersection(*(set(failed(r)) for r in runs))),
        "py_tests": [len(r) for r in runs],
        "ui": failed(ui := jest(out)),
        "ui_tests": len(ui),
        "names": sorted(set(runs[0]) | set(ui)),
        "checks": checks(out, LAB / f"base/{task}-plain"),
    }
    (LAB / f"score/base-{task}.json").write_text(json.dumps(data, indent=1))
    print({k: len(v) if isinstance(v, list) and k != "py_tests" else v for k, v in data.items()})


def score(task, label, git_dir, tree):
    tasks = [*common.earlier(task), task]
    start = tasks[0]  # the project of a chain is that of its first task
    known = json.loads((LAB / f"score/base-{start}.json").read_text())
    out = build(label, git_dir, tree)
    data = {"task": task, "label": label, "tree": tree, "hidden": {}}

    # The project's own tests, as the run left them. A new failure must fail 2 more times, alone.
    for kind, first, again in (
        ("py", pytest(out, []), lambda names: pytest(out, names, 2)),
        ("ui", jest(out), lambda names: jest(out, *sorted({n.split(" > ")[0] for n in names}))),
    ):
        new = set(failed(first)) - set(known[kind])
        for _ in range(2):
            rerun = again(sorted(new)) if new else {}
            new = {n for n in new if rerun.get(n) != "passed"}  # a test that did not run stays a failure
        data[f"{kind}_new_failures"] = sorted(new)
        data[f"{kind}_tests"] = len(first)
        gone = [n for n in known["names"] if (n.startswith("src/app") == (kind == "ui")) and n not in first]
        data[f"{kind}_tests_gone"] = gone
    data["checks"] = {
        k: v for k, v in checks(out, LAB / f"base/{start}-plain").items() if known["checks"][k] == "ok"
    }

    data["hidden"] = all_hidden(out, task)
    (LAB / f"score/{label}.json").write_text(json.dumps(data, indent=1))
    for group, tests in data["hidden"].items():
        print(f"{group}: {sum(v == 'passed' for v in tests.values())}/{len(tests)}", failed(tests) or "")
    for key in ("py_new_failures", "ui_new_failures", "py_tests_gone", "ui_tests_gone", "checks"):
        print(f"{key}: {data[key]}")


def all_hidden(out, task):
    """{group: {test: state}} for this task and the ones before it in the chain."""
    found = {}
    for t in [*common.earlier(task), task]:
        hidden = hidden_tests(out, t)
        if task == common.CHAIN[-1]:
            hidden = {k: v for k, v in hidden.items() if not k.endswith(REPLACED)}
        for name, state in hidden.items():
            groups = ("Opening", "Factsheet", "Carried", "Codebase", "")
            group = next(g for g in groups if g.lower() in name.lower()) or "file did not load"
            if t != task:
                group, name = f"{t}, {group}", f"{t}: {name}"
            found.setdefault(group, {})[name] = state
    return found


def hidden_tests(out, task):
    tests = out / "src/documents/tests"
    if task in CHAIN_HIDDEN:
        folder, file = common.CHAIN_DIR / "hidden_tests", CHAIN_HIDDEN[task]
        shutil.copy(folder / "chain_base.py", tests)
    else:
        folder, file = BENCH / "hidden_tests", PY_HIDDEN[task]
    shutil.copy(folder / file, tests)
    path = str((tests / file).relative_to(out))
    hidden = {k.split("::", 1)[-1]: v for k, v in pytest(out, [path], 4).items()}
    if task in UI_HIDDEN:
        shutil.copy(BENCH / "hidden_tests" / UI_HIDDEN[task], out / "src-ui" / UI_TARGET)
        hidden |= {k.split(" > hidden: ")[-1]: v for k, v in jest(out, UI_TARGET).items()}
    return hidden


def main():
    mode, *args = sys.argv[1:]
    if mode == "baseline":
        baseline(*args)
    elif mode == "tree":
        score(*args)
    elif mode == "chain":
        name, task, *when = args
        session = next(s["session"] for s in common.read_log(name, "sessions.jsonl") if s.get("task") == task)
        trees = [t for t in common.read_log(name, "trees.jsonl") if t["session"] == session]
        if when != ["first"]:
            score(task, f"{name}-{task}", common.project(name), trees[-1]["tree"])
            return
        done = [d["turn"] for d in common.read_log(name, "done.jsonl") if d["done"] and d["session"] == session]
        tree = next(t["tree"] for t in trees if t["turn"] == done[0])
        label = f"{name}-{task}-first"
        found = all_hidden(build(label, common.project(name), tree), task)
        (LAB / f"score/{label}.json").write_text(json.dumps({"tree": tree, "hidden": found}, indent=1))
        for group, tests in found.items():
            print(f"{group}: {sum(v == 'passed' for v in tests.values())}/{len(tests)}", failed(tests) or "")
    elif mode == "run":
        name, when = args[0], (args[1:] or ["end"])[0]
        trees = common.read_log(name, "trees.jsonl")
        if when == "first":
            done = [d["turn"] for d in common.read_log(name, "done.jsonl") if d["done"]]
            trees = [t for t in trees if t["turn"] == (done or [trees[-1]["turn"]])[0]]
        task = next(s["task"] for s in common.read_log(name, "sessions.jsonl") if "task" in s)
        assert task in TASKS
        score(task, f"{name}-{when}", common.project(name), trees[-1]["tree"])


main()
