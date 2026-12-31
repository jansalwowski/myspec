#!/usr/bin/env node
// Release eval baselines (quality/baselines/v<X.Y.Z>.json) and the trend log
// (quality/trend.jsonl). Called by scripts/evals/release-check.sh.
//
//   write <results-dir> --out <file> --version X.Y.Z --evals-dir <evals/>
//         [--tag T] [--commit SHA] [--source release|rerun]
//         [--model-id alias=<id>|alias=!<why unresolved>]...
//         [--workspaces <workspaces.mjs output> [--workspaces-commit SHA]]
//         [--plugin-location claude-tmp|other]
//         [--merge-into <file> [--replace-models a,b]]
//       Normalise a run.sh results dir into a baseline file. Its evals block
//       holds, per case that ran: the content hash of its directory (cases),
//       the same hash without case.yaml's generated project-instructions
//       block (inputs), its stability tier (tiers) and, with --workspaces,
//       the hash of the workspace its fixture builds against the plugin that
//       ran (workspaces), and the commit whose plugin version they hold when
//       that is not --commit (workspaces_commit); plus the hash of
//       evals/_fixtures/. A model whose id
//       could not be resolved is stored with model_id_unresolved: <why>,
//       never a null id. The judge alias takes its id from the --model-id of
//       the same alias (judge_model_id, or judge_model_id_unresolved), which
//       need not be a model under test. --merge-into keeps that baseline's other models and,
//       for models not in --replace-models, its other cases (a rerun of only
//       the changed cases).
//       --plugin-location records where the plugin under test was loaded
//       from (plugin_location; see location). A merge that keeps results
//       from another location records "mixed", which no check reuses.
//
//   check <baseline-file> <head-baseline> --evals-dir <evals/> [--models a,b]
//         [--case <glob>] [--cc-match exact|minor] [--workspaces <file>]
//       Can the stored baseline stand in for re-running the previous tag?
//       Prints one line per decision:
//         RERUN <model> <reason>       re-run the whole suite for that model
//         RERUN-CASE <case> <reason>   re-run that case for the reused models
//         REUSE <model> <note>
//         WORKSPACES <reason>          evals/_fixtures/ changed: run again with
//                                      --workspaces, the previous tag's
//                                      workspace hashes with HEAD's evals/
//       Whole-suite rerun: no baseline file, no case hashes in it, the Claude
//       Code version differs (any change; --cc-match minor ignores patch
//       releases), both baselines record a plugin_location and they
//       differ (#713), or evals/_fixtures/ changed and the baseline has no
//       workspace hashes. Per model: no results in the baseline, a model id
//       unresolved now or then, or a different resolved id; then, for every
//       model, the same for the judge's id (a baseline without the judge
//       fields is reused with a note, not re-run). Per case: its
//       inputs hash differs (its directory hash, for a baseline without
//       inputs hashes), the baseline lacks it, or, after a _fixtures/ change,
//       its workspace hash differs. A case whose only change is its
//       regenerated project-instructions block keeps its stored results
//       (RELEASING.md, "Eval comparison"). Exit 0 on any decision, 2 on bad
//       input.
//
//       A capability case is never a RERUN-CASE unless --case is given: it is
//       report-only, so its re-run could not change the verdict (#927).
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
//       only, comparable between releases}} and the paired delta vs the previous release
//       from compare.mjs --json.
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
//       else other. release-check.sh passes it to write as --plugin-location;
//       check re-runs every model when both baselines record it and it differs.

import { execFileSync } from 'node:child_process';
import fs from 'node:fs';
import path from 'node:path';
import { summarize } from './compare.mjs';
import { caseTiers, evalsHashes, formatBaseline, globToRegExp, loadArms, loadBaseline, loadResultsDir, promptTags } from './results.mjs';

