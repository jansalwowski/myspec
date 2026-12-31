#!/usr/bin/env node
// Did the plugin pass its release suite? The verdict reads the new results
// only. The old ones stand next to them for the reader.
//
// Usage:
//   node scripts/evals/compare.mjs <old|-> <new> [--json] [--case <glob>]
//        [--gate-models a,b] [--old-label L] [--new-label L]
//
// <old> and <new> are each a run.sh results directory or a baseline file
// (quality/baselines/v<X.Y.Z>.json); see results.mjs. "-" means no old results.
//
// Verdict per model, over its regression cases (every case the new set's
// evals.tiers does not mark capability; a results directory has no tiers):
//   failed             at least RULE.failedEveryRun cases passed no run, or
//                      at least RULE.failedFirstRun cases failed their first
//                      run
//   insufficient-data  fewer than RULE.minCases cases
//   passed             otherwise; one case that failed every run is a warning
//   report-only        the model is not in --gate-models (default: all gate)
// The release suite runs a regression case once, and twice more only when that
// run failed. One broken case is as often a wrong test as a wrong plugin, so it
// does not block. Many cases that each fail once are a broad decline that no
// single case shows; only first runs count, so more runs do not change the
// odds. With --runs 1 nothing is retried, so one failed run is every run. The numbers were set on 31 recorded releases and calibrate.mjs
// (RELEASING.md).
//
// The verdict of the whole set is the worst of the models that gate.
//
// Exit status: 0 passed or insufficient-data · 1 failed · 2 bad input
// (unreadable set, no case, a regression case without a scored run).

import { realpathSync } from 'node:fs';
import { fileURLToPath } from 'node:url';
import { filterCases, loadSet, reportOnlyCases } from './results.mjs';

export const RULE = { failedEveryRun: 2, failedFirstRun: 6, minCases: 5 };

const mean = (xs) => xs.reduce((s, x) => s + x, 0) / xs.length;
const r4 = (x) => Math.round(x * 1e4) / 1e4;
const isFlaky = (c) => c.passed.some(Boolean) && !c.passed.every(Boolean);

// C(c, k) / C(n, k): the chance that k of a case's n runs, c of them passing, all pass.
export function passHatK(n, c, k) {
  let p = 1;
  for (let i = 0; i < k; i++) p *= Math.max(0, c - i) / (n - i);
  return p;
}

// Summary of a model's cases, for the trend line.
export function summarize(cases, k) {
  const names = Object.keys(cases).sort();
  const runs = names.flatMap((n) => cases[n].passed);
  return {
    cases: names.length,
    k,
    mean_score: r4(mean(names.map((n) => mean(cases[n].scores)))),
    pass_rate: r4(runs.filter(Boolean).length / runs.length),
    pass_hat_k: r4(mean(names.map((n) => passHatK(cases[n].passed.length, cases[n].passed.filter(Boolean).length, k)))),
    flaky: names.filter((n) => isFlaky(cases[n])),
  };
}

// The verdict on one model's regression cases: { <case>: { passed: [..] } }.
export function judge(cases) {
  const names = Object.keys(cases).sort();
  const empty = names.filter((n) => !cases[n].passed.length);
  if (empty.length) throw new Error(`no scored run of ${empty.join(', ')}`);
  const failedEveryRun = names.filter((n) => !cases[n].passed.some(Boolean));
  const failedFirstRun = names.filter((n) => !cases[n].passed[0]);
  const reasons = [];
  const warnings = [];
  if (names.length < RULE.minCases) {
    return { verdict: 'insufficient-data', reasons: [`${names.length} regression case(s), fewer than ${RULE.minCases}: no verdict`], warnings, cases: names.length, failed_every_run: failedEveryRun, failed_first_run: failedFirstRun };
  }
  if (failedEveryRun.length >= RULE.failedEveryRun) reasons.push(`${failedEveryRun.length} cases failed every run (${RULE.failedEveryRun} block): ${failedEveryRun.join(', ')}`);
  else if (failedEveryRun.length) warnings.push(`1 case failed every run (${RULE.failedEveryRun} block): ${failedEveryRun[0]}`);
  if (failedFirstRun.length >= RULE.failedFirstRun) reasons.push(`${failedFirstRun.length} cases failed the first run (${RULE.failedFirstRun} block): ${failedFirstRun.join(', ')}`);
  return { verdict: reasons.length ? 'failed' : 'passed', reasons, warnings, cases: names.length, failed_every_run: failedEveryRun, failed_first_run: failedFirstRun };
}

function compareModel(oldM, newM, reportOnly, gates) {
  const names = Object.keys(newM.cases).sort();
  if (!names.length) throw new Error('no cases');
  const gating = names.filter((n) => !reportOnly.has(n));
  const verdict = judge(Object.fromEntries(gating.map((n) => [n, newM.cases[n]])));
  if (!gates) Object.assign(verdict, { verdict: 'report-only', reasons: [], warnings: [] });
  const rows = [...gating, ...names.filter((n) => reportOnly.has(n))].map((name) => {
    const n = newM.cases[name];
    const o = oldM?.cases[name];
    const next = n.scores.length ? mean(n.scores) : 0;
    const old = o?.scores.length ? mean(o.scores) : null;
    return {
      name,
      old_mean: old == null ? null : r4(old),
      new_mean: r4(next),
      diff: old == null ? null : r4(next - old),
      old_passed: o?.passed ?? [],
      new_passed: n.passed,
      ...(reportOnly.has(name) ? { report_only: true } : {}),
    };
  });
  const paired = rows.filter((r) => r.diff != null && !r.report_only);
  return {
    ...verdict,
    n_paired: paired.length,
    mean_delta: paired.length ? r4(mean(paired.map((r) => r.diff))) : null,
    only_old: Object.keys(oldM?.cases ?? {}).filter((n) => !(n in newM.cases)).sort(),
    rows,
  };
}

