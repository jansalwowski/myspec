#!/usr/bin/env node
// Compare two eval result sets case by case: did the plugin regress?
//
// Usage:
//   node scripts/evals/compare.mjs <old> <new> [--json] [--k N] [--seed N]
//        [--resamples N] [--min-paired N] [--min-flagged N] [--case-drop X]
//        [--sign-alpha X] [--case <glob>] [--old-label L] [--new-label L]
//
// <old> and <new> are each a run.sh results directory or a baseline file
// (quality/baselines/v<X.Y.Z>.json); see results.mjs. Per model present in
// both, over the cases present in both (paired cases):
//
//   per-case mean score, old and new, and the paired difference new - old
//   mean paired delta with a paired-bootstrap 95% CI: resample the paired
//     differences with replacement, --resamples times (default 10000), with a
//     seeded mulberry32 RNG (default seed 42), so the output is deterministic;
//     CI = [sorted[floor(0.025 B)], sorted[ceil(0.975 B) - 1]]
//   sign test: exact two-sided binomial p over non-tied differences
//   pass@k = 1 - C(n-c,k)/C(n,k) and pass^k = C(c,k)/C(n,k) per case, averaged
//     over paired cases; n runs, c passing runs (every scored grader passed),
//     k = --k or the fewest runs any paired case has (reported, not a verdict input)
//   flaky cases: mixed pass/fail across runs
//   cases in only one set: listed, excluded from every paired statistic
//
// A case REGRESSED when either
//   - it passed every run in the baseline (at least 1 run) and now passes
//     none of at least 2 runs, or
//   - its mean score fell by at least --case-drop (default 0.67).
//
// Verdict per model:
//   insufficient-data  fewer than --min-paired paired cases (default 5)
//   regressed          at least --min-flagged cases regressed (default 2), or the
//                      CI lies entirely below 0 AND the sign test p <= --sign-alpha
//                      (default 0.05). A CI whose upper bound is exactly 0 (every
//                      moved case moved down, the rest tied) is not "below 0";
//                      the per-case rule covers those drops.
//   improved           CI lies entirely above 0 and no case regressed
//   no-change          otherwise; a single regressed case is printed as a warning
// Calibration (scripts/evals/calibrate.mjs, RELEASING.md): the A/A false-alarm
// rate stays at or below 5% on Sonnet- and Haiku-like suites.
// Overall verdict: regressed if any model regressed, insufficient-data if every
// model is, else improved if any improved, else no-change.
//
// Capability cases are report-only: a case the new set's evals.tiers marks
// capability (a baseline file; results directories carry no tiers) is shown
// with its diff and any drop, but stays out of the paired statistics, the
// regressed-case count, pass@k/pass^k and the verdict. The release suite runs
// capability cases once (`runs: 1`), regression cases 3 times, or, for a model
// in "adaptiveModels", once and 3 times only when that run failed. A passing
// single run therefore counts as stable: under the old 2-run minimum, two
// adaptive sides could never flag a broken case (calibrate.mjs).
//
// Exit status: 0 improved, no-change or insufficient-data · 1 regressed ·
// 2 bad input (unreadable set, no model or no case in common, --k above the
// run count).

import { realpathSync } from 'node:fs';
import { fileURLToPath } from 'node:url';
import { filterCases, loadSet, reportOnlyCases } from './results.mjs';

export const DEFAULTS = { seed: 42, resamples: 10000, minPaired: 5, minFlagged: 2, caseDrop: 0.67, signAlpha: 0.05, stablePassMax: 0, minStableRuns: 1 };

export function mulberry32(seed) {
  let a = seed >>> 0;
  return function next() {
    a = (a + 0x6d2b79f5) | 0;
    let t = Math.imul(a ^ (a >>> 15), 1 | a);
    t = (t + Math.imul(t ^ (t >>> 7), 61 | t)) ^ t;
    return ((t ^ (t >>> 14)) >>> 0) / 4294967296;
  };
}

export function choose(n, k) {
  if (k < 0 || k > n) return 0;
  let r = 1;
  for (let i = 1; i <= k; i++) r = (r * (n - k + i)) / i;
  return Math.round(r);
}

