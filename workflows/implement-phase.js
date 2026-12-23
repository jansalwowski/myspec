export const meta = {
  name: 'implement-phase',
  description: 'myspec feature-implement workflow mode: the per-task loop for one plan phase (implement, independent verify, optional project check lenses and standards check, up to two fix rounds)',
  whenToUse: 'Started only by /myspec:feature-implement in workflow mode, with the phase payload in args (skills/feature-implement/workflow-args.md). If invoked with no args, do not call Workflow: tell the user to run /myspec:feature-implement, which builds the payload.',
  phases: [
    { title: 'Implement', detail: 'one implementer per task, at the tier the controller chose' },
    { title: 'Verify', detail: 'an independent agent runs the task Verify command and scoped checks and collects the diff' },
    { title: 'Check', detail: 'any project check lenses, and the standards and spec-contract check when it is turned on; every serious finding re-judged on the mid tier' },
    { title: 'Fix', detail: 'at most two fix rounds, the second one tier up' },
  ],
}

// The controller keeps every gate: PHASE_BASE, checkbox flips, task
// worktrees, the barrier, the phase review and its fix loop, the Execution
// Log, probes and rulings. This script flips no checkbox and asks nobody
// anything; it returns one structured result per task.

const MAX_FIX_ROUNDS = 2
const TIERS = ['cheap', 'mid', 'premium']
const STATUSES = ['DONE', 'DONE_WITH_CONCERNS', 'OPEN_FINDINGS', 'BLOCKED', 'NEEDS_CONTEXT']

const IMPL_SCHEMA = {
  type: 'object',
  required: ['status', 'summary'],
  properties: {
    status: { type: 'string', enum: ['DONE', 'DONE_WITH_CONCERNS', 'BLOCKED', 'NEEDS_CONTEXT'] },
    summary: { type: 'string', description: 'what you implemented, or attempted if blocked' },
    testsWritten: { type: 'array', items: { type: 'string' }, description: 'each test and the behavior it pins down' },
    checksRun: {
      type: 'array',
      items: { type: 'object', required: ['command', 'result'], properties: { command: { type: 'string' }, result: { type: 'string' } } },
      description: 'each exact command you ran and its observed result; empty when you ran none',
    },
    filesChanged: { type: 'array', items: { type: 'string' } },
    concerns: { type: 'array', items: { type: 'string' }, description: 'doubts, or what you need (BLOCKED / NEEDS_CONTEXT)' },
    decisions: {
      type: 'array',
      description: 'each default chosen, requirement interpreted, edge case left out, or scope cut the task text did not dictate; empty when none',
      items: { type: 'object', required: ['what', 'why'], properties: { what: { type: 'string' }, why: { type: 'string' } } },
    },
  },
}

const VERIFY_SCHEMA = {
  type: 'object',
  required: ['baseValid', 'head', 'commits', 'changedFiles', 'dirty', 'checks'],
  properties: {
    baseValid: { type: 'boolean', description: 'false when the base is not a commit (the diff helper exited 2)' },
    head: { type: 'string', description: 'git rev-parse HEAD in the work directory' },
    commits: { type: 'array', items: { type: 'string' }, description: 'git log --format=%H base..HEAD' },
    changedFiles: { type: 'array', items: { type: 'string' }, description: 'git diff --name-only base..HEAD, repo-relative' },
    dirty: { type: 'array', items: { type: 'string' }, description: 'git status --porcelain --untracked-files=all lines' },
    diffPath: { type: 'string', description: 'absolute path of the diff package you wrote' },
    checks: {
      type: 'array',
      items: {
        type: 'object',
        required: ['command', 'ran'],
        properties: {
          command: { type: 'string' },
          ran: { type: 'boolean', description: 'false when the command could not run (denied, tool missing)' },
          exitCode: { type: ['integer', 'null'] },
          outputTail: { type: 'string', description: 'last lines of its output, or why it did not run' },
        },
      },
    },
  },
}

