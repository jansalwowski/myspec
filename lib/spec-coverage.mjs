#!/usr/bin/env node
// spec-coverage.mjs
// Compares the IDs in a feature's spec.md with the `## Spec Coverage` table
// of its implementation-plan.md (format in
// skills/feature-plan/references/plan-templates.md), with no model call.
//
// It reports:
//   missing   an ID that spec.md defines and no row names
//   unknown   a row for an ID that spec.md does not contain
//   no-task   a row with no task ID and no DEFERRED, or DEFERRED without a
//             reason
//   bad-task  a row that names a task the plan has no heading for
//   bad-row   a row with more cells than the header (an unescaped pipe)
//   no-table  the plan has no `## Spec Coverage` table
// It checks IDs only. Whether a task really covers a requirement stays a
// judgment for the author and the reviewers.
//
// spec.md defines an ID where a list item, table row or heading starts with
// it (`1. REQ-001: ...`, `- [ ] AC-1: ...`), in a section named after
// requirements or acceptance criteria. A numbered requirement without an ID
// is R<n>. `REQ-1` and `REQ-001` are the same ID. A row takes its IDs from
// its Source cell, one or several; a range (`REQ-001 to REQ-004`) names only
// its two ends, because the table holds one row per ID.
//
// Usage: node <plugin>/lib/spec-coverage.mjs <feature-dir>
// Exit: 0 no findings, 3 findings, 2 usage error, a file it cannot read, or
// a spec.md that defines no ID.

import { readFileSync } from 'node:fs';
import { join } from 'node:path';
import { frontmatterBlock, tableCells } from './markdown.mjs';

const ID = String.raw`[A-Z][A-Z0-9]*(?:-[A-Z][A-Z0-9]*)*-\d+(?:\.\d+)*[a-z]?|R\d+`;
const IDS = new RegExp(String.raw`(?<![\w-])(?:${ID})(?!\w)`, 'g');
const LEADING_ID = new RegExp(String.raw`^[*_\x60[]*(${ID})(?!\w)`);
const TASK_HEADING = /^#{2,4}\s+(?:Task\s+T?|T)(\d+[a-z]?)(?![0-9A-Za-z])/i;

// REQ-001 and REQ-1 compare equal; the ID is shown as it was written.
const key = (id) => id.replace(/\d+/g, (n) => String(Number(n)));

