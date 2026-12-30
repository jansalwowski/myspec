#!/usr/bin/env node
// playbook-state.mjs
// The run state of /myspec:playbook run: which node a run is on, what each
// node returned, gate answers and loop counts. It survives a restarted
// session and is never committed:
// <main checkout>/.claude/state/playbooks/<run-id>.json.
//
// Usage:
//   node <plugin>/lib/playbook-state.mjs start <playbook.md> [--feature <f>] [--autopilot] [--pr]
//   node <plugin>/lib/playbook-state.mjs next <run-id> --result <text> [--when <text>] [--over-max]
//   node <plugin>/lib/playbook-state.mjs step <run-id> --result <text>
//   node <plugin>/lib/playbook-state.mjs ask <run-id>
//   node <plugin>/lib/playbook-state.mjs show <run-id> [--accept-change]
//   node <plugin>/lib/playbook-state.mjs seen <playbook.md>
//   node <plugin>/lib/playbook-state.mjs list
//   node <plugin>/lib/playbook-state.mjs stop <run-id> [--reason <text>]
//   node <plugin>/lib/playbook-state.mjs note <run-id> --kind <kind> --text <text> [--node <id>]
//   node <plugin>/lib/playbook-state.mjs note <run-id> --settle <n>
//   node <plugin>/lib/playbook-state.mjs pr <run-id> --off
//   node <plugin>/lib/playbook-state.mjs report <run-id>
//   Every command takes --state-dir <dir> (tests) in place of the default.
//
// start  check the playbook (playbook-check.mjs rules), create a run and
//        print it: { run, node, step, status }. --pr records that the person
//        approved opening a pull request (#968); it stays on for the run
// next   record the current node's result and move along its edge. With one
//        edge `--when` is not needed; with several it must name one edge's
//        `when` (a gate or check option, a condition as written, or `else`).
//        An edge with `max` taken more than max times follows its on_max:
//        ask (the default) refuses with exit 4 unless --over-max; stop ends
//        the run as stopped; else takes the node's `else` edge instead.
//        Reaching an end node finishes the run.
//        On a gate, next is refused until `ask` ran for this visit.
// step   on a chain node: record one skill's result and move to the next
//        skill of the chain; after the last one, use `next`
// ask    on a gate node: record that its question goes to the person now.
//        A message from before the question never answers it. show clears
//        it, so a resumed run asks its gate again
// show   print the run and its current node; refuses (exit 5) when the
//        playbook file changed since start, until --accept-change, which
//        reloads it (the current node must still exist)
// seen   print "seen <run-id>" when an earlier run of this file had the same
//        prompt and check nodes (the text the person confirmed), else
//        "not seen". A run from before this field counts as not seen
// list   print the runs that are not finished, newest first
// stop   end the run as stopped
// note   record one thing the end report must list, on the current node or
//        on --node (a node the run has reached):
//        autopilot (a question autopilot answered: "<question> → <answer>"),
//        skipped (a step not done, and why), evidence (a test run, a link),
//        left (what is left for the person: a push, a merge, a deploy).
//        --settle <n> marks note n (1-based, as `show` lists them) settled:
//        the run did it after all, so the report leaves it out of its kind
// pr     --off: the person took back --pr. There is no --on: the approval is
//        given only at start
// report print the run's end report as Markdown: the outcome, any playbook
//        change accepted during the run, one line per node, loops, and each
//        kind of note, "none" when there is none
//
// The printed node has `{feature}` in args replaced, `autopilot` true when
// the node or the run sets it, and for a chain the skill at `step`. With --pr
// on the run, args of feature-complete, and of no other skill, end in --pr.
//
// Exit: 0 ok, 1 bad arguments or an unknown run, 2 a playbook that does not
// parse or has findings, 4 a loop limit, 5 the playbook changed.

