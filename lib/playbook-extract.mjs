#!/usr/bin/env node
// playbook-extract.mjs
// Reads the skill runs friction-scan records at session end
// (<main checkout>/.claude/state/metrics/runs.jsonl, one JSON record per
// line, `kind: "skill"`) and turns one session's stages into a draft
// playbook, for /myspec:playbook extract. The draft is a starting point: the
// agent generalizes it with the person (names, gates, prompt steps).
//
// Kept: skill runs on the main thread (trigger user-slash or model), and
// feature-pipeline skills one stage handed off to before the person typed
// again (nested: an autopilot run). Dropped: other nested skills, skills run
// in a subagent, and bookkeeping (bootstrap, session-*, memory skills,
// playbook itself), unless --keep-all. Repeats of one skill in a row fold
// into one stage. A record rewritten by a resumed session counts once.
//
// Draft rules (no model call):
//   - each stage is a skill node; a skill name without a prefix that this
//     plugin ships gets `myspec:`
//   - feature-pipeline stages in a row with no input from the person between
//     them (nested, or model-run with 0 turns) fold into one chain with
//     autopilot: true
//   - a stage that comes back after one or two others (A, B, A) is a loop:
//     the edge back gets `max:` = how often it came back, and the stages in
//     between keep their order
//   - the stage after which the person typed most is marked in the notes as
//     where a gate may belong
//
// Usage:
//   node <plugin>/lib/playbook-extract.mjs sessions [--runs <file>]
//   node <plugin>/lib/playbook-extract.mjs stages <session-id|last> [--runs <file>] [--keep-all]
//   node <plugin>/lib/playbook-extract.mjs draft <session-id|last> --name <name> [--runs <file>] [--keep-all]
// A session id may be given by its first 8 or more characters.
// Exit: 0 ok, 1 bad arguments, no such session or no stages, 2 the runs file
// cannot be read.

import { execFileSync } from 'node:child_process';
import { existsSync, readFileSync, realpathSync } from 'node:fs';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';

const HERE = dirname(fileURLToPath(import.meta.url));
const PLUGIN = join(HERE, '..');
const MAIN_THREAD = new Set(['user-slash', 'model']);
const BOOKKEEPING = /^myspec:(bootstrap|session-.+|memor.+|housekeep|doctor|playbook)$/;
const PIPELINE = /^myspec:feature-(requirements|spec|spec-review|tech-spec|tech-spec-review|plan|implement|implement-review|update)$/;
const ID = /^[a-z0-9][a-z0-9-]*$/;

class Exit extends Error {
  constructor(code, message) { super(message); this.code = code; }
}

function runsFile(given) {
  if (given) return given;
  let home;
  try {
    home = execFileSync('bash', [join(HERE, 'main-checkout.sh')], { encoding: 'utf8', stdio: ['ignore', 'pipe', 'ignore'] }).trim();
  } catch { throw new Exit(2, 'not in a project checkout: run it inside the repository, or pass --runs'); }
  return join(home, '.claude', 'state', 'metrics', 'runs.jsonl');
}

export function readRuns(file) {
  let text;
  try { text = readFileSync(file, 'utf8'); } catch (e) {
    throw new Exit(2, e.code === 'ENOENT' ? `${file} does not exist yet: it is written when a session ends` : `${file}: ${e.message}`);
  }
  // A resumed session rewrites its records under the same id: keep the one
  // with the latest end, as friction-scan's stats do. A record with no
  // timestamps (an empty window) cannot be placed in order.
  const byId = new Map();
  for (const line of text.split('\n')) {
    if (!line) continue;
    let r;
    try { r = JSON.parse(line); } catch { continue; }
    if (!r || r.kind !== 'skill' || !r.session || !r.skill || typeof r.start !== 'string' || typeof r.end !== 'string') continue;
    const key = r.id ?? `${r.session}:${r.start}:${r.skill}`;
    const old = byId.get(key);
    if (!old || r.end >= old.end) byId.set(key, r);
  }
  return [...byId.values()];
}

export function sessions(runs) {
  const by = new Map();
  for (const r of runs) {
    const s = by.get(r.session) ?? { session: r.session, start: r.start, end: r.end, skills: [] };
    if (r.start < s.start) s.start = r.start;
    if (r.end > s.end) s.end = r.end;
    if (MAIN_THREAD.has(r.trigger)) s.skills.push(r.skill);
    by.set(r.session, s);
  }
  return [...by.values()].sort((a, b) => b.end.localeCompare(a.end));
}