export function compare(oldSet, newSet, { gateModels, oldLabel, newLabel } = {}) {
  const reportOnly = reportOnlyCases(newSet);
  const models = {};
  for (const [m, newM] of Object.entries(newSet.models)) {
    try {
      models[m] = compareModel(oldSet?.models[m], newM, reportOnly, !gateModels || gateModels.includes(m));
    } catch (err) {
      throw new Error(`${m}: ${err.message}`);
    }
  }
  const verdicts = Object.values(models).map((r) => r.verdict).filter((v) => v !== 'report-only');
  if (!Object.keys(models).length) throw new Error('no model in the new results');
  return {
    verdict: ['failed', 'passed', 'insufficient-data'].find((v) => verdicts.includes(v)) ?? 'report-only',
    rule: RULE,
    old: oldSet ? { label: oldLabel ?? null, claude_code: oldSet.claude_code ?? null } : null,
    new: { label: newLabel ?? null, claude_code: newSet.claude_code ?? null },
    models,
  };
}

const signed = (x, d) => (x >= 0 ? '+' : '') + x.toFixed(d);
const pf = (passed) => passed.map((p) => (p ? 'P' : 'F')).join('') || '-';

export function formatText(res) {
  const side = (s) => `${s.label ?? '?'}${s.claude_code ? ` (Claude Code ${s.claude_code})` : ''}`;
  const out = [`Eval results: ${side(res.new)}${res.old ? `, next to ${side(res.old)}` : ''}`];
  for (const [model, r] of Object.entries(res.models)) {
    out.push('', `== ${model}: ${r.verdict} ==`);
    const rows = [['CASE', 'OLD', 'NEW', 'DIFF', 'OLD RUNS', 'NEW RUNS', '']];
    for (const c of r.rows) {
      const note = [
        c.report_only && 'report-only',
        r.failed_every_run.includes(c.name) ? 'FAILED EVERY RUN' : r.failed_first_run.includes(c.name) && 'failed the first run',
      ].filter(Boolean).join(', ');
      rows.push([c.name, c.old_mean?.toFixed(2) ?? '-', c.new_mean.toFixed(2), c.diff == null ? '-' : signed(c.diff, 2), pf(c.old_passed), pf(c.new_passed), note]);
    }
    const w = rows[0].map((_, i) => Math.max(...rows.map((row) => row[i].length)));
    for (const row of rows) out.push(row.map((v, i) => v.padEnd(w[i])).join('  ').trimEnd());
    out.push(`regression cases ${r.cases} · failed every run ${r.failed_every_run.length} · failed the first run ${r.failed_first_run.length}` +
      (r.n_paired ? ` · mean score change ${signed(r.mean_delta, 3)} over ${r.n_paired} (not in the verdict)` : ''));
    if (r.only_old.length) out.push(`only in old: ${r.only_old.join(', ')}`);
    for (const reason of r.reasons) out.push(`  ${reason}`);
    for (const x of r.warnings) out.push(`  warning: ${x}`);
  }
  out.push('', `Verdict: ${res.verdict}`);
  return out.join('\n');
}

function main() {
  let res;
  try {
    const pos = [];
    const o = {};
    const argv = process.argv.slice(2);
    for (let i = 0; i < argv.length; i++) {
      const a = argv[i];
      if (a === '--json') o.json = true;
      else if (['--case', '--gate-models', '--old-label', '--new-label'].includes(a)) {
        if (i + 1 >= argv.length) throw new Error(`${a} needs a value`);
        o[a] = argv[++i];
      } else if (a.startsWith('--')) throw new Error(`unknown option ${a}`);
      else pos.push(a);
    }
    if (pos.length !== 2) throw new Error('usage: compare.mjs <old|-> <new> [--json] [--case glob] [--gate-models a,b] [--old-label L] [--new-label L]');
    const load = (p) => filterCases(loadSet(p), o['--case']);
    res = compare(pos[0] === '-' ? null : load(pos[0]), load(pos[1]), {
      gateModels: o['--gate-models']?.split(',').filter(Boolean),
      oldLabel: o['--old-label'] ?? pos[0],
      newLabel: o['--new-label'] ?? pos[1],
    });
    process.stdout.write((o.json ? JSON.stringify(res, null, 2) : formatText(res)) + '\n');
  } catch (err) {
    console.error(`compare: ${err.message}`);
    process.exit(2);
  }
  process.exit(res.verdict === 'failed' ? 1 : 0);
}

if (process.argv[1] && realpathSync(process.argv[1]) === fileURLToPath(import.meta.url)) main();
