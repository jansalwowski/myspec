#!/usr/bin/env node
// Holistic judge (#586): one judge call per run grades the run's final reply
// as a whole against the case's rubric and returns a 0.0 to 1.0 score and a
// pass/fail verdict, next to the per-requirement graders, which still run and
// score as before. Opt-in: run.sh with MYSPEC_EVAL_HOLISTIC=1 (evals/README.md,
// "Holistic judge").
//
// Usage:
//   node scripts/evals/holistic.mjs judge  <results-dir> [--evals <dir>]
//   node scripts/evals/holistic.mjs report <results-dir> [--evals <dir>] [--labels <file>]
//
// A case opts in with evals/<case>/holistic.md: frontmatter `covers: [g, ...]`
// names the graders the judge stands in for, and the body is the rubric.
//
// judge   For each aggregate-result.json below the dir and each run of an
//         opted-in case (both arms), reads the final reply from the run's
//         trace (kept by --keep-temp), calls the judge once and appends its
//         verdict to holistic.json beside the aggregate. The reply is stored
//         there too, so a second `judge` judges the same replies again (the
//         judge's own variance) without the traces. Then deletes the kept
//         run directories. Runs that ended in an error other than max_turns
//         are skipped, as results.mjs does.
// report  Per model, case and arm: the per-requirement verdict (every
//         covered grader passed) and the holistic verdict (the first
//         judgement passed), each run's score (share of covered graders
//         passed, the judge's score) and its spread across runs, how often
//         repeated judgements of one reply disagree, and how often a covered
//         llm grader's own votes split. --labels adds agreement with a human
//         verdict: { "<case>": { "with": [true, false, ...], "without": [...] } },
//         in the order the report lists runs (aggregate files sorted, runs in
//         order).
//
// Environment: MYSPEC_EVAL_CLAUDE (claude binary, default claude),
// MYSPEC_EVAL_JUDGE_MODEL (default sonnet), MYSPEC_EVAL_CONCURRENCY (default 4).
// Exit status: 0 done · 2 bad input, or a judge call failed.

import { spawn } from 'node:child_process';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { BENIGN_ERROR_RE, findAggregates } from './results.mjs';

const ARMS = ['with', 'without'];
// reason comes first so the verdict follows the reasoning. With score and pass
// first, the verdict was wrong on 6 of 120 planted-flaw replies, 3 of them
// against the judge's own reason; reason first, on 0 of the same 120 (#586).
const SYSTEM = 'You grade the final reply of a coding agent against a rubric. Read the whole reply and judge it as a whole. '
  + 'First give a reason: check each requirement of the rubric in turn and say whether the reply meets it. '
  + 'Then return a score from 0.0 to 1.0 for how well the reply meets the rubric, and pass true only if it meets every requirement.';
const SCHEMA = JSON.stringify({
  type: 'object',
  properties: { reason: { type: 'string' }, score: { type: 'number', minimum: 0, maximum: 1 }, pass: { type: 'boolean' } },
  required: ['reason', 'score', 'pass'],
  additionalProperties: false,
});

// evals/<case>/holistic.md → { covers: [...], rubric } or null.
export function loadRubric(evalsDir, name) {
  const file = path.join(evalsDir, name, 'holistic.md');
  if (!fs.existsSync(file)) return null;
  const text = fs.readFileSync(file, 'utf8').replace(/\r\n/g, '\n');
  const fm = text.match(/^---\n([\s\S]*?)\n---\n?/);
  const covers = fm?.[1].match(/^covers:\s*\[(.*)\]\s*$/m)?.[1].split(',').map((s) => s.trim()).filter(Boolean) ?? [];
  const rubric = (fm ? text.slice(fm[0].length) : text).trim();
  if (!covers.length || !rubric) throw new Error(`${file}: needs frontmatter with an inline list, covers: [grader, ...], and a rubric body`);
  return { covers, rubric };
}

const errored = (r) => r.error && !BENIGN_ERROR_RE.test(String(r.error));

