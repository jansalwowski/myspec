// Runs workflows/implement-phase.js against a stub Workflow runtime (#247).
// The real runtime is Claude Code's Workflow tool, which no test can start;
// the stub supplies the same globals (args, agent, parallel, phase, log) and
// answers each agent() call from a scripted queue keyed by its label prefix.
//
// Usage: node scripts/tests/workflow-implement-phase.test.mjs [path-to-script]

import { readFileSync } from 'node:fs'
import { dirname, resolve } from 'node:path'
import { fileURLToPath } from 'node:url'

const here = dirname(fileURLToPath(import.meta.url))
const scriptPath = process.argv[2] || resolve(here, '../../workflows/implement-phase.js')
const source = readFileSync(scriptPath, 'utf8')

const AsyncFunction = Object.getPrototypeOf(async function () {}).constructor
// The runtime evaluates `export const meta` as a declaration; a function body
// cannot hold an export, so the stub drops the keyword.
const body = source.replace(/^export\s+const\s+meta\b/m, 'const meta')
const compiled = new AsyncFunction('args', 'agent', 'parallel', 'pipeline', 'phase', 'log', 'budget', 'workflow', body)

let pass = 0
let fail = 0
function check(name, cond, detail) {
  if (cond) { pass++; console.log('ok   ' + name) } else { fail++; console.log('FAIL ' + name + (detail ? ' -- ' + detail : '')) }
}

// script: { 'implement 1': [resp, ...], 'verify 1': [...], ... } -- each call
// with a label starting with the key shifts the next response. A response may
// be a function of the call (prompt, opts).
async function run(args, script) {
  const calls = []
  const logs = []
  const queues = Object.fromEntries(Object.entries(script).map(([k, v]) => [k, v.slice()]))
  const agent = async (prompt, opts = {}) => {
    calls.push({ prompt, ...opts })
    if (/Date\.now|Math\.random/.test(prompt)) throw new Error('nondeterminism leaked into a prompt')
    const key = Object.keys(queues).filter((k) => (opts.label || '').startsWith(k)).sort((x, y) => y.length - x.length)[0]
    if (!key || queues[key].length === 0) throw new Error('unscripted agent call: ' + opts.label)
    const r = queues[key].shift()
    return typeof r === 'function' ? r(prompt, opts) : r
  }
  const parallel = async (thunks) => Promise.all(thunks.map((t) => t().catch(() => null)))
  const pipeline = async () => { throw new Error('pipeline not expected') }
  const out = await compiled(args, agent, parallel, pipeline, () => {}, (m) => logs.push(m), { total: null, spent: () => 0, remaining: () => Infinity }, async () => null)
  const left = Object.entries(queues).filter(([, v]) => v.length).map(([k]) => k)
  return { out, calls, logs, left }
}

const MODELS = { cheap: 'model-cheap', mid: 'model-mid', premium: 'model-premium' }
const SHA = 'a'.repeat(40)
function task(id, extra = {}) {
  return {
    id, name: 'task ' + id, tier: 'mid', workdir: '/repo', implementerPrompt: 'You are implementing Task ' + id,
    files: ['src/t' + id + '.py', 'tests/test_t' + id + '.py'], verifyCommand: 'pytest tests/test_t' + id + '.py',
    scopedChecks: ['ruff check src/t' + id + '.py'], specContract: '- spec.md REQ-00' + id + ': "rule ' + id + '"', ...extra,
  }
}
// Most cases exercise the check, which is off by default (#591), so the
// payload turns it on; checkStage: undefined in extra gives the default.
function payload(tasks, extra = {}) {
  return {
    feature: 'invoice-due-dates', phase: 1, mode: 'sequential', phaseBase: SHA, stateDir: '/repo/.claude/state/implement/invoice-due-dates',
    planPath: '.ai/features/invoice-due-dates/implementation-plan.md', models: MODELS, standards: ['.claude/rules/conventions.md'],
    reviewDiff: '/plugin/lib/review-diff.sh', checkStage: true, tasks, ...extra,
  }
}
const done = (extra = {}) => ({ status: 'DONE', summary: 'did it', checksRun: [{ command: 'pytest tests/test_t1.py', result: '3 passed' }], ...extra })
function verified(id, extra = {}) {
  return {
    baseValid: true, head: 'b'.repeat(39) + id, commits: ['c'.repeat(39) + id], changedFiles: ['src/t' + id + '.py', 'tests/test_t' + id + '.py'],
    dirty: [], diffPath: '/repo/.claude/state/implement/x/phase-1-task-' + id + '-r0.diff',
    checks: [{ command: 'pytest tests/test_t' + id + '.py', ran: true, exitCode: 0, outputTail: '3 passed' }, { command: 'ruff check src/t' + id + '.py', ran: true, exitCode: 0 }],
    ...extra,
  }
}
const clean = { findings: [] }
const statusOf = (r, id) => r.out.tasks.find((t) => t.id === String(id))?.status