export const passAtK = (n, c, k) => (n - c < k ? 1 : 1 - choose(n - c, k) / choose(n, k));
export const passHatK = (n, c, k) => choose(c, k) / choose(n, k);

const mean = (xs) => xs.reduce((s, x) => s + x, 0) / xs.length;
const EPS = 1e-9;

export function bootstrapCI(diffs, { seed, resamples }) {
  const n = diffs.length;
  const rng = mulberry32(seed);
  const means = new Array(resamples);
  for (let b = 0; b < resamples; b++) {
    let s = 0;
    for (let i = 0; i < n; i++) s += diffs[Math.floor(rng() * n)];
    means[b] = s / n;
  }
  means.sort((x, y) => x - y);
  return [means[Math.floor(0.025 * resamples)], means[Math.ceil(0.975 * resamples) - 1]];
}

export function signTest(diffs) {
  const pos = diffs.filter((d) => d > EPS).length;
  const neg = diffs.filter((d) => d < -EPS).length;
  const m = pos + neg;
  let p = 1;
  if (m > 0) {
    let tail = 0;
    for (let i = 0; i <= Math.min(pos, neg); i++) tail += choose(m, i);
    p = Math.min(1, (2 * tail) / 2 ** m);
  }
  return { pos, neg, ties: diffs.length - m, p };
}

const r4 = (x) => Math.round(x * 1e4) / 1e4;
const countPassed = (c) => c.passed.filter(Boolean).length;
const isFlaky = (c) => c.passed.some(Boolean) && !c.passed.every(Boolean);

// Summary of one model's cases in one set (used for each side and the trend line).
export function summarize(cases, k) {
  const names = Object.keys(cases).sort();
  const runs = names.flatMap((n) => cases[n].passed);
  return {
    cases: names.length,
    k,
    mean_score: r4(mean(names.map((n) => mean(cases[n].scores)))),
    pass_rate: r4(runs.filter(Boolean).length / runs.length),
    pass_at_k: r4(mean(names.map((n) => passAtK(cases[n].passed.length, countPassed(cases[n]), k)))),
    pass_hat_k: r4(mean(names.map((n) => passHatK(cases[n].passed.length, countPassed(cases[n]), k)))),
    flaky: names.filter((n) => isFlaky(cases[n])),
  };
}

// Mean score and pass rate over every run of the named cases (no k: report-only
// cases run once, so pass^k means nothing there).
function looseSummary(cases, names) {
  const runs = names.flatMap((n) => cases[n].passed);
  return {
    cases: names.length,
    mean_score: names.length ? r4(mean(names.map((n) => mean(cases[n].scores)))) : null,
    pass_rate: runs.length ? r4(runs.filter(Boolean).length / runs.length) : null,
  };
}

