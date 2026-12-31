#!/usr/bin/env node
// Monte Carlo calibration of compare.mjs's release rule: how often does it
// block when nothing is wrong, and how often does it catch cases that broke or
// got worse? Seeded, so the numbers are reproducible.
//
// Usage: node scripts/evals/calibrate.mjs [--trials N] [--json]
//
// A suite is a list of pass probabilities, one per case. It runs as the release
// suite does: once, and twice more when that run failed. The suite has 44
// cases, 36 that pass 99% of their runs and 8 that pass 90%: 2.6% of first runs
// fail, against 2.9% over the recorded releases up to v3.22.0. Repeat this when
// the suite grows a lot: the rule counts cases, so more cases raise its false
// alarms. RELEASING.md records the output; scripts/tests/eval-compare.test.sh
// holds the bounds.

import { judge } from './compare.mjs';

const args = process.argv.slice(2);
const trials = Number(args[args.indexOf('--trials') + 1]) || 1000;

let state = 12345;
function random() { // mulberry32
  state = (state + 0x6d2b79f5) | 0;
  let t = Math.imul(state ^ (state >>> 15), 1 | state);
  t = (t + Math.imul(t ^ (t >>> 7), 61 | t)) ^ t;
  return ((t ^ (t >>> 14)) >>> 0) / 4294967296;
}

const suite = [...Array(36).fill(0.99), ...Array(8).fill(0.9)];

// <n> random cases now pass with probability <p> at most.
function blocks(n, p) {
  const worse = new Set();
  while (worse.size < n) worse.add(Math.floor(random() * suite.length));
  const cases = {};
  suite.forEach((q, i) => {
    const pass = () => random() < (worse.has(i) ? Math.min(p, q) : q);
    const passed = [pass()];
    if (!passed[0]) passed.push(pass(), pass());
    cases[`c${i}`] = { passed };
  });
  return judge(cases).verdict === 'failed';
}

const SCENARIOS = [
  ['nothing changed', 0, 1],
  ['1 case broken', 1, 0],
  ['2 cases broken', 2, 0],
  ['10 cases pass 50%', 10, 0.5],
  ['15 cases pass 50%', 15, 0.5],
  ['20 cases pass 80%', 20, 0.8],
];
const out = {};
for (const [name, n, p] of SCENARIOS) {
  let hit = 0;
  for (let t = 0; t < trials; t++) if (blocks(n, p)) hit++;
  out[name] = Math.round((1000 * hit) / trials) / 10;
}
if (args.includes('--json')) console.log(JSON.stringify(out));
else for (const [name, pct] of Object.entries(out)) console.log(`${name.padEnd(20)} blocked ${pct.toFixed(1)}%`);
