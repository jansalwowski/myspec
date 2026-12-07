// aidir-render.mjs
// The one rule for rendering a framework document into a project. `init` and
// `update` copy a document through the CLI below; setup-doctor and
// pin-reconcile import renderAiDir to compare an installed copy with the
// plugin's. Rendering by hand drifts from this rule (issue #464).
//
//   `${aiDir}`   -> the project's aiDir value
//   `$${aiDir}`  -> a literal `${aiDir}`, for a document that has to show the
//                   placeholder itself (rules/paths.md)
//
// Usage:
//   node "${CLAUDE_PLUGIN_ROOT}"/lib/aidir-render.mjs <source> [--root <project>]
//     prints <source> rendered with the project's aiDir (cwd by default)
//   node "${CLAUDE_PLUGIN_ROOT}"/lib/aidir-render.mjs install aidir|rules [--root <project>]
//     writes init's tree in one call (#611): `aidir` is scaffolding/ plus every
//     unconditional manifest `files` entry and the empty .gitkeep dirs, `rules`
//     every unconditional `rules` entry. An existing file is kept. Prints one
//     `wrote <path>` or `kept <path>` line per file.
//   import { renderAiDir } from './aidir-render.mjs'
//
// Exit 2 on a usage error or an unreadable source.

import { existsSync, mkdirSync, readdirSync, readFileSync, realpathSync, writeFileSync } from 'node:fs';
import { dirname, join, relative } from 'node:path';
import { fileURLToPath } from 'node:url';

const PLACEHOLDER = /\$?\$\{aiDir\}/g;

export function renderAiDir(text, aiDir) {
  return text.replace(PLACEHOLDER, (match) => (match.length === '${aiDir}'.length ? aiDir : '${aiDir}'));
}

const PLUGIN = join(dirname(fileURLToPath(import.meta.url)), '..');
const GITKEEP_DIRS = ['memory/sessions/archive', 'ideas/processed', 'conventions', 'decisions', 'plans'];

// Every file under dir, skipping dotfiles (a stray .DS_Store in a checkout).
function walk(dir) {
  return readdirSync(dir, { withFileTypes: true })
    .filter((e) => !e.name.startsWith('.'))
    .flatMap((e) => (e.isDirectory() ? walk(join(dir, e.name)) : [join(dir, e.name)]));
}

// [source or null, project-relative dest] pairs; null writes an empty file.
async function installPairs(target, aiDir) {
  const { resolveKey } = await import('./manifest-keys.mjs');
  const manifest = JSON.parse(readFileSync(join(PLUGIN, 'framework-files/manifest.json'), 'utf8'));
  const unconditional = (block) => Object.entries(manifest[block] || {}).filter(([, v]) => !v.when).map(([k]) => k);
  if (target === 'rules') {
    return unconditional('rules').map((k) => [join(PLUGIN, 'framework-files/rules', k), resolveKey(manifest, `rules/${k}`, aiDir).dest]);
  }
  const scaffolding = join(PLUGIN, 'scaffolding');
  return [
    ...walk(scaffolding).map((f) => [f, `${aiDir}/${relative(scaffolding, f)}`]),
    ...unconditional('files').map((k) => [join(PLUGIN, 'framework-files', k), resolveKey(manifest, k, aiDir).dest]),
    ...GITKEEP_DIRS.map((d) => [null, `${aiDir}/${d}/.gitkeep`]),
  ];
}

async function install(target, root) {
  if (target !== 'aidir' && target !== 'rules') {
    process.stderr.write('usage: aidir-render.mjs install aidir|rules [--root <project>]\n');
    return 2;
  }
  const { aiDirFor } = await import('./memory-files.mjs');
  const aiDir = aiDirFor(root);
  for (const [source, dest] of await installPairs(target, aiDir)) {
    const path = join(root, dest);
    if (existsSync(path)) { process.stdout.write(`kept ${dest}\n`); continue; }
    mkdirSync(dirname(path), { recursive: true });
    writeFileSync(path, source === null ? '' : renderAiDir(readFileSync(source, 'utf8'), aiDir));
    process.stdout.write(`wrote ${dest}\n`);
  }
  return 0;
}

// The CLI alone reads settings, so an importer of renderAiDir loads nothing
// else.
async function main(argv) {
  const positional = [];
  let root = process.cwd();
  for (let i = 0; i < argv.length; i += 1) {
    if (argv[i] === '--root' && i + 1 < argv.length) {
      root = argv[i + 1];
      i += 1;
    } else if (positional.length < (positional[0] === 'install' ? 2 : 1) && !argv[i].startsWith('--')) {
      positional.push(argv[i]);
    } else {
      process.stderr.write(`aidir-render: unexpected argument ${argv[i]}\n`);
      return 2;
    }
  }
  const source = positional[0] ?? null;
  if (source === 'install') {
    return install(positional[1], root);
  }
  if (source === null) {
    process.stderr.write('usage: aidir-render.mjs <source> [--root <project>]\n       aidir-render.mjs install aidir|rules [--root <project>]\n');
    return 2;
  }
  let text;
  try { text = readFileSync(source, 'utf8'); } catch (e) { process.stderr.write(`aidir-render: ${e.message}\n`); return 2; }
  const { aiDirFor } = await import('./memory-files.mjs');
  process.stdout.write(renderAiDir(text, aiDirFor(root)));
  return 0;
}

// import.meta.url is the realpath; argv[1] keeps any symlink on the way.
function invokedDirectly() {
  if (!process.argv[1]) { return false; }
  try { return realpathSync(process.argv[1]) === fileURLToPath(import.meta.url); } catch { return false; }
}

if (invokedDirectly()) {
  process.exitCode = await main(process.argv.slice(2));
}
