// json-read.mjs
// The hooks' JSON reads when jq is missing (#830): lib/hook-core.sh runs this
// only when json_tool picked node (no jq, Node.js 18 or later). Each command
// prints what the jq call it replaces prints, byte for byte, for the inputs
// the hooks send; lib/tests/json-read.test.sh runs both on the same inputs.
//
// Usage (the JSON on stdin):
//   node json-read.mjs fields NAME=<expr>...   -> payload_parse: NAME='value'
//       lines, quoted as jq's @sh quotes them, for the bash side to eval
//   node json-read.mjs strings                 -> each string of an array,
//       one per line (jq -r 'if type == "array" then .[] | strings else empty end')
//   node json-read.mjs string                  -> a string value and a newline
//       (jq -r 'if type == "string" then . else empty end')
//   node json-read.mjs proposed <cur> <out>    -> proposed_content in
//       lib/content-checks.sh: prints the kind, writes the content to <out>
//
// `fields` knows only the expression forms the hooks pass: a path (.a.b),
// alternatives (.a // .b), `| strings` after either, and the longer
// expressions in COMPOSITE by their exact text. Any other form exits 2 and
// names it on stderr, so a hook that adds one fails its no-jq tests.
//
// Where it differs from jq: a number in a value printed as JSON is printed
// the way JavaScript prints it (jq 1.7 keeps the literal: 1.0, 1E+2), and an
// object key that is an integer moves first (in printed JSON, and in the
// order NEW_CONTENT joins the values of an `edits` object). One decision
// depends on it: a stamp check id hashes a check's JSON text (stop-gate/
// stamp.sh), so a check holding 60.0 gets another id than verify-suite.sh
// (jq) gave it, and the gate runs it again rather than reuse the stamp.

import { readFileSync, writeFileSync, statSync } from 'node:fs';

class JqError extends Error {}

// .k on a value, as jq: null gives null, an object its field (or null),
// anything else an error.
function index(v, k) {
  if (v === null) return null;
  if (typeof v === 'object' && !Array.isArray(v)) return Object.hasOwn(v, k) ? v[k] : null;
  throw new JqError(`cannot index ${typeName(v)}`);
}

function has(v, k) {
  if (v === null) return false;
  if (typeof v === 'object' && !Array.isArray(v)) return Object.hasOwn(v, k);
  throw new JqError(`cannot check whether ${typeName(v)} has a key`);
}

// .[] as jq: an array's elements, an object's values; anything else is an error.
function iterate(v) {
  if (Array.isArray(v)) return v;
  if (typeof v === 'object' && v !== null) return Object.values(v);
  throw new JqError(`cannot iterate over ${typeName(v)}`);
}

function typeName(v) {
  if (v === null) return 'null';
  if (Array.isArray(v)) return 'array';
  return typeof v;
}

const truthy = (v) => v !== null && v !== false && v !== undefined;
const isString = (v) => typeof v === 'string';

// The longer expressions the hooks pass, by their exact text: HOOK_CWDS in
// hook-core.sh, the three in no-absolute-paths.sh, BG_COMMANDS in
// verify-before-stop.sh and NOW in mark-code-changed.sh. A function returns
// undefined for "no output" and throws JqError for a jq error.
const COMPOSITE = {
  'now | floor': () => Math.floor(Date.now() / 1000),
  '[.cwd, .tool_input.cwd, .tool_input.workdir] | map(select(type == "string" and . != "")) | join("\\n")':
    (p) => [index(p, 'cwd'), index(index(p, 'tool_input'), 'cwd'), index(index(p, 'tool_input'), 'workdir')]
      .filter((s) => isString(s) && s !== '').join('\n'),
  '.tool_input | has("content") or has("new_string") or has("new_source") or has("edits")':
    (p) => {
      const t = index(p, 'tool_input');
      return has(t, 'content') || has(t, 'new_string') || has(t, 'new_source') || has(t, 'edits');
    },
  '.tool_input | has("content")':
    (p) => has(index(p, 'tool_input'), 'content'),
  '.tool_input | [.content, .new_string, .new_source, ((.edits // [])[] | .new_string)] | map(select(type == "string")) | join("\\n")':
    (p) => {
      const t = index(p, 'tool_input');
      const parts = [index(t, 'content'), index(t, 'new_string'), index(t, 'new_source')];
      let edits = index(t, 'edits');
      if (!truthy(edits)) edits = [];
      for (const e of iterate(edits)) parts.push(index(e, 'new_string'));
      return parts.filter(isString).join('\n');
    },
  '[.background_tasks[] | select(.type == "shell" and .status == "running") | .command | strings] | join("\\n")':
    (p) => iterate(index(p, 'background_tasks'))
      .filter((t) => index(t, 'type') === 'shell' && index(t, 'status') === 'running')
      .map((t) => index(t, 'command')).filter(isString).join('\n'),
};

