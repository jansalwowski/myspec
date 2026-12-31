#!/usr/bin/env node
// Release eval baselines (quality/baselines/v<X.Y.Z>.json) and the trend log
// (quality/trend.jsonl). Called by scripts/evals/release-check.sh.
//
//   write <results-dir> --out <file> --version X.Y.Z --evals-dir <evals/>
//         [--commit SHA] [--model-id alias=<id>|alias=!<why unresolved>]...
//         [--plugin-location claude-tmp|other]
//       Normalise a run.sh results dir into a baseline file. Its evals block
//       holds, per case that ran: the content hash of its directory without
//       case.yaml's generated project-instructions block (inputs) and its
//       stability tier (tiers). A model whose id could not be resolved is
//       stored with model_id_unresolved: <why>, never a null id. The judge
//       alias takes its id from the --model-id of the same alias
//       (judge_model_id, or judge_model_id_unresolved), which need not be a
//       model under test. --plugin-location records where the plugin under
//       test was loaded from (plugin_location; see location).
//
//   backfill <previous-baseline> <head-baseline> --dir <baselines/> --evals-dir <evals/> --out <file>
//       Write the old side of the comparison: <previous-baseline>, with each
//       capability case HEAD ran scored by the newest stored baseline, no
//       newer than the previous release, that has the same inputs, fixture,
//       model id and judge id. A case with none is dropped, and so is a
//       capability case HEAD did not run (counted in the output). Prints
//       "MODEL <alias> <old id> -> <new id>" for a model that changed.
//
//   measured --trend <trend.jsonl> --version X.Y.Z
//       Print the tag of the newest release, no newer than X.Y.Z, that ran its
//       own release check; nothing when there is none.
//
//   estimate --dir <baselines/> --evals-dir <evals/> --models a,b [--runs N]
//       Print the USD a run of every case would cost: the newest recorded
//       cost of each case that exists now, scaled to N runs with --runs.
//
//   trend --head <head-baseline> --out <trend.jsonl> [--compare <compare.json>]
//         [--gate true|false]
//       Append one line (replacing an earlier line for the same version):
//       version, date, per model {pass_rate, pass^k, k, mean_score, cost_usd,
//       duration_s, flaky[], regression: {the same over the regression cases
//       only, comparable between releases}} and, from compare.mjs --json,
//       release: {verdict, the cases that failed every run or their first, the mean
//       score change next to the previous release}.
//
//   lift-check <previous-baseline or ""> <head-baseline> --models a,b
//         --evals-dir <evals/> --tags a,b [--runs N]
//       Measure the with/without lift again? One line per model:
//         RUN <model> <reason>     no previous baseline, no lift for the model
//                                  in it, an id unresolved now or then, the
//                                  resolved id differs from the lift's, or the
//                                  tags, runs, or set or inputs hashes of the
//                                  cases carrying the tags differ
//         CARRY <model> <note>     otherwise: copy the stored lift
//
//   lift <head-baseline> [--results <with-without results dir>
//        --evals-dir <evals/> --tags a,b [--runs N]]
//        [--carry-from <previous-baseline> --carry-models a,b]
//       Write the "lift" block into <head-baseline> (in place) and print the
//       report. Per model: model_id, measured_on (version) and per case the
//       with-arm and without-arm scores and lift = mean(with) - mean(without).
//       A case with lift <= 0 is listed as having no lift. Carried models keep
//       their stored block, measured_on included.
//
//   append --from <file of lines> --out <trend.jsonl>
//       Append each line of --from (same-version lines replaced).
//
//   skip --version X.Y.Z --reason <text> --out <trend.jsonl>
//       Append {"version", "date", "skipped": "<reason>"}.
//
//   location <dir>
//       Print claude-tmp when <dir> (resolved, no symlinks) is under
//       Claude Code's temp dir /tmp/claude-<uid> (/private/tmp/... on macOS),
//       else other. release-check.sh passes it to write as --plugin-location.