import { execFileSync } from 'node:child_process';
import { createHash } from 'node:crypto';
import { appendFileSync, existsSync, mkdirSync, readdirSync, readFileSync, realpathSync, renameSync, writeFileSync } from 'node:fs';
import { dirname, join, relative, resolve, sep } from 'node:path';
import { fileURLToPath } from 'node:url';
import { parseYaml } from './flow-check.mjs';
import { check, COMPLETE, load, split } from './playbook-check.mjs';

const HERE = dirname(fileURLToPath(import.meta.url));
const SHIPPED = join(HERE, '..', 'playbooks');
const RUN_ID = /^[a-z0-9][a-z0-9-]*$/;
// A feature, or a sub-feature as feature/sub-feature (feature-decompose).
const FEATURE = /^[a-z0-9][a-z0-9-]*(\/[a-z0-9][a-z0-9-]*)*$/;
const NOTE_KINDS = ['autopilot', 'skipped', 'evidence', 'left'];

class Exit extends Error {
  constructor(code, message) { super(message); this.code = code; }
}

function mainCheckout(dir) {
  try {
    return execFileSync('bash', [join(HERE, 'main-checkout.sh'), dir ?? process.cwd()], { encoding: 'utf8', stdio: ['ignore', 'pipe', 'ignore'] }).trim() || null;
  } catch { return null; }
}

// Where a run's playbook is now. A shipped playbook is looked up in this
// plugin version (a plugin update moves its directory); a project one at its
// path, else at the same place in the main checkout (its worktree may be gone).
function locate(pb) {
  if (pb.source === 'shipped') return join(SHIPPED, `${pb.name}.md`);
  if (existsSync(pb.file) || !pb.rel) return pb.file;
  const home = mainCheckout();
  return home ? join(home, pb.rel) : pb.file;
}

function describe(path, name) {
  const real = realpathSync(path);
  if (dirname(real) === realpathSync(SHIPPED)) return { name, source: 'shipped', file: real };
  const top = (() => { try { return execFileSync('git', ['-C', dirname(real), 'rev-parse', '--show-toplevel'], { encoding: 'utf8', stdio: ['ignore', 'pipe', 'ignore'] }).trim(); } catch { return null; } })();
  const rel = top ? relative(realpathSync(top), real) : null;
  return { name, source: 'project', file: real, ...(rel && !rel.startsWith(`..${sep}`) ? { rel } : {}) };
}

function stateDir(given) {
  if (given) { mkdirSync(resolve(given), { recursive: true }); return resolve(given); }
  const home = mainCheckout();
  if (!home) throw new Exit(1, 'not in a project checkout: run it inside the repository');
  const dir = join(home, '.claude', 'state', 'playbooks');
  mkdirSync(dir, { recursive: true });
  try {
    execFileSync('git', ['-C', home, 'check-ignore', '-q', dir], { stdio: 'ignore' });
  } catch {
    try {
      const exclude = execFileSync('git', ['-C', home, 'rev-parse', '--path-format=absolute', '--git-path', 'info/exclude'], { encoding: 'utf8' }).trim();
      mkdirSync(dirname(exclude), { recursive: true });
      appendFileSync(exclude, '.claude/state/\n');
    } catch { /* no git: nothing to ignore */ }
  }
  return dir;
}

function loadPlaybook(file) {
  let text;
  try { text = readFileSync(file, 'utf8'); } catch (e) {
    throw new Exit(2, e.code === 'ENOENT' ? `the playbook ${file} is gone (moved, renamed or deleted): restore it, or stop this run and start a new one` : `${file}: ${e.message}`);
  }
  let doc;
  try { doc = parseYaml(split(text).front); } catch (e) { throw new Exit(2, `${file}: ${e.message}`); }
  const { model, findings } = load(doc, file);
  if (model) findings.push(...check(model, { file }));
  // Warnings (W…) do not block a run: a project skill cannot be checked here.
  const errors = findings.filter((f) => !f.rule.startsWith('W'));
  if (errors.length) throw new Exit(2, `${file}: ${errors.length} finding(s); run playbook-check.mjs on it`);
  return { model, body: split(text).body, hash: createHash('sha256').update(text).digest('hex').slice(0, 16) };
}

