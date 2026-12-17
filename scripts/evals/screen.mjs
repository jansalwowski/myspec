#!/usr/bin/env node
// Decide a screen or an A/B of HEAD against the base commit, case by case
// (run.sh --mode screen, evals/README.md "Screen before the 15-run A/B").
//
// Usage:
//   node scripts/evals/screen.mjs next   <base-dir> <head-dir>
//   node scripts/evals/screen.mjs report <base-dir> <head-dir> [--fixed]
//        [--base-label L] [--rerun-args "<run.sh args>"]
//
// Each dir is a run.sh results directory (every aggregate-result.json below
// it, rounds merged; results.mjs). A run passes when every scored grader
// passed (results.mjs runPassed); a run that ended in an error is left out.
//
// Screen rule (no --fixed). A gap is large when every run passed on one side
// and none on the other, over SCREEN_RUNS (3) runs a side. If both sides have
// the same pass rate p, that happens with probability 2 p^n (1-p)^n, at most
// 2/4^n (at p = 1/2): 12.5% at n = 2, 3.1% at n = 3. So 2 runs cannot call a
// gap, 3 can. Every case runs twice a side; only a case at 2/2 against 0/2
// can still reach a large gap, so only it gets a third run (`next`). The
// rest stop: whatever a third run did, it could not make the gap large.
//   better / worse   large gap, HEAD passing / HEAD failing
//   inconclusive     no large gap: the 15-run A/B decides (P007)
//   no-data          a side has no clean run (or no result file at all)
//   pending          2/2 against 0/2 and the third run did not finish
//
// Fixed-run A/B (--fixed, run.sh --runs N): no early stop. P007's rule: a gap
// in pass rate larger than 1 in 10 (single and 3-run Sonnet results swing by
// about that much on their own) is a difference; anything smaller is not.
//   better / worse   HEAD's pass rate higher / lower by more than 0.1
//   no-clear-gap     otherwise
//
// Exit status: 0 no case worse · 1 some case worse · 2 bad input.

import fs, { realpathSync } from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { BENIGN_ERROR_RE, findAggregates, runPassed } from './results.mjs';

export const SCREEN_RUNS = 3;
export const AB_GAP = 0.1;
const EPS = 1e-9;

// One side's pass marks: { models: { <alias>: { cases: { <case>: { passed } } } },
// skipped: [files] }. Unlike results.mjs loadResultsDir, a missing directory
// is an empty side and a partial or unreadable file is skipped, so the other
// cases still get a verdict (a case with no run left is no-data).
export function loadSide(dir) {
  const side = { models: {}, skipped: [] };
  if (!fs.existsSync(dir)) return side;
  for (const file of findAggregates(dir)) {
    let doc;
    try {
      doc = JSON.parse(fs.readFileSync(file, 'utf8'));
    } catch {
      side.skipped.push(`${file} (unreadable)`);
      continue;
    }
    if (doc.partial) {
      side.skipped.push(`${file} (partial: ${doc.partialReason ?? 'unknown reason'})`);
      continue;
    }
    const alias = doc.suite?.modelOverride ?? path.basename(path.dirname(file));
    const cases = ((side.models[alias] ??= { cases: {} }).cases);
    for (const c of doc.cases ?? []) {
      const entry = (cases[c.name] ??= { passed: [] });
      for (const r of c.arms?.with ?? []) if (!r.error || BENIGN_ERROR_RE.test(String(r.error))) entry.passed.push(runPassed(r));
    }
  }
  return side;
}

const rate = (xs) => xs.filter(Boolean).length / xs.length;

// screenCase(basePassed, headPassed, { fixed }) → { next, verdict }
export function screenCase(base, head, { fixed = false } = {}) {
  if (!base.length || !head.length) return { next: false, verdict: 'no-data' };
  if (fixed) {
    const gap = rate(head) - rate(base);
    return { next: false, verdict: gap > AB_GAP + EPS ? 'better' : gap < -AB_GAP - EPS ? 'worse' : 'no-clear-gap' };
  }
  const n = Math.min(base.length, head.length);
  const b = base.slice(0, n);
  const h = head.slice(0, n);
  const up = h.every(Boolean) && !b.some(Boolean);
  const down = b.every(Boolean) && !h.some(Boolean);
  if (!up && !down) return { next: false, verdict: 'inconclusive' };
  if (n < SCREEN_RUNS) return { next: true, verdict: 'pending' };
  return { next: false, verdict: up ? 'better' : 'worse' };
}