const PATH_RE = /^\.(?:[A-Za-z_][A-Za-z0-9_]*(?:\.[A-Za-z_][A-Za-z0-9_]*)*)?$/;

// compile <expr> -> a function of the payload, or null for a form not known.
function compile(expr) {
  if (Object.hasOwn(COMPOSITE, expr)) return COMPOSITE[expr];
  let body = expr.trim();
  let strings = false;
  const m = body.match(/^(.*?)\s*\|\s*strings$/);
  if (m) { body = m[1]; strings = true; }
  const alts = body.split(/\s*\/\/\s*/).map((s) => s.trim());
  if (!alts.every((a) => PATH_RE.test(a))) return null;
  const paths = alts.map((a) => (a === '.' ? [] : a.slice(1).split('.')));
  return (p) => {
    let v;
    for (const keys of paths) {
      v = keys.reduce(index, p);
      if (truthy(v)) break;
    }
    if (strings && !isString(v)) return undefined;
    return v;
  };
}

// The JSON text jq's tojson writes: compact; `"`, `\` and the bytes below
// 0x20 and 0x7f escaped (\b \t \n \f \r by name, else \u00xx).
function tojson(v) {
  if (v === null) return 'null';
  if (typeof v === 'string') return quote(v);
  if (typeof v === 'number') return Number.isFinite(v) ? String(v) : 'null';
  if (typeof v === 'boolean') return String(v);
  if (Array.isArray(v)) return `[${v.map(tojson).join(',')}]`;
  return `{${Object.keys(v).map((k) => `${quote(k)}:${tojson(v[k])}`).join(',')}}`;
}

const NAMED = { '\b': '\\b', '\t': '\\t', '\n': '\\n', '\f': '\\f', '\r': '\\r', '"': '\\"', '\\': '\\\\' };
function quote(s) {
  // eslint-disable-next-line no-control-regex
  return `"${s.replace(/["\\\u0000-\u001f\u007f]/g, (c) => NAMED[c] ?? `\\u${c.charCodeAt(0).toString(16).padStart(4, '0')}`)}"`;
}

// Input jq 1.7 refuses to parse: a \u escape that leaves half of a surrogate
// pair (a decoded string holds one only from such an escape), and nesting
// past its parser stack of 256, where an array takes 1 and an object 2 while
// it reads a value (1 when empty). jq 1.8 parses deeper input; refusing it
// here keeps tojson's recursion bounded.
const LONE = /[\ud800-\udbff](?![\udc00-\udfff])|(?<![\ud800-\udbff])[\udc00-\udfff]/;
function jqRejects(v, depth = 0) {
  if (typeof v === 'string') return LONE.test(v);
  if (typeof v !== 'object' || v === null) return false;
  if (Array.isArray(v)) return depth + 1 > 256 || v.some((e) => jqRejects(e, depth + 1));
  const keys = Object.keys(v);
  if (!keys.length) return depth + 1 > 256;
  return depth + 2 > 256 || keys.some((k) => LONE.test(k) || jqRejects(v[k], depth + 2));
}