// The text the person confirms before a project playbook's first run (run.md,
// Start step 3): every text the agent acts on. That is each node's kind,
// value (a prompt, a check command, a gate question, a skill), args, options,
// title and autopilot, each edge's condition and loop limit, the start node and
// the Markdown body. A run stores its hash, so `seen` can
// tell whether this text, in this file, was already confirmed.
function trustedText(model, body) {
  const nodes = [...model.nodes.values()].map((n) => [n.id, n.kind, n.value, n.args ?? null, n.options ?? null, n.title ?? null, n.autopilot ?? null]);
  nodes.sort((a, b) => a[0].localeCompare(b[0]));
  const edges = model.edges.map((e) => [e.from, e.to, e.when ?? null, e.max ?? null, e.on_max ?? null]).sort((a, b) => JSON.stringify(a).localeCompare(JSON.stringify(b)));
  return createHash('sha256').update(JSON.stringify({ start: model.start, nodes, edges, body })).digest('hex').slice(0, 16);
}

// The skill a node ran, for its history entry (extract reads it).
const ranSkill = (node, run) => (node.kind === 'chain' ? { skill: node.value[run.step] } : node.kind === 'skill' ? { skill: node.value } : {});
const now = () => new Date().toISOString().replace(/\.\d+Z$/, 'Z');
const file = (dir, id) => join(dir, `${id}.json`);

function read(dir, id) {
  if (!RUN_ID.test(id || '')) throw new Exit(1, `"${id ?? ''}" is not a run id`);
  try { return JSON.parse(readFileSync(file(dir, id), 'utf8')); } catch { throw new Exit(1, `no run "${id}" in ${dir}`); }
}

function write(dir, run) {
  run.updated = now();
  const tmp = `${file(dir, run.id)}.tmp`;
  writeFileSync(tmp, `${JSON.stringify(run, null, 2)}\n`);
  renameSync(tmp, file(dir, run.id));
}

// The node as the runner needs it.
function view(run, model) {
  const node = model.nodes.get(run.current);
  const out = { id: node.id, kind: node.kind, title: node.title, value: node.value };
  if (node.args != null) out.args = run.feature ? node.args.replaceAll('{feature}', run.feature) : node.args;
  if (node.kind === 'skill' || node.kind === 'chain') out.autopilot = Boolean(node.autopilot || run.autopilot);
  if (node.kind === 'chain') { out.step = run.step; out.skill = node.value[run.step]; out.steps = node.value.length; }
  if (run.pr && (out.skill ?? node.value) === COMPLETE) out.args = [out.args, '--pr'].filter(Boolean).join(' ');
  if (node.kind === 'gate' || node.kind === 'check') out.options = node.options;
  out.edges = model.edges.filter((e) => e.from === node.id).map(({ to, when, max, on_max: onMax }) => ({ to, ...(when ? { when } : {}), ...(max ? { max } : {}), ...(onMax ? { on_max: onMax } : {}) }));
  return out;
}

const print = (run, model) => `${JSON.stringify({ run: run.id, status: run.status, playbook: run.playbook.name, feature: run.feature, pr: Boolean(run.pr), node: view(run, model) }, null, 2)}\n`;

function opts(args, flags, valued) {
  const out = { _: [] };
  for (let i = 0; i < args.length; i++) {
    const a = args[i];
    if (valued.includes(a)) {
      if (i + 1 >= args.length) throw new Exit(1, `${a} needs a value`);
      out[a.slice(2)] = args[++i];
    } else if (flags.includes(a)) out[a.slice(2)] = true;
    else if (a.startsWith('--')) throw new Exit(1, `unknown option ${a}`);
    else out._.push(a);
  }
  return out;
}