const CHECK_SCHEMA = {
  type: 'object',
  required: ['findings'],
  properties: {
    findings: {
      type: 'array',
      items: {
        type: 'object',
        required: ['file', 'rule', 'claim', 'severity'],
        properties: {
          file: { type: 'string' },
          line: { type: ['integer', 'null'] },
          rule: { type: 'string', description: 'the spec-contract quote or standards rule it breaks, verbatim, with its source' },
          claim: { type: 'string', description: 'what the diff does that breaks it' },
          severity: { type: 'string', enum: ['critical', 'important', 'minor'] },
        },
      },
    },
  },
}

const VERDICT_SCHEMA = {
  type: 'object',
  required: ['upheld', 'reason'],
  properties: {
    upheld: { type: 'boolean' },
    reason: { type: 'string', description: 'one or two sentences citing the code you read' },
  },
}

// ---- argument validation (plain code) -------------------------------------

let a = args
if (typeof a === 'string') {
  try { a = JSON.parse(a) } catch { a = null }
}
if (a == null || typeof a !== 'object' || Object.keys(a).length === 0) {
  log('implement-phase was started without a phase payload -- nothing was dispatched')
  return {
    started: false,
    reason: 'no-args',
    next: 'This workflow is started by /myspec:feature-implement in workflow mode, which builds the phase payload. Tell the user to run /myspec:feature-implement; do not re-invoke this workflow by hand.',
  }
}

function invalid(reason) {
  log('implement-phase: ' + reason + ' -- nothing was dispatched')
  return {
    started: false,
    reason: 'bad-args',
    detail: reason,
    next: 'Fix the payload as skills/feature-implement/workflow-args.md describes and start the workflow again, or run this phase in controller mode.',
  }
}

const models = a.models || {}
for (const t of TIERS) {
  if (typeof models[t] !== 'string' || !models[t].trim()) return invalid('models.' + t + ' is missing: name a concrete model for every tier')
}
if (typeof a.feature !== 'string' || !a.feature.trim()) return invalid('feature must name the feature directory')
if (!(typeof a.phase === 'number' && Number.isFinite(a.phase)) && !(typeof a.phase === 'string' && a.phase.trim())) return invalid('phase must be the phase number')
if (typeof a.planPath !== 'string' || !a.planPath.trim()) return invalid('planPath must be the plan\'s repo-relative path')
if (a.mode !== 'sequential' && a.mode !== 'parallel') return invalid('mode must be "sequential" or "parallel"')
if (typeof a.phaseBase !== 'string' || !/^[0-9a-f]{7,64}$/.test(a.phaseBase)) return invalid('phaseBase must be the recorded PHASE_BASE sha')
if (typeof a.stateDir !== 'string' || !a.stateDir.startsWith('/')) return invalid('stateDir must be an absolute path')
if (!Array.isArray(a.tasks) || a.tasks.length === 0) return invalid('tasks must be a non-empty array')
if (a.checkStage !== undefined && typeof a.checkStage !== 'boolean') return invalid('checkStage must be true or false')
if (a.lenses !== undefined && !Array.isArray(a.lenses)) return invalid('lenses must be a list of agent types')
// Each lens logs as its own stage, lens-<agent name> (implement-state.sh
// finding splits a pair on its first colon, so the plugin prefix goes unless
// two plugins share an agent name). A lens holds no gate, so a bad entry is
// skipped and named, never a reason to drop the phase.
function stageName(text) {
  return 'lens-' + text.toLowerCase().replace(/[^a-z0-9-]+/g, '-').replace(/^-+|-+$/g, '')
}
const lenses = []
const skippedLenses = []
for (const type of a.lenses || []) {
  const shown = JSON.stringify(type)
  if (typeof type !== 'string' || !/^[A-Za-z0-9_.-]+(:[A-Za-z0-9_.-]+)*$/.test(type)) { skippedLenses.push('check lens ' + shown + ' skipped: not an agent type'); continue }
  // A duplicate is the same agent type; a shared stage name is not.
  if (lenses.some((l) => l.type === type)) { skippedLenses.push('check lens ' + shown + ' skipped: listed twice'); continue }
  const base = stageName(type.split(':').pop())
  if (base === 'lens-') { skippedLenses.push('check lens ' + shown + ' skipped: no usable agent name'); continue }
  const taken = (s) => lenses.some((l) => l.stage === s)
  let stage = taken(base) ? stageName(type) : base
  for (let n = 2; taken(stage); n++) stage = base + '-' + n
  lenses.push({ type, stage })
}
skippedLenses.forEach((s) => log(s))
for (const t of a.tasks) {
  if (t == null || typeof t !== 'object') return invalid('every task must be an object')
  if (t.id == null || String(t.id).trim() === '') return invalid('a task has no id')
  if (!TIERS.includes(t.tier)) return invalid('task ' + t.id + ': tier must be cheap, mid or premium')
  if (typeof t.workdir !== 'string' || !t.workdir.startsWith('/')) return invalid('task ' + t.id + ': workdir must be an absolute path')
  if (typeof t.implementerPrompt !== 'string' || !t.implementerPrompt.trim()) return invalid('task ' + t.id + ': implementerPrompt is empty')
  if (!Array.isArray(t.files)) return invalid('task ' + t.id + ': files must list the task Files paths')
  if (typeof t.verifyCommand !== 'string' || !t.verifyCommand.trim()) return invalid('task ' + t.id + ': verifyCommand must be the task\'s Verify at phase review command')
}

