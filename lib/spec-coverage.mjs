#!/usr/bin/env node
// spec-coverage.mjs
// Compares the IDs in a feature's spec.md with the `## Spec Coverage` table
// of its implementation-plan.md (format in
// skills/feature-plan/references/plan-templates.md), with no model call.
//
// It reports:
//   missing   an ID that spec.md defines and no row names
//   unknown   a row for an ID that spec.md does not define, or only names
//             in a section such as Out of Scope
//   no-task   a row with no task ID and no DEFERRED, or DEFERRED without a
//             reason
//   bad-task  a row that names a task the plan has no heading for
//   bad-row   a row with more cells than the header (an unescaped pipe)
//   no-table  the plan has no `## Spec Coverage` table
//   unread    a code fence or comment that never closes hides the rest
// It checks IDs only. Whether a task really covers a requirement stays a
// judgment for the author and the reviewers. What it could not check, such
// as a criterion without an ID, it lists in a `note:` line.
//
// spec.md defines an ID where a list item, table row or heading starts with
// it (`1. REQ-001: ...`, `- [ ] AC-1: ...`): any prefix in a section named
// Requirements or Acceptance Criteria, and REQ, NFR, FR and AC elsewhere.
// Out of Scope, Non-Goals, Open Questions and a changelog define nothing.
// When no requirement has a prefix, a numbered one is R<n>. `REQ-1` and
// `REQ-001` are the same ID. A row takes its IDs from its Source cell, one
// or several; a range (`REQ-001 to REQ-004`) names only its two ends,
// because the table holds one row per ID.
//
// Usage: node <plugin>/lib/spec-coverage.mjs <feature-dir>
// Exit: 0 no findings, 3 findings, 2 usage error, a file it cannot read, or
// a spec.md that defines no ID.

import { readFileSync } from 'node:fs';
import { join } from 'node:path';
import { frontmatterBlock, tableCells } from './markdown.mjs';

const ID = String.raw`[A-Z][A-Z0-9]*(?:-[A-Z][A-Z0-9]*)*-\d+(?:\.\d+)*[a-z]?|R\d+`;
const IDS = new RegExp(String.raw`(?<![\w-])(?:${ID})(?!\w)`, 'g');
const LEADING_ID = new RegExp(String.raw`^[*_\x60[]*(${ID})(?!\w)[*_\x60\]]*(\s*(?:[:.)|]|[-–—]\s)|\s*$)?`);
// Prefixes that are an ID with no separator after them. Any other word needs
// one, so `UTF-8 encoding` is not an ID.
const KNOWN = /^(?:[A-Z0-9]+-)*(?:REQ|NFR|FR|AC)-/;
const TASK_HEADING = /^#{2,4}\s+(?:Task\s+T?|T)(\d+[a-z]?)(?![0-9A-Za-z])/i;

// REQ-001 and REQ-1 compare equal; the ID is shown as it was written.
const key = (id) => id.replace(/\d+/g, (n) => String(Number(n)));