import { execFileSync } from 'node:child_process';
import fs from 'node:fs';
import path from 'node:path';
import { summarize } from './compare.mjs';
import { caseTiers, evalsHashes, formatBaseline, loadArms, loadBaseline, loadResultsDir, promptTags } from './results.mjs';

const today = () => new Date().toISOString().slice(0, 10);
// Where the plugin under test sits on disk (#713): one case passed 7 of 20
// runs from Claude Code's temp dir (/tmp/claude-<uid>, /private/tmp on macOS)
// and 10 of 10 from the system temp dir, with the same code. No cause found.
const LOCATIONS = ['claude-tmp', 'other'];
const location = (dir) => (/^(?:\/private)?\/tmp\/claude-\d+(?:\/|$)/.test(dir) ? 'claude-tmp' : 'other');

function parse(argv) {
  const pos = [];
  const o = { modelId: [] };
  for (let i = 0; i < argv.length; i++) {
    const a = argv[i];
    if (!a.startsWith('--')) {
      pos.push(a);
      continue;
    }
    if (i + 1 >= argv.length) throw new Error(`${a} needs a value`);
    const v = argv[++i];
    const key = a.slice(2).replace(/-([a-z])/g, (_, c) => c.toUpperCase());
    if (key === 'modelId') o.modelId.push(v);
    else o[key] = v;
  }
  return { pos, o };
}

function need(o, ...keys) {
  for (const k of keys) if (o[k] === undefined) throw new Error(`--${k.replace(/[A-Z]/g, (c) => '-' + c.toLowerCase())} is required`);
}

const list = (s) => (s ? s.split(',').filter(Boolean) : []);
const readJson = (f) => JSON.parse(fs.readFileSync(f, 'utf8'));
const pickKeys = (obj, keys) => Object.fromEntries(keys.filter((k) => obj && k in obj).map((k) => [k, obj[k]]));

function write(pos, o) {
  if (pos.length !== 1) throw new Error('write <results-dir> --out <file> --version X.Y.Z --evals-dir <dir>');
  need(o, 'out', 'version', 'evalsDir');
  if (o.pluginLocation !== undefined && !LOCATIONS.includes(o.pluginLocation)) throw new Error(`--plugin-location must be one of ${LOCATIONS.join(', ')}`);
  const set = loadResultsDir(pos[0]);
  for (const m of Object.values(set.models)) m.model_id_unresolved = 'no --model-id given';
  // The judge's id comes from the --model-id of its alias, which need not be a
  // model under test: no eval result records the id the judge alias resolved to.
  let judge = set.judge_model ? { judge_model_id_unresolved: `no --model-id given for ${set.judge_model}` } : {};
  for (const pair of o.modelId) {
    const i = pair.indexOf('=');
    const alias = pair.slice(0, i);
    const id = pair.slice(i + 1);
    const resolved = id && !id.startsWith('!');
    if (alias === set.judge_model) judge = resolved ? { judge_model_id: id } : { judge_model_id_unresolved: id.slice(1) || 'unknown' };
    const m = set.models[alias];
    if (!m) continue;
    if (resolved) {
      m.model_id = id;
      delete m.model_id_unresolved;
    } else m.model_id_unresolved = id.slice(1) || 'unknown';
  }
  const { inputs } = evalsHashes(o.evalsDir);
  const ran = [...new Set(Object.values(set.models).flatMap((m) => Object.keys(m.cases)))].filter((c) => c in inputs);
  const doc = {
    schema: set.schema,
    version: o.version,
    tag: `v${o.version}`,
    commit: o.commit ?? null,
    date: today(),
    source: 'release',
    claude_code: set.claude_code,
    ...(o.pluginLocation ? { plugin_location: o.pluginLocation } : {}),
    runs: set.runs,
    judge_model: set.judge_model,
    ...judge,
    evals: { inputs: pickKeys(inputs, ran), tiers: pickKeys(caseTiers(o.evalsDir), ran) },
    models: set.models,
  };
  fs.mkdirSync(path.dirname(o.out), { recursive: true });
  fs.writeFileSync(o.out, formatBaseline(doc));
}