function pick(runs, key, keepAll) {
  const all = sessions(runs);
  if (key === 'last') {
    const s = all.find((x) => stages(runs, x.session, { keepAll }).length);
    if (!s) throw new Exit(1, 'no ended session has stages to extract');
    return s.session;
  }
  if (!key || key.length < 8) throw new Exit(1, 'give a session id (8 or more characters) or last');
  const hits = all.filter((s) => s.session.startsWith(key));
  if (hits.length !== 1) throw new Exit(1, hits.length ? `"${key}" matches ${hits.length} sessions; give more characters` : `no session "${key}"`);
  return hits[0].session;
}

const qualify = (skill) => (!skill.includes(':') && existsSync(join(PLUGIN, 'skills', skill, 'SKILL.md')) ? `myspec:${skill}` : skill);

// A feature-pipeline skill one stage hands off to before the person types
// again (autopilot) is recorded as nested: keep it as a quiet stage. Other
// nested skills are part of the stage that ran them.
const kept = (r) => MAIN_THREAD.has(r.trigger) || (r.trigger === 'nested' && PIPELINE.test(qualify(r.skill)));

export function stages(runs, session, { keepAll = false } = {}) {
  const out = [];
  for (const r of runs.filter((x) => x.session === session && kept(x)).sort((a, b) => a.start.localeCompare(b.start))) {
    const skill = qualify(r.skill);
    if (!keepAll && BOOKKEEPING.test(skill)) continue;
    const quiet = r.trigger === 'nested';
    const prev = out[out.length - 1];
    if (prev && prev.skill === skill) { prev.end = r.end; prev.turns += r.turns ?? 0; prev.runs++; continue; }
    out.push({ skill, trigger: r.trigger, feature: r.feature ?? null, start: r.start, end: r.end, turns: r.turns ?? 0, runs: 1, quiet });
  }
  return out;
}

const nodeId = (skill, used) => {
  const base = skill.replace(/^.*:/, '').replace(/^feature-/, '').replace(/[^a-z0-9-]/g, '-') || 'stage';
  let id = base, n = 2;
  while (used.has(id)) id = `${base}-${n++}`;
  used.add(id);
  return id;
};

export function draft(list, name) {
  // Loops: a stage seen again within the next 3 stages closes a loop back to
  // its first sighting. Collapse the repeats, count them.
  const seq = [];
  const loops = [];
  for (const st of list) {
    const target = seq.slice(-3).find((x) => x.skill === st.skill);
    if (target) {
      const last = seq[seq.length - 1];
      target.turns += st.turns;
      if (target === last) continue;
      const loop = loops.find((l) => l.from === last && l.to === target);
      if (loop) loop.count++; else loops.push({ from: last, to: target, count: 1 });
      continue;
    }
    seq.push({ ...st });
  }
  // Chains: pipeline stages in a row with no input from the person.
  const groups = [];
  for (const st of seq) {
    const prev = groups[groups.length - 1];
    const loopy = loops.some((l) => l.from === st || l.to === st);
    // A pipeline stage joins the one before it when it ran with no input
    // from the person in between: nested under it, or a model-run stage
    // with no turns.
    const joins = PIPELINE.test(st.skill) && (st.quiet || (st.turns === 0 && st.trigger !== 'user-slash'));
    if (prev && prev.pipeline && joins && !loopy && !prev.loopy) prev.items.push(st);
    else groups.push({ pipeline: PIPELINE.test(st.skill) && !loopy, loopy, items: [st] });
  }
  const used = new Set();
  const nodes = [];
  const idOf = new Map();
  const feature = list.find((s) => s.feature)?.feature ?? null;
  for (const g of groups) {
    const args = feature && g.items.every((s) => PIPELINE.test(s.skill) || /^myspec:feature-/.test(s.skill)) ? ', args: "{feature}"' : '';
    if (g.items.length > 1) {
      const id = nodeId('build', used);
      g.items.forEach((s) => idOf.set(s, id));
      nodes.push(`  - { id: ${id}, chain: [${g.items.map((s) => s.skill).join(', ')}]${args}, autopilot: true }`);
    } else {
      const [s] = g.items;
      const id = nodeId(s.skill, used);
      idOf.set(s, id);
      nodes.push(`  - { id: ${id}, skill: ${s.skill}${args} }`);
    }
  }
  nodes.push('  - { id: done, end: "Done" }');
  const order = [...new Set(seq.map((s) => idOf.get(s)))];
  let edges = order.map((id, i) => ({ from: id, to: order[i + 1] ?? 'done' }));
  for (const l of loops) {
    const from = idOf.get(l.from), to = idOf.get(l.to);
    // The end of a loop is a decision: back for another round, or on. A
    // second loop from the same node goes in before its else edge.
    const back = { from, to, when: l.count > 0 && edges.some((e) => e.from === from && e.when === 'else') ? `the person asks to go back to ${to}` : 'the person asks for another round', max: l.count + 1 };
    const at = edges.findIndex((e) => e.from === from && e.when === 'else');
    if (at >= 0) edges.splice(at, 0, back);
    else edges = edges.flatMap((e) => (e.from === from && !e.when ? [back, { from, to: e.to, when: 'else' }] : [e]));
  }
  const edgeLine = (e) => `  - { from: ${e.from}, to: ${e.to}${e.when ? `, when: ${e.when === 'else' ? 'else' : JSON.stringify(e.when)}` : ''}${e.max ? `, max: ${e.max}` : ''} }`;
  const busiest = [...seq].sort((a, b) => b.turns - a.turns)[0];
  const notes = [
    `Drafted from session stages: ${list.map((s) => s.skill.replace(/^myspec:/, '')).join(' → ')}.`,
    busiest && busiest.turns ? `The person typed most after ${idOf.get(busiest)} (${busiest.turns} turn(s)): a gate may belong after it.` : 'The person typed nothing between stages.',
    'Free-form steps between skills (a demo, fixes) are not in the metrics: add them as prompt nodes.',
  ];
  return `---\nname: ${name}\ndescription: Drafted from a session; describe when to pick it\nstart: ${order[0]}\nnodes:\n${nodes.join('\n')}\nedges:\n${edges.map(edgeLine).join('\n')}\n---\n${notes.join('\n')}\n`;
}

