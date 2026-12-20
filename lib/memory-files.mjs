// memory-files.mjs
// Shared parsing for the memory tooling: index generator, doctor, claim
// script (via the doctor). Imported, never executed.
//
// WHY ONE MODULE: memory-index.mjs and memory-claim-id.sh each carried their
// own idea of what a memory file looks like — uppercase prefix, a `-slug`, one
// anchor syntax, linked index rows — and a project that disagreed on any of
// them (lowercase filenames, slugless files, block-form anchors, bare-ID rows)
// was silently invisible to both: the generator emptied its indexes, the
// allocator handed out an ID that already existed. Every reader of memory
// files goes through here so there is exactly one definition of "a memory
// file", and it is case-insensitive, slug-optional, and reads every anchor
// form the templates and real projects have produced.

import {
  existsSync,
  readFileSync,
  readdirSync,
} from 'node:fs';
import {
  basename,
  join,
  posix,
} from 'node:path';
import {
  execFileSync,
} from 'node:child_process';
import { frontmatterText, tableCells } from './markdown.mjs';
import { getSetting, loadSchema } from './myspec-config.mjs';

export const TYPES = [
  { dir: 'procedural', prefix: 'P' },
  { dir: 'semantic', prefix: 'S' },
  { dir: 'episodic', prefix: 'E' },
];

// `P001-slug.md`, `p001-slug.md`, `P001.md` — prefix and number are the ID,
// the slug is optional. The canonical ID is uppercase, zero-padded to three.
export const MEMORY_FILE_RE = /^([PSE])(\d+)(?:-([^/]*))?\.md$/i;

export function canonicalId(prefix, number) {
  return `${prefix.toUpperCase()}${String(number).padStart(3, '0')}`;
}

// 'p9' → 'P009'; anything that is not a memory ID → null.
export function normalizeId(text) {
  const match = String(text).trim().match(/^([PSE])(\d+)$/i);

  return match ? canonicalId(match[1], Number(match[2])) : null;
}

export function parseMemoryName(name) {
  const match = basename(name).match(MEMORY_FILE_RE);

  if (!match) {
    return null;
  }

  return {
    id: canonicalId(match[1], Number(match[2])),
    prefix: match[1].toUpperCase(),
    number: Number(match[2]),
    slug: match[3] || '',
    lowercase: match[1] !== match[1].toUpperCase(),
    slugless: !match[3],
  };
}

export function repoRoot(cwd = process.cwd()) {
  return execFileSync('git', ['rev-parse', '--show-toplevel'], {
    cwd,
    encoding: 'utf8',
  }).trim();
}

// The main checkout, whatever worktree we are in. The ID allocator and the
// cross-worktree scans are scoped here (see memory-claim-id.sh).
export function mainRoot(cwd = process.cwd()) {
  const common = execFileSync('git', ['rev-parse', '--path-format=absolute', '--git-common-dir'], {
    cwd,
    encoding: 'utf8',
  }).trim();

  return join(common, '..');
}

