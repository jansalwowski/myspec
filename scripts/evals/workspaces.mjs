#!/usr/bin/env node
// Hash the workspace each eval case starts from: run the case's
// scaffold_script against <plugin-dir> in an empty directory, as
// `claude plugin eval --scaffold` does, and hash what it leaves behind.
// Maintainer tooling: release-check.sh uses it to tell whether a change under
// evals/_fixtures/ changed what a case actually sees (RELEASING.md).
//
// Usage: node scripts/evals/workspaces.mjs <plugin-dir> --out <file> [--case <glob>] [--git-setup]
//
// Writes {"<case>": "<hash>" | "!<why it could not be built>"} for every case
// under <plugin-dir>/evals/. A case without a scaffold_script hashes as
// "none". The hash (sha256, first 16 hex) covers every file outside .git/
// (relative path, executable bit, content; a symlink's target) and, when the
// fixture made a git repository, the current branch, every ref with the tree
// and subject of each commit on it, and `git status`. Commit ids and dates are
// left out, and a file that quotes one of the workspace's own commit ids (a
// fixture that saves `git log` output) has it replaced by <commit>, and the
// workspace's own path by <workspace>, and today's date (a tool the fixture runs
// stamps `updated:`) by <today>, so building the same workspace twice, on any
// day, gives the same hash.
//
// --git-setup also covers the repository's config, hooks/ and info/. Only the
// old-against-new fixture comparison of release-check.sh passes it, to both
// builds. Never store such a hash: it differs from the one in the baselines.
//
// Exit status: 0 written (a case that failed to build is recorded with "!"),
// 2 bad arguments or an unreadable evals/ directory.

import crypto from 'node:crypto';
import { execFile } from 'node:child_process';
import { promisify } from 'node:util';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { globToRegExp } from './results.mjs';

const run = promisify(execFile);

// git in dir, its stdout. Asynchronous: a synchronous call would stop the
// other fixtures of workspaceHashes while it waits.
const git = async (dir, ...args) => (await run('git', ['-C', dir, ...args], { encoding: 'utf8', maxBuffer: 1 << 26 })).stdout;

// The workspace's commit ids, full length; empty when it has no repository.
async function commitIds(dir) {
  if (!fs.existsSync(path.join(dir, '.git'))) return [];
  try {
    return (await git(dir, 'rev-list', '--all')).split('\n').filter(Boolean);
  } catch {
    return [];
  }
}

// Replace every 7-40 hex digit word that starts one of ids with <commit>.
function maskCommits(buf, ids) {
  if (!ids.length) return buf;
  const s = buf.toString('latin1');
  const masked = s.replace(/\b[0-9a-f]{7,40}\b/g, (w) => (ids.some((id) => id.startsWith(w)) ? '<commit>' : w));
  return masked === s ? buf : Buffer.from(masked, 'latin1');
}

// Replace the workspace's own path: a linked worktree's .git file holds it.
function maskDir(buf, dir) {
  const s = buf.toString('latin1');
  const masked = [fs.realpathSync(dir), dir].reduce((t, d) => t.replaceAll(d, '<workspace>'), s);
  return masked === s ? buf : Buffer.from(masked, 'latin1');
}

// Today, local and UTC, as plan-checkbox.sh and memory-index.mjs write it.
const todays = () => {
  const d = new Date();
  const local = [d.getFullYear(), d.getMonth() + 1, d.getDate()].map((n) => String(n).padStart(2, '0')).join('-');
  return [...new Set([local, d.toISOString().slice(0, 10)])];
};

function maskDays(buf, days) {
  const s = buf.toString('latin1');
  const masked = days.reduce((t, d) => t.replaceAll(d, '<today>'), s);
  return masked === s ? buf : Buffer.from(masked, 'latin1');
}

