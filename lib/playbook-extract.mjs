#!/usr/bin/env node
// playbook-extract.mjs
// Reads the skill runs friction-scan records at session end
// (<main checkout>/.claude/state/metrics/runs.jsonl, one JSON record per
// line, `kind: "skill"`) and turns the stages of one or more sessions into a
// draft playbook, for /myspec:playbook extract. The draft is a starting point: the
// agent generalizes it with the person (names, gates, prompt steps).
//
// Kept: skill runs on the main thread (trigger user-slash or model),
// feature-pipeline skills one stage handed off to before the person typed
// again (nested: an autopilot run), and every skill a playbook run invoked
// (nested, started while /myspec:playbook ran: those are its nodes). Which
// skills those were comes from the run files in <state>/playbooks/ next to
// the metrics; with no run file for the window, a nested skill counts when
// no other stage was running as it started.
// Dropped: other nested skills, skills run in a subagent, and bookkeeping
// (bootstrap, session-*, memory skills, playbook itself, and every myspec
// skill only the person can start, such as init and update), unless
// --keep-all. Repeats of one skill in a row fold
// into one stage. A record rewritten by a resumed session counts once.
// A stage's turns are the person's own: a top-level window loses the turns
// of the nested windows inside it, and a played stage loses the gate
// answers given after its node ended (its window stays open past it).
//
// Draft rules (no model call):
//   - each stage is a skill node; a skill name without a prefix that this
//     plugin ships gets `myspec:`
//   - feature-pipeline stages in a row with no input from the person (0 turns,
//     nested or model-run) fold into one chain with autopilot: true; a stage
//     the person answered in is a node of its own, never in a chain
//   - a stage that comes back after one or two others (A, B, A) is a loop:
//     the edge back gets `max:` = how often it came back, and the stages in
//     between keep their order
//   - the stage after which the person typed most is marked in the notes as
//     where a gate may belong
//   - several sessions: their stage lists are aligned in order (longest
//     common subsequence); a stage seen in only some of them is kept and
//     flagged, and a loop takes the highest count seen. The sessions of one
//     playbook run resumed in a later session are joined into one example.
//     Only sessions that
//     ran feature-complete are used, unless --any
//   - the Markdown body explains each node: in how many sessions it was
//     seen, loops, chains, autopilot candidates (a single stage, not the
//     session's last, where the person typed nothing in any session), and
//     how many examples it rests on. When a session ran a playbook, the body
//     says so: that run's file has the gates and prompts the metrics lack
//
// Usage:
//   node <plugin>/lib/playbook-extract.mjs sessions [--runs <file>]
//   node <plugin>/lib/playbook-extract.mjs stages <session-id|last> [--runs <file>] [--keep-all]
//   node <plugin>/lib/playbook-extract.mjs draft <session-id|last> [<session-id> ...] --name <name> [--runs <file>] [--keep-all] [--any]
// `sessions` prints: id, end, stage count, the first stages, and `completed`
// when the session ran feature-complete. Its counts are the ones `stages` and
// `draft` use. `last` is the newest session with stages; stderr names how
// many newer sessions it passed over.
// A session id may be given by its first 8 or more characters.
// Exit: 0 ok, 1 bad arguments, no such session or no stages, 2 the runs file
// cannot be read.

import { execFileSync } from 'node:child_process';
import { existsSync, readdirSync, readFileSync, realpathSync } from 'node:fs';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';
import { parseYaml } from './flow-check.mjs';
import { load, skillDirs, split, userOnly } from './playbook-check.mjs';