// { lines: [{ line, no }], open }: the lines outside frontmatter, code fences
// and HTML comments, and what never closes, if anything.
function proseLines(text) {
  const { lines, close } = frontmatterBlock(text);
  const out = [];
  let fence = null;
  let comment = 0;

  lines.forEach((raw, i) => {
    if (i <= close) return;
    let line = raw.replace(/\r$/, '');

    if (comment) {
      const end = line.indexOf('-->');
      if (end < 0) return;
      line = line.slice(end + 3);
      comment = 0;
    } else {
      const f = /^\s*(`{3,}|~{3,})(.*)$/.exec(line);
      if (fence) {
        if (f && f[1][0] === fence.mark[0] && f[1].length >= fence.mark.length && f[2].trim() === '') fence = null;
        return;
      }
      // After a backtick fence no other backtick can follow on the line.
      if (f && !(f[1][0] === '`' && f[2].includes('`'))) { fence = { mark: f[1], no: i + 1 }; return; }
    }

    // A `<!--` inside inline code is text.
    line = line.replace(/(`+)(?!`).*?(?<!`)\1(?!`)|<!--.*?-->/g, (m) => (m[0] === '`' ? m : ''));
    const bare = line.replace(/(`+)(?!`).*?(?<!`)\1(?!`)/g, (m) => ' '.repeat(m.length));
    const start = bare.indexOf('<!--');
    if (start >= 0) { line = line.slice(0, start); comment = i + 1; }

    out.push({ line, no: i + 1 });
  });

  const open = fence ? `code fence on line ${fence.no}` : comment ? `comment on line ${comment}` : null;

  return { lines: out, open };
}

// What a heading says about the lines under it: 'requirements', 'criteria',
// 'off' (defines nothing) or null (as its parent).
function headingKind(title) {
  const t = title.replace(/[*_`#]/g, '').replace(/\([^)]*\)/g, '').replace(/^[\d.\s]+/, '').replace(/[\s:.]+$/, '');
  if (/^(?:out of scope|not in scope|non-?goals?|non-?requirements?|(?:open |resolved )?questions?|change ?log|(?:change |version |revision )?history)\b/i.test(t)) return 'off';
  if (/^acceptance criteri(?:a|on)\b|\bacceptance criteria$/i.test(t)) return 'criteria';
  if (/^requirements\b|\brequirements?$/i.test(t)) return 'requirements';

  return null;
}

// { defined: Map(key -> {id, no}), listed: Set(key), notes: [string], open }
// `listed` holds IDs a row may name, although none has to.
function readSpec(text) {
  const { lines, open } = proseLines(text);
  const found = [];       // { id, no, kind } for each leading ID
  const numbered = [];    // { n, no }: a numbered requirement without an ID
  const withoutId = [];
  const stack = [];       // the open headings: { level, kind, hasId }

  for (const { line, no } of lines) {
    const h = /^(#{1,6})\s+(.*)$/.exec(line);
    const item = h ? null : /^(\s*)(?:[-*+]|(\d+)[.)])\s+(?:\[[ xX~]\]\s+)?(.*)$/.exec(line);
    const cell = !h && !item && /^\s*\|/.test(line) ? tableCells(line)[0] : null;

    if (h) while (stack.length > 0 && stack.at(-1).level >= h[1].length) stack.pop();
    const parent = stack.at(-1);
    let kind = parent?.kind ?? null;
    if (h && kind !== 'off') kind = headingKind(h[2]) ?? kind;

    const m = LEADING_ID.exec(h ? h[2] : item ? item[3] : cell ?? '');
    const id = m && (m[2] !== undefined || KNOWN.test(m[1])) ? m[1] : null;
    if (h) stack.push({ level: h[1].length, kind, hasId: Boolean(id) });

    if (id) {
      found.push({ id, no, kind });
    } else if (item && item[1] === '' && !parent?.hasId) {
      if (kind === 'requirements' && item[2]) numbered.push({ n: Number(item[2]), no });
      else if (kind === 'requirements' || kind === 'criteria') withoutId.push(no);
    }
  }

  const defined = new Map();
  const listed = new Set();
  const twice = [];
  const inSection = (f) => f.kind === 'requirements' || f.kind === 'criteria';
  for (const f of found.filter(inSection)) {
    const first = defined.get(key(f.id));
    if (!first) defined.set(key(f.id), f);
    else if (first.kind === f.kind) twice.push(`${f.id} (line ${f.no})`);
  }

  // Numbers count as R<n> only when no requirement has an ID of its own.
  if (![...defined.values()].some((f) => f.kind === 'requirements')) {
    for (const { n, no } of numbered) {
      const id = `R${n}`;
      if (defined.has(id)) twice.push(`${id} (line ${no})`);
      else defined.set(id, { id, no });
    }
  } else {
    for (const { n, no } of numbered) { withoutId.push(no); listed.add(`R${n}`); }
  }

  for (const f of found) {
    if (inSection(f) || f.kind === 'off') continue;
    if (KNOWN.test(f.id) && !defined.has(key(f.id))) defined.set(key(f.id), f);
    else listed.add(key(f.id));
  }

  const notes = [];
  if (withoutId.length > 0) notes.push(`no ID, spec.md line ${withoutId.sort((x, y) => x - y).join(', ')}`);
  if (twice.length > 0) notes.push(`ID used twice in spec.md, only the first compared: ${twice.join(', ')}`);

  return { defined, listed, notes, open };
}

// { tasks: Set, rows: [{ no, source, tasks, extra }] | null, open }
function readPlan(text) {
  const { lines, open } = proseLines(text);
  const isDelimiter = (l) => l !== undefined && /^\s*\|/.test(l.line) && tableCells(l.line).every((c) => /^:?-+:?$/.test(c));
  const tasks = new Set();
  let rows = null;
  let inSection = false;
  let header = null;

  lines.forEach(({ line, no }, i) => {
    const task = TASK_HEADING.exec(line);
    if (task) tasks.add(taskKey(task[1]));

    const h = /^#{1,2}\s+(.*)$/.exec(line);
    if (h) {
      inSection = /^spec coverage\b/i.test(h[1]);
      header = null;
      return;
    }
    if (!inSection || !/^\s*\|/.test(line) || isDelimiter(lines[i])) return;

    // Each table in the section has its own header; rows after a blank line
    // without one continue the table above.
    const cells = tableCells(line);
    if (isDelimiter(lines[i + 1])) {
      const col = cells.findIndex((c) => /^\W*tasks?\W*$/i.test(c));
      header = { size: cells.length, tasks: col < 0 ? 2 : col };
      rows ??= [];
    } else if (header) {
      rows.push({ no, source: cells[0], tasks: cells[header.tasks] ?? '', extra: cells.length > header.size });
    }
  });

  return { tasks, rows, open };
}

const taskKey = (n) => n.toLowerCase().replace(/^0+(?=\d)/, '');

// The task IDs a Tasks cell names: `T2, T4`, `Task 3`, `Tasks 1 and 2`,
// `T2-T5`, `1, 2`. A number without a T or Task counts only as part of such
// a list, so `T3 (2 retries)` names Task 3 alone.
const SEP = String.raw`\s*(?:,\s*and\b|[,;&+/]|and\b|to\b|\.{2,3}|[-–—])\s*`;
const TASK_LIST = new RegExp(
  String.raw`\bT(?:asks?\s*T?)?\d+[a-z]?\b(?:${SEP}(?:T(?:asks?\s*T?)?\d+[a-z]?\b|\d+[a-z]?\b(?=\s*(?:$|[,;&+/()–—.-]|and\b|to\b))))*`,
  'gi',
);
function cellTasks(cell) {
  const plain = cell.replace(/[*_`]/g, '').trim();
  const text = /^\d+[a-z]?(?:\s*(?:,|;|&|\+|\/|and|to|\.{2,3}|-|–|—|\s)\s*\d+[a-z]?)*$/i.test(plain)
    ? `T${plain.replace(/(\d[a-z]?)\s+(?=\d)/gi, '$1, ')}`
    : plain;
  const found = new Set();

  for (const [list] of text.matchAll(TASK_LIST)) {
    let previous = null;
    let from = 0;
    for (const m of list.matchAll(/(?:T(?:asks?\s*T?)?)?(\d+[a-z]?)/gi)) {
      const n = taskKey(m[1]);
      const ranged = previous !== null && /^\s*(?:to|\.{2,3}|[-–—])\s*$/i.test(list.slice(from, m.index));
      if (ranged && Number(n) - Number(previous) < 100) {
        for (let k = Number(previous) + 1; k < Number(n); k++) found.add(String(k));
      }
      found.add(n);
      previous = n;
      from = m.index + m[0].length;
    }
  }

  return [...found];
}

// The Source cell without its tech-spec citations, whose IDs are not spec.md
// IDs: `spec.md REQ-001; tech-spec.md step 3` keeps REQ-001.
const specPart = (source) => source
  .replace(/\([^)]*tech-spec[^)]*\)/gi, '')
  .replace(/tech-spec.*?(?=;|<br|(?<!tech-)\bspec\.md|$)/gi, '');

