#!/usr/bin/env node
// Deterministic static lint for skills/*/SKILL.md. Maintainer tooling: runs in
// CI and in .githooks/pre-commit, never shipped with the plugin.
//
// Each rule encodes a repo convention (skill-optimization.md, skill-verify,
// AGENTS.md); where a past commit fixed that class of defect by hand, it is
// cited, and a citation means the rule reports it on that commit's parent. A rule that cannot be checked without
// false positives is left out rather than softened: this runs on every commit,
// and a hook that cries wolf teaches `--no-verify`.
//
// Usage:
//   node scripts/lint-skills.mjs                      lint <root>/skills/*/SKILL.md, plus
//                                                     PLUGIN-ROOT-REF on every other skills/**/*.md,
//                                                     GIT-STATE-SOURCE, SPEC-TEMPLATE-SOURCE and
//                                                     SKILL-XREF on all of them, and SKILL-XREF on
//                                                     blueprints/ and framework-files/
//   node scripts/lint-skills.mjs --files a.md b.md    lint only these files
//   options: --root <dir>  repo root (default: this script's repo)
//            --json        machine-readable output on stdout
// Output: `path:line: RULE-ID message`, one finding per line, paths relative to cwd.
// Exit:   0 clean or warnings only, 1 any error finding, 2 usage or internal error.

import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

// ── rule data ────────────────────────────────────────────────────────────────

// Frontmatter keys, from the tier table in framework-files/rules/skill-optimization.md
// (spec, Claude Code + Copilot, Claude Code only, convention). Anything else is a
// typo or an invented mechanism. `load_when` is named explicitly because the
// framework rules shipped it once (ced9dba, in framework-files/rules/, which this
// linter does not read): it gated nothing and loaded 3.2k tokens every session.
const ALLOWED_KEYS = new Set([
  'name', 'description', 'license', 'compatibility', 'metadata', 'allowed-tools',
  'disable-model-invocation', 'user-invocable',
  'model', 'effort', 'context', 'agent', 'hooks', 'paths', 'shell', 'argument-hint',
  'arguments', 'when_to_use', 'disallowed-tools', 'background',
  'tags', 'triggers', 'dependencies',
]);
const KNOWN_BAD_KEYS = {
  load_when: 'not a harness mechanism; it gates nothing. Use `paths:`',
};

// Confusable siblings each description's "Do NOT" clause must keep naming.
// d60997b restored these after a description diet cut them: the sibling name is
// what steers the model away from the wrong skill. Update this map when a
// description deliberately changes its exclusions. `code-review` is Claude Code's
// built-in (myspec's own was removed in 3.0, #150); it stays a sibling because
// it is still the skill these descriptions must steer away from. Manual-only
// skills (disable-model-invocation) have no entry: DESC-DO-NOT skips them.
const SIBLINGS = {
  'backbone-sync': ['feature-spec-sync', 'setup'],
  brainstorm: ['feature-plan'],
  'cross-spec-validation': ['feature-spec-review'],
  doctor: ['code-review', 'feature-verify', 'skill-verify'],
  'feature-implement': ['feature-plan'],
  'feature-implement-review': ['code-review', 'feature-verify'],
  'feature-mockup': ['feature-mockup-review'],
  'feature-mockup-review': ['feature-mockup'],
  'feature-requirements': ['feature-spec', 'brainstorm'],
  'feature-spec': ['feature-tech-spec'],
  'feature-spec-review': ['feature-tech-spec-review'],
  'feature-spec-sync': ['backbone-sync', 'feature-status-audit'],
  'feature-status-audit': ['feature-verify'],
  'feature-tech-spec': ['feature-tech-spec-review', 'feature-update'],
  'feature-tech-spec-review': ['code-review', 'feature-spec-review'],
  'feature-update': ['feature-spec'],
  'feature-verify': ['feature-status-audit'],
  'idea-intake': ['idea-process'],
  'idea-process': ['idea-intake'],
  memorify: ['memorize', 'session-complete'],
  memorize: ['memorify'],
  'memory-create': ['memorify', 'memorize'],
  'memory-optimize': ['memory-sanitize'],
  'root-cause-debugging': ['code-review'],
  'session-complete': ['session-clean'],
  setup: ['init'],
};

// Top-level directories of this repo that exist in no consumer project. A
// `dependencies: paths:` entry resolving into one of them false-fails
// skill-self-test as Critical in every repo the plugin is installed in
// (AGENTS.md, "Never declare plugin-internal paths"; v1.20.0 mockup audits).
const PLUGIN_INTERNAL_DIRS = [
  'skills', 'blueprints', 'framework-files', 'scaffolding', 'templates',
  'lib', 'hooks', 'examples', '.claude-plugin',
];