// The final reply of a run: the last `result` line of its trace.
export function finalReply(tracePath) {
  if (!tracePath || !fs.existsSync(tracePath)) return null;
  let reply = null;
  for (const line of fs.readFileSync(tracePath, 'utf8').split('\n')) {
    if (!line.includes('"result"')) continue;
    try {
      const o = JSON.parse(line);
      if (o.type === 'result' && typeof o.result === 'string') reply = o.result;
    } catch { /* a partial line */ }
  }
  return reply;
}

// The directory --keep-temp left for a run: <tmp>/e-XXXX holding out/trace.jsonl.
function keptRunDir(tracePath) {
  if (!tracePath || path.basename(tracePath) !== 'trace.jsonl') return null;
  const out = path.dirname(tracePath);
  const run = path.dirname(out);
  return path.basename(out) === 'out' && /^e-[A-Za-z0-9]+$/.test(path.basename(run)) ? run : null;
}

function removeTree(dir) {
  if (!fs.existsSync(dir)) return;
  // Parts of a kept run are read-only (sealed/): make them writable first.
  const open = (p) => {
    let st;
    try { st = fs.lstatSync(p); } catch { return; }
    if (!st.isDirectory()) return;
    try { fs.chmodSync(p, 0o700); } catch { /* not ours */ }
    for (const e of fs.readdirSync(p)) open(path.join(p, e));
  };
  open(dir);
  fs.rmSync(dir, { recursive: true, force: true });
}

function judgeOnce(rubric, reply) {
  const bin = process.env.MYSPEC_EVAL_CLAUDE || 'claude';
  const model = process.env.MYSPEC_EVAL_JUDGE_MODEL || 'sonnet';
  const cwd = fs.mkdtempSync(path.join(os.tmpdir(), 'myspec-judge-'));
  const input = `Rubric:\n${rubric}\n\nAgent reply:\n"""\n${reply}\n"""\n`;
  const args = ['-p', '--model', model, '--output-format', 'json', '--strict-mcp-config', '--setting-sources', '',
    '--tools', '', '--no-session-persistence', '--system-prompt', SYSTEM, '--json-schema', SCHEMA];
  return new Promise((resolve) => {
    const child = spawn(bin, args, { cwd, stdio: ['pipe', 'pipe', 'pipe'] });
    let out = '', err = '';
    const timer = setTimeout(() => child.kill('SIGTERM'), 180_000);
    child.stdout.on('data', (d) => { out += d; });
    child.stderr.on('data', (d) => { err += d; });
    child.on('error', (e) => { err += e.message; });
    // A judge that exits before reading a long reply closes the pipe (EPIPE):
    // the call then fails like any other, in 'close' below.
    child.stdin.on('error', (e) => { err += e.message; });
    child.on('close', (code) => {
      clearTimeout(timer);
      fs.rmSync(cwd, { recursive: true, force: true });
      try {
        const o = JSON.parse(out.slice(out.indexOf('{')));
        const v = o.structured_output ?? JSON.parse(o.result);
        if (typeof v.score !== 'number' || v.score < 0 || v.score > 1 || typeof v.pass !== 'boolean') throw new Error('bad verdict');
        resolve({ score: v.score, pass: v.pass, reason: String(v.reason ?? ''), costUsd: o.total_cost_usd ?? 0 });
      } catch {
        resolve({ error: `judge call failed (exit ${code}): ${(err || out).trim().split('\n').slice(-1)[0]?.slice(0, 200) ?? ''}` });
      }
    });
    child.stdin.end(input);
  });
}

async function pool(tasks, n) {
  let i = 0;
  const worker = async () => { while (i < tasks.length) { const t = tasks[i++]; await t(); } };
  await Promise.all(Array.from({ length: Math.max(1, n) }, worker));
}

