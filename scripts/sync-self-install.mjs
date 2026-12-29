#!/usr/bin/env node
// sync-self-install.mjs: keep this repo's own install of its framework files
// (aiDir maintainer/, .claude/rules/) equal to framework-files/.
//
// The repo is a myspec project of itself, so /myspec:doctor reports
// framework-drift whenever a framework-files/ edit lands without the
// installed copy. This renders every manifest `files` and `rules` entry the
// way init and update do (lib/aidir-render.mjs, dest from
// lib/manifest-keys.mjs, `when` from lib/myspec-config.mjs), so no model and
// no /myspec:update run is needed. The pre-commit hook runs it on staged
// framework-files/ changes; scripts/tests/self-install.test.sh runs --check
// in CI.
//
// A `marker-merge` entry is compared and written up to its end marker only, as
// update does: the project section below it, and a later `updated:` date in
// the header, are this repo's own and stay.
//
// Usage: node scripts/sync-self-install.mjs [--check] [--root <dir>]
//   default  write each stale destination; delete one whose `when` is off
//   --check  write nothing; list stale destinations
// Prints one changed or stale repo-relative path per line.
// Exit: 0 in sync (or written), 1 stale under --check, 2 usage or setup error.

import { existsSync, mkdirSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { dirname, join, resolve } from 'node:path';
import { fileURLToPath } from 'node:url';
import { renderAiDir } from '../lib/aidir-render.mjs';
import { withProjectDate } from '../lib/framework-header.mjs';
import { BLOCKS, resolveKey, trackingKey } from '../lib/manifest-keys.mjs';
import { whenHolds } from '../lib/myspec-config.mjs';

const END_MARKER = '<!-- myspec:framework-end -->';

function fail(msg) {
  process.stderr.write(`sync-self-install: ${msg}\n`);
  process.exit(2);
}

// mergeProject(shipped, installed) -> shipped's framework region followed by
// what installed has from its end marker on. Without a marker in both there is
// no project section to keep, so the shipped text is used whole.
function mergeProject(shipped, installed) {
  const from = shipped.indexOf(END_MARKER);
  const at = installed.indexOf(END_MARKER);
  if (from === -1 || at === -1) { return shipped; }
  return withProjectDate(shipped.slice(0, from), installed) + installed.slice(at);
}

let check = false;
let root = resolve(dirname(fileURLToPath(import.meta.url)), '..');
const argv = process.argv.slice(2);
for (let i = 0; i < argv.length; i += 1) {
  if (argv[i] === '--check') { check = true; }
  else if (argv[i] === '--root' && i + 1 < argv.length) { root = resolve(argv[i + 1]); i += 1; }
  else { fail(`unexpected argument ${argv[i]}`); }
}

const manifestPath = join(root, 'framework-files/manifest.json');
const configPath = join(root, '.myspec.json');
if (!existsSync(manifestPath)) { fail(`no framework-files/manifest.json under ${root}`); }
if (!existsSync(configPath)) { fail(`no .myspec.json under ${root}`); }
const manifest = JSON.parse(readFileSync(manifestPath, 'utf8'));
const aiDir = JSON.parse(readFileSync(configPath, 'utf8')).aiDir;
if (typeof aiDir !== 'string' || aiDir === '') { fail('.myspec.json has no aiDir'); }

const stale = [];
for (const block of BLOCKS) {
  for (const [name, entry] of Object.entries(manifest[block] ?? {})) {
    const { dest } = resolveKey(manifest, trackingKey(block, name), aiDir);
    if (!dest) { continue; }
    const target = join(root, dest);
    if (!whenHolds(entry.when, { root }).holds) {
      if (existsSync(target)) {
        stale.push(dest);
        if (!check) { rmSync(target); }
      }
      continue;
    }
    const source = join(root, 'framework-files', block === 'rules' ? 'rules' : '', name);
    const shipped = renderAiDir(readFileSync(source, 'utf8'), aiDir);
    const installed = existsSync(target) ? readFileSync(target, 'utf8') : null;
    const want = installed !== null && entry.type === 'marker-merge' ? mergeProject(shipped, installed) : shipped;
    if (installed === want) { continue; }
    stale.push(dest);
    if (!check) {
      mkdirSync(dirname(target), { recursive: true });
      writeFileSync(target, want);
    }
  }
}

for (const p of stale) { process.stdout.write(`${p}\n`); }
if (check && stale.length > 0) {
  process.stderr.write('sync-self-install: the installed copies above differ from framework-files/. Run: node scripts/sync-self-install.mjs\n');
  process.exit(1);
}
