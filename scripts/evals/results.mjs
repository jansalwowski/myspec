// Load eval results into one normalised shape, shared by compare.mjs and
// baseline.mjs. Zero dependencies (node 20).
//
// A "result set" is either
//   - a results directory written by run.sh: every aggregate-result.json below
//     it, grouped by the model it ran (suite.modelOverride), or
//   - a baseline file (quality/baselines/v<X.Y.Z>.json) written by baseline.mjs.
//
// Normalised set:
//   { schema: 1, version?, tag?, commit?, date?, source?, claude_code, runs,
//     judge_model, models: { <alias>: { model_id, cost_usd, duration_s,
//       cases: { <case>: { scores: [..], passed: [..], cost_usd, duration_s } } } } }
//
// A run passes when every scored grader passed (graders with scored: false are
// plugin-fired indicators under --ablation with-without and do not count).
// A run that ended in an error other than the max_turns cap is left out, as
// summary.mjs does: it was graded on an empty or truncated transcript.
//
// Baselines also carry content hashes of evals/ (evalsHashes), so a stored
// baseline is not reused for a case whose prompt, fixture or graders changed,
// and each case's stability tier (caseTiers), so the comparison can keep
// capability cases out of the verdict.

import crypto from 'node:crypto';
import fs from 'node:fs';
import path from 'node:path';

export const SCHEMA = 1;
export const BENIGN_ERROR_RE = /maximum number of turns/i;

// The generated project-instructions block at the end of a case.yaml
// (evals/_fixtures/project-instructions.sh), markers included.
const BLOCK_RE = /\n*^# BEGIN project-instructions\b[^\n]*\n[\s\S]*?^# END project-instructions[^\n]*(?:\n|$)/m;
export const stripInstructions = (text) => text.replace(BLOCK_RE, '\n');

// sha256 (first 16 hex) over every file below dir: relative path and content.
// transform(relPath, buffer) may rewrite a file's content before hashing.
function hashDir(dir, transform) {
  const h = crypto.createHash('sha256');
  const walk = (d, rel) => {
    for (const e of fs.readdirSync(d, { withFileTypes: true }).sort((a, b) => a.name.localeCompare(b.name))) {
      const p = path.join(d, e.name);
      const r = rel ? `${rel}/${e.name}` : e.name;
      if (e.name === '.DS_Store') continue;
      if (e.isDirectory()) walk(p, r);
      else if (e.isFile()) {
        const buf = fs.readFileSync(p);
        h.update(`${r}\0`).update(transform ? transform(r, buf) : buf).update('\0');
      }
    }
  };
  walk(dir, '');
  return h.digest('hex').slice(0, 16);
}

const withoutBlock = (r, buf) => (r === 'case.yaml' ? Buffer.from(stripInstructions(buf.toString('utf8'))) : buf);

// Hash of the grant lines run.sh passes to --allow-tools, so a comment edit
// re-runs nothing (#723).
function grantsHash(evalsDir) {
  const f = path.join(evalsDir, 'grants.txt');
  if (!fs.existsSync(f)) return null;
  const lines = fs.readFileSync(f, 'utf8').split('\n').map((l) => l.trim()).filter((l) => l && !l.startsWith('#'));
  return crypto.createHash('sha256').update(lines.join('\n')).digest('hex').slice(0, 16);
}

// { fixtures: <hash of _fixtures/>, cases: { <case>: <hash of evals/<case>/> },
//   inputs: { <case>: <same, with case.yaml's generated project-instructions
//   block left out> },
//   grants: <hash of evals/grants.txt's grant lines, comments and blank lines
//   left out, or null without the file> }
export function evalsHashes(evalsDir) {
  const cases = {};
  const inputs = {};
  for (const e of fs.readdirSync(evalsDir, { withFileTypes: true })) {
    if (!e.isDirectory() || e.name.startsWith('_') || e.name === 'results') continue;
    const d = path.join(evalsDir, e.name);
    if (fs.existsSync(path.join(d, 'prompt.md')) || fs.existsSync(path.join(d, 'case.yaml'))) {
      cases[e.name] = hashDir(d);
      inputs[e.name] = hashDir(d, withoutBlock);
    }
  }
  const fx = path.join(evalsDir, '_fixtures');
  return { fixtures: fs.existsSync(fx) ? hashDir(fx) : null, cases, inputs, grants: grantsHash(evalsDir) };
}