const HERE = dirname(fileURLToPath(import.meta.url));
const PLUGIN = join(HERE, '..');
const MAIN_THREAD = new Set(['user-slash', 'model']);
const BOOKKEEPING = /^myspec:(bootstrap|session-.+|memor.+|housekeep|doctor|playbook)$/;
// A skill only the person can start (disable-model-invocation: init, update,
// or a project or user skill that sets it) cannot be a node (P7):
// leave it out like bookkeeping. Found where playbook-check looks.
const typed = new Map();
const userOnlySkill = (skill) => {
  if (!typed.has(skill)) {
    const m = /^myspec:(.+)$/.exec(skill);
    const md = m ? join(PLUGIN, 'skills', m[1], 'SKILL.md') : skill.includes(':') ? null : skillDirs().map((d) => join(d, skill, 'SKILL.md')).find((f) => existsSync(f));
    typed.set(skill, Boolean(md) && userOnly(md));
  }
  return typed.get(skill);
};
const bookkeeping = (skill) => BOOKKEEPING.test(skill) || userOnlySkill(skill);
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
  // with the highest schema, then the latest end, as friction-scan's stats do
  // (schema 2 ends some windows earlier). A record with no
  // timestamps (an empty window) cannot be placed in order.
  const byId = new Map();
  for (const line of text.split('\n')) {
    if (!line) continue;
    let r;
    try { r = JSON.parse(line); } catch { continue; }
    if (!r || r.kind !== 'skill' || !r.session || !r.skill || typeof r.start !== 'string' || typeof r.end !== 'string') continue;
    const key = r.id ?? `${r.session}:${r.start}:${r.skill}`;
    const old = byId.get(key);
    const [a, b] = [r.schema ?? 1, old?.schema ?? 1];
    if (!old || (a === b ? r.end >= old.end : a > b)) byId.set(key, r);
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

function pick(runs, key, st) {
  const all = sessions(runs);
  if (key === 'last') {
    const at = all.findIndex((x) => st(x.session).length);
    if (at < 0) throw new Exit(1, 'no ended session has stages to extract');
    if (at > 0) process.stderr.write(`playbook-extract: last is ${all[at].session.slice(0, 8)}; ${at} newer session(s) had no stages (only bookkeeping or skills only the person can start)\n`);
    return all[at].session;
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
const PLAYBOOK = 'myspec:playbook';
const playbookRuns = (runs, session) => runs.filter((r) => r.session === session && MAIN_THREAD.has(r.trigger) && qualify(r.skill) === PLAYBOOK);
export const ranPlaybook = (runs, session) => playbookRuns(runs, session).length > 0;

// Whether a run file entry belongs to this session. Only sessions that
// worked on the run count: the one whose /myspec:playbook window holds the
// run's start (a run file no known session started is left out), and each
// session with a metrics record of one of the run's node skills inside that
// node's span (a resumed run). A session that only listed or showed
// playbooks is neither. Of those, the entry belongs to the session whose
// playbook window started last before the entry was written. Two sessions
// that worked on one run at the same time cannot be told apart: run files
// keep no session id.
const workedOn = new WeakMap();
function sessionsOf(runs, plays, run) {
  const memo = workedOn.get(plays) ?? new Map();
  workedOn.set(plays, memo);
  if (memo.has(run)) return memo.get(run);
  const its = plays.filter((p) => p.run === run);
  const out = new Set();
  let started = false;
  for (const r of runs) {
    const t = Date.parse(r.start);
    if (MAIN_THREAD.has(r.trigger) && qualify(r.skill) === PLAYBOOK) {
      if (its.length && its[0].start >= t - 1000 && its[0].start <= Date.parse(r.end) + 1000) { out.add(r.session); started = true; }
    } else if (its.some((p) => p.skill && (p.skill === r.skill || p.skill === qualify(r.skill)) && t >= p.from - 1000 && t <= p.at + 1000)) out.add(r.session);
  }
  // Without a session that started it, the run is not this checkout's to place.
  const result = started ? out : new Set();
  memo.set(run, result);
  return result;
}

function ownedBy(runs, plays, play, session) {
  const worked = sessionsOf(runs, plays, play.run);
  if (!worked.has(session)) return false;
  let best = null;
  for (const r of runs) {
    if (!worked.has(r.session) || !MAIN_THREAD.has(r.trigger) || qualify(r.skill) !== PLAYBOOK) continue;
    const s = Date.parse(r.start);
    if (s - 1000 <= play.at && (!best || s > best.s)) best = { s, session: r.session };
  }
  return best?.session === session;
}

// The playbook runs that wrote entries in this session.
export const runIds = (runs, session, plays) => new Set(plays.filter((p) => ownedBy(runs, plays, p, session)).map((p) => p.run));

// The skills each playbook run invoked, from its run file in
// <state>/playbooks/: one { run, start, from, at, skill } per history entry that ran a
// skill: run is the run's id, start the run's start, from the time of the
// entry before (the node or step began after it) and at the time its node
// ended. The run file is exact; the metrics windows are not (a model-run
// skill stays open until the session ends). A run file from before beta.4
// names the skill of chain steps only: the playbook file gives the others.
// A gate's answer is { run, start, from, at, answer: true }.
function nodeKinds(file) {
  try {
    const { model } = load(parseYaml(split(readFileSync(file, 'utf8')).front), file);
    return new Map([...(model?.nodes.values() ?? [])].map((n) => [n.id, n]));
  } catch { return new Map(); }
}

// The run's own path, or for a shipped playbook this plugin's copy (the run
// may have used a checkout that is gone).
const playbookFile = (pb) => (pb.file && existsSync(pb.file)) || pb.source !== 'shipped' || !ID.test(pb.name ?? '') ? pb.file : join(PLUGIN, 'playbooks', `${pb.name}.md`);

export function readPlays(dir) {
  let names;
  try { names = readdirSync(dir).filter((n) => n.endsWith('.json')); } catch { return []; }
  const out = [];
  for (const n of names) {
    let run;
    try { run = JSON.parse(readFileSync(join(dir, n), 'utf8')); } catch { continue; }
    const start = Date.parse(run?.started);
    if (Number.isNaN(start) || !Array.isArray(run.history)) continue;
    const runId = run.id ?? n.replace(/\.json$/, '');
    let nodes;
    const node = (id) => (nodes ??= run.playbook ? nodeKinds(playbookFile(run.playbook)) : new Map()).get(id);
    let from = start;
    for (const h of run.history) {
      const at = Date.parse(h?.at);
      if (Number.isNaN(at)) continue;
      // Only a node that ended (next, or a stop at a loop's max) ran its
      // skill; other events (stopped, playbook-changed) only mark time.
      if (!h.event || h.event === 'max-reached') {
        const n = h.node ? node(h.node) : undefined;
        const skill = h.skill ?? (n?.kind === 'skill' ? n.value : undefined);
        if (skill) out.push({ run: runId, start, from, at, skill });
        // The person's answer at a gate: a turn of the gate, not of the
        // stage whose metrics window is still open.
        else if (n?.kind === 'gate' && !h.event) out.push({ run: runId, start, from, at, answer: true });
      }
      from = at;
    }
  }
  return out;
}

export function stages(runs, session, { keepAll = false, plays = [] } = {}) {
  const windows = playbookRuns(runs, session);
  const inPlaybook = (r) => windows.some((w) => r.start >= w.start && r.start <= w.end);
  // A run file entry is written when its node ends: the skill started after
  // the entry before it and before that (1 s slack: run files keep whole
  // seconds). Run files are shared by every session of the checkout, and a
  // resumed run goes on in a later session: an entry belongs to the session
  // whose playbook window started last before the entry was written.
  const mine = plays.filter((p) => ownedBy(runs, plays, p, session));
  const played = (r) => {
    const t = Date.parse(r.start);
    return mine.some((p) => (p.skill === r.skill || p.skill === qualify(r.skill)) && t >= p.from - 1000 && t <= p.at + 1000);
  };
  const ranHere = mine.some((p) => p.skill);
  // Without a run file, guess from the metrics: they nest flat, so a helper
  // a node's skill calls (implement-phase inside feature-implement) is nested
  // and inside the playbook's window too. Only a skill that starts while no
  // other stage runs is one the playbook invoked.
  const open = [];
  const kept = (r) => {
    if (MAIN_THREAD.has(r.trigger) || r.trigger !== 'nested') return MAIN_THREAD.has(r.trigger);
    if (PIPELINE.test(qualify(r.skill))) return true;
    // An autopilot hand-off to feature-complete: the session finished a feature.
    if (!ranHere && qualify(r.skill) === COMPLETE) return true;
    if (ranHere) return played(r);
    return inPlaybook(r) && !open.some((o) => r.start >= o.start && r.start < o.end);
  };
  // The person's own turns in a window, computed once the stages are known.
  // Metrics count a turn in every open window: a top-level window's count
  // includes that of each nested window inside it, and a window left open
  // past its node also holds the answers at gates after it. Only nested
  // windows that are stages themselves take their turns away: a helper's
  // (implement-phase) stay with the stage that ran it. Turns typed in a
  // later prompt node cannot be placed: metrics keep no turn times.
  const mineRuns = runs.filter((x) => x.session === session).sort((a, b) => a.start.localeCompare(b.start));
  const own = (r, staged) => {
    let t = r.turns ?? 0;
    if (r.trigger !== 'nested') {
      let last = null;
      for (const c of mineRuns) {
        if (!staged.has(c) || c.trigger !== 'nested' || c.start < r.start || c.end > r.end) continue;
        // Nested windows are flat; if one sits inside another, count the outer one only.
        if (last && c.end <= last.end) continue;
        t -= c.turns ?? 0;
        last = c;
      }
    }
    const s = Date.parse(r.start), e = Date.parse(r.end);
    const spans = mine.filter((p) => p.skill && (p.skill === r.skill || p.skill === qualify(r.skill)) && p.at >= s - 1000 && p.at <= e + 1000);
    if (spans.length) {
      // A gate answer inside the window but outside every run of this node.
      t -= mine.filter((p) => p.answer && p.at >= s && p.at <= e + 1000 && !spans.some((x) => p.at >= x.from && p.at <= x.at)).length;
    }
    return Math.max(0, t);
  };
  const out = [];
  for (const r of mineRuns) {
    if (!kept(r)) continue;
    const skill = qualify(r.skill);
    // A user-only skill is no stage, but helpers it starts are still its own.
    if (skill !== PLAYBOOK && !BOOKKEEPING.test(skill)) open.push(r);
    if (!keepAll && bookkeeping(skill)) continue;
    // Nested under a pipeline stage is quiet (an autopilot hand-off); a
    // non-pipeline skill a playbook ran is a stage of its own.
    const quiet = r.trigger === 'nested' && PIPELINE.test(skill);
    const prev = out[out.length - 1];
    if (prev && prev.skill === skill) { prev.end = r.end; prev.recs.push(r); prev.runs++; continue; }
    out.push({ skill, trigger: r.trigger, feature: r.feature ?? null, start: r.start, end: r.end, turns: 0, runs: 1, quiet, recs: [r] });
  }
  const staged = new Set(out.flatMap((st) => st.recs));
  return out.map(({ recs, ...st }) => ({ ...st, turns: recs.reduce((n, r) => n + own(r, staged), 0) }));
}

const COMPLETE = 'myspec:feature-complete';
export const completed = (list) => list.some((s) => s.skill === COMPLETE);

// Align several sessions' stage lists into one, in order: stages the
// longest common subsequence pairs up are one stage; the others are kept
// where they ran. Each stage carries the sessions it was seen in.
export function align(lists) {
  let merged = lists[0].map((st) => ({ ...st, seen: new Set([0]) }));
  for (let j = 1; j < lists.length; j++) {
    const b = lists[j];
    const m = merged.length, n = b.length;
    const L = Array.from({ length: m + 1 }, () => new Array(n + 1).fill(0));
    for (let x = m - 1; x >= 0; x--) for (let y = n - 1; y >= 0; y--) {
      L[x][y] = merged[x].skill === b[y].skill ? L[x + 1][y + 1] + 1 : Math.max(L[x + 1][y], L[x][y + 1]);
    }
    const out = [];
    let x = 0, y = 0;
    while (x < m || y < n) {
      if (x < m && y < n && merged[x].skill === b[y].skill) {
        const a = merged[x];
        a.seen.add(j);
        a.turns = Math.max(a.turns, b[y].turns);
        a.quiet = a.quiet && b[y].quiet;
        out.push(a); x++; y++;
      } else if (x < m && (y >= n || L[x + 1][y] >= L[x][y + 1])) out.push(merged[x++]);
      else out.push({ ...b[y++], seen: new Set([j]) });
    }
    merged = out;
  }
  return merged;
}

const nodeId = (skill, used) => {
  const base = skill.replace(/^.*:/, '').replace(/^feature-/, '').replace(/[^a-z0-9-]/g, '-') || 'stage';
  let id = base, n = 2;
  while (used.has(id)) id = `${base}-${n++}`;
  used.add(id);
  return id;
};

export function draft(list, name, { sessions: count = 1, complete = true, playbook = false } = {}) {
  list = list.map((st) => ({ ...st, seen: st.seen ?? new Set([0]) }));
  // Loops: a stage seen again within the next 3 stages closes a loop back to
  // its first sighting. Collapse the repeats, count them.
  const seq = [];
  const loops = [];
  for (const st of list) {
    // A repeat is a loop only when one session ran both: two sessions that
    // ran the same skills in another order are not a loop.
    const target = seq.slice(-3).find((x) => x.skill === st.skill && [...st.seen].some((k) => x.seen.has(k)));
    if (target) {
      const last = seq[seq.length - 1];
      target.turns += st.turns;
      for (const k of st.seen) target.seen.add(k);
      if (target === last) continue;
      const loop = loops.find((l) => l.from === last && l.to === target);
      // Several sessions: a loop's count is the most rounds one session ran.
      const l = loop ?? { from: last, to: target, by: new Map() };
      if (!loop) loops.push(l);
      for (const k of st.seen) l.by.set(k, (l.by.get(k) ?? 0) + 1);
      continue;
    }
    seq.push({ ...st, seen: new Set(st.seen) });
  }
  for (const l of loops) l.count = Math.max(...l.by.values());
  // Chains: pipeline stages in a row with no input from the person.
  const groups = [];
  for (const st of seq) {
    const prev = groups[groups.length - 1];
    const loopy = loops.some((l) => l.from === st || l.to === st);
    // A pipeline stage joins the one before it when it ran with no input
    // from the person: no turns, and nested under it or model-run. A stage
    // the person answered in (approved a plan) stays a node of its own, and
    // the silent stages after it start a new chain: every chain is autopilot.
    const joins = PIPELINE.test(st.skill) && st.turns === 0 && (st.quiet || st.trigger !== 'user-slash');
    if (prev && prev.pipeline && joins && prev.items[0].turns === 0 && !loopy && !prev.loopy) prev.items.push(st);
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
  const why = [];
  for (const g of groups) {
    const id = idOf.get(g.items[0]);
    const seen = Math.min(...g.items.map((s) => s.seen.size));
    if (count > 1 && seen < count) why.push(`- ${id}: seen in ${seen} of ${count} sessions. Keep it, put a gate before it, or remove it.`);
    if (g.items.length > 1) why.push(`- ${id}: ${g.items.length} pipeline stages ran with no input from the person, so they are one chain with autopilot: true.`);
    // The session's last stage may have ended waiting on a question: its
    // silence says nothing.
    else if (PIPELINE.test(g.items[0].skill) && g.items[0].turns === 0 && !g.loopy && g !== groups[groups.length - 1]) why.push(`- ${id}: the person typed nothing while it ran${count > 1 ? ' in any session' : ''}: a candidate for autopilot: true.`);
  }
  for (const l of loops) why.push(`- ${idOf.get(l.from)} → ${idOf.get(l.to)}: came back ${l.count} time(s)${count > 1 ? ' at most in one session' : ''}, so max: ${l.count + 1}.`);
  if (busiest && busiest.turns) why.push(`- ${idOf.get(busiest)}: the person typed most here (${busiest.turns} turn(s)${count > 1 ? ' in one session' : ''}): a gate may belong after it.`);
  const notes = [
    `Drafted from ${count} session(s): ${list.map((s) => s.skill.replace(/^myspec:/, '')).join(' → ')}.`,
    count === 1 ? 'One example: confirm it with more sessions (extract with several session ids) before you rely on it.' : null,
    complete ? null : `${count === 1 ? 'This session' : 'Some of these sessions'} did not run feature-complete: check that the work went well before you keep this playbook.`,
    'Free-form steps between skills (a demo, fixes) are not in the metrics: add them as prompt nodes.',
    playbook ? `${count === 1 ? 'This session' : 'One or more of these sessions'} ran a playbook. Its run file in .claude/state/playbooks/ has the prompts, gate answers, loops and notes that the metrics lack: compare this draft with that playbook.` : null,
    '',
    '## How each node was drafted',
    '',
    ...(why.length ? why : ['- every stage ran once, in this order.']),
  ].filter((l) => l !== null);
  return `---\nname: ${name}\ndescription: Drafted from ${count === 1 ? 'a session' : `${count} sessions`}; describe when to pick it\nstart: ${order[0]}\nnodes:\n${nodes.join('\n')}\nedges:\n${edges.map(edgeLine).join('\n')}\n---\n${notes.join('\n')}\n`;
}

function opts(args) {
  const o = { _: [] };
  for (let i = 0; i < args.length; i++) {
    if (args[i] === '--runs' || args[i] === '--name') { if (i + 1 >= args.length) throw new Exit(1, `${args[i]} needs a value`); o[args[i].slice(2)] = args[++i]; }
    else if (args[i] === '--keep-all') o.keepAll = true;
    else if (args[i] === '--any') o.any = true;
    else if (args[i].startsWith('--')) throw new Exit(1, `unknown option ${args[i]}`);
    else o._.push(args[i]);
  }
  return o;
}

export function main(argv) {
  const [cmd, ...rest] = argv;
  const o = opts(rest);
  // Run files sit next to the metrics: <state>/metrics/runs.jsonl, <state>/playbooks/.
  const load = () => {
    const file = runsFile(o.runs);
    const runs = readRuns(file);
    const plays = readPlays(join(dirname(dirname(file)), 'playbooks'));
    return { runs, plays, st: (id, keepAll = o.keepAll) => stages(runs, id, { keepAll, plays }) };
  };
  if (cmd === 'sessions') {
    const { runs, st } = load();
    const list = sessions(runs).map((s) => ({ ...s, stages: st(s.session) })).filter((s) => s.stages.length).slice(0, 15);
    if (!list.length) return 'no sessions with skill runs\n';
    const names = (st) => [...new Set(st.map((x) => x.skill.replace(/^myspec:/, '')))].slice(0, 6).join(', ');
    return `${list.map((s) => `${s.session.slice(0, 8)}\t${s.end}\t${s.stages.length}\t${names(s.stages)}${completed(st(s.session, true)) ? '\tcompleted' : ''}`).join('\n')}\n`;
  }
  if (cmd === 'draft' && o._.length > 1) {
    if (!ID.test(o.name ?? '')) throw new Exit(1, '--name must be lowercase letters, digits and -');
    const { runs, plays, st } = load();
    const ids = [...new Set(o._.map((k) => pick(runs, k, st)))];
    const found = ids.map((id) => ({ id, list: st(id) }));
    const empty = found.filter((x) => !x.list.length);
    if (empty.length) process.stderr.write(`playbook-extract: left out ${empty.map((x) => x.id.slice(0, 8)).join(', ')}: no stages (only bookkeeping or skills only the person can start)\n`);
    // A playbook run resumed in a later session is one example, not two:
    // join the sessions that wrote entries of the same run (directly or
    // through another session), in time order.
    const groups = [];
    for (const x of found.filter((y) => y.list.length)) {
      const g = { runs: runIds(runs, x.id, plays), parts: [x] };
      for (const y of groups.filter((h) => [...g.runs].some((r) => h.runs.has(r)))) {
        y.runs.forEach((r) => g.runs.add(r));
        g.parts.push(...y.parts);
        groups.splice(groups.indexOf(y), 1);
      }
      groups.push(g);
    }
    // A stage the break cut in two (the last of one session, the first of
    // the next) is one stage. draft() folds repeats in a row the same way.
    const all = groups.map((g) => g.parts.sort((a, b) => a.list[0].start.localeCompare(b.list[0].start))).map((parts) => ({
      label: parts.map((p) => p.id.slice(0, 8)).join('+'),
      parts,
      list: parts.map((p) => p.list).reduce((acc, next) => {
        const last = acc[acc.length - 1];
        if (last && next[0] && last.skill === next[0].skill) return [...acc.slice(0, -1), { ...last, end: next[0].end, turns: last.turns + next[0].turns, quiet: last.quiet && next[0].quiet }, ...next.slice(1)];
        return [...acc, ...next];
      }, []),
    }));
    const joined = all.filter((x) => x.parts.length > 1);
    if (joined.length) process.stderr.write(`playbook-extract: joined ${joined.map((x) => x.label).join(', ')}: one playbook run resumed in a later session\n`);
    const used = o.any ? all : all.filter((x) => completed(x.list));
    const left = all.filter((x) => !used.includes(x));
    if (!used.length) throw new Exit(1, `none of these sessions ran ${COMPLETE}; add --any to use them anyway`);
    const note = left.length ? `playbook-extract: left out ${left.map((x) => x.label).join(', ')}: no ${COMPLETE} (--any keeps them)\n` : '';
    if (note) process.stderr.write(note);
    used.sort((a, b) => b.list.length - a.list.length);
    return draft(align(used.map((x) => x.list)), o.name, { sessions: used.length, complete: used.every((x) => completed(x.list)), playbook: used.some((x) => x.parts.some((p) => ranPlaybook(runs, p.id))) });
  }
  if (cmd === 'stages' || cmd === 'draft') {
    if (o._.length !== 1) throw new Exit(1, `usage: ${cmd} <session-id|last>${cmd === 'draft' ? ' [<session-id> ...] --name <name>' : ''}`);
    if (cmd === 'draft' && !ID.test(o.name ?? '')) throw new Exit(1, '--name must be lowercase letters, digits and -');
    const { runs, st } = load();
    const session = pick(runs, o._[0], st);
    const list = st(session);
    if (!list.length) throw new Exit(1, `session ${session.slice(0, 8)} has no stages to extract${o.keepAll ? '' : ' (bookkeeping and skills only the person can start, such as update, are left out; --keep-all keeps them)'}`);
    if (cmd === 'stages') return `${JSON.stringify({ session, stages: list }, null, 2)}\n`;
    return draft(list, o.name, { complete: completed(list), playbook: ranPlaybook(runs, session) });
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