// X.Y.Z or X.Y.Z-rc.N; a final release is newer than its candidates.
const semver = (v) => {
  const [core, pre] = v.split('-');
  return [...core.split('.').map(Number), pre ? Number(pre.match(/\d+$/)?.[0] ?? 0) : Infinity];
};
// Sorts versions newest first; <= 0 when a is the same as b or newer.
function newerFirst(a, b) {
  const [x, y] = [semver(a), semver(b)];
  const i = x.findIndex((n, k) => n !== y[k]);
  return i < 0 ? 0 : y[i] - x[i];
}

// Stored release baselines in <dir>, newest version first.
function storedBaselines(dir) {
  if (!fs.existsSync(dir)) return [];
  return fs.readdirSync(dir).filter((f) => /^v\d+\.\d+\.\d+\.json$/.test(f))
    .map((f) => loadBaseline(path.join(dir, f)))
    .sort((a, b) => newerFirst(a.version, b.version));
}

// The old side of the comparison: <previous-baseline> with each capability
// case's score replaced by the newest stored one that measured the same thing,
// the same inputs, fixture, model and judge as HEAD. Without one the case has
// no old score.
function backfill(pos, o) {
  if (pos.length !== 2) throw new Error('backfill <previous-baseline> <head-baseline> --dir <baselines/> --evals-dir <evals/> --out <file>');
  need(o, 'dir', 'out', 'evalsDir');
  const prev = loadBaseline(pos[0]);
  const head = loadBaseline(pos[1]);
  const older = storedBaselines(o.dir).filter((b) => newerFirst(prev.version, b.version) <= 0);
  const sameFixture = fixtureCheck(o.evalsDir);
  const lines = [];
  for (const [m, hm] of Object.entries(head.models)) {
    // Not "only in old": the check left these out on purpose.
    const notRun = Object.keys(prev.models[m]?.cases ?? {}).filter((c) => prev.evals?.tiers?.[c] === 'capability' && !hm.cases[c]);
    for (const c of notRun) delete prev.models[m].cases[c];
    if (notRun.length) lines.push(`${m}: ${notRun.length} capability case(s) of v${prev.version} did not run on HEAD`);
    const last = older.find((b) => b.models[m]?.model_id);
    if (last && hm.model_id && last.models[m].model_id !== hm.model_id) lines.push(`MODEL ${m} ${last.models[m].model_id} -> ${hm.model_id}`);
    if (!prev.models[m]) continue;
    const same = (b, c) => {
      const bm = b.models[m];
      const eq = (k) => b.evals?.[k]?.[c] && b.evals[k][c] === head.evals?.[k]?.[c];
      return bm?.cases?.[c] && bm.model_id && bm.model_id === hm.model_id && eq('inputs')
        && (!b.judge_model_id || b.judge_model_id === head.judge_model_id) && sameFixture(b.tag, c);
    };
    for (const c of Object.keys(hm.cases)) {
      if (head.evals?.tiers?.[c] !== 'capability') continue;
      const b = [prev, ...older].find((x) => same(x, c));
      if (b) prev.models[m].cases[c] = b.models[m].cases[c];
      else delete prev.models[m].cases[c];
      if (b && b.version !== prev.version) lines.push(`${m} ${c}: old score from v${b.version}`);
    }
  }
  fs.writeFileSync(o.out, formatBaseline(prev));
  return lines.join('\n');
}