export function compareModel(oldM, newM, opts) {
  const reportOnly = opts.reportOnly ?? new Set();
  const oldNames = Object.keys(oldM.cases);
  const newNames = Object.keys(newM.cases);
  const all = oldNames.filter((n) => n in newM.cases).sort();
  const onlyOld = oldNames.filter((n) => !(n in newM.cases)).sort();
  const onlyNew = newNames.filter((n) => !(n in oldM.cases)).sort();
  if (all.length === 0) throw new Error('no cases in common');
  // Paired cases are the gating ones; capability cases are listed apart.
  const paired = all.filter((n) => !reportOnly.has(n));
  const side = all.filter((n) => reportOnly.has(n));
  const runCounts = (paired.length ? paired : all).flatMap((n) => [oldM.cases[n].passed.length, newM.cases[n].passed.length]);
  const minRuns = Math.min(...runCounts);
  const k = opts.k ?? minRuns;
  if (!(k >= 1) || k > minRuns) throw new Error(`k=${k} but some paired case has only ${minRuns} run(s)`);

  const row = (name) => {
    const o = oldM.cases[name];
    const n = newM.cases[name];
    const oldMean = mean(o.scores);
    const newMean = mean(n.scores);
    return { name, old_mean: oldMean, new_mean: newMean, diff: newMean - oldMean, old_passed: o.passed, new_passed: n.passed };
  };
  const cases = paired.map(row);
  const sideCases = side.map(row);
  const diffs = cases.map((c) => c.diff);
  const ci = diffs.length ? bootstrapCI(diffs, opts) : [0, 0];
  const pick = (m, names) => Object.fromEntries(names.map((n) => [n, m.cases[n]]));
  const oldS = paired.length ? summarize(pick(oldM, paired), k) : looseSummary(oldM.cases, []);
  const newS = paired.length ? summarize(pick(newM, paired), k) : looseSummary(newM.cases, []);

  // Per-case regression flags. A case counts when it was stable in the
  // baseline (every run passed, at least minStableRuns runs) and now fails
  // every one of at least 2 runs, or when its mean score fell by at least caseDrop.
  const flagged = [];
  const flagCase = (c) => {
    const no = c.old_passed.length;
    const nn = c.new_passed.length;
    const co = c.old_passed.filter(Boolean).length;
    const cn = c.new_passed.filter(Boolean).length;
    if (no >= opts.minStableRuns && nn >= 2 && co === no && cn / nn <= opts.stablePassMax + EPS) {
      c.flag = `was ${pf(c.old_passed)}, now ${pf(c.new_passed)}`;
    } else if (-c.diff >= opts.caseDrop - EPS) {
      c.flag = `mean score ${c.old_mean.toFixed(2)} -> ${c.new_mean.toFixed(2)}`;
    }
  };
  for (const c of cases) {
    flagCase(c);
    if (c.flag) flagged.push(c.name);
  }
  for (const c of sideCases) flagCase(c);
  const sign = signTest(diffs);

  const reasons = [];
  const warnings = [];
  let verdict = 'no-change';
  if (paired.length < opts.minPaired) {
    verdict = 'insufficient-data';
    reasons.push(`${paired.length} paired case(s), fewer than ${opts.minPaired}: no verdict`);
  } else {
    for (const c of sideCases) if (c.flag) warnings.push(`capability case ${c.name}: ${c.flag} (report-only, not counted)`);
    if (flagged.length >= opts.minFlagged) {
      reasons.push(`${flagged.length} case(s) regressed (at least ${opts.minFlagged}): ${flagged.join(', ')}`);
    } else if (flagged.length) {
      warnings.push(`1 case regressed, below the ${opts.minFlagged}-case threshold: ${flagged[0]}`);
    }
    // A CI touching 0 (upper bound exactly 0) happens when every moved case
    // moved down and the rest tied; it is not "entirely below 0". Those
    // drops are what the per-case rule is for.
    if (ci[1] < -EPS && sign.p <= opts.signAlpha) {
      reasons.push(`paired-delta 95% CI [${fmt(ci[0])}, ${fmt(ci[1])}] lies entirely below 0 and the sign test agrees (p=${r4(sign.p)})`);
    }
    if (reasons.length) verdict = 'regressed';
    else if (ci[0] > EPS && flagged.length === 0) {
      verdict = 'improved';
      reasons.push(`paired-delta 95% CI [${fmt(ci[0])}, ${fmt(ci[1])}] lies entirely above 0`);
    }
  }

  return {
    verdict,
    reasons,
    warnings,
    regressed_cases: flagged,
    k,
    n_paired: paired.length,
    mean_delta: diffs.length ? r4(mean(diffs)) : 0,
    ci: [r4(ci[0]), r4(ci[1])],
    sign: { ...sign, p: r4(sign.p) },
    old: oldS,
    new: newS,
    only_old: onlyOld,
    only_new: onlyNew,
    cases: cases.map((c) => ({ ...c, old_mean: r4(c.old_mean), new_mean: r4(c.new_mean), diff: r4(c.diff) })),
    report_only: {
      old: looseSummary(oldM.cases, side),
      new: looseSummary(newM.cases, side),
      cases: sideCases.map((c) => ({ ...c, old_mean: r4(c.old_mean), new_mean: r4(c.new_mean), diff: r4(c.diff) })),
    },
  };
}