// Bytes to text as jq decodes them (jvp_utf8_next in jq's jv_unicode.c): a
// sequence that is not UTF-8 becomes one U+FFFD per lead byte, with the
// continuation bytes it took, where Node would give one per byte. jq decodes
// each JSON string alone, so a sequence cut short takes the bytes up to the
// closing quote (json); a --rawfile is one piece, and keeps a leading BOM,
// which jq drops from JSON input.
const STRICT = new TextDecoder('utf-8', { fatal: true });
const STRICT_BOM = new TextDecoder('utf-8', { fatal: true, ignoreBOM: true });
function decode(buf, json) {
  try { return (json ? STRICT : STRICT_BOM).decode(buf); } catch { /* not UTF-8: decode as jq */ }
  let i = json && buf[0] === 0xef && buf[1] === 0xbb && buf[2] === 0xbf ? 3 : 0;
  let out = '';
  let end = buf.length;
  for (; i < buf.length;) {
    const b = buf[i];
    if (json && b === 0x22) {
      // An opening quote: find its closing one; a closing quote: back to the whole buffer.
      if (end === buf.length) {
        end = i + 1;
        while (end < buf.length && buf[end] !== 0x22) end += buf[end] === 0x5c ? 2 : 1;
        end = Math.min(end, buf.length);
      } else end = buf.length;
      out += '"';
      i += 1;
      continue;
    }
    if (json && b === 0x5c && end < buf.length && i + 1 < end) {
      // An escape inside a string: \" does not close it.
      out += `\\${String.fromCharCode(buf[i + 1])}`;
      i += 2;
      continue;
    }
    let len = b < 0x80 ? 1 : b < 0xc2 ? 0 : b < 0xe0 ? 2 : b < 0xf0 ? 3 : b < 0xf5 ? 4 : 0;
    let cp = -1;
    if (len === 1) cp = b;
    else if (len === 0) len = 1;
    else if (i + len > end) len = end - i;
    else {
      cp = b & (0xff >> (len + 1));
      for (let j = 1; j < len; j++) {
        if ((buf[i + j] & 0xc0) !== 0x80) { cp = -1; len = j; break; }
        cp = (cp << 6) | (buf[i + j] & 0x3f);
      }
      if (cp < [0, 0, 0x80, 0x800, 0x10000][len] || (cp >= 0xd800 && cp <= 0xdfff) || cp > 0x10ffff) cp = -1;
    }
    out += cp < 0 ? '\ufffd' : String.fromCodePoint(cp);
    i += len;
  }
  return out;
}

function parseInput() {
  const v = JSON.parse(decode(readFileSync(0), true));
  if (jqRejects(v)) throw new SyntaxError('jq would not parse this');
  return v;
}

// payload_parse's _str: a string less its trailing newlines, null as empty,
// anything else as JSON.
function str(v) {
  if (v === undefined || v === null) return '';
  if (typeof v === 'string') return v.replace(/\n+$/, '');
  return tojson(v);
}

// jq's @sh: single quotes, a ' as '\'', and a NUL as the two characters \0.
const shQuote = (s) => `'${s.replace(/'/g, "'\\''").replace(/\0/g, '\\0')}'`;

function fields(specs) {
  const compiled = specs.map((spec) => {
    const at = spec.indexOf('=');
    const expr = spec.slice(at + 1);
    const fn = compile(expr);
    if (!fn) {
      process.stderr.write(`hook-core: payload_parse: no node form for this jq expression: ${expr}\n`);
      process.exit(2);
    }
    return [spec.slice(0, at), fn];
  });
  let payload;
  try { payload = parseInput(); } catch { process.exit(1); }
  let out = '';
  for (const [name, fn] of compiled) {
    let v;
    try { v = fn(payload); } catch (e) { if (!(e instanceof JqError)) throw e; v = undefined; }
    out += `${name}=${shQuote(str(v))}\n`;
  }
  process.stdout.write(out);
}

