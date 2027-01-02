"""Prepare and drive runs. Needs pyte in the interpreter that starts it.

  bench.py lab                          create the lab folder, the plain bases and the plugin copy
  bench.py new <run> <arm> <task>       create the project of a run
  bench.py base <init run>              make the myspec bases from a finished init run
  bench.py api_rule                     make the plugin and the bases of arm Q2 from those of Q
  bench.py go <run> <arm> <task>        one session, from the opening message to the end
  bench.py go <run> init <task> --say "/myspec:init"
  bench.py chain <run> <arm>            all tasks of the chain, one session each. Goes on where it stopped
  bench.py dry <run> <arm> <task>       start, type the opening, do not send it, stop. Free

`go` prints one line per event. A line that starts with STUCK needs a person: look at
$BIG_LAB/ctl/<run>/screen.txt and write keys to in.fifo.
"""

import json
import os
import shutil
import signal
import subprocess
import sys
import time
import uuid

import common
from common import BENCH, HERE, LAB, TASKS, ctl, project

SOURCE = "https://github.com/paperless-ngx/paperless-ngx.git"
PLUGIN_TAG = {common.MYSPEC: "v3.17.0", common.MYSPEC_CHAIN: "v3.23.0"}
# Arm N of the chain: the only thing that it has and arm A does not.
DECISIONS = """
## Decisions

Before a change, read `docs/decisions.md`. After it, write down there what the user decided and why, in a few lines.
"""
# These folders hold earlier results and test fixtures. Nothing that the plugin loads points at them.
PLUGIN_STRIP = ["maintainer", "evals"]
MAX_TURNS, MAX_SECONDS, MAX_USD = 80, 6 * 3600, float(os.environ.get("BENCH_MAX_USD", 60))
# The rule of PR #903, as (file in the plugin, old text, new text).
API_RULE = [
    (
        "skills/feature-quick/SKILL.md",
        "- No change to login, permissions or payments, and none to an API that others use.\n",
        "- No change to login, permissions or payments.\n"
        "- An API that others use only gains an optional field or parameter on an endpoint that exists, "
        "and every existing call works as before. A new or removed endpoint, or a change that an "
        "existing caller can notice, takes the full pipeline.\n",
    ),
    (
        "framework-files/rules/workflow.md",
        "no change to login, permissions, payments or an API others use; a schema",
        "no change to login, permissions or payments; an API others use only gains an optional field or "
        "parameter; a schema",
    ),
]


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
    for d in ("ctl", "p", "base", "plugin", "empty"):
        (LAB / d).mkdir(parents=True, exist_ok=True)
    (LAB / "gitconfig").write_text(
        "[user]\n\tname = Robin\n\temail = robin@example.com\n[init]\n\tdefaultBranch = main\n"
    )
    # Without this, the account pushes its own skills and plugins into every later session.
    settings = json.loads((common.CONFIG / "settings.json").read_text())
    assert not settings["syncClaudeAiSkills"] and not settings["syncClaudeAiPlugins"]
    env = os.environ | {"GIT_CONFIG_GLOBAL": str(LAB / "gitconfig")}

    def plain(out, commit):
        """The files of one commit in a new repository: no history, no remote, no later code."""
        fetched = out.with_name(f"{out.name}.fetch")
        shutil.rmtree(fetched, ignore_errors=True)
        sh("git", "init", "-q", fetched)
        sh("git", "-C", fetched, "fetch", "-q", "--depth", "1", SOURCE, commit)
        sh("git", "-C", fetched, "checkout", "-q", commit)
        shutil.rmtree(fetched / ".git")
        fetched.rename(out)
        sh("git", "init", "-q", cwd=out, env=env)
        sh("git", "add", "-A", cwd=out, env=env)
        sh("git", "commit", "-qm", "Paperless-ngx", cwd=out, env=env)

    def magic(out):
        """libmagic, which the project needs. A copy here instead of an installation."""
        cmd = ["uv", "pip", "install", "-q", "--python", "3.12", "--target", out]
        sh(*cmd, "--only-binary", ":all:", "pylibmagic")

    def plugin(out, tag):
        out.mkdir()
        tar = subprocess.run(
            ["git", "archive", tag], cwd=BENCH.parents[2], check=True, capture_output=True
        ).stdout
        subprocess.run(["tar", "-x", "-C", str(out)], input=tar, check=True)
        for path in PLUGIN_STRIP:
            shutil.rmtree(out / path)

    (LAB / "bin").mkdir(exist_ok=True)
    (LAB / "bin/brew").write_text("#!/bin/sh\necho 'brew is not available here' >&2\nexit 1\n")
    (LAB / "bin/brew").chmod(0o755)
    build(LAB / "magic", magic)
    for task, commit in TASKS.items():
        build(LAB / f"base/{task}-plain", lambda out, commit=commit: plain(out, commit))

    def decisions(out):
        sh("git", "clone", "-q", "--no-hardlinks", LAB / f"base/{common.CHAIN[0]}-plain", out, env=env)
        with open(out / "AGENTS.md", "a") as f:
            f.write(DECISIONS)
        (out / "docs/decisions.md").write_text("# Decisions\n")
        sh("git", "add", "-A", cwd=out, env=env)
        sh("git", "commit", "-qm", "docs: keep a list of decisions", cwd=out, env=env)

    build(LAB / f"base/{common.CHAIN[0]}-decisions", decisions)
    for name, tag in PLUGIN_TAG.items():
        build(LAB / "plugin" / name, lambda out, tag=tag: plugin(out, tag))