const today = () => new Date().toISOString().slice(0, 10);
const majorMinor = (v) => (v ? String(v).split('.').slice(0, 2).join('.') : null);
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
  let pluginLocation = o.pluginLocation ?? null;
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
  const hashes = evalsHashes(o.evalsDir);
  const ran = [...new Set(Object.values(set.models).flatMap((m) => Object.keys(m.cases)))].filter((c) => c in hashes.cases);
  const evals = {
    fixtures: hashes.fixtures,
    grants: hashes.grants,
    cases: pickKeys(hashes.cases, ran),
    inputs: pickKeys(hashes.inputs, ran),
    tiers: pickKeys(caseTiers(o.evalsDir), ran),
  };
  // Every case's workspace hash, not only the ones that ran: a merge below
  // keeps stored results for the others, and they were built the same way.
  if (o.workspaces) evals.workspaces = readJson(o.workspaces);
  if (o.workspacesCommit) evals.workspaces_commit = o.workspacesCommit;

  let models = set.models;
  let lift = {};
  if (o.mergeInto && fs.existsSync(o.mergeInto)) {
    const stored = loadBaseline(o.mergeInto);
    const replace = new Set(list(o.replaceModels));
    models = { ...stored.models };
    for (const [alias, m] of Object.entries(set.models)) {
      const old = stored.models[alias];
      if (!old) {
        models[alias] = m;
        continue;
      }
      let kept = old.cases;
      if (replace.has(alias)) {
        // A whole-suite re-run leaves the capability cases out (#927). Their
        // stored results stay, unless another model or judge gave them.
        const tiers = { ...stored.evals?.tiers, ...evals.tiers };
        const sameIds = old.model_id && old.model_id === m.model_id && (!stored.judge_model_id || stored.judge_model_id === judge.judge_model_id);
        kept = sameIds ? pickKeys(old.cases, Object.keys(old.cases).filter((c) => tiers[c] === 'capability')) : {};
      }
      const cases = { ...kept, ...m.cases };
      models[alias] = {
        ...m,
        cost_usd: Math.round(Object.values(cases).reduce((s, c) => s + c.cost_usd, 0) * 1e4) / 1e4,
        duration_s: (replace.has(alias) ? 0 : (old.duration_s ?? 0)) + m.duration_s,
        cases,
      };
    }
    for (const key of ['cases', 'inputs', 'tiers']) evals[key] = { ...(stored.evals?.[key] ?? {}), ...evals[key] };
    if (!evals.workspaces && stored.evals?.workspaces) {
      evals.workspaces = stored.evals.workspaces;
      evals.workspaces_commit = stored.evals.workspaces_commit ?? stored.commit;
    }
    // Results kept from the stored baseline ran under its grants: keep that
    // hash when it differs, so the next check re-runs them (#723).
    if (Object.keys(stored.models).some((a) => !replace.has(a)) && (stored.evals?.grants ?? null) !== evals.grants) {
      evals.grants = stored.evals?.grants ?? null;
    }
    // Kept results and new ones from different places (#713): "mixed", which
    // matches no location, so the next check re-runs every model. Keeping
    // the stored value would let it reuse the new results from the wrong place.
    if (Object.keys(stored.models).some((a) => !replace.has(a)) && (stored.plugin_location ?? null) !== pluginLocation) {
      pluginLocation = 'mixed';
    }
    // Kept results were scored by the stored judge: keep its fields (none, for
    // a baseline from before judge ids), unless every stored model was replaced.
    if (Object.keys(stored.models).some((a) => !replace.has(a))) {
      judge = pickKeys(stored, ['judge_model', 'judge_model_id', 'judge_model_id_unresolved']);
    }
    // The lift was measured on its own with/without run; a re-run keeps it.
    if (stored.lift) lift = { lift: stored.lift };
  }
  const doc = {
    schema: set.schema,
    version: o.version,
    tag: o.tag ?? `v${o.version}`,
    commit: o.commit ?? null,
    date: today(),
    source: o.source ?? 'release',
    claude_code: set.claude_code,
    ...(pluginLocation ? { plugin_location: pluginLocation } : {}),
    runs: set.runs,
    judge_model: set.judge_model,
    ...judge,
    evals,
    models,
    ...lift,
  };
  fs.mkdirSync(path.dirname(o.out), { recursive: true });
  fs.writeFileSync(o.out, formatBaseline(doc));
}