// proposed_content: PROPOSED_EDIT_JQ in lib/content-checks.sh.
function proposed(curPath, outPath) {
  let input;
  try { input = parseInput(); } catch { process.exit(1); }
  let kind = '';
  if (typeof input === 'object' && input !== null && !Array.isArray(input)) {
    if (has(input, 'content')) kind = 'write';
    else if (has(input, 'edits')) kind = 'multi';
    else if (has(input, 'new_string')) kind = 'edit';
  }
  process.stdout.write(`${kind}\n`);
  if (kind === 'write') {
    writeFileSync(outPath, isString(input.content) ? input.content : '');
    return;
  }
  if (!kind) process.exit(1);
  let cur = '';
  let isFile = false;
  try { isFile = statSync(curPath).isFile(); } catch { /* missing: an empty file */ }
  if (isFile) cur = decode(readFileSync(curPath), false);
  let edits = [input];
  if (has(input, 'edits')) edits = Array.isArray(input.edits) ? input.edits : [];
  try {
    for (const e of edits) {
      const o = index(e, 'old_string');
      const n = index(e, 'new_string');
      const os = isString(o) ? o : '';
      const ns = isString(n) ? n : '';
      if (os === '') {
        if (cur === '') cur = ns;
      } else if (index(e, 'replace_all') === true) {
        cur = cur.split(os).join(ns);
      } else {
        const at = cur.indexOf(os);
        if (at >= 0) cur = cur.slice(0, at) + ns + cur.slice(at + os.length);
      }
    }
  } catch (e) {
    if (e instanceof JqError) process.exit(1);
    throw e;
  }
  writeFileSync(outPath, cur);
}

// A JSON file as jq --slurpfile reads it, first value only: null when empty.
function readJsonFile(path) {
  const text = decode(readFileSync(path), true);
  if (text.trim() === '') return null;
  const v = JSON.parse(text);
  if (jqRejects(v)) throw new SyntaxError('jq would not parse this');
  return v;
}

// jq's `$a | index([$p])` on an array: whether $p is one of its elements.
const holds = (a, p) => Array.isArray(a) && a.some((e) => e === p);

// isolation_block_entries in lib/hook-core.sh: the isolation setting on
// stdin, the schema file named. 1 or 0 (a schema default or not), a tab and
// each blockInMain string not in ignoreBlockInMain; then x, a tab and each
// ignoreBlockInMain string that is not in blockInMain.
function blockEntries(schemaPath) {
  let iso;
  let schema;
  try { schema = readJsonFile(schemaPath); iso = parseInput(); } catch { process.exit(1); }
  const lines = [];
  try {
    const def = index(index(index(schema, 'keys'), 'isolation.blockInMain'), 'default');
    let skip = index(iso, 'ignoreBlockInMain');
    if (!truthy(skip) || !Array.isArray(skip)) skip = [];
    let all = index(iso, 'blockInMain');
    if (!truthy(all) || !Array.isArray(all)) all = [];
    for (const p of all) {
      if (isString(p) && !holds(skip, p)) lines.push(`${holds(def, p) ? '1' : '0'}\t${p}`);
    }
    for (const p of skip) {
      if (isString(p) && !holds(all, p)) lines.push(`x\t${p}`);
    }
  } catch (e) {
    if (e instanceof JqError) process.exit(1);
    throw e;
  }
  process.stdout.write(lines.map((l) => `${l}\n`).join(''));
}

// status_changes in lib/status-diff.sh, its jq program without jq: on stdin,
// NUL-terminated, the number of capture fields, the capture's path/state
// pairs, then the paths changed now. Out, NUL-separated: "new", a path changed
// now and absent from the capture, ""; then "chk", path, state for each pair.
// Read as bytes (latin1), so a path that is not UTF-8 comes back unchanged.
function statusSplit() {
  const f = readFileSync(0).toString('latin1').split('\0');
  f.pop();
  const cut = Number(f[0]);
  const pre = f.slice(1, cut + 1);
  const now = f.slice(cut + 1);
  const before = new Set();
  for (let i = 0; i < pre.length; i += 2) before.add(pre[i]);
  const out = [];
  for (const p of now) if (!before.has(p)) out.push('new', p, '');
  for (let i = 0; i < pre.length; i += 2) out.push('chk', pre[i], pre[i + 1] ?? '');
  process.stdout.write(Buffer.from(out.map((s) => `${s}\0`).join(''), 'latin1'));
}