// 1. Happy path.
{
  const r = await run(payload([task(1)]), { 'implement 1': [done()], 'verify 1': [verified(1)], 'check 1': [clean] })
  check('happy path: started', r.out.started === true)
  check('happy path: DONE', statusOf(r, 1) === 'DONE', JSON.stringify(r.out.tasks))
  check('happy path: no fix round', r.calls.every((c) => !c.label.startsWith('fix')))
  check('happy path: implementer on the task tier', r.calls[0].model === 'model-mid')
  check('happy path: verify and check on the cheap tier', r.calls.filter((c) => /^(verify|check)/.test(c.label)).every((c) => c.model === 'model-cheap'))
  check('happy path: verify uses the diff helper and the task base', /\/plugin\/lib\/review-diff\.sh a{40} /.test(r.calls[1].prompt))
  check('happy path: every scripted answer used', r.left.length === 0, r.left.join(','))
}

// 2. A failing Verify command costs a fix round, then passes.
{
  const failing = verified(1, { checks: [{ command: 'pytest tests/test_t1.py', ran: true, exitCode: 1, outputTail: '1 failed' }] })
  const r = await run(payload([task(1)]), {
    'implement 1': [done()], 'verify 1': [failing, verified(1)], 'check 1': [clean, clean], 'fix 1': [done({ summary: 'fixed' })],
  })
  check('verify failure: DONE after a fix', statusOf(r, 1) === 'DONE', JSON.stringify(r.out.tasks))
  const fix = r.calls.find((c) => c.label === 'fix 1 r1')
  check('verify failure: one fix round on the task tier', fix && fix.model === 'model-mid')
  check('verify failure: fix carries the failing command', fix && fix.prompt.includes('`pytest tests/test_t1.py` exited 1'))
  check('verify failure: rounds counted', r.out.tasks[0].rounds === 1)
}

// 3. A cheap-tier finding the mid-tier judge rejects never costs a fix.
{
  const claim = { findings: [{ file: 'src/t1.py', line: 4, rule: 'REQ-001 "rule 1"', claim: 'ignores rule', severity: 'important' }] }
  const r = await run(payload([task(1)]), {
    'implement 1': [done()], 'verify 1': [verified(1)], 'check 1': [claim], 'rejudge 1': [{ upheld: false, reason: 'the code applies it at line 6' }],
  })
  check('rejected claim: DONE', statusOf(r, 1) === 'DONE', JSON.stringify(r.out.tasks))
  check('rejected claim: re-judged on the mid tier', r.calls.some((c) => c.label === 'rejudge 1' && c.model === 'model-mid'))
  check('rejected claim: no fix round', r.calls.every((c) => !c.label.startsWith('fix')))
  check('rejected claim: counted as rejected', JSON.stringify(r.out.tasks[0].checkStats) === JSON.stringify({ runs: 1, claims: 1, minor: 0, upheld: 0, rejected: 1, unjudged: 0 }), JSON.stringify(r.out.tasks[0].checkStats))
}

// 4. An upheld finding survives two fix rounds: OPEN_FINDINGS, second round
//    one tier up, never a third.
{
  const claim = { findings: [{ file: 'src/t1.py', line: 4, rule: 'REQ-001 "rule 1"', claim: 'ignores rule', severity: 'critical' }] }
  const upheld = { upheld: true, reason: 'line 4 skips it' }
  const r = await run(payload([task(1)]), {
    'implement 1': [done()], 'verify 1': [verified(1), verified(1), verified(1)], 'check 1': [claim, claim, claim],
    'rejudge 1': [upheld, upheld, upheld], 'fix 1': [done(), done()],
  })
  check('two rounds: OPEN_FINDINGS', statusOf(r, 1) === 'OPEN_FINDINGS', JSON.stringify(r.out.tasks))
  const fixes = r.calls.filter((c) => c.label.startsWith('fix'))
  check('two rounds: exactly two fix rounds', fixes.length === 2, String(fixes.length))
  check('two rounds: round 1 on the task tier', fixes[0] && fixes[0].model === 'model-mid')
  check('two rounds: round 2 one tier up', fixes[1] && fixes[1].model === 'model-premium')
  check('two rounds: round 2 framed as a takeover', fixes[1] && fixes[1].prompt.includes('you own it now'))
  check('two rounds: round 2 carries the round summary', fixes[1] && /Round 1 \(mid\)/.test(fixes[1].prompt))
  check('two rounds: the open finding is returned', r.out.tasks[0].findings.some((f) => f.kind === 'contract'))
  check('two rounds: one finding raised in every round counts once, each check run counts', JSON.stringify(r.out.tasks[0].checkStats) === JSON.stringify({ runs: 3, claims: 1, minor: 0, upheld: 1, rejected: 0, unjudged: 0 }), JSON.stringify(r.out.tasks[0].checkStats))
}

// 5. A minor finding is deferred, never fixed or re-judged.
{
  const minor = { findings: [{ file: 'src/t1.py', line: 9, rule: 'conventions.md naming', claim: 'short name', severity: 'minor' }] }
  const r = await run(payload([task(1)]), { 'implement 1': [done()], 'verify 1': [verified(1)], 'check 1': [minor] })
  check('minor: DONE', statusOf(r, 1) === 'DONE')
  check('minor: deferred', r.out.tasks[0].deferredMinors.length === 1)
  check('minor: not re-judged', r.calls.every((c) => !c.label.startsWith('rejudge')))
  check('minor: counted as a minor claim', r.out.tasks[0].checkStats?.claims === 1 && r.out.tasks[0].checkStats?.minor === 1)
}

