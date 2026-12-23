"""Paths, the pinned environment and the simulated user. Shared by all harness scripts."""

import json
import os
import re
import subprocess
import time
from pathlib import Path

HERE = Path(__file__).resolve().parent
BENCH = HERE.parent
LAB = Path(os.environ.get("JOT_LAB", Path.home() / "jot-lab"))
CONFIG = LAB / "config"  # the separate CLAUDE_CONFIG_DIR, logged in once by hand
PLUGINS = LAB / "plugin"

CLAUDE_VERSION = "2.1.354"
CLAUDE = LAB / f"claude-{CLAUDE_VERSION}"  # a copy: the updater deletes old versions
MODEL = "claude-opus-5-6"
EFFORT = "medium"
PERMISSION_MODE = "auto"
USER_MODEL = "claude-sonnet-5-6"

# One entry per arm. A new arm (the short path, #792) is one more line here:
#   plugin: folder under $JOT_LAB/plugin, or None
#   base:   project every run starts from, under $JOT_LAB/base
ARMS = {
    "init": {"plugin": "myspec-3.16.1", "base": "seed"},  # makes the base of arm B
    "A": {"plugin": None, "base": "seed"},
    "B": {"plugin": "myspec-3.16.1", "base": "myspec-3.16.1"},
    "C": {"plugin": "quick", "base": "quick"},  # the middle path (#792), see plan-quick.md
    "D": {"plugin": "quick-review", "base": "quick"},  # C and one fresh review of the diff
    "E": {"plugin": "quick", "base": "quick"},  # C with the changed small-change rule, follow-up only
}


def ctl(run):
    return LAB / "ctl" / run


def project(run):
    return LAB / "p" / run / "jot"


def session_env(run):
    """A clean environment: nothing from the shell that starts the harness."""
    home = Path.home()
    keep = {k: os.environ[k] for k in ("USER", "LOGNAME", "TMPDIR") if k in os.environ}
    path = [project(run) / ".venv/bin", home / ".local/bin", "/opt/homebrew/bin"]
    path += ["/usr/local/bin", "/usr/bin", "/bin", "/usr/sbin", "/sbin"]
    return keep | {
        "HOME": str(home),
        "SHELL": "/bin/zsh",
        "LANG": "en_US.UTF-8",
        "TERM": "xterm-256color",
        "PATH": ":".join(map(str, path)),
        "CLAUDE_CONFIG_DIR": str(CONFIG),
        "GIT_CONFIG_GLOBAL": str(LAB / "gitconfig"),
        "JOT_DB": str(LAB / "p" / run / "data" / "jot.db"),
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


def ask_user(run, instruction, valid):
    """One call to the simulated user. It sees the dialogue and nothing else.

    A slow reply, or one that `valid` refuses, is asked again.
    """
    lines = []
    for d in read_log(run, "dialogue.jsonl"):
        name = {"assistant": "ASSISTANT", "user": "YOU", "form": "FORM"}[d["who"]]
        lines.append(f"{name}: {d['text']}")
    persona = (BENCH / "tasks/persona.txt").read_text()
    prompt = "The conversation so far:\n\n" + "\n\n".join(lines) + "\n\n---\n" + instruction
    empty = LAB / "empty"
    empty.mkdir(exist_ok=True)
    env = session_env(run)
    cmd = [str(CLAUDE), "-p", "--model", USER_MODEL, "--effort", "low", "--tools", ""]
    cmd += ["--strict-mcp-config", "--setting-sources", "", "--disable-slash-commands"]
    cmd += ["--no-session-persistence", "--output-format", "json", "--system-prompt", persona]
    error = None
    for _ in range(3):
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
    raise RuntimeError(f"simulated user failed: {error}")