// json_key_strings in lib/hook-core.sh: `(.[$k] // [])[] | strings`.
function keyStrings(key) {
  let out = [];
  try {
    let v = index(parseInput(), key);
    if (!truthy(v)) v = [];
    out = iterate(v).filter(isString);
  } catch { process.exit(1); }
  process.stdout.write(out.map((s) => `${s}\n`).join(''));
}

// schema_default in lib/hook-core.sh: the default of a key in the schema
// file, when it is a string.
function schemaDefault(schemaPath, key) {
  let v;
  try { v = index(index(index(readJsonFile(schemaPath), 'keys'), key), 'default'); } catch { process.exit(1); }
  if (isString(v)) process.stdout.write(`${v}\n`);
}

// --- the stop gate (hooks/verify-before-stop.sh) --------------------------------
// Each command below is the node twin of one jq call in lib/stop-gate/, named
// there. A string read as `$(jq -r ...)` reads it loses its trailing
// newlines (chomp).

const chomp = (s) => s.replace(/\n+$/, '');
const text = (v) => chomp(isString(v) ? v : tojson(v));
const tostring = (v) => (isString(v) ? v : tojson(v));
const isObject = (v) => typeof v === 'object' && v !== null && !Array.isArray(v);
const own = (o, k) => (Object.hasOwn(o, k) ? o[k] : null);
const lines = (list) => list.map((s) => `${s}\n`).join('');

// jq's order of values of different types, and within numbers and strings:
// enough for the comparisons below, whose sides are numbers or null.
const RANK = (v) => (v === null || v === undefined ? 0 : v === false ? 1 : v === true ? 2
  : typeof v === 'number' ? 3 : isString(v) ? 4 : Array.isArray(v) ? 5 : 6);
function jqCmp(a, b) {
  const ra = RANK(a);
  const rb = RANK(b);
  if (ra !== rb) return ra - rb;
  if (ra === 3 || ra === 4) return a < b ? -1 : a > b ? 1 : 0;
  return 0;
}

// Oniguruma's [[:space:]] in UTF-8, which jq's test() uses: \t to \r, U+0085
// and the Unicode space, line and paragraph separators.
const NOT_SPACE = /[^\t\n\v\f\r \u0085\u00a0\u1680\u2000-\u200a\u2028\u2029\u202f\u205f\u3000]/u;

