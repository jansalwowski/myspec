// hook-source: name the script behind a hook block whose transcript record
// names none. Claude Code records no command for a hook that denied a tool
// call, and for other hooks often only a label ("command hook 3"). The reason
// it records is text the script printed, so the registered script whose source
// holds that text is the one. No match, or two, names nothing.

import { readFileSync, existsSync, statSync } from 'node:fs'
import { isAbsolute, join } from 'node:path'
import { homedir } from 'node:os'

const MAX_SOURCE_BYTES = 256 * 1024
const MIN_CHUNK = 12

function readJson(path) {
  try { return JSON.parse(readFileSync(path, 'utf8')) } catch { return null }
}

// The text of the files a command names, with the command itself: a hook can
// be one line of shell in the settings.
function sourceOf(command, root) {
  const texts = [command]
  for (const word of command.match(/(?:"[^"]*"|'[^']*'|[^\s"';&|])+/g) ?? []) {
    const path = word.replace(/["']/g, '').replace(/\$\{?CLAUDE_PROJECT_DIR\}?/g, root).replace(/^~(?=\/)|\$\{?HOME\}?/g, homedir())
    if (!/[/.]/.test(path) || /[$*]/.test(path)) { continue }
    const file = isAbsolute(path) ? path : join(root, path)
    try {
      const st = statSync(file)
      if (st.isFile() && st.size <= MAX_SOURCE_BYTES) { texts.push(readFileSync(file, 'utf8')) }
    } catch { /* not a file */ }
  }
  return texts.join('\n')
}

// The hooks registered in the settings of the given checkouts and of the
// user. A plugin's own hooks are not read.
export function registeredHooks(roots, configDir) {
  const out = []
  const seen = new Set()
  const files = roots.flatMap((root) => ['settings.json', 'settings.local.json'].map((f) => [join(root, '.claude', f), root]))
  for (const [file, root] of [...files, [join(configDir, 'settings.json'), roots[0]]]) {
    if (seen.has(file) || !existsSync(file)) { continue }
    seen.add(file)
    const hooks = readJson(file)?.hooks
    if (!hooks || typeof hooks !== 'object') { continue }
    for (const [event, groups] of Object.entries(hooks)) {
      for (const g of Array.isArray(groups) ? groups : []) {
        for (const h of Array.isArray(g?.hooks) ? g.hooks : []) {
          if (typeof h?.command === 'string') { out.push({ event, command: h.command, source: sourceOf(h.command, root) }) }
        }
      }
    }
  }
  return out
}

// The fixed parts of a message: what is left between quoted values, paths,
// file names and numbers.
function chunks(message) {
  return String(message).split('\n').filter((l) => l.trim()).slice(0, 3)
    .flatMap((l) => l.split(/['"`(){}<>[\]:]|\S*\/\S*|\S+\.\w{1,5}(?=\s|$)|\b\d+\b/))
    .map((c) => c.trim()).filter((c) => c.length >= MIN_CHUNK)
}

// The command of the one registered hook that printed the message, or ''. A
// hook of the same event wins; the settings may have moved it to another event
// since. `nameOf` turns a command into its script's name: one script
// registered twice is one hook.
export function commandFor(message, event, hooks, nameOf) {
  const same = hooks.filter((h) => h.event === event)
  return matching(message, same, nameOf) || matching(message, hooks.filter((h) => h.event !== event), nameOf)
}

function matching(message, hooks, nameOf) {
  let best = 0
  let found = new Map()
  const parts = chunks(message)
  for (const h of hooks) {
    const length = parts.reduce((n, c) => (h.source.includes(c) ? Math.max(n, c.length) : n), 0)
    if (!length || length < best) { continue }
    if (length > best) { best = length; found = new Map() }
    found.set(nameOf(h.command), h.command)
  }
  return found.size === 1 ? [...found.values()][0] : ''
}