// aiDir through the one settings reader (myspec-config.mjs), whose schema holds
// the default: no value here is a guess from disk. aiDir is a required key
// since 2.0 — the setup doctor reports its absence (myspec-missing-key) and
// `init` writes it. Every shipped consumer (memory-claim-id.sh, the hooks
// through hook-core's ai_dir) reads the same way;
// lib/tests/aidir-fallback.test.sh holds them to it. A malformed
// .myspec.json is not this module's problem to report: the reader falls back
// to the default and names it on its own stderr when run as a CLI.
export function aiDirFor(root) {
  const { value } = getSetting('aiDir', { root });
  // An empty string is unset. `.ai/` and `.ai` both occur in the wild; the
  // trailing slash breaks joins.
  const trimmed = typeof value === 'string' ? value.replace(/^\.\//, '').replace(/\/+$/, '') : '';

  return trimmed || loadSchema().keys.aiDir.default;
}

// The frontmatter text between its fences, without CRs; '' without a closed
// block (lib/markdown.mjs: a BOM or CRLF block is read, and only a `---`
// fence line in column 0 closes it, so `---- note` does not).
export function frontmatterOf(source) {
  return frontmatterText(source);
}

// Trailing `# comment`s in frontmatter values (#393). Without them stripped,
// `related: [] # e.g. ["P009"]` read as three IDs, `anchors: [] # [{file:
// "path", ...}]` as an anchor on `path`, and `status: superseded # by P010`
// as a status other than superseded.
//
// scanValue walks one value the way YAML reads it: a quote opens a string
// only at the start of the value or of a flow item (after `[`, `{`, `,`, or
// a flow map's `:`), so the apostrophe in `[don't-cache]` is a letter; a `#`
// outside a string at the start or after whitespace begins a comment.
// Returns { comment, close }: where the comment starts (-1 if none) and
// where a value that opens with a quote or a flow bracket closes (-1 if it
// does not, or is a plain scalar).
//
// These differ from the line-level stripComment helpers in
// feature-status-audit, delivery-metrics and backbone-audit, which cut at
// any unquoted `#` (`a#b` included) and, in backbone-audit, report TODO
// markers. Unifying them would change those tools' output.
function scanValue(raw) {
  const lead = raw.length - raw.trimStart().length;
  const opener = raw[lead];
  let quote = null;
  let depth = 0;
  let itemStart = true;
  let close = -1;

  for (let i = lead; i < raw.length; i += 1) {
    const ch = raw[i];

    if (quote) {
      if (quote === '"' && ch === '\\') {
        i += 1;
      } else if (quote === "'" && ch === "'" && raw[i + 1] === "'") {
        i += 1;
      } else if (ch === quote) {
        quote = null;

        if (depth === 0 && close === -1) {
          close = i;
        }
      }

      continue;
    }

    if (/\s/.test(ch)) {
      continue;
    }

    if (ch === '#' && (i === lead || /\s/.test(raw[i - 1]))) {
      return { comment: i, close };
    }

    if ((ch === '"' || ch === "'") && itemStart) {
      quote = ch;
      itemStart = false;
    } else if (ch === '[' || ch === '{') {
      depth += 1;
      itemStart = true;
    } else if (ch === ']' || ch === '}') {
      depth = Math.max(0, depth - 1);
      itemStart = false;

      if (depth === 0 && close === -1 && (opener === '[' || opener === '{')) {
        close = i;
      }
    } else {
      itemStart = depth > 0 && (ch === ',' || ch === ':');
    }
  }

  return { comment: -1, close };
}

// Every frontmatter value but an anchor's: YAML's comment rule as is.
// `hook: # fill in` reads as empty, `a#b` and `"x # y"` keep their `#`.
export function stripValueComment(raw) {
  const { comment } = scanValue(raw);

  return comment === -1 ? raw : raw.slice(0, comment).trimEnd();
}

// An anchor's `file` and `pattern`, and the `anchors:` line itself: a
// comment is dropped only after a complete value, a closed quoted scalar or
// flow collection. Patterns are regexes, and unquoted ones holding `#`
// (`#include`, `foo # bar`, shell or Python comment markers) are common in
// existing memories, so a plain scalar stays whole.
export function stripAnchorValueComment(raw) {
  const { close } = scanValue(raw);

  if (close === -1 || !/^\s+#/.test(raw.slice(close + 1))) {
    return raw;
  }

  return raw.slice(0, close + 1);
}

// Undoes the quoting style a scalar was written in. Stripping the surrounding
// quotes is not enough: `"no \\b here"` is YAML for `no \b here`.
export function unquote(raw) {
  const text = raw.trim();

  if (text.length > 1 && text.startsWith('"') && text.endsWith('"')) {
    return text.slice(1, -1).replace(/\\(["\\])/g, '$1');
  }

  if (text.length > 1 && text.startsWith("'") && text.endsWith("'")) {
    return text.slice(1, -1).replace(/''/g, "'");
  }

  return text;
}

export function scalarField(frontmatter, field) {
  const match = frontmatter.match(new RegExp(`^${field}:[ \\t]*(.*)$`, 'm'));

  if (!match) {
    return null;
  }

  return unquote(stripValueComment(match[1]));
}

// `related: [P001, "S002"]` or a block list; returns the raw items.
export function listField(frontmatter, field) {
  const lines = frontmatter.split('\n');
  const start = lines.findIndex((line) => new RegExp(`^${field}:`).test(line));

  if (start === -1) {
    return [];
  }

  const rest = stripValueComment(lines[start].slice(lines[start].indexOf(':') + 1).trim());

  if (rest.startsWith('[')) {
    const inner = rest.slice(1, rest.lastIndexOf(']'));

    return inner.split(',').map((item) => unquote(item)).filter(Boolean);
  }

  const items = [];

  for (let i = start + 1; i < lines.length; i += 1) {
    const item = lines[i].match(/^\s+-\s*(.*)$/);

    if (!item) {
      break;
    }

    items.push(unquote(stripValueComment(item[1])));
  }

  return items;
}

// Splits a flow collection's body at its top-level commas. A comma or
// bracket inside a quoted scalar or a nested collection does not count. As
// in scanValue, a quote opens a scalar only where one can start, so `don't`
// stays a plain word; inside "…" a backslash escapes the next character,
// inside '…' a doubled quote is one quote.
function splitFlow(body) {
  const items = [];
  let quote = null;
  let depth = 0;
  let start = 0;
  let itemStart = true;

  for (let i = 0; i < body.length; i += 1) {
    const ch = body[i];

    if (quote) {
      if (quote === '"' && ch === '\\') {
        i += 1;
      } else if (quote === "'" && ch === "'" && body[i + 1] === "'") {
        i += 1;
      } else if (ch === quote) {
        quote = null;
      }

      continue;
    }

    if (/\s/.test(ch)) {
      continue;
    }

    if ((ch === '"' || ch === "'") && itemStart) {
      quote = ch;
      itemStart = false;
    } else if ((ch === '[' || ch === '{') && itemStart) {
      // A bracket opens a nested collection only where a value starts. Inside
      // a plain scalar, such as a regex pattern, it is text.
      depth += 1;
      itemStart = true;
    } else if (ch === ']' || ch === '}') {
      depth = Math.max(0, depth - 1);
      itemStart = false;
    } else if (ch === ',' && depth === 0) {
      items.push(body.slice(start, i));
      start = i + 1;
      itemStart = true;
    } else {
      itemStart = ch === ',' || ch === ':';
    }
  }

  items.push(body.slice(start));

  return items;
}

// `{file: "x", pattern: "y"}` → { file, pattern }
function parseFlowMap(text) {
  const map = {};
  const body = text.trim().replace(/^\{/, '').replace(/\}$/, '');

  splitFlow(body).forEach((pair) => {
    const idx = pair.indexOf(':');

    if (idx === -1) {
      return;
    }

    map[pair.slice(0, idx).trim()] = unquote(pair.slice(idx + 1));
  });

  return map;
}

// Every anchor form seen in templates and real projects:
//   anchors: [{file: "x", pattern: "y"}, ...]        flow list
//   anchors:\n  - {file: "x", pattern: "y"}          block list of flow maps
//   anchors:\n  - file: "x"\n    pattern: "y"        block list of maps
//   anchor:\n  file: "x"\n  pattern: "y"             single map (semantic)
//   anchor: {file: "x", pattern: "y"}                single flow map
//   anchors: []  /  anchor: (blank fields)           empty
//   anchor: false / yes / "---"                      malformed
//
// Returns { anchors: [{file, pattern}], form, malformed: [text] }.
export function parseAnchors(frontmatter) {
  const lines = frontmatter.split('\n');
  const start = lines.findIndex((line) => /^anchors?:/.test(line));
  const result = { anchors: [], form: 'none', malformed: [] };

  if (start === -1) {
    return result;
  }

  // The key's own value is a map, list or path, never a pattern, so a value
  // that is only a comment (`anchors: # none yet`) reads as empty.
  const value = lines[start].slice(lines[start].indexOf(':') + 1).trim();
  const rest = value.startsWith('#') ? '' : stripAnchorValueComment(value);
  const block = [];

  for (let i = start + 1; i < lines.length; i += 1) {
    if (!/^\s/.test(lines[i]) || lines[i].trim() === '') {
      break;
    }

    block.push(lines[i]);
  }

  const push = (map) => {
    if (map.file && map.file !== '---') {
      result.anchors.push({ file: map.file, pattern: map.pattern || '' });
    }
  };

  if (/^\[\s*\]$/.test(rest)) {
    result.form = 'empty';

    return result;
  }

  if (rest.startsWith('[')) {
    result.form = 'flow';
    // Only a closing `]` at the end is the list's own: in an unclosed list a
    // `]` may sit inside a quoted pattern.
    splitFlow(rest.trimEnd().endsWith(']') ? rest.trimEnd().slice(1, -1) : rest.slice(1))
      .map((item) => item.trim())
      .filter((item) => item.startsWith('{'))
      .forEach((item) => push(parseFlowMap(item)));

    return result;
  }

  if (rest.startsWith('{')) {
    result.form = 'map';
    push(parseFlowMap(rest));

    return result;
  }

  if (rest !== '' && block.length === 0) {
    const scalar = unquote(rest);

    // `anchor: src/foo.js` — a bare path with no pattern. Readable, but the
    // doctor reports the missing pattern. `false`, `yes`, `---` are not paths.
    if (/[./]/.test(scalar) && !/^(false|true|yes|no|-+)$/i.test(scalar)) {
      result.form = 'scalar';
      push({ file: scalar });

      return result;
    }

    result.form = 'malformed';
    result.malformed.push(rest);

    return result;
  }

  if (block.length === 0) {
    result.form = 'empty';

    return result;
  }

  if (block.some((line) => /^\s*-/.test(line))) {
    result.form = 'block';
    let current = null;

    block.forEach((line) => {
      const item = line.match(/^\s*-\s*(.*)$/);

      if (item) {
        if (current) {
          push(current);
        }

        if (item[1].startsWith('{')) {
          push(parseFlowMap(stripAnchorValueComment(item[1])));
          current = null;

          return;
        }

        current = {};
        const pair = item[1].match(/^(\w+):\s*(.*)$/);

        if (pair) {
          current[pair[1]] = unquote(stripAnchorValueComment(pair[2]));
        }

        return;
      }

      const pair = line.match(/^\s+(\w+):\s*(.*)$/);

      if (pair && current) {
        current[pair[1]] = unquote(stripAnchorValueComment(pair[2]));
      }
    });

    if (current) {
      push(current);
    }

    return result;
  }

  result.form = 'map';
  const map = {};

  block.forEach((line) => {
    const pair = line.match(/^\s+(\w+):\s*(.*)$/);

    if (pair) {
      map[pair[1]] = unquote(stripAnchorValueComment(pair[2]));
    }
  });

  if (map.file) {
    push(map);
  } else {
    result.form = 'empty';
  }

  return result;
}

export function headingOf(source) {
  const match = source.match(/^#\s+(.+)$/m);

  return match ? match[1].trim() : null;
}

// Every memory file in a type directory, superseded ones included (the caller
// decides). Sorted by number so generated output is stable.
export function readMemories(memoryDir) {
  if (!existsSync(memoryDir)) {
    return [];
  }

  return readdirSync(memoryDir)
    .map((name) => ({ name, parsed: parseMemoryName(name) }))
    .filter(({ parsed }) => parsed)
    .map(({ name, parsed }) => {
      const path = join(memoryDir, name);
      const source = readFileSync(path, 'utf8');
      const frontmatter = frontmatterOf(source);

      return {
        name,
        path,
        ...parsed,
        source,
        frontmatter,
        hook: scalarField(frontmatter, 'hook'),
        heading: headingOf(source),
        status: scalarField(frontmatter, 'status'),
        superseded: scalarField(frontmatter, 'status') === 'superseded',
        created: scalarField(frontmatter, 'created'),
        date: scalarField(frontmatter, 'date'),
        declaredId: scalarField(frontmatter, 'id'),
        related: listField(frontmatter, 'related').map((item) => normalizeId(item) || item),
        anchors: parseAnchors(frontmatter),
      };
    })
    .sort((a, b) => a.number - b.number || a.name.localeCompare(b.name));
}

// Splits an index into header cells and data rows. Row IDs are read from a
// linked cell (`[P001](P001-slug.md)`) or a bare one (`P001`), either case.
export function parseIndexTable(source) {
  const lines = source.split('\n');
  const start = lines.findIndex((line) => /^\|\s*ID\s*\|/i.test(line));

  if (start === -1) {
    return { start: -1, end: -1, header: [], rows: [] };
  }

  const header = tableCells(lines[start]);
  const rows = [];
  let end = start + 1;

  while (end < lines.length && /^\|/.test(lines[end])) {
    if (end > start + 1) {
      const cells = tableCells(lines[end]);
      const idText = (cells[0] || '').replace(/^\[([^\]]+)\].*$/, '$1');
      const id = normalizeId(idText);

      rows.push({ line: lines[end], cells, id, linked: /^\[/.test(cells[0] || '') });
    }

    end += 1;
  }

  return {
    start,
    end,
    header,
    rows,
  };
}

// Every checkout of the repo: the main one plus each linked worktree.
export function worktreeRoots(root) {
  try {
    return execFileSync('git', ['worktree', 'list', '--porcelain'], { cwd: root, encoding: 'utf8' })
      .split('\n')
      .filter((line) => line.startsWith('worktree '))
      .map((line) => line.slice('worktree '.length));
  } catch {
    return [root];
  }
}

// Memory files reachable from any local or remote ref, keyed by canonical ID:
// Map<id, Array<{ path, refs: [refname], sha }>>. Tips shared by several refs
// are listed once per path. This is how a memory that only ever lived on a
// pushed branch still reserves its number.
export function memoryFilesInRefs(root, aiDir) {
  const byId = new Map();
  let refs;

  try {
    refs = execFileSync('git', ['for-each-ref', '--format=%(objectname) %(refname)', 'refs/heads', 'refs/remotes'], {
      cwd: root,
      encoding: 'utf8',
    }).trim().split('\n').filter(Boolean);
  } catch {
    return byId;
  }

  const byTip = new Map();

  refs.forEach((line) => {
    const [sha, refname] = line.split(' ');

    if (refname.endsWith('/HEAD')) {
      return;
    }

    if (!byTip.has(sha)) {
      byTip.set(sha, []);
    }

    byTip.get(sha).push(refname);
  });

  // ls-tree per tip took seconds with hundreds of refs, yet most tips share a
  // handful of memory trees. One cat-file call resolves every tip's type dirs
  // to tree ids (on most tips they are missing), then ls-tree runs once per
  // distinct tree and each listing is reused by every tip that has it. The
  // dirs go in git's path order, the order one ls-tree over all of them used
  // to print. A dir that is a blob, or absent, lists nothing, as before.
  // `<tip>:./<dir>` resolves from root, as the ls-tree pathspec did: a project
  // root below the repository top (a monorepo package) keeps its own dirs.
  // A tree id is listed with --full-tree: run below the top, ls-tree would
  // list only the part of it under that prefix.
  const dirs = TYPES.map((type) => posix.normalize(`${aiDir}/memory/${type.dir}`))
    .sort((a, b) => (`${a}/` < `${b}/` ? -1 : 1));
  const tips = [...byTip.keys()];
  const queries = tips.flatMap((sha) => dirs.map((dir) => `${sha}:./${dir}`));
  // Bare, like `refs` above: the catch returns, so nothing reads it before
  // the assignment. An initializer here is dead weight a consumer's lint gate
  // flags inside a file it can only silence by pinning.
  let resolved;

  try {
    resolved = queries.length === 0 ? [] : execFileSync('git', ['cat-file', '--batch-check=%(objecttype) %(objectname)'], {
      cwd: root,
      encoding: 'utf8',
      input: `${queries.join('\n')}\n`,
      // About 60 bytes a query: a repo with thousands of refs passes the 1 MiB default.
      maxBuffer: 256 * 1024 * 1024,
    }).split('\n');
  } catch {
    return byId;
  }

  // Tree id -> its paths relative to the tree, or null when ls-tree failed.
  const listings = new Map();

  function treeListing(tree) {
    if (!listings.has(tree)) {
      try {
        listings.set(tree, execFileSync('git', ['ls-tree', '--full-tree', '-r', '--name-only', tree], {
          cwd: root,
          encoding: 'utf8',
        }).split('\n').filter(Boolean));
      } catch {
        listings.set(tree, null);
      }
    }

    return listings.get(tree);
  }

  tips.forEach((sha, tipIndex) => {
    const refnames = byTip.get(sha);
    const listing = [];
    let failed = false;

    dirs.forEach((dir, dirIndex) => {
      const match = (resolved[tipIndex * dirs.length + dirIndex] || '').match(/^tree ([0-9a-f]+)$/);
      const paths = match ? treeListing(match[1]) : [];

      if (paths === null) {
        failed = true;
      } else {
        paths.forEach((path) => listing.push(`${dir}/${path}`));
      }
    });

    // A failed listing skips the whole tip, as the per-tip ls-tree did.
    if (failed) {
      return;
    }

    listing.forEach((path) => {
      const parsed = parseMemoryName(path);

      if (!parsed) {
        return;
      }

      if (!byId.has(parsed.id)) {
        byId.set(parsed.id, []);
      }

      const entries = byId.get(parsed.id);
      const existing = entries.find((entry) => entry.path === path);

      if (existing) {
        existing.refs.push(...refnames);
      } else {
        entries.push({ path, refs: [...refnames], sha });
      }
    });
  });

  return byId;
}

// Frontmatter of a file at a given commit, for the rare duplicate that needs
// its `status:` read without checking the branch out.
export function blobFrontmatter(root, sha, path) {
  try {
    return frontmatterOf(execFileSync('git', ['show', `${sha}:${path}`], { cwd: root, encoding: 'utf8' }));
  } catch {
    return '';
  }
}
