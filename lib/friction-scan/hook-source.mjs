// hook-source: name the script behind a hook block whose transcript record
// names none. Claude Code records no command for a hook that denied a tool
// call, and for other hooks often only a label ("command hook 3"). The reason
// it records is text the script printed, so the registered script whose source
// holds that text is the one. No match, or two, names nothing.

import { readFileSync, existsSync, statSync } from 'node:fs'
import { isAbsolute, join } from 'node:path'
import { homedir } from 'node:os'

const MAX_SOURCE_BYTES = 256 * 1024
// How much of the message's fixed text a script must hold to be the one that
// printed it. Hooks share phrases such as "is not allowed".
const MIN_COVER = 0.8
const MIN_MATCH = 20
const MAX_LINE = 600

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

// The fixed parts of a message's first line: what is left between quoted
// values, paths, file names and numbers, by sentence: a script often puts two
// variables side by side. The lines below it are often the
// output of another tool. The line is cut first: the split is slow on a long
// one without spaces.
function chunks(message) {
  const line = String(message).split('\n').find((l) => l.trim()) ?? ''
  return line.slice(0, MAX_LINE).split(/['"`(){}<>[\]:]|\S*\/\S*|\S+\.\w{1,5}(?=\s|$)|\b\d+\b|(?<=[.!?])\s+/)
    .map((c) => c.trim()).filter((c) => c.length >= 3)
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
  const size = (list) => list.reduce((n, c) => n + c.length, 0)
  for (const h of hooks) {
    const length = size(parts.filter((c) => h.source.includes(c)))
    if (length < MIN_MATCH || length < size(parts) * MIN_COVER || length < best) { continue }
    if (length > best) { best = length; found = new Map() }
    found.set(nameOf(h.command), h.command)
  }
  return found.size === 1 ? [...found.values()][0] : ''
}