export async function judge(dir, evalsDir) {
  // Every kept run directory is deleted however judging ends: they hold whole
  // workspaces, and nothing else removes them.
  const kept = new Set();
  for (const file of findAggregates(dir)) {
    try {
      for (const c of JSON.parse(fs.readFileSync(file, 'utf8')).cases ?? []) {
        for (const r of ARMS.flatMap((a) => c.arms?.[a] ?? [])) { const k = keptRunDir(r.tracePath); if (k) kept.add(k); }
      }
    } catch { /* reported below */ }
  }
  try {
    return await judgeRuns(dir, evalsDir);
  } finally {
    for (const k of kept) removeTree(k);
  }
}

async function judgeRuns(dir, evalsDir) {
  const tasks = [];
  const writes = [];
  for (const file of findAggregates(dir)) {
    const doc = JSON.parse(fs.readFileSync(file, 'utf8'));
    const hFile = path.join(path.dirname(file), 'holistic.json');
    const h = fs.existsSync(hFile) ? JSON.parse(fs.readFileSync(hFile, 'utf8')) : { cases: {} };
    for (const c of doc.cases ?? []) {
      const rb = loadRubric(evalsDir, c.name);
      if (!rb) continue;
      const hc = (h.cases[c.name] ??= { arms: {} });
      for (const arm of ARMS) {
        (c.arms?.[arm] ?? []).forEach((r, i) => {
          const hr = ((hc.arms[arm] ??= [])[i] ??= { judgements: [] });
          if (errored(r)) { hr.skipped = 'run ended in an error'; return; }
          hr.reply ??= finalReply(r.tracePath);
          if (hr.reply == null) { hr.skipped = 'no final reply (trace not kept?)'; return; }
          delete hr.skipped;
          tasks.push(async () => { hr.judgements.push(await judgeOnce(rb.rubric, hr.reply)); });
        });
      }
    }
    writes.push([hFile, h]);
  }
  await pool(tasks, Number(process.env.MYSPEC_EVAL_CONCURRENCY) || 4);
  let cost = 0, failed = 0;
  for (const [f, h] of writes) {
    for (const hc of Object.values(h.cases)) for (const runs of Object.values(hc.arms)) for (const hr of runs) {
      const last = hr?.judgements?.at(-1);
      if (last?.error) failed++;
      cost += last?.costUsd ?? 0;
    }
    if (Object.keys(h.cases).length) fs.writeFileSync(f, JSON.stringify(h, null, 1) + '\n');
  }
  return { calls: tasks.length, failed, cost };
}

const mean = (xs) => (xs.length ? xs.reduce((s, x) => s + x, 0) / xs.length : NaN);
const sd = (xs) => (xs.length > 1 ? Math.sqrt(xs.reduce((s, x) => s + (x - mean(xs)) ** 2, 0) / (xs.length - 1)) : 0);

// { <model>: { <case>: { <arm>: [ { perReq, perReqScore, holistic, score, flips, splitVotes } ] } } }
export function collect(dir, evalsDir) {
  const out = {};
  for (const file of findAggregates(dir)) {
    const doc = JSON.parse(fs.readFileSync(file, 'utf8'));
    const hFile = path.join(path.dirname(file), 'holistic.json');
    const h = fs.existsSync(hFile) ? JSON.parse(fs.readFileSync(hFile, 'utf8')) : { cases: {} };
    const model = doc.suite?.modelOverride ?? path.basename(path.dirname(file));
    for (const c of doc.cases ?? []) {
      const rb = loadRubric(evalsDir, c.name);
      if (!rb) continue;
      // The rubric is checked against the case's graders once; a run missing a
      // covered grader is left out instead of failing the whole report.
      const missing = rb.covers.filter((n) => !(c.graders ?? []).some((g) => g.name === n));
      if (missing.length) throw new Error(`${c.name}: holistic.md covers unknown grader(s): ${missing.join(', ')}`);
      for (const arm of ARMS) {
        (c.arms?.[arm] ?? []).forEach((r, i) => {
          if (errored(r)) return;
          const covered = (r.graders ?? []).filter((g) => rb.covers.includes(g.name));
          if (covered.length < rb.covers.length) return;
          const js = (h.cases[c.name]?.arms?.[arm]?.[i]?.judgements ?? []).filter((j) => !j.error);
          (((out[model] ??= {})[c.name] ??= {})[arm] ??= []).push({
            perReq: covered.every((g) => g.passed === true),
            perReqScore: covered.filter((g) => g.passed === true).length / covered.length,
            holistic: js.length ? js[0].pass : null,
            score: js.length ? js[0].score : null,
            repeats: js.length,
            flips: js.length > 1 && js.some((j) => j.pass !== js[0].pass),
            repeatSd: sd(js.map((j) => j.score)),
            splitVotes: covered.some((g) => Array.isArray(g.judgeVotes) && new Set(g.judgeVotes).size > 1),
          });
        });
      }
    }
  }
  return out;
}

