// cost: what one transcript spent, and on what. Cost units per API message,
// run time per tool call, and three patterns that cost much without an error:
// slow checks, turns that only wait, and a subagent's context growing large.
// Pure functions over transcript entries; used by scan.mjs and metrics.mjs.

// Price of a token relative to one uncached input token. Prices per model
// differ, these ratios hardly do.
const WEIGHT = { input: 1, cacheRead: 0.1, cacheWrite5m: 1.25, cacheWrite1h: 2, output: 5 }

const num = (v) => Number(v) || 0

export function costOf(usage) {
  const write = num(usage?.cache_creation_input_tokens)
  const hour = Math.min(write, num(usage?.cache_creation?.ephemeral_1h_input_tokens))
  return num(usage?.input_tokens) * WEIGHT.input
    + num(usage?.cache_read_input_tokens) * WEIGHT.cacheRead
    + (write - hour) * WEIGHT.cacheWrite5m + hour * WEIGHT.cacheWrite1h
    + num(usage?.output_tokens) * WEIGHT.output
}

// The cost of a record written before records held `cost`.
export function costOfTotals(tokens) {
  return costOf({ input_tokens: tokens?.in, cache_read_input_tokens: tokens?.cache_read, cache_creation_input_tokens: tokens?.cache_write, output_tokens: tokens?.out })
}

function blocks(entry) {
  const c = entry?.message?.content
  return Array.isArray(c) ? c : []
}

function at(entry) {
  const t = Date.parse(entry?.timestamp ?? '')
  return Number.isNaN(t) ? null : t
}

// Characters of text the model got back. An image counts as none.
export function charsOf(content) {
  if (typeof content === 'string') { return content.length }
  if (!Array.isArray(content)) { return 0 }
  return content.reduce((n, b) => n + (typeof b === 'string' ? b.length : typeof b?.text === 'string' ? b.text.length : 0), 0)
}

// ───────────────────────── turns and calls ─────────────────────────

// One API message is written as one entry per content block, each with the
// same usage and message id. A resumed transcript repeats entries. So a turn
// counts once per message id and a call once per tool_use id.
export function turnsOf(entries) {
  const turns = new Map()
  for (const e of entries) {
    if (e?.type !== 'assistant') { continue }
    const id = e.message?.id ?? e.requestId ?? e.uuid
    if (!id) { continue }
    const u = e.message?.usage
    if (!turns.has(id)) { turns.set(id, { id, at: e.timestamp ?? null, context: 0, cost: 0, calls: [] }) }
    const turn = turns.get(id)
    if (u && typeof u === 'object') {
      turn.context = Math.max(turn.context, num(u.input_tokens) + num(u.cache_read_input_tokens) + num(u.cache_creation_input_tokens))
      turn.cost = Math.max(turn.cost, costOf(u))
    }
  }
  return turns
}

// When each background call ended: the time Claude Code queued its
// notification, by tool_use id. It writes that entry to the main transcript,
// also for a call of a subagent, so pass every transcript of the session.
export function backgroundEnds(transcripts) {
  const ends = new Map()
  for (const entries of transcripts) {
    for (const e of entries) {
      if (e?.type !== 'queue-operation' || e.operation !== 'enqueue' || typeof e.content !== 'string') { continue }
      const id = /^\s*<task-notification>[\s\S]*?<tool-use-id>([^<]+)<\/tool-use-id>[\s\S]*?<status>/.exec(e.content)?.[1]
      if (id && !ends.has(id)) { ends.set(id, at(e)) }
    }
  }
  return ends
}