def install(dest):
    """The dependencies of a tree: Python, Node and the libmagic of the lab."""
    quiet = {"stdout": subprocess.DEVNULL}
    env = {k: v for k, v in os.environ.items() if k != "VIRTUAL_ENV"} | {"CI": "1"}
    groups = ["--group", "testing", "--group", "lint", "--no-group", "docs"]
    sh("uv", "sync", "-q", "--frozen", "--python", "3.12", *groups, cwd=dest, env=env)
    # macOS removes DYLD_* from the environment of a shell, so Python sets it for itself.
    site = next((dest / ".venv/lib").glob("python3*/site-packages"))
    (site / "libmagic_path.pth").write_text(
        f"import os; os.environ.setdefault('DYLD_FALLBACK_LIBRARY_PATH', '{LAB / 'magic/pylibmagic'}')\n"
    )
    pnpm = ["pnpm", "install", "--frozen-lockfile", "--ignore-scripts"]
    sh(*pnpm, cwd=dest / "src-ui", env=env, **quiet)


def new(run, arm, task):
    dest = project(run)
    dest.parent.mkdir(parents=True)
    ctl(run).mkdir(parents=True)
    env = os.environ | {"GIT_CONFIG_GLOBAL": str(LAB / "gitconfig")}
    source = LAB / f"base/{task}-{common.ARMS[arm]['base']}"
    sh("git", "clone", "-q", "--no-hardlinks", source, dest, env=env)
    sh("git", "remote", "remove", "origin", cwd=dest, env=env)
    install(dest)


def base(run):
    """Put the files that init made on top of every plain base."""
    first = next(s for s in common.read_log(run, "sessions.jsonl") if "task" in s)
    env = os.environ | {"GIT_CONFIG_GLOBAL": str(LAB / "gitconfig")}
    git = ["git", "-C", project(run)]
    patch = sh(*git, "diff", "--binary", first["base"], tree(run), capture_output=True).stdout

    def fill(out):
        sh("git", "clone", "-q", "--no-hardlinks", LAB / f"base/{task}-plain", out, env=env)
        sh("git", "-C", out, "apply", "--index", "-", input=patch, env=env)
        sh("git", "-C", out, "commit", "-qm", "chore: set up myspec", env=env)

    suffix = common.MYSPEC_CHAIN if first["arm"] == "init5" else "myspec"
    for task in TASKS if suffix == "myspec" else common.CHAIN[:1]:
        build(LAB / f"base/{task}-{suffix}", fill)


def api_rule():
    """v3.17.0 with the rule of PR #903 and nothing else: the plugin and the prepared projects."""

    def change(path, old, new):
        text = path.read_text()
        assert text.count(old) == 1, path
        path.write_text(text.replace(old, new))

    def plugin(out):
        shutil.copytree(LAB / "plugin" / common.MYSPEC, out, symlinks=True)
        for name, old, new in API_RULE:
            change(out / name, old, new)

    def project_files(out, task):
        env = os.environ | {"GIT_CONFIG_GLOBAL": str(LAB / "gitconfig")}
        sh("git", "clone", "-q", "--no-hardlinks", LAB / f"base/{task}-myspec", out, env=env)
        change(out / ".claude/rules/workflow.md", *API_RULE[1][1:])
        sh("git", "-C", out, "commit", "-qam", "chore: set up myspec", "--amend", env=env)

    build(LAB / "plugin" / f"{common.MYSPEC}-api-rule", plugin)
    for task in TASKS:
        build(LAB / f"base/{task}-myspec-api-rule", lambda out, task=task: project_files(out, task))


