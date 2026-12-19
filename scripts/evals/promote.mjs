#!/usr/bin/env node
// Promotion report (#721): which capability cases meet the promotion rule,
// and which regression cases fell below 1.0 in the latest baseline.
//
// The rule (evals/README.md, "Tiers"): a capability case moves to regression
// after passing --min (default 5) releases in a row on --model (default
// sonnet). The runs come from every revision of every quality/baselines/ file
// that git stores, and the working copy: a later release check can re-run a
// case on an old tag and write a pass over its failure, so a release fails
// when any stored run of it failed. A release counts only when its tag
// already contains the case; an older plugin re-run on a case added later
// says nothing about how stable the case is, and neither does one whose
// graders at that tag all pass an empty session (#717).
//
// Usage: node scripts/evals/promote.mjs [--model sonnet] [--min 5] [--json]
// Run inside the repo. Exit 0, or 2 on a usage or git error.

import fs from 'node:fs';
import path from 'node:path';
import { execFileSync } from 'node:child_process';
import { promptTags } from './results.mjs';

const die = (msg) => { console.error(`promote: ${msg}`); process.exit(2); };
const args = process.argv.slice(2);
const o = { model: 'sonnet', min: 5, json: false };
for (let i = 0; i < args.length; i++) {
  if (args[i] === '--model') o.model = args[++i];
  else if (args[i] === '--min') o.min = Number(args[++i]);
  else if (args[i] === '--json') o.json = true;
  else die(`unknown argument: ${args[i]}`);
}
if (!o.model) die('--model needs a name');
if (!Number.isInteger(o.min) || o.min < 1) die('--min needs a positive integer');

const git = (...a) => execFileSync('git', a, { encoding: 'utf8', stdio: ['ignore', 'pipe', 'ignore'], maxBuffer: 1 << 28 });
let root;
try { root = git('rev-parse', '--show-toplevel').trim(); } catch { die('not inside a git work tree'); }
const evalsDir = path.join(root, 'evals');
const baseDir = 'quality/baselines';

// Tiers from the case files now: manual cases are never candidates.
const tiers = {};
if (fs.existsSync(evalsDir)) {
  for (const e of fs.readdirSync(evalsDir, { withFileTypes: true })) {
    if (!e.isDirectory() || e.name.startsWith('_')) continue;
    const tags = promptTags(path.join(evalsDir, e.name, 'prompt.md'));
    if (tags.includes('manual')) continue;
    if (tags.includes('capability')) tiers[e.name] = 'capability';
    else if (tags.includes('regression')) tiers[e.name] = 'regression';
  }
}

// Every stored revision, newest first; the working copy is newer than any.
const docs = [];
const parse = (text) => { try { return JSON.parse(text); } catch { return null; } };
if (fs.existsSync(path.join(root, baseDir))) {
  for (const f of fs.readdirSync(path.join(root, baseDir)).filter((f) => f.endsWith('.json'))) {
    const d = parse(fs.readFileSync(path.join(root, baseDir, f), 'utf8'));
    if (d) docs.push(d);
  }
}
let log = '';
try { log = git('-C', root, 'log', '--format=%H', '--name-only', '--', baseDir); } catch { die('git log failed'); }
let sha = '';
for (const line of log.split('\n')) {
  if (/^[0-9a-f]{40}$/.test(line)) { sha = line; continue; }
  if (!line.endsWith('.json')) continue;
  let text;
  try { text = git('-C', root, 'show', `${sha}:${line}`); } catch { continue; }   // deleted in this commit
  const d = parse(text);
  if (d) docs.push(d);
}

// Per release: whether any stored run of each case failed, and the run
// count of its newest revision.
const releases = new Map();   // version -> { tag, failed: {case: bool}, runs: {case: n} }
for (const d of docs) {
  const cases = d?.models?.[o.model]?.cases;
  if (!d?.version || !cases) continue;
  if (!releases.has(d.version)) releases.set(d.version, { tag: d.tag ?? `v${d.version}`, failed: {}, runs: {} });
  const r = releases.get(d.version);
  for (const [c, v] of Object.entries(cases)) {
    const passed = Array.isArray(v.passed) ? v.passed : [];
    if (!passed.length) continue;
    r.failed[c] = (r.failed[c] ?? false) || passed.some((p) => !p);
    if (!(c in r.runs)) r.runs[c] = passed;   // newest revision first
  }
}
const semver = (v) => v.split(/[.-]/).map((x) => (/^\d+$/.test(x) ? Number(x) : x));
const order = [...releases.keys()].sort((a, b) => {
  const x = semver(a), y = semver(b);
  for (let i = 0; i < Math.max(x.length, y.length); i++) if (x[i] !== y[i]) return (x[i] ?? 0) < (y[i] ?? 0) ? -1 : 1;
  return 0;
});

// A release counts for a case when its tag has the case and a grader that an
// empty session fails (#717): max: 0, not_contains and exists: false graders
// pass a session that did nothing, so a streak on them alone says nothing.
const absence = (g) => /^max:\s*0\s*$/m.test(g) || /^match:\s*not_contains\s*$/m.test(g) || /^exists:\s*false\s*$/m.test(g);
const counted = new Map();
const counts = (tag, c) => {
  const k = `${tag}\0${c}`;
  if (!counted.has(k)) {
    let yes = false;
    try {
      const files = git('-C', root, 'ls-tree', '--name-only', `${tag}:evals/${c}/graders`).split('\n').filter((f) => f.endsWith('.md'));
      yes = files.some((f) => !absence(git('-C', root, 'show', `${tag}:evals/${c}/graders/${f}`)));
    } catch { /* the tag lacks the case */ }
    counted.set(k, yes);
  }
  return counted.get(k);
};

const promote = [], capability = [], below = [];
for (const [c, tier] of Object.entries(tiers).sort()) {
  if (tier === 'capability') {
    let streak = 0, from = null, to = null, runs = 0;
    for (const v of order) {
      const r = releases.get(v);
      if (!(c in r.failed) || !counts(r.tag, c)) continue;
      if (r.failed[c]) { streak = 0; from = null; runs = 0; continue; }
      streak++; from ??= v; to = v; runs += r.runs[c].length;
    }
    if (!streak) continue;
    const row = { case: c, streak, from, to, runs };
    (streak >= o.min ? promote : capability).push(row);
  } else {
    const v = [...order].reverse().find((x) => c in releases.get(x).runs);
    if (!v) continue;
    const runs = releases.get(v).runs[c];
    const ok = runs.filter(Boolean).length;
    if (ok < runs.length) below.push({ case: c, version: v, passed: ok, runs: runs.length });
  }
}
capability.sort((a, b) => b.streak - a.streak || a.case.localeCompare(b.case));

if (o.json) {
  console.log(JSON.stringify({ model: o.model, min: o.min, releases: order, promote, capability, below }, null, 2));
  process.exit(0);
}
const span = (r) => `${r.streak} releases in a row (v${r.from} to v${r.to}, ${r.runs} runs)`;
console.log(`promote: ${o.model}, ${order.length} releases, a streak of ${o.min} promotes`);
for (const r of promote) console.log(`PROMOTE ${r.case}: ${span(r)}`);
for (const r of below) console.log(`BELOW ${r.case}: v${r.version} passed ${r.passed} of ${r.runs} runs`);
for (const r of capability) console.log(`capability ${r.case}: ${span(r)}`);
if (!promote.length && !below.length) console.log('promote: no capability case to promote and no regression case below 1.0');
