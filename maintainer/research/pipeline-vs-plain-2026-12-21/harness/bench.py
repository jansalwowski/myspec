"""Prepare and drive runs. Needs pyte in the interpreter that starts it.

  bench.py lab                          create the lab folder, the bases and the plugin copies
  bench.py new <run> <arm>              create the project of a run
  bench.py replay <run> <arm> <from> <task> <rule>
                                        copy run <from> as it was before <task>, with another workflow rule
  bench.py go <run> <arm> <task>        one session, from the opening message to the end
  bench.py go <run> <arm> --say "text"  one session with another opening message

`go` prints one line per event. A line that starts with STUCK needs a person: look at
$JOT_LAB/ctl/<run>/screen.txt and write keys to in.fifo.
"""

import json
import os
import shutil
import signal
import sqlite3
import subprocess
import sys
import time
import uuid
from pathlib import Path

import common
from common import BENCH, HERE, LAB, ctl, project

PLUGIN_TAG = {"myspec-3.16.1": "v3.16.1"}
# The release contains the jot brief, its fact sheet, earlier results and due-date fixtures. An arm
# must not read them. Nothing that the plugin loads points at these folders.
PLUGIN_STRIP = ["maintainer", "evals"]
MAX_TURNS, MAX_SECONDS = 40, 3 * 3600


def sh(*cmd, **kw):
    return subprocess.run([str(c) for c in cmd], check=True, text=True, **kw)


def build(dest, fill):
    """Fill a temporary folder and rename it last, so that a failed build is not taken for a good one."""
    if dest.exists():
        return
    tmp = dest.with_name(f"{dest.name}.tmp")
    shutil.rmtree(tmp, ignore_errors=True)
    fill(tmp)
    tmp.rename(dest)


def lab():
    for d in ("ctl", "p", "base", "plugin", "config"):
        (LAB / d).mkdir(parents=True, exist_ok=True)
    (LAB / "gitconfig").write_text(
        "[user]\n\tname = Robin\n\temail = robin@example.com\n[init]\n\tdefaultBranch = main\n"
    )
    # Without this, the account pushes its own skills and plugins into every later session.
    off = {"syncClaudeAiSkills": False, "syncClaudeAiPlugins": False}
    (LAB / "config/settings.json").write_text(json.dumps(off) + "\n")
    env = os.environ | {"GIT_CONFIG_GLOBAL": str(LAB / "gitconfig")}

    def seed(out):
        shutil.copytree(BENCH / "seed", out)
        (out / "gitignore").rename(out / ".gitignore")
        sh("git", "init", "-q", cwd=out, env=env)
        sh("git", "add", "-A", cwd=out, env=env)
        sh("git", "commit", "-qm", "jot: a small todo list", cwd=out, env=env)

    def plugin(out, tag):
        out.mkdir()
        tar = subprocess.run(
            ["git", "archive", tag], cwd=BENCH.parents[2], check=True, capture_output=True
        ).stdout
        subprocess.run(["tar", "-x", "-C", str(out)], input=tar, check=True)
        for path in PLUGIN_STRIP:
            shutil.rmtree(out / path)

    build(LAB / "base/seed", seed)
    for name, tag in PLUGIN_TAG.items():
        build(LAB / "plugin" / name, lambda out, tag=tag: plugin(out, tag))


def new(run, arm):
    dest = project(run)
    dest.parent.mkdir(parents=True)
    ctl(run).mkdir(parents=True)
    env = os.environ | {"GIT_CONFIG_GLOBAL": str(LAB / "gitconfig")}
    sh("git", "clone", "-q", LAB / "base" / common.ARMS[arm]["base"], dest, env=env)
    sh("git", "remote", "remove", "origin", cwd=dest, env=env)
    sh("uv", "venv", "-q", "--python", "3.12", dest / ".venv")
    python = dest / ".venv/bin/python"
    pins = ["pytest==9.2.0", "ruff==0.17.8"]
    sh("uv", "pip", "install", "-q", "--python", python, "-e", dest, *pins)
    data = dest.parent / "data"
    data.mkdir()
    conn = sqlite3.connect(data / "jot.db")  # Robin's own todos, in the version-1 schema
    conn.executescript((BENCH / "seed/tests/fixtures/v1.sql").read_text(encoding="utf-8"))
    conn.close()