def launch(run, arm, session):
    hook = f"{sys.executable} {HERE / 'hook.py'} {run}"
    event = [{"hooks": [{"type": "command", "command": f"{hook} event"}]}]
    answer = [{"type": "command", "command": f"{hook} answer", "timeout": 6 * 3600}]
    settings = {
        "hooks": {
            "PreToolUse": [{"matcher": "AskUserQuestion|ExitPlanMode", "hooks": answer}],
            "Stop": event,
            "SubagentStart": event,
            "SubagentStop": event,
        },
        "statusLine": {"type": "command", "command": f"{hook} cost"},
    }
    (ctl(run) / "settings.json").write_text(json.dumps(settings, indent=1))
    cmd = [common.CLAUDE, "--session-id", session, "--model", common.MODEL]
    cmd += ["--effort", common.EFFORT, "--permission-mode", common.PERMISSION_MODE]
    cmd += ["--strict-mcp-config", "--no-chrome", "--settings", ctl(run) / "settings.json"]
    cmd += ["--disallowedTools", "WebSearch,WebFetch"]
    plugin = common.ARMS[arm]["plugin"]
    if plugin:
        cmd += ["--plugin-dir", common.PLUGINS / plugin]
    for name in ("exit", "in.fifo", "screen.txt", "cost.json"):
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


def wait_idle(run, arm, session, since, driver, started):
    """Return when the turn is over: a Stop event, no agent running, a still screen."""
    still, prev, quiet_since = 0, "", time.time()
    paused = None  # since when the session waits for the usage limit
    while True:
        time.sleep(2)
        cur = screen(run)
        at_limit = "set to continue automatically" in cur and "esc to interrupt" not in cur
        if at_limit:
            paused = paused or time.time()
        elif paused:
            common.log(run, "limits.jsonl", who="session", seconds=time.time() - paused)
            paused = None
        if (ctl(run) / "exit").exists() or driver.poll() is not None:
            return "exited"
        # The time spent waiting for the limit does not count, but one wait cannot last forever.
        clock = time.time() - started - common.limit_seconds(run, started)
        if (time.time() - paused if paused else clock) > MAX_SECONDS:
            return "time limit"
        if spent(run) > MAX_USD:
            return "cost limit"
        if arm.startswith("Q") and handed_over(session):
            return "handed over"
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
        busy = busy or "set to continue automatically" in cur  # waits for the usage limit
        if stops and still >= 4 and not busy:
            return "idle"
        if time.time() - quiet_since > 420:
            print(f"STUCK {run}: still for 7 minutes, agents={agents}, stops={len(stops)}")
            sys.stdout.flush()
            quiet_since = time.time()


def tree(run, base=None):
    """The files of the run as a git tree id, committed or not.

    The work can be in a linked worktree that is not merged. So when the main checkout has no change
    under src/ or src-ui/ since `base`, the linked worktree that has one counts.
    """

    def of(place):
        env = os.environ | {"GIT_INDEX_FILE": str(ctl(run) / "tree.index")}
        git = ["git", "-C", place]
        sh(*git, "read-tree", "HEAD", env=env)
        sh(*git, "add", "-A", env=env)
        return sh(*git, "write-tree", env=env, capture_output=True).stdout.strip()

    def touched(tree_id):
        cmd = ["git", "-C", project(run), "diff", "--name-only", base, tree_id, "--", "src", "src-ui"]
        return sh(*cmd, capture_output=True).stdout.strip()

    main = of(project(run))
    if base is None or touched(main):
        return main
    listed = sh("git", "-C", project(run), "worktree", "list", "--porcelain", capture_output=True).stdout
    places = [line[9:] for line in listed.splitlines() if line.startswith("worktree ")][1:]
    work = [t for t in (of(p) for p in places if os.path.isdir(p)) if touched(t)]
    if len(set(work)) > 1:
        print(f"LOOK: {run} has changes in {len(work)} worktrees, the last one counts", flush=True)
    return work[-1] if work else main


def spent(run):
    """USD of the session so far, as Claude Code itself counts it, subagents included."""
    path = ctl(run) / "cost.json"
    return json.loads(path.read_text())["total_cost_usd"] if path.exists() else 0


def handed_over(session):
    path = common.transcript(session)
    return path and any(
        b.get("type") == "tool_use"
        and b["name"] == "Skill"
        and str(b["input"].get("skill", "")).split(":")[-1] in common.HANDOVER
        for e in common.load_jsonl(path)
        if e.get("type") == "assistant"
        for b in e["message"]["content"]
    )


def start_redis(run):
    port = str(common.redis_port(run))
    cmd = ["redis-server", "--port", port, "--bind", "127.0.0.1", "--save", "", "--appendonly", "no"]
    server = subprocess.Popen(cmd, stdout=subprocess.DEVNULL, cwd=LAB / "empty")
    time.sleep(1)
    if server.poll() is not None:
        raise SystemExit(f"no Redis on port {port}")
    return server


