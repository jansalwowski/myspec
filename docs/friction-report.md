# Friction report

When a session is archived, `/myspec:session-complete` scans the session's Claude Code transcripts and reports friction that repeated: the same hook blocking again and again, hooks that could not run, subagents that got stuck or needed context, subagents sent back for several fix rounds. It also reports what cost much time or many tokens without an error: slow checks that ran again and again, subagents whose context grew very large, and turns that only waited. Each row names an owner, so you can tell whether to fix something in your project, refresh your myspec install, or open an issue against myspec.

The scan is a deterministic script (`lib/friction-scan/scan.mjs`). It makes no model calls, adds nothing to prompts, and writes no files. Nothing leaves your machine. The same script, run with `--emit` by a `SessionEnd` hook, records local per-skill field metrics: see [field-metrics.md](field-metrics.md).

## Reading the report

```
friction-scan: session 9f3c2a71, 2h05m active, 11 subagents

| # | Pattern | Owner | Count | Ref | Detail |
|---|---|---|---|---|---|
| 1 | hook block: memory-conformance | myspec | 4 | hooks/verify-before-stop.sh | Memory conformance check failed for changes under ai/memory. … |
| 2 | hook not found: mark-code-changed.sh | setup | 22 | hooks/mark-code-changed.sh | registered in settings but the script is missing: run /myspec:update |
| 3 | subagent-needs-context | project | 1 | - | Implement Task 4 |

Slowest subagents: Implement Task 3 (24m); Phase 2 review (11m); Implement Task 4 (9m)

1 row(s) look framework-side (owner myspec).
1 row(s) point at this project's myspec install (owner setup): run /myspec:doctor or /myspec:update.

Prompts to paste into a fresh session, split by what a fix would change. Print with --prompt-key=<key>[,<key>...] --until=2026-09-27T12:05:00.000Z:
- 3f9a2c1e recommended: hook verify-before-stop.sh, owner myspec (row 1)
- 77b0e4d2 recommended: the myspec install of this project, owner setup (row 2)
```

A session with nothing above threshold prints nothing. That is the normal case.

## Prompts for a fresh session

A row is only useful when someone acts on it. The skill offers prompts that you paste into a new session. Rows that one fix is likely to cover share one prompt, and every row with evidence is in exactly one:

| Rows | Prompt | Offered as |
|---|---|---|
| From one hook, with one owner | One per hook and owner. `verify-before-stop.sh` can block for myspec, for the install and for your tests, so it can have several | recommended |
| Owner `setup` | One: `/myspec:update` or one install usually fixes them all | recommended |
| From hooks the transcript does not name | One for blocks, one for hooks that failed to run | recommended |
| `state-file-write` | One | recommended |
| Owner `harness` | One | optional |
| Repeated tool errors | One | optional |
| Slow checks | One for all of them | recommended |
| Large subagent contexts | One | recommended |
| Turns that only wait | One | recommended |

An optional prompt first asks whether anything can prevent the rows, and stops when nothing can: a correct refusal needs no fix. Look at it when a count is high. The rows of one prompt can still have different causes, so each keeps its own evidence, and the task says to group them by cause first.

A prompt holds:

- **Evidence**, per row (from the 9th row on, one line each): the session ids, the transcript paths, the turns (`main:<id>` or `subagent:<agent id>:<id>`, an id to grep for in that transcript; a Stop hook has none), for a hook row the tool use id of each turn and the attachment record (`hook_blocking_error` or `hook_non_blocking_error`) that holds the hook's message, which is not in the turn or its tool result, the call that failed, the first 5 lines of its error or hook message (for a hook or `harness` row that groups different messages, also the first lines of up to 3 others), the count and the owner the scan assigned. Home paths are shortened to `~`.
- **Evidence of a cost row**: the measured total, then the largest items first: the runs of a slow check with their times, the subagents with their 3 largest tool results, or the waiting turns with their cost.
- **Related rows**: rows of another prompt from the same hook or on the same file. You may run several prompts in parallel sessions, so each session knows what another one may be working on. When two prompts are about the same file, the report says to run them one after another.
- **Claim step, first in every task**: search the open pull requests and issues for the hook, file or command, and, where a project keeps issues as files, the issue files added in open pull requests, not only on the default branch. If another session already covers it, stop and report.
- **Task, for `myspec` rows**: confirm the cause, then draft an issue for the myspec repository without details of your project, and show the draft before filing it.
- **Task, for a cost row**: find what makes it slow or large, and propose the fix in the place that caused it: the test, the command, the dispatch prompt, the plan or an instruction.
- **Task, for every other owner**: run `/myspec:root-cause-debugging`, confirm or correct the owner, propose a fix, and record it wherever your project tracks issues. A `setup` row also names `/myspec:update` as the likely fix.

