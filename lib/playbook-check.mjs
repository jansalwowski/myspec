#!/usr/bin/env node
// playbook-check.mjs
// Checks a playbook (a named graph of stages, format in
// skills/playbook/references/format.md) with no model call, and reports each
// hole with a rule id and a fix. Can also print the graph as Mermaid or the
// checked model as JSON, for /myspec:playbook show and run.
//
// Rule ids:
//   P0  shape: top-level keys, name well formed and = file name, ids unique and well formed,
//       one kind key per node, references resolve, optional keys on the
//       right kinds, max >= 1, on_max only with max (and `else` only where
//       the node has another edge with when: else), a gate has 2 to 4
//       distinct options
//   P1  every node is reachable from start
//   P2  an end node is reachable from every node
//   P3  an end node has no edges out; every other node has one or more
//   P4  a gate has one edge per option, a check one edge for pass and one for
//       fail; another node with several edges out has distinct `when` on
//       each, ending with one `when: else`, last
//   P5  a node other than a gate with one edge out has no `when`
//   P6  every loop passes a gate or an edge with `max` (a check is not a
//       gate: a loop through one still needs a max)
//
// A node other than an end, gate or check with no edge out goes to the next
// node in the list (an implicit edge), so a straight playbook needs no edges.
//   W3  warning: an implicit edge out of a branch goes into another branch
//       of the same node (a forgotten edge, or meant)
//   P7  every `myspec:` skill name is a skill this plugin ships; a bare name
//       that is a myspec skill needs the prefix. A bare name that is not
//       (and not a known built-in such as code-review, nor a project skill in
//       .claude/skills/ of the playbook's project or a user skill in
//       $CLAUDE_CONFIG_DIR/skills/, default ~/.claude/skills/) is a warning
//       (W7): it cannot be checked here. A skill found with
//       `disable-model-invocation: true` is refused: the Skill tool will not
//       run it, and so is myspec:playbook: a playbook cannot run another.
//       `plugin:skill` names of other plugins are not checked
//   P8  args of a node that runs myspec:feature-complete have no --pr: only
//       the person approves a pull request (#968)
//
// The YAML subset is the one flow-check.mjs reads (its parser is reused).
//
// Usage: node <plugin>/lib/playbook-check.mjs <playbook.md> [--mermaid | --json]
//        node <plugin>/lib/playbook-check.mjs --list <aiDir>/playbooks
// --list prints one line per playbook, tab-separated: name, source (project,
// shipped, or project, replaces shipped), description. A missing project
// folder lists the shipped ones; exit 0.
// Exit: 0 no findings, 3 findings, 2 usage error or a file it cannot read
// or parse. With --mermaid or --json the output goes to stdout only on exit 0.

import { existsSync, readdirSync, readFileSync, realpathSync } from 'node:fs';
import { homedir } from 'node:os';
import { basename, dirname, join, relative, resolve } from 'node:path';
import { fileURLToPath } from 'node:url';
import { parseYaml } from './flow-check.mjs';

const PLUGIN = join(dirname(fileURLToPath(import.meta.url)), '..');
const KINDS = ['skill', 'chain', 'prompt', 'gate', 'check', 'end'];
const ID = /^[a-z0-9][a-z0-9-]*$/;
const ON = { title: KINDS, args: ['skill', 'chain'], autopilot: ['skill', 'chain'], options: ['gate'] };
const DEFAULT_OPTIONS = ['yes', 'no'];
const CHECK_OPTIONS = ['pass', 'fail'];
const ON_MAX = ['ask', 'stop', 'else'];
// Claude Code built-in skills a playbook may name without a prefix.
const BUILTINS = new Set(['code-review', 'simplify', 'security-review']);

// The frontmatter between the first two `---` lines, and the body after it.
export function split(text) {
  const m = /^\uFEFF?---\r?\n([\s\S]*?)\r?\n---[ \t]*(?:\r?\n|$)([\s\S]*)$/.exec(text);
  if (!m) throw new Error('no YAML frontmatter: the file must start with a --- line and close it with another');
  return { front: m[1], body: m[2].trim() };
}

const str = (v) => (typeof v === 'string' || typeof v === 'number' ? String(v) : null);