// One row per model and case found on either side.
export function screen(baseSet, headSet, opts = {}) {
  const rows = [];
  const models = [...new Set([...Object.keys(baseSet.models), ...Object.keys(headSet.models)])].sort();
  for (const model of models) {
    const bc = baseSet.models[model]?.cases ?? {};
    const hc = headSet.models[model]?.cases ?? {};
    for (const name of [...new Set([...Object.keys(bc), ...Object.keys(hc)])].sort()) {
      const base = bc[name]?.passed ?? [];
      const head = hc[name]?.passed ?? [];
      rows.push({ model, name, base, head, ...screenCase(base, head, opts) });
    }
  }
  return rows;
}

const marks = (xs) => `${xs.map((p) => (p ? 'P' : 'F')).join('') || '-'} ${xs.filter(Boolean).length}/${xs.length}`;
const glob = (names) => (names.length === 1 ? names[0] : `@(${names.join('|')})`);

export function formatReport(rows, { fixed = false, baseLabel = 'base', rerunArgs = '', skipped = [] } = {}) {
  const out = [];
  out.push(
    fixed
      ? `Eval A/B: HEAD vs ${baseLabel} · a pass-rate gap over ${AB_GAP} (1 in 10, P007) is a difference`
      : `Eval screen: HEAD vs ${baseLabel} · large gap = every run passes on one side and none on the other, over ${SCREEN_RUNS} runs a side (a false alarm at most 3.1% a case)`,
  );
  const table = [['CASE', 'MODEL', 'BASE', 'HEAD', 'VERDICT']];
  for (const r of rows) table.push([r.name, r.model, marks(r.base), marks(r.head), r.verdict.replace(/-/g, ' ')]);
  const w = table[0].map((_, i) => Math.max(...table.map((row) => row[i].length)));
  for (const row of table) out.push(row.map((v, i) => v.padEnd(w[i])).join('  ').trimEnd());
  if (!rows.length) out.push('(no result on either side)');
  const names = (...v) => [...new Set(rows.filter((r) => v.includes(r.verdict)).map((r) => r.name))].sort();
  const worse = names('worse');
  const open = rows.filter((r) => r.verdict === 'inconclusive');
  const unsettled = names('no-data', 'pending');
  if (worse.length) out.push('', `HEAD is worse on: ${worse.join(', ')}`);
  if (open.length) {
    // One command per model: an A/B costs about $20, so only the model and
    // cases that need one.
    out.push('', `Inconclusive: run the 15-run A/B (P007) on ${open.length === 1 ? 'it' : 'them'}:`);
    for (const model of [...new Set(open.map((r) => r.model))].sort()) {
      const cases = open.filter((r) => r.model === model).map((r) => r.name).sort();
      out.push(`  scripts/evals/run.sh --mode screen --runs 15 --case '${glob(cases)}'${rerunArgs ? ` ${rerunArgs}` : ''}${model === 'sonnet' ? '' : ` --models ${model}`}`);
    }
  }
  if (unsettled.length) out.push('', `No verdict (no clean run on a side, or the third run did not finish): ${unsettled.join(', ')}; run the screen again`);
  for (const f of skipped) out.push(`skipped ${f}`);
  return out.join('\n');
}

function main() {
  const [cmd, baseDir, headDir, ...rest] = process.argv.slice(2);
  const opts = { fixed: false, baseLabel: 'base', rerunArgs: '' };
  try {
    for (let i = 0; i < rest.length; i++) {
      if (rest[i] === '--fixed') opts.fixed = true;
      else if (rest[i] === '--base-label') opts.baseLabel = rest[++i] ?? '';
      else if (rest[i] === '--rerun-args') opts.rerunArgs = rest[++i] ?? '';
      else throw new Error(`unknown option ${rest[i]}`);
    }
    if (!['next', 'report'].includes(cmd) || !baseDir || !headDir) {
      throw new Error('usage: screen.mjs next|report <base-dir> <head-dir> [--fixed] [--base-label L] [--rerun-args A]');
    }
    const base = loadSide(baseDir);
    const head = loadSide(headDir);
    const rows = screen(base, head, opts);
    if (cmd === 'next') {
      for (const r of rows) if (r.next) console.log(`${r.model}\t${r.name}`);
      return;
    }
    console.log(formatReport(rows, { ...opts, skipped: [...base.skipped, ...head.skipped] }));
    process.exitCode = rows.some((r) => r.verdict === 'worse') ? 1 : 0;
  } catch (err) {
    console.error(`screen: ${err.message}`);
    process.exitCode = 2;
  }
}

if (process.argv[1] && realpathSync(process.argv[1]) === fileURLToPath(import.meta.url)) main();