// Caps. The spec allows 1,024 description chars; this repo caps each shipped
// skill at 250 (DESC-CAP) so no single skill crowds a consumer's own skills
// out of the listing (maintainer/research/myspec-2.0-breaking-changes.md, the 2.0 description
// diet set 350; by 2.11 code-review and memorize had grown back over it, issue
// #264). 3.12 lowered it to 250 and added DESC-TOTAL: Claude Code sizes the
// whole listing at 1% of the context window and drops the descriptions of the
// least-used skills first, and the 44 descriptions (11,932 chars) were
// already past that, so research, root-cause-debugging and three more showed
// with no description. DESC-TOTAL sums description + when_to_use over the
// model-invocable shipped skills; a manual-only skill's description is not in
// the listing, so it does not count. Repo-local
// maintainer skills under .claude/skills/ never enter a consumer's listing, so
// DESC-CAP skips them. LISTING_MAX (DESC-LENGTH) is Claude Code's own
// truncation point and applies everywhere
// (skills/skill-verify/references/detection-patterns.md).
const DESCRIPTION_MAX = 250;
const LISTING_TOTAL_MAX = 8000; // DESC-TOTAL, all model-invocable shipped skills together
const LISTING_MAX = 1536; // description + when_to_use, Claude Code listing truncation
const BODY_TOKEN_BUDGET = 5000; // truncated past this on re-injection after /compact
const BODY_LINE_BUDGET = 500;
const NAME_RE = /^[a-z0-9]$|^[a-z0-9](?:[a-z0-9]|-(?!-)){0,62}[a-z0-9]$/;
const WORKFLOW_RE = /\b(analyzes?|generates?|creates?|validates?|checks?)\b.*\b(then|next|after|finally)\b/i;

// Narrow per-skill exemptions: { skill: { RULE: 'reason' } }. Keep each one
// tied to an owner and remove it when the finding is fixed.
const EXEMPT = {
  // code-review is removed by #258; drop this entry with the skill. Only the
  // repo cap: the 1536 listing truncation (DESC-LENGTH) still applies.
  'code-review': { 'DESC-CAP': 'removed by #258' },
};

// ── helpers ──────────────────────────────────────────────────────────────────

const HERE = path.dirname(fileURLToPath(import.meta.url));

function usage(msg) {
  process.stderr.write(`lint-skills: ${msg}\n` +
    'usage: node scripts/lint-skills.mjs [--root <dir>] [--json] [--files <path>...]\n');
  process.exit(2);
}

function parseArgs(argv) {
  const opts = { root: path.resolve(HERE, '..'), json: false, files: null, listing: [] };
  for (let i = 0; i < argv.length; i++) {
    const a = argv[i];
    if (a === '--json') opts.json = true;
    else if (a === '--root') {
      if (i + 1 >= argv.length) usage('--root needs a directory');
      opts.root = path.resolve(argv[++i]);
    } else if (a === '--files') {
      opts.files = argv.slice(i + 1);
      break;
    } else if (a === '-h' || a === '--help') {
      process.stdout.write('usage: node scripts/lint-skills.mjs [--root <dir>] [--json] [--files <path>...]\n');
      process.exit(0);
    } else usage(`unknown argument: ${a}`);
  }
  return opts;
}