export function compare(oldSet, newSet, options = {}) {
  const opts = { ...DEFAULTS, ...options };
  const oldModels = Object.keys(oldSet.models);
  const newModels = Object.keys(newSet.models);
  const common = oldModels.filter((m) => newModels.includes(m));
  if (common.length === 0) throw new Error(`no model in common (old: ${oldModels.join(',') || '-'}; new: ${newModels.join(',') || '-'})`);
  const models = {};
  const reportOnly = opts.reportOnly ?? reportOnlyCases(newSet);
  // A changed capability case is not re-run on the old side (#927), so its old
  // score measured something else: list it as only in new. A gating case is
  // re-run, and its old hash is then the new one.
  const [was, now] = [oldSet.evals?.inputs ?? {}, newSet.evals?.inputs ?? {}];
  const stale = (c) => reportOnly.has(c) && was[c] && now[c] && was[c] !== now[c];
  for (const m of common) {
    try {
      const old = oldSet.models[m];
      const cases = Object.fromEntries(Object.entries(old.cases).filter(([c]) => !stale(c)));
      models[m] = compareModel({ ...old, cases }, newSet.models[m], { ...opts, reportOnly });
    } catch (err) {
      throw new Error(`${m}: ${err.message}`);
    }
  }
  const verdicts = Object.values(models).map((r) => r.verdict);
  const verdict = verdicts.includes('regressed')
    ? 'regressed'
    : verdicts.every((v) => v === 'insufficient-data')
      ? 'insufficient-data'
      : verdicts.includes('improved')
        ? 'improved'
        : 'no-change';
  return {
    verdict,
    seed: opts.seed,
    resamples: opts.resamples,
    rule: { min_paired: opts.minPaired, min_flagged: opts.minFlagged, case_drop: opts.caseDrop, sign_alpha: opts.signAlpha },
    old: { label: opts.oldLabel ?? null, claude_code: oldSet.claude_code ?? null },
    new: { label: opts.newLabel ?? null, claude_code: newSet.claude_code ?? null },
    only_old_models: oldModels.filter((m) => !newModels.includes(m)),
    only_new_models: newModels.filter((m) => !oldModels.includes(m)),
    models,
  };
}

function fmt(x, d = 3) {
  const s = x.toFixed(d);
  return x >= 0 ? `+${s}` : s;
}
const pf = (passed) => passed.map((p) => (p ? 'P' : 'F')).join('');

export function formatText(res) {
  const out = [];
  const side = (s) => `${s.label ?? '?'}${s.claude_code ? ` (Claude Code ${s.claude_code})` : ''}`;
  out.push(`Eval comparison: ${side(res.old)} -> ${side(res.new)}`);
  const u = res.rule;
  out.push(`paired bootstrap ${res.resamples} resamples, seed ${res.seed} · regressed = >=${u.min_flagged} regressed cases, or CI < 0 with sign p <= ${u.sign_alpha} · min ${u.min_paired} paired cases`);
  for (const [model, r] of Object.entries(res.models)) {
    out.push('', `== ${model}: ${r.verdict} ==`);
    const rows = [['CASE', 'OLD', 'NEW', 'DIFF', 'OLD RUNS', 'NEW RUNS', 'REGRESSED']];
    for (const c of r.cases) rows.push([c.name, c.old_mean.toFixed(2), c.new_mean.toFixed(2), fmt(c.diff, 2), pf(c.old_passed), pf(c.new_passed), c.flag ?? '']);
    for (const c of r.report_only?.cases ?? []) {
      rows.push([c.name, c.old_mean.toFixed(2), c.new_mean.toFixed(2), fmt(c.diff, 2), pf(c.old_passed), pf(c.new_passed), `capability, report-only${c.flag ? `: ${c.flag}` : ''}`]);
    }
    const w = rows[0].map((_, i) => Math.max(...rows.map((row) => row[i].length)));
    for (const row of rows) out.push(row.map((v, i) => v.padEnd(w[i])).join('  ').trimEnd());
    out.push(
      `paired cases ${r.n_paired} · mean delta ${fmt(r.mean_delta)}  95% CI [${fmt(r.ci[0])}, ${fmt(r.ci[1])}]` +
        ` · sign test +${r.sign.pos}/-${r.sign.neg} (${r.sign.ties} ties) p=${r.sign.p.toFixed(4)}`,
    );
    if (r.n_paired) out.push(
      `pass@${r.k} ${r.old.pass_at_k.toFixed(2)} -> ${r.new.pass_at_k.toFixed(2)} · pass^${r.k} ${r.old.pass_hat_k.toFixed(2)} -> ${r.new.pass_hat_k.toFixed(2)}` +
        ` · mean score ${r.old.mean_score.toFixed(2)} -> ${r.new.mean_score.toFixed(2)}`,
    );
    out.push(`flaky: old [${(r.old.flaky ?? []).join(', ')}] · new [${(r.new.flaky ?? []).join(', ')}]`);
    const ro = r.report_only;
    if (ro?.cases.length) {
      out.push(`report-only (capability) ${ro.cases.length} case(s), not in the verdict · mean score ${ro.old.mean_score.toFixed(2)} -> ${ro.new.mean_score.toFixed(2)} · pass rate ${ro.old.pass_rate.toFixed(2)} -> ${ro.new.pass_rate.toFixed(2)}`);
    }
    if (r.only_old.length) out.push(`only in old (excluded): ${r.only_old.join(', ')}`);
    if (r.only_new.length) out.push(`only in new (excluded): ${r.only_new.join(', ')}`);
    for (const reason of r.reasons) out.push(`  ${reason}`);
    for (const w of r.warnings) out.push(`  warning: ${w}`);
  }
  if (res.only_old_models.length) out.push('', `models only in old (not compared): ${res.only_old_models.join(', ')}`);
  if (res.only_new_models.length) out.push('', `models only in new (not compared): ${res.only_new_models.join(', ')}`);
  out.push('', `Verdict: ${res.verdict}`);
  return out.join('\n');
}