// (tag, case) => are the evals/_fixtures/ entries the case's files mention the
// same now as at <tag>? The rule run.sh selects cases by. False without the tag.
function fixtureCheck(evalsDir) {
  const changed = {};
  const text = (c) => fs.readdirSync(path.join(evalsDir, c), { recursive: true, withFileTypes: true })
    .filter((e) => e.isFile()).map((e) => fs.readFileSync(path.join(e.parentPath, e.name), 'utf8')).join('\n');
  return (tag, c) => {
    if (!(tag in changed)) {
      try {
        const out = execFileSync('git', ['-C', evalsDir, 'diff', '--name-only', '--no-renames', '--relative', tag, '--', '_fixtures'], { encoding: 'utf8', stdio: ['ignore', 'pipe', 'ignore'] });
        changed[tag] = [...new Set(out.split('\n').filter(Boolean).map((f) => f.split('/')[1]))];
      } catch {
        changed[tag] = null;
      }
    }
    if (!changed[tag]) return false;
    if (!changed[tag].length) return true;
    const t = text(c);
    return !changed[tag].some((e) => t.includes(e));
  };
}

// The newest release at or before <version> that ran its own check: trend.jsonl
// has one line per release, with "skipped" when the check did not run.
function measured(o) {
  need(o, 'trend', 'version');
  if (!fs.existsSync(o.trend)) return '';
  const rows = fs.readFileSync(o.trend, 'utf8').split('\n').filter(Boolean).map((l) => JSON.parse(l));
  const v = rows.filter((r) => !r.skipped && newerFirst(o.version, r.version) <= 0).map((r) => r.version).sort(newerFirst)[0];
  return v ? `v${v}` : '';
}

function estimate(o) {
  need(o, 'dir', 'evalsDir', 'models');
  const stored = storedBaselines(o.dir);
  let usd = 0;
  for (const c of Object.keys(evalsHashes(o.evalsDir).inputs)) {
    for (const m of list(o.models)) {
      const r = stored.find((b) => b.models[m]?.cases?.[c])?.models[m].cases[c];
      if (r) usd += o.runs ? (r.cost_usd / r.scores.length) * Number(o.runs) : r.cost_usd;
    }
  }
  return usd.toFixed(2);
}

// Measure the with/without lift again, or carry the previous baseline's? The
// lift says how much a skill still helps a model, so it changes when the
// model does; a plugin change is what the release comparison measures.
// What a lift was measured on besides the model: the tags and run count from
// quality/release-check.json, and the inputs hash of every case carrying one
// of the tags, and the grants hash (both arms run with evals/grants.txt). A
// carried lift is stale when any of these changed.
function liftSelection(o) {
  need(o, 'evalsDir', 'tags');
  const tags = list(o.tags);
  const hashes = evalsHashes(o.evalsDir).inputs;
  const inputs = {};
  for (const c of Object.keys(hashes).sort()) {
    if (promptTags(path.join(o.evalsDir, c, 'prompt.md')).some((t) => tags.includes(t))) inputs[c] = hashes[c];
  }
  return { tags, runs: o.runs && o.runs !== '-' ? Number(o.runs) : null, inputs, grants: evalsHashes(o.evalsDir).grants };
}
const sameSelection = (l, s) => JSON.stringify([l.tags, l.runs, l.inputs]) === JSON.stringify([s.tags, s.runs, s.inputs]);

function liftCheck(pos, o) {
  if (pos.length !== 2) throw new Error('lift-check <previous-baseline or ""> <head-baseline> --models a,b --evals-dir <dir> --tags a,b [--runs N]');
  const head = loadBaseline(pos[1]);
  const prev = pos[0] && fs.existsSync(pos[0]) ? loadBaseline(pos[0]) : null;
  const sel = liftSelection(o);
  return list(o.models).map((m) => {
    const id = head.models[m]?.model_id;
    const l = prev?.lift?.[m];
    if (!prev) return `RUN ${m} no previous baseline${pos[0] ? ` (${path.basename(pos[0])})` : ''}`;
    if (!l) return `RUN ${m} the previous baseline has no ${m} lift`;
    if (!id) return `RUN ${m} model id not resolved now (${head.models[m]?.model_id_unresolved ?? 'not run'})`;
    if (!l.model_id) return `RUN ${m} the stored lift's model id was not resolved`;
    if (l.model_id !== id) return `RUN ${m} model changed: ${l.model_id} -> ${id}`;
    if ((l.grants ?? null) !== sel.grants) return `RUN ${m} evals/grants.txt changed since v${l.measured_on}`;
    if (!sameSelection(l, sel)) return `RUN ${m} the lift cases, their inputs or the lift settings changed since v${l.measured_on}`;
    return `CARRY ${m} same model ${id}, lift measured on v${l.measured_on}`;
  });
}

