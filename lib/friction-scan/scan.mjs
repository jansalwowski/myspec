#!/usr/bin/env node
// friction-scan: read one finished Claude Code session's transcripts and report
// repeated friction, attributed to myspec, the project, the project's myspec
// setup, or unknown. Read-only. Zero npm dependencies. No model calls.
//
// Usage:
//   node scan.mjs --session=<id>[,<id>...] [--projects-dir=<path>] [--json]
//   node scan.mjs --transcript=<path/to/session.jsonl> [--json]
//   node scan.mjs --session=<id>[,<id>...] | --transcript=<path> --prompt=<row>[,<row>...] | --prompt-key=<key>[,<key>...] [--until=<time>]
//   node scan.mjs --session=<id>[,<id>...] | --transcript=<path> --emit[=<runs.jsonl>] [--json]
//
// Rows that one fix is likely to cover share one prompt (see targetOf).
// --prompt-key=<key> prints the prompt with that key from the footer, to
// paste into a fresh session: the evidence of each of its rows (turns, the
// failing call, the first lines of its error) and the next step for the
// owner. --prompt=<row> prints the prompt that holds that row. Exit 1 when
// there is no such row or prompt, or the row has no evidence. --until=<time>
// ignores later entries, so a rerun while the session still runs sees what
// the first scan saw. --prompt wins over --json; --emit wins over both.
//
// --emit records field metrics instead of printing the report: one JSON line
// per skill run and one per session (several ids: one for the chain, under
// the first id), appended to
// <main checkout>/.claude/state/metrics/runs.jsonl (see metrics.mjs). It
// always exits 0; a skipped or failed run prints one line on stderr.
//
// Defaults:
//   --projects-dir   $CLAUDE_CONFIG_DIR/projects, else ~/.claude/projects
//
// Exit codes: 0 scanned (text mode prints nothing when nothing crosses a
// threshold) or disabled; 1 usage error; 2 no transcript for any id; 3 transcript
// format not recognized.
//
// Disabled by `"feedback": { "frictionReport": false }` in .myspec.json or
// MYSPEC_DISABLE_FRICTION_REPORT=1.
//
// The transcript is an internal Claude Code format, not a documented API.
// Events are read by JSON structure, never by grepping raw text: transcripts
// quote themselves, so a text match counts a report that mentions a hook
// error as the error.

import { readFileSync, existsSync, readdirSync } from 'node:fs'
import { join, resolve, dirname, basename } from 'node:path'
import { homedir } from 'node:os'
import { argv, cwd, env, exit, stdout, stderr } from 'node:process'
import { execFileSync } from 'node:child_process'
import { createHash } from 'node:crypto'
import { getSetting } from '../myspec-config.mjs'
import { turnsOf, callsOf, backgroundEnds, slowChecks, waitingTurns, contextGrowth } from './cost.mjs'
import { registeredHooks, commandFor } from './hook-source.mjs'

// ───────────────────────── rules (data) ─────────────────────────
// A hook block is reported only when the same signature repeats. One
// isolation prompt per session is the hook working, not friction.

export const REPEAT_THRESHOLD = 3

// What costs time or tokens without an error. Tuned on 195 real sessions of
// 5 active minutes or more, so that each row shows up in 11 to 13% of them
// (docs/friction-report.md, "Cost rows"). A lower number makes it noise.
export const SLOW_CHECK = { runMs: 3 * 60 * 1000, runs: 3, totalMs: 20 * 60 * 1000 }
const MAX_SLOW_ROWS = 4
export const LARGE_GROWTH = 250_000
export const WAITING = { turns: 20, cost: 250_000 }

// Block-message fragments emitted by myspec's own hooks. Each fragment must
// stay a literal substring of the hook source; lib/tests/friction-scan.test.sh
// fails when a hook's message changes without this table.
export const HOOK_SIGNATURES = [
  // First: its message quotes the reasons of other checks below.
  { id: 'content-checks', match: 'Content checks failed for files this session wrote', hook: 'verify-before-stop.sh', owner: 'unknown' },
  { id: 'isolation-undecided', match: 'no work-isolation decision recorded', hook: 'require-isolation-decision.sh', owner: 'myspec' },
  { id: 'isolation-mismatch', match: 'this session chose WORKTREE isolation, but the edit targets the main checkout', hook: 'require-isolation-decision.sh', owner: 'myspec' },
  { id: 'command-in-main', match: 'this session chose WORKTREE isolation, but this command is about to run in the main checkout', hook: 'guard-worktree-context.sh', owner: 'myspec' },
  { id: 'command-in-main', match: 'this session chose WORKTREE isolation and the command may run in the main checkout', hook: 'guard-worktree-context.sh', owner: 'myspec' },
  { id: 'branch-guard', match: 'Branch-mutating git commands are not allowed', hook: 'guard-worktree-context.sh', owner: 'myspec' },
  { id: 'branch-guard', match: 'git branch -f rewrites a branch ref', hook: 'guard-worktree-context.sh', owner: 'myspec' },
  { id: 'branch-guard', match: 'git branch delete combined with an unrecognised flag', hook: 'guard-worktree-context.sh', owner: 'myspec' },
  { id: 'branch-guard', match: 'git branch delete names a branch the guard cannot resolve', hook: 'guard-worktree-context.sh', owner: 'myspec' },
  { id: 'branch-guard', match: 'is checked out in a worktree (see', hook: 'guard-worktree-context.sh', owner: 'myspec' },
  { id: 'branch-guard', match: 'this pull or merge only brings the own upstream', hook: 'guard-worktree-context.sh', owner: 'myspec' },
  { id: 'branch-guard', match: 'the guard could not resolve the path', hook: 'guard-worktree-context.sh', owner: 'myspec' },
  { id: 'reuse-audit', match: 'is missing a valid "## Reuse audit" section', hook: 'require-reuse-audit.sh', owner: 'myspec' },
  { id: 'reuse-audit', match: 'has invalid rows in its "## Reuse audit" table', hook: 'require-reuse-audit.sh', owner: 'myspec' },
  { id: 'memory-conformance', match: 'Memory conformance check failed', hook: 'verify-before-stop.sh', owner: 'myspec' },
  { id: 'worktree-provisioning', match: 'Symlinked dependency directory in', hook: 'verify-before-stop.sh', owner: 'myspec' },
  { id: 'setup-conformance', match: 'Setup conformance check failed', hook: 'verify-before-stop.sh', owner: 'setup' },
  // The model's own writes, not a framework defect, until shown otherwise.
  { id: 'absolute-paths', match: 'contains absolute homedir paths', hook: 'no-absolute-paths.sh', owner: 'unknown' },
  { id: 'public-post', match: 'would post identifiers from this project', hook: 'guard-public-posts.sh', owner: 'unknown' },
  { id: 'frontmatter', match: 'Frontmatter issue in ', hook: 'validate-frontmatter.sh', owner: 'unknown' },
  { id: 'project-verification', match: 'Verification did not pass', hook: 'verify-before-stop.sh', owner: 'project' },
]

// Refusals from Claude Code itself, so they are not counted as tool errors
// of unknown origin.
export const HARNESS_SIGNATURES = [
  // Apart from the guard's other refusals: here the agent can run no shell
  // command at all, so whoever dispatched it has to change something.
  { id: 'harness-worktree-cwd', match: "this command's working directory resolved to the shared checkout" },
  { id: 'harness-worktree-guard', match: 'is isolated in the worktree' },
  // A Write or Edit of a file Claude Code does not count as read. After a compaction
  // that includes files the session read or wrote before it (#935). Only a
  // message that opens with it: other tools can quote the sentence.
  { id: 'write-before-read', match: 'File has not been read yet', opens: true },
  { id: 'interrupted-by-message', match: 'This call has not run, because a message for you came first', opens: true },
  { id: 'auto-mode-denial', match: 'Permission for this action was denied by the Claude Code auto mode classifier', opens: true },
]

// The same guard refusing an Edit or Write of a state file myspec keeps in
// the main checkout (session log, run state). A session in an entered
// worktree can never make that write, so whatever asked for it is the
// defect, and one refusal is enough to report (#908).
const STATE_FILE = /\/\.claude\/state\//
function refusedStateWrite(ev) {
  return STATE_FILE.test(ev.target ?? '') && ev.message.includes('Edit the worktree copy of this file')
}

