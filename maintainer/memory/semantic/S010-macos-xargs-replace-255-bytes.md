---
id: S010
type: semantic
hook: "macOS xargs -I, command line cannot be assembled too long, parallel test suites did not run"
topic: shell
feature: ""
created: 2026-12-27
verified: 2026-12-27
source_session: "2026-12-27-sdd-follow-ups-and-v3-18-0-release"
related: ["P010"]
---

# macOS xargs -I refuses a replaced argument over 255 bytes

BSD `xargs -I{}` lets an argument that contains `{}` grow to 255 bytes only, unless `-S` sets a larger size. A longer `sh -c '…{}…'` string stops with `command line cannot be assembled, too long`, exit 1, and runs nothing. GNU xargs on Linux does not have this limit.

**Source**: A parallel run of the eval suites printed only this line, and the next commands went on (2026-12-27). `man xargs`, options `-I` and `-S`.
**Implication**: Put the job in a script and call `xargs -P 4 -n 1 bash <script>`. Count the `PASS` lines before you say that the suites passed.