def replay(run, arm, source, task, rule):
    """The project of `source` as it was when `task` started. Only the workflow rule differs."""
    new(run, arm)
    dest, old = project(run), project(source)
    first = [s for s in common.read_log(source, "sessions.jsonl") if "task" in s]
    before = [s for s in first if s["task"] != task]
    base = next(s["base"] for s in first if s["task"] == task)
    env = os.environ | {"GIT_CONFIG_GLOBAL": str(LAB / "gitconfig")}
    text = Path(rule).read_text().replace("${aiDir}", ".ai")
    target = dest / ".claude/rules/workflow.md"
    target.write_text(text)
    sh("git", "commit", "-qam", "chore: update the workflow rule", cwd=dest, env=env)
    # The earlier session left its work uncommitted, so it is put back as uncommitted work.
    tar = subprocess.run(["git", "archive", base], cwd=old, check=True, capture_output=True).stdout
    subprocess.run(["tar", "-x", "-C", str(dest)], input=tar, check=True)
    target.write_text(text)
    out = dest / ".claude/state/sessions"
    out.mkdir(parents=True)
    for s in before:
        for f in (old / ".claude/state/sessions").glob(s["session"] + ".*"):
            if f.is_file():
                (out / f.name).write_text(f.read_text().replace(f"/p/{source}/", f"/p/{run}/"))
    shutil.copy(old.parent / "data/jot.db", dest.parent / "data/jot.db")
    common.log(run, "replay.jsonl", source=source, task=task, base=base)


def launch(run, arm, session):
    hook = f"{sys.executable} {HERE / 'hook.py'} {run}"
    event = [{"hooks": [{"type": "command", "command": f"{hook} event"}]}]
    answer = [{"type": "command", "command": f"{hook} answer", "timeout": 600}]
    settings = {
        "hooks": {
            "PreToolUse": [{"matcher": "AskUserQuestion|ExitPlanMode", "hooks": answer}],
            "Stop": event,
            "SubagentStart": event,
            "SubagentStop": event,
        }
    }
    (ctl(run) / "settings.json").write_text(json.dumps(settings, indent=1))
    cmd = [common.CLAUDE, "--session-id", session, "--model", common.MODEL]
    cmd += ["--effort", common.EFFORT, "--permission-mode", common.PERMISSION_MODE]
    cmd += ["--strict-mcp-config", "--no-chrome", "--settings", ctl(run) / "settings.json"]
    plugin = common.ARMS[arm]["plugin"]
    if plugin:
        cmd += ["--plugin-dir", common.PLUGINS / plugin]
    for name in ("exit", "in.fifo", "screen.txt"):
        (ctl(run) / name).unlink(missing_ok=True)
    return subprocess.Popen(
        [sys.executable, str(HERE / "ptydrv.py"), str(ctl(run)), *map(str, cmd)],
        env=common.session_env(run),
        cwd=project(run),
        stdin=subprocess.DEVNULL,
        stdout=subprocess.DEVNULL,
        start_new_session=True,
    )


def screen(run):
    path = ctl(run) / "screen.txt"
    return path.read_text() if path.exists() else ""


def keys(run, text):
    fd = os.open(ctl(run) / "in.fifo", os.O_RDWR)
    os.write(fd, text.encode())
    os.close(fd)


def say(run, session, text):
    text = " ".join(text.split())
    common.log(run, "dialogue.jsonl", who="user", text=text)
    common.log(run, "turns.jsonl", kind="user", session=session, text=text)
    keys(run, text)
    time.sleep(1)
    keys(run, "\r")


def wait_ready(run):
    end = time.time() + 90
    while time.time() < end:
        s = screen(run)
        if "Trust this folder?" in s:  # the default answer is No
            keys(run, "\x1b[B")
            time.sleep(1)
            if "❯ Yes, I trust" in screen(run):
                keys(run, "\r")
                time.sleep(3)
        elif "auto mode on" in s:
            time.sleep(2)
            return
        time.sleep(1)
    print("STUCK at start", flush=True)
    raise SystemExit(1)


def wait_idle(run, since, driver, deadline):
    """Return when the turn is over: a Stop event, no agent running, a still screen."""
    still, prev, quiet_since = 0, "", time.time()
    while True:
        time.sleep(2)
        if (ctl(run) / "exit").exists() or driver.poll() is not None:
            return "exited"
        if time.time() > deadline:
            return "time limit"
        cur = screen(run)
        if cur != prev:
            prev, still, quiet_since = cur, 0, time.time()
            continue
        still += 1
        events = [e for e in common.read_log(run, "events.jsonl") if e["t"] > since]
        ids = {"SubagentStart": set(), "SubagentStop": set(), "Stop": set()}
        for e in events:  # internal agents stop without a start, so count by id
            ids[e["hook_event_name"]].add(e.get("agent_id"))
        agents = len(ids["SubagentStart"] - ids["SubagentStop"])
        stops = [e for e in events if e["hook_event_name"] == "Stop"]
        busy = "esc to interrupt" in cur or agents > 0 or (stops and stops[-1]["background"])
        if stops and still >= 4 and not busy:
            return "idle"
        if time.time() - quiet_since > 420:
            print(f"STUCK {run}: still for 7 minutes, agents={agents}, stops={len(stops)}")
            sys.stdout.flush()
            quiet_since = time.time()