// Every tool call with its run time in ms, or null when the transcript cannot
// tell. The time from a call to its result is NOT its run time: the calls of
// one message wait until the whole message has arrived, and then often for
// each other. So a call starts at the latest of its own entry, the last
// tool_use entry of its message and the result before it in that message.
// For calls that did run side by side this is too low, never too high.
// A background call's result comes back at once; its end comes from `ends`.
export function callsOf(entries, ends = backgroundEnds([entries])) {
  const calls = new Map()
  const lastUse = new Map()
  for (const e of entries) {
    if (e?.type === 'assistant') {
      const turn = e.message?.id ?? e.requestId ?? e.uuid
      for (const b of blocks(e)) {
        if (b?.type !== 'tool_use' || !b.id || calls.has(b.id)) { continue }
        calls.set(b.id, { id: b.id, name: b.name, input: b.input ?? {}, turn, kind: b.kind, used: at(e), result: null, chars: 0, runMs: null, background: b.input?.run_in_background === true })
        lastUse.set(turn, Math.max(lastUse.get(turn) ?? 0, at(e) ?? 0))
      }
    }
  }
  const previous = new Map()
  for (const e of entries) {
    if (e?.type !== 'user') { continue }
    for (const b of blocks(e)) {
      const call = b?.type === 'tool_result' ? calls.get(b.tool_use_id) : undefined
      if (!call || call.result !== null) { continue }
      const end = at(e)
      call.chars = b.chars ?? charsOf(b.content)
      call.result = end
      if (e.toolUseResult?.backgroundTaskId) { call.background = true }
      if (end === null || call.used === null) { continue }
      const start = Math.max(call.used, lastUse.get(call.turn), previous.get(call.turn) ?? 0)
      previous.set(call.turn, end)
      if (!call.background) { call.runMs = Math.max(0, end - start) } else if (ends.get(call.id)) { call.runMs = Math.max(0, ends.get(call.id) - start) }
    }
  }
  return [...calls.values()]
}

// ───────────────────────── what a shell command does ─────────────────────────

// Checks of the common stacks. A check is named by these words only, never by
// its arguments, so the name holds nothing of the project.
const CHECK_TOOLS = new Set([
  'jest', 'vitest', 'mocha', 'ava', 'karma', 'playwright', 'cypress', 'eslint', 'stylelint', 'biome', 'oxlint', 'tsc', 'vue-tsc',
  'pytest', 'tox', 'nox', 'ruff', 'mypy', 'pyright', 'pylint', 'flake8',
  'phpunit', 'pest', 'paratest', 'behat', 'codecept', 'phpstan', 'psalm', 'phpcs', 'php-cs-fixer',
  'rspec', 'rubocop', 'srb', 'golangci-lint', 'ktlint', 'detekt', 'shellcheck', 'ctest', 'bats',
])
// Runners that take one task, and those that take several (`mvn clean verify`).
const ONE_TASK = new Set(['npm', 'pnpm', 'yarn', 'bun', 'deno', 'composer', 'go', 'cargo', 'dotnet', 'mix', 'swift', 'rails', 'artisan'])
const MANY_TASKS = new Set(['make', 'just', 'task', 'rake', 'nx', 'turbo', 'mvn', 'mvnw', 'gradle', 'gradlew', 'sbt', 'bazel'])
const TASK = /(?:^|[:_-])(test|e2e|lint|type-?check|check|build|verify|vet|clippy|nextest|spec)s?(?=$|[:_-])/i
// Words between a runner and its task, and options and words that take a value.
const BEFORE_TASK = /^(run|run-script|exec|x|dlx|workspaces|foreach|\+.*)$/
const TAKES_VALUE = /^(workspace|-F|--filter|-w|--workspace|--prefix|-C|--cwd|--dir|--directory|-f|--file|-p|--project|--manifest-path|--configuration)$/
// What a runner or a tool does instead of a check: `npm install -D jest`.
const NO_CHECK = /^(i|ci|install(-.*)?|add|require|remove|rm|uninstall|update|upgrade|up|outdated|why|ls|list|info|show(-.*)?|view|init|create|codegen|open|cache|config|link|audit|dedupe|global|publish|pack)$/
// Words that only start the command after them.
const WRAPPER = /^(npx|bunx|pnpx|exec|run|dlx|x|bundle|uvx?|poetry|pipenv|php|python[\d.]*|node|ruby|bash|sh|zsh|time|nice|sudo|env|command|timeout|gtimeout|-m)$/
const KEYWORD = /^(if|then|elif|else|do|while|until|!|\{|\})$/
const CHECK_SCRIPT = /^(?:[\w.-]*[._-])?(tests?|suites?|lint|verify|checks?)(?:[._-][\w.-]*)?\.(?:sh|mjs|cjs|js|ts|py|rb|php)$/i
const MAX_WORD = 200

