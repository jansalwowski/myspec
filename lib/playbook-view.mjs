#!/usr/bin/env node
// playbook-view.mjs
// Draws a checked playbook as a Visual Buddy content fragment: a heading, the
// description and one inline SVG. No scripts and no network, and every stroke
// and text uses currentColor, as skills/brainstorm/visual-buddy.md asks for
// diagrams. Read-only: the editor is later work.
//
// Layout: nodes sit in rows by their longest forward distance from start
// (edges back to an earlier node are drawn as curves on the right). Node kinds
// differ by outline: skill solid, chain double, prompt dashed, gate a rhombus,
// end a pill. A thick outline marks start; `current` (a run's node) is filled.
//
// Usage: node <plugin>/lib/playbook-view.mjs <playbook.md> [--current <node-id>]
// Exit: 0 the fragment on stdout, 3 findings (on stderr), 2 usage or parse error.

import { readFileSync, realpathSync } from 'node:fs';
import { fileURLToPath } from 'node:url';
import { parseYaml } from './flow-check.mjs';
import { check, format, load, split } from './playbook-check.mjs';

const W = 190, H = 56, GAP_X = 40, GAP_Y = 64, PAD = 30, BACK = 70;

const esc = (s) => String(s).replace(/&/g, '&amp;').replace(/</g, '&lt;').replace(/>/g, '&gt;').replace(/"/g, '&quot;');
const cut = (s, n) => (s.length > n ? `${s.slice(0, n - 1)}…` : s);

// Back edges: those that close a cycle in a depth-first walk from start.
function backEdges(model) {
  const out = new Map([...model.nodes.keys()].map((id) => [id, []]));
  model.edges.forEach((e, i) => out.get(e.from).push(i));
  const back = new Set();
  const state = new Map();
  const visit = (id) => {
    state.set(id, 1);
    for (const i of out.get(id)) {
      const to = model.edges[i].to;
      if (state.get(to) === 1) back.add(i);
      else if (!state.has(to)) visit(to);
    }
    state.set(id, 2);
  };
  visit(model.start);
  for (const id of model.nodes.keys()) if (!state.has(id)) visit(id);
  return back;
}

export function layout(model) {
  const back = backEdges(model);
  const fwd = model.edges.filter((_, i) => !back.has(i));
  const row = new Map([[model.start, 0]]);
  // Longest path on the forward graph (a DAG): relax until nothing changes.
  for (let changed = true, guard = 0; changed && guard < model.nodes.size + 1; guard++) {
    changed = false;
    for (const e of fwd) {
      if (!row.has(e.from)) continue;
      const r = row.get(e.from) + 1;
      if ((row.get(e.to) ?? -1) < r) { row.set(e.to, r); changed = true; }
    }
  }
  let last = Math.max(0, ...row.values());
  for (const id of model.nodes.keys()) if (!row.has(id)) row.set(id, ++last);
  const rows = [];
  for (const id of model.nodes.keys()) (rows[row.get(id)] ??= []).push(id);
  const widest = Math.max(...rows.map((r) => r?.length ?? 0));
  const width = PAD * 2 + widest * W + (widest - 1) * GAP_X + BACK * 2;
  const pos = new Map();
  rows.forEach((ids, r) => {
    if (!ids) return;
    const span = ids.length * W + (ids.length - 1) * GAP_X;
    const x0 = BACK + PAD + ((width - BACK * 2 - PAD * 2) - span) / 2;
    ids.forEach((id, i) => pos.set(id, { x: x0 + i * (W + GAP_X), y: PAD + r * (H + GAP_Y) }));
  });
  return { pos, back, width, height: PAD * 2 + rows.length * H + (rows.length - 1) * GAP_Y };
}

function nodeSvg(n, p, { start, current }) {
  const cx = p.x + W / 2, cy = p.y + H / 2;
  const stroke = `stroke="currentColor" stroke-width="${start ? 3 : 1.5}" fill="${current ? 'currentColor' : 'none'}" fill-opacity="${current ? 0.15 : 0}"`;
  const kind = n.kind === 'chain' ? `chain · ${n.value.length} skills${n.autopilot ? ' · autopilot' : ''}` : n.kind === 'skill' ? `skill${n.autopilot ? ' · autopilot' : ''}` : n.kind;
  const bare = (x) => x.replace(/^myspec:/, '');
  const main = n.kind === 'skill' ? bare(n.value) : n.kind === 'chain' ? (n.title === n.id ? `${bare(n.value[0])} … ${bare(n.value[n.value.length - 1])}` : n.title) : n.kind === 'end' ? n.value : n.title === n.id ? n.value : n.title;
  const tip = n.kind === 'chain' ? n.value.join(' → ') : String(n.value);
  let shape;
  if (n.kind === 'gate') shape = `<polygon points="${cx},${p.y - 6} ${p.x + W + 8},${cy} ${cx},${p.y + H + 6} ${p.x - 8},${cy}" ${stroke}/>`;
  else if (n.kind === 'check') shape = `<polygon points="${p.x + 12},${p.y} ${p.x + W - 12},${p.y} ${p.x + W},${cy} ${p.x + W - 12},${p.y + H} ${p.x + 12},${p.y + H} ${p.x},${cy}" ${stroke}/>`;
  else if (n.kind === 'end') shape = `<rect x="${p.x}" y="${p.y}" width="${W}" height="${H}" rx="${H / 2}" ${stroke}/>`;
  else if (n.kind === 'chain') shape = `<rect x="${p.x}" y="${p.y}" width="${W}" height="${H}" rx="6" ${stroke}/><rect x="${p.x + 4}" y="${p.y + 4}" width="${W - 8}" height="${H - 8}" rx="4" fill="none" stroke="currentColor"/>`;
  else shape = `<rect x="${p.x}" y="${p.y}" width="${W}" height="${H}" rx="6" ${stroke}${n.kind === 'prompt' ? ' stroke-dasharray="5 4"' : ''}/>`;
  return `<g><title>${esc(`${n.id}: ${tip}`)}</title>${shape}`
    + `<text fill="currentColor" x="${cx}" y="${cy - 6}" text-anchor="middle" font-size="11" opacity="0.7">${esc(n.id)} · ${esc(kind)}</text>`
    + `<text fill="currentColor" x="${cx}" y="${cy + 12}" text-anchor="middle" font-size="${n.kind === 'gate' ? 12 : 13}">${esc(cut(main, n.kind === 'gate' ? 20 : 28))}</text></g>`;
}

export function fragment(model, { current = null } = {}) {
  const { pos, back, width, height } = layout(model);
  const right = width - BACK + 24, left = BACK - 24;
  const parts = [];
  model.edges.forEach((e, i) => {
    const a = pos.get(e.from), b = pos.get(e.to);
    const label = [e.when, e.max ? `max ${e.max}` : null, e.on_max && e.on_max !== 'ask' ? `then ${e.on_max}` : null].filter(Boolean).join(' · ');
    let d, lx, ly;
    if (back.has(i) || b.y <= a.y) {
      // Along a lane outside every node: the right one, or the left one when
      // another node sits to the right of the source in its row.
      const onLeft = [...pos.values()].some((q) => q.y === a.y && q.x > a.x);
      const lane = onLeft ? left : right;
      const sx = onLeft ? a.x : a.x + W, tx = onLeft ? b.x - 2 : b.x + W + 2;
      d = `M${sx},${a.y + H / 2} C${lane},${a.y + H / 2} ${lane},${b.y + H / 2} ${tx},${b.y + H / 2}`;
      lx = onLeft ? lane - 6 : lane - 10; ly = (a.y + b.y + H) / 2;
    } else {
      const x1 = a.x + W / 2, y1 = a.y + H + (model.nodes.get(e.from).kind === 'gate' ? 6 : 0);
      const x2 = b.x + W / 2, y2 = b.y - (model.nodes.get(e.to).kind === 'gate' ? 8 : 2);
      d = `M${x1},${y1} C${x1},${(y1 + y2) / 2} ${x2},${(y1 + y2) / 2} ${x2},${y2}`;
      lx = (x1 + x2) / 2 + 6; ly = (y1 + y2) / 2;
    }
    parts.push(`<path d="${d}" fill="none" stroke="currentColor" stroke-width="1.2" marker-end="url(#pb-arrow)"/>`);
    if (label) parts.push(`<text fill="currentColor" x="${lx}" y="${ly}" font-size="11" font-style="italic">${esc(cut(label, 30))}</text>`);
  });
  for (const n of model.nodes.values()) parts.push(nodeSvg(n, pos.get(n.id), { start: n.id === model.start, current: n.id === current }));
  const legend = 'Solid: skill · double: chain · dashed: prompt · rhombus: gate · pill: end · thick: start' + (current ? ' · filled: current node' : '');
  return [
    `<h2>Playbook: ${esc(model.name)}</h2>`,
    `<p class="subtitle">${esc(model.description)}</p>`,
    `<svg viewBox="0 0 ${Math.ceil(width)} ${Math.ceil(height)}" width="100%" role="img" aria-label="${esc(`Graph of the ${model.name} playbook`)}">`,
    '<defs><marker id="pb-arrow" viewBox="0 0 10 10" refX="9" refY="5" markerWidth="7" markerHeight="7" orient="auto-start-reverse"><path d="M0,0 L10,5 L0,10 z" fill="currentColor"/></marker></defs>',
    ...parts,
    '</svg>',
    `<p class="subtitle">${legend}. Hover a node for its full text.</p>`,
  ].join('\n');
}

function main(argv) {
  const args = [...argv];
  let current = null;
  const at = args.indexOf('--current');
  if (at >= 0) [, current] = args.splice(at, 2);
  if (args.length !== 1 || args[0].startsWith('-') || (at >= 0 && !current)) {
    process.stderr.write('usage: playbook-view.mjs <playbook.md> [--current <node-id>]\n');
    return 2;
  }
  let doc;
  try { doc = parseYaml(split(readFileSync(args[0], 'utf8')).front); } catch (e) {
    process.stderr.write(`playbook-view: ${args[0]}: ${e.message}\n`);
    return 2;
  }
  const { model, findings } = load(doc, args[0]);
  if (model) findings.push(...check(model));
  // Warnings never block the view, whichever step found them (load or check).
  const errors = findings.filter((f) => !f.rule.startsWith('W'));
  if (errors.length) {
    process.stderr.write(`${format(errors)}\n\nplaybook-view: ${errors.length} finding(s); run playbook-check.mjs\n`);
    return 3;
  }
  if (current && !model.nodes.has(current)) {
    process.stderr.write(`playbook-view: --current "${current}" is not a node\n`);
    return 2;
  }
  process.stdout.write(`${fragment(model, { current })}\n`);
  return 0;
}

const isMain = () => { try { return realpathSync(process.argv[1]) === fileURLToPath(import.meta.url); } catch { return false; } };
if (isMain()) process.exit(main(process.argv.slice(2)));