// The hook scripts myspec ships. A retired name is dropped once the upgrade
// floor is past the release that unwired it (guard-git-branch.sh, unwired by
// the 2.0 update, left in 3.0).
export const MYSPEC_HOOKS = [
  'guard-public-posts.sh',
  'guard-worktree-context.sh',
  'housekeep-nudge.sh',
  'mark-code-changed.sh',
  'no-absolute-paths.sh',
  'record-session-metrics.sh',
  'require-isolation-decision.sh',
  'require-reuse-audit.sh',
  'validate-frontmatter.sh',
  'verify-before-stop.sh',
  'warn-missing-tools.sh',
  'watch-slow-checks.sh',
]

// Final-message verdicts from myspec's dispatch prompts. NEEDS_CONTEXT means
// "information not provided" (implementer-prompt.md), which usually traces to
// the project's spec or plan, so it defaults to project.
// Anchored to a line of its own, so a report that mentions an earlier
// verdict ("the executor returned PROBES_FAILED, now fixed") does not count.
const SUBAGENT_STATUS = [
  { id: 'subagent-blocked', re: /^\s*\*\*Status:\*\*\s*BLOCKED\s*$/m, owner: 'unknown' },
  { id: 'subagent-needs-context', re: /^\s*\*\*Status:\*\*\s*NEEDS_CONTEXT\s*$/m, owner: 'project' },
  { id: 'probes-blocked', re: /^\s*PROBES_BLOCKED\s*$/m, owner: 'unknown' },
  { id: 'probes-failed', re: /^\s*PROBES_FAILED\s*$/m, owner: 'project' },
]

const OWNER_ORDER = ['myspec', 'setup', 'harness', 'unknown', 'project']

// Claude Code tools that write a file named in their input.
const EDIT_TOOLS = ['Write', 'Edit', 'MultiEdit', 'NotebookEdit']

// ───────────────────────── transcript reading ─────────────────────────

export function readJsonl(path) {
  const entries = []
  for (const line of readFileSync(path, 'utf8').split('\n')) {
    if (!line.trim()) { continue }
    try { entries.push(JSON.parse(line)) } catch { /* torn trailing line */ }
  }
  return entries
}

function recognized(entries) {
  return entries.some((e) => typeof e?.type === 'string' && (e.type === 'user' || e.type === 'assistant') && e.message)
}

function contentBlocks(entry) {
  const c = entry?.message?.content
  return Array.isArray(c) ? c : []
}

function textOf(value) {
  if (typeof value === 'string') { return value }
  if (Array.isArray(value)) { return value.map((v) => (typeof v === 'string' ? v : v?.text ?? '')).join('\n') }
  return ''
}

// An uncaught Node error prints where it was thrown (`<file>:<line>`, often
// Node's own), the source line, a caret, then the message, and ends with the
// Node version. Only the message tells crashes apart (#948). It counts when
// the output opens with it or ends with that version: a test run may print
// another process's crash. `lines` are trimmed, with no empty ones.
// Returns the line above the message, or -1. A failed JSON.parse has no
// source line and no caret.
function nodeCrashAt(lines) {
  const at = lines.findIndex((l, i) => /^<anonymous_script>:\d+$/.test(l) || (/^\^+$/.test(l) && /:\d+$/.test(lines[i - 2] ?? '')))
  return at > 2 && !/^Node\.js v\d/.test(lines[lines.length - 1]) ? -1 : at
}

function nodeCrashMessage(lines) {
  const at = nodeCrashAt(lines)
  if (at < 0) { return null }
  const [message, ...rest] = lines.slice(at + 1)
  const reason = /rejected with the reason (.+)$/.exec(message ?? '')
  if (reason) { return `UnhandledPromiseRejection: ${reason[1]}` }
  if (!message?.endsWith(':')) { return message ?? null }
  // "Transform failed with 1 error:": the line below names the error.
  if (rest[0]?.includes('ERROR:')) { return rest[0].slice(rest[0].indexOf('ERROR:')) }
  // The message goes on up to the stack: a node:assert diff.
  const end = rest.findIndex((l) => /^(at |Node\.js v\d)/.test(l))
  return [message, ...rest.slice(0, end < 0 ? 1 : Math.min(end, 8))].join(' ')
}

// The trimmed, non-empty lines, without a leading "Exit code N".
function outputLines(text) {
  const lines = text.split('\n').map((l) => l.trim()).filter(Boolean)
  const exit = /^Exit code \d+$/.test(lines[0] ?? '') && lines[1] ? lines.shift() : ''
  return { exit, lines }
}

// Bash failures open with a bare "Exit code N" line; the line after it is
// the one that tells repeats apart.
function firstLine(text, max = 140) {
  const { exit, lines } = outputLines(text)
  const line = `${exit && `${exit}: `}${nodeCrashMessage(lines) ?? lines[0] ?? ''}`
  return line.replace(/<\/?tool_use_error>/g, '').slice(0, max)
}

function lastLine(text) {
  const lines = text.split('\n').map((l) => l.trim()).filter(Boolean)
  return lines[lines.length - 1] ?? ''
}

// Collapse the variable parts of an error so repeats group together. The
// last line is part of the key because many errors share an opening line
// ("Traceback (most recent call last):") and differ only at the end.
function normalizeError(text) {
  // Cut a crash's message after its paths are gone, so their length does not
  // split one crash into several rows.
  const crash = nodeCrashMessage(outputLines(text).lines)
  if (crash) { return stripVariable(crash.slice(0, 2000)).slice(0, 300) }
  return stripVariable(`${firstLine(text)} … ${lastLine(text).slice(0, 140)}`)
}

