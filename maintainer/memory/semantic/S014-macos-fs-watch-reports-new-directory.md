---
id: S014
type: semantic
hook: "fs.watch on macOS, event for the watched directory itself, new temp directory, watcher probe always succeeds"
topic: node
feature: ""
created: 2027-01-01
verified: 2027-01-01
source_session: "2027-01-01-friction-prompts-eval-graders-and-v3-23-0"
anchors: [{file: "lib/tests/brainstorm-server/watch-report.cjs", pattern: "if \\(name !== 'probe.html'\\) return"}]
related: ["P027", "E006"]
---

# On macOS, fs.watch on a new directory also reports the directory itself

When Node's `fs.watch` starts on a directory that was just created, macOS delivers a `change` event whose filename is the directory's own name, also when no file is written in it. Linux sends no event in that case.

**Source**: The review of PR #1020 watched a fresh `mkdtemp` directory and wrote nothing: events in 20 of 20 runs on macOS, none in an Alpine container (2027-01-01).
**Implication**: A probe or test that waits for "any event" always passes on a Mac. Compare the filename with the file you wrote.
