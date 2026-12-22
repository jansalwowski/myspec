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
// order NEW_CONTENT joins the values of an `edits` object). No decision
// depends on either.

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
// hook-core.sh and the three in no-absolute-paths.sh. A function returns
// undefined for "no output" and throws JqError for a jq error.
const COMPOSITE = {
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

// schema_default in lib/hook-core.sh: the default of a key in the schema
// file, when it is a string.
function schemaDefault(schemaPath, key) {
  let v;
  try { v = index(index(index(readJsonFile(schemaPath), 'keys'), key), 'default'); } catch { process.exit(1); }
  if (isString(v)) process.stdout.write(`${v}\n`);
}

const [cmd, ...args] = process.argv.slice(2);
switch (cmd) {
  case 'fields': fields(args); break;
  case 'proposed': proposed(args[0], args[1]); break;
  case 'block-entries': blockEntries(args[0]); break;
  case 'schema-default': schemaDefault(args[0], args[1]); break;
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