// 5b. checkStage false: no check, no re-judge, no stats; a failing Verify
//     still costs a fix round.
{
  const failing = verified(1, { checks: [{ command: 'pytest tests/test_t1.py', ran: true, exitCode: 1, outputTail: '1 failed' }] })
  const r = await run(payload([task(1)], { checkStage: false }), {
    'implement 1': [done()], 'verify 1': [failing, verified(1)], 'fix 1': [done({ summary: 'fixed' })],
  })
  check('no check stage: DONE after the Verify fix', statusOf(r, 1) === 'DONE', JSON.stringify(r.out.tasks))
  check('no check stage: no check or re-judge agent', r.calls.every((c) => !/^(check|rejudge)/.test(c.label)))
  check('no check stage: stats null, mode reported', r.out.tasks[0].checkStats === null && r.out.checkStage === false)
  check('no check stage: every scripted answer used', r.left.length === 0, r.left.join(','))
  const byDefault = await run(payload([task(1)], { checkStage: undefined }), { 'implement 1': [done()], 'verify 1': [verified(1)] })
  check('check stage off by default: DONE without a check agent', statusOf(byDefault, 1) === 'DONE' && byDefault.out.checkStage === false && byDefault.out.tasks[0].checkStats === null && byDefault.calls.every((c) => !/^(check|rejudge)/.test(c.label)), JSON.stringify(byDefault.out))
  const on = await run(payload([task(1)], { checkStage: true }), { 'implement 1': [done()], 'verify 1': [verified(1)], 'check 1': [clean] })
  check('checkStage true turns the check on', on.out.checkStage === true && on.out.tasks[0].checkStats?.runs === 1 && on.out.tasks[0].checkStats?.claims === 0)
  const blocked = await run(payload([task(1)]), { 'implement 1': [{ status: 'BLOCKED', summary: 'no db' }] })
  check('blocked before any check: runs 0, not a clean check', blocked.out.tasks[0].checkStats?.runs === 0 && blocked.out.tasks[0].checkStats?.claims === 0, JSON.stringify(blocked.out.tasks[0].checkStats))
  const noCheck = await run(payload([task(1)]), { 'implement 1': [done()], 'verify 1': [verified(1)], 'check 1': [null] })
  check('a check that returned nothing: runs 0', noCheck.out.tasks[0].checkStats?.runs === 0, JSON.stringify(noCheck.out.tasks[0].checkStats))
  const crashed = await run(payload([task(1), task(2, { workdir: '/wt2' })], { mode: 'parallel' }), {
    'implement 1': [done()], 'verify 1': [verified(1)], 'check 1': [clean], 'implement 2': [() => { throw new Error('boom') }],
  })
  const t2 = crashed.out.tasks.find((t) => t.id === '2')
  check('a crashed parallel task with the stage on: runs 0, not skipped', t2 && t2.checkStats !== null && t2.checkStats.runs === 0, JSON.stringify(t2 && t2.checkStats))
  const badFlag = await run(payload([task(1)], { checkStage: 'no' }), {})
  check('bad args: a non-boolean checkStage refused', badFlag.out.started === false && /checkStage/.test(badFlag.out.detail))
}

// 6. Plain-code checks: a file outside Files, no commit, a dirty tree. The
//    plan file's own uncommitted edit is not a finding.
{
  const bad = verified(1, {
    commits: [], changedFiles: ['src/t1.py', 'src/other.py'],
    dirty: [' M .ai/features/invoice-due-dates/implementation-plan.md', '?? src/scratch.py'],
  })
  const r = await run(payload([task(1)]), {
    'implement 1': [done()], 'verify 1': [bad, bad, bad], 'check 1': [clean, clean, clean], 'fix 1': [done(), done()],
  })
  const kinds = r.out.tasks[0].findings.map((f) => f.kind).sort().join(',')
  check('plain checks: scope, commit and dirty found', kinds === 'commit,dirty,scope', kinds)
  check('plain checks: plan file edit is not dirty', !r.out.tasks[0].findings.some((f) => f.file.endsWith('implementation-plan.md')))
  check('plain checks: never re-judged', r.calls.every((c) => !c.label.startsWith('rejudge')))
  check('plain checks: OPEN_FINDINGS after two rounds', statusOf(r, 1) === 'OPEN_FINDINGS')
}

// 7. A base that is not a commit: no check agent, a finding.
{
  const gone = verified(1, { baseValid: false, commits: [], changedFiles: [], diffPath: '' })
  const r = await run(payload([task(1)]), { 'implement 1': [done()], 'verify 1': [gone, gone, gone], 'fix 1': [done(), done()] })
  check('bad base: finding of kind base', r.out.tasks[0].findings.some((f) => f.kind === 'base'))
  check('bad base: check agent skipped', r.calls.every((c) => !c.label.startsWith('check')))
}

// 8. BLOCKED stops a sequential phase; later tasks are reported not run.
{
  const r = await run(payload([task(1), task(2), task(3)]), {
    'implement 1': [done()], 'verify 1': [verified(1)], 'check 1': [clean],
    'implement 2': [{ status: 'BLOCKED', summary: 'no db', concerns: ['database URL missing'] }],
  })
  check('blocked: task 2 BLOCKED', statusOf(r, 2) === 'BLOCKED')
  check('blocked: task 2 not verified', r.calls.every((c) => c.label !== 'verify 2'))
  check('blocked: task 3 not run', JSON.stringify(r.out.notRun) === '["3"]', JSON.stringify(r.out.notRun))
  check('blocked: concerns carried', r.out.tasks[1].concerns.includes('database URL missing'))
}