// prompt.md frontmatter tags, in either YAML list form ([a, b] or "- a" lines).
export function promptTags(file) {
  if (!fs.existsSync(file)) return [];
  const fm = fs.readFileSync(file, 'utf8').match(/^---\n([\s\S]*?)\n---/);
  if (!fm) return [];
  const lines = fm[1].split('\n');
  const i = lines.findIndex((l) => /^tags:/.test(l));
  if (i < 0) return [];
  const unq = (t) => t.trim().replace(/^(['"])(.*)\1$/, '$2');
  const inline = lines[i].match(/^tags:\s*\[(.*)\]\s*$/);
  if (inline) return inline[1].split(',').map(unq).filter(Boolean);
  const out = [];
  for (const l of lines.slice(i + 1)) {
    const m = l.match(/^\s+-\s+(.*)$/);
    if (!m) break;
    out.push(unq(m[1]));
  }
  return out;
}

// { <case>: 'capability' | 'regression' }: a case tagged capability, or
// manual (#714: it runs only when --case names it), is report-only in the
// release comparison; every other case gates.
export function caseTiers(evalsDir) {
  const out = {};
  for (const e of fs.readdirSync(evalsDir, { withFileTypes: true })) {
    if (!e.isDirectory() || e.name.startsWith('_') || e.name === 'results') continue;
    const tags = promptTags(path.join(evalsDir, e.name, 'prompt.md'));
    if (tags.length) out[e.name] = tags.includes('capability') || tags.includes('manual') ? 'capability' : 'regression';
  }
  return out;
}

// Case names a model's comparison keeps out of its verdict: the capability
// cases of a set's evals.tiers.
export function reportOnlyCases(set) {
  return new Set(Object.entries(set?.evals?.tiers ?? {}).filter(([, t]) => t === 'capability').map(([c]) => c));
}

export function findAggregates(dir) {
  const out = [];
  for (const e of fs.readdirSync(dir, { withFileTypes: true })) {
    const p = path.join(dir, e.name);
    if (e.isDirectory()) out.push(...findAggregates(p));
    else if (e.name === 'aggregate-result.json') out.push(p);
  }
  return out.sort();
}

// The directory --keep-temp left for a run: <tmp>/e-XXXX holding out/trace.jsonl.
export function keptRunDir(tracePath) {
  if (!tracePath || path.basename(tracePath) !== 'trace.jsonl') return null;
  const out = path.dirname(tracePath);
  const run = path.dirname(out);
  return path.basename(out) === 'out' && /^e-[A-Za-z0-9]+$/.test(path.basename(run)) ? run : null;
}

export function removeTree(dir) {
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

export function runPassed(run) {
  const scored = (run.graders ?? []).filter((g) => g.scored !== false);
  if (scored.length === 0) return Boolean(run.passed ?? (run.score ?? 0) >= 1);
  return scored.every((g) => g.passed === true);
}

const round = (x, d = 4) => (x == null || Number.isNaN(x) ? x : Math.round(x * 10 ** d) / 10 ** d);

// Fold one aggregate-result.json into set (mutates it).
function addAggregate(set, file) {
  let doc;
  try {
    doc = JSON.parse(fs.readFileSync(file, 'utf8'));
  } catch (err) {
    throw new Error(`unreadable ${file}: ${err.message}`);
  }
  if (doc.partial) throw new Error(`${file} is partial (${doc.partialReason ?? 'unknown reason'})`);
  const alias = doc.suite?.modelOverride ?? path.basename(path.dirname(file));
  const m = (set.models[alias] ??= { cost_usd: 0, duration_s: 0, cases: {} });
  m.duration_s += doc.durationSeconds ?? 0;
  if (doc.claudeVersion) set.claude_code ??= doc.claudeVersion;
  if (doc.suite?.judgeModel) set.judge_model ??= doc.suite.judgeModel;
  for (const c of doc.cases ?? []) {
    const runs = (c.arms?.with ?? []).filter((r) => !r.error || BENIGN_ERROR_RE.test(String(r.error)));
    const entry = (m.cases[c.name] ??= { scores: [], passed: [], cost_usd: 0, duration_s: 0 });
    for (const r of runs) {
      entry.scores.push(round(r.score ?? 0));
      entry.passed.push(runPassed(r));
      const cost = (r.costUsd ?? 0) + (r.judgeCostUsd ?? 0);
      entry.cost_usd = round(entry.cost_usd + cost);
      entry.duration_s += r.durationSeconds ?? 0;
    }
    set.runs = Math.max(set.runs ?? 0, runs.length);
  }
  m.cost_usd = round(Object.values(m.cases).reduce((s, c) => s + c.cost_usd, 0));
}

export function loadResultsDir(dir) {
  const files = findAggregates(dir);
  if (files.length === 0) throw new Error(`no aggregate-result.json under ${dir}`);
  const set = { schema: SCHEMA, claude_code: null, runs: 0, judge_model: null, models: {} };
  for (const f of files) addAggregate(set, f);
  return set;
}

// Both arms of a results directory run with --ablation with-without, per
// model and case: { <alias>: { <case>: { with: { scores, passed },
// without: { scores, passed }, cost_usd } } }. Runs that ended in an error
// (other than the max_turns cap) are left out, as above; cost counts every run.
export function loadArms(dir) {
  const files = findAggregates(dir);
  if (files.length === 0) throw new Error(`no aggregate-result.json under ${dir}`);
  const out = {};
  for (const file of files) {
    const doc = JSON.parse(fs.readFileSync(file, 'utf8'));
    if (doc.partial) throw new Error(`${file} is partial (${doc.partialReason ?? 'unknown reason'})`);
    const alias = doc.suite?.modelOverride ?? path.basename(path.dirname(file));
    for (const c of doc.cases ?? []) {
      const e = ((out[alias] ??= {})[c.name] ??= { with: { scores: [], passed: [] }, without: { scores: [], passed: [] }, cost_usd: 0 });
      for (const arm of ['with', 'without']) {
        for (const r of c.arms?.[arm] ?? []) {
          e.cost_usd = round(e.cost_usd + (r.costUsd ?? 0) + (r.judgeCostUsd ?? 0));
          if (r.error && !BENIGN_ERROR_RE.test(String(r.error))) continue;
          e[arm].scores.push(round(r.score ?? 0));
          e[arm].passed.push(runPassed(r));
        }
      }
    }
  }
  return out;
}

export function loadBaseline(file) {
  let doc;
  try {
    doc = JSON.parse(fs.readFileSync(file, 'utf8'));
  } catch (err) {
    throw new Error(`unreadable baseline ${file}: ${err.message}`);
  }
  if (doc.schema !== SCHEMA || typeof doc.models !== 'object') {
    throw new Error(`${file} is not a schema ${SCHEMA} baseline`);
  }
  return doc;
}

export function loadSet(p) {
  if (!fs.existsSync(p)) throw new Error(`not found: ${p}`);
  return fs.statSync(p).isDirectory() ? loadResultsDir(p) : loadBaseline(p);
}

// Shell glob (*, ?, [...] and [!...]) to an anchored RegExp, as run.sh's --case matches.
export function globToRegExp(glob) {
  return new RegExp(`^${globBody(glob)}$`);
}

// The extglob groups bash matches in run.sh's `[[ == ]]`: @( ) one, ?( ) zero
// or one, *( ) any, +( ) one or more of the |-separated patterns. !( ) has no
// faithful regex form here, so it is refused rather than matched differently.
const EXTGLOB = { '@': '', '?': '?', '*': '*', '+': '+' };

function globBody(glob) {
  let re = '';
  for (let i = 0; i < glob.length; i++) {
    const ch = glob[i];
    if (glob[i + 1] === '(' && (ch in EXTGLOB || ch === '!')) {
      let depth = 0;
      let end = -1;
      for (let j = i + 1; j < glob.length && end < 0; j++) {
        if (glob[j] === '(') depth++;
        else if (glob[j] === ')' && --depth === 0) end = j;
      }
      if (end > 0) {
        if (ch === '!') throw new Error(`--case: !(...) is not supported: ${glob}`);
        const alts = [];
        let start = i + 2;
        depth = 0;
        for (let j = i + 2; j <= end; j++) {
          if (j === end || (glob[j] === '|' && depth === 0)) {
            alts.push(globBody(glob.slice(start, j)));
            start = j + 1;
          } else if (glob[j] === '(') depth++;
          else if (glob[j] === ')') depth--;
        }
        re += `(?:${alts.join('|')})${EXTGLOB[ch]}`;
        i = end;
        continue;
      }
    }
    const close = ch === '[' ? glob.indexOf(']', i + 2) : -1;
    if (ch === '*') re += '.*';
    else if (ch === '?') re += '.';
    else if (close > 0) {
      const body = glob.slice(i + 1, close).replace(/^!/, '^').replace(/\\/g, '\\\\');
      re += `[${body}]`;
      i = close;
    } else re += ch.replace(/[.+^${}()|[\]\\]/g, '\\$&');
  }
  return re;
}

// Keep only cases whose name matches the glob.
export function filterCases(set, glob) {
  if (!glob) return set;
  const re = globToRegExp(glob);
  const out = structuredClone(set);
  for (const m of Object.values(out.models)) {
    for (const name of Object.keys(m.cases)) if (!re.test(name)) delete m.cases[name];
  }
  return out;
}

// Baseline JSON with one line per case, so a diff between releases reads per case.
export function formatBaseline(set) {
  const head = { ...set, models: undefined, lift: undefined };
  const lines = ['{'];
  for (const [k, v] of Object.entries(head)) {
    if (v !== undefined) lines.push(`  ${JSON.stringify(k)}: ${JSON.stringify(v)},`);
  }
  lines.push('  "models": {');
  const models = Object.entries(set.models);
  models.forEach(([alias, m], i) => {
    lines.push(`    ${JSON.stringify(alias)}: {`);
    if (m.model_id) lines.push(`      "model_id": ${JSON.stringify(m.model_id)},`);
    else lines.push(`      "model_id_unresolved": ${JSON.stringify(m.model_id_unresolved ?? 'not recorded')},`);
    lines.push(`      "cost_usd": ${JSON.stringify(round(m.cost_usd, 4))},`);
    lines.push(`      "duration_s": ${JSON.stringify(m.duration_s)},`);
    lines.push('      "cases": {');
    const cases = Object.entries(m.cases).sort(([a], [b]) => a.localeCompare(b));
    cases.forEach(([name, c], j) => {
      lines.push(`        ${JSON.stringify(name)}: ${JSON.stringify(c)}${j < cases.length - 1 ? ',' : ''}`);
    });
    lines.push('      }');
    lines.push(`    }${i < models.length - 1 ? ',' : ''}`);
  });
  lines.push(set.lift ? '  },' : '  }');
  if (set.lift) {
    // The with/without lift (baseline.mjs lift), one line per case as well.
    lines.push('  "lift": {');
    const lifts = Object.entries(set.lift);
    lifts.forEach(([alias, l], i) => {
      lines.push(`    ${JSON.stringify(alias)}: {`);
      for (const [k, v] of Object.entries(l)) if (k !== 'cases') lines.push(`      ${JSON.stringify(k)}: ${JSON.stringify(v)},`);
      lines.push('      "cases": {');
      const cases = Object.entries(l.cases ?? {}).sort(([a], [b]) => a.localeCompare(b));
      cases.forEach(([name, c], j) => {
        lines.push(`        ${JSON.stringify(name)}: ${JSON.stringify(c)}${j < cases.length - 1 ? ',' : ''}`);
      });
      lines.push('      }');
      lines.push(`    }${i < lifts.length - 1 ? ',' : ''}`);
    });
    lines.push('  }');
  }
  lines.push('}');
  return lines.join('\n') + '\n';
}