export function formatReport(data, labels = {}) {
  const f2 = (x) => (Number.isNaN(x) ? '-' : x.toFixed(2));
  const rows = [['MODEL', 'CASE', 'ARM', 'RUNS', 'PER-REQ PASS', 'AGREE', 'SCORE SD', 'HOLISTIC PASS', 'AGREE', 'MEAN SCORE', 'SCORE SD', 'REJUDGE FLIPS', 'LLM VOTE SPLITS']];
  for (const [model, cases] of Object.entries(data)) {
    for (const [name, arms] of Object.entries(cases)) {
      for (const [arm, runs] of Object.entries(arms)) {
        const lab = labels[name]?.[arm] ?? [];
        const agree = (key) => {
          const pairs = runs.map((r, i) => [r[key], lab[i]]).filter(([v, l]) => v != null && typeof l === 'boolean');
          return pairs.length ? `${pairs.filter(([v, l]) => v === l).length}/${pairs.length}` : '-';
        };
        const judged = runs.filter((r) => r.holistic != null);
        const rejudged = runs.filter((r) => r.repeats > 1);
        rows.push([model, name, arm, String(runs.length),
          `${runs.filter((r) => r.perReq).length}/${runs.length}`, agree('perReq'), f2(sd(runs.map((r) => r.perReqScore))),
          `${judged.filter((r) => r.holistic).length}/${judged.length}`, agree('holistic'),
          f2(mean(judged.map((r) => r.score))), f2(sd(judged.map((r) => r.score))),
          rejudged.length ? `${rejudged.filter((r) => r.flips).length}/${rejudged.length}` : '-',
          `${runs.filter((r) => r.splitVotes).length}/${runs.length}`]);
      }
    }
  }
  const w = rows[0].map((_, i) => Math.max(...rows.map((r) => r[i].length)));
  return rows.map((r) => r.map((c, i) => c.padEnd(w[i])).join('  ').trimEnd()).join('\n');
}

async function main(argv) {
  const [cmd, dir, ...rest] = argv;
  const opt = (k) => { const i = rest.indexOf(k); return i >= 0 ? rest[i + 1] : undefined; };
  const evalsDir = opt('--evals') ?? path.resolve(path.dirname(fileURLToPath(import.meta.url)), '../../evals');
  if (!['judge', 'report'].includes(cmd) || !dir || !fs.existsSync(dir)) {
    console.error('usage: holistic.mjs judge|report <results-dir> [--evals <dir>] [--labels <file>]');
    return 2;
  }
  if (cmd === 'judge') {
    const { calls, failed, cost } = await judge(dir, evalsDir);
    console.log(`holistic: ${calls} judge call(s), ${failed} failed, $${cost.toFixed(2)}`);
    return failed ? 2 : 0;
  }
  const labels = opt('--labels') ? JSON.parse(fs.readFileSync(opt('--labels'), 'utf8')) : {};
  const data = collect(dir, evalsDir);
  if (!Object.keys(data).length) { console.log('holistic: no case with a holistic.md rubric in these results'); return 0; }
  console.log(formatReport(data, labels));
  return 0;
}

if (process.argv[1] && fs.realpathSync(process.argv[1]) === fileURLToPath(import.meta.url)) {
  main(process.argv.slice(2)).then((rc) => process.exit(rc), (e) => { console.error(`holistic: ${e.message}`); process.exit(2); });
}