function check(spec, plan) {
  const findings = [];
  const add = (rule, text) => findings.push(`${rule.padEnd(8)}  ${text}`);

  for (const [file, open] of [['spec.md', spec.open], ['implementation-plan.md', plan.open]]) {
    if (open) add('unread', `${file}: the ${open} never closes, so nothing after it was read. Close it`);
  }

  if (!plan.rows) {
    add('no-table', 'implementation-plan.md has no `## Spec Coverage` table. Write it as feature-plan Step 4.5 says');
    return findings;
  }

  const covered = new Set();
  for (const row of plan.rows) {
    const at = `plan line ${row.no} (${row.source || 'empty Source'})`;

    for (const [id] of specPart(row.source).matchAll(IDS)) {
      covered.add(key(id));
      if (!spec.defined.has(key(id)) && !spec.listed.has(key(id))) {
        add('unknown', `${at}: spec.md defines no ${id}. Correct the ID or remove the row`);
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
if (spec.defined.size === 0 && !spec.open) fail('spec.md defines no requirement or acceptance criterion ID, so there is nothing to compare');

const findings = check(spec, plan);
for (const f of findings) console.log(f);
for (const n of spec.notes) console.log(`note: not checked: ${n}`);
console.log(`spec-coverage: ${spec.defined.size} ID(s) in spec.md, ${plan.rows?.length ?? 0} row(s), ${findings.length} finding(s)`);
process.exit(findings.length > 0 ? 3 : 0);