function current(dir, id, { acceptChange = false } = {}) {
  const run = read(dir, id);
  const path = locate(run.playbook);
  const { model, hash } = loadPlaybook(path);
  if (hash !== run.playbook.hash) {
    if (!acceptChange) throw new Exit(5, `the playbook ${path} changed since this run started; show it, ask the person, then run: show ${id} --accept-change`);
    const node = model.nodes.get(run.current);
    if (!node) throw new Exit(5, `the changed playbook has no node "${run.current}"; stop this run and start a new one`);
    if (node.kind !== run.kind || (node.kind === 'chain' && run.step >= node.value.length)) {
      throw new Exit(5, `node "${run.current}" changed under the run (${run.kind}${run.kind === 'chain' ? ` at step ${run.step}` : ''}, now ${node.kind}${node.kind === 'chain' ? ` of ${node.value.length} skills` : ''}); stop this run and start a new one`);
    }
    run.playbook.hash = hash;
    run.playbook.file = path;
    run.history.push({ node: run.current, event: 'playbook-changed', at: now() });
  }
  return { run, model };
}

const cell = (text) => String(text ?? '').replace(/\|/g, '\\|').replace(/\s*\n\s*/g, ' ');

// The end report, from the run file alone: it needs no playbook, so it works
// for a stopped run whose playbook has since changed or gone.
export function report(run) {
  const notes = run.notes ?? [];
  const last = run.history[run.history.length - 1];
  const outcome = run.status === 'done' ? `done at ${run.current}`
    : run.status === 'stopped' ? `stopped at ${run.current}${last?.event === 'max-reached' ? ' (a loop reached its max)' : last?.result ? `: ${last.result}` : ''}`
      : `${run.status}, now at ${run.current}`;
  const lines = [
    `## Playbook ${run.playbook.name}: ${run.status} (run ${run.id})`,
    '',
    `- Feature: ${run.feature ?? 'none'}`,
    `- Outcome: ${outcome}`,
    `- Started ${run.started}${run.ended ? `, ended ${run.ended}` : ''}`,
    ...(run.pr ? ['- Pull request: approved at the start with --pr'] : run.prOff ? [`- Pull request: approval taken back ${run.prOff}`] : []),
    ...run.history.filter((h) => h.event === 'playbook-changed').map((h) => `- The playbook file changed during the run; the change was accepted at ${h.node}, ${h.at}`),
    '',
    '### Steps',
    '',
    '| # | Node | Result | Then |',
    '|---|---|---|---|',
  ];
  run.history.filter((h) => !h.event || h.event === 'max-reached').forEach((h, i) => {
    const then = h.to ? `${h.to}${h.when ? ` (${h.when})` : ''}${h.instead ? `, ${h.instead} at its max` : ''}` : h.event === 'max-reached' ? `stopped: ${h.limit} at its max` : h.skill ? 'next step' : '';
    lines.push(`| ${i + 1} | ${cell(h.skill ? `${h.node}: ${h.skill}` : h.node)} | ${cell(h.result)} | ${cell(then)} |`);
  });
  const loops = Object.entries(run.loops ?? {});
  lines.push('', '### Loops', '', loops.length ? loops.map(([k, n]) => `- ${k.replace('>', ' → ')}: ${n} time(s)`).join('\n') : 'none');
  for (const [kind, title] of [['autopilot', 'Decisions autopilot made for you'], ['skipped', 'Skipped'], ['evidence', 'Evidence'], ['left', 'Left for you']]) {
    const these = notes.filter((n) => n.kind === kind && !n.settled);
    const settled = notes.filter((n) => n.kind === kind && n.settled).length;
    const body = these.length ? these.map((n) => `- ${n.node}: ${cell(n.text)}`).join('\n') : 'none';
    lines.push('', `### ${title} (${these.length})`, '', settled ? `${body}\n\n${settled} more settled during the run.` : body);
  }
  return `${lines.join('\n')}\n`;
}