The prompt names no issue directory, because projects track issues in different places. A row with no evidence, such as a subagent verdict, is still printed but is in no prompt, and `--prompt` on it exits 1.

The skill reruns the scan once for all prompts picked, and the session keeps writing its transcript meanwhile. `--until=<time>` ignores entries written after the first scan, so the rerun matches the table. Only entries that Claude Code writes late, with an earlier time, can still raise a count, mostly while a subagent is running. The keys are built from what a prompt covers, so they stay the same across runs even without it.

Secrets are masked as `<redacted>` in the call and the error: credentials in URLs, `Bearer` and `token` values, `*_TOKEN=`, `password=` and similar assignments, `--password <value>`, and well-known token prefixes such as `ghp_` and `AKIA`. The masking is pattern-based, so read a prompt before you paste it into a public issue.

"Active" time counts only gaps of up to five minutes between transcript entries, so a session resumed the next day does not read as 20 hours of work.

## Owners

| Owner | Means | What to do |
|---|---|---|
| `myspec` | A myspec hook or gate kept stopping the agent on the same thing | Likely a framework issue. Open an issue against myspec with the row and the myspec version. |
| `setup` | Your project's myspec install drifted (a registered myspec hook is missing, or the setup conformance check failed), or a command a myspec hook calls, such as `jq`, is missing on this machine | For a missing hook, run `/myspec:update`, then `/myspec:doctor`. For a missing command, install it. |
| `harness` | Claude Code itself refused, e.g. its worktree guard, a Write or Edit of a file it does not count as read (`write-before-read`), an auto mode denial (`auto-mode-denial`), or a call it put off because a message arrived (`interrupted-by-message`) | Neither myspec nor your project. `write-before-read` often follows a context compaction, which makes Claude Code forget what it read. `harness-worktree-cwd` means a subagent could run no shell command at all: let the main session do that work or start the subagent. Report others to Claude Code if they keep happening. |
| `project` | Your checks failed, your own hook is missing, or a subagent needed context the spec or plan did not give | Fix it in your project: the test, the hook config, the spec |
| `unknown` | The transcript alone cannot say whose it is | Read the Detail. `unknown` is an answer, not a gap to fill: the skill does not guess. |

## Rules

Owners come from fixed rules, not from a model reading the transcript. A confident wrong owner would send you to the wrong repo.