// Shape check (P0). Returns { model, findings }; model is null when the shape
// is too broken for the graph rules.
export function load(doc, file) {
  const findings = [];
  const add = (where, message, fix) => findings.push({ rule: 'P0', where, message, fix });
  if (!doc || typeof doc !== 'object' || Array.isArray(doc)) {
    add('file', 'the frontmatter is not a mapping', 'write name, description, start, nodes and edges as top-level keys');
    return { model: null, findings };
  }
  for (const key of ['name', 'description', 'start', 'nodes']) {
    if (doc[key] == null) add('file', `no "${key}"`, `add the top-level key "${key}"`);
  }
  const known = new Set(['name', 'description', 'start', 'nodes', 'edges']);
  for (const key of Object.keys(doc)) if (!known.has(key)) add('file', `unknown top-level key "${key}"`, 'remove it, or move the text to the Markdown body');
  if (doc.name != null && !ID.test(str(doc.name) ?? '')) add('file', `name "${doc.name}" is not lowercase letters, digits and -`, 'rename the playbook and its file, for example my-flow.md');
  else if (file && doc.name != null && str(doc.name) !== basename(file).replace(/\.md$/, '')) {
    add('file', `name "${doc.name}" does not match the file name ${basename(file)}`, 'rename the file or the playbook so they match');
  }
  if (doc.edges == null && Array.isArray(doc.nodes)) doc = { ...doc, edges: [] };
  if (!Array.isArray(doc.nodes) || !Array.isArray(doc.edges)) {
    if (doc.nodes != null && !Array.isArray(doc.nodes)) add('file', '"nodes" is not a list', 'write nodes as a list of { id, <kind>: ... }');
    if (doc.edges != null && !Array.isArray(doc.edges)) add('file', '"edges" is not a list', 'write edges as a list of { from, to }');
    return { model: null, findings };
  }

  const nodes = new Map();
  doc.nodes.forEach((raw, i) => {
    const where = `nodes[${i}]`;
    if (!raw || typeof raw !== 'object' || Array.isArray(raw)) { add(where, 'is not a mapping', 'write { id, <kind>: ... }'); return; }
    const id = str(raw.id);
    if (!id || !ID.test(id)) { add(where, `id "${raw.id ?? ''}" is missing or not lowercase letters, digits and -`, 'give the node an id like "spec-review"'); return; }
    if (nodes.has(id)) { add(id, 'id declared twice', 'rename one of the nodes'); return; }
    const kinds = KINDS.filter((k) => raw[k] != null);
    if (kinds.length !== 1) {
      add(id, kinds.length ? `has ${kinds.length} kind keys (${kinds.join(', ')})` : 'has no kind key', `give it exactly one of: ${KINDS.join(', ')}`);
      return;
    }
    const kind = kinds[0];
    const node = { id, kind, value: raw[kind], title: str(raw.title) ?? id };
    for (const key of Object.keys(raw)) {
      if (key === 'id' || key === kind) continue;
      if (!ON[key]) add(id, `unknown key "${key}"`, 'remove it');
      else if (!ON[key].includes(kind)) add(id, `"${key}" does not apply to a ${kind} node`, `remove it; it applies to ${ON[key].join(', ')}`);
    }
    if (kind === 'chain') {
      if (!Array.isArray(node.value) || !node.value.length || !node.value.every((s) => str(s))) add(id, 'chain is not a non-empty list of skill names', 'write chain: [skill-a, skill-b]');
      else node.value = node.value.map(String);
    } else if (!str(node.value) || !String(node.value).trim()) {
      add(id, `${kind} is empty`, `write the ${{ gate: 'question', end: 'outcome', prompt: 'prompt text', check: 'command', skill: 'skill name' }[kind]}`);
    } else node.value = String(node.value);
    if (raw.args != null) node.args = String(raw.args);
    if (raw.autopilot != null) {
      if (typeof raw.autopilot !== 'boolean') add(id, 'autopilot is not true or false', 'write autopilot: true');
      node.autopilot = raw.autopilot === true;
    }
    if (kind === 'gate') {
      const opts = raw.options == null ? DEFAULT_OPTIONS : raw.options;
      if (!Array.isArray(opts) || opts.length < 2 || opts.length > 4 || !opts.every((o) => str(o))) add(id, 'options is not a list of 2 to 4 answers', 'write options: [accept, fix]');
      else if (new Set(opts.map(String)).size !== opts.length) add(id, 'options repeat an answer', 'make every option different');
      node.options = Array.isArray(opts) ? opts.map(String) : DEFAULT_OPTIONS;
    }
    if (kind === 'check') node.options = CHECK_OPTIONS;
    nodes.set(id, node);
  });

  const edges = [];
  doc.edges.forEach((raw, i) => {
    const where = `edges[${i}]`;
    if (!raw || typeof raw !== 'object' || Array.isArray(raw)) { add(where, 'is not a mapping', 'write { from, to }'); return; }
    const edge = { from: str(raw.from), to: str(raw.to) };
    for (const key of Object.keys(raw)) if (!['from', 'to', 'when', 'max', 'on_max'].includes(key)) add(where, `unknown key "${key}"`, 'edges take from, to, when, max and on_max');
    for (const end of ['from', 'to']) {
      if (!edge[end]) add(where, `no "${end}"`, `add ${end}: <node id>`);
      else if (!nodes.has(edge[end])) add(where, `${end} "${edge[end]}" is not a node`, 'declare the node or fix the id');
    }
    if (raw.when != null) {
      if (!str(raw.when) || !String(raw.when).trim()) add(where, 'when is empty', 'write the condition or remove when');
      else edge.when = String(raw.when);
    }
    if (raw.max != null) {
      if (!Number.isInteger(raw.max) || raw.max < 1) add(where, `max "${raw.max}" is not a whole number of 1 or more`, 'write max: 3');
      else edge.max = raw.max;
    }
    if (raw.on_max != null) {
      if (raw.max == null) add(where, 'on_max without max', 'add max: N, or remove on_max');
      else if (!ON_MAX.includes(str(raw.on_max))) add(where, `on_max "${raw.on_max}" is not one of ${ON_MAX.join(', ')}`, 'write on_max: ask, stop or else');
      else edge.on_max = String(raw.on_max);
    }
    edges.push(edge);
  });
  edges.forEach((e, i) => {
    if (e.on_max !== 'else') return;
    const kind = nodes.get(e.from)?.kind;
    const other = edges.some((x) => x !== e && x.from === e.from && x.when === 'else');
    if (kind === 'gate' || kind === 'check') add(`edges[${i}]`, `on_max: else needs a node whose edges are conditions; a ${kind}'s edges are its ${kind === 'check' ? 'outcomes (pass, fail)' : 'options'}`, 'use on_max: ask or stop, or route the loop through a step node with an else edge');
    else if (!other) add(`edges[${i}]`, 'on_max: else, but the node has no other edge with when: else', 'add an else edge from the node, or use on_max: ask or stop');
  });

  // Implicit edges: a node with no edge out goes to the next node in the list.
  const listed = [...nodes.keys()];
  listed.forEach((id, i) => {
    const node = nodes.get(id);
    if (['end', 'gate', 'check'].includes(node.kind) || i === listed.length - 1) return;
    if (!edges.some((e) => e.from === id)) edges.push({ from: id, to: listed[i + 1], implicit: true });
  });
  // A branch with no edge out falls into the next node in the list. When
  // that node is another branch of the same node, the author may have
  // forgotten an edge: warn (it can be meant: an extra step, then on).
  for (const e of edges.filter((x) => x.implicit)) {
    for (const parent of edges.filter((x) => x.to === e.from && x.when != null)) {
      if (edges.some((x) => x.from === parent.from && x !== parent && x.when != null && x.to === e.to)) {
        findings.push({ rule: 'W3', where: e.from, message: `goes on to ${e.to} by list order, and ${e.to} is also another branch of ${parent.from}`, fix: `if ${e.from} should not run ${e.to}, add an edge from ${e.from}` });
      }
    }
  }

  const start = str(doc.start);
  if (doc.start != null && !nodes.has(start)) add('start', `"${doc.start}" is not a node`, 'name the first node');
  if (findings.some((f) => !f.rule.startsWith('W'))) return { model: null, findings };
  return { model: { name: str(doc.name), description: str(doc.description), start, nodes, edges }, findings };
}