// {commit: hash} for the commits with today's date in a file: their tree id
// differs each day, so the hash of the tree with the date masked replaces it.
async function datedTrees(dir, days) {
  const files = {};
  const ids = await commitIds(dir);
  if (!ids.length) return files;
  let hits = '';
  try {
    hits = await git(dir, 'grep', '-l', '-z', '-F', ...days.flatMap((d) => ['-e', d]), ...ids);
  } catch (err) {
    if (err.code !== 1) throw err; // 1: no match
  }
  for (const hit of hits.split('\0').filter(Boolean)) (files[hit.slice(0, 40)] ??= new Set()).add(hit.slice(41));
  const trees = {};
  for (const [id, dated] of Object.entries(files)) {
    const h = crypto.createHash('sha256');
    for (const line of (await git(dir, 'ls-tree', '-r', '-z', id)).split('\0').filter(Boolean)) {
      const file = line.slice(line.indexOf('\t') + 1);
      if (!dated.has(file)) h.update(`${line}\0`);
      else h.update(`${line.split(' ')[0]} ${file}\0`).update(maskDays(Buffer.from(await git(dir, 'show', `${id}:${file}`)), days)).update('\0');
    }
    trees[id] = h.digest('hex');
  }
  return trees;
}

// A git common dir kept inside the workspace, as a top-level name (a linked
// worktree of a bare repository there, feature-implement-review-loop), or
// null. Its objects, reflogs and index change on every build; gitState covers
// the repository. Only its myspec-state/ (the run state a fixture prebuilds)
// is hashed.
async function innerCommonDir(dir) {
  if (!fs.existsSync(path.join(dir, '.git'))) return null;
  try {
    const common = (await git(dir, 'rev-parse', '--path-format=absolute', '--git-common-dir')).trim();
    const rel = path.relative(fs.realpathSync(dir), fs.realpathSync(common));
    return rel && !rel.startsWith('..') && !rel.includes(path.sep) && rel !== '.git' ? rel : null;
  } catch {
    return null;
  }
}

async function filesHash(h, dir, days) {
  const ids = await commitIds(dir);
  const common = await innerCommonDir(dir);
  const walk = (d, rel) => {
    for (const e of fs.readdirSync(d, { withFileTypes: true }).sort((a, b) => a.name.localeCompare(b.name))) {
      if (!rel && e.name === '.git') continue;
      if (rel === common && e.name !== 'myspec-state') continue;
      const p = path.join(d, e.name);
      const r = rel ? `${rel}/${e.name}` : e.name;
      if (e.isSymbolicLink()) h.update(`L ${r}\0${fs.readlinkSync(p)}\0`);
      else if (e.isDirectory()) {
        h.update(`D ${r}\0`);
        walk(p, r);
      } else if (e.isFile()) {
        const x = fs.statSync(p).mode & 0o111 ? 'x' : '-';
        h.update(`F ${r} ${x}\0`).update(maskDays(maskCommits(maskDir(fs.readFileSync(p), dir), ids), days)).update('\0');
      }
    }
  };
  walk(dir, '');
}

async function gitState(h, dir, days) {
  if (!fs.existsSync(path.join(dir, '.git'))) return;
  let head;
  try {
    head = (await git(dir, 'symbolic-ref', '-q', 'HEAD')).trim();
  } catch {
    head = 'detached';
  }
  h.update(`HEAD ${head}\0`);
  const refs = (await git(dir, 'for-each-ref', '--format=%(refname)')).split('\n').filter(Boolean).sort();
  const trees = await datedTrees(dir, days);
  for (const ref of refs) {
    const log = (await git(dir, 'log', '--format=%H %T %s', ref)).replace(/^(\w+) (\w+)/gm, (_, id, tree) => trees[id] ?? tree);
    h.update(`R ${ref}\0${log}\0`);
  }
  h.update(`S ${await git(dir, 'status', '--porcelain=v1', '--untracked-files=all')}\0`);
}

// The settings of the repository that filesHash and gitState leave out. The
// config as git reads it, so its layout does not count.
async function gitSetup(h, dir) {
  if (!fs.existsSync(path.join(dir, '.git'))) return;
  h.update(maskDir(Buffer.from(await git(dir, 'config', '--local', '--list', '-z')), dir));
  const common = (await git(dir, 'rev-parse', '--path-format=absolute', '--git-common-dir')).trim();
  for (const sub of ['hooks', 'info']) {
    const d = path.join(common, sub);
    for (const f of fs.existsSync(d) ? fs.readdirSync(d).sort() : []) {
      const p = path.join(d, f);
      if (!fs.statSync(p).isFile()) continue;
      h.update(`G ${sub}/${f} ${fs.statSync(p).mode & 0o111 ? 'x' : '-'}\0`).update(maskDir(fs.readFileSync(p), dir)).update('\0');
    }
  }
}

