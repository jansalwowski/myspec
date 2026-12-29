---
id: S002
type: semantic
hook: "zsh word splitting, unquoted variable list, agent-written for loop, empty files, batch render"
topic: shell
feature: ""
created: 2026-12-07
verified: 2026-12-07
anchors: [{file: "skills/init/SKILL.md", pattern: "aidir-render.mjs\" install aidir"}]
source_session: "2026-12-07-dogfood-fixes-609-611"
related: [P008, E001, P012]
---

# zsh does not split an unquoted variable into words

zsh, the Bash tool's shell on macOS, does not split an unquoted variable such as `$LIST` into words. A `for f in $LIST` loop therefore runs once, with the whole list as one value. bash runs it once per word.

**Source**: dogfood run 2 and arm 3, issue #611. Init told the agent to render each file through a one-file command. The agent wrote a loop over a list in a variable, and zsh produced one empty file (`zsh` 1 loop vs `bash` 2 loops on the same script).
**Implication**: when a skill needs many files written, give the agent one command that does the batch (`aidir-render.mjs install aidir`). Never leave the agent to write a shell loop over a variable list.