function reach(from, next) {
  const seen = new Set([from]);
  const queue = [from];
  while (queue.length) for (const n of next(queue.shift())) if (!seen.has(n)) { seen.add(n); queue.push(n); }
  return seen;
}

// Graph rules P1 to P7 on a model load() accepted.
// Project skills sit in the playbook's project, found from the playbook file
// (the nearest folder up with .myspec.json or .git), else the current folder.
// A shipped playbook lives in the plugin: its project is the current folder.
function projectRoot(file) {
  const inPlugin = file && !relative(resolve(PLUGIN), resolve(file)).startsWith('..');
  if (file && !inPlugin) for (let dir = dirname(resolve(file)); ; dir = dirname(dir)) {
    if (existsSync(join(dir, '.myspec.json')) || existsSync(join(dir, '.git'))) return dir;
    if (dirname(dir) === dir) break;
  }
  return process.cwd();
}
export const skillDirs = (file) => [join(projectRoot(file), '.claude', 'skills'), join(process.env.CLAUDE_CONFIG_DIR || join(homedir(), '.claude'), 'skills')];
// The skill that opens the pull request --pr approves (playbook-state.mjs).
export const COMPLETE = 'myspec:feature-complete';
// A skill with disable-model-invocation: true runs only when the person types
// it: the Skill tool refuses it, so a run cannot get past its node.
export const userOnly = (skillMd) => {
  try { return /^disable-model-invocation:\s*true\s*$/m.test(split(readFileSync(skillMd, 'utf8')).front); } catch { return false; }
};