// parse_checks in run.sh: the checks on stdin, the bash assignments out.
function checks() {
  let all;
  try { all = parseInput(); } catch { process.stderr.write('json-read: the checks are not valid JSON\n'); process.exit(1); }
  if (!Array.isArray(all)) all = [];
  const out = [`C_COUNT=${all.length}`];
  const assign = (a, i, v) => out.push(`${a}[${i}]=${shQuote(v)}`);
  all.forEach((c, i) => {
    if (!isObject(c)) return;
    const diff = own(c, 'diffCommand');
    const cleanup = own(c, 'cleanup');
    const runIn = own(c, 'runIn');
    const paths = own(c, 'paths');
    const known = own(c, 'knownFailures');
    assign('C_REQ', i, text(own(c, 'required')) === 'true' ? '1' : '');
    assign('C_NAME', i, text(own(c, 'name')));
    assign('C_CMD', i, text(own(c, 'command')));
    assign('C_DIFF', i, text(truthy(diff) ? diff : ''));
    assign('C_CLEANUP', i, text(truthy(cleanup) ? cleanup : ''));
    assign('C_RUNIN', i, runIn === null || runIn === false ? '' : text(runIn));
    assign('C_CWD', i, Object.hasOwn(c, 'cwd') ? chomp(isString(c.cwd) ? `s${c.cwd}` : `x${tojson(c.cwd)}`) : '');
    const ps = paths === null ? 'absent'
      : Array.isArray(paths) && paths.length > 0 && paths.every(isString) ? 'list' : 'bad';
    assign('C_PATHS_STATE', i, ps);
    assign('C_PATHS', i, ps === 'list' ? paths.join('\n') : '');
    let k;
    if (known === null) k = ['absent'];
    else if (Array.isArray(known) && known.length > 0 && known.every((e) => isObject(e)
      && isString(own(e, 'path')) && !/[\t\n]/.test(e.path)
      && isString(own(e, 'reason')) && NOT_SPACE.test(e.reason))) {
      k = ['list', ...known.flatMap((e) => [e.path, e.reason.replace(/[\t\n]/g, ' ')])];
    } else k = ['bad', Array.from(tojson(known)).slice(0, 200).join('')];
    assign('C_KNOWN', i, k.join('\n'));
    assign('C_KNOWN_JSON', i, tojson(known));
  });
  process.stdout.write(lines(out));
}

// check_workdir in run.sh: the containers on stdin, one container's fields
// as bash assignments; nothing when it is not defined.
function container(name) {
  let all;
  try { all = parseInput(); } catch { process.exit(1); }
  if (!isObject(all) || !Object.hasOwn(all, name)) return;
  const c = all[name];
  const field = (f) => (isObject(c) && isString(own(c, f)) ? chomp(c[f]) : '');
  process.stdout.write(lines(['found=1', `src=${shQuote(field('mountSource'))}`, `tgt=${shQuote(field('mountTarget'))}`]));
}

// jq's @tsv: \t \r \n and \ escaped.
const tsv = (row) => row.map((s) => s.replace(/[\\\t\r\n]/g, (c) => ({ '\\': '\\\\', '\t': '\\t', '\r': '\\r', '\n': '\\n' })[c])).join('\t');

// provision_stale in provision.sh: the record's source (fails without one),
// and its rows.
function provisionSource(path) {
  let v;
  try { v = index(readJsonFile(path), 'source'); } catch { process.exit(1); }
  if (!isString(v)) process.exit(1);
  process.stdout.write(`${v}\n`);
}
function provisionRows(path) {
  let rec;
  try { rec = readJsonFile(path); } catch { process.exit(1); }
  let links = [];
  try { links = iterate(index(rec, 'links')); } catch { /* `.links[]?`: nothing */ }
  const out = [];
  for (const l of links) {
    if (!isObject(l) || !isString(own(l, 'path')) || l.path === '') continue;
    const target = own(l, 'target');
    out.push(tsv(['link', l.path, tostring(truthy(target) ? target : ''), '']));
    let locks = own(l, 'lockfiles');
    if (!truthy(locks)) locks = {};
    if (!isObject(locks)) continue;
    const have = Object.keys(locks).filter((key) => locks[key] !== null).join('\u001f');
    for (const [key, value] of Object.entries(locks)) {
      out.push(tsv(value === null ? ['absent', l.path, key, have] : ['lock', l.path, key, tostring(value)]));
    }
  }
  process.stdout.write(lines(out));
}

// stamp_read in stamp.sh: the stamp, compact, when it has the fields.
function stamp(path) {
  let v;
  try { v = readJsonFile(path); } catch { return; }
  if (isObject(v) && isString(own(v, 'tree')) && typeof own(v, 'at') === 'number'
    && Array.isArray(own(v, 'checks')) && Array.isArray(own(v, 'files'))) process.stdout.write(`${tojson(v)}\n`);
}

