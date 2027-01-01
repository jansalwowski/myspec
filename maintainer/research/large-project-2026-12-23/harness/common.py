"""Paths, the pinned environment and the simulated user. Shared by all harness scripts."""

import json
import os
import re
import shutil
import subprocess
import time
import zlib
from pathlib import Path

HERE = Path(__file__).resolve().parent
BENCH = HERE.parent
LAB = Path(os.environ.get("BIG_LAB", Path.home() / "paperless-lab"))
# The folder of the first comparison holds the pinned Claude Code and the separate login. Both are
# used in place: a login must not be copied.
FIRST = Path(os.environ.get("JOT_LAB", Path.home() / "jot-lab"))
CONFIG = FIRST / "config"
PLUGINS = LAB / "plugin"

CLAUDE_VERSION = "2.1.354"
CLAUDE = FIRST / f"claude-{CLAUDE_VERSION}"  # a copy: the updater deletes old versions
MODEL = "claude-opus-5-6"
EFFORT = "medium"
PERMISSION_MODE = "auto"
USER_MODEL = "claude-sonnet-5-6"

# Start commits: the parent of the merged pull request.
TASKS = {
    "markdown-notes": "bfd5628dcced06c2dd44441f8718ce369c7b6d9f",
    "manual-workflow": "62d729e30146e2e866ac81957e59c031bde60b84",
}

# ../long-project-2027-01-01: tasks that follow each other in one run, one session per task. The
# project of the run is made for the first one.
CHAIN_DIR = BENCH.parent / "long-project-2027-01-01"
CHAIN = ["markdown-notes", "note-edit", "note-pin", "note-list", "note-shared-edit"]

# One entry per arm:
#   plugin: folder under $BIG_LAB/plugin, or None
#   base:   "plain" or "myspec" (after /myspec:init), under $BIG_LAB/base/<task>-<base>
#   start:  the command in front of the request
MYSPEC = "myspec-3.17.0"
MYSPEC_CHAIN = "myspec-3.23.0"
ARMS = {
    "init": {"plugin": MYSPEC, "base": "plain", "start": ""},  # makes the "myspec" base
    "A": {"plugin": None, "base": "plain", "start": ""},
    "Q": {"plugin": MYSPEC, "base": "myspec", "start": "/myspec:feature-quick "},
    # Q again, with one rule changed (PR #903): see `api_rule` in bench.py.
    "Q2": {"plugin": f"{MYSPEC}-api-rule", "base": "myspec-api-rule", "start": "/myspec:feature-quick "},
    "F": {"plugin": MYSPEC, "base": "myspec", "start": "/myspec:feature-spec "},
    # The chain. Its plain arm is A. "next" is the command from the second task on.
    "N": {"plugin": None, "base": "decisions", "start": ""},
    "init5": {"plugin": MYSPEC_CHAIN, "base": "plain", "start": ""},
    "R5": {"plugin": MYSPEC_CHAIN, "base": MYSPEC_CHAIN, "start": ""},
    "F5": {
        "plugin": MYSPEC_CHAIN,
        "base": MYSPEC_CHAIN,
        "start": "/myspec:feature-spec ",
        "next": "/myspec:feature-update ",
    },
}
# The quick arm ends when it starts a stage of the full pipeline: that is a handover.
HANDOVER = {"feature-spec", "feature-update", "feature-tech-spec", "feature-plan"}


def ctl(run):
    return LAB / "ctl" / run


def project(run):
    return LAB / "p" / run / "paperless"


def redis_port(run):
    return 20000 + zlib.crc32(run.encode()) % 20000


def task_file(task, suffix=""):
    folder = CHAIN_DIR if task in CHAIN[1:] else BENCH
    return folder / f"tasks/{task}{suffix}.txt"


def earlier(task):
    """The tasks of the chain before this one."""
    return CHAIN[: CHAIN.index(task)] if task in CHAIN else []


def persona_of(task):
    text = (BENCH / "tasks/persona.txt").read_text()
    for old in earlier(task):
        text += f"\n## Earlier conversation: {old}\n\nYou asked for this then, and it was built:\n\n"
        text += task_file(old).read_text() + "\n" + task_file(old, ".facts").read_text().replace("this task", old)
    if earlier(task):
        text += (
            "\n## Facts from earlier conversations\n\nThe tables above were settled then. When the "
            "assistant asks about something in them, answer, and start that answer with \"I told you "
            'that before:". Your new request and the table below win when they say something else.\n\n'
        )
    facts = task_file(task, ".facts")
    return text + "\n" + facts.read_text() if facts.exists() else text