const meanOf = (xs) => (xs.length ? xs.reduce((s, x) => s + x, 0) / xs.length : null);
const r4 = (x) => (x == null ? null : Math.round(x * 1e4) / 1e4);
const two = (x) => (x == null ? '-' : x.toFixed(2));

// Add the lift block to a head baseline (in place) and return the report.
// Per case: the with-arm and without-arm scores of a --ablation with-without
// run and lift = mean(with) - mean(without). A case has no lift when the
// no-plugin arm scored as well or better (lift <= 0).
function lift(pos, o) {
  if (pos.length !== 1) throw new Error('lift <head-baseline> [--results <dir>] [--carry-from <baseline> --carry-models a,b]');
  const head = loadBaseline(pos[0]);
  const out = {};
  const carried = new Set();
  if (o.carryFrom) {
    const prev = loadBaseline(o.carryFrom);
    for (const m of list(o.carryModels)) {
      if (prev.lift?.[m]) {
        out[m] = prev.lift[m];
        carried.add(m);
      }
    }
  }
  let cost = 0;
  if (o.results) {
    const sel = liftSelection(o);
    for (const [m, cases] of Object.entries(loadArms(o.results))) {
      const hm = head.models[m];
      out[m] = {
        ...(hm?.model_id ? { model_id: hm.model_id } : { model_id_unresolved: hm?.model_id_unresolved ?? 'not in this baseline' }),
        measured_on: head.version,
        ...sel,
        cases: Object.fromEntries(Object.entries(cases).map(([name, c]) => {
          cost += c.cost_usd;
          const w = meanOf(c.with.scores);
          const wo = meanOf(c.without.scores);
          return [name, { with: c.with.scores, without: c.without.scores, lift: w == null || wo == null ? null : r4(w - wo) }];
        })),
      };
    }
  }
  const report = [];
  for (const [m, l] of Object.entries(out).sort(([a], [b]) => a.localeCompare(b))) {
    report.push(
      `With/without lift, ${m} (${l.model_id ?? `id unresolved: ${l.model_id_unresolved}`}), ` +
        (carried.has(m) ? `carried from v${l.measured_on}: same model, not measured again` : `measured on v${l.measured_on}`),
    );
    const rows = [['CASE', 'WITH', 'WITHOUT', 'LIFT']];
    for (const [name, c] of Object.entries(l.cases).sort(([a], [b]) => a.localeCompare(b))) {
      rows.push([name, two(meanOf(c.with)), two(meanOf(c.without)), c.lift == null ? 'no data' : (c.lift > 0 ? '+' : '') + c.lift.toFixed(2)]);
    }
    const w = rows[0].map((_, i) => Math.max(...rows.map((r) => r[i].length)));
    for (const r of rows) report.push(r.map((v, i) => v.padEnd(w[i])).join('  ').trimEnd());
    const none = Object.entries(l.cases).filter(([, c]) => c.lift != null && c.lift <= 1e-9).map(([n]) => n).sort();
    if (none.length) report.push(`No lift on ${m}: ${none.join(', ')}. The no-plugin arm scored as well or better; review whether these skills are still needed.`);
    report.push('');
  }
  if (Object.keys(out).length) {
    head.lift = out;
    fs.writeFileSync(pos[0], formatBaseline(head));
  }
  if (o.results) report.push(`With/without run cost: $${cost.toFixed(2)}`);
  return report.join('\n').trimEnd();
}

// Append obj as one line, replacing an earlier line for the same version (a
// re-attempted release records once).
function appendLine(file, obj) {
  fs.mkdirSync(path.dirname(file), { recursive: true });
  const kept = fs.existsSync(file)
    ? fs.readFileSync(file, 'utf8').split('\n').filter((l) => {
        if (!l.trim()) return false;
        try {
          return JSON.parse(l).version !== obj.version;
        } catch {
          return true;
        }
      })
    : [];
  fs.writeFileSync(file, [...kept, JSON.stringify(obj)].join('\n') + '\n');
}