// The lines outside frontmatter, code fences and HTML comments, each with
// its line number.
function proseLines(text) {
  const { lines, close } = frontmatterBlock(text);
  const out = [];
  let fence = null;
  let comment = false;

  lines.forEach((raw, i) => {
    if (i <= close) return;
    let line = raw.replace(/\r$/, '');

    if (!comment) {
      const f = /^\s*(`{3,}|~{3,})(.*)$/.exec(line);
      if (fence) {
        if (f && f[1][0] === fence[0] && f[1].length >= fence.length && f[2].trim() === '') fence = null;
        return;
      }
      if (f) { fence = f[1]; return; }
    }

    if (comment) {
      const end = line.indexOf('-->');
      if (end < 0) return;
      line = line.slice(end + 3);
      comment = false;
    }
    line = line.replace(/<!--.*?-->/g, '');
    const start = line.indexOf('<!--');
    if (start >= 0) { line = line.slice(0, start); comment = true; }

    out.push({ line, no: i + 1 });
  });

  return out;
}

// { defined: Map(key -> {id, no}), mentioned: Set(key), withoutId: [no] }
function readSpec(text) {
  const defined = new Map();
  const mentioned = new Set();
  const withoutId = [];
  const define = (id, no) => { if (!defined.has(key(id))) defined.set(key(id), { id, no }); };
  let section = null;
  let level = 0;

  for (const { line, no } of proseLines(text)) {
    for (const m of line.matchAll(IDS)) mentioned.add(key(m[0]));

    const h = /^(#{1,6})\s+(.*)$/.exec(line);
    if (h) {
      const kind = /acceptance criteri/i.test(h[2]) ? 'criteria' : /requirement/i.test(h[2]) ? 'requirements' : null;
      if (h[1].length > 1 && kind) {
        section = kind;
        level = h[1].length;
      } else if (h[1].length <= level) {
        section = null;
      }
      const id = section && LEADING_ID.exec(h[2]);
      if (id) define(id[1], no);
      continue;
    }
    if (!section) continue;

    const item = /^(\s*)(?:([-*+])|(\d+)[.)])\s+(?:\[[ xX~]\]\s+)?(.*)$/.exec(line);
    const cell = !item && /^\s*\|/.test(line) ? tableCells(line)[0] : null;
    const id = LEADING_ID.exec(item ? item[4] : cell ?? '');
    if (id) {
      define(id[1], no);
    } else if (item && item[1] === '') {
      if (section === 'requirements' && item[3]) define(`R${Number(item[3])}`, no);
      else withoutId.push(no);
    }
  }

  return { defined, mentioned, withoutId };
}

// { tasks: Set, rows: [{ no, source, tasks, extra }] | null }
function readPlan(text) {
  const tasks = new Set();
  let rows = null;
  let inSection = false;
  let header = null;

  for (const { line, no } of proseLines(text)) {
    const task = TASK_HEADING.exec(line);
    if (task) tasks.add(taskKey(task[1]));

    const h = /^(#{1,2})\s+(.*)$/.exec(line);
    if (h) {
      inSection = /^spec coverage\b/i.test(h[2]);
      header = null;
      continue;
    }
    if (!inSection || !/^\s*\|/.test(line)) continue;

    const cells = tableCells(line);
    if (!header) {
      const col = cells.findIndex((c) => /^\W*tasks?\W*$/i.test(c));
      header = { size: cells.length, tasks: col < 0 ? 2 : col };
      rows ??= [];
    } else if (!cells.every((c) => /^:?-+:?$/.test(c))) {
      rows.push({ no, source: cells[0], tasks: cells[header.tasks] ?? '', extra: cells.length > header.size });
    }
  }

  return { tasks, rows };
}

const taskKey = (n) => n.toLowerCase().replace(/^0+(?=\d)/, '');

// The task IDs a Tasks cell names: `T2, T4`, `Task 3`, `Tasks 3, 4`, `T2-T5`.
function cellTasks(cell) {
  const text = /^\W*(?:tasks?\b)?[\d\s,]+$/i.test(cell)
    ? cell.replace(/\d+/g, 'T$&')
    : cell;
  const found = new Set();
  const range = /\bT(?:ask\s+T?)?(\d+)\s*(?:-|–|—|to|\.{2,3})\s*T(?:ask\s+T?)?(\d+)\b/gi;

  for (const [, from, to] of text.matchAll(range)) {
    if (Number(to) - Number(from) < 100) {
      for (let n = Number(from); n <= Number(to); n++) found.add(String(n));
    }
  }
  for (const [, n] of text.matchAll(/\bT(?:ask\s+T?)?(\d+[a-z]?)\b/gi)) found.add(taskKey(n));

  return [...found];
}

function check(spec, plan) {
  const findings = [];
  const add = (rule, text) => findings.push(`${rule.padEnd(8)}  ${text}`);

  if (!plan.rows) {
    add('no-table', 'implementation-plan.md has no `## Spec Coverage` table. Write it as feature-plan Step 4.5 says');
    return findings;
  }

  const covered = new Set();
  for (const row of plan.rows) {
    const at = `plan line ${row.no} (${row.source || 'empty Source'})`;
    // A tech-spec row cites a step, so its IDs are not spec.md IDs.
    const ids = /tech-spec/i.test(row.source) ? [] : [...row.source.matchAll(IDS)].map((m) => m[0]);

    for (const id of ids) {
      covered.add(key(id));
      if (!spec.defined.has(key(id)) && !spec.mentioned.has(key(id))) {
        add('unknown', `${at}: spec.md has no ${id}. Correct the ID or remove the row`);
      }
    }

    if (row.extra) {
      add('bad-row', `${at}: more cells than the header. Write a pipe inside a cell as \\|`);
      continue;
    }

    const deferred = /^\W*DEFERRED\b(.*)$/i.exec(row.tasks);
    if (deferred) {
      if (!/[\p{L}\p{N}]/u.test(deferred[1])) add('no-task', `${at}: DEFERRED without a reason. Add the reason, or a task`);
      continue;
    }

    const named = cellTasks(row.tasks);
    if (named.length === 0) add('no-task', `${at}: names no task. Add the task that realizes it, or DEFERRED with a reason`);
    for (const n of named) {
      if (!plan.tasks.has(n)) add('bad-task', `${at}: the plan has no Task ${n}. Name an existing task, or add this one`);
    }
  }

  for (const [k, { id, no }] of spec.defined) {
    if (!covered.has(k)) add('missing', `${id} (spec.md line ${no}) has no row. Map it to a task and a test, or mark it DEFERRED with a reason`);
  }

  return findings;
}

function fail(msg) {
  process.stderr.write(`spec-coverage: ${msg}\n`);
  process.exit(2);
}

function read(path) {
  try {
    return readFileSync(path, 'utf8');
  } catch (e) {
    return fail(`cannot read ${path} (${e.code})`);
  }
}

const args = process.argv.slice(2);
if (args.length !== 1 || args[0].startsWith('-')) fail('usage: spec-coverage.mjs <feature-dir>');

const spec = readSpec(read(join(args[0], 'spec.md')));
const plan = readPlan(read(join(args[0], 'implementation-plan.md')));
if (spec.defined.size === 0) fail('spec.md defines no requirement or acceptance criterion ID, so there is nothing to compare');

const findings = check(spec, plan);
for (const f of findings) console.log(f);
if (spec.withoutId.length > 0) {
  console.log(`note: not checked, no ID: spec.md line ${spec.withoutId.join(', ')}`);
}
console.log(`spec-coverage: ${spec.defined.size} ID(s) in spec.md, ${plan.rows?.length ?? 0} row(s), ${findings.length} finding(s)`);
process.exit(findings.length > 0 ? 3 : 0);
