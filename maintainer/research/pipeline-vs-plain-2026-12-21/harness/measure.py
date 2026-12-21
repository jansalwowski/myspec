"""Measure the sessions of a run, as JSON lines.

  measure.py <run> [<run> ...]

Each API message counts once, by message id: a transcript repeats a message on several lines,
and a subagent transcript can repeat messages of the main one.
"""

import json
import subprocess
import sys
from collections import Counter, defaultdict

import common


def usage(session):
    main = common.transcript(session)
    files = [main, *sorted((main.parent / session).rglob("*.jsonl"))]
    messages, skills, tools = {}, [], Counter()
    seen_tools = set()
    for path in files:
        for e in common.load_jsonl(path):
            if e.get("type") != "assistant" or e["message"].get("model") == "<synthetic>":
                continue
            m = e["message"]
            u = m.get("usage") or {}
            old = messages.get(m["id"])
            if not old or u.get("output_tokens", 0) >= old["usage"].get("output_tokens", 0):
                messages[m["id"]] = {
                    "usage": u,
                    "model": m["model"],
                    "main": old["main"] if old else path == main,
                }
            for b in m["content"]:
                if b.get("type") == "tool_use" and b["id"] not in seen_tools:
                    seen_tools.add(b["id"])
                    tools[b["name"]] += 1
                    if b["name"] == "Skill":
                        skills.append(b["input"].get("skill"))
    total, models = Counter(), defaultdict(int)
    for m in messages.values():
        u = m["usage"]
        total["output"] += u.get("output_tokens", 0)
        total["output_main"] += u.get("output_tokens", 0) if m["main"] else 0
        total["cache_read"] += u.get("cache_read_input_tokens", 0)
        total["cache_write"] += u.get("cache_creation_input_tokens", 0)
        total["input"] += u.get("input_tokens", 0)
        models[m["model"]] += u.get("output_tokens", 0)
    agents = [f for f in files[1:] if f.name.startswith("agent-")]
    return dict(total) | {
        "calls": len(messages),
        "subagents": len(agents),
        "output_by_model": dict(models),
        "skills": skills,
        "tools": dict(tools),
    }


def active_seconds(run, session):
    """Time from each user message to the end of the turn, without the user's own time."""
    turns = [t for t in common.read_log(run, "turns.jsonl") if t["session"] == session]
    spans = [
        (a["t"], b["t"])
        for a, b in zip(turns, turns[1:], strict=False)
        if a["kind"] == "user" and b["kind"] == "idle"
    ]
    forms = common.read_log(run, "forms.jsonl")
    waited = sum(f["wait"] for f in forms if any(a <= f["t"] <= b for a, b in spans))
    # wait_idle needs about 10 still seconds before it calls a turn finished
    return round(sum(b - a for a, b in spans) - waited - 10 * len(spans))


def lines(run, base):
    """Lines added and removed since the start of the session, committed or not."""
    cwd = common.project(run)
    env = {"GIT_INDEX_FILE": str(common.ctl(run) / "measure.index"), "PATH": "/usr/bin:/bin"}

    def git(*args):
        p = subprocess.run(
            ["git", *args], cwd=cwd, env=env, check=True, capture_output=True, text=True
        )
        return p.stdout

    git("read-tree", "HEAD")
    git("add", "-A")
    out = defaultdict(lambda: [0, 0])
    for row in git("diff", "--cached", "--numstat", "--no-renames", base).splitlines():
        added, removed, path = row.split("\t")
        if added == "-":
            continue
        if path.startswith("jot/"):
            kind = "code"
        elif path.startswith("tests/"):
            kind = "tests"
        elif path.endswith(".md") or path.startswith(".ai/"):
            kind = "docs"
        else:
            kind = "other"
        out[kind][0] += int(added)
        out[kind][1] += int(removed)
    return dict(out)


def main():
    for run in sys.argv[1:]:
        log = common.read_log(run, "sessions.jsonl")
        starts = [s for s in log if "task" in s]
        ends = {s["session"]: s for s in log if "end" in s}
        for i, s in enumerate(starts):
            sid = s["session"]
            turns = common.read_log(run, "turns.jsonl")
            forms = [
                f
                for f in common.read_log(run, "forms.jsonl")
                if s["t"] <= f["t"] <= ends.get(sid, {"t": 9e12})["t"]
            ]
            row = {k: s[k] for k in ("run", "arm", "task")}
            row["end"] = ends.get(sid, {}).get("end")
            row["user_messages"] = sum(t["kind"] == "user" for t in turns if t["session"] == sid)
            row["questions"] = sum(len(f["questions"]) for f in forms)
            row["active_seconds"] = active_seconds(run, sid)
            row |= usage(sid)
            if i == len(starts) - 1:  # the tree on disk belongs to the last session
                row["lines"] = lines(run, s["base"])
            print(json.dumps(row))


main()