function check(pos, o) {
  if (pos.length !== 2) throw new Error('check <baseline-file> <head-baseline> --evals-dir <dir> [--models a,b]');
  need(o, 'evalsDir');
  const head = loadBaseline(pos[1]);
  const models = o.models ? list(o.models) : Object.keys(head.models);
  const all = (reason) => models.map((m) => `RERUN ${m} ${reason}`);
  if (!fs.existsSync(pos[0])) return all(`no stored baseline (${path.basename(pos[0])})`);
  const base = loadBaseline(pos[0]);
  const now = evalsHashes(o.evalsDir);
  if (!base.evals?.cases) return all('baseline has no case hashes');
  // Every case runs with every grant, so a grant change re-runs every model.
  if (now.grants && !base.evals.grants) return all('baseline has no evals/grants.txt hash');
  if ((base.evals.grants ?? null) !== now.grants) return all('evals/grants.txt changed since the baseline');
  if (!base.claude_code || !head.claude_code) {
    return all(`Claude Code version unknown (baseline ${base.claude_code ?? '?'}, now ${head.claude_code ?? '?'})`);
  }
  const ccMatch = o.ccMatch ?? 'exact';
  if (ccMatch === 'minor' ? majorMinor(base.claude_code) !== majorMinor(head.claude_code) : base.claude_code !== head.claude_code) {
    return all(`Claude Code ${base.claude_code} -> ${head.claude_code}${ccMatch === 'minor' ? ' (major.minor changed)' : ''}`);
  }
  // A baseline from before the field is reused: it says nothing either way.
  if (base.plugin_location && head.plugin_location && base.plugin_location !== head.plugin_location) {
    return all(`plugin loaded from ${head.plugin_location}, baseline from ${base.plugin_location} (#713)`);
  }
  // A _fixtures/ change matters only where it changed the workspace a case
  // starts from. Without workspace hashes on both sides, re-run everything.
  let workspaces = null;
  if (base.evals.fixtures !== now.fixtures) {
    if (!base.evals.workspaces) return all('evals/_fixtures/ changed since the baseline, which has no workspace hashes');
    if (!o.workspaces) return ['WORKSPACES evals/_fixtures/ changed since the baseline; compare each case\'s workspace'];
    workspaces = readJson(o.workspaces);
  }
  // Compare inputs hashes when the baseline has them (the generated
  // project-instructions block left out), else whole-directory hashes.
  const [stored, current, what] = base.evals.inputs ? [base.evals.inputs, now.inputs, ' (project instructions aside)'] : [base.evals.cases, now.cases, ''];

  // The judge scores every model: a change behind its alias re-runs each one.
  // A baseline written before judge ids were recorded has neither field; it
  // is reused with a note, not re-run whole (the next baseline records one).
  // A changed alias re-runs even then; no judge on either side compares nothing.
  const legacyJudge = !('judge_model_id' in base) && !('judge_model_id_unresolved' in base);
  const j = `judge ${head.judge_model}`;
  let judgeRerun = null;
  if ((base.judge_model ?? null) !== (head.judge_model ?? null)) {
    judgeRerun = `judge ${base.judge_model ?? 'none'} -> ${head.judge_model ?? 'none'}`;
  } else if (head.judge_model && !legacyJudge) {
    if (!head.judge_model_id) judgeRerun = `${j} model id not resolved now (${head.judge_model_id_unresolved ?? 'unknown'})`;
    else if (!base.judge_model_id) judgeRerun = `baseline ${j} model id was not resolved (${base.judge_model_id_unresolved})`;
    else if (base.judge_model_id !== head.judge_model_id) judgeRerun = `${j} resolved ${base.judge_model_id} -> ${head.judge_model_id}`;
  }

  const lines = [];
  let reused = 0;
  const reusedModels = [];
  for (const m of models) {
    const bm = base.models[m];
    const hm = head.models[m];
    if (!bm) lines.push(`RERUN ${m} baseline has no ${m} results`);
    else if (!hm?.model_id) lines.push(`RERUN ${m} model id not resolved now (${hm?.model_id_unresolved ?? 'unknown'})`);
    else if (!bm.model_id) lines.push(`RERUN ${m} baseline model id was not resolved (${bm.model_id_unresolved ?? 'not recorded'})`);
    else if (bm.model_id !== hm.model_id) lines.push(`RERUN ${m} resolved model ${bm.model_id} -> ${hm.model_id}`);
    else if (judgeRerun) lines.push(`RERUN ${m} ${judgeRerun}`);
    else {
      reused++;
      reusedModels.push(m);
      const notes = [`Claude Code ${head.claude_code}`, `model ${hm.model_id}`];
      if (head.judge_model && legacyJudge) notes.push('judge id not recorded in the baseline');
      if ((base.runs ?? 0) < (head.runs ?? 0)) notes.push(`baseline has ${base.runs} run(s) per case, now ${head.runs}`);
      lines.push(`REUSE ${m} ${notes.join('; ')}`);
    }
  }
  if (reused) {
    const re = o.case ? globToRegExp(o.case) : null;
    const tiers = caseTiers(o.evalsDir);
    for (const [c, h] of Object.entries(current).sort()) {
      if (re && !re.test(c)) continue;
      // A capability or manual case is report-only: a previous-tag run of it
      // could not change the verdict (#714, #927). --case asks for it by name.
      if (!re && tiers[c] === 'capability') continue;
      // Nor a case HEAD did not run, such as an unchanged on-change case (#715):
      // a previous-tag result would have nothing to pair with.
      if (!models.some((m) => head.models[m]?.cases?.[c])) continue;
      // A merge can keep a case's hash after a re-run that skipped it (#715).
      const noResult = reusedModels.find((m) => head.models[m]?.cases?.[c] && !base.models[m]?.cases?.[c]);
      if (!(c in stored)) lines.push(`RERUN-CASE ${c} not in the baseline`);
      else if (noResult) lines.push(`RERUN-CASE ${c} the baseline has no ${noResult} result for it`);
      else if (stored[c] !== h) lines.push(`RERUN-CASE ${c} evals/${c}/ changed since the baseline${what}`);
      else if (workspaces && (workspaces[c] !== base.evals.workspaces[c] || /^!/.test(workspaces[c] ?? '!'))) {
        // A workspace that failed to build ("!<why>") never counts as unchanged.
        const why = /^!./.test(workspaces[c] ?? '') ? `: ${workspaces[c].slice(1)}` : '';
        lines.push(`RERUN-CASE ${c} its fixture workspace changed since the baseline${why}`);
      }
    }
  }
  return lines;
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
// no old score and is listed as only in new. The workspace hash cannot say
// "same fixture": the scaffold copies the plugin's own framework-files into
// each workspace, and a change there is what the comparison measures.
function backfill(pos, o) {
  if (pos.length !== 2) throw new Error('backfill <previous-baseline> <head-baseline> --dir <baselines/> --evals-dir <evals/> --out <file>');
  need(o, 'dir', 'out', 'evalsDir');
  const prev = loadBaseline(pos[0]);
  const head = loadBaseline(pos[1]);
  const older = storedBaselines(o.dir).filter((b) => newerFirst(prev.version, b.version) <= 0);
  const storedPrev = path.join(o.dir, `${prev.tag}.json`);
  const before = fs.existsSync(storedPrev) ? loadBaseline(storedPrev) : null;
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
      // Run on the previous tag by this very check (--case): already comparable.
      const now = prev.models[m].cases[c];
      if (now && JSON.stringify(now) !== JSON.stringify(before?.models[m]?.cases?.[c])) continue;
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
  for (const c of Object.keys(evalsHashes(o.evalsDir).cases)) {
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
      paired_delta_vs_prev: c
        ? { mean: c.mean_delta, ci: c.ci, sign_p: c.sign.p, n: c.n_paired, regressed_cases: c.regressed_cases, verdict: c.verdict }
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
  else if (cmd === 'check') console.log(check(pos, o).join('\n'));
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
  else throw new Error('usage: baseline.mjs write|check|backfill|measured|estimate|trend|append|skip|lift-check|lift|location ...');
} catch (err) {
  console.error(`baseline: ${err.message}`);
  process.exit(2);
}