function stripVariable(text) {
  return text.replace(/\/[^\s'"`:]+/g, '<path>').replace(/\b\d+(\.\d+)?\b/g, '<n>')
}

// Claude Code may write a label in a hook record's command field, not the
// command that ran: `<type> hook`, numbered when an event has several
// (`command hook 2`). A label names no script, so it counts as no command.
const HOOK_LABEL = /^(command|script|http|HTTP|mcp_tool|MCP tool|prompt|agent|callback|function) hook( \d+)?$/

function commandOf(value) {
  const command = String(value ?? '').trim()
  return HOOK_LABEL.test(command) ? '' : command
}

// The script behind a hook's command: rows of one script share a prompt, so
// two hooks must not get one name. `CI=1 node --import ./x.mjs hooks/lint.mjs`
// is lint.mjs, not CI=1, node or x.mjs. A runner with no path in its command
// (`npm run lint-hook`) is named by its first words.
const RUNNER = /^(ba|z|da|k)?sh$|^(node|bunx?|deno|python[\d.]*|ruby|php|perl|env|uvx?|npx|npm|pnpm|yarn|poetry|bundle|sudo|timeout)$/
const VALUE_FLAG = /^(-r|--(import|require|loader|experimental-loader|env-file))$/
function hookScript(command) {
  const words = (commandOf(command).match(/(?:"[^"]*"|'[^']*'|\\.|[^\s"'\\])+/g) ?? [])
    .map((w) => w.replace(/["']/g, ''))
    .filter((w, i, all) => !/^\w+=/.test(w) && !(i && VALUE_FLAG.test(all[i - 1])))
  const first = basename(words[0] ?? '')
  if (!RUNNER.test(first)) { return first }
  const args = words.slice(1).filter((w) => !w.startsWith('-'))
  const script = args.find((w) => /\/|\.[a-z]+$/i.test(w))
  return script ? basename(script) : [first, ...args].slice(0, 3).join(' ')
}

// A linked worktree under .claude/worktrees/ holds copies of the same files.
function withoutWorktree(path) {
  return path.replace(/\/\.claude\/worktrees\/[^/]+(?=\/)/g, '')
}

function signatureFor(message) {
  return HOOK_SIGNATURES.find((s) => message.includes(s.match)) ?? null
}

// A hook-block event as a short name for the metrics records: the signature
// id when the message is known, else the script that blocked, else the hook
// event. Never the message itself, which can quote project content.
const SCRIPT_FILE = /^[\w.-]+\.(sh|bash|zsh|mjs|cjs|js|ts|py|rb|php|pl)$/
export function blockName(ev) {
  const sig = signatureFor(ev.message ?? '')
  if (sig) { return sig.id }
  const script = hookScript(ev.command)
  // `sh -c '<text>'` has no script, and its text can be anything.
  const safe = SCRIPT_FILE.test(script) || (/^[\w.@:+-]+( [\w.@:+-]+){0,2}$/.test(script) && !/(^|[\s/])(ba|z|da|k)?sh\s/.test(ev.command))
  return (safe && script) || String(ev.hookName ?? '?').split(':')[0]
}

// Gives an event that names no script the command of the registered hook that
// printed its message (hook-source.mjs).
export function nameHooks(events, hooks) {
  for (const ev of hooks.length ? events : []) {
    if (ev.kind === 'hook-block' && !hookScript(ev.command) && !signatureFor(ev.message)) {
      const command = commandFor(ev.message, eventOf(ev), hooks, hookScript)
      // An inline command names no script, and its text is not ours to show.
      if (SCRIPT_FILE.test(hookScript(command))) { ev.command = command }
    }
  }
  return events
}

export function configuredHooks(roots) {
  return registeredHooks([...new Set(roots)], env.CLAUDE_CONFIG_DIR || join(homedir(), '.claude'))
}

function rawFirstLine(text) {
  return text.replace(/^\s*<tool_use_error>/, '').split('\n').find((l) => l.trim())?.trim() ?? ''
}

// A tool result is a hook's refusal only when it opens with the reason. A
// failing test run or a grep that prints the same words further down is
// the tool's own output.
function leadingSignature(table, text) {
  const line = rawFirstLine(text)
  return table.find((s) => line.startsWith(s.match) || (/^BLOCKED: /.test(line) && line.includes(s.match)) || (table === HARNESS_SIGNATURES && !s.opens && line.includes(s.match))) ?? null
}

// Exit 127 means the shell could not find a command. It is the registered
// script itself only when stderr names it ("/bin/sh: <script>: No such file
// or directory"); "<script>: line 12: jq: command not found" is a command
// the script calls.
function scriptMissing(hook, stderrText) {
  if (!hook) { return false }
  const esc = hook.replace(/[.*+?^${}()|[\]\\]/g, '\\$&')
  return new RegExp(`${esc}:\\s*(No such file or directory|(command )?not found)`).test(stderrText)
}

function ts(entry) {
  const t = Date.parse(entry?.timestamp ?? '')
  return Number.isNaN(t) ? null : t
}

// ───────────────────────── evidence ─────────────────────────
// What a row needs to be acted on without opening the transcript: the call
// that failed and the first lines of its error. Shown to the user only;
// metrics records never carry it (see blockName).

const SAMPLE_LINES = 5
const MAX_OTHER_ERRORS = 3

// Mask the common shapes of a secret. The prompt is meant to be pasted, and
// a myspec row asks for a draft of a public issue.
const SECRETS = [
  [/(\b[a-z][\w+.-]*:\/\/)[^\s/@:]+:[^\s/@]+@/gi, '$1<redacted>@'],
  [/\b(Bearer|Basic|token)\s+[\w.~+/=-]{6,}/gi, '$1 <redacted>'],
  [/(\b\w*(?:token|secret|passwo?r?d|api[_-]?key|access[_-]?key|private[_-]?key)\w*["']?\s*[=:]\s*)("[^"]*"|'[^']*'|[^\s'"]+)/gi, '$1<redacted>'],
  [/(--?(?:password|passwd|token|secret|api-key)\s+)\S+/gi, '$1<redacted>'],
  [/\b(?:gh[pousr]_|github_pat_|glpat-|xox[abpr]-|sk-|AKIA)[\w-]{10,}/g, '<redacted>'],
]

function redact(text) {
  return SECRETS.reduce((out, [re, to]) => out.replace(re, to), String(text))
}

// Masked before it is cut: a credential that lost its end matches no pattern.
function detailOf(message) {
  return firstLine(redact(message))
}

function describeCall(name, input) {
  if (typeof input?.command === 'string') { return redact(shortHome(input.command)).slice(0, 300) }
  const target = ['file_path', 'notebook_path', 'path', 'pattern', 'url'].map((k) => input?.[k]).find((v) => typeof v === 'string')
  return target ? redact(shortHome(`${name} ${target}`)).slice(0, 300) : ''
}

function sampleOf(ev) {
  const lines = redact(shortHome(String(ev.message ?? ''))).replace(/<\/?tool_use_error>/g, '').split('\n')
    .map((l) => l.trimEnd()).filter((l) => l.trim())
  // A Node crash: where it was thrown, then its message, within the cut.
  const exit = /^Exit code \d+$/.test(lines[0] ?? '') ? 1 : 0
  const at = nodeCrashAt(lines.slice(exit).map((l) => l.trim()))
  if (at >= 2) { lines.splice(exit, at + 1, lines[exit + at - 2]) }
  // A message of one long line often says what to do at its end.
  const width = lines.length === 1 ? 600 : 200
  const error = lines.slice(0, SAMPLE_LINES).map((l) => l.slice(0, width)).join('\n')
  if (!ev.call && !error) { return null }
  return { call: ev.call ?? '', error }
}

// ───────────────────────── extraction ─────────────────────────

// Returns raw events from one transcript (main or subagent).
export function extractEvents(entries, source) {
  const events = []
  const toolNames = new Map()
  // Parallel tool calls in one assistant message share its message id. A
  // hook that denies all of them fired once, as far as friction goes.
  const toolTurns = new Map()
  const toolCalls = new Map()
  // The file each edit call wrote, and each file's edits in order. A failed
  // edit wrote nothing and ran no PostToolUse hook, so it is no edit.
  const toolFiles = new Map()
  const fileEdits = new Map()
  const failed = new Set()

  for (const e of entries) {
    if (e.type === 'user') {
      for (const b of contentBlocks(e)) {
        if (b.type === 'tool_result' && b.is_error === true) { failed.add(b.tool_use_id) }
      }
    }
    if (e.type === 'assistant') {
      for (const b of contentBlocks(e)) {
        if (b.type !== 'tool_use') { continue }
        toolNames.set(b.id, b.name)
        toolCalls.set(b.id, describeCall(b.name, b.input))
        toolTurns.set(b.id, e.message?.id ?? e.uuid ?? b.id)
        const file = b.input?.file_path ?? b.input?.notebook_path
        if (EDIT_TOOLS.includes(b.name) && typeof file === 'string') {
          toolFiles.set(b.id, file)
          if (!fileEdits.has(file)) { fileEdits.set(file, []) }
          // A transcript can hold the same entry twice.
          if (!fileEdits.get(file).includes(b.id)) { fileEdits.get(file).push(b.id) }
        }
      }
    }
  }
  let seq = 0
  const turnOf = (toolUseId) => `${source}:${toolTurns.get(toolUseId) ?? toolUseId ?? `entry-${seq++}`}`

  for (const e of entries) {
    const at = e.timestamp ?? null

    // PostToolUse and Stop blocks: attachment carrying the hook's reason and,
    // in current versions, the command that blocked.
    if (e.type === 'attachment' && e.attachment?.type === 'hook_blocking_error') {
      const a = e.attachment
      let be = a.blockingError
      if (typeof be === 'string') { try { be = JSON.parse(be) } catch { be = { blockingError: be } } }
      const message = textOf(be?.blockingError ?? '')
      const hookName = a.hookName ?? a.hookEvent ?? '?'
      const file = hookName.startsWith('PostToolUse') ? toolFiles.get(a.toolUseID) : undefined
      events.push({ kind: 'hook-block', hookName, command: commandOf(be?.command) || commandOf(a.command), message, at, source, turn: turnOf(a.toolUseID), call: toolCalls.get(a.toolUseID) ?? '', ...recordOf(a), ...(file ? { file } : {}) })
      continue
    }

    // A hook that could not run. Exit 127 is "command not found".
    if (e.type === 'attachment' && e.attachment?.type === 'hook_non_blocking_error') {
      const a = e.attachment
      events.push({ kind: 'hook-error', hookName: a.hookName ?? a.hookEvent ?? '?', command: commandOf(a.command), exitCode: a.exitCode ?? null, message: textOf(a.stderr ?? a.content), at, source, turn: turnOf(a.toolUseID), call: toolCalls.get(a.toolUseID) ?? '', ...recordOf(a) })
      continue
    }

    if (e.type === 'user') {
      for (const b of contentBlocks(e)) {
        if (b.type !== 'tool_result' || b.is_error !== true) { continue }
        const text = textOf(b.content)
        const turn = turnOf(b.tool_use_id)
        const call = toolCalls.get(b.tool_use_id) ?? ''
        // PreToolUse blocks surface as the tool's error result, some with the
        // hook's command in brackets before its reason.
        const pre = text.replace(/^\s*<tool_use_error>/, '').match(/^(PreToolUse:[^\s]+) hook error: (?:\[(.+?)\]: )?([\s\S]*)$/)
        if (pre) {
          events.push({ kind: 'hook-block', hookName: pre[1], command: commandOf(pre[2]), message: pre[3], at, source, turn, call })
        } else if (leadingSignature(HOOK_SIGNATURES, text)) {
          // A PreToolUse deny can surface as the bare reason.
          events.push({ kind: 'hook-block', hookName: 'PreToolUse', command: '', message: text, at, source, turn, call })
        } else {
          events.push({ kind: 'tool-error', tool: toolNames.get(b.tool_use_id) ?? '?', target: toolFiles.get(b.tool_use_id), message: text, at, source, turn, call })
        }
      }
    }
  }

  // A PostToolUse block on a file is friction only when it is part of a run:
  // the agent's edit of that file just before or just after it was blocked by
  // the same hook too. A lone block is not counted, whether the next edit
  // cleared it or the agent never edited the file again.
  const blocked = new Set(events.filter((ev) => ev.file).map((ev) => `${postHook(ev)}\0${ev.toolUseId}`))
  for (const ev of events) {
    if (!ev.file) { continue }
    const edits = fileEdits.get(ev.file).filter((id) => !failed.has(id))
    const i = edits.indexOf(ev.toolUseId)
    ev.unresolved = [edits[i - 1], edits[i + 1]].some((id) => id && blocked.has(`${postHook(ev)}\0${id}`))
  }
  return events
}

// The event of a hook, without the matcher that names the tool: one hook can
// block both an Edit and a Write.
function eventOf(ev) {
  return String(ev.hookName ?? '?').split(':')[0]
}

// Stands in a row's pattern for the tools or hook events its events came from.
const NAMES = '<names>'

// The hook behind a PostToolUse block: its script, else the event. The
// matcher part of hookName ("PostToolUse:Edit") names the tool, not the hook.
function postHook(ev) {
  return hookScript(ev.command) || 'PostToolUse'
}

// A hook's message sits in its own attachment record, keyed by the tool use
// id, not in the assistant message or the tool_result. The prompt names both.
function recordOf(a) {
  return typeof a.toolUseID === 'string' && a.toolUseID ? { record: a.type, toolUseId: a.toolUseID } : {}
}

export function lastAssistantText(entries) {
  for (let i = entries.length - 1; i >= 0; i--) {
    const e = entries[i]
    if (e.type !== 'assistant') { continue }
    const text = contentBlocks(e).filter((b) => b.type === 'text').map((b) => b.text).join('\n')
    if (text.trim()) { return text }
  }
  return ''
}

// A subagent continued by the controller (a fix round) receives another
// plain user prompt in its transcript. Tool results do not count, and neither
// do harness injections: text opening with "<system-reminder>" or a "[tag]",
// the summary auto-compaction writes (isCompactSummary, isVisibleInTranscriptOnly),
// and isMeta entries such as a forked skill's injected body. A controller's
// SendMessage arrives as isMeta too, but with origin.kind "coordinator".
export function promptCount(entries) {
  let n = 0
  for (const e of entries) {
    if (e.type !== 'user' || e.isCompactSummary || e.isVisibleInTranscriptOnly) { continue }
    if (e.isMeta && e.origin?.kind !== 'coordinator') { continue }
    const c = e.message?.content
    const text = typeof c === 'string'
      ? c
      : Array.isArray(c) && !c.some((b) => b.type === 'tool_result') ? textOf(c.filter((b) => b.type === 'text')) : ''
    if (text.trim() && !/^\s*[<[]/.test(text)) { n++ }
  }
  return n
}

// Wall-clock between first and last entry overstates resumed sessions, so
// count only gaps up to IDLE_GAP_MS as active time.
const IDLE_GAP_MS = 5 * 60 * 1000
export function activeMs(entries) {
  const times = entries.map(ts).filter((t) => t !== null).sort((a, b) => a - b)
  let total = 0
  for (let i = 1; i < times.length; i++) {
    const gap = times[i] - times[i - 1]
    if (gap <= IDLE_GAP_MS) { total += gap }
  }
  return total
}

export function readSubagents(dir, keep = () => true) {
  if (!existsSync(dir)) { return [] }
  const out = []
  for (const name of readdirSync(dir).sort()) {
    if (!name.endsWith('.jsonl')) { continue }
    const id = name.replace(/^agent-/, '').replace(/\.jsonl$/, '')
    const entries = readJsonl(join(dir, name)).filter(keep)
    if (!entries.length) { continue }
    let meta = {}
    const metaPath = join(dir, name.replace(/\.jsonl$/, '.meta.json'))
    if (existsSync(metaPath)) {
      try { meta = JSON.parse(readFileSync(metaPath, 'utf8')) } catch { /* optional */ }
    }
    out.push({
      id,
      description: meta.description ?? '',
      agentType: meta.agentType ?? '',
      entries,
      durationMs: activeMs(entries),
      prompts: promptCount(entries),
      finalText: lastAssistantText(entries),
    })
  }
  return out
}

// ───────────────────────── attribution ─────────────────────────

// The rows for what costs much without an error. Each has a `cost` kind, which
// picks its prompt, and `facts`, the lines of evidence for that prompt.
function costRows(mainEntries, subagents) {
  const runs = [{ source: 'main', entries: mainEntries, label: 'main session' }, ...subagents.map((s) => ({ source: `subagent:${s.id}`, entries: s.entries, label: s.description || s.id }))]
  const slow = new Map()
  const waits = []
  const large = []
  const seenTurns = new Set()
  const ends = backgroundEnds(runs.map((x) => x.entries))
  const seenCalls = new Set()
  for (const { source, entries, label } of runs) {
    const turns = turnsOf(entries)
    const calls = callsOf(entries, ends)
    // A forked agent's transcript can repeat its parent's entries.
    const fresh = calls.filter((c) => !seenCalls.has(c.id))
    const own = new Map([...turns].filter(([id]) => !seenTurns.has(id)))
    for (const c of calls) { seenCalls.add(c.id) }
    for (const id of turns.keys()) { seenTurns.add(id) }
    const here = (c) => ({ ...c, source, label, turnRef: `${source}:${c.turn}`, at: c.used === null ? null : new Date(c.used).toISOString(), text: describeCall(c.name, c.input) || c.name })
    for (const [check, list] of slowChecks(fresh, SLOW_CHECK.runMs)) { slow.set(check, [...(slow.get(check) ?? []), ...list.map(here)]) }
    for (const t of waitingTurns(own, fresh)) { waits.push({ cost: t.cost, ...here(t.calls[0]) }) }
    const { first, peak, growth } = contextGrowth(turns)
    if (source !== 'main' && growth >= LARGE_GROWTH) {
      large.push({ source, label, first, peak, growth, turns: turns.size, top: fresh.map(here).sort((a, b) => b.chars - a.chars).slice(0, 3) })
    }
  }

  const rows = []
  const row = (cost, key, calls, rest) => rows.push({ key, calls, make: () => ({ cost, ref: '-', threshold: 1, ...rest }) })
  const oneLine = (text) => text.replace(/\s+/g, ' ').slice(0, 160)
  const reported = [...slow].map(([check, list]) => ({ check, list, total: list.reduce((n, c) => n + c.runMs, 0) }))
    .filter(({ list, total }) => list.length >= SLOW_CHECK.runs && total >= SLOW_CHECK.totalMs)
    .sort((a, b) => b.total - a.total)
  // One session can have many, one per script. The costliest say enough.
  const hidden = reported.length - MAX_SLOW_ROWS
  for (const [i, { check, list, total }] of reported.slice(0, MAX_SLOW_ROWS).entries()) {
    const slowest = [...list].sort((a, b) => b.runMs - a.runMs)
    row('slow-check', `slow-check:${check}`, slowest, {
      pattern: `slow check: ${check}`, owner: 'project', count: list.length,
      detail: `${fmtDuration(total)} in ${list.length} runs of ${fmtDuration(SLOW_CHECK.runMs)} or more, slowest ${fmtDuration(slowest[0].runMs)}${hidden > 0 && i === MAX_SLOW_ROWS - 1 ? ` (${hidden} more slow check(s) with less time not listed)` : ''}`,
      facts: slowest.slice(0, 5).map((c) => `${fmtDuration(c.runMs)}${c.background ? ' in the background' : ''}, ${c.turnRef}: ${oneLine(c.text)}`),
    })
  }
  if (large.length) {
    large.sort((a, b) => b.growth - a.growth)
    const size = (s) => `${s.label}: ${kilo(s.first)} to ${kilo(s.peak)} tokens in ${s.turns} turns`
    row('large-subagent', 'large-subagent', large.map((s) => s.top[0] ?? { source: s.source, turnRef: undefined }), {
      pattern: `subagent context grew by ${kilo(LARGE_GROWTH)} or more`, owner: 'unknown', count: large.length,
      detail: `${redact(size(large[0]))}. Largest results: ${large[0].top.map((c) => `${c.name} ${kilo(c.chars)} characters`).join(', ')}`,
      facts: large.slice(0, 5).flatMap((s) => [redact(size(s)), ...s.top.map((c) => `  ${kilo(c.chars)} characters, ${c.turnRef}: ${oneLine(c.text)}`)]),
    })
  }
  const spent = waits.reduce((n, w) => n + w.cost, 0)
  if (waits.length >= WAITING.turns && spent >= WAITING.cost) {
    const by = new Map()
    for (const w of waits) { by.set(w.label, (by.get(w.label) ?? 0) + 1) }
    const most = [...by].sort((a, b) => b[1] - a[1]).slice(0, 3)
    row('waiting', 'waiting', [...waits].sort((a, b) => b.cost - a.cost), {
      pattern: 'turns that only wait', owner: 'unknown', count: waits.length,
      detail: redact(`${kilo(spent)} cost units to poll. Most in: ${most.map(([label, n]) => `${label} (${n})`).join(', ')}`),
      facts: [...waits].sort((a, b) => b.cost - a.cost).slice(0, 5).map((w) => `${kilo(w.cost)} cost units, ${w.turnRef}: ${oneLine(w.text)}`),
    })
  }
  return rows
}

function kilo(n) {
  return n >= 1e6 ? `${(n / 1e6).toFixed(1)}M` : n >= 1000 ? `${Math.round(n / 1000)}k` : String(Math.round(n))
}

// `hooks`: what configuredHooks returned, to name hooks the transcript does not.
export function analyze(mainEntries, subagents, { hooks = [] } = {}) {
  const events = [...extractEvents(mainEntries, 'main')]
  for (const s of subagents) { events.push(...extractEvents(s.entries, `subagent:${s.id}`)) }
  nameHooks(events, hooks)

  const findings = new Map()
  const group = (key, make) => {
    if (!findings.has(key)) { findings.set(key, { turns: new Set(), firstAt: null, sources: new Set(), names: new Set(), sample: null, ...make() }) }
    return findings.get(key)
  }
  // Count distinct turns, not events: see toolTurns in extractEvents.
  let untracked = 0
  const bump = (f, ev) => {
    f.turns.add(ev.turn ?? `untracked-${untracked++}`)
    f.sources.add(ev.source)
    f.names.add(ev.tool ?? ev.hookName)
    if (ev.at && (!f.firstAt || ev.at < f.firstAt)) { f.firstAt = ev.at }
    if (!f.sample) { f.sample = sampleOf(ev) }
    if (ev.record && ev.turn) {
      f.toolUses ??= {}
      f.records ??= new Set()
      f.toolUses[ev.turn] ??= []
      if (!f.toolUses[ev.turn].includes(ev.toolUseId)) { f.toolUses[ev.turn].push(ev.toolUseId) }
      f.records.add(ev.record)
    }
    // One row can group different messages of a hook or of Claude Code: keep
    // the first lines of a few, so the prompt shows more than the first.
    if (ev.kind === 'hook-block' || f.owner === 'harness') {
      f.variants ??= new Set()
      f.otherErrors ??= []
      const variant = stripVariable(ev.message)
      if (!f.variants.has(variant)) {
        if (f.variants.size && f.otherErrors.length < MAX_OTHER_ERRORS) { f.otherErrors.push(sampleOf(ev)?.error ?? '') }
        f.variants.add(variant)
      }
    }
  }

  for (const ev of events) {
    if (ev.kind === 'hook-block') {
      const script = hookScript(ev.command)
      const sig = signatureFor(ev.message)
      let f
      if (!sig && ev.file) {
        // One hook on one file is one finding, whatever its messages.
        if (!ev.unresolved) { continue }
        const hook = postHook(ev)
        const mine = MYSPEC_HOOKS.includes(script)
        f = group(`block:file:${hook}:${withoutWorktree(ev.file)}`, () => ({ hook: script, pattern: `hook block: ${hook}`, owner: mine || !script ? 'unknown' : 'project', ref: mine ? `hooks/${script}` : redact(ev.command) || '-', detail: `${ev.file}: ${detailOf(ev.message)}`, file: ev.file, threshold: REPEAT_THRESHOLD }))
      } else if (sig) {
        f = group(`block:${sig.id}`, () => ({ hook: sig.hook, pattern: `hook block: ${sig.id}`, owner: sig.owner, ref: `hooks/${sig.hook}`, detail: detailOf(ev.message), threshold: REPEAT_THRESHOLD }))
      } else if (MYSPEC_HOOKS.includes(script)) {
        // A myspec hook block this table does not know yet: count it, but do
        // not guess whose fault it is.
        f = group(`block:${script}:${normalizeError(ev.message)}`, () => ({ hook: script, pattern: `hook block: ${script}`, owner: 'unknown', ref: `hooks/${script}`, detail: detailOf(ev.message), threshold: REPEAT_THRESHOLD }))
      } else {
        f = group(`block:other:${script || eventOf(ev)}:${normalizeError(ev.message)}`, () => ({ hook: script, pattern: `hook block: ${script || NAMES}`, owner: script ? 'project' : 'unknown', ref: redact(ev.command) || '-', detail: detailOf(ev.message), threshold: REPEAT_THRESHOLD }))
      }
      bump(f, ev)
    } else if (ev.kind === 'hook-error') {
      const hook = hookScript(ev.command)
      const mine = MYSPEC_HOOKS.includes(hook)
      const missing = ev.exitCode === 127 && scriptMissing(hook, ev.message)
      // A myspec hook that exits 127 without its own script missing lacks a
      // command it calls (jq, node): the machine's setup, not the framework.
      // With no script name (a label) the cause is unknown: claim none.
      const lacksCommand = Boolean(hook) && ev.exitCode === 127 && !missing
      // With no script name, the message tells different failures apart.
      const key = hook || `${eventOf(ev)}:${normalizeError(ev.message)}`
      const f = group(`hook-error:${key}:${ev.exitCode}:${missing}`, () => ({
        hook,
        pattern: missing ? `hook not found: ${hook}` : `hook failed (exit ${ev.exitCode}): ${hook || NAMES}`,
        // A registered myspec hook that is missing means this project's
        // install drifted; any other named script is the project's own
        // hook, and one with no script name is unknown.
        owner: mine ? (missing || lacksCommand ? 'setup' : 'myspec') : hook ? 'project' : 'unknown',
        ref: mine ? `hooks/${hook}` : redact(ev.command) || '-',
        detail: missing
          ? (mine ? 'registered in settings but the script is missing: run /myspec:update' : 'registered in settings but the script is missing')
          : lacksCommand
            ? `a command the hook calls is missing: ${detailOf(ev.message) || 'no stderr'}`
            : detailOf(ev.message),
        threshold: 1,
      }))
      bump(f, ev)
    } else if (ev.kind === 'tool-error') {
      const harness = leadingSignature(HARNESS_SIGNATURES, ev.message)
      if (harness && refusedStateWrite(ev)) {
        bump(group('harness:state-file-write', () => ({ pattern: 'harness refusal: state-file-write', owner: 'myspec', ref: '-', detail: detailOf(ev.message), threshold: 1 })), ev)
        continue
      }
      if (harness) {
        bump(group(`harness:${harness.id}`, () => ({ pattern: `harness refusal: ${harness.id}`, owner: 'harness', ref: '-', detail: detailOf(ev.message), threshold: REPEAT_THRESHOLD })), ev)
        continue
      }
      const f = group(`tool:${normalizeError(ev.message)}`, () => ({ pattern: `repeated ${NAMES} error`, owner: 'unknown', ref: '-', detail: detailOf(ev.message), threshold: REPEAT_THRESHOLD }))
      bump(f, ev)
    }
  }

  for (const s of subagents) {
    const ev = { source: `subagent:${s.id}`, at: s.entries.find((e) => e.timestamp)?.timestamp ?? null }
    for (const st of SUBAGENT_STATUS) {
      if (!st.re.test(s.finalText)) { continue }
      const f = group(`status:${st.id}`, () => ({ pattern: st.id, owner: st.owner, ref: '-', detail: s.description || s.id, threshold: 1 }))
      bump(f, ev)
    }
    const rounds = s.prompts - 1
    if (rounds >= REPEAT_THRESHOLD) {
      const f = group(`rounds:${s.id}`, () => ({ pattern: `subagent continued ${rounds} times`, owner: 'unknown', ref: '-', detail: s.description || s.id, threshold: 1 }))
      bump(f, ev)
    }
  }

  for (const { key, calls, make } of costRows(mainEntries, subagents)) {
    const f = group(key, make)
    for (const c of calls) { bump(f, { kind: 'cost', source: c.source, turn: c.turnRef, at: c.at, tool: c.name, call: c.text, message: '' }) }
  }

  // key: stable across runs of a growing transcript, unlike the row number.
  const reported = [...findings.entries()]
    .map(([groupKey, { turns, threshold, sources, names, variants, records, ...rest }]) => ({
      count: turns.size, threshold, ...rest, pattern: rest.pattern.replace(NAMES, () => [...names].join(', ')), sources: [...sources].sort(),
      ...(records ? { records: [...records].sort() } : {}),
      ...(variants ? { distinctErrors: variants.size } : {}),
      key: shortHash(groupKey),
      // entry-N and untracked-N are counters, found in no transcript.
      refs: [...turns].filter((t) => !/^(untracked-\d+|[^:]+(:[^:]+)?:entry-\d+)$/.test(t)),
      prompt: Boolean(rest.sample),
    }))
    .filter((f) => f.count >= f.threshold)
    .map((f) => { const rest = { ...f }; delete rest.threshold; return rest })
    .sort((a, b) => OWNER_ORDER.indexOf(a.owner) - OWNER_ORDER.indexOf(b.owner) || b.count - a.count)

  const summary = {
    activeMs: activeMs(mainEntries),
    subagents: subagents.length,
    slowestSubagents: [...subagents]
      .sort((a, b) => b.durationMs - a.durationMs)
      .slice(0, 3)
      .map((s) => ({ id: s.id, description: s.description, durationMs: s.durationMs })),
  }
  return { summary, findings: reported, prompts: promptsFor(reported) }
}

function shortHash(text) {
  return createHash('sha1').update(text).digest('hex').slice(0, 8)
}

// ───────────────────────── prompts ─────────────────────────

// What a fix for this row would change. Rows with one target share a prompt:
// run apart, their sessions investigate and fix the same thing (#775). The
// owner is part of it, because one hook can carry the problems of several:
// verify-before-stop.sh blocks for myspec, the install and the project's tests.
// A target is optional when its rows often need no fix: a correct refusal, or
// a mistake the agent corrected on the next call.
function targetOf(f) {
  // Each needs another kind of fix, and none is a bug to debug.
  if (f.cost === 'slow-check') { return { id: 'cost:slow-check', title: 'checks that are slow and ran again and again' } }
  if (f.cost === 'large-subagent') { return { id: 'cost:large-subagent', title: 'subagents whose context grew very large' } }
  if (f.cost === 'waiting') { return { id: 'cost:waiting', title: 'turns that only waited' } }
  if (f.owner === 'setup') { return { id: 'setup', title: 'the myspec install of this project' } }
  if (f.owner === 'harness') { return { id: 'harness', title: 'refusals by Claude Code itself', optional: true } }
  if (f.hook) { return { id: `hook:${f.hook}:${f.owner}`, title: `hook ${f.hook}` } }
  if (f.hook === '') {
    // Nothing tells these hooks apart. A hook that cannot run and a hook that
    // blocks never share a fix, though.
    return f.pattern.startsWith('hook block')
      ? { id: 'hook:unnamed:block', title: 'blocks by hooks the transcript does not name' }
      : { id: 'hook:unnamed:error', title: 'hooks that failed to run, which the transcript does not name' }
  }
  if (f.owner === 'myspec') { return { id: f.pattern, title: f.pattern } }
  return { id: 'tool-errors', title: 'failed commands and tool calls', optional: true }
}

// Every row with evidence is in exactly one prompt. Recommended ones first,
// then in table order.
function promptsFor(findings) {
  const byId = new Map()
  findings.forEach((f, i) => {
    if (!f.prompt) { return }
    const { id, title, optional = false } = targetOf(f)
    if (!byId.has(id)) { byId.set(id, { key: shortHash(`prompt:${id}`), title, owner: f.owner, optional, rows: [], ...(f.cost ? { cost: f.cost } : {}) }) }
    byId.get(id).rows.push(i + 1)
  })
  return [...byId.values()].sort((a, b) => a.optional - b.optional || a.rows[0] - b.rows[0])
}

// ───────────────────────── output ─────────────────────────

function fmtDuration(ms) {
  const m = Math.round(ms / 60000)
  return m >= 60 ? `${Math.floor(m / 60)}h${String(m % 60).padStart(2, '0')}m` : `${m}m`
}

// The report is meant to be pasteable, so home-directory paths are shortened.
// Only at a path boundary: with HOME=/Users/jan, /Users/janet stays whole.
const HOME = homedir()
const HOME_RE = HOME && HOME !== '/' ? new RegExp(`${HOME.replace(/[.*+?^${}()|[\]\\]/g, '\\$&')}(?=/|$|[^\\w.-])`, 'g') : null
function shortHome(s) {
  return HOME_RE ? String(s).replace(HOME_RE, '~') : String(s)
}
function cell(s) {
  return shortHome(s).replace(/\|/g, '\\|').replace(/\n/g, ' ')
}

function rowList(rows) {
  return `${rows.length > 1 ? 'rows' : 'row'} ${rows.join(', ')}`
}

function fileOf(f) {
  return f.file ? withoutWorktree(f.file) : ''
}

export function renderText(sessionId, result) {
  const { summary, findings, prompts, until } = result
  if (!findings.length) { return '' }
  const lines = []
  lines.push(`friction-scan: session ${sessionId.slice(0, 8)}, ${fmtDuration(summary.activeMs)} active, ${summary.subagents} subagents`)
  lines.push('')
  lines.push('| # | Pattern | Owner | Count | Ref | Detail |')
  lines.push('|---|---|---|---|---|---|')
  findings.forEach((f, i) => {
    lines.push(`| ${i + 1} | ${cell(f.pattern)} | ${f.owner} | ${f.count} | ${cell(f.ref)} | ${cell(f.detail)} |`)
  })
  if (summary.slowestSubagents.length) {
    lines.push('')
    lines.push(`Slowest subagents: ${summary.slowestSubagents.map((s) => `${s.description || s.id} (${fmtDuration(s.durationMs)})`).join('; ')}`)
  }
  const mine = findings.filter((f) => f.owner === 'myspec').length
  const setup = findings.filter((f) => f.owner === 'setup').length
  lines.push('')
  if (mine) { lines.push(`${mine} row(s) look framework-side (owner myspec).`) }
  if (setup) { lines.push(`${setup} row(s) point at this project's myspec install (owner setup): run /myspec:doctor or /myspec:update.`) }
  if (findings.some((f) => f.owner === 'harness')) { lines.push('Rows with owner harness come from Claude Code itself, not myspec or the project.') }
  if (!mine && !setup) { lines.push('No row looks framework-side.') }
  if (prompts.length) {
    lines.push('', `Prompts to paste into a fresh session, split by what a fix would change. Print with --prompt-key=<key>[,<key>...]${until ? ` --until=${until}` : ''}:`)
    for (const p of prompts) {
      lines.push(`- ${p.key} ${p.optional ? 'optional' : 'recommended'}: ${p.title}, owner ${p.owner} (${rowList(p.rows)})`)
    }
    if (prompts.some((p) => p.optional)) { lines.push('Optional: often nothing to fix. The prompt asks that first.') }
    const files = prompts.map((p) => new Set(p.rows.map((n) => fileOf(findings[n - 1])).filter(Boolean)))
    prompts.forEach((p, i) => prompts.slice(i + 1).forEach((q, j) => {
      if ([...files[i]].some((file) => files[i + 1 + j].has(file))) { lines.push(`Prompts ${p.key} and ${q.key} are about the same file: run them one after another, not in parallel.`) }
    }))
  }
  return lines.join('\n') + '\n'
}

const MAX_REFS = 5
const MAX_FULL_ROWS = 8

// Rows of another prompt from the same hook or on the same file. Prompts can
// run in parallel sessions, so each names what the others may be changing.
function relatedLine(prompt, findings) {
  const mine = prompt.rows.map((n) => findings[n - 1])
  const others = findings.map((_, i) => i + 1).filter((n) => !prompt.rows.includes(n))
  const shared = (of) => others.filter((n) => of(findings[n - 1]) && mine.some((f) => of(f) === of(findings[n - 1])))
  const sameHook = shared((f) => f.hook)
  const sameFile = shared(fileOf).filter((n) => !sameHook.includes(n))
  const parts = []
  if (sameHook.length) { parts.push(`${rowList(sameHook)} from the same hook`) }
  if (sameFile.length) { parts.push(`${rowList(sameFile)} on the same file`) }
  if (!parts.length) { return '' }
  const list = [...sameHook, ...sameFile].map((n) => `"${shortHome(findings[n - 1].pattern)}", owner ${findings[n - 1].owner}`)
  return `- Related rows, not covered here: ${parts.join(', and ')} (${list.join('; ')}). Another session may be working on them.`
}

function indented(text) {
  return '    ' + text.split('\n').join('\n    ')
}

// The evidence of one row. `once` holds the notes already given in this
// prompt, so several rows do not repeat them.
function evidenceLines(f, once) {
  const lines = []
  const note = (key, text) => {
    if (once.has(key)) { return '' }
    once.add(key)
    return text
  }
  const withTools = (t) => {
    const ids = (f.toolUses?.[t] ?? []).filter((id) => !t.endsWith(`:${id}`))
    return ids.length ? `${t} (tool use ${ids.join(', ')})` : t
  }
  const refs = f.refs.slice(0, MAX_REFS).map(withTools).join(', ') + (f.refs.length > MAX_REFS ? `, and ${f.refs.length - MAX_REFS} more` : '')
  if (refs) { lines.push(`- Turns: ${refs}${note('turns', ' (grep the id after main: in the session transcript, or after subagent:<agent id>: in that subagent\'s)')}`) }
  for (const record of f.records ?? []) {
    const text = note(record, `- The hook's message is in the transcript's {"type":"attachment","attachment":{"type":"${record}","toolUseID":"<tool use id>"}} record, not the tool_result. Grep the tool use id: it finds that record and the call that caused it.`)
    if (text) { lines.push(text) }
  }
  lines.push(`- Count: ${f.count}`, `- Owner the scan assigned: ${f.owner}${note('owner', ' (from fixed rules, not a diagnosis)')}`)
  if (f.ref && f.ref !== '-') { lines.push(`- Ref: ${shortHome(f.ref)}`) }
  if (f.facts) {
    lines.push(`- Measured: ${shortHome(f.detail)}`, '- Largest first:', '', indented(shortHome(f.facts.join('\n'))), '')
    return lines
  }
  if (f.sample.call) { lines.push('- Call:', '', indented(f.sample.call), '') }
  if (f.sample.error) { lines.push('- Error, first lines:', '', indented(f.sample.error), '') }
  if (f.otherErrors?.length) {
    lines.push(`- Other errors in this row (${f.distinctErrors} different in all), first lines:`, '')
    for (const error of f.otherErrors) { lines.push(indented(error), '') }
  }
  return lines
}

// A self-contained prompt for the rows of one target, to paste into a fresh
// session. It carries the evidence and names no issue directory: projects
// track issues in different places. findings is the whole report.
export function renderPrompt(sessionIds, transcripts, prompt, findings) {
  const rows = prompt.rows.map((n) => ({ n, f: findings[n - 1] }))
  const several = rows.length > 1
  const lines = [
    several
      ? `Friction from an earlier Claude Code session: ${rows.length} repeated patterns about ${prompt.title}.`
      : `Friction from an earlier Claude Code session: "${shortHome(rows[0].f.pattern)}", seen ${rows[0].f.count} time(s).`,
    '',
    'Evidence (from myspec friction-scan):',
    `- Session ids: ${sessionIds.join(', ')}`,
    `- Transcripts: ${transcripts.map(shortHome).join(', ')} (subagent transcripts in <session id>/subagents/ next to each)`,
  ]
  const gap = () => { if (lines[lines.length - 1] !== '') { lines.push('') } }
  const once = new Set()
  // The rows are in table order, by count within an owner. Past the cap a row
  // keeps its name, count and first turn, which is enough to find it.
  for (const { n, f } of rows.slice(0, MAX_FULL_ROWS)) {
    if (several) { gap(); lines.push(`Row ${n}: ${shortHome(f.pattern)}`) }
    lines.push(...evidenceLines(f, once))
  }
  const rest = rows.slice(MAX_FULL_ROWS)
  if (rest.length) {
    gap()
    lines.push('More rows, shortened:')
    for (const { n, f } of rest) { lines.push(`- Row ${n}: ${shortHome(f.pattern)}, ${f.count} time(s)${f.refs.length ? `, first at ${f.refs[0]}` : ''}: ${shortHome(f.detail)}`) }
  }
  const related = relatedLine(prompt, findings)
  if (related) { gap(); lines.push(related) }
  gap()
  lines.push('Task:', ...taskLines(prompt, several))
  return lines.join('\n') + '\n'
}

// What to look at for a cost row, and what usually fixes it.
const COST_STEPS = {
  'slow-check': [
    'Find out why it is slow. Run the check once and get the time of each part: most test runners can list their slowest tests. Look for fixed waits, work repeated for each test, one process started per case, and files that could run side by side.',
    'Read the turns above: did the agents run the whole check when a part of it would have answered their question, or the same check again with nothing changed?',
    'Propose the fix: make the slow part faster, or write down a narrower command for use during work and keep the full check for the end. Say how many minutes per run it saves. Change nothing before I approve it.',
  ],
  'large-subagent': [
    'Read the largest results listed above. For each one, decide whether the agent needed all of it or a part: a range of the file, a summary of the diff, the last lines of a log.',
    'If no single result explains the size, check whether the task was too large for one subagent.',
    'Propose a fix in the place that caused it: the dispatch prompt, the plan (smaller tasks), a script that prints less, or a project instruction. Change nothing before I approve it.',
  ],
  waiting: [
    'Read the turns above and name what each group of turns waited for: a check, CI, another agent, a server.',
    'Every such turn sends the whole context again. Propose how to wait in one turn: one blocking command, a background command that reports when it ends, or a monitor. Name the instruction, skill or script to change. Change nothing before I approve it.',
  ],
}

function taskLines(prompt, several) {
  if (prompt.owner === 'myspec') {
    return [
      '1. Check that no other session already took this: search the myspec repository\'s open issues and open pull requests for the hook or skill named above. If one already covers it, stop and tell me.',
      '2. Read the turns above and confirm that a myspec hook or skill caused this, not the project.',
      `3. If it did, draft an issue for the myspec repository (https://github.com/jansalwowski/myspec) with this evidence and the installed myspec version. Remove the names, paths and content that are details of this project.${several ? ' The rows can have different causes: draft one issue per cause, not per row.' : ''}`,
      '4. Show me the draft before you file it.',
    ]
  }
  const steps = ['Check that no other session already took this work. Search the open pull requests and open issues for the hook, file or command named above (on GitHub: `gh pr list --search <name>`). If this project keeps its issues as files, also read the issue files added in open pull requests, not only on the default branch. If another session already covers this, stop and tell me.']
  if (prompt.cost) {
    steps.push(...COST_STEPS[prompt.cost], 'Record the finding wherever this project tracks its issues. If you cannot tell where that is, ask me. If a myspec skill or hook caused it, draft an issue for https://github.com/jansalwowski/myspec without details of this project, and show me the draft first.')
    return steps.map((s, i) => `${i + 1}. ${s}`)
  }
  if (prompt.optional) {
    steps.push(`Decide ${several ? 'for each row ' : ''}from its turns whether this project or myspec can prevent it: with an instruction, a script, a hook, a setting, or a change to how subagents are dispatched. A correct refusal, or a mistake the agent corrected on its next call, needs nothing. If nothing can be prevented, tell me why${several ? ', one line per row,' : ''} and stop.`)
  }
  steps.push(
    `Run /myspec:root-cause-debugging on ${prompt.optional ? 'what is left' : 'this pattern'}. Start from the turns above.${several ? ' The rows can have different causes: group them by cause first, and treat each cause on its own.' : ''}`,
    'Confirm the owner or correct it: myspec (the framework), setup (this project\'s myspec install), harness (Claude Code itself), or project (the project\'s own checks, hooks, spec or code).'
      + (prompt.owner === 'setup' ? '\n   The likely fix is /myspec:update, then /myspec:doctor. Check that first.' : ''),
    'Propose a fix that stops the repeat. Change nothing before I approve it.',
    'Record the finding wherever this project tracks its issues. If you cannot tell where that is, ask me.',
  )
  return steps.map((s, i) => `${i + 1}. ${s}`)
}

// ───────────────────────── cli ─────────────────────────

// .myspec.json lives at the checkout root; session-complete may run from a
// subdirectory. Same lookup as repoRoot() in lib/memory-files.mjs, with git's
// stderr silenced so a run outside git stays quiet and falls back to cwd.
export function projectRoot() {
  try {
    return execFileSync('git', ['rev-parse', '--show-toplevel'], { cwd: cwd(), encoding: 'utf8', stdio: ['ignore', 'pipe', 'ignore'] }).trim()
  } catch {
    return resolve(cwd())
  }
}

// feedback.frictionReport through the one settings reader (lib/myspec-config.mjs),
// which also applies the MYSPEC_DISABLE_FRICTION_REPORT session override its
// schema lists. A missing or malformed .myspec.json reads as the default (on).
function disabled(root) {
  return getSetting('feedback.frictionReport', { root, env }).value === false
}

export function findTranscript(projectsDir, sessionId) {
  if (!existsSync(projectsDir)) { return null }
  for (const dir of readdirSync(projectsDir)) {
    const p = join(projectsDir, dir, `${sessionId}.jsonl`)
    if (existsSync(p)) { return p }
  }
  return null
}

async function main() {
  const args = {}
  for (const raw of argv.slice(2)) {
    if (!raw.startsWith('--')) { continue }
    const i = raw.indexOf('=')
    args[i === -1 ? raw.slice(2) : raw.slice(2, i)] = i === -1 ? true : raw.slice(i + 1)
  }

  // Metrics have their own opt-outs and must never fail the caller (a
  // SessionEnd hook), so they take a separate path that always exits 0.
  if (args.emit !== undefined) {
    try {
      const { emitCli } = await import('./metrics.mjs')
      await emitCli(args)
    } catch (err) {
      stderr.write(`friction-scan: metrics not recorded: ${String(err?.message ?? err).split('\n')[0]}\n`)
    }
    exit(0)
  }

  if (disabled(projectRoot())) {
    if (args.json === true) { stdout.write(JSON.stringify({ disabled: true, findings: [] }) + '\n') }
    exit(0)
  }

  const transcriptArg = typeof args.transcript === 'string' ? resolve(args.transcript) : null
  // A resumed session continues under a new id, so --session takes several,
  // comma-separated, and scans them as one run in the order given.
  const ids = typeof args.session === 'string' ? args.session.split(',').map((s) => s.trim()).filter(Boolean) : []
  if (!transcriptArg && !ids.length) {
    stderr.write('usage: scan.mjs --session=<id>[,<id>...] | --transcript=<path> [--projects-dir=<path>] [--json | --prompt=<row>[,<row>...] | --prompt-key=<key>[,<key>...]] [--until=<time>]\n')
    exit(1)
  }
  const cutoff = args.until === undefined ? Infinity : Date.parse(args.until)
  if (Number.isNaN(cutoff)) {
    stderr.write('friction-scan: --until needs a time, as the report prints it\n')
    exit(1)
  }
  const inTime = (e) => (ts(e) ?? 0) <= cutoff
  const runs = []
  if (transcriptArg) {
    if (existsSync(transcriptArg)) { runs.push({ id: ids[0] ?? basename(transcriptArg, '.jsonl'), transcript: transcriptArg }) }
  } else {
    const configDir = env.CLAUDE_CONFIG_DIR || join(homedir(), '.claude')
    const projectsDir = typeof args['projects-dir'] === 'string' ? resolve(args['projects-dir']) : join(configDir, 'projects')
    for (const id of ids) {
      const transcript = findTranscript(projectsDir, id)
      if (transcript) { runs.push({ id, transcript }) } else if (ids.length > 1) { stderr.write(`friction-scan: no transcript found for session ${id}\n`) }
    }
  }
  if (!runs.length) {
    stderr.write(`friction-scan: no transcript found for session ${transcriptArg ?? ids.join(',')}\n`)
    exit(2)
  }
  const sessionId = runs[0].id

  // A resumed transcript may repeat entries of the one before it; an entry
  // seen twice (same uuid) counts once.
  const seen = new Set()
  const mainEntries = []
  const subagents = []
  for (const { id, transcript } of runs) {
    const entries = readJsonl(transcript)
    if (!recognized(entries)) {
      stderr.write(`friction-scan: transcript format not recognized: ${transcript}\n`)
      exit(3)
    }
    for (const e of entries.filter(inTime)) {
      if (e.uuid) {
        if (seen.has(e.uuid)) { continue }
        seen.add(e.uuid)
      }
      mainEntries.push(e)
    }
    subagents.push(...readSubagents(join(dirname(transcript), id, 'subagents'), inTime))
  }
  const result = analyze(mainEntries, subagents, { hooks: configuredHooks([projectRoot()]) })
  // The time of the last entry read, for a rerun that sees the same entries.
  const last = [mainEntries, ...subagents.map((s) => s.entries)].flat().reduce((max, e) => Math.max(max, ts(e) ?? 0), 0)
  if (last) { result.until = new Date(last).toISOString() }

  if (args.prompt !== undefined || args['prompt-key'] !== undefined) {
    const byKey = args['prompt-key'] !== undefined
    const picked = new Set()
    for (const want of String(byKey ? args['prompt-key'] : args.prompt).split(',')) {
      const row = byKey ? result.findings.findIndex((f) => f.key === want) + 1 : /^[1-9]\d*$/.test(want) ? Number(want) : 0
      const prompt = result.prompts.find((p) => p.rows.includes(row) || (byKey && p.key === want))
      if (!prompt) {
        stderr.write(result.findings[row - 1]
          ? `friction-scan: row ${want} has no evidence to build a prompt from\n`
          : byKey ? `friction-scan: no prompt with key ${want}\n` : `friction-scan: no row ${want}: the report has ${result.findings.length} row(s)\n`)
        exit(1)
      }
      picked.add(prompt)
    }
    const texts = [...picked].map((p) => renderPrompt(runs.map((r) => r.id), runs.map((r) => r.transcript), p, result.findings))
    stdout.write(texts.length === 1 ? texts[0] : [...picked].map((p, i) => `===== prompt ${p.key} =====\n${texts[i]}`).join('\n'))
  } else if (args.json === true) {
    stdout.write(JSON.stringify({ session: sessionId, ...result }, null, 2) + '\n')
  } else {
    stdout.write(renderText(sessionId, result))
  }
}

// Not awaited at top level: metrics.mjs imports this module, and a top-level
// await here would leave it mid-evaluation while main() imports metrics.mjs.
if (import.meta.url === `file://${argv[1]}` || argv[1]?.endsWith('/scan.mjs')) { main() }