// Line by line, so that it stays fast on a long script.
function withoutHeredocs(command) {
  let tag = null
  return command.split('\n').filter((line) => {
    if (tag !== null) {
      if (line.trim() === tag) { tag = null }
      return false
    }
    tag = /(?<!<)<<-?\s*(['"]?)([A-Za-z_]\w*)\1/.exec(line)?.[2] ?? null
    return true
  }).join('\n')
}

// The commands of a shell line as word lists. Here-documents and quoted text
// are left out, because both can hold words that are not run; the command
// given to `sh -c` is run, so it stays.
function segments(command) {
  return withoutHeredocs(String(command).replace(/\\\r?\n/g, ' '))
    .replace(/\b(?:ba|z|da|k)?sh\s+(?:-\w+\s+){0,3}-\w*c\s+(?:'([^']*)'|"((?:\\.|[^"\\])*)")/g, (_, single, double) => `; ${single ?? double} ;`)
    .replace(/'[^']*'|"(?:\\.|[^"\\])*"/g, (q) => (/\s/.test(q) ? 'Q' : q.slice(1, -1)))
    .split(/&&|\|\||\$?\(|[;|\n&)`]/)
    .map((part) => {
      const words = part.trim().split(/\s+/).filter(Boolean)
      const loops = words.findIndex((w) => !KEYWORD.test(w))
      return loops > 0 ? words.slice(loops) : words
    })
    .filter((words) => words.length)
}

const nameOf = (word) => (word.length > MAX_WORD ? '' : word.replace(/^.*\//, ''))

// The words after a runner or tool, without options and their values.
function operands(words) {
  const out = []
  for (let i = 0; i < words.length; i++) {
    if (TAKES_VALUE.test(words[i])) { i++ } else if (!words[i].startsWith('-')) { out.push(words[i]) }
  }
  return out
}

function toolCheck(word, rest) {
  return NO_CHECK.test(operands(rest)[0] ?? '') ? null : { check: word }
}

function checkIn(words) {
  let i = 0
  while (i < words.length && /^\w+=/.test(words[i])) { i++ }
  // In a container the options and the service name come first.
  if (/^(docker|docker-compose|podman|kubectl)$/.test(words[i] ?? '')) {
    const exec = words.findIndex((w) => w === 'exec' || w === 'run')
    const starts = (w) => CHECK_TOOLS.has(w) || ONE_TASK.has(w) || MANY_TASKS.has(w) || WRAPPER.test(w) || CHECK_SCRIPT.test(w)
    const j = exec < 0 ? -1 : words.findIndex((w, k) => k > exec && !w.startsWith('-') && starts(nameOf(w)))
    return j < 0 ? null : checkIn(words.slice(j))
  }
  for (; i < words.length; i++) {
    const word = nameOf(words[i])
    const rest = words.slice(i + 1)
    if (CHECK_TOOLS.has(word)) { return toolCheck(word, rest) }
    if (ONE_TASK.has(word) || MANY_TASKS.has(word)) {
      const tasks = operands(rest).filter((w) => !BEFORE_TASK.test(w))
      if (!tasks.length || NO_CHECK.test(tasks[0])) { return null }
      const tool = nameOf(tasks[0])
      // `pnpm exec vitest run`: the tool after the runner wins.
      if (CHECK_TOOLS.has(tool)) { return toolCheck(tool, tasks.slice(1)) }
      const task = (MANY_TASKS.has(word) ? tasks : tasks.slice(0, 1)).map((w) => TASK.exec(w)?.[1]).find(Boolean)
      return task ? { check: `${word} ${task.toLowerCase()}` } : null
    }
    if (CHECK_SCRIPT.test(word)) { return { check: 'test script', script: word } }
    // A wrapper, its option, or the number `timeout` takes.
    if (!(WRAPPER.test(word) || word.startsWith('-') || /^\d+[smh]?$/.test(word))) { return null }
  }
  return null
}

const MIN_SLEEP_S = 5
function waitIn(words) {
  const text = words.join(' ')
  const sleep = /(?:^|\s)sleep\s+(\d+(?:\.\d+)?)([smh]?)/.exec(text)
  if (sleep) { return Number(sleep[1]) * { '': 1, s: 1, m: 60, h: 3600 }[sleep[2]] >= MIN_SLEEP_S }
  return /^gh .*(\s--watch\b|^gh run watch\b)/.test(text) || /^gh run watch\b/.test(text) || /^tail\s+(.*\s)?-\w*[fF]/.test(text)
}

// { check: <name> } for a command that runs a check (the first one it runs),
// { wait: true } for one that waits, else {}. The check wins: `npm run dev &
// sleep 8; npm test` waits only for its server. A check that is a script of the project also has `script`, its file name, which may be a
// detail of the project: metrics records leave it out.
export function commandKind(command) {
  if (typeof command !== 'string') { return {} }
  const parts = segments(command)
  for (const words of parts) {
    const check = checkIn(words)
    if (check) { return check }
  }
  // A loop around a short sleep polls too.
  if (parts.some(waitIn) || (/\b(?:while|until|for)\b/.test(command) && parts.some((w) => w[0] === 'sleep'))) { return { wait: true } }
  return {}
}

// True when the command records or publishes work with git.
export function commitsWork(command) {
  return typeof command === 'string' && segments(command).some((words) => words[0] === 'git' && words.slice(1, 4).some((w) => w === 'commit' || w === 'push'))
}

function isWait(call) {
  if (call.name === 'TaskOutput' || call.name === 'BashOutput') { return true }
  return call.name === 'Bash' && !call.background && (call.kind ?? commandKind(call.input.command)).wait === true
}

// ───────────────────────── patterns ─────────────────────────

// Runs of a check that took at least minMs, by check name.
export function slowChecks(calls, minMs) {
  const out = new Map()
  for (const c of calls) {
    if (c.name !== 'Bash' || c.runMs === null || c.runMs < minMs) { continue }
    const { check, script } = c.kind ?? commandKind(c.input.command)
    const name = script ?? check
    if (!name) { continue }
    if (!out.has(name)) { out.set(name, []) }
    out.get(name).push(c)
  }
  return out
}

// Turns in which every call only waited. Each one reads the whole context
// again to learn that nothing has happened yet.
export function waitingTurns(turns, calls) {
  const byTurn = new Map()
  for (const c of calls) {
    if (!byTurn.has(c.turn)) { byTurn.set(c.turn, []) }
    byTurn.get(c.turn).push(c)
  }
  return [...byTurn].filter(([id, list]) => turns.has(id) && list.every(isWait)).map(([id, list]) => ({ ...turns.get(id), calls: list }))
}

// How far the context grew above its first turn. A forked agent starts with
// its parent's context, which is not its own doing.
export function contextGrowth(turns) {
  const sizes = [...turns.values()].map((t) => t.context).filter((n) => n > 0)
  if (!sizes.length) { return { first: 0, peak: 0, growth: 0 } }
  const peak = sizes.reduce((a, b) => Math.max(a, b))
  return { first: sizes[0], peak, growth: peak - sizes[0] }
}