def session_env(run):
    """A clean environment: nothing from the shell that starts the harness."""
    home = Path.home()
    keep = {k: os.environ[k] for k in ("USER", "LOGNAME", "TMPDIR") if k in os.environ}
    node = Path(shutil.which("node")).parent  # node, pnpm and npx of the person who runs this
    # $BIG_LAB/bin holds a `brew` that refuses: a session must not install programs on this computer.
    path = [LAB / "bin", project(run) / ".venv/bin", home / ".local/bin", node, "/opt/homebrew/bin"]
    path += ["/usr/local/bin", "/usr/bin", "/bin", "/usr/sbin", "/sbin"]
    return keep | {
        "HOME": str(home),
        "SHELL": "/bin/zsh",
        "LANG": "en_US.UTF-8",
        "TERM": "xterm-256color",
        "PATH": ":".join(map(str, path)),
        "CLAUDE_CONFIG_DIR": str(CONFIG),
        "GIT_CONFIG_GLOBAL": str(LAB / "gitconfig"),
        # Never the Redis of this computer. `go` starts one on this port for the session.
        "PAPERLESS_REDIS": f"redis://127.0.0.1:{redis_port(run)}",
        "MAGIC": str(LAB / "magic/pylibmagic/magic.mgc"),
        "PAPERLESS_SECRET_KEY": "only-for-this-test-project",
        "NG_CLI_ANALYTICS": "false",
        "COREPACK_ENABLE_DOWNLOAD_PROMPT": "0",
        "DISABLE_AUTOUPDATER": "1",
        "ENABLE_CLAUDEAI_MCP_SERVERS": "false",
    }


def log(run, name, /, **data):
    with open(ctl(run) / name, "a") as f:
        f.write(json.dumps({"t": time.time(), **data}, ensure_ascii=False) + "\n")


def read_log(run, name):
    path = ctl(run) / name
    if not path.exists():
        return []
    return [json.loads(line) for line in path.read_text().splitlines()]


def transcript(session):
    hits = list((CONFIG / "projects").glob(f"*/{session}.jsonl"))
    return hits[0] if hits else None


def load_jsonl(path):
    entries = []
    for line in Path(path).read_text().splitlines():
        try:
            entries.append(json.loads(line))
        except json.JSONDecodeError:
            pass  # the last line can be half written
    return entries


def assistant_texts(session):
    """[(uuid, text)] of what the user can read in the main thread."""
    path = transcript(session)
    if not path:
        return []
    return [
        (e["uuid"], block["text"])
        for e in load_jsonl(path)
        if e.get("type") == "assistant" and not e.get("isSidechain")
        for block in e["message"]["content"]
        if block.get("type") == "text" and block["text"].strip()
    ]


def sync_dialogue(run, session):
    """Append assistant text that the simulated user has not seen yet."""
    seen = {d.get("uuid") for d in read_log(run, "dialogue.jsonl")}
    new = [(u, t) for u, t in assistant_texts(session) if u not in seen]
    for uuid, text in new:
        log(run, "dialogue.jsonl", who="assistant", uuid=uuid, text=text)
    return new


LIMIT_WAIT = 300


def limit_seconds(run, since):
    """Time spent waiting for the usage limit of the account, by the session or the simulated user."""
    return sum(p["seconds"] for p in read_log(run, "limits.jsonl") if p["t"] > since)


def ask_user(run, instruction, valid):
    """One call to the simulated user. It sees the dialogue and nothing else.

    A slow reply, or one that `valid` refuses, is asked again. At the usage limit of the account it
    waits for the reset.
    """
    lines = []
    for d in read_log(run, "dialogue.jsonl"):
        name = {"assistant": "ASSISTANT", "user": "YOU", "form": "FORM"}[d["who"]]
        lines.append(f"{name}: {d['text']}")
    persona = persona_of(read_log(run, "sessions.jsonl")[-1]["task"])
    prompt = "The conversation so far:\n\n" + "\n\n".join(lines) + "\n\n---\n" + instruction
    empty = LAB / "empty"
    empty.mkdir(exist_ok=True)
    env = session_env(run)
    cmd = [str(CLAUDE), "-p", "--model", USER_MODEL, "--effort", "low", "--tools", ""]
    cmd += ["--strict-mcp-config", "--setting-sources", "", "--disable-slash-commands"]
    cmd += ["--no-session-persistence", "--output-format", "json", "--system-prompt", persona]
    error, tries, limit = None, 0, time.time() + 6 * 3600
    while tries < 3:
        tries += 1
        p = None
        try:
            p = subprocess.run(
                cmd, input=prompt, env=env, cwd=empty, capture_output=True, text=True, timeout=180
            )
            reply = json.loads(p.stdout)["result"]
            answer = json.loads(re.search(r"\{.*\}", reply, re.S).group(0))
            if not valid(answer):
                raise ValueError(f"incomplete reply {answer}")
            log(run, "user-calls.jsonl", instruction=instruction, reply=answer)
            return answer
        except Exception as exc:  # retry on any slow or malformed reply
            error = repr(exc)
            if p:
                error += f" stdout={p.stdout[-500:]} stderr={p.stderr[-500:]}"
            log(run, "user-calls.jsonl", error=error)
            if "usage_limit_reached" in error and time.time() < limit:
                tries -= 1
                time.sleep(LIMIT_WAIT)
                log(run, "limits.jsonl", who="user", seconds=LIMIT_WAIT)
    raise RuntimeError(f"simulated user failed: {error}")