export function check(model, { pluginRoot = PLUGIN, file, otherSkills = skillDirs(file) } = {}) {
  const findings = [];
  const add = (rule, where, message, fix) => findings.push({ rule, where, message, fix });
  const { nodes, edges, start } = model;
  const out = new Map([...nodes.keys()].map((id) => [id, []]));
  const into = new Map([...nodes.keys()].map((id) => [id, []]));
  for (const e of edges) { out.get(e.from).push(e); into.get(e.to).push(e); }

  const reachable = reach(start, (id) => out.get(id).map((e) => e.to));
  for (const id of nodes.keys()) if (!reachable.has(id)) add('P1', id, 'not reachable from start', `add an edge into ${id}, or remove the node`);

  const ends = [...nodes.values()].filter((n) => n.kind === 'end').map((n) => n.id);
  const canEnd = new Set();
  for (const end of ends) for (const id of reach(end, (n) => into.get(n).map((e) => e.from))) canEnd.add(id);
  if (!ends.length) add('P2', 'file', 'no end node', 'add a node like { id: done, end: "Merged" } and an edge to it');
  else for (const id of nodes.keys()) if (reachable.has(id) && !canEnd.has(id)) add('P2', id, 'no end node is reachable from here', `add an edge from ${id} (or from a node after it) towards an end node`);

  for (const node of nodes.values()) {
    const from = out.get(node.id);
    if (node.kind === 'end') {
      if (from.length) add('P3', node.id, 'an end node has edges out', 'remove them, or make the node another kind');
      continue;
    }
    if (!from.length) { add('P3', node.id, 'no edge out', `add an edge from ${node.id}`); continue; }
    if (node.kind === 'gate' || node.kind === 'check') {
      for (const opt of node.options) {
        const n = from.filter((e) => e.when === opt).length;
        if (n !== 1) add('P4', node.id, `option "${opt}" is on ${n} edges`, `give exactly one edge from ${node.id} when: "${opt}"`);
      }
      for (const e of from) if (!node.options.includes(e.when)) add('P4', node.id, `edge to ${e.to} has when "${e.when ?? ''}", not one of the options ${node.options.join(', ')}`, `set when to one of the ${node.kind} options`);
      continue;
    }
    if (from.length === 1) {
      if (from[0].when != null) add('P5', node.id, `the only edge out has when "${from[0].when}" and nothing covers the other case`, 'remove when, or add the other case with when: else');
      continue;
    }
    const missing = from.filter((e) => e.when == null);
    if (missing.length) { add('P4', node.id, `${missing.length} of ${from.length} edges out have no when`, 'give each edge a condition, and the last one when: else'); continue; }
    const elses = from.filter((e) => e.when === 'else');
    if (elses.length !== 1 || from[from.length - 1].when !== 'else') add('P4', node.id, `the conditions do not end with exactly one when: else (found ${elses.length})`, 'make the last edge from this node when: else');
    const conds = from.map((e) => e.when.toLowerCase());
    if (new Set(conds).size !== conds.length) add('P4', node.id, 'two edges have the same condition', 'make each condition different');
  }

  // P6: drop edges out of gates and edges with max; whatever loop is left
  // has no point where the person or a limit stops it.
  const loose = new Map([...nodes.keys()].map((id) => [id, out.get(id).filter((e) => e.max == null && nodes.get(id).kind !== 'gate').map((e) => e.to)]));
  const state = new Map();
  const stack = [];
  let loop = null;
  const visit = (id) => {
    state.set(id, 1);
    stack.push(id);
    for (const to of loose.get(id)) {
      if (loop) return;
      if (state.get(to) === 1) { loop = [...stack.slice(stack.indexOf(to)), to]; return; }
      if (!state.has(to)) visit(to);
    }
    stack.pop();
    state.set(id, 2);
  };
  for (const id of nodes.keys()) if (!state.has(id) && !loop) visit(id);
  if (loop) add('P6', loop[0], `the loop ${loop.join(' → ')} has no gate and no edge with max`, 'add max: N to one of its edges, or a gate in the loop');

  for (const node of nodes.values()) {
    const skills = node.kind === 'skill' ? [node.value] : node.kind === 'chain' ? node.value : [];
    if (skills.includes(COMPLETE) && /(^|[^\w-])--pr(?![\w-])/i.test(node.args ?? '')) add('P8', node.id, '--pr in args would approve a pull request for the person', 'remove it; the person adds --pr when they start the run');
    for (const s of skills) {
      const m = /^myspec:(.+)$/.exec(s);
      const typed = (md) => userOnly(md) && add('P7', node.id, `${s} runs only when the person types it (disable-model-invocation), so the run cannot invoke it`, 'replace the node with a prompt node that asks the person to run it');
      if (m) {
        const md = join(pluginRoot, 'skills', m[1], 'SKILL.md');
        if (m[1] === 'playbook') add('P7', node.id, 'a playbook cannot run another playbook', 'put its nodes in this playbook, or use a prompt node that asks the person to start it');
        else if (!existsSync(md)) add('P7', node.id, `myspec has no skill "${m[1]}"`, 'fix the name; /myspec:playbook list shows the skills');
        else typed(md);
      } else if (!s.includes(':') && !BUILTINS.has(s)) {
        const other = otherSkills.map((d) => join(d, s, 'SKILL.md')).find((md) => existsSync(md));
        if (existsSync(join(pluginRoot, 'skills', s, 'SKILL.md'))) add('P7', node.id, `"${s}" is a myspec skill without its prefix`, `write myspec:${s}`);
        else if (!other) add('W7', node.id, `"${s}" is not a myspec skill, so it is not checked`, 'make sure it is a built-in or project skill (such as code-review), or add its plugin prefix');
        else typed(other);
      }
    }
  }
  return findings;
}

