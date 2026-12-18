#!/usr/bin/env node
// flow-check.mjs
// Checks a feature's flow model (${aiDir}/features/{name}/flow.yml, format in
// skills/feature-spec/references/flow.md) with no model call, and reports
// each hole with a rule id, a path from `start` that reaches it, and a fix.
//
// Rule ids (the numbering of the workflow-mockups research, 2026-12-17):
//   R0  references: start, from, to and every field id name a declared step
//       or field; every field has a `why`
//   R1  every step is reachable from `start`
//   R2  an `end` step is reachable from every step
//   R3  every non-end step has a forward transition (a `wait` step is
//       exempt: its forward event comes from another actor); every `step`
//       and `review` has a Back or Out event, and `start` an Out event; a
//       step reached only by `once: true` transitions needs neither
//   R4  an `end` step has no transitions out
//   R7  guarded transitions with the same `from` and `event` are all
//       guarded and end with a single `guard: else`
//   R8  a loop has a transition that leaves it (R2 reported on a cycle)
//   R9  a transition with `submits` or `loads: true` has its `{event}-failed`
//       transition from the same step
//   R14 on every path, each field in `uses` or `submits` is collected on an
//       earlier step of that path, or on the step itself (a guard reads
//       what its step asked for)
//   R15 no field is collected on two steps of one path
//   R16 every collected field is used (on its own step or a later one) or
//       submitted later; every declared field is collected
//   R18 a review step uses every field it submits and has a `change`
//       transition to each step that collects one; each `change` from it
//       has `returns:` naming the review step
//
// A path is a walk from `start` along forward events (flow.md: not back,
// change, an Out event or `-failed`). The data rules (R14 to R16) use only
// forward events; the graph rules (R1, R2, R8) use every transition.
//
// With --mockups <dir> (the feature's mockups folder, built by
// feature-mockup --flow) it also checks the screens:
//   R0  <dir>/flow-fixture.json exists, "values" is an object with a
//       non-empty string or number for every used field, "paths" is a list
//   R5  one file per step, its name the step id (case and dashes ignored);
//       each transition the user fires from the step (not `-failed`, not
//       `timeout`, on a `wait` step only Back or Out) has a control with
//       data-flow="{event}" and a literal href="#{to}"; guarded transitions
//       on one event share one control, and one that stays on the step needs
//       no href; no control names an event the step lacks; a control's href
//       is a target of its event
//   R21 each step's file shows the fixture value of every field it uses, as
//       a whole word, after HTML entities are decoded
//   R22 each fixture path is a forward walk from start to an end step, and
//       the paths take every forward transition a forward walk can reach
// The fixture: { "values": { field: value }, "paths": [ { "id", "persona",
// "steps": [step ids] } ] }. Files are read as text, so any format works.
//
// The parser reads the YAML subset the format uses: block mappings and
// sequences, flow `{ }` and `[ ]` (also over several lines), quoted and plain
// scalars, `#` comments. Anything else is an error with its line number.
//
// Usage: node <plugin>/lib/flow-check.mjs <flow.yml> [--mockups <dir>]
// Exit: 0 no findings, 3 findings, 2 usage error, a file it cannot read or
// parse, or a model whose shape is wrong (no steps, a step without id, an
// id declared twice, `collects` that is not a list).

import { readdirSync, readFileSync } from 'node:fs';
import { join } from 'node:path';
import { pathToFileURL } from 'node:url';

// ---------- YAML subset ----------

class YamlError extends Error {
  constructor(line, msg) { super(`line ${line}: ${msg}`); }
}