| Pattern | Reported when | Owner |
|---|---|---|
| Block from a myspec hook with a known message | The same message blocks 3 or more times | Per the signature table below |
| Block from a myspec hook with an unknown message | 3 or more times | `unknown` |
| Block from another hook | 3 or more times | `project` (or `unknown` if the hook's command is not recorded) |
| PostToolUse block of an edited file, from a hook with no known message | 3 or more blocks in runs (see below), one row per hook and file | `project` (`unknown` for a myspec hook, or if the hook's command is not recorded) |
| Registered hook missing (exit 127, and stderr names the script itself) | Once | `setup` for a myspec hook, else `project` |
| myspec hook exits 127 because a command it calls is missing (`<script>: line 12: jq: command not found`) | Once | `setup` |
| myspec hook crashed (other non-zero exit) | Once | `myspec` |
| Claude Code refusal | 3 or more times | `harness` |
| The same tool error, whichever tool it came from | 3 or more times | `unknown` |
| Subagent final `**Status:** BLOCKED` / `PROBES_BLOCKED` | Once | `unknown` |
| Subagent final `**Status:** NEEDS_CONTEXT` / `PROBES_FAILED` | Once | `project` |
| Subagent continued by the controller 3 or more times | Once | `unknown` |
| Slow check | 3 or more runs of 3 minutes or more, 20 minutes or more in all, over the main session and its subagents | `project` |
| Subagent context grew | By 250,000 tokens or more above its first turn; one row for all such subagents, and the Detail describes the largest | `unknown` |
| Turns that only wait | 20 or more turns that cost 250,000 units or more in all | `unknown` |

A single block is never reported. The isolation prompt on the first edit of every session is the hook doing its job.

Counts are distinct assistant turns, not tool results. Three edits sent in parallel and denied together by the isolation hook count once.

A hook that checks a file after an edit (PostToolUse) gets one row per hook and file, whatever its messages, and the copies of a file in worktrees under `.claude/worktrees/` count as one file: three blocks of one file for three different rules are one row, not three rows of one. Such a block counts only when it is part of a run: the agent's edit of the same file just before or just after it was blocked by the same hook too. A block that the next edit clears is the hook doing its job and is not counted. The row's prompt shows the first message and up to 3 different ones.

A tool result counts as a hook block only when it opens with the hook's reason. A failing test run or a `grep` that prints a hook message further down stays a tool error. Subagent verdicts count only on a line of their own, so a report mentioning an earlier `PROBES_FAILED` is not a failure. An uncaught Node error is known by its message, not by the frame Node prints above it, so unrelated crashes stay apart.

When the transcript names no script for a hook block, the scan looks for the block's message in the scripts registered in the project's `.claude/settings.json` and `settings.local.json` and in your user settings. When exactly one script file holds at least 80% of the fixed text of the message's first line, the row gets its name. A phrase that many hooks share is not enough, and a hook written directly in the settings stays unnamed. Hooks of other plugins are not searched.

### Cost rows

**Cost units** compare tokens by price: an uncached input token is 1, a token read from cache 0.1, a token written to cache 1.25 (2 for the one-hour cache), and an output token 5.

- **Slow check.** A check is a test, lint, type check or build command of a common stack, or a script file with `test`, `suite`, `lint`, `verify` or `check` in its name. Runs count under the tool, not under their arguments: `npm run test:unit` and `npm test -- a` are both `npm test`. A command that runs several checks counts under the first one. Installing or updating a tool is not a check. A command that runs a check and also sleeps counts as a check. The report lists the 4 checks that took most time and says how many more there were.
- **Run time.** The time from a call to its result is not its run time, because the calls of one message wait for the message to finish and often for each other. So a run starts at the latest of three times: its own entry, the last call of its message, and the result before it in that message. Calls that really ran side by side come out too short, never too long. A run in the background ends when Claude Code queues its notification. Without one it has no run time and is not counted. Time spent on a permission prompt counts as run time.
- **Subagent context.** The growth counts, not the size, because a forked subagent starts with the context of its parent. The size of a tool result is its text in characters. Images count as 0.
- **Waiting turn.** Every call of the turn is a `sleep` of 5 seconds or more, a loop around `sleep`, a `gh` watch, `tail -f`, or a read of a background task. Each such turn sends the whole context again.

The thresholds were set on 195 real sessions of at least 5 active minutes: 22 had a slow check, 25 a large subagent, 22 waiting turns, and 35 at least one of the three. A row for the same large output again and again was tried and dropped: no session had the same command return 10,000 characters or more 3 times.

Known myspec hook messages:

| Signature | Hook | Owner |
|---|---|---|
| `isolation-undecided`, `isolation-mismatch` | `require-isolation-decision.sh` | `myspec` |
| `branch-guard`, `command-in-main` | `guard-worktree-context.sh` | `myspec` |
| `reuse-audit` | `require-reuse-audit.sh` | `myspec` |
| `memory-conformance`, `worktree-provisioning` | `verify-before-stop.sh` | `myspec` |
| `setup-conformance` | `verify-before-stop.sh` | `setup` |
| `absolute-paths` | `no-absolute-paths.sh` | `unknown` (usually the model's own write) |
| `frontmatter` | `validate-frontmatter.sh` | `unknown` (usually the model's own write) |
| `public-post` | `guard-public-posts.sh` | `unknown` (usually the model's own post text) |
| `content-checks` | `verify-before-stop.sh` | `unknown` (usually the model's own write) |
| `project-verification` | `verify-before-stop.sh` | `project` |

## Turning it off

Per project, in `.myspec.json`:

```json
{ "feedback": { "frictionReport": false } }
```

Per shell: `MYSPEC_DISABLE_FRICTION_REPORT=1`.

It is on by default because it runs once per archived session, locally, at no token cost.

## Running it by hand

```bash
node "${CLAUDE_PLUGIN_ROOT}/lib/friction-scan/scan.mjs" --session=<session_id>
node "${CLAUDE_PLUGIN_ROOT}/lib/friction-scan/scan.mjs" --transcript=<path/to/session.jsonl> --json
node "${CLAUDE_PLUGIN_ROOT}/lib/friction-scan/scan.mjs" --session=<session_id> --prompt=<n>[,<n>...] | --prompt-key=<key>[,<key>...] [--until=<time>]
```

The session id is in the session log's frontmatter. The opt-out is read from `.myspec.json` at the checkout root, so running from a subdirectory still honors it. With `--json`, a turned-off scan prints `{"disabled":true,"findings":[]}`. `--session` looks in `$CLAUDE_CONFIG_DIR/projects/`, else `~/.claude/projects/`; `--projects-dir` overrides that. `--json` prints every finding with its first timestamp, the transcripts it came from, its `sample` (`call`, `error`), for a hook block its `distinctErrors` count and `otherErrors` (first lines of up to 3 other messages), its turn `refs`, for a hook row recorded as an attachment its `toolUses` (turn to tool use ids) and `records` (attachment types), its `key`, for a hook row its `hook` (empty when not recorded), for a row grouped by file its `file`, for a cost row its `cost` kind and its `facts` (the lines of evidence), and whether it has a `prompt`. `prompts` lists each prompt with its `key`, `title`, `owner`, `optional` and `rows`, and `until` is the time of the last entry read. `--prompt` takes row numbers and prints the prompts that hold them; `--prompt-key` takes the key of a prompt or of a row. Several prompts are each opened by a line `===== prompt <key> =====`. `--prompt` wins over `--json`, and `--emit` wins over both.

| Exit | Meaning |
|---|---|
| 0 | Scanned (prints nothing when nothing crosses a threshold), or turned off |
| 1 | Usage error, including an empty `--session=`; an `--until` that is no time; with `--prompt` or `--prompt-key`: no such row or prompt, or a row with no evidence |
| 2 | No transcript found for the session |
| 3 | Transcript format not recognized |

The report shortens home-directory paths to `~` (only at a path boundary), but Detail can still quote file names and error text from your project. Read it before pasting it into a public issue.

## Limits

- **Claude Code only.** A session with no transcript prints one "skipped" line.
- **The transcript format is internal to Claude Code**, not a documented API. A shape the scanner does not recognize exits 3 instead of giving a wrong answer.
- **Transcripts are pruned** after Claude Code's `cleanupPeriodDays` (30 by default), so a session older than that cannot be scanned.
- **Fix rounds are a heuristic.** They count plain prompts a subagent received after its first one, skipping Claude Code's own injected messages (isMeta entries such as a forked skill's body, and the auto-compaction summary). A controller's SendMessage continuation counts. Resumed and background subagents have not been checked against this.
- **What only a subagent saw** (an ambiguous instruction, a gate it could not meet) is not in the transcript as structure, so it is not reported.

## For maintainers: adding a hook

`lib/tests/friction-scan.test.sh` pins the scanner to the hooks:

- `MYSPEC_HOOKS` in `scan.mjs` lists exactly the scripts in `hooks/`. When a hook is renamed, keep the old name there too (with a test exception, since it has no script) until the upgrade floor passes the release whose `update` unwires it: installs below that release still register it. Past the floor, drop it. `guard-git-branch.sh`, unwired by the 2.0 `update`, was dropped in 3.0, whose floor is 2.12.
- Every `HOOK_SIGNATURES` entry must be a literal substring of its hook's source. When you change a block message, update the signature in the same PR.

A new blocking hook needs a signature row to be attributed. Without one, its repeated blocks are still reported, as `unknown`.
