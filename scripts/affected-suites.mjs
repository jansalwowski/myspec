#!/usr/bin/env node
// affected-suites.mjs
// Prints the test suites a change can reach, one per line: the list behind
// `scripts/run-suites.sh --changed`. Run from the checkout's root.
//
// Usage: node scripts/affected-suites.mjs <changed file>...
//
// A suite is affected when it, or a script it reaches, names the changed file.
// A script reaches another when its text holds `/<file name>` outside comment
// lines; a suite also when it holds the name without its extension, as the
// no-jq suites and the loops over hooks do, or `<dir>/*`, and every file under
// a directory it names (`DIR=.../brainstorm-server`). For a file that is no
// script (a skill, a doc, a fixture) a suite is affected when its own text names
// the file or a directory it is in. A changed file outside docs/ and maintainer/
// that reaches no suite is named on stderr and selects every suite of its tree:
// those in its own tests/, else those that name its top directory, else all.
// This selects too much rather than too little, but it is a guess from text:
// CI runs every suite.
import { execFileSync } from 'node:child_process';
import { existsSync, readFileSync } from 'node:fs';
import { basename, dirname } from 'node:path';

const changed = process.argv.slice(2);
const files = execFileSync('git', ['ls-files', '-co', '--exclude-standard'], { encoding: 'utf8', maxBuffer: 1 << 28 })
  .split('\n').filter((f) => f && existsSync(f));
const isCode = (f) => (/^(lib|hooks|scripts|workflows|\.githooks|evals\/_fixtures)\//.test(f) || f === 'hooks.json')
  && !f.includes('/fixtures/');
const isSuite = (f) => /^(lib|hooks|scripts)\/tests\/[^/]+\.test\.sh$/.test(f);
const code = files.filter(isCode);
// A deleted or renamed file is still named by what used it.
const nodes = [...new Set([...code, ...changed.filter(isCode)])];
const stem = (f) => basename(f).replace(/(\.test)?\.\w+$/, '');
const group = (key) => {
  const m = new Map();
  for (const f of nodes) m.set(key(f), [...(m.get(key(f)) ?? []), f]);
  return m;
};
const byName = group(basename), byStem = group(stem), byDir = group(dirname);
// The directories a path is in that tell it apart: not the top one or tests/.
const dirsOf = (f) => dirname(f).split('/').slice(1).filter((d) => d !== 'tests');
const under = new Map();
for (const f of nodes) for (const d of dirsOf(f)) under.set(d, [...(under.get(d) ?? []), f]);
// `skills/x`, `$D/skills/x` and `"$D/skills"` name skills; `my-skills/` and the word do not.
const namesDir = (t, d) => new RegExp(`(?<![\\w.-])${d.replace(/\W/g, '\\$&')}/|/${d.replace(/\W/g, '\\$&')}(?![\\w.-])`).test(t);

const text = new Map(), reached = new Map();
for (const f of code) {
  const t = readFileSync(f, 'utf8').replace(/^\s*(#|\/\/|\*).*$/gm, '');
  const to = [];
  if (f.endsWith('.json') && f !== 'hooks.json') { reached.set(f, to); continue; } // a schema's prose
  // `stop-gate/run.sh` is the run.sh in a stop-gate/, not every run.sh.
  for (const [, d, n] of t.matchAll(/([\w.-]*)[}"']*\/([\w-]+(?:\.[\w-]+)*\.(?:sh|mjs|cjs|js|json|pl)|pre-\w+)\b/g)) {
    const all = byName.get(n) ?? [], there = all.filter((g) => basename(dirname(g)) === d);
    to.push(...(there.length ? there : all));
  }
  if (isSuite(f)) {
    text.set(f, t);
    for (const [w] of t.matchAll(/\w+(?:-\w+)+/g)) to.push(...(byStem.get(w) ?? []).filter((g) => !isSuite(g)));
    for (const [n] of t.matchAll(/\w+\/tests\/[\w-]+/g)) to.push(...nodes.filter((g) => g === `${n}.test.sh`));
    for (const [, d] of t.matchAll(/([\w./-]*\w)"?\/\*/g)) to.push(...(byDir.get(d.replace(/^\//, '')) ?? []));
    for (const [d, all] of under) if (namesDir(t, d)) to.push(...all);
  }
  reached.set(f, to);
}

const suites = code.filter(isSuite);
const reach = new Map(suites.map((s) => {
  const seen = new Set([s]);
  for (const f of seen) for (const g of reached.get(f) ?? []) seen.add(g);
  return [s, seen];
}));
const names = (suite, c) => {
  const top = c.split('/')[0];
  const dirs = isCode(`${top}/x`) ? dirsOf(c) : c.includes('/') ? [top] : [];
  return text.get(suite).includes(`/${basename(c)}`) || dirs.some((d) => namesDir(text.get(suite), d));
};
const treeOf = (c) => {
  const top = c.split('/')[0];
  const own = suites.filter((s) => s.startsWith(`${top}/tests/`));
  const naming = c.includes('/') ? suites.filter((s) => namesDir(text.get(s), top)) : [];
  return own.length ? own : naming.length ? naming : suites;
};
const picked = new Set();
for (const c of changed) {
  let hit = suites.filter((s) => (isCode(c) ? reach.get(s).has(c) : names(s, c)));
  if (!hit.length && !/^(docs|maintainer)\//.test(c)) {
    hit = treeOf(c);
    console.error(`affected-suites: no suite names ${c}: running the ${hit.length} suites of its tree`);
  }
  for (const s of hit) picked.add(s);
}
for (const s of suites) if (picked.has(s)) console.log(s);