// stamp_required_ids in stamp.sh: each required check, compact. jq stops at
// the first entry it cannot index (a string, a number, an array).
function requiredChecks() {
  let all;
  try { all = parseInput(); } catch { process.exit(1); }
  if (!Array.isArray(all)) return;
  const out = [];
  for (const c of all) {
    if (c !== null && !isObject(c)) break;
    if (c !== null && tostring(own(c, 'required')) === 'true') out.push(tojson(c));
  }
  process.stdout.write(lines(out));
}

// stamp_check_reusable in stamp.sh: the state of a check's paths (absent,
// list or bad), then for a list each glob.
function paths() {
  let p;
  try { p = index(parseInput(), 'paths'); } catch { process.exit(1); }
  if (p === null) { process.stdout.write('absent\n'); return; }
  if (!(Array.isArray(p) && p.length > 0 && p.every(isString))) { process.stdout.write('bad\n'); return; }
  process.stdout.write(lines(['list', ...p]));
}

// stamp_covers in stamp.sh: the stamp's start, floored (stamp on stdin); the
// session's code files; its writes at or after <at>; and the stamp's tree
// when it holds for this stop.
function stampAt() {
  let at;
  try { at = index(parseInput(), 'at'); } catch { process.exit(1); }
  if (typeof at !== 'number') process.exit(1);
  process.stdout.write(`${Math.floor(at)}\n`);
}
function factsFiles(path) {
  let files;
  try { files = iterate(index(readJsonFile(path), 'files')); } catch { process.exit(1); }
  process.stdout.write(lines(files.map(tostring)));
}
function factsLate(path, at) {
  const out = [];
  try {
    for (const w of iterate(index(readJsonFile(path), 'writes'))) {
      if (jqCmp(index(w, 'at'), Number(at)) >= 0) out.push(tostring(index(w, 'path')));
    }
  } catch { process.exit(1); }
  process.stdout.write(lines(out));
}
function stampTree(root, base, idsPath, keptPath, factsPath) {
  let s;
  let facts;
  try { s = parseInput(); facts = readJsonFile(factsPath); } catch { process.exit(1); }
  const list = (p) => decode(readFileSync(p), false).split('\n').filter((x) => x !== '');
  try {
    const checksDone = index(s, 'checks');
    const files = index(s, 'files');
    if (index(s, 'root') === root && index(s, 'base') === base
      && jqCmp(index(facts, 'last'), index(s, 'at')) < 0
      && list(idsPath).every((x) => checksDone.includes(x))
      && list(keptPath).every((x) => files.includes(x))) {
      process.stdout.write(`${tostring(index(s, 'tree'))}\n`);
    }
  } catch { process.exit(1); }
}

const [cmd, ...args] = process.argv.slice(2);
switch (cmd) {
  case 'fields': fields(args); break;
  case 'proposed': proposed(args[0], args[1]); break;
  case 'block-entries': blockEntries(args[0]); break;
  case 'schema-default': schemaDefault(args[0], args[1]); break;
  case 'key-strings': keyStrings(args[0]); break;
  case 'status-split': statusSplit(); break;
  case 'checks': checks(); break;
  case 'container': container(args[0]); break;
  case 'provision-source': provisionSource(args[0]); break;
  case 'provision-rows': provisionRows(args[0]); break;
  case 'stamp': stamp(args[0]); break;
  case 'required-checks': requiredChecks(); break;
  case 'paths': paths(); break;
  case 'stamp-at': stampAt(); break;
  case 'facts-files': factsFiles(args[0]); break;
  case 'facts-late': factsLate(args[0], args[1]); break;
  case 'stamp-tree': stampTree(args[0], args[1], args[2], args[3], args[4]); break;
  case 'strings':
  case 'string': {
    let v;
    try { v = parseInput(); } catch { process.exit(1); }
    const list = cmd === 'string' ? [v] : (Array.isArray(v) ? v : []);
    process.stdout.write(list.filter(isString).map((s) => `${s}\n`).join(''));
    break;
  }
  default:
    process.stderr.write(`json-read: unknown command: ${cmd ?? ''}\n`);
    process.exit(2);
}