const label = (text) => String(text).replace(/"/g, '#quot;').replace(/\n/g, ' ');
const mid = (id) => `n_${id.replace(/-/g, "_")}`;
const short = (text, n = 60) => (text.length > n ? `${text.slice(0, n - 1)}…` : text);

export function mermaid(model) {
  const lines = ['flowchart TD'];
  for (const n of model.nodes.values()) {
    const auto = n.autopilot ? ' · autopilot' : '';
    if (n.kind === 'skill') lines.push(`  ${mid(n.id)}["${label(n.title)}<br/><small>${label(n.value)}${auto}</small>"]`);
    else if (n.kind === 'chain') lines.push(`  ${mid(n.id)}[["${label(n.title)}<br/><small>${label(n.value.map((s) => s.replace(/^myspec:/, '')).join(' → '))}${auto}</small>"]]`);
    else if (n.kind === 'prompt') lines.push(`  ${mid(n.id)}[/"${label(n.title === n.id ? short(n.value) : n.title)}"/]`);
    else if (n.kind === 'gate') lines.push(`  ${mid(n.id)}{"${label(short(n.value))}"}`);
    else if (n.kind === 'check') lines.push(`  ${mid(n.id)}{{"${label(n.title === n.id ? short(n.value) : n.title)}"}}`);
    else lines.push(`  ${mid(n.id)}(["${label(n.value)}"])`);
  }
  for (const e of model.edges) {
    const text = [e.when, e.max ? `max ${e.max}` : null, e.on_max && e.on_max !== 'ask' ? `then ${e.on_max}` : null].filter(Boolean).join(', ');
    lines.push(text ? `  ${mid(e.from)} -->|"${label(text)}"| ${mid(e.to)}` : `  ${mid(e.from)} --> ${mid(e.to)}`);
  }
  lines.push(`  style ${mid(model.start)} stroke-width:3px`);
  return lines.join('\n');
}

export function toJson(model, body) {
  return JSON.stringify({ ...model, nodes: [...model.nodes.values()], edges: model.edges, body }, null, 2);
}

export function format(findings) {
  return findings.map((f) => `${f.rule} ${f.where}: ${f.message}\n  fix: ${f.fix}`).join('\n');
}

// Every playbook the person can run: the project's (in the folder given) and
// the shipped ones, a project file replacing a shipped one of its name.
// Tab-separated: name, source, description.
export function list(projectDir, pluginRoot = PLUGIN) {
  const read = (dir) => {
    let names;
    try { names = readdirSync(dir).filter((n) => n.endsWith('.md')).sort(); } catch { return new Map(); }
    return new Map(names.map((n) => {
      let description;
      try { description = str(parseYaml(split(readFileSync(join(dir, n), 'utf8')).front)?.description) ?? '(no description)'; } catch (e) { description = `(cannot read: ${e.message})`; }
      return [n.replace(/\.md$/, ''), description.replace(/\s+/g, ' ')];
    }));
  };
  const own = read(projectDir);
  const shipped = read(join(pluginRoot, 'playbooks'));
  const rows = [...own].map(([n, d]) => [n, shipped.has(n) ? 'project, replaces shipped' : 'project', d]);
  for (const [n, d] of shipped) if (!own.has(n)) rows.push([n, 'shipped', d]);
  return rows.map((r) => r.join('\t')).join('\n');
}

function main(argv) {
  if (argv[0] === '--list') {
    if (argv.length !== 2) { process.stderr.write('usage: playbook-check.mjs --list <aiDir>/playbooks\n'); return 2; }
    const out = list(argv[1]);
    if (out) process.stdout.write(`${out}\n`);
    return 0;
  }
  const args = argv.filter((a) => a !== '--mermaid' && a !== '--json');
  const mode = argv.includes('--mermaid') ? 'mermaid' : argv.includes('--json') ? 'json' : 'check';
  if (args.length !== 1 || args[0].startsWith('-') || (argv.includes('--mermaid') && argv.includes('--json'))) {
    process.stderr.write('usage: playbook-check.mjs <playbook.md> [--mermaid | --json]\n');
    return 2;
  }
  const [file] = args;
  let doc, body;
  try {
    const parts = split(readFileSync(file, 'utf8'));
    body = parts.body;
    doc = parseYaml(parts.front);
  } catch (e) {
    process.stderr.write(`playbook-check: ${file}: ${e.message}\n`);
    return 2;
  }
  const { model, findings: all } = load(doc, file);
  if (model) all.push(...check(model, { file }));
  const findings = all.filter((f) => !f.rule.startsWith('W'));
  const warnings = all.filter((f) => f.rule.startsWith('W'));
  if (warnings.length) process.stderr.write(`${format(warnings)}\n`);
  if (findings.length) {
    const text = `${format(findings)}\n\nplaybook-check: ${findings.length} finding(s)\n`;
    if (mode === 'check') process.stdout.write(text);
    else process.stderr.write(text);
    return 3;
  }
  if (mode === 'mermaid') process.stdout.write(`${mermaid(model)}\n`);
  else if (mode === 'json') process.stdout.write(`${toJson(model, body)}\n`);
  else process.stdout.write(`playbook-check: no findings${warnings.length ? `, ${warnings.length} warning(s)` : ''}\n`);
  return 0;
}

// Run as a command, also when reached through a symlinked plugin path.
const isMain = () => { try { return realpathSync(process.argv[1]) === fileURLToPath(import.meta.url); } catch { return false; } };
if (isMain()) process.exit(main(process.argv.slice(2)));