function opts(args) {
  const o = { _: [] };
  for (let i = 0; i < args.length; i++) {
    if (args[i] === '--runs' || args[i] === '--name') { if (i + 1 >= args.length) throw new Exit(1, `${args[i]} needs a value`); o[args[i].slice(2)] = args[++i]; }
    else if (args[i] === '--keep-all') o.keepAll = true;
    else if (args[i].startsWith('--')) throw new Exit(1, `unknown option ${args[i]}`);
    else o._.push(args[i]);
  }
  return o;
}

export function main(argv) {
  const [cmd, ...rest] = argv;
  const o = opts(rest);
  if (cmd === 'sessions') {
    const runs = readRuns(runsFile(o.runs));
    const list = sessions(runs).filter((s) => stages(runs, s.session, { keepAll: o.keepAll }).length).slice(0, 15);
    if (!list.length) return 'no sessions with skill runs\n';
    return `${list.map((s) => `${s.session.slice(0, 8)}\t${s.end}\t${s.skills.length}\t${[...new Set(s.skills)].slice(0, 6).join(', ')}`).join('\n')}\n`;
  }
  if (cmd === 'stages' || cmd === 'draft') {
    if (o._.length !== 1) throw new Exit(1, `usage: ${cmd} <session-id|last>${cmd === 'draft' ? ' --name <name>' : ''}`);
    if (cmd === 'draft' && !ID.test(o.name ?? '')) throw new Exit(1, '--name must be lowercase letters, digits and -');
    const runs = readRuns(runsFile(o.runs));
    const session = pick(runs, o._[0], o.keepAll);
    const list = stages(runs, session, { keepAll: o.keepAll });
    if (!list.length) throw new Exit(1, `session ${session.slice(0, 8)} has no stages to extract${o.keepAll ? '' : ' (bookkeeping skills are left out; --keep-all keeps them)'}`);
    if (cmd === 'stages') return `${JSON.stringify({ session, stages: list }, null, 2)}\n`;
    return draft(list, o.name);
  }
  throw new Exit(1, 'usage: playbook-extract.mjs sessions | stages <session|last> | draft <session|last> --name <name> (see the header)');
}

const isMain = () => { try { return realpathSync(process.argv[1]) === fileURLToPath(import.meta.url); } catch { return false; } };
if (isMain()) {
  try { process.stdout.write(main(process.argv.slice(2))); } catch (e) {
    if (!(e instanceof Exit)) throw e;
    process.stderr.write(`playbook-extract: ${e.message}\n`);
    process.exit(e.code);
  }
}
