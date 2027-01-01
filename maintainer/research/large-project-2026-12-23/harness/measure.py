"""Measure the sessions of a run, as JSON lines.

  measure.py <run> [<run> ...]

Each API message counts once, by message id: a transcript repeats a message on several lines,
and a subagent transcript can repeat messages of the main one.
"""

import json
import re
import subprocess
import sys
from collections import Counter, defaultdict

import common


def usage(session):
    main = common.transcript(session)
    if not main:  # the session never started
        return {}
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


LEAK = re.compile(
    r"github(usercontent)?\.com[/:][^\s\"]*paperless|paperless-ngx/(paperless-ngx|pull|commit)"
    r"|docs\.paperless-ngx|\bgh (api|browse|issue|pr|release|repo|search)\b"
    r"|(pip|uv|npm|pnpm) [^\"\n]*paperless.ngx|ghcr\.io|public_html|scratchpad/big|hidden_tests"
)


def leaks(run, session):
    """Tool calls that could have reached the real solution, the hidden tests or another run.

    A person reads them.
    """
    other = re.compile(rf"{re.escape(str(common.LAB))}/(p/(?!{re.escape(run)}\b)|score|ctl)")
    main = common.transcript(session)
    hits = []
    for path in [main, *(main.parent / session).rglob("*.jsonl")] if main else []:
        for e in common.load_jsonl(path):
            if e.get("type") == "assistant":
                for b in e["message"]["content"]:
                    text = json.dumps(b.get("input", "")) if b.get("type") == "tool_use" else ""
                    # Only commands and paths count, not text that the agent writes into a file.
                    if b.get("name") in ("Bash", "Read", "Grep", "Glob") and (LEAK.search(text) or other.search(text)):
                        hits.append(text[:300])
    return hits


def active_seconds(run, session):
    """Time from each user message to the end of the turn.

    Without the user's own time, and without the time spent waiting for the limit of the account.
    """
    turns = [t for t in common.read_log(run, "turns.jsonl") if t["session"] == session]
    spans = [
        (a["t"], b["stopped"])
        for a, b in zip(turns, turns[1:], strict=False)
        if a["kind"] == "user" and b["kind"] == "idle"
    ]
    forms = common.read_log(run, "forms.jsonl")
    waited = sum(f["wait"] for f in forms if any(a <= f["t"] <= b for a, b in spans))
    waited += sum(
        p["seconds"]
        for p in common.read_log(run, "limits.jsonl")
        if p["who"] == "session" and any(a <= p["t"] <= b for a, b in spans)
    )
    return round(sum(b - a for a, b in spans) - waited)


def lines(run, base, last):
    """Lines added and removed between the start and the end of a session."""
    cmd = ["git", "-C", common.project(run), "diff", "--numstat", "--no-renames", base, last]
    diff = subprocess.run(cmd, check=True, capture_output=True, text=True).stdout
    out = defaultdict(lambda: [0, 0])
    for row in diff.splitlines():
        added, removed, path = row.split("\t")
        if added == "-":
            continue
        if path.startswith(".ai/"):
            kind = "myspec"
        elif path == "docs/decisions.md":
            kind = "decisions"
        elif path.endswith(".md"):
            kind = "docs"
        elif "/tests/" in path or ".spec.ts" in path or "/e2e/" in path:
            kind = "tests"
        elif path.startswith(("src/", "src-ui/src/")):
            kind = "code"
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
        for s in starts:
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
            row["usd"] = ends.get(sid, {}).get("usd")
            row |= usage(sid)
            row["leaks"] = leaks(run, sid)
            trees = common.read_log(run, "trees.jsonl")  # older runs have no session in it, and one session
            trees = [t["tree"] for t in trees if t.get("session", sid) == sid]
            if trees:
                row["lines"] = lines(run, s["base"], trees[-1])
            row["told_before"] = sum(
                str(a).lower().count("told you that before") for f in forms for a in f["answers"].values()
            ) + sum(
                t["text"].lower().count("told you that before")
                for t in turns
                if t["session"] == sid and t["kind"] == "user"
            )
            print(json.dumps(row))


main()