export function main(argv) {
  const [cmd, ...rest] = argv;
  const common = ['--state-dir'];
  if (cmd === 'start') {
    const o = opts(rest, ['--autopilot', '--pr'], [...common, '--feature']);
    if (o._.length !== 1) throw new Exit(1, 'usage: start <playbook.md> [--feature <f>] [--autopilot] [--pr]');
    const path = resolve(o._[0]);
    const { model, body, hash } = loadPlaybook(path);
    const dir = stateDir(o['state-dir']);
    const usesFeature = [...model.nodes.values()].some((n) => n.args?.includes('{feature}'));
    if (usesFeature && !o.feature) throw new Exit(1, `${model.name} passes {feature} to its skills: add --feature <name>`);
    if (o.feature != null && !FEATURE.test(o.feature)) throw new Exit(1, `feature "${o.feature}" is not lowercase letters, digits and -, with / before a sub-feature`);
    const base = [model.name, o.feature?.replaceAll('/', '--')].filter(Boolean).join('-');
    let n = 1;
    while (existsSync(file(dir, `${base}-${n}`))) n++;
    const run = {
      id: `${base}-${n}`, status: 'active',
      playbook: { ...describe(path, model.name), hash, trusted: trustedText(model, body) },
      feature: o.feature ?? null, autopilot: Boolean(o.autopilot), pr: Boolean(o.pr),
      current: model.start, kind: model.nodes.get(model.start).kind, step: 0, loops: {}, history: [], started: now(),
    };
    write(dir, run);
    return print(run, model);
  }
  if (cmd === 'next' || cmd === 'step') {
    const o = opts(rest, ['--over-max'], [...common, '--result', '--when']);
    if (o._.length !== 1 || o.result == null) throw new Exit(1, `usage: ${cmd} <run-id> --result <text>${cmd === 'next' ? ' [--when <text>] [--over-max]' : ''}`);
    const dir = stateDir(o['state-dir']);
    const { run, model } = current(dir, o._[0]);
    if (run.status !== 'active') throw new Exit(1, `run ${run.id} is ${run.status}`);
    const node = model.nodes.get(run.current);
    if (cmd === 'step') {
      if (node.kind !== 'chain') throw new Exit(1, `${node.id} is a ${node.kind} node, not a chain: use next`);
      if (run.step >= node.value.length - 1) throw new Exit(1, `${node.value[run.step]} is the last skill of ${node.id}: use next`);
      run.history.push({ node: node.id, skill: node.value[run.step], result: o.result, at: now() });
      run.step++;
      write(dir, run);
      return print(run, model);
    }
    if (node.kind === 'chain' && run.step < node.value.length - 1) {
      throw new Exit(1, `${node.id} is at ${node.value[run.step]}, skill ${run.step + 1} of ${node.value.length}: finish the chain with step before next`);
    }
    if (node.kind === 'gate' && run.asked !== node.id) throw new Exit(1, `${node.id} is a gate that was not asked: run ask ${run.id}, put its question to the person, and record only their answer to it`);
    const edges = model.edges.filter((e) => e.from === node.id);
    let edge;
    if (edges.length === 1 && (o.when == null || o.when === edges[0].when)) [edge] = edges;
    else {
      if (o.when == null) throw new Exit(1, `${node.id} has ${edges.length} edges: add --when with one of: ${edges.map((e) => e.when).join(' | ')}`);
      edge = edges.find((e) => e.when === o.when) ?? edges.find((e) => e.when?.toLowerCase() === o.when.toLowerCase());
      if (!edge) throw new Exit(1, `no edge from ${node.id} has when "${o.when}"; one of: ${edges.map((e) => e.when ?? '(none)').join(' | ')}`);
    }
    const atMax = (e) => e.max && (run.loops[`${e.from}>${e.to}`] ?? 0) + 1 > e.max;
    let limit = null;
    // At its max an edge follows its on_max; `else` moves to the node's else
    // edge, which then follows its own on_max (at most once more). --over-max
    // lets the run go past the max of the edge it ends on, after the redirect.
    for (let hop = 0; hop < 2 && atMax(edge); hop++) {
      if (edge.on_max === 'stop' && !o['over-max']) {
        run.history.push({ node: node.id, ...ranSkill(node, run), result: o.result, event: 'max-reached', ...(edge.when ? { when: edge.when } : {}), limit: `${edge.from}>${edge.to}`, ...(limit ? { instead: limit } : {}), at: now() });
        run.status = 'stopped';
        run.ended = now();
        write(dir, run);
        return print(run, model);
      }
      if (edge.on_max !== 'else' || edge.when === 'else') break;
      limit = `${edge.from}>${edge.to}`;
      edge = edges.find((e) => e.when === 'else');
    }
    const key = `${edge.from}>${edge.to}`;
    const taken = (run.loops[key] ?? 0) + 1;
    if (atMax(edge) && !o['over-max']) throw new Exit(4, `${key} was taken ${edge.max} time(s), its max: ask the person whether to go on (then add --over-max) or take another edge`);
    run.history.push({ node: node.id, ...ranSkill(node, run), result: o.result, ...(edge.when ? { when: edge.when } : {}), ...(limit ? { event: 'max-reached', instead: limit } : {}), to: edge.to, at: now() });
    if (edge.max) run.loops[key] = taken;
    run.current = edge.to;
    run.kind = model.nodes.get(edge.to).kind;
    run.step = 0;
    delete run.asked;
    if (model.nodes.get(edge.to).kind === 'end') { run.status = 'done'; run.ended = now(); }
    write(dir, run);
    return print(run, model);
  }
  if (cmd === 'ask') {
    const o = opts(rest, [], common);
    if (o._.length !== 1) throw new Exit(1, 'usage: ask <run-id>');
    const dir = stateDir(o['state-dir']);
    const { run, model } = current(dir, o._[0]);
    if (run.status !== 'active') throw new Exit(1, `run ${run.id} is ${run.status}`);
    const node = model.nodes.get(run.current);
    if (node.kind !== 'gate') throw new Exit(1, `${node.id} is a ${node.kind} node, not a gate`);
    run.asked = node.id;
    run.history.push({ node: node.id, event: 'asked', at: now() });
    write(dir, run);
    return `asked ${node.id}: put its question to the person now, and record with next only the answer they give to it\n`;
  }
  if (cmd === 'show') {
    const o = opts(rest, ['--accept-change'], common);
    if (o._.length !== 1) throw new Exit(1, 'usage: show <run-id> [--accept-change]');
    const dir = stateDir(o['state-dir']);
    const { run, model } = current(dir, o._[0], { acceptChange: Boolean(o['accept-change']) });
    // A resume runs show: a gate asked in an earlier session is asked again,
    // so a message from before the new question cannot answer it.
    const wasAsked = run.asked != null;
    delete run.asked;
    if (o['accept-change'] || wasAsked) write(dir, run);
    return `${JSON.stringify({ ...JSON.parse(print(run, model)), history: run.history, loops: run.loops, notes: run.notes ?? [] }, null, 2)}\n`;
  }
  if (cmd === 'seen') {
    const o = opts(rest, [], common);
    if (o._.length !== 1) throw new Exit(1, 'usage: seen <playbook.md>');
    const path = resolve(o._[0]);
    const { model, body } = loadPlaybook(path);
    const real = realpathSync(path);
    const want = trustedText(model, body);
    const dir = stateDir(o['state-dir']);
    const hit = readdirSync(dir).filter((f) => f.endsWith('.json')).map((f) => { try { return JSON.parse(readFileSync(join(dir, f), 'utf8')); } catch { return null; } })
      .find((r) => r?.playbook?.file === real && r.playbook.trusted === want);
    return hit ? `seen ${hit.id}\n` : 'not seen\n';
  }
  if (cmd === 'list') {
    const o = opts(rest, [], common);
    const dir = stateDir(o['state-dir']);
    const runs = readdirSync(dir).filter((f) => f.endsWith('.json')).map((f) => { try { return JSON.parse(readFileSync(join(dir, f), 'utf8')); } catch { return null; } })
      .filter((r) => r && r.status !== 'done' && r.status !== 'stopped').sort((a, b) => (b.updated ?? '').localeCompare(a.updated ?? ''));
    if (!runs.length) return 'no open playbook runs\n';
    return `${runs.map((r) => `${r.id}\t${r.status}\t${r.playbook.name}\t${r.feature ?? '-'}\t${r.current}\t${r.updated}`).join('\n')}\n`;
  }
  if (cmd === 'stop') {
    const o = opts(rest, [], [...common, '--reason']);
    if (o._.length !== 1) throw new Exit(1, 'usage: stop <run-id> [--reason <text>]');
    const dir = stateDir(o['state-dir']);
    const run = read(dir, o._[0]);
    run.status = 'stopped';
    run.ended = now();
    run.history.push({ node: run.current, event: 'stopped', ...(o.reason ? { result: o.reason } : {}), at: now() });
    write(dir, run);
    return `run ${run.id} stopped at ${run.current}\n`;
  }
  if (cmd === 'note') {
    const o = opts(rest, [], [...common, '--kind', '--text', '--node', '--settle']);
    const usage = 'usage: note <run-id> --kind <kind> --text <text> [--node <id>], or note <run-id> --settle <n>';
    if (o._.length !== 1) throw new Exit(1, usage);
    const dir = stateDir(o['state-dir']);
    const run = read(dir, o._[0]);
    if (o.settle != null) {
      if (o.kind || o.text || o.node) throw new Exit(1, usage);
      const n = Number(o.settle);
      const note = Number.isInteger(n) && n >= 1 ? run.notes?.[n - 1] : undefined;
      if (!note) throw new Exit(1, `--settle ${o.settle}: the run has ${run.notes?.length ?? 0} note(s), numbered from 1`);
      note.settled = now();
      write(dir, run);
      return `settled note ${n} (${note.kind}) on ${note.node}\n`;
    }
    if (!o.kind || !o.text?.trim()) throw new Exit(1, usage);
    if (!NOTE_KINDS.includes(o.kind)) throw new Exit(1, `--kind "${o.kind}" is not one of ${NOTE_KINDS.join(', ')}`);
    const reached = new Set([...run.history.map((h) => h.node), run.current]);
    if (o.node != null && !reached.has(o.node)) throw new Exit(1, `--node "${o.node}" is not a node this run has reached (${[...reached].join(', ')})`);
    const node = o.node ?? run.current;
    (run.notes ??= []).push({ node, kind: o.kind, text: o.text.trim(), at: now() });
    write(dir, run);
    return `noted (${o.kind}) on ${node}\n`;
  }
  if (cmd === 'pr') {
    const o = opts(rest, ['--off'], common);
    if (o._.length !== 1 || !o.off) throw new Exit(1, 'usage: pr <run-id> --off');
    const dir = stateDir(o['state-dir']);
    const run = read(dir, o._[0]);
    if (!run.pr) throw new Exit(1, `run ${run.id} has no --pr approval`);
    run.pr = false;
    run.prOff = now();
    write(dir, run);
    return `run ${run.id}: --pr taken back; ask before a push or a pull request\n`;
  }
  if (cmd === 'report') {
    const o = opts(rest, [], common);
    if (o._.length !== 1) throw new Exit(1, 'usage: report <run-id>');
    return report(read(stateDir(o['state-dir']), o._[0]));
  }
  throw new Exit(1, 'usage: playbook-state.mjs start | next | step | ask | show | seen | list | stop | note | pr | report (see the header)');
}

// Run as a command, also when reached through a symlinked plugin path.
const isMain = () => { try { return realpathSync(process.argv[1]) === fileURLToPath(import.meta.url); } catch { return false; } };
if (isMain()) {
  try {
    process.stdout.write(main(process.argv.slice(2)));
  } catch (e) {
    if (!(e instanceof Exit)) throw e;
    process.stderr.write(`playbook-state: ${e.message}\n`);
    process.exit(e.code);
  }
}