def dry(run, arm, task):
    driver = launch(run, arm, str(uuid.uuid4()))
    try:
        wait_ready(run)
        keys(run, opening_of(arm, task))
        time.sleep(3)
        print(screen(run))
        print("cost file:", (ctl(run) / "cost.json").read_text())
    finally:
        os.killpg(driver.pid, signal.SIGTERM)


def opening_of(arm, task):
    arm = common.ARMS[arm]
    start = arm.get("next", arm["start"]) if common.earlier(task) else arm["start"]
    return " ".join((start + common.task_file(task).read_text()).split())


def keep(run, session, tree_id):
    """Commit what the session left, so that the next task of the chain starts from it.

    When the work is in a linked worktree that is not merged, the main checkout gets its files.
    """
    git = ["git", "-C", project(run)]
    env = os.environ | {"GIT_CONFIG_GLOBAL": str(LAB / "gitconfig")}
    sh(*git, "add", "-A", env=env)
    if sh(*git, "write-tree", capture_output=True).stdout.strip() != tree_id:
        print(f"LOOK: {run} takes its files from a linked worktree", flush=True)
        sh(*git, "read-tree", "-u", "--reset", tree_id, env=env)
    left = sh(*git, "diff", "--cached", "--name-only", capture_output=True).stdout.split()
    if left:
        sh(*git, "commit", "-qnm", "Work of the last session", env=env)
    common.log(run, "kept.jsonl", session=session, tree=tree_id, left=left)


def go(run, arm, opening, task):
    log = common.read_log(run, "sessions.jsonl")
    before = [s["task"] for s in log if "task" in s]
    good = {s["session"] for s in log if s.get("end") == "over"}
    if before != common.earlier(task) or any(s["session"] not in good for s in log if "task" in s):
        raise SystemExit(f"{run} has had {before}, so it cannot do {task} now")
    session = str(uuid.uuid4())
    for name in ("dialogue.jsonl", "events.jsonl"):  # a new session starts a new conversation
        old = ctl(run) / name
        if old.exists():
            old.rename(ctl(run) / f"{int(time.time())}-{name}")
    info = {"run": run, "arm": arm, "task": task, "session": session, "base": tree(run)}
    info |= {"model": common.MODEL, "effort": common.EFFORT, "claude": common.CLAUDE_VERSION}
    common.log(run, "sessions.jsonl", **info)
    redis = start_redis(run)
    driver = launch(run, arm, session)
    end, started = "broken", time.time()
    try:
        wait_ready(run)
        text = opening
        for turn in range(1, MAX_TURNS + 1):
            sent = time.time()
            say(run, session, text)
            state = wait_idle(run, arm, session, sent, driver, started)
            events = common.read_log(run, "events.jsonl")
            stops = [e["t"] for e in events if e["hook_event_name"] == "Stop" and e["t"] > sent]
            stopped = max(stops, default=time.time())
            common.log(
                run, "turns.jsonl", kind="idle", session=session, state=state, stopped=stopped
            )
            common.sync_dialogue(run, session)
            # The tree after every turn, so that the first "done" can be scored too.
            common.log(run, "trees.jsonl", turn=turn, session=session, tree=tree(run, info["base"]), usd=spent(run))
            print(f"{run} turn {turn}: {time.time() - sent:.0f}s ${spent(run):.2f} {state}", flush=True)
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
        redis.terminate()
        common.log(run, "sessions.jsonl", session=session, end=end, seconds=time.time() - started, usd=spent(run))
        print(f"END {run} {task}: {end} after {time.time() - started:.0f}s", flush=True)
    if end == "over" and task in common.CHAIN:
        keep(run, session, common.read_log(run, "trees.jsonl")[-1]["tree"])
    if end not in ("over", "handed over"):
        raise SystemExit(1)


def chain(run, arm):
    if not project(run).exists():
        new(run, arm, common.CHAIN[0])
    done = [s["task"] for s in common.read_log(run, "sessions.jsonl") if "task" in s]
    for task in common.CHAIN[len(done) :]:
        go(run, arm, opening_of(arm, task), task)


def main():
    cmd, *args = sys.argv[1:]
    if cmd in ("lab", "new", "base", "dry", "api_rule", "chain"):
        {"lab": lab, "new": new, "base": base, "dry": dry, "api_rule": api_rule, "chain": chain}[cmd](*args)
    elif cmd == "go":
        run, arm, task, *rest = args
        go(run, arm, rest[1] if rest else opening_of(arm, task), task)


if __name__ == "__main__":
    main()