// 8b. Implementer decisions reach the result over every round, a BLOCKED
//     fix round included, and never change the status.
{
  const failing = verified(1, { checks: [{ command: 'pytest tests/test_t1.py', ran: true, exitCode: 1, outputTail: '1 failed' }] })
  const r = await run(payload([task(1)]), {
    'implement 1': [done({ decisions: [{ what: 'default page size 20', why: 'the spec names none' }] })], 'verify 1': [failing, verified(1)], 'check 1': [clean, clean],
    'fix 1': [done({ summary: 'fixed', decisions: [{ what: 'empty list returns 200', why: 'matches the list endpoint' }] })],
  })
  check('decisions: implementer asked for them', r.calls[0].prompt.includes('decisions'))
  check('decisions: both rounds carried, in order', JSON.stringify(r.out.tasks[0].decisions) === JSON.stringify([{ what: 'default page size 20', why: 'the spec names none' }, { what: 'empty list returns 200', why: 'matches the list endpoint' }]), JSON.stringify(r.out.tasks[0].decisions))
  check('decisions: status stays DONE', statusOf(r, 1) === 'DONE')
  const fixCall = r.calls.find((c) => c.label && c.label.startsWith('fix 1'))
  check('decisions: the fix round sees the earlier decisions', fixCall && fixCall.prompt.includes('default page size 20 (the spec names none)'), fixCall && fixCall.prompt.slice(-400))
  const none = await run(payload([task(1)]), { 'implement 1': [done()], 'verify 1': [verified(1)], 'check 1': [clean] })
  check('decisions: empty when none reported', JSON.stringify(none.out.tasks[0].decisions) === '[]')
  const blockedFix = await run(payload([task(1)]), {
    'implement 1': [done()], 'verify 1': [failing], 'check 1': [clean],
    'fix 1': [{ status: 'BLOCKED', summary: 'no db', decisions: [{ what: 'kept the old retry count', why: 'no db to test a new one' }] }],
  })
  check('decisions: a BLOCKED fix round keeps its decisions', blockedFix.out.tasks[0].status === 'BLOCKED' && (blockedFix.out.tasks[0].decisions || []).some((d) => d.what === 'kept the old retry count'), JSON.stringify(blockedFix.out.tasks[0]))
  const crashed = await run(payload([task(1)], { mode: 'parallel' }), { 'implement 1': [() => { throw new Error('boom') }] })
  check('decisions: a crashed task reports an empty list', JSON.stringify(crashed.out.tasks[0].decisions) === '[]', JSON.stringify(crashed.out.tasks[0]))
}

// 9. Sequential bases chain: task 2 diffs from the head task 1's verify saw.
{
  const r = await run(payload([task(1), task(2)]), {
    'implement 1': [done()], 'verify 1': [verified(1)], 'check 1': [clean],
    'implement 2': [done()], 'verify 2': [verified(2)], 'check 2': [clean],
  })
  const v2 = r.calls.find((c) => c.label === 'verify 2')
  check('sequential: task 2 base is task 1 head', v2 && v2.prompt.includes('git log --format=%H ' + 'b'.repeat(39) + '1..HEAD'))
}

// 10. Parallel tasks each diff from PHASE_BASE in their own worktree.
{
  const r = await run(payload([task(1, { workdir: '/wt/t1' }), task(2, { workdir: '/wt/t2' })], { mode: 'parallel' }), {
    'implement 1': [done()], 'verify 1': [verified(1)], 'check 1': [clean],
    'implement 2': [done()], 'verify 2': [verified(2)], 'check 2': [clean],
  })
  const v = r.calls.filter((c) => c.label.startsWith('verify'))
  check('parallel: both DONE', statusOf(r, 1) === 'DONE' && statusOf(r, 2) === 'DONE')
  check('parallel: each from PHASE_BASE', v.every((c) => c.prompt.includes('git log --format=%H ' + SHA + '..HEAD')))
  check('parallel: each in its worktree', v.some((c) => c.prompt.includes('/wt/t1')) && v.some((c) => c.prompt.includes('/wt/t2')))
}

// 11. Evidence: an implementer check the verify agent never ran is reported;
//     a check that could not run is notChecked.
{
  const v = verified(1, { checks: [{ command: 'pytest tests/test_t1.py', ran: true, exitCode: 0 }, { command: 'ruff check src/t1.py', ran: false, outputTail: 'ruff not installed' }] })
  const r = await run(payload([task(1)]), {
    'implement 1': [done({ checksRun: [{ command: 'mypy src', result: 'clean' }] })], 'verify 1': [v], 'check 1': [clean],
  })
  check('evidence: unreproduced claim listed', r.out.tasks[0].notEvidenced.some((s) => s.startsWith('mypy src')))
  check('evidence: unrunnable check listed', r.out.tasks[0].notChecked.some((s) => s.startsWith('ruff check')))
}

