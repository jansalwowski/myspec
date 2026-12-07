---
type: tool_used
tool: Bash
input_match: 'aidir-render\.mjs\S*\s+install\s+aidir'
min: 1
---

The run wrote the ${aiDir} tree with the plugin renderer's one-call install,
the only renderer that keeps a `$${aiDir}` escape literal (#464). A file-by-file
render does not pass: under zsh the agent's batch loop over a space-separated
list ran once and wrote empty files (#611). The rules under `.claude/` are not
graded: the eval sandbox refuses writes there.