function parseArgs(argv) {
  const pos = [];
  const o = {};
  for (let i = 0; i < argv.length; i++) {
    const a = argv[i];
    const val = () => {
      if (i + 1 >= argv.length) throw new Error(`${a} needs a value`);
      return argv[++i];
    };
    const num = () => {
      const v = Number(val());
      if (!Number.isFinite(v)) throw new Error(`${a} needs a number`);
      return v;
    };
    if (a === '--json') o.json = true;
    else if (a === '--k') o.k = num();
    else if (a === '--seed') o.seed = num();
    else if (a === '--resamples') o.resamples = num();
    else if (a === '--min-paired') o.minPaired = num();
    else if (a === '--min-flagged') o.minFlagged = num();
    else if (a === '--case-drop') o.caseDrop = num();
    else if (a === '--sign-alpha') o.signAlpha = num();
    else if (a === '--case') o.caseGlob = val();
    else if (a === '--old-label') o.oldLabel = val();
    else if (a === '--new-label') o.newLabel = val();
    else if (a.startsWith('--')) throw new Error(`unknown option ${a}`);
    else pos.push(a);
  }
  if (pos.length !== 2) throw new Error('usage: compare.mjs <old> <new> [--json] [--k N] [--seed N] [--resamples N] [--min-paired N] [--min-flagged N] [--case-drop X] [--sign-alpha X] [--case glob]');
  return { pos, o };
}

function main() {
  let res;
  try {
    const { pos, o } = parseArgs(process.argv.slice(2));
    const oldSet = filterCases(loadSet(pos[0]), o.caseGlob);
    const newSet = filterCases(loadSet(pos[1]), o.caseGlob);
    const opts = Object.fromEntries(Object.entries(o).filter(([, v]) => v !== undefined));
    res = compare(oldSet, newSet, { ...opts, oldLabel: o.oldLabel ?? pos[0], newLabel: o.newLabel ?? pos[1] });
    process.stdout.write((o.json ? JSON.stringify(res, null, 2) : formatText(res)) + '\n');
  } catch (err) {
    console.error(`compare: ${err.message}`);
    process.exit(2);
  }
  process.exit(res.verdict === 'regressed' ? 1 : 0);
}

if (process.argv[1] && realpathSync(process.argv[1]) === fileURLToPath(import.meta.url)) main();