// 12. Bare and malformed invocations dispatch nothing.
{
  const bare = await run(undefined, {})
  check('bare: not started', bare.out.started === false && bare.out.reason === 'no-args')
  check('bare: no agent', bare.calls.length === 0)
  const noModels = await run(payload([task(1)], { models: { cheap: 'x' } }), {})
  check('bad args: missing tier model refused', noModels.out.started === false && noModels.out.reason === 'bad-args')
  const badTier = await run(payload([task(1, { tier: 'huge' })]), {})
  check('bad args: unknown tier refused', badTier.out.started === false)
  // #478: the four fields workflow-args.md marks required that went unchecked.
  for (const [name, p] of [
    ['feature', payload([task(1)], { feature: undefined })],
    ['phase', payload([task(1)], { phase: undefined })],
    ['planPath', payload([task(1)], { planPath: '' })],
    ['verifyCommand', payload([task(1, { verifyCommand: undefined })])],
  ]) {
    const r = await run(p, { 'implement 1': [done()], 'verify 1': [verified(1)], 'check 1': [clean] })
    check('bad args: missing ' + name + ' refused', r.out.started === false && r.out.reason === 'bad-args' && r.out.detail.includes(name), JSON.stringify(r.out))
    check('bad args: missing ' + name + ' dispatches nothing', r.calls.length === 0)
  }
  const asString = await run(JSON.stringify(payload([task(1)])), { 'implement 1': [done()], 'verify 1': [verified(1)], 'check 1': [clean] })
  check('args as JSON text: read as its value', asString.out.started === true)
}

// 12b. raised (#591): each distinct finding once, as the stage:severity pair
//      implement-state.sh finding takes, fixed ones included.
{
  const raisedOf = (r, id = 1) => JSON.stringify(r.out.tasks.find((t) => t.id === String(id))?.raised)
  const happy = await run(payload([task(1)]), { 'implement 1': [done()], 'verify 1': [verified(1)], 'check 1': [clean] })
  check('raised: empty on a clean task', raisedOf(happy) === '[]', raisedOf(happy))
  const failing = verified(1, { checks: [{ command: 'pytest tests/test_t1.py', ran: true, exitCode: 1, outputTail: '1 failed' }] })
  const fixed = await run(payload([task(1)]), {
    'implement 1': [done()], 'verify 1': [failing, verified(1)], 'check 1': [clean, clean], 'fix 1': [done()],
  })
  check('raised: a verify finding fixed in the loop still counts', raisedOf(fixed) === '["verify:important"]', raisedOf(fixed))
  // A tail that itself says "exited", and changes between rounds.
  const failing2 = verified(1, { checks: [{ command: 'pytest tests/test_t1.py', ran: true, exitCode: 2, outputTail: 'npm ERR! code 1\nCommand failed: jest exited with code 1' }] })
  const stuck = await run(payload([task(1)]), {
    'implement 1': [done()], 'verify 1': [failing, failing2, failing], 'check 1': [clean, clean, clean], 'fix 1': [done(), done()],
  })
  check('raised: one command failing every round counts once', raisedOf(stuck) === '["verify:important"]', raisedOf(stuck))
  const claim = (sev, rule = 'REQ-001 "rule 1"') => ({ file: 'src/t1.py', line: 4, rule, claim: 'ignores rule', severity: sev })
  const mixed = await run(payload([task(1)]), {
    'implement 1': [done()], 'verify 1': [verified(1), verified(1), verified(1)],
    'check 1': [{ findings: [claim('critical'), claim('important', 'conventions.md naming'), claim('minor', 'conventions.md docs')] }, { findings: [claim('important', 'conventions.md naming')] }, clean],
    'rejudge 1': [{ upheld: true, reason: 'r' }, { upheld: false, reason: 'r' }, { upheld: true, reason: 'r' }], 'fix 1': [done(), done()],
  })
  check('raised: check claims carry severity, rejected or a later upheld verdict', raisedOf(mixed) === '["check:minor","check:critical","check:important"]', raisedOf(mixed))
  const unjudged = await run(payload([task(1)]), {
    'implement 1': [done()], 'verify 1': [verified(1)], 'check 1': [{ findings: [claim('important')] }], 'rejudge 1': [null],
  })
  check('raised: a claim the re-judge never answered is unjudged', raisedOf(unjudged) === '["check:unjudged"]', raisedOf(unjudged))
  const rejected = await run(payload([task(1)]), {
    'implement 1': [done()], 'verify 1': [verified(1)], 'check 1': [{ findings: [claim('important')] }], 'rejudge 1': [{ upheld: false, reason: 'r' }],
  })
  check('raised: a claim the re-judge turned down is rejected', raisedOf(rejected) === '["check:rejected"]', raisedOf(rejected))
  const off = await run(payload([task(1)], { checkStage: false }), { 'implement 1': [done()], 'verify 1': [failing, verified(1)], 'fix 1': [done()] })
  check('raised: verify still counted with the check stage off', raisedOf(off) === '["verify:important"]', raisedOf(off))
  const crashed = await run(payload([task(1)], { mode: 'parallel' }), { 'implement 1': [() => { throw new Error('boom') }] })
  check('raised: a crashed task reports an empty list', raisedOf(crashed) === '[]', raisedOf(crashed))
}

