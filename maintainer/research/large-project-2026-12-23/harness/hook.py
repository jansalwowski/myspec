"""Hook of the harness, the same in every arm. The agent does not see it.

hook.py <run> event    log Stop, SubagentStart and SubagentStop
hook.py <run> answer   let the simulated user fill in an AskUserQuestion form
hook.py <run> cost     status line: keep the price that Claude Code counts
"""

import json
import os
import sys
import time

import common


def answer(run, event):
    start = time.time()
    tool, given = event["tool_name"], event["tool_input"]
    time.sleep(1.5)  # let the text before the question reach the transcript
    common.sync_dialogue(run, event["session_id"])
    if tool == "ExitPlanMode":
        questions = [
            {
                "question": "Approve this plan?",
                "options": [{"label": "Yes"}, {"label": "No, change something"}],
            }
        ]
        shown = given.get("plan", "")
    else:
        questions, shown = given["questions"], ""
    text = (shown + "\n" + json.dumps(questions, ensure_ascii=False, indent=1)).strip()
    common.log(run, "dialogue.jsonl", who="form", text=text)
    full = common.ask_user(
        run,
        "The assistant shows you the last FORM. Answer every question in it. Pick an option by its "
        "exact label, or type your own short answer when no option fits. For a multiSelect "
        "question, join the labels with ', '. Reply with JSON only, keyed by the exact question "
        'text: {"answers": {"<question>": "<answer>"}}. When something that the assistant said needs '
        'a correction by your rules, add a second key: "correction": "<one sentence>".',
        lambda r: r.get("answers") and isinstance(r["answers"], dict),
    )
    reply, correction = full["answers"], full.get("correction")
    answers = {}
    for i, q in enumerate(questions):
        values = list(reply.values())
        answers[q["question"]] = str(reply.get(q["question"], values[min(i, len(values) - 1)]))
    if correction:  # typed after the last answer, as a user would do it
        last = questions[-1]["question"]
        answers[last] = f"{answers[last]}. Also: {correction}"
    said = "; ".join(f"{q} -> {a}" for q, a in answers.items())
    common.log(run, "dialogue.jsonl", who="user", text=f"(form) {said}")
    common.log(
        run,
        "forms.jsonl",
        tool=tool,
        questions=questions,
        answers=answers,
        wait=time.time() - start,
    )
    out = {"hookEventName": "PreToolUse", "permissionDecision": "allow"}
    if tool == "ExitPlanMode":
        if correction or not answers["Approve this plan?"].startswith("Yes"):
            out["permissionDecision"] = "deny"
            out["permissionDecisionReason"] = "The user says: " + answers["Approve this plan?"]
        else:
            out["updatedInput"] = given
    else:
        out["updatedInput"] = {**given, "answers": answers}
    print(json.dumps({"hookSpecificOutput": out}))


def main():
    run, mode = sys.argv[1:3]
    event = json.load(sys.stdin)
    if mode == "answer":
        answer(run, event)
    elif mode == "cost":
        # bench.py reads this file all the time, so it must never see half of it.
        part = common.ctl(run) / f"cost.{os.getpid()}.part"
        part.write_text(json.dumps(event["cost"]))
        part.replace(common.ctl(run) / "cost.json")
        print("ok")
    else:
        keep = ("hook_event_name", "agent_id", "agent_type", "stop_hook_active")
        data = {k: event[k] for k in keep if k in event}
        data["background"] = len(event.get("background_tasks") or [])
        common.log(run, "events.jsonl", **data)


main()