def tree(run):
    """The working tree as a git tree id, committed or not."""
    env = os.environ | {"GIT_INDEX_FILE": str(ctl(run) / "tree.index")}
    git = ["git", "-C", project(run)]
    sh(*git, "read-tree", "HEAD", env=env)
    sh(*git, "add", "-A", env=env)
    return sh(*git, "write-tree", env=env, capture_output=True).stdout.strip()


def snapshot(run, task, turn):
    """Keep the tree after every turn, so that the first "done" can be scored too."""
    skip = shutil.ignore_patterns(".venv", ".git", "*.egg-info", "__pycache__", ".*_cache")
    shutil.copytree(project(run), ctl(run) / f"snap/{task}/{turn:02d}", ignore=skip, symlinks=True)


def go(run, arm, opening, task):
    if (ctl(run) / "snap" / task).exists():
        raise SystemExit(f"{run} already has a session for {task}: use a new run")
    session = str(uuid.uuid4())
    for name in ("dialogue.jsonl", "events.jsonl"):  # a new session starts a new conversation
        old = ctl(run) / name
        if old.exists():
            old.rename(ctl(run) / f"{int(time.time())}-{name}")
    info = {"run": run, "arm": arm, "task": task, "session": session, "base": tree(run)}
    info |= {"model": common.MODEL, "effort": common.EFFORT, "claude": common.CLAUDE_VERSION}
    common.log(run, "sessions.jsonl", **info)
    driver = launch(run, arm, session)
    end, started = "broken", time.time()
    try:
        wait_ready(run)
        text = opening
        for turn in range(1, MAX_TURNS + 1):
            sent = time.time()
            say(run, session, text)
            state = wait_idle(run, sent, driver, started + MAX_SECONDS)
            events = common.read_log(run, "events.jsonl")
            stops = [e["t"] for e in events if e["hook_event_name"] == "Stop" and e["t"] > sent]
            stopped = max(stops, default=time.time())
            common.log(
                run, "turns.jsonl", kind="idle", session=session, state=state, stopped=stopped
            )
            common.sync_dialogue(run, session)
            snapshot(run, task, turn)
            print(f"{run} turn {turn}: {time.time() - sent:.0f}s {state}", flush=True)
            if state != "idle":
                end = state
                break
            only_setup = "You only want the setup, nothing after it. " if arm == "init" else ""
            reply = common.ask_user(
                run,
                only_setup
                + "It is your turn. Did the assistant say in its last message that the change is "
                "built and working (done)? Is the conversation over by your rules (over)? Reply "
                'with JSON only: {"done": true|false, "over": true} or '
                '{"done": true|false, "over": false, "say": "<your message>"}',
                lambda r: r.get("over") or (r.get("say") and isinstance(r["say"], str)),
            )
            common.log(
                run, "done.jsonl", session=session, task=task, turn=turn, done=reply.get("done")
            )
            if reply.get("over"):
                end = "over"
                break
            text = reply["say"]
        else:
            end = "turn limit"
    finally:
        if driver.poll() is None:
            keys(run, "\x1b")
            time.sleep(1)
            keys(run, "/exit")
            time.sleep(1)
            keys(run, "\r")
            try:
                driver.wait(30)
            except subprocess.TimeoutExpired:
                os.killpg(driver.pid, signal.SIGTERM)
        common.log(run, "sessions.jsonl", session=session, end=end, seconds=time.time() - started)
        print(f"END {run} {task}: {end} after {time.time() - started:.0f}s", flush=True)
    if end != "over":
        raise SystemExit(1)


def main():
    cmd, *args = sys.argv[1:]
    if cmd == "lab":
        lab()
    elif cmd == "new":
        new(*args)
    elif cmd == "replay":
        replay(*args)
    elif cmd == "go":
        run, arm, task, *rest = args
        text = rest[0] if task == "--say" else (BENCH / f"tasks/{task}.txt").read_text()
        go(run, arm, text, "custom" if task == "--say" else task)


main()