// A quote opens a quoted scalar only where a scalar starts: at the start of
// the text or after `:`, `-`, `[`, `{` or `,` (spaces between allowed). An
// apostrophe inside a word ("can't") is plain text.
function opensQuote(text, i) {
  if (text[i] !== '"' && text[i] !== "'") return false;
  const before = text.slice(0, i).trimEnd();
  return before === '' || /[:\-[{,]$/.test(before);
}

// Calls visit(char, index) for each character outside quoted scalars, until
// it returns true; returns that index, or -1.
function scanUnquoted(text, visit) {
  let q = null;
  for (let i = 0; i < text.length; i++) {
    const c = text[i];
    if (q) {
      if (q === '"' && c === '\\') i++;
      else if (q === "'" && c === "'" && text[i + 1] === "'") i++;
      else if (c === q) q = null;
      continue;
    }
    if (opensQuote(text, i)) q = c;
    else if (visit(c, i)) return i;
  }
  return -1;
}

function stripComment(text) {
  const at = scanUnquoted(text, (c, i) => c === '#' && (i === 0 || /\s/.test(text[i - 1])));
  return at < 0 ? text : text.slice(0, at);
}

const ESCAPES = { n: '\n', t: '\t', r: '\r', '0': '\0', '"': '"', '\\': '\\', '/': '/', ' ': ' ' };

function scalar(raw) {
  const s = raw.trim();
  if (s === '' || s === '~' || s === 'null') return null;
  if (s === 'true') return true;
  if (s === 'false') return false;
  if (/^-?\d+(\.\d+)?$/.test(s)) return Number(s);
  return s;
}

function parseFlow(text, line) {
  let i = 0;
  const ws = () => { while (i < text.length && /\s/.test(text[i])) i++; };
  const fail = (m) => { throw new YamlError(line, m); };
  const quoted = () => {
    const q = text[i++];
    let out = '';
    for (;;) {
      if (i >= text.length) fail('unclosed quote');
      if (q === '"' && text[i] === '\\' && i + 1 < text.length) {
        const e = text[i + 1];
        if (e === 'u' && /^[0-9a-fA-F]{4}$/.test(text.slice(i + 2, i + 6))) { out += String.fromCharCode(parseInt(text.slice(i + 2, i + 6), 16)); i += 6; continue; }
        if (!(e in ESCAPES)) fail(`unknown escape "\\${e}"`);
        out += ESCAPES[e];
        i += 2;
        continue;
      }
      if (q === "'" && text[i] === "'" && text[i + 1] === "'") { out += "'"; i += 2; continue; }
      if (text[i] === q) { i++; return out; }
      out += text[i++];
    }
  };
  const plain = (stops) => {
    const from = i;
    while (i < text.length && !stops.includes(text[i]) && !(text[i] === ':' && (i + 1 === text.length || /\s/.test(text[i + 1])))) i++;
    return scalar(text.slice(from, i));
  };
  const value = (stops) => {
    ws();
    if (text[i] === '{') return map();
    if (text[i] === '[') return seq();
    if (text[i] === '"' || text[i] === "'") return quoted();
    return plain(stops);
  };
  const map = () => {
    i++;
    const out = {};
    for (;;) {
      ws();
      if (text[i] === '}') { i++; return out; }
      const key = String(text[i] === '"' || text[i] === "'" ? quoted() : plain(',}'));
      ws();
      if (text[i] !== ':') fail(`expected ":" after "${key}"`);
      if (Object.hasOwn(out, key)) fail(`duplicate key "${key}"`);
      i++;
      out[key] = value(',}');
      ws();
      if (text[i] === ',') { i++; continue; }
      if (text[i] === '}') { i++; return out; }
      fail('expected "," or "}"');
    }
  };
  const seq = () => {
    i++;
    const out = [];
    for (;;) {
      ws();
      if (text[i] === ']') { i++; return out; }
      out.push(value(',]'));
      ws();
      if (text[i] === ',') { i++; continue; }
      if (text[i] === ']') { i++; return out; }
      fail('expected "," or "]"');
    }
  };
  const v = value('');
  ws();
  if (i < text.length) fail(`unexpected text "${text.slice(i)}"`);
  return v;
}

const KEY = /^("[^"]*"|'[^']*'|[^\s"'{}[\],#&*!|>%@`-][^:]*?|-[^\s:][^:]*?):(\s+|$)/;

export function parseYaml(source) {
  const lines = [];
  source.replace(/^\uFEFF/, '').split(/\r?\n/).forEach((raw, n) => {
    const text = stripComment(raw).replace(/\s+$/, '');
    if (text.trim() === '' || text === '---') return;
    if (/^\s*\t/.test(text)) throw new YamlError(n + 1, 'tab indentation');
    lines.push({ n: n + 1, indent: text.length - text.trimStart().length, text: text.trimStart() });
  });
  let p = 0;

  // A flow value that opens a bracket may run over the next lines.
  const flowValue = (text, n) => {
    let joined = text;
    const open = () => {
      let depth = 0;
      scanUnquoted(joined, (c) => {
        if (c === '{' || c === '[') depth++;
        else if (c === '}' || c === ']') depth--;
        return false;
      });
      return depth;
    };
    if (/^[{[]/.test(joined.trim())) {
      while (open() > 0 && p < lines.length) joined += ' ' + lines[p++].text;
    }
    return parseFlow(joined, n);
  };

  const block = (indent) => (lines[p].text.startsWith('- ') || lines[p].text === '-' ? sequence(indent) : mapping(indent));

  const mapping = (indent) => {
    const out = {};
    while (p < lines.length && lines[p].indent === indent && !/^-(\s|$)/.test(lines[p].text)) {
      const { n, text } = lines[p];
      const m = KEY.exec(text);
      if (!m) throw new YamlError(n, `expected "key: value", got "${text}"`);
      const key = m[1].replace(/^(["'])(.*)\1$/, '$2');
      if (Object.hasOwn(out, key)) throw new YamlError(n, `duplicate key "${key}"`);
      const rest = text.slice(m[0].length);
      p++;
      if (rest !== '') out[key] = flowValue(rest, n);
      else if (p < lines.length && lines[p].indent > indent) out[key] = block(lines[p].indent);
      else if (p < lines.length && lines[p].indent === indent && /^-(\s|$)/.test(lines[p].text)) out[key] = sequence(indent);
      else out[key] = null;
    }
    return out;
  };

  const sequence = (indent) => {
    const out = [];
    while (p < lines.length && lines[p].indent === indent && /^-(\s|$)/.test(lines[p].text)) {
      const { n, text } = lines[p];
      const rest = text.slice(1).trimStart();
      if (rest === '') {
        p++;
        out.push(p < lines.length && lines[p].indent > indent ? block(lines[p].indent) : null);
      } else if (KEY.test(rest) && !/^[{["']/.test(rest)) {
        // "- key: value" starts a mapping whose keys sit at the column of "key".
        lines[p] = { n, indent: indent + (text.length - rest.length), text: rest };
        out.push(mapping(lines[p].indent));
      } else {
        p++;
        out.push(flowValue(rest, n));
      }
    }
    return out;
  };

  if (lines.length === 0) return null;
  const root = block(lines[0].indent);
  if (p < lines.length) throw new YamlError(lines[p].n, `unexpected indentation: "${lines[p].text}"`);
  return root;
}

// ---------- model ----------

const BACK = new Set(['back', 'change']);
const OUT = new Set(['cancel', 'save-exit', 'withdraw', 'timeout']);
const TYPES = new Set(['step', 'review', 'wait', 'end']);

export function eventKind(event) {
  if (BACK.has(event)) return 'back';
  if (OUT.has(event)) return 'out';
  if (event.endsWith('-failed')) return 'failure';
  return 'forward';
}

// An id may be written as a plain number; keep it as text.
const id = (v) => (typeof v === 'string' || typeof v === 'number' ? String(v) : null);
const isMap = (v) => v != null && typeof v === 'object' && !Array.isArray(v);

// Returns { errors } for a model whose shape stops the checks, or the model.
function load(doc) {
  const errors = [];
  if (!isMap(doc)) return { errors: ['the file is not a mapping'] };
  // A list of ids, or [] when absent; anything else is a shape error.
  const ids = (v, where) => {
    if (v == null) return [];
    if (Array.isArray(v) && v.every((x) => id(x) != null)) return v.map(id);
    errors.push(`${where} is not a list of ids`);
    return [];
  };
  if (!Array.isArray(doc.steps) || doc.steps.length === 0) errors.push('"steps" is missing or empty');
  if (doc.transitions != null && !Array.isArray(doc.transitions)) errors.push('"transitions" is not a list');
  if (doc.fields != null && !Array.isArray(doc.fields)) errors.push('"fields" is not a list');
  if (id(doc.start) == null) errors.push('"start" is missing');
  const steps = new Map();
  (Array.isArray(doc.steps) ? doc.steps : []).forEach((s, i) => {
    const sid = isMap(s) ? id(s.id) : null;
    if (sid == null) { errors.push(`steps[${i}] has no id`); return; }
    if (steps.has(sid)) { errors.push(`step "${sid}" is declared twice`); return; }
    if (!TYPES.has(s.type)) errors.push(`step "${sid}" has type "${s.type}"; use step, review, wait or end`);
    steps.set(sid, {
      id: sid, type: s.type, outcome: s.outcome,
      collects: ids(s.collects, `step "${sid}" collects`), uses: ids(s.uses, `step "${sid}" uses`),
    });
  });
  const transitions = [];
  (Array.isArray(doc.transitions) ? doc.transitions : []).forEach((t, i) => {
    const [from, event, to] = isMap(t) ? [id(t.from), id(t.event), id(t.to)] : [];
    if (from == null || event == null || to == null) {
      errors.push(`transitions[${i}] needs from, event and to`);
      return;
    }
    transitions.push({
      from, event, to, guard: t.guard == null ? null : String(t.guard),
      once: t.once === true, loads: t.loads === true, returns: t.returns == null ? null : id(t.returns), submits: ids(t.submits, `transitions[${i}] submits`), kind: eventKind(event),
    });
  });
  const fields = new Map();
  (Array.isArray(doc.fields) ? doc.fields : []).forEach((f, i) => {
    const fid = isMap(f) ? id(f.id) : null;
    if (fid == null) { errors.push(`fields[${i}] has no id`); return; }
    if (fields.has(fid)) { errors.push(`field "${fid}" is declared twice`); return; }
    fields.set(fid, { id: fid, why: f.why });
  });
  if (errors.length) return { errors };
  return { start: id(doc.start), steps, transitions, fields };
}

// ---------- checks ----------

function bfs(start, next) {
  const prev = new Map([[start, null]]);
  const queue = [start];
  while (queue.length) {
    const s = queue.shift();
    for (const t of next(s)) if (!prev.has(t)) { prev.set(t, s); queue.push(t); }
  }
  return prev;
}

function pathTo(prev, id) {
  if (!prev.has(id)) return null;
  const out = [];
  for (let s = id; s != null; s = prev.get(s)) out.unshift(s);
  return out;
}

export function check(model) {
  const { start, steps, transitions, fields } = model;
  const findings = [];
  const add = (rule, step, message, path, fix) => findings.push({ rule, step, message, path, fix });

  const out = new Map([...steps.keys()].map((id) => [id, []]));
  for (const t of transitions) out.get(t.from)?.push(t);
  const known = (t) => steps.has(t.from) && steps.has(t.to);
  const all = (s) => (out.get(s) ?? []).filter(known).map((t) => t.to);
  const fwd = (s) => (out.get(s) ?? []).filter((t) => known(t) && t.kind === 'forward').map((t) => t.to);

  // R0 references
  if (!steps.has(start)) add('R0', start, `start "${start}" is not a step`, null, 'set start to the id of the first step');
  for (const t of transitions) {
    for (const end of ['from', 'to']) {
      if (!steps.has(t[end])) add('R0', t.from, `transition ${t.from} --${t.event}--> ${t.to}: "${t[end]}" is not a step`, null, `declare step "${t[end]}" or fix the transition`);
    }
    for (const f of t.submits) if (!fields.has(f)) add('R0', t.from, `${t.from} --${t.event}--> submits "${f}", which is not in fields`, null, `add "${f}" to fields with its why`);
  }
  for (const s of steps.values()) {
    for (const f of [...s.collects, ...s.uses]) if (!fields.has(f)) add('R0', s.id, `"${f}" is not in fields`, null, `add "${f}" to fields with its why`);
    if (s.type === 'end' && !['success', 'stopped'].includes(s.outcome)) add('R0', s.id, 'end step has no outcome', null, 'set outcome: success or stopped');
  }
  for (const f of fields.values()) if (typeof f.why !== 'string' || f.why.trim() === '') add('R0', f.id, `field "${f.id}" has no why`, null, 'say why the journey needs it, or drop the field');
  if (!steps.has(start)) return findings;

  // R1, R2, R8 graph
  const reach = bfs(start, all);
  const rev = new Map([...steps.keys()].map((id) => [id, []]));
  for (const t of transitions) if (known(t)) rev.get(t.to).push(t.from);
  const ends = [...steps.values()].filter((s) => s.type === 'end').map((s) => s.id);
  const canEnd = new Set();
  const queue = [...ends];
  ends.forEach((e) => canEnd.add(e));
  while (queue.length) for (const p of rev.get(queue.shift())) if (!canEnd.has(p)) { canEnd.add(p); queue.push(p); }
  for (const id of steps.keys()) {
    if (!reach.has(id)) { add('R1', id, 'not reachable from start', null, `add a transition into "${id}", or remove it`); continue; }
    if (!canEnd.has(id)) {
      const loop = all(id).some((n) => bfs(n, all).has(id));
      if (loop) add('R8', id, 'in a loop with no way out to an end step', pathTo(reach, id), `add a transition that leaves the loop from "${id}" or a step in it`);
      else add('R2', id, 'no end step is reachable from here', pathTo(reach, id), `add a transition from "${id}" toward an end step`);
    }
  }

  // R3, R4 per step
  for (const s of steps.values()) {
    const kinds = new Set((out.get(s.id) ?? []).map((t) => t.kind));
    if (s.type === 'end') {
      if (kinds.size) add('R4', s.id, 'end step has transitions out', pathTo(reach, s.id), 'remove them, or make the step a step');
      continue;
    }
    if (s.type !== 'wait' && !kinds.has('forward')) add('R3', s.id, 'no forward transition', pathTo(reach, s.id), `add continue, submit or a domain event from "${s.id}"`);
    // A step reached only by `once: true` transitions follows a one-time
    // action (submit, pay): going back would repeat it, so it needs neither.
    const into = transitions.filter((t) => t.to === s.id && steps.has(t.from));
    const afterOnce = s.id !== start && into.length > 0 && into.every((t) => t.once);
    if ((s.type === 'step' || s.type === 'review') && !afterOnce) {
      if (s.id === start && !kinds.has('out')) add('R3', s.id, 'start step has no Out event', [s.id], 'add cancel or save-exit');
      else if (s.id !== start && !kinds.has('back') && !kinds.has('out')) add('R3', s.id, 'no Back or Out event', pathTo(reach, s.id), 'add back, cancel or save-exit');
    }
  }

  // R7 guards
  const groups = new Map();
  for (const t of transitions) {
    const k = `${t.from}\u0000${t.event}`;
    if (!groups.has(k)) groups.set(k, []);
    groups.get(k).push(t);
  }
  for (const g of groups.values()) {
    if (!g.some((t) => t.guard != null)) continue;
    const { from, event } = g[0];
    if (g.some((t) => t.guard == null)) add('R7', from, `"${event}" mixes guarded and unguarded transitions`, pathTo(reach, from), 'give each a guard, the last one guard: else');
    else if (!g.some((t) => t.guard === 'else')) add('R7', from, `guarded "${event}" has no guard: else`, pathTo(reach, from), `add ${from} --${event}--> with guard: else`);
    else if (g.filter((t) => t.guard === 'else').length > 1 || g.at(-1).guard !== 'else') add('R7', from, `guarded "${event}" must end with one guard: else`, pathTo(reach, from), 'keep a single guard: else, as the last of these transitions');
  }

  // R9 failure transitions
  for (const t of transitions) {
    if (!(t.submits.length || t.loads) || t.kind === 'failure') continue;
    if (!transitions.some((u) => u.from === t.from && u.event === `${t.event}-failed`)) {
      add('R9', t.from, `"${t.event}" ${t.loads ? 'loads data' : 'submits'} but has no "${t.event}-failed"`, pathTo(reach, t.from), `add ${t.from} --${t.event}-failed--> to the step that shows the error`);
    }
  }

  // R14: fields collected on every forward path into a step (must-analysis).
  const fwdReach = bfs(start, fwd);
  const allFields = new Set(fields.keys());
  for (const s of steps.values()) for (const f of s.collects) allFields.add(f);
  const inSet = new Map([...fwdReach.keys()].map((id) => [id, id === start ? new Set() : new Set(allFields)]));
  const fwdPreds = new Map([...fwdReach.keys()].map((id) => [id, []]));
  for (const id of fwdReach.keys()) for (const n of fwd(id)) fwdPreds.get(n).push(id);
  for (let changed = true; changed;) {
    changed = false;
    for (const id of fwdReach.keys()) {
      if (id === start) continue;
      const next = new Set(allFields);
      for (const p of fwdPreds.get(id)) {
        const pOut = new Set([...inSet.get(p), ...steps.get(p).collects]);
        for (const f of next) if (!pOut.has(f)) next.delete(f);
      }
      if (next.size !== inSet.get(id).size) { inSet.set(id, next); changed = true; }
    }
  }
  // A path into `id` on which no step collects `f`.
  const pathWithout = (id, f) => {
    const free = (s) => !steps.get(s).collects.includes(f);
    if (!free(start) && id !== start) return null;
    const prev = bfs(start, (s) => (free(s) ? fwd(s).filter((n) => n === id || free(n)) : []));
    return pathTo(prev, id);
  };
  const reported = new Set();
  const missing = (id, f, what) => {
    const key = `${id}\u0000${f}`;
    if (reported.has(key)) return;
    reported.add(key);
    add('R14', id, `${what} "${f}", which is not collected on every path before it`, pathWithout(id, f), `collect "${f}" on a step of this path, or stop using it here`);
  };
  // A step's own collects count: a guard on the step reads what it asked for.
  for (const id of fwdReach.keys()) {
    const s = steps.get(id);
    const have = new Set([...inSet.get(id), ...s.collects]);
    for (const f of s.uses) if (!have.has(f)) missing(id, f, 'uses');
    for (const t of out.get(id)) for (const f of t.submits) if (!have.has(f)) missing(id, f, `--${t.event}--> submits`);
  }

  // R15: two different steps on one forward path collect the same field.
  const seen = new Set();
  for (const a of fwdReach.keys()) {
    const after = bfs(a, fwd);
    for (const f of steps.get(a).collects) {
      for (const b of after.keys()) {
        if (b === a || !steps.get(b).collects.includes(f)) continue;
        const key = [f, ...[a, b].sort()].join('\u0000');
        if (seen.has(key)) continue;
        seen.add(key);
        add('R15', b, `collects "${f}" again (first on "${a}")`, [...pathTo(fwdReach, a), ...pathTo(after, b).slice(1)], `collect "${f}" once; show it on "${b}" with uses if it is needed there`);
      }
    }
  }

  // R16: collected fields used later; declared fields collected.
  const collected = new Set();
  for (const s of steps.values()) {
    for (const f of s.collects) {
      collected.add(f);
      const after = bfs(s.id, fwd);
      const used = [...after.keys()].some((id) => steps.get(id).uses.includes(f) || out.get(id).some((t) => t.submits.includes(f)));
      if (!used) add('R16', s.id, `collects "${f}", but no step from here on uses it and no transition submits it`, pathTo(reach, s.id), `use or submit "${f}" later, or stop asking for it`);
    }
  }
  for (const f of fields.keys()) if (!collected.has(f)) add('R16', f, `field "${f}" is declared but no step collects it`, null, `collect "${f}" on a step, or drop it from fields`);

  // R18: review steps show and link every submitted field.
  for (const s of steps.values()) {
    if (s.type !== 'review') continue;
    const submitted = new Set(out.get(s.id).flatMap((t) => t.submits));
    const changeTo = new Set(out.get(s.id).filter((t) => t.event === 'change').map((t) => t.to));
    for (const f of submitted) {
      if (!s.uses.includes(f)) add('R18', s.id, `submits "${f}" but does not show it`, pathTo(reach, s.id), `add "${f}" to the uses of "${s.id}"`);
      const owners = [...steps.values()].filter((o) => o.collects.includes(f)).map((o) => o.id);
      for (const o of owners) if (!changeTo.has(o)) add('R18', s.id, `has no change transition to "${o}", which collects "${f}"`, pathTo(reach, s.id), `add ${s.id} --change--> ${o} with returns: ${s.id}`);
    }
    for (const t of out.get(s.id)) {
      if (t.event === 'change' && t.returns !== s.id) add('R18', s.id, `the change to "${t.to}" does not return to "${s.id}"`, pathTo(reach, s.id), `add returns: ${s.id} to ${s.id} --change--> ${t.to}`);
    }
  }

  const order = (r) => Number(r.slice(1));
  return findings.sort((x, y) => order(x.rule) - order(y.rule));
}

// ---------- mockups (--mockups <dir>) ----------

export const FIXTURE = 'flow-fixture.json';
const norm = (name) => name.toLowerCase().replace(/[^a-z0-9]/g, '');

// Whether a transition is a control the user clicks on its step: not a
// failure, not a timeout, and on a `wait` step only Back or Out.
const isControl = (t, from) => t.kind !== 'failure' && t.event !== 'timeout' && (from.type !== 'wait' || t.kind !== 'forward');

// Each data-flow control: its event, and the literal href="#step" of its
// tag. The tag runs from the `<` before the attribute to the first `>`
// outside quotes and braces, so a JSX `() => x` inside it is kept; a bound
// `:href` or a `data-href` is no href.
const ATTR = String.raw`(?<![\w:-])`;
function controlsIn(text) {
  return [...text.matchAll(new RegExp(`${ATTR}data-flow\\s*=\\s*["']([^"']+)["']`, 'g'))].map((m) => {
    let i = m.index, depth = 0, quote = null;
    for (; i < text.length; i++) {
      const c = text[i];
      if (quote) { if (c === quote) quote = null; } else if (c === '"' || c === "'") quote = c;
      else if (c === '{') depth++;
      else if (c === '}') depth--;
      else if (c === '>' && depth <= 0) break;
    }
    const tag = text.slice(text.lastIndexOf('<', m.index), i + 1);
    return { event: m[1], href: new RegExp(`${ATTR}href\\s*=\\s*["']#([^"']*)["']`).exec(tag)?.[1] ?? null };
  });
}

// Whether a screen shows a value as a whole word, after HTML entities are
// decoded: "34" is in "Age 34", not in "2034".
const ENTITIES = { amp: '&', lt: '<', gt: '>', quot: '"', apos: "'", nbsp: ' ' };
const decode = (s) => s.replace(/&(#x[0-9a-f]+|#\d+|[a-z]+);/gi, (m, e) => (e[0] !== '#' ? ENTITIES[e.toLowerCase()] ?? m
  : String.fromCodePoint(e[1] === 'x' || e[1] === 'X' ? parseInt(e.slice(2), 16) : Number(e.slice(1)))));
const wordChar = (c) => c !== undefined && /[\p{L}\p{N}]/u.test(c);
function shows(text, value) {
  const t = decode(text);
  for (let i = t.indexOf(value); i >= 0; i = t.indexOf(value, i + 1)) {
    if (!wordChar(t[i - 1]) && !wordChar(t[i + value.length])) return true;
  }
  return false;
}
const asText = (v) => ((typeof v === 'string' || typeof v === 'number') && String(v).trim() ? String(v) : null);
const isObject = (x) => x !== null && typeof x === 'object' && !Array.isArray(x);

// files: Map of file name -> text (the mockups folder, flat). fixture: the
// parsed flow-fixture.json, or null when the folder has none.
export function checkMockups(model, files, fixture) {
  const { start, steps, transitions } = model;
  const findings = [];
  const add = (rule, step, message, fix) => findings.push({ rule, step, message, path: null, fix });
  const out = new Map([...steps.keys()].map((id) => [id, []]));
  for (const t of transitions) out.get(t.from)?.push(t);

  // R5: one file per step, a control per user transition, no dead controls.
  const byStep = new Map();
  for (const [name, text] of files) {
    if (name === FIXTURE || /\.(json|md)$/i.test(name)) continue;
    const base = norm(name.replace(/\.[^.]*$/, ''));
    const s = [...steps.keys()].find((id) => norm(id) === base);
    if (!s) continue;
    if (byStep.has(s)) add('R5', s, `two mockup files for step "${s}": ${byStep.get(s).name} and ${name}`, 'keep one file per step');
    else byStep.set(s, { name, text });
  }
  for (const s of steps.values()) {
    const file = byStep.get(s.id);
    if (!file) { add('R5', s.id, 'no mockup file for this step', `add ${s.id} in the project's mockup format`); continue; }
    const controls = controlsIn(file.text);
    const mine = out.get(s.id);
    const user = mine.filter((t) => isControl(t, s));
    for (const event of new Set(user.map((t) => t.event))) {
      const group = user.filter((t) => t.event === event);
      const own = controls.filter((c) => c.event === event);
      const targets = new Set(group.map((t) => t.to).filter((to) => to !== s.id));
      // Guarded transitions share one control; a transition that stays on
      // the step needs a control but no link. Otherwise each target has its own.
      if (group.some((t) => t.guard) || !targets.size) {
        if (!own.length) add('R5', s.id, `${file.name} has no control for "${event}"`, `add a control with data-flow="${event}" to ${file.name}`);
        continue;
      }
      for (const to of targets) {
        if (!own.some((c) => c.href === to)) add('R5', s.id, `${file.name} has no control for "${event}" to #${to}`, `add a link with data-flow="${event}" href="#${to}" to ${file.name}`);
      }
    }
    for (const c of controls) {
      const targets = mine.filter((t) => t.event === c.event && t.kind !== 'failure').map((t) => t.to);
      if (!targets.length) add('R5', s.id, `${file.name} has a control for "${c.event}", which "${s.id}" has no transition for`, `remove the control, or add the transition to flow.yml through the spec`);
      else if (c.href != null && !targets.includes(c.href)) add('R5', s.id, `${file.name}: the "${c.event}" control links to #${c.href}; flow.yml sends it to ${targets.join(' or ')}`, `set href="#${targets[0]}"`);
    }
  }

  if (!fixture) {
    add('R0', FIXTURE, `no ${FIXTURE} in the mockups folder`, 'write the shared data journey before the screens');
    return findings;
  }
  if (!isObject(fixture.values)) add('R0', FIXTURE, '"values" is not an object', 'write values as { "field": "text the screens show" }');
  if (!Array.isArray(fixture.paths)) add('R0', FIXTURE, '"paths" is not a list', 'write paths as a list of { id, persona, steps }');
  const values = isObject(fixture.values) ? fixture.values : null;
  const paths = Array.isArray(fixture.paths) ? fixture.paths : null;

  // R21: each step shows the fixture value of every field it uses.
  for (const s of values ? steps.values() : []) {
    const file = byStep.get(s.id);
    for (const f of s.uses) {
      if (!Object.hasOwn(values, f)) { add('R0', s.id, `${FIXTURE} has no value for "${f}"`, `add "${f}" to values`); continue; }
      const v = asText(values[f]);
      if (v === null) { add('R0', s.id, `${FIXTURE} has no text value for "${f}"`, `give "${f}" a non-empty string or number`); continue; }
      if (file && !shows(file.text, v)) add('R21', s.id, `${file.name} does not show "${f}" as ${JSON.stringify(v)}`, `show the fixture value of "${f}" exactly as written in ${FIXTURE}`);
    }
  }
  if (!paths) return findings;

  // R22: each path is a forward walk from start to an end; together they
  // take every forward transition.
  const taken = new Set();
  paths.forEach((p, i) => {
    const name = p && p.id ? String(p.id) : `paths[${i}]`;
    const walk = Array.isArray(p?.steps) ? p.steps.map(String) : [];
    if (walk[0] !== start) add('R22', name, `path does not begin at start "${start}"`, `begin it with ${start}`);
    if (steps.get(walk.at(-1))?.type !== 'end') add('R22', name, 'path does not finish on an end step', 'walk it to an end step');
    for (let k = 1; k < walk.length; k++) {
      const hop = transitions.filter((t) => t.from === walk[k - 1] && t.to === walk[k] && t.kind === 'forward');
      if (!hop.length) { add('R22', name, `no forward transition ${walk[k - 1]} → ${walk[k]}`, 'follow forward transitions in flow.yml'); break; }
      hop.forEach((t) => taken.add(t));
    }
  });
  // Only transitions a forward walk can reach: a step entered by an Out
  // event alone (timeout → expired) is on no path.
  const walkable = new Set([start]);
  for (const queue = [start]; queue.length;) {
    for (const t of out.get(queue.shift()) ?? []) {
      if (t.kind === 'forward' && steps.has(t.to) && !walkable.has(t.to)) { walkable.add(t.to); queue.push(t.to); }
    }
  }
  for (const t of transitions) {
    if (t.kind === 'forward' && walkable.has(t.from) && steps.has(t.to) && !taken.has(t)) {
      add('R22', t.from, `no fixture path takes ${t.from} --${t.event}${t.guard ? ` [${t.guard}]` : ''}--> ${t.to}`, `add a path through it to ${FIXTURE}, with a persona`);
    }
  }
  return findings;
}

export function format(findings) {
  return findings.map((f) => [
    `${f.rule} ${f.step}: ${f.message}`,
    ...(f.path ? [`  path: ${f.path.join(' → ')}`] : []),
    `  fix: ${f.fix}`,
  ].join('\n')).join('\n');
}

function main(argv) {
  const args = [...argv];
  let dir = null;
  const at = args.indexOf('--mockups');
  if (at >= 0) [, dir] = args.splice(at, 2);
  if (args.length !== 1 || args[0].startsWith('-') || (at >= 0 && !dir)) {
    process.stderr.write('usage: flow-check.mjs <flow.yml> [--mockups <dir>]\n');
    return 2;
  }
  const [flowFile] = args;
  let doc;
  try {
    doc = parseYaml(readFileSync(flowFile, 'utf8'));
  } catch (e) {
    process.stderr.write(`flow-check: ${flowFile}: ${e.message}\n`);
    return 2;
  }
  const model = load(doc);
  if (model.errors) {
    for (const e of model.errors) process.stderr.write(`flow-check: ${flowFile}: ${e}\n`);
    return 2;
  }
  const findings = check(model);
  if (dir) {
    let files, fixture = null;
    try {
      files = new Map(readdirSync(dir, { withFileTypes: true }).filter((e) => e.isFile()).map((e) => [e.name, readFileSync(join(dir, e.name), 'utf8')]));
      if (files.has(FIXTURE)) fixture = JSON.parse(files.get(FIXTURE));
    } catch (e) {
      process.stderr.write(`flow-check: ${dir}: ${e.message}\n`);
      return 2;
    }
    findings.push(...checkMockups(model, files, fixture));
  }
  if (!findings.length) {
    process.stdout.write('flow-check: no findings\n');
    return 0;
  }
  process.stdout.write(`${format(findings)}\n\nflow-check: ${findings.length} finding(s)\n`);
  return 3;
}

if (import.meta.url === pathToFileURL(process.argv[1] ?? '').href) process.exit(main(process.argv.slice(2)));
