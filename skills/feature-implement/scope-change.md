# Scope Change Mid-Run

Read from SKILL.md, Rulings, Not Stalls. A scope change goes through `/myspec:feature-update`, which updates the spec, the tech-spec and the plan together with one approval.

1. **Let the running implementers report.** Dispatch nothing new.
2. **Ask, unless the user asked for the change.** For a plan ↔ spec contradiction or work no plan task covers, say what the work needs that the plan does not cover, then ask with `AskUserQuestion`, no option recommended:

   | Option | Does |
   |--------|------|
   | Change the scope | Steps 3 to 5 |
   | Keep the scope | The user says which document wins, or what stays out. Log it as a `Ruling:` and go on |
   | Stop here | SKILL.md Step 5 (c), **stop** |

3. **Close the running phase when the change leaves it alone.** When the change touches no task of the running phase, finish that phase through 4e.
4. **Remove the orchestration marker**: `"<plugin lib>/session-event.sh" implement stop`, run alone.
5. **Invoke `/myspec:feature-update`** with the feature and the change, and say that this run called it. Do not edit spec.md, tech-spec.md or a task's text, and do not add a task here. It keeps the finished tasks and the Execution Log, adds rework tasks, and starts this skill again, also when the user cancels the change. That start is a restart: [resume.md](resume.md) applies.