function trend(o) {
  need(o, 'head', 'out');
  const head = loadBaseline(o.head);
  const cmp = o.compare && fs.existsSync(o.compare) ? JSON.parse(fs.readFileSync(o.compare, 'utf8')) : null;
  const models = {};
  const tiers = head.evals?.tiers ?? {};
  for (const [alias, m] of Object.entries(head.models)) {
    // pass^k over the gating cases only: capability cases run once.
    const gating = Object.keys(m.cases).filter((c) => tiers[c] !== 'capability');
    const kc = gating.length ? gating : Object.keys(m.cases);
    const k = Math.min(...kc.map((c) => m.cases[c].passed.length));
    const s = summarize(m.cases, k);
    const g = summarize(Object.fromEntries(kc.map((c) => [c, m.cases[c]])), k);
    const c = cmp?.models?.[alias];
    models[alias] = {
      ...(m.model_id ? { model_id: m.model_id } : { model_id_unresolved: m.model_id_unresolved ?? 'not recorded' }),
      cases: s.cases,
      pass_rate: s.pass_rate,
      'pass^k': g.pass_hat_k,
      k,
      capability_cases: Object.keys(m.cases).length - gating.length,
      // Which capability cases run differs per release (#927), so only these
      // compare from one release to the next.
      regression: {
        cases: gating.length,
        pass_rate: gating.length ? g.pass_rate : null,
        mean_score: gating.length ? g.mean_score : null,
        cost_usd: Math.round(gating.reduce((t, c) => t + m.cases[c].cost_usd, 0) * 100) / 100,
      },
      mean_score: s.mean_score,
      cost_usd: Math.round(m.cost_usd * 100) / 100,
      duration_s: m.duration_s,
      flaky: s.flaky,
      release: c
        ? { verdict: c.verdict, failed_every_run: c.failed_every_run, failed_first_run: c.failed_first_run, mean_delta: c.mean_delta, n_paired: c.n_paired }
        : null,
    };
  }
  appendLine(o.out, {
    version: head.version,
    date: today(),
    claude_code: head.claude_code,
    runs: head.runs,
    vs: cmp?.old?.label ?? null,
    verdict: cmp?.verdict ?? null,
    gate: o.gate === undefined ? null : o.gate === 'true',
    models,
  });
}

function append(o) {
  need(o, 'from', 'out');
  const lines = fs.readFileSync(o.from, 'utf8').split('\n').filter((l) => l.trim());
  if (!lines.length) throw new Error(`${o.from} is empty`);
  for (const l of lines) appendLine(o.out, JSON.parse(l));
}

function skip(o) {
  need(o, 'version', 'reason', 'out');
  appendLine(o.out, { version: o.version, date: today(), skipped: o.reason });
}

try {
  const [cmd, ...rest] = process.argv.slice(2);
  const { pos, o } = parse(rest);
  if (cmd === 'write') write(pos, o);
  else if (cmd === 'backfill') {
    const s = backfill(pos, o);
    if (s) console.log(s);
  } else if (cmd === 'measured') console.log(measured(o));
  else if (cmd === 'estimate') console.log(estimate(o));
  else if (cmd === 'trend') trend(o);
  else if (cmd === 'append') append(o);
  else if (cmd === 'skip') skip(o);
  else if (cmd === 'lift-check') console.log(liftCheck(pos, o).join('\n'));
  else if (cmd === 'lift') console.log(lift(pos, o));
  else if (cmd === 'location') console.log(location(pos[0] ?? ''));
  else throw new Error('usage: baseline.mjs write|backfill|measured|estimate|trend|append|skip|lift-check|lift|location ...');
} catch (err) {
  console.error(`baseline: ${err.message}`);
  process.exit(2);
}