function unquote(v) {
  v = v.trim();
  if (v.length >= 2 && v[0] === '"' && v.endsWith('"')) {
    return v.slice(1, -1).replace(/\\(["\\])/g, '$1').replace(/\\n/g, '\n');
  }
  if (v.length >= 2 && v[0] === "'" && v.endsWith("'")) return v.slice(1, -1).replace(/''/g, "'");
  return v;
}

function parseInlineList(v) {
  const inner = v.trim().slice(1, -1).trim();
  return inner ? inner.split(',').map((s) => unquote(s)) : [];
}

// Minimal YAML reader for SKILL.md frontmatter: top-level scalars (plain,
// quoted, multi-line quoted, block `|`/`>`), inline and block lists, and one
// level of nested maps (the `dependencies:` shape). Returns key → {value, line}.
function parseFrontmatter(lines, startLine) {
  const out = {};
  const errors = [];
  let i = 0;
  const indentOf = (s) => s.length - s.trimStart().length;
  while (i < lines.length) {
    const raw = lines[i];
    const lineNo = startLine + i;
    if (!raw.trim() || raw.trimStart().startsWith('#')) { i++; continue; }
    if (indentOf(raw) > 0) { errors.push({ line: lineNo, msg: `unexpected indented line: ${raw.trim()}` }); i++; continue; }
    const m = raw.match(/^([^:\s][^:]*?):(?:\s+(.*))?$/);
    if (!m) { errors.push({ line: lineNo, msg: `not a \`key: value\` line: ${raw.trim()}` }); i++; continue; }
    const key = m[1].trim();
    let rest = (m[2] ?? '').trim();
    i++;
    let value;
    if (rest === '' ) {
      // Block: a list, a nested map, or empty.
      const block = [];
      while (i < lines.length && (lines[i].trim() === '' || indentOf(lines[i]) > 0 || /^-\s/.test(lines[i]))) {
        block.push({ text: lines[i], line: startLine + i });
        i++;
      }
      value = parseBlock(block);
    } else if (/^[|>][-+]?$/.test(rest)) {
      const parts = [];
      while (i < lines.length && (lines[i].trim() === '' || indentOf(lines[i]) > 0)) { parts.push(lines[i].trim()); i++; }
      value = rest[0] === '|' ? parts.join('\n').trim() : parts.filter(Boolean).join(' ');
    } else if ((rest[0] === '"' || rest[0] === "'") && !(rest.length > 1 && rest.endsWith(rest[0]) && !rest.endsWith('\\' + rest[0]))) {
      // Quoted scalar continuing on the next lines.
      const q = rest[0];
      let acc = rest;
      while (i < lines.length) {
        acc += ' ' + lines[i].trim();
        i++;
        if (acc.endsWith(q) && !acc.endsWith('\\' + q)) break;
      }
      value = unquote(acc);
    } else if (rest.startsWith('[') && rest.endsWith(']')) {
      value = parseInlineList(rest);
    } else {
      // Plain scalar, possibly folded over indented continuation lines.
      while (i < lines.length && lines[i].trim() !== '' && indentOf(lines[i]) > 0) { rest += ' ' + lines[i].trim(); i++; }
      value = unquote(rest);
    }
    if (key in out) errors.push({ line: lineNo, msg: `duplicate key \`${key}\`` });
    out[key] = { value, line: lineNo };
  }
  return { fields: out, errors };
}

function parseBlock(block) {
  const items = block.filter((b) => b.text.trim() !== '');
  if (items.length === 0) return null;
  if (/^\s*-\s/.test(items[0].text) || items[0].text.trim() === '-') {
    return items.filter((b) => /^\s*-/.test(b.text)).map((b) => unquote(b.text.trim().replace(/^-\s*/, '').replace(/\s+#.*$/, '')));
  }
  // Nested map, one level deep: sub-keys at the first item's indent.
  const baseIndent = items[0].text.length - items[0].text.trimStart().length;
  const map = {};
  let cur = null;
  for (const b of items) {
    const ind = b.text.length - b.text.trimStart().length;
    const t = b.text.trim();
    if (ind === baseIndent && /^[^-\s][^:]*:/.test(t)) {
      const [, k, v] = t.match(/^([^:]+):\s*(.*)$/);
      cur = k.trim();
      const vv = v.replace(/\s+#.*$/, '').trim();
      map[cur] = vv === '' ? [] : vv.startsWith('[') ? parseInlineList(vv) : unquote(vv);
    } else if (cur && /^-/.test(t) && Array.isArray(map[cur])) {
      map[cur].push({ value: unquote(t.replace(/^-\s*/, '').replace(/\s+#.*$/, '')), line: b.line });
    }
  }
  return map;
}

// GitHub heading anchors (github-slugger over the heading text): lowercase,
// drop punctuation except `-` and `_`, spaces to hyphens, duplicates suffixed
// -1, -2, … Built from the raw heading, so inline code keeps its text. Whether
// `_x_` keeps its underscores depends on how the renderer reads it, so both
// spellings count: a missed dead anchor is cheaper than a false alarm.
function slugify(s) {
  return s.toLowerCase().replace(/[^\p{L}\p{M}\p{N}\p{Pc}\s-]/gu, '').replace(/ /g, '-');
}
function headingSlugs(lines) {
  const variants = [
    (h) => h.replace(/[`*~]/g, ''),
    (h) => h.replace(/[`*~_]/g, ''),
  ];
  const slugs = new Set();
  for (const v of variants) {
    const seen = new Map();
    for (const { text } of lines) {
      const m = text.match(/^ {0,3}#{1,6}\s+(.*?)(?:\s+#+)?\s*$/);
      if (!m) continue;
      let slug = slugify(v(m[1].replace(/!?\[([^\]]*)\]\([^)]*\)/g, '$1')));
      const n = seen.get(slug) ?? 0;
      seen.set(slug, n + 1);
      if (n > 0) slug = `${slug}-${n}`;
      slugs.add(slug);
    }
  }
  return slugs;
}
function hasAnchor(slugs, anchor) {
  let a = anchor;
  try { a = decodeURIComponent(anchor); } catch { /* keep raw */ }
  return slugs.has(a) || slugs.has(a.toLowerCase());
}

// Body lines split at code fences: each line outside a fence is its own
// segment, and each fenced block is one segment holding its inner lines. A
// fence closes only on its own character at the same or greater length, so a
// ```yaml block inside a ````markdown block stays inside it.
function fenceSegments(bodyLines) {
  const segs = [];
  let block = null;
  for (const l of bodyLines) {
    const f = l.text.match(/^\s*(`{3,}|~{3,})/);
    if (block) {
      if (f && f[1][0] === block.fence[0] && f[1].length >= block.fence.length) block = null;
      else block.lines.push(l);
      continue;
    }
    if (f) { block = { fenced: true, fence: f[1], line: l.line, lines: [] }; segs.push(block); continue; }
    segs.push({ fenced: false, line: l.line, lines: [l] });
  }
  return segs;
}

// Body lines outside fenced code blocks, raw.
function unfencedLines(bodyLines) {
  return fenceSegments(bodyLines).filter((s) => !s.fenced).flatMap((s) => s.lines);
}

// The same, with inline code spans blanked: prose a reader acts on.
function proseLines(bodyLines) {
  return unfencedLines(bodyLines).map((l) => ({ text: l.text.replace(/(`+)[^`]*?\1/g, (s) => ' '.repeat(s.length)), line: l.line }));
}

// Step numbers a body defines: step headings, numbered headings, top-level
// numbered items, bold "**Step N**" lead-ins.
function definedSteps(bodyLines) {
  const defined = new Set();
  for (const { text: t } of unfencedLines(bodyLines)) {
    const h = t.match(/^#{1,6}\s+(.*)$/);
    if (h) {
      for (const s of h[1].matchAll(/\bStep\s+(\d+(?:\.\d+)?[a-z]?)\b/gi)) defined.add(s[1].toLowerCase());
      const num = h[1].match(/^(?:\*\*)?(\d+(?:\.\d+)?[a-z]?)[.:)]?\s/);
      if (num) defined.add(num[1].toLowerCase());
    }
    const item = t.match(/^(\d+)\.\s/);
    if (item) defined.add(item[1]);
    const bold = t.match(/^\s*(?:[-*]\s+)?\*\*Step\s+(\d+(?:\.\d+)?[a-z]?)\b/i);
    if (bold) defined.add(bold[1].toLowerCase());
  }
  return defined;
}

// SKILL-XREF — `/myspec:<name>` must name a skill under skills/, and
// `/myspec:<name> step N` a step that skill defines. STEP-REF sees only its own
// file, so a renamed skill (#513: blueprints/workflow.md routed to
// `/myspec:spec-review`) or a renumbered step (#519: skill-self-test.md cited
// skill-verify "step 4.5") rotted unseen. Code fences are checked too: a
// blueprint's Output Format template is fenced and lands in projects verbatim.
const XREF_RE = /\/myspec:([a-z0-9][a-z0-9-]*)(?:`?\)?\s+step\s+(\d+(?:\.\d+)?[a-z]?)(?!\w|\.\d))?/gi;

function lintXrefs(absPath, root, cache) {
  const findings = [];
  const steps = (name) => {
    if (!cache.has(name)) {
      const f = path.join(root, 'skills', name, 'SKILL.md');
      cache.set(name, fs.existsSync(f)
        ? definedSteps(fs.readFileSync(f, 'utf8').split(/\r?\n/).map((text, k) => ({ text, line: k + 1 })))
        : null);
    }
    return cache.get(name);
  };
  fs.readFileSync(absPath, 'utf8').split(/\r?\n/).forEach((t, i) => {
    for (const m of t.matchAll(XREF_RE)) {
      const defined = steps(m[1]);
      const add = (message) => findings.push({ line: i + 1, rule: 'SKILL-XREF', message, severity: 'error' });
      if (!defined) add(`\`/myspec:${m[1]}\` names no skill under skills/`);
      else if (m[2] && !defined.has(m[2].toLowerCase())) add(`"${m[0]}" points at a step skills/${m[1]}/SKILL.md does not define`);
    }
  });
  return findings;
}

// GIT-STATE-SOURCE / SPEC-TEMPLATE-SOURCE — a skill that restates a shared
// definition in its own words drifts when the definition changes. After
// lib/git-state.sh (#533) feature-spec still ran the git-helpers commands one
// by one (#534); after _shared/spec-template.md (#530) feature-update,
// feature-discover and feature-decompose still described the older spec and
// dependencies shape (#531). A skill points to the single source instead.
const GIT_HELPERS = 'skills/_shared/git-helpers.md';
const SPEC_TEMPLATE = 'skills/_shared/spec-template.md';
// The default-branch cascade only git-helpers.md (and git-state.sh) spells out.
const GIT_CASCADE_RE = /refs\/remotes\/origin\/HEAD|\bmain vs\.? master\b/i;
// Section names the template replaced; they match no current heading.
const RETIRED_SPEC_SHAPES = ['User Stories / Requirements', 'Upstream Dependencies', 'Downstream Dependents'];

// The spec.md section names (the template's table rows) and the dependencies.md
// headings (its fenced `## ` lines), read from the template so they follow it.
function specTemplateNames(root) {
  const f = path.join(root, SPEC_TEMPLATE);
  if (!fs.existsSync(f)) return null;
  const spec = [];
  const deps = [];
  let part = '';
  const lines = fs.readFileSync(f, 'utf8').split(/\r?\n/).map((text, k) => ({ text, line: k + 1 }));
  for (const seg of fenceSegments(lines)) {
    for (const { text: t } of seg.lines) {
      const h = t.match(/^## (.+?)\s*$/);
      if (seg.fenced) { if (h && part === 'dependencies.md') deps.push(h[1]); continue; }
      if (h) { part = h[1]; continue; }
      const row = t.match(/^\|\s*([A-Z][A-Za-z ]+?)\s*\|/);
      if (part === 'spec.md' && row && row[1] !== 'Section') spec.push(row[1]);
    }
  }
  return { spec, deps };
}

function lintSharedSources(absPath, root, cache) {
  const rel = path.relative(root, absPath).split(path.sep).join('/');
  if (!rel.startsWith('skills/')) return [];
  const findings = [];
  const add = (line, rule, message) => findings.push({ line, rule, message, severity: 'error' });
  const lines = fs.readFileSync(absPath, 'utf8').split(/\r?\n/);
  const text = lines.join('\n');
  // Only a SKILL.md body gets ${CLAUDE_PLUGIN_ROOT} substituted; any other
  // file must name <plugin lib> or PLUGIN-ROOT-REF rejects the advice.
  const gitState = path.basename(absPath) === 'SKILL.md'
    ? '`"${CLAUDE_PLUGIN_ROOT}/lib/git-state.sh"`'
    : '`"<plugin lib>/git-state.sh"` (the routing SKILL.md states the resolved path)';

  if (rel !== GIT_HELPERS) {
    lines.forEach((t, i) => {
      if (GIT_CASCADE_RE.test(t)) add(i + 1, 'GIT-STATE-SOURCE', `restates the default-branch cascade; read git state with one ${gitState} call (${GIT_HELPERS}, #534)`);
    });
    if (path.basename(absPath) === 'SKILL.md' && !/lib\/git-state\.sh/.test(text)) {
      const i = lines.findIndex((t) => t.includes('_shared/git-helpers.md'));
      if (i >= 0) add(i + 1, 'GIT-STATE-SOURCE', `cites _shared/git-helpers.md but never gives \`"\${CLAUDE_PLUGIN_ROOT}/lib/git-state.sh"\`, so the reader falls back to the separate git commands (#534)`);
    }
  }

  if (rel === SPEC_TEMPLATE) return findings;
  if (!cache.has('spec')) cache.set('spec', specTemplateNames(root));
  const names = cache.get('spec');
  const esc = (n) => n.replace(/[.*+?^${}()|[\]\\/]/g, '\\$&');
  // A chunk is one line outside code fences, or one whole fenced block. Three
  // spec.md sections or two dependencies.md headings in one chunk is a list of
  // the template's sections written out again. Outside fences a section name
  // counts as a word; inside a fence only as a whole heading, so "Goals of the
  // refactor" or "## Requirements traced" in another template is not one. A
  // markdown section (heading to next heading) that cites the template is
  // exempt, and only that section: a citation in Step 1 does not excuse a list
  // written out again in Step 6.
  const has = (c, n) => (c.fenced
    ? new RegExp(`^\\s{0,3}#{1,6}\\s+${esc(n)}\\s*#*\\s*$`, 'm')
    : new RegExp(`(^|[^A-Za-z])${esc(n)}([^A-Za-z]|$)`)).test(c.text);
  const chunks = [];
  const cited = new Set();
  let section = 0;
  for (const seg of fenceSegments(lines.map((t, k) => ({ text: t, line: k + 1 })))) {
    const c = { ...seg, text: seg.lines.map((l) => l.text).join('\n') };
    if (!c.fenced && /^ {0,3}#{1,6}\s/.test(c.text)) section += 1;
    c.section = section;
    if (c.text.includes('spec-template.md')) cited.add(section);
    chunks.push(c);
  }
  for (const c of chunks) {
    if (cited.has(c.section)) continue;
    for (const l of c.lines) {
      for (const s of RETIRED_SPEC_SHAPES) {
        if (l.text.includes(s)) add(l.line, 'SPEC-TEMPLATE-SOURCE', `"${s}" is a retired spec/dependencies section; cite ${SPEC_TEMPLATE} (#531)`);
      }
    }
    if (!names) continue;
    const spec = names.spec.filter((n) => has(c, n));
    const deps = names.deps.filter((n) => has(c, n));
    if (spec.length >= 3 || deps.length >= 2) {
      add(c.line, 'SPEC-TEMPLATE-SOURCE', `lists the spec.md or dependencies.md sections (${[...spec, ...deps].join(', ')}) without citing ${SPEC_TEMPLATE}; point to it instead (#531)`);
    }
  }
  return findings;
}

// ── rules ────────────────────────────────────────────────────────────────────

function lintFile(absPath, ctx) {
  const findings = [];
  const add = (line, rule, message, severity = 'error') => findings.push({ line, rule, message, severity });
  const text = fs.readFileSync(absPath, 'utf8').replace(/^\uFEFF/, '');
  const all = text.split(/\r?\n/);
  const isFence = (l) => l.trimEnd() === '---';
  const dirName = path.basename(path.dirname(absPath));

  // FM-MISSING — frontmatter present and closed.
  if (!isFence(all[0])) {
    add(1, 'FM-MISSING', 'SKILL.md must start with a `---` YAML frontmatter block');
    return findings;
  }
  const close = all.findIndex((l, k) => k > 0 && isFence(l));
  if (close < 0) {
    add(1, 'FM-MISSING', 'frontmatter block is never closed with `---`');
    return findings;
  }
  const { fields, errors } = parseFrontmatter(all.slice(1, close), 2);
  for (const e of errors) add(e.line, 'FM-PARSE', e.msg);

  // FM-UNKNOWN-KEY — allowlist from skill-optimization.md's tier table.
  for (const [key, { line }] of Object.entries(fields)) {
    if (KNOWN_BAD_KEYS[key]) add(line, 'FM-UNKNOWN-KEY', `\`${key}\` is not a skill frontmatter key: ${KNOWN_BAD_KEYS[key]}`);
    else if (!ALLOWED_KEYS.has(key)) add(line, 'FM-UNKNOWN-KEY', `\`${key}\` is not in the frontmatter allowlist (framework-files/rules/skill-optimization.md tier table)`);
  }

  // NAME-* — present, spec format, equals the directory Claude Code loads it under.
  const name = fields.name;
  if (!name || typeof name.value !== 'string' || name.value === '') {
    add(name?.line ?? 1, 'NAME-MISSING', '`name` is required');
  } else {
    if (!NAME_RE.test(name.value)) add(name.line, 'NAME-FORMAT', `\`${name.value}\`: 1-64 chars of [a-z0-9-], no leading, trailing or doubled hyphen`);
    if (/\b(anthropic|claude)\b/i.test(name.value)) add(name.line, 'NAME-FORMAT', `\`${name.value}\` contains a reserved word`);
    if (name.value !== dirName) add(name.line, 'NAME-MISMATCH', `\`name: ${name.value}\` does not match its directory \`${dirName}\``);
  }

  // Invocation mode decides which description rules apply.
  const truthy = (f) => f && String(f.value).trim() === 'true';
  const falsy = (f) => f && String(f.value).trim() === 'false';
  const manualOnly = truthy(fields['disable-model-invocation']);
  if (manualOnly && falsy(fields['user-invocable'])) {
    add(fields['user-invocable'].line, 'INVOCATION-NONE', '`disable-model-invocation: true` with `user-invocable: false` leaves the skill invocable by nobody');
  }

  // DESC-* — the description is the trigger (886a3ab, d60997b).
  const desc = fields.description;
  const d = desc && typeof desc.value === 'string' ? desc.value : '';
  if (!d.trim()) {
    add(desc?.line ?? 1, 'DESC-MISSING', '`description` is required and non-empty');
  } else {
    // .claude/skills/<name>/SKILL.md: repo-local, never in a consumer's listing.
    const repoLocal = path.basename(path.resolve(absPath, '../../..')) === '.claude';
    if (!repoLocal && d.length > DESCRIPTION_MAX) add(desc.line, 'DESC-CAP', `description is ${d.length} chars; the cap is ${DESCRIPTION_MAX} (the 2.0 description diet; rewrite, do not truncate)`);
    const wtu = fields.when_to_use && typeof fields.when_to_use.value === 'string' ? fields.when_to_use.value : '';
    if (d.length + wtu.length > LISTING_MAX) add(desc.line, 'DESC-LENGTH', `description + when_to_use is ${d.length + wtu.length} chars; Claude Code truncates the listing at ${LISTING_MAX}`);
    if (!repoLocal && !manualOnly && ctx.listing) ctx.listing.push({ skill: dirName, chars: d.length + wtu.length });
    if (!manualOnly) {
      if (!/^Use when\b/.test(d)) add(desc.line, 'DESC-USE-WHEN', 'a model-invocable description must start with "Use when" (skill-optimization.md; d60997b)');
      if (WORKFLOW_RE.test(d)) add(desc.line, 'DESC-WORKFLOW', 'description reads as a workflow summary (verb … then/next/after); the model follows it instead of the body (886a3ab)', 'warning');
      const siblings = SIBLINGS[dirName] ?? [];
      const idx = d.search(/\bdo not\b/i);
      if (idx < 0) {
        add(desc.line, 'DESC-DO-NOT', siblings.length
          ? `description has no "Do NOT use …" clause; it must name ${siblings.join(', ')} (d60997b)`
          : 'description has no "Do NOT use …" clause (skill-optimization.md: end with the exclusions)');
      } else {
        const tail = d.slice(idx);
        const missing = siblings.filter((s) => !new RegExp(`(^|[^a-z0-9-])${s.replace(/[-]/g, '\\-')}([^a-z0-9-]|$)`, 'i').test(tail));
        if (missing.length) add(desc.line, 'DESC-DO-NOT', `the "Do NOT" clause no longer names its confusable sibling(s): ${missing.join(', ')} (d60997b; SIBLINGS in scripts/lint-skills.mjs)`);
      }
    }
  }

  // DEP-PLUGIN-PATH — dependencies.paths must be consumer-repo paths.
  const deps = fields.dependencies?.value;
  if (deps && typeof deps === 'object' && !Array.isArray(deps) && Array.isArray(deps.paths)) {
    for (const p of deps.paths) {
      const v = typeof p === 'string' ? p : p.value;
      const line = typeof p === 'string' ? fields.dependencies.line : p.line;
      const rel = v.replace(/^\.\//, '');
      const top = rel.split('/')[0];
      if (PLUGIN_INTERNAL_DIRS.includes(top) && fs.existsSync(path.join(ctx.root, rel))) {
        add(line, 'DEP-PLUGIN-PATH', `\`${v}\` is a path inside the myspec plugin; skill-self-test checks it against the consumer repo, where it never exists (AGENTS.md)`);
      }
    }
  }

  const body = all.slice(close + 1).map((t, k) => ({ text: t, line: close + 2 + k }));
  const prose = proseLines(body);

  // STEP-REF — a navigation pointer ("skip to step 8", "go to Step 5",
  // "proceed to Workflow Step 0", "see Step 4") must name a step this file
  // defines — the class of bug a3562ed fixed. Pointers qualified with another
  // document ("Step 4 of memory-create", "Step 3 in feature-implement") and
  // bare mentions ("the Step 2 answers") are not checked.
  const defined = definedSteps(body);
  const POINTER_RE = /\b(?:(?:skip|go|jump|return|proceed|continue|move|loop|resume|restart)(?:s|ing|ed)?\s+(?:back\s+)?(?:to|at)|see)\s+(?:the\s+)?(?:Workflow\s+)?Step\s+(\d+(?:\.\d+)?[a-z]?)(?!\w|\.\d)(?!\s+(?:of|in|from)\b)/gi;
  for (const { text: t, line } of prose) {
    for (const m of t.matchAll(POINTER_RE)) {
      const n = m[1].toLowerCase();
      if (!defined.has(n)) add(line, 'STEP-REF', `"${m[0]}" points at a step this file does not define`);
    }
  }

  // LINK-DEAD / LINK-ANCHOR — relative links resolve on disk; #anchors resolve
  // to a heading. Placeholder targets ({feature}, <x>, $VAR, …) are template
  // content, not references, and are skipped.
  const ownSlugs = headingSlugs(unfencedLines(body));
  for (const { text: t, line } of prose) {
    for (const m of t.matchAll(/!?\[[^\]]*\]\(([^)\s]+)(?:\s+"[^"]*")?\)/g)) {
      const target = m[1];
      if (/^[a-z][a-z0-9+.-]*:/i.test(target) || target.startsWith('/') || /[{}<>$…*]/.test(target)) continue;
      const [file, anchor] = target.split('#');
      if (!file) {
        if (anchor && !hasAnchor(ownSlugs, anchor)) add(line, 'LINK-ANCHOR', `\`#${anchor}\` matches no heading in this file`);
        continue;
      }
      let decoded;
      try { decoded = decodeURIComponent(file); } catch { decoded = file; }
      const abs = path.resolve(path.dirname(absPath), decoded);
      if (!fs.existsSync(abs)) {
        add(line, 'LINK-DEAD', `link target \`${target}\` does not exist`);
        continue;
      }
      if (anchor && /\.md$/i.test(abs) && fs.statSync(abs).isFile()) {
        const tl = fs.readFileSync(abs, 'utf8').split(/\r?\n/).map((x, k) => ({ text: x, line: k + 1 }));
        if (!hasAnchor(headingSlugs(unfencedLines(tl)), anchor)) add(line, 'LINK-ANCHOR', `\`${target}\`: no heading with that anchor in the target`);
      }
    }
  }

  // SIZE-BUDGET (warning) — body tokens ≈ chars / 4; past 5,000 the body is
  // truncated when re-attached after /compact (skill-optimization.md).
  const bodyText = body.map((b) => b.text).join('\n');
  const tokens = Math.ceil(bodyText.length / 4);
  if (tokens > BODY_TOKEN_BUDGET || body.length > BODY_LINE_BUDGET) {
    add(close + 2, 'SIZE-BUDGET', `body is ~${tokens} tokens / ${body.length} lines; budget is ${BODY_TOKEN_BUDGET} tokens / ${BODY_LINE_BUDGET} lines — move step-specific material to references/`, 'warning');
  }

  // ARG-SUBST: Claude Code replaces $0, $1, … in SKILL.md with the arguments of
  // the call, so an awk field turns into a feature name (feature-complete's
  // worktree lookup). A backslash keeps it.
  body.forEach((b, i) => {
    const m = b.text.match(/(?<!\\)\$\d+/);
    if (m) add(close + 2 + i, 'ARG-SUBST', `\`${m[0]}\` is replaced by a skill argument when the skill loads; use a command without it, or write \`\\${m[0]}\``);
  });

  const exempt = EXEMPT[dirName] ?? {};
  return findings.filter((f) => !exempt[f.rule]);
}

// ── main ─────────────────────────────────────────────────────────────────────

// A non-SKILL.md file under skills/ (references/, prompt templates, _shared/)
// reaches the model through Read, where `${CLAUDE_PLUGIN_ROOT}` stays literal,
// and the Bash tool does not export it: the command runs `/lib/x.sh` (#313,
// reproduced on Claude Code 2.1.292). Only a SKILL.md body and a plugin agent
// body are substituted. Such a file names `<plugin lib>/x.sh`, and the SKILL.md
// that routes there states the resolved path.
const PLUGIN_ROOT_RE = /\$\{?CLAUDE_PLUGIN_ROOT\b/;

function lintReference(absPath) {
  const findings = [];
  fs.readFileSync(absPath, 'utf8').split('\n').forEach((l, i) => {
    if (PLUGIN_ROOT_RE.test(l)) {
      findings.push({
        line: i + 1,
        rule: 'PLUGIN-ROOT-REF',
        message: '${CLAUDE_PLUGIN_ROOT} is substituted only in SKILL.md bodies; a file read with Read keeps it literal and Bash expands it to empty. Write `<plugin lib>/…` and state the resolved path in the routing SKILL.md (#313)',
        severity: 'error',
      });
    }
  });
  return findings;
}

function referenceFiles(dir) {
  const out = [];
  for (const e of fs.readdirSync(dir, { withFileTypes: true })) {
    const p = path.join(dir, e.name);
    if (e.isDirectory()) out.push(...referenceFiles(p));
    else if (e.isFile() && e.name.endsWith('.md') && e.name !== 'SKILL.md') out.push(p);
  }
  return out;
}

function main() {
  const opts = parseArgs(process.argv.slice(2));
  let files;
  if (opts.files) {
    if (opts.files.length === 0) usage('--files needs at least one path');
    files = opts.files.map((f) => path.resolve(f));
    const missing = files.filter((f) => !fs.existsSync(f));
    if (missing.length) usage(`no such file: ${missing.map((f) => path.relative(process.cwd(), f)).join(', ')}`);
  } else {
    const dir = path.join(opts.root, 'skills');
    if (!fs.existsSync(dir)) usage(`no skills/ directory under ${opts.root}`);
    files = fs.readdirSync(dir, { withFileTypes: true })
      .filter((e) => e.isDirectory() && !e.name.startsWith('_'))
      .map((e) => path.join(dir, e.name, 'SKILL.md'))
      .filter((f) => fs.existsSync(f))
      .sort();
  }

  // Default mode also walks every other Markdown file under skills/, _shared/
  // included, for PLUGIN-ROOT-REF; --files routes a non-SKILL.md path there.
  // It also walks blueprints/ and framework-files/ for SKILL-XREF only.
  if (!opts.files) {
    files = files.concat(referenceFiles(path.join(opts.root, 'skills')).sort());
    for (const d of ['blueprints', 'framework-files']) {
      const dir = path.join(opts.root, d);
      if (fs.existsSync(dir)) files = files.concat(referenceFiles(dir).sort());
    }
  }
  const xrefOnly = (f) => /^(blueprints|framework-files)\//.test(path.relative(opts.root, f).split(path.sep).join('/'));

  const results = [];
  const xrefCache = new Map();
  const sharedCache = new Map();
  for (const f of files) {
    const rel = path.relative(process.cwd(), f) || f;
    const found = xrefOnly(f) ? [] : path.basename(f) === 'SKILL.md' ? lintFile(f, opts) : lintReference(f);
    found.push(...lintXrefs(f, opts.root, xrefCache));
    found.push(...lintSharedSources(f, opts.root, sharedCache));
    for (const x of found) results.push({ path: rel, ...x });
  }
  // DESC-TOTAL needs every skill, so a --files run (pre-commit) skips it.
  if (!opts.files) {
    const total = opts.listing.reduce((n, e) => n + e.chars, 0);
    if (total > LISTING_TOTAL_MAX) {
      const top = [...opts.listing].sort((a, b) => b.chars - a.chars).slice(0, 3).map((e) => `${e.skill} ${e.chars}`).join(', ');
      results.push({ path: path.relative(process.cwd(), path.join(opts.root, 'skills')) || 'skills', line: 1, rule: 'DESC-TOTAL', severity: 'error',
        message: `the ${opts.listing.length} model-invocable descriptions total ${total} chars; the cap is ${LISTING_TOTAL_MAX} (longest: ${top}). Shorten descriptions or make a user-run skill disable-model-invocation` });
    }
  }
  const errors = results.filter((r) => r.severity === 'error').length;
  const warnings = results.length - errors;

  if (opts.json) {
    process.stdout.write(JSON.stringify({ files: files.length, errors, warnings, findings: results }, null, 2) + '\n');
  } else {
    for (const r of results) {
      process.stdout.write(`${r.path}:${r.line}: ${r.rule} ${r.severity === 'warning' ? 'warning: ' : ''}${r.message}\n`);
    }
    process.stderr.write(`lint-skills: ${files.length} file(s), ${errors} error(s), ${warnings} warning(s)\n`);
  }
  process.exit(errors ? 1 : 0);
}

try {
  main();
} catch (e) {
  process.stderr.write(`lint-skills: internal error: ${e.stack || e}\n`);
  process.exit(2);
}