const planPath = a.planPath
const standards = Array.isArray(a.standards) ? a.standards.filter((s) => typeof s === 'string' && s.trim()) : []
const reviewDiff = typeof a.reviewDiff === 'string' && a.reviewDiff.trim() ? a.reviewDiff.trim() : null
// Off unless asked for: in #591 the check caught nothing that the phase
// review misses once that review is given the standards files
// (workflow-args.md, "The check stage").
const checkStage = a.checkStage === true

// ---- helpers (plain code) -------------------------------------------------

function tierUp(tier) {
  const i = TIERS.indexOf(tier)
  return TIERS[Math.min(i + 1, TIERS.length - 1)]
}

function norm(p) {
  return String(p == null ? '' : p).trim().replace(/^\.\//, '').replace(/\/+$/, '')
}

function allowed(file, task) {
  const f = norm(file)
  if (planPath && f === norm(planPath)) return true
  return task.files.some((p) => {
    const n = norm(p)
    return n !== '' && (f === n || f.startsWith(n + '/'))
  })
}

// The porcelain path is everything after the two status columns and a space;
// a rename shows as "old -> new".
function porcelainPath(line) {
  const rest = String(line).slice(3)
  const arrow = rest.indexOf(' -> ')
  return norm(arrow >= 0 ? rest.slice(arrow + 4) : rest)
}

// Touch-only, missing-commit and dirty-tree checks: facts, never re-judged.
function plainFindings(task, v) {
  const out = []
  if (!v.baseValid) {
    out.push({ kind: 'base', file: '', claim: 'the task base is not a commit; no diff could be built' })
    return out
  }
  if (v.commits.length === 0) {
    out.push({ kind: 'commit', file: '', claim: 'no commit since the task base: the work is uncommitted or missing' })
  }
  for (const f of v.changedFiles) {
    if (!allowed(f, task)) out.push({ kind: 'scope', file: norm(f), claim: 'changed a file outside the task Files list' })
  }
  for (const line of v.dirty) {
    const p = porcelainPath(line)
    if (p && !(planPath && p === norm(planPath))) out.push({ kind: 'dirty', file: p, claim: 'left uncommitted: ' + String(line).trim() })
  }
  return out
}

function checkFindings(v) {
  return v.checks
    .filter((c) => c.ran && c.exitCode !== 0)
    .map((c) => ({ kind: 'check', file: '', claim: '`' + c.command + '` exited ' + c.exitCode + (c.outputTail ? ':\n' + c.outputTail : '') }))
}

function notChecked(v) {
  return v.checks.filter((c) => !c.ran).map((c) => c.command + (c.outputTail ? ' -- ' + c.outputTail : ''))
}

// A check the implementer reports having run that the verify agent did not
// run itself is a claim without evidence.
function notEvidenced(impl, v) {
  const ran = new Set(v.checks.filter((c) => c.ran).map((c) => c.command.trim()))
  return (impl.checksRun || []).filter((c) => !ran.has(String(c.command).trim())).map((c) => c.command + ' -> ' + c.result)
}

function findingLine(f) {
  const where = f.file ? f.file + (f.line ? ':' + f.line : '') + ' ' : ''
  return '- [' + (f.lens || f.kind) + '] ' + where + f.claim + (f.rule ? '\n  rule: ' + f.rule : '')
}

// Earlier decisions ride in the fix history so a fresh fix round does not
// silently pick the opposite choice.
function decisionsNote(r) {
  const d = r.decisions || []
  return d.length ? '; decisions: ' + d.map((x) => x.what + ' (' + x.why + ')').join('; ') : ''
}

const IMPL_TAIL = '\n\nReturn your report as the structured result: status, summary, testsWritten, checksRun (exact commands and observed results), filesChanged, concerns, decisions. Commit your work as the task says before you return.'

function verifyPrompt(task, base, round) {
  const diffPath = a.stateDir + '/phase-' + a.phase + '-task-' + task.id + '-r' + round + '.diff'
  const cmds = [task.verifyCommand].concat(task.scopedChecks || []).filter((c) => typeof c === 'string' && c.trim() && c.trim() !== 'none')
  const diffStep = reviewDiff
    ? '`' + reviewDiff + ' ' + base + ' ' + diffPath + '` -- exit 2 means the base is not a commit: set baseValid false.'
    : '`git diff -U10 ' + base + '..HEAD > ' + diffPath + '` -- if `git rev-parse --verify ' + base + '^{commit}` fails, set baseValid false.'
  return [
    'You verify Task ' + task.id + (task.name ? ' (' + task.name + ')' : '') + '. You did not write it; its implementer\'s report is not evidence.',
    'Work in ' + task.workdir + ' (cd there first). Never edit a file, commit, stage, or change the index, HEAD or a branch.',
    '',
    'Collect, in that directory:',
    '1. head: `git rev-parse HEAD`',
    '2. commits: `git log --format=%H ' + base + '..HEAD`',
    '3. changedFiles: `git diff --name-only ' + base + '..HEAD`',
    '4. dirty: `git status --porcelain --untracked-files=all`, one entry per line',
    '5. diffPath: run ' + diffStep,
    '6. checks: run each command below as written, one at a time, and record its exit code and the last 40 lines of output. A command you cannot run (denied, missing tool) gets ran false and the reason as outputTail. Never change a command to make it pass.',
    cmds.length ? cmds.map((c) => '   - `' + c + '`').join('\n') : '   (none)',
  ].join('\n')
}

function checkPrompt(task, v) {
  return [
    'Check the diff of Task ' + task.id + ' at ' + v.diffPath + ' (work directory ' + task.workdir + '). Read it once; read code outside it only to confirm a specific finding. Do not edit anything.',
    '',
    'Report a finding only where the diff breaks one of these, citing it verbatim:',
    '(a) the task Spec contract:',
    task.specContract ? task.specContract : '(none given)',
    '(b) the project standards in: ' + (standards.length ? standards.join(', ') : '(none given: skip b)'),
    '',
    'Severity: critical = broken behavior, data loss, security; important = a missed contract line or a stated standard broken in a way you would block a merge over; minor = everything else. Do not report preferences no cited rule states. No finding is a valid answer.',
  ].join('\n')
}

// A lens is a project agent: its own file says what it looks for. The prompt
// hands it what the built-in check gets, plus the rules it raised in earlier
// rounds, so one defect keeps one rule text and counts once (noteClaim).
function lensPrompt(task, v, earlier) {
  const lines = [
    'Review the diff of Task ' + task.id + (task.name ? ' (' + task.name + ')' : '') + ' at ' + v.diffPath + ' (work directory ' + task.workdir + ') through your own review lens. Read it once; read code outside it only to confirm a specific finding. Do not edit anything, and do not run tests: the verify agent already ran the task checks.',
    '',
    'The task Spec contract:',
    task.specContract ? task.specContract : '(none given)',
    'The project standards: ' + (standards.length ? standards.join(', ') : '(none given)'),
    '',
    'Report a finding only for a line the diff adds or changes. In rule, cite the project rule it breaks verbatim with its source, or the concrete failing scenario when no written rule covers it.',
  ]
  if (earlier.length) lines.push('You raised these rules on this task before. When the same defect is still there, copy its rule text exactly:', ...earlier.map((r) => '- ' + r))
  lines.push('Severity: critical = broken behavior, data loss, security; important = something you would block a merge over; minor = everything else. No finding is a valid answer.')
  return lines.join('\n')
}

function rejudgePrompt(task, v, f) {
  return [
    'A ' + (f.lens ? 'review lens (' + f.lens + ')' : 'cheaper checker') + ' claims Task ' + task.id + ' breaks a rule. Decide whether the claim is real. Read the diff at ' + v.diffPath + ' and the code it cites in ' + task.workdir + '. Do not edit anything.',
    '',
    'Claim: ' + (f.file ? f.file + (f.line ? ':' + f.line : '') + ' -- ' : '') + f.claim,
    'Rule cited: ' + f.rule,
    '',
    f.lens
      ? 'Uphold it only when the code does what the claim says, and either the cited rule, read literally, forbids it or the cited scenario really fails in this code. Otherwise, or when you cannot tell, upheld is false.'
      : 'Uphold it only when the code does what the claim says and the cited rule, read literally, forbids it. When either is not so, or you cannot tell, upheld is false.',
  ].join('\n')
}

function fixPrompt(task, open, history, round) {
  const framing = round === 1
    ? 'The checks below failed after you implemented this task. Fix each one.'
    : 'A prior implementer attempted this fix ' + (round - 1) + ' time(s); you own it now. Read the current code yourself.'
  return [
    task.implementerPrompt,
    '',
    '## Open Findings',
    '',
    framing,
    open.map(findingLine).join('\n'),
    '',
    '## Earlier Rounds',
    '',
    history.length ? history.join('\n') : 'none',
    '',
    'A finding about a rule is fixed everywhere the rule is stated or applied, not only at the cited line. Never weaken a test or a check to make it pass. Commit the fix as the task says.',
  ].join('\n') + IMPL_TAIL
}

// ---- check-stage stats (plain code) ---------------------------------------

// One entry per distinct finding (file + rule), so a finding raised again
// in every fix round counts once. Its outcome is the best verdict it ever
// got: upheld over rejected over unjudged; minor stays minor.
const OUTCOME_RANK = { minor: 0, unjudged: 1, rejected: 2, upheld: 3 }

function newCheckLog() {
  return { runs: 0, seen: new Map(), severity: new Map(), verify: new Set(), rules: new Set() }
}

function noteClaim(check, f, outcome) {
  if (f.rule) check.rules.add(String(f.rule).trim())
  const key = norm(f.file) + '|' + String(f.rule || f.claim || '').trim()
  const prev = check.seen.get(key)
  if (!prev || OUTCOME_RANK[outcome] > OUTCOME_RANK[prev]) {
    check.seen.set(key, outcome)
    check.severity.set(key, f.severity)
  }
}

// A verify finding, keyed so the same failing command (its backticked text,
// not the exit code or output) or stray file counts once over the rounds.
function noteVerify(check, f) {
  const claim = String(f.claim)
  check.verify.add(f.kind + '|' + f.file + '|' + (f.kind === 'check' ? claim.slice(0, claim.indexOf('` exited') + 1) : ''))
}

// Which stage raised each distinct finding (#591), fixed ones included, as
// the stage:severity pairs `implement-state.sh finding` takes. A verify
// finding blocks like an Important one; a check or lens claim carries its
// severity when upheld, else the re-judge's outcome. Each lens is its own
// stage (#675), so its catches are measured apart from the built-in check.
function claimPairs(stage, log) {
  return Array.from(log.seen, ([key, outcome]) => stage + ':' + (outcome === 'upheld' ? log.severity.get(key) : outcome))
}

function raisedOf(check, lensLogs) {
  const out = Array.from(check.verify, () => 'verify:important').concat(claimPairs('check', check))
  for (const l of lenses) out.push(...claimPairs(l.stage, lensLogs[l.stage]))
  return out
}

function statsOf(log) {
  const s = { runs: log.runs, claims: log.seen.size, minor: 0, upheld: 0, rejected: 0, unjudged: 0 }
  for (const outcome of log.seen.values()) s[outcome]++
  return s
}

// null when the stage was off. runs counts the check agents that returned:
// 0 means the stage was on but never ran on this task, which is not the
// same as running and finding nothing.
function checkStatsOf(check) {
  return checkStage ? statsOf(check) : null
}

// A missing lens is named in the log once per run, not once per task.
const reportedLenses = new Set()

function newLensLogs() {
  return Object.fromEntries(lenses.map((l) => [l.stage, newCheckLog()]))
}

function lensStatsOf(lensLogs) {
  return Object.fromEntries(lenses.map((l) => [l.stage, statsOf(lensLogs[l.stage])]))
}

// ---- the per-task loop ----------------------------------------------------

async function runTask(task, base) {
  const id = String(task.id)
  const result = {
    id,
    status: 'DONE',
    rounds: 0,
    head: null,
    commits: [],
    changedFiles: [],
    findings: [],
    notChecked: skippedLenses.slice(),
    deferredMinors: [],
    notEvidenced: [],
    concerns: [],
    decisions: [],
    summary: '',
    checkStats: null,
    lensStats: {},
    raised: [],
  }
  // What the check stage and each lens did, so the controller can log
  // whether they earn their agents. Set on every return path.
  const check = newCheckLog()
  const lensLogs = newLensLogs()
  try {
    return await taskLoop(task, base, id, result, check, lensLogs)
  } finally {
    result.checkStats = checkStatsOf(check)
    result.lensStats = lensStatsOf(lensLogs)
    result.raised = raisedOf(check, lensLogs)
  }
}

async function taskLoop(task, base, id, result, check, lensLogs) {

  const impl = await agent(task.implementerPrompt + IMPL_TAIL, {
    label: 'implement ' + id, phase: 'Implement', model: models[task.tier], schema: IMPL_SCHEMA,
  })
  if (!impl) {
    result.status = 'BLOCKED'
    result.concerns = ['the implementer returned no report']
    return result
  }
  result.summary = impl.summary
  result.concerns = impl.concerns || []
  result.decisions = impl.decisions || []
  if (impl.status === 'BLOCKED' || impl.status === 'NEEDS_CONTEXT') {
    result.status = impl.status
    return result
  }

  let lastImpl = impl
  // What each lens reported in the round it last ran: its deferred minors
  // and its notChecked line.
  const lensKept = {}
  const history = decisionsNote(impl) ? ['Implementation' + decisionsNote(impl)] : []
  for (let round = 0; ; round++) {
    const v = await agent(verifyPrompt(task, base, round), {
      label: 'verify ' + id + (round ? ' r' + round : ''), phase: 'Verify', model: models.cheap, schema: VERIFY_SCHEMA,
    })
    if (!v) {
      result.status = 'DONE_WITH_CONCERNS'
      result.notChecked.push('the verify agent returned nothing: no check ran on this task')
      return result
    }
    result.head = v.head
    result.commits = v.commits
    result.changedFiles = v.changedFiles
    result.notChecked = skippedLenses.concat(notChecked(v))
    result.notEvidenced = notEvidenced(lastImpl, v)

    const open = plainFindings(task, v).concat(checkFindings(v))
    open.forEach((f) => noteVerify(check, f))
    // The built-in check and every lens read the same diff at once; each
    // keeps its own log, and every serious claim meets the same re-judge.
    // A lens runs until it has been tried once (round 0 may have had no
    // diff). After that, a fix round reruns only the lenses with an upheld
    // finding (#685): the phase review reads the whole phase diff after the
    // loop, so a defect a fix brings into a quiet lens's area is still read
    // once. A lens left out keeps what it reported last: its minors and its
    // notChecked lines.
    const rerun = (l) => !lensKept[l.stage] || Array.from(lensLogs[l.stage].seen.values()).includes('upheld')
    const sources = (checkStage ? [{ stage: 'check', log: check }] : [])
      .concat(lenses.filter(rerun).map((l) => ({ stage: l.stage, type: l.type, log: lensLogs[l.stage] })))
    const kept = lenses.filter((l) => !rerun(l)).map((l) => lensKept[l.stage])
    kept.forEach((k) => result.notChecked.push(...k.notChecked))
    if (sources.length && v.baseValid && v.diffPath) {
      const suffix = id + (round ? ' r' + round : '')
      // A lens that throws (an agent type that is not installed) is a lens
      // that returned nothing. The built-in check keeps its old failure
      // mode: its error is raised again below, as it was before lenses.
      const answers = await parallel(sources.map((s) => () => (s.type
        ? agent(lensPrompt(task, v, Array.from(s.log.rules)), { label: s.stage + ' ' + suffix, phase: 'Check', agentType: s.type, schema: CHECK_SCHEMA }).then((r) => ({ r }), () => ({ r: null }))
        : agent(checkPrompt(task, v), { label: 'check ' + suffix, phase: 'Check', model: models.cheap, schema: CHECK_SCHEMA }).then((r) => ({ r }), (e) => ({ error: e })))))
      const failed = answers.find((x) => x && x.error)
      if (failed) throw failed.error
      result.deferredMinors = kept.flatMap((k) => k.minors)
      const serious = []
      sources.forEach((s, i) => {
        const answer = answers[i] && answers[i].r
        const keep = s.type ? (lensKept[s.stage] = { minors: [], notChecked: [] }) : null
        if (!answer) {
          const what = s.type ? 'check lens ' + s.type + ' returned nothing (is the agent type installed?)' : 'the standards and spec-contract check returned nothing'
          result.notChecked.push(what)
          if (keep) keep.notChecked.push(what)
          if (s.type && !reportedLenses.has(s.type)) {
            reportedLenses.add(s.type)
            log(what)
          }
          return
        }
        s.log.runs++
        const lens = s.type ? s.stage : undefined
        for (const f of answer.findings) {
          if (f.severity === 'minor') {
            noteClaim(s.log, f, 'minor')
            const minor = (lens ? '[' + lens + '] ' : '') + (f.file ? f.file + (f.line ? ':' + f.line : '') + ' ' : '') + f.claim
            result.deferredMinors.push(minor)
            if (keep) keep.minors.push(minor)
          } else {
            serious.push({ f: lens ? { ...f, lens } : f, log: s.log })
          }
        }
      })
      const verdicts = await parallel(serious.map(({ f }) => () => agent(rejudgePrompt(task, v, f), {
        label: 'rejudge ' + (f.lens ? f.lens + ' ' : '') + id, phase: 'Check', model: models.mid, schema: VERDICT_SCHEMA,
      })))
      serious.forEach(({ f, log: claimLog }, i) => {
        const verdict = verdicts[i]
        // A judge that returned nothing upholds nothing, but the claim is
        // kept visible for the phase reviewer.
        if (verdict && verdict.upheld) {
          noteClaim(claimLog, f, 'upheld')
          open.push({ kind: f.lens ? 'lens' : 'contract', lens: f.lens, file: f.file, line: f.line, rule: f.rule, claim: f.claim })
        } else if (verdict) {
          noteClaim(claimLog, f, 'rejected')
        } else {
          noteClaim(claimLog, f, 'unjudged')
          const what = 're-judge returned nothing for: ' + f.claim
          result.notChecked.push(what)
          if (f.lens) lensKept[f.lens].notChecked.push(what)
        }
      })
    }

    result.findings = open
    if (open.length === 0) {
      result.status = lastImpl.status === 'DONE_WITH_CONCERNS' || result.concerns.length ? 'DONE_WITH_CONCERNS' : 'DONE'
      return result
    }
    if (round >= MAX_FIX_ROUNDS) {
      result.status = 'OPEN_FINDINGS'
      log('Task ' + id + ': ' + open.length + ' finding(s) still open after ' + MAX_FIX_ROUNDS + ' fix rounds -- handed to the phase review')
      return result
    }

    const next = round + 1
    const tier = next === MAX_FIX_ROUNDS ? tierUp(task.tier) : task.tier
    const fix = await agent(fixPrompt(task, open, history, next), {
      label: 'fix ' + id + ' r' + next, phase: 'Fix', model: models[tier], schema: IMPL_SCHEMA,
    })
    result.rounds = next
    if (!fix) {
      result.status = 'OPEN_FINDINGS'
      result.concerns.push('fix round ' + next + ' returned no report')
      return result
    }
    result.concerns = result.concerns.concat(fix.concerns || [])
    result.decisions = result.decisions.concat(fix.decisions || [])
    if (fix.status === 'BLOCKED' || fix.status === 'NEEDS_CONTEXT') {
      result.status = fix.status
      return result
    }
    history.push('Round ' + next + ' (' + tier + '): ' + open.length + ' finding(s) sent; implementer reported: ' + fix.summary + decisionsNote(fix))
    lastImpl = fix
  }
}

// ---- run the phase ----------------------------------------------------------

const results = []
const notRun = []

if (a.mode === 'parallel') {
  // Each parallel task works in its own controller-made worktree, forked
  // from PHASE_BASE, so each diffs from PHASE_BASE.
  const out = await parallel(a.tasks.map((t) => () => runTask(t, a.phaseBase)))
  out.forEach((r, i) => {
    results.push(r || { id: String(a.tasks[i].id), status: 'BLOCKED', rounds: 0, findings: [], notChecked: [], deferredMinors: [], notEvidenced: [], concerns: ['the task loop failed'], decisions: [], checkStats: checkStatsOf(newCheckLog()), lensStats: lensStatsOf(newLensLogs()), raised: [] })
  })
} else {
  // Sequential tasks share one checkout: each diffs from the head the
  // previous task's verify saw.
  let base = a.phaseBase
  for (let i = 0; i < a.tasks.length; i++) {
    const r = await runTask(a.tasks[i], base)
    results.push(r)
    if (r.status === 'BLOCKED' || r.status === 'NEEDS_CONTEXT') {
      for (const rest of a.tasks.slice(i + 1)) notRun.push(String(rest.id))
      if (notRun.length) log('Task ' + r.id + ' is ' + r.status + ' -- tasks ' + notRun.join(', ') + ' were not started')
      break
    }
    if (r.head) base = r.head
  }
}

for (const r of results) {
  if (!STATUSES.includes(r.status)) r.status = 'BLOCKED'
}

return { started: true, phase: a.phase, mode: a.mode, checkStage, tasks: results, notRun }