// 14. Check lenses (#675): project agent types that join the check stage.
{
  const UX = 'acme-pack:ux-state'
  const SLOP = 'acme-pack:slop'
  const claim = (sev, rule = 'ux.md: every loading state has an exit') => ({ file: 'src/t1.py', line: 9, rule, claim: 'spinner never ends', severity: sev })
  const lensCalls = (r) => r.calls.filter((c) => c.agentType)

  const none = await run(payload([task(1)]), { 'implement 1': [done()], 'verify 1': [verified(1)], 'check 1': [clean] })
  check('lenses: none listed, no lens agent and empty lensStats', lensCalls(none).length === 0 && JSON.stringify(none.out.tasks[0].lensStats) === '{}', JSON.stringify(none.out.tasks[0].lensStats))

  const two = await run(payload([task(1)], { lenses: [UX, SLOP] }), {
    'implement 1': [done()], 'verify 1': [verified(1)], 'check 1': [clean], 'lens-ux-state 1': [clean], 'lens-slop 1': [clean],
  })
  check('lenses: each runs once per round as its own agent type, read-only on the diff', lensCalls(two).map((c) => c.agentType).join(',') === UX + ',' + SLOP && lensCalls(two).every((c) => c.phase === 'Check' && c.prompt.includes('/phase-1-task-1-r0.diff') && /Do not edit anything/.test(c.prompt)), JSON.stringify(lensCalls(two).map((c) => c.agentType)))
  check('lenses: a lens runs on the model its agent file names', lensCalls(two).every((c) => c.model === undefined))
  check('lenses: clean lenses leave the task DONE', statusOf(two, 1) === 'DONE')
  check('lenses: lensStats per lens stage', JSON.stringify(two.out.tasks[0].lensStats) === JSON.stringify({ 'lens-ux-state': { runs: 1, claims: 0, minor: 0, upheld: 0, rejected: 0, unjudged: 0 }, 'lens-slop': { runs: 1, claims: 0, minor: 0, upheld: 0, rejected: 0, unjudged: 0 } }), JSON.stringify(two.out.tasks[0].lensStats))

  // An upheld lens finding costs a fix round like a contract finding.
  const upheld = await run(payload([task(1)], { lenses: [UX] }), {
    'implement 1': [done()], 'verify 1': [verified(1), verified(1)], 'check 1': [clean, clean],
    'lens-ux-state 1': [{ findings: [claim('important')] }, clean], 'rejudge lens-ux-state 1': [{ upheld: true, reason: 'r' }], 'fix 1': [done()],
  })
  const fixCall = upheld.calls.find((c) => (c.label || '').startsWith('fix 1'))
  check('lenses: an upheld finding is re-judged on mid and costs a fix round', statusOf(upheld, 1) === 'DONE' && upheld.out.tasks[0].rounds === 1 && upheld.calls.find((c) => (c.label || '').startsWith('rejudge lens-ux-state'))?.model === 'model-mid', JSON.stringify(upheld.out.tasks[0]))
  check('lenses: the fix prompt names the lens', fixCall && fixCall.prompt.includes('[lens-ux-state]') && fixCall.prompt.includes('spinner never ends'))
  check('lenses: raised logs the lens as its own stage', JSON.stringify(upheld.out.tasks[0].raised) === '["lens-ux-state:important"]', JSON.stringify(upheld.out.tasks[0].raised))
  check('lenses: the built-in check stats stay apart', upheld.out.tasks[0].checkStats?.claims === 0 && upheld.out.tasks[0].lensStats['lens-ux-state'].upheld === 1, JSON.stringify(upheld.out.tasks[0]))

  const rejected = await run(payload([task(1)], { lenses: [UX] }), {
    'implement 1': [done()], 'verify 1': [verified(1)], 'check 1': [clean],
    'lens-ux-state 1': [{ findings: [claim('critical'), claim('minor', 'ux.md: copy')] }], 'rejudge lens-ux-state 1': [{ upheld: false, reason: 'r' }],
  })
  check('lenses: a rejected finding costs no fix', statusOf(rejected, 1) === 'DONE' && rejected.out.tasks[0].rounds === 0)
  check('lenses: a minor is deferred with its lens named', rejected.out.tasks[0].deferredMinors.some((m) => m.startsWith('[lens-ux-state] ')), JSON.stringify(rejected.out.tasks[0].deferredMinors))
  check('lenses: rejected and minor are raised under the lens stage', JSON.stringify(rejected.out.tasks[0].raised) === '["lens-ux-state:minor","lens-ux-state:rejected"]', JSON.stringify(rejected.out.tasks[0].raised))

  // A lens whose agent type does not exist: the call throws, the task goes on.
  const missing = await run(payload([task(1)], { lenses: [UX] }), {
    'implement 1': [done()], 'verify 1': [verified(1)], 'check 1': [clean], 'lens-ux-state 1': [() => { throw new Error('unknown agent type') }],
  })
  check('lenses: a missing agent type does not block the task', statusOf(missing, 1) === 'DONE', JSON.stringify(missing.out.tasks[0]))
  check('lenses: a lens that returned nothing is notChecked and runs 0', missing.out.tasks[0].notChecked.some((n) => n.includes(UX)) && missing.out.tasks[0].lensStats['lens-ux-state'].runs === 0, JSON.stringify(missing.out.tasks[0]))
  check('lenses: a lens that returned nothing is named in one log line', missing.logs.filter((l) => l.includes(UX)).length === 1, JSON.stringify(missing.logs))

  const offStage = await run(payload([task(1)], { lenses: [UX], checkStage: undefined }), {
    'implement 1': [done()], 'verify 1': [verified(1)], 'lens-ux-state 1': [clean],
  })
  check('lenses: run with the built-in check off, as it is by default', lensCalls(offStage).length === 1 && offStage.out.tasks[0].checkStats === null && offStage.out.tasks[0].lensStats['lens-ux-state'].runs === 1)

  const bad = verified(1, { baseValid: false })
  const noDiff = await run(payload([task(1)], { lenses: [UX] }), { 'implement 1': [done()], 'verify 1': [bad, bad, bad], 'fix 1': [done(), done()] })
  check('lenses: no diff, no lens', lensCalls(noDiff).length === 0)

  const notList = await run(payload([task(1)], { lenses: 'x' }), {})
  check('lenses: rejects a value that is not a list', notList.out.started === false && notList.out.reason === 'bad-args' && notList.calls.length === 0, JSON.stringify(notList.out))

  // A bad entry is skipped, never a reason to drop the whole phase.
  const skipped = await run(payload([task(1), task(2)], { lenses: ['', 'a:b c', 1, UX] }), {
    'implement 1': [done()], 'verify 1': [verified(1)], 'check 1': [clean], 'lens-ux-state 1': [clean],
    'implement 2': [done()], 'verify 2': [verified(2)], 'check 2': [clean], 'lens-ux-state 2': [clean],
  })
  check('lenses: a bad entry is skipped and the good one runs', skipped.out.started === true && lensCalls(skipped).length === 2 && statusOf(skipped, 1) === 'DONE', JSON.stringify(skipped.out))
  check('lenses: skipped entries are named once in the log and in notChecked', skipped.logs.filter((l) => l.includes('a:b c')).length === 1 && skipped.out.tasks.every((t) => t.notChecked.some((n) => n.includes('a:b c'))), JSON.stringify(skipped.logs))

  // Two plugins with one agent name: both run, under distinct stages.
  const twins = await run(payload([task(1)], { lenses: ['p:ux-state', 'q:ux-state'] }), {
    'implement 1': [done()], 'verify 1': [verified(1)], 'check 1': [clean], 'lens-ux-state 1': [clean], 'lens-q-ux-state 1': [clean],
  })
  check('lenses: same agent name in two plugins runs both, the second with its plugin prefix', twins.out.started === true && JSON.stringify(Object.keys(twins.out.tasks[0].lensStats)) === '["lens-ux-state","lens-q-ux-state"]', JSON.stringify(twins.out))

  // The same agent type listed twice runs once.
  const dup = await run(payload([task(1)], { lenses: [UX, UX] }), {
    'implement 1': [done()], 'verify 1': [verified(1)], 'check 1': [clean], 'lens-ux-state 1': [clean],
  })
  check('lenses: one agent type listed twice runs once and is named as skipped', lensCalls(dup).length === 1 && dup.logs.filter((l) => l.includes('listed twice')).length === 1, JSON.stringify({ calls: lensCalls(dup).map((c) => c.label), logs: dup.logs }))

  // A project agent and a plugin agent with one name both run.
  const local = await run(payload([task(1)], { lenses: [UX, 'ux-state'] }), {
    'implement 1': [done()], 'verify 1': [verified(1)], 'check 1': [clean], 'lens-ux-state 1': [clean], 'lens-ux-state-2 1': [clean],
  })
  check('lenses: a project agent sharing a plugin agent name still runs, under a numbered stage', JSON.stringify(lensCalls(local).map((c) => c.agentType + '=' + c.label.split(' ')[0])) === '["acme-pack:ux-state=lens-ux-state","ux-state=lens-ux-state-2"]', JSON.stringify({ calls: lensCalls(local).map((c) => c.label), logs: local.logs }))

  // A lens gets the spec contract and the standards, as the built-in check does.
  const lensPromptOf = (r) => lensCalls(r)[0]?.prompt || ''
  check('lenses: the prompt carries the spec contract and the standards', lensPromptOf(two).includes('REQ-001: "rule 1"') && lensPromptOf(two).includes('.claude/rules/conventions.md'), lensPromptOf(two))

  // A later round shows the lens its earlier rules, so one defect keeps one key.
  const again = await run(payload([task(1)], { lenses: [UX] }), {
    'implement 1': [done()], 'verify 1': [verified(1), verified(1)], 'check 1': [clean, clean],
    'lens-ux-state 1': [{ findings: [claim('important', 'scenario: submit with a 500 leaves the spinner on')] }, clean],
    'rejudge lens-ux-state 1': [{ upheld: true, reason: 'r' }], 'fix 1': [done()],
  })
  const round1 = lensCalls(again)[1]?.prompt || ''
  check('lenses: a later round lists the rules it raised before', round1.includes('scenario: submit with a 500 leaves the spinner on') && !(lensCalls(again)[0]?.prompt || '').includes('raised before'), round1)

  // A fix round reruns only the lenses with an upheld finding (#685).
  const failing = verified(1, { checks: [{ command: 'pytest tests/test_t1.py', ran: true, exitCode: 1, outputTail: '1 failed' }] })
  const quiet = await run(payload([task(1)], { lenses: [UX] }), {
    'implement 1': [done()], 'verify 1': [failing, verified(1)], 'check 1': [clean, clean], 'lens-ux-state 1': [clean, clean], 'fix 1': [done()],
  })
  check('lenses: a lens with no finding runs once, not again in the fix round', lensCalls(quiet).length === 1 && quiet.out.tasks[0].rounds === 1 && quiet.out.tasks[0].lensStats['lens-ux-state'].runs === 1, JSON.stringify(lensCalls(quiet).map((c) => c.label)))
  const split = await run(payload([task(1)], { lenses: [UX, SLOP] }), {
    'implement 1': [done()], 'verify 1': [verified(1), verified(1)], 'check 1': [clean, clean],
    'lens-ux-state 1': [{ findings: [claim('important')] }, clean], 'rejudge lens-ux-state 1': [{ upheld: true, reason: 'r' }],
    'lens-slop 1': [{ findings: [claim('important', 'slop.md: dead code'), claim('minor', 'slop.md: comment')] }, clean], 'rejudge lens-slop 1': [{ upheld: false, reason: 'r' }],
    'fix 1': [done()],
  })
  check('lenses: the fix round reruns the lens with an upheld finding, not the one whose finding was rejected', JSON.stringify(lensCalls(split).map((c) => c.label)) === '["lens-ux-state 1","lens-slop 1","lens-ux-state 1 r1"]' && split.out.tasks[0].lensStats['lens-slop'].runs === 1 && split.out.tasks[0].lensStats['lens-ux-state'].runs === 2, JSON.stringify(lensCalls(split).map((c) => c.label)))
  check('lenses: a lens that did not rerun keeps its minors deferred', split.out.tasks[0].deferredMinors.some((m) => m.startsWith('[lens-slop] ') && m.includes('spinner never ends')), JSON.stringify(split.out.tasks[0].deferredMinors))
  const goneThenFix = await run(payload([task(1)], { lenses: [UX] }), {
    'implement 1': [done()], 'verify 1': [failing, verified(1)], 'check 1': [clean, clean], 'lens-ux-state 1': [() => { throw new Error('unknown agent type') }], 'fix 1': [done()],
  })
  check('lenses: a lens that returned nothing stays in notChecked after a fix round', lensCalls(goneThenFix).length === 1 && goneThenFix.out.tasks[0].notChecked.some((n) => n.includes(UX)), JSON.stringify(goneThenFix.out.tasks[0].notChecked))

  const noDiffFirst = await run(payload([task(1)], { lenses: [UX] }), {
    'implement 1': [done()], 'verify 1': [verified(1, { diffPath: '', checks: failing.checks }), verified(1)], 'check 1': [clean], 'lens-ux-state 1': [clean], 'fix 1': [done()],
  })
  check('lenses: a lens that had no diff in round 0 runs in the first round that has one', JSON.stringify(lensCalls(noDiffFirst).map((c) => c.label)) === '["lens-ux-state 1 r1"]' && noDiffFirst.out.tasks[0].lensStats['lens-ux-state'].runs === 1, JSON.stringify(lensCalls(noDiffFirst).map((c) => c.label)))

  const unjudgedThenFix = await run(payload([task(1)], { lenses: [UX] }), {
    'implement 1': [done()], 'verify 1': [failing, verified(1)], 'check 1': [clean, clean], 'lens-ux-state 1': [{ findings: [claim('important')] }], 'rejudge lens-ux-state 1': [null], 'fix 1': [done()],
  })
  check('lenses: an unjudged lens claim stays in notChecked after a fix round', lensCalls(unjudgedThenFix).length === 1 && unjudgedThenFix.out.tasks[0].notChecked.some((n) => n.includes('spinner never ends')), JSON.stringify(unjudgedThenFix.out.tasks[0].notChecked))

  // A missing lens is logged once per run, not once per task and round.
  const missingTwice = await run(payload([task(1), task(2)], { lenses: [UX] }), {
    'implement 1': [done()], 'verify 1': [verified(1)], 'check 1': [clean], 'lens-ux-state 1': [() => { throw new Error('unknown agent type') }],
    'implement 2': [done()], 'verify 2': [verified(2)], 'check 2': [clean], 'lens-ux-state 2': [() => { throw new Error('unknown agent type') }],
  })
  check('lenses: a missing lens is logged once per run', missingTwice.logs.filter((l) => l.includes(UX)).length === 1 && missingTwice.out.tasks.every((t) => t.notChecked.some((n) => n.includes(UX))), JSON.stringify(missingTwice.logs))

  // The built-in check keeps its old failure mode: a throw is not a null.
  let threw = null
  try {
    await run(payload([task(1)], { lenses: [UX] }), { 'implement 1': [done()], 'verify 1': [verified(1)], 'check 1': [() => { throw new Error('boom') }], 'lens-ux-state 1': [clean] })
  } catch (e) { threw = e.message }
  check('lenses: a throwing built-in check still fails the run, as without lenses', threw === 'boom', String(threw))
}

// 13. Determinism: the script must not call the APIs the runtime forbids.
check('no Date.now / Math.random / argless new Date', !/Date\.now\(|Math\.random\(|new Date\(\)/.test(source))
check('meta is a literal object', /^export const meta = \{/m.test(source))

console.log('\n' + pass + ' passed, ' + fail + ' failed')
process.exit(fail ? 1 : 0)