export function scaffoldScript(caseDir) {
  const yaml = path.join(caseDir, 'case.yaml');
  if (!fs.existsSync(yaml)) return null;
  const m = fs.readFileSync(yaml, 'utf8').match(/^\s*scaffold_script:\s*["']?([^"'\s#]+)/m);
  return m ? m[1] : null;
}

// Build one case's workspace and hash it: "<hash>", "none" or "!<why>".
export async function workspaceHash(pluginDir, name, withGitSetup = false, days = todays()) {
  const caseDir = path.join(pluginDir, 'evals', name);
  const script = scaffoldScript(caseDir);
  if (!script) return 'none';
  const ws = fs.mkdtempSync(path.join(os.tmpdir(), 'myspec-ws-'));
  try {
    // An isolated git config, so the maintainer's global settings (signing,
    // hooks, default branch) neither break the build nor change the hash.
    // Fixed dates give fixed commit ids: a fixture that commits a plan quoting
    // an earlier commit's id otherwise hashes differently on every build.
    const date = '2026-01-01T00:00:00Z';
    const env = { ...process.env, GIT_CONFIG_NOSYSTEM: '1', GIT_CONFIG_GLOBAL: os.devNull, GIT_AUTHOR_DATE: date, GIT_COMMITTER_DATE: date };
    try {
      const build = run('bash', [path.join(caseDir, script)], { cwd: ws, env, timeout: 120000, maxBuffer: 1 << 26 });
      build.child.stdin.end();
      await build;
    } catch (err) {
      const why = String(err.stderr ?? err.message).trim().split('\n').pop() || `exit ${err.code ?? err.signal}`;
      return `!${script} failed: ${why.slice(0, 120)}`;
    }
    const h = crypto.createHash('sha256');
    await filesHash(h, ws, days);
    await gitState(h, ws, days);
    if (withGitSetup) await gitSetup(h, ws);
    return h.digest('hex').slice(0, 16);
  } finally {
    await fs.promises.rm(ws, { recursive: true, force: true });
  }
}

// Eight fixtures at a time: one after the other took 178 s for 129 cases (#927).
export async function workspaceHashes(pluginDir, glob, withGitSetup = false) {
  const evals = path.join(pluginDir, 'evals');
  const re = glob ? globToRegExp(glob) : null;
  const names = [];
  for (const e of fs.readdirSync(evals, { withFileTypes: true }).sort((a, b) => a.name.localeCompare(b.name))) {
    if (!e.isDirectory() || e.name.startsWith('_') || e.name === 'results') continue;
    const d = path.join(evals, e.name);
    if (!fs.existsSync(path.join(d, 'prompt.md')) && !fs.existsSync(path.join(d, 'case.yaml'))) continue;
    if (re && !re.test(e.name)) continue;
    names.push(e.name);
  }
  const hashes = {};
  const queue = [...names];
  // Settled, not all: a throw must not leave the other fixtures running.
  const workers = await Promise.allSettled(Array.from({ length: 8 }, async () => {
    for (let n = queue.shift(); n; n = queue.shift()) hashes[n] = await workspaceHash(pluginDir, n, withGitSetup);
  }));
  const failed = workers.find((w) => w.status === 'rejected');
  if (failed) throw failed.reason;
  return Object.fromEntries(names.map((n) => [n, hashes[n]]));
}

async function main() {
  const argv = process.argv.slice(2);
  const opt = (n) => (argv.includes(n) ? argv[argv.indexOf(n) + 1] : undefined);
  const pluginDir = argv[0];
  const out = opt('--out');
  if (!pluginDir || pluginDir.startsWith('--') || !out) throw new Error('usage: workspaces.mjs <plugin-dir> --out <file> [--case <glob>] [--git-setup]');
  const hashes = await workspaceHashes(path.resolve(pluginDir), opt('--case'), argv.includes('--git-setup'));
  fs.mkdirSync(path.dirname(path.resolve(out)), { recursive: true });
  fs.writeFileSync(out, JSON.stringify(hashes, null, 2) + '\n');
}

if (process.argv[1] && fs.realpathSync(process.argv[1]) === fileURLToPath(import.meta.url)) {
  try {
    await main();
  } catch (err) {
    console.error(`workspaces: ${err.message}`);
    process.exit(2);
  }
}
