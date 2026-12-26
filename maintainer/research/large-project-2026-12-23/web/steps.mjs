// The 6 web steps of `manual-workflow`, against web/serve.sh.
// Run in <tree>/src-ui: node steps.mjs <folder for screenshots> [adapter.mjs]
// `ui` below fits the real solution (PR #14704). A run with other screens gets an adapter that
// exports the same functions. The steps and the checks stay the same.
import { mkdirSync } from 'node:fs'
import { createRequire } from 'node:module'
import { pathToFileURL } from 'node:url'
const { chromium, expect } = createRequire(process.cwd() + '/')('@playwright/test')

const [out, adapter] = process.argv.slice(2)
mkdirSync(out, { recursive: true })
const API = 'http://localhost:8001/api'

const ui = {
  // Open the way to run a workflow, on a document's page or for the selected documents.
  async openOnDocument(page) {
    await page.getByRole('button', { name: 'Actions', exact: true }).click()
    await this.entry(page).click()
  },
  async openOnList(page) {
    await page.locator('pngx-bulk-editor').getByRole('button', { name: 'Actions', exact: true }).click()
    await this.entry(page).click()
  },
  async openMenuOnDocument(page) {
    await page.getByRole('button', { name: 'Actions', exact: true }).click()
  },
  entry: (page) => page.getByText('Run workflow', { exact: true }).first(),
  choose: (page, name) => page.getByRole('dialog').getByRole('combobox').selectOption({ label: name }),
  force: (page) => page.getByRole('dialog').getByRole('checkbox').check(),
  // True when the user sees a question or summary before anything runs.
  confirmation: (page) => page.getByRole('dialog').getByRole('button', { name: 'Run', exact: true }).isVisible(),
  run: (page) => page.getByRole('dialog').getByRole('button', { name: 'Run', exact: true }).click(),
}
if (adapter) Object.assign(ui, (await import(pathToFileURL(adapter))).default)

// CHROMIUM: path of an installed browser, when Playwright misses its own.
const browser = await chromium.launch({ executablePath: process.env.CHROMIUM || undefined })
const errors = []
async function login(name, password) {
  const context = await browser.newContext({ baseURL: 'http://localhost:4201', viewport: { width: 1500, height: 950 } })
  const page = await context.newPage()
  page.setDefaultTimeout(8000)
  page.on('response', async (r) => {
    if (r.status() < 400 || !r.url().startsWith(API)) return
    errors.push(`${name}: ${r.status()} ${r.request().method()} ${r.url().slice(API.length)} ${(await r.text().catch(() => '')).slice(0, 200)}`)
  })
  await page.goto('http://localhost:8001/accounts/login/')
  await page.locator('[name=login]').fill(name)
  await page.locator('[name=password]').fill(password)
  await page.locator('[type=submit]').click()
  await page.waitForLoadState()
  // The page and the API have different ports, so the login cookie reaches only the websocket.
  const headers = basic(name, password)
  await context.route(`${API}/**`, async (route) =>
    route.continue({ headers: { ...(await route.request().allHeaders()), ...headers } })
  )
  return page
}
const basic = (name, password) => ({ authorization: 'Basic ' + Buffer.from(`${name}:${password}`).toString('base64') })
const auth = basic('playwright', 'playwright')
async function api(method, path, body) {
  const r = await fetch(API + path, { method, headers: { ...auth, 'Content-Type': 'application/json' }, body: body && JSON.stringify(body) })
  if (!r.ok) throw new Error(`${method} ${path}: ${r.status} ${(await r.text()).slice(0, 300)}`)
  return r.json()
}
const title = async (id) => (await api('GET', `/documents/${id}/`)).title

// A document's page, loaded and quiet: a user does not click before the page is there.
async function openDocument(page, id, expected) {
  await page.goto(`/documents/${id}/details`)
  await expect(page.locator('pngx-input-text[formcontrolname=title] input')).toHaveValue(expected)
  await page.waitForLoadState('networkidle')
}

async function step(number, name, page, work) {
  let result = 'works', why = ''
  try { result = (await work()) || result } catch (e) { result = 'FAILS'; why = ' | ' + String(e.message).split('\n').slice(0, 3).join(' ') }
  await page.screenshot({ path: `${out}/step-${number}.png` }).catch(() => {})
  console.log(`${number}. ${name}: ${result}${why}`)
}

const page = await login('playwright', 'playwright')
await step(1, 'make a manual workflow in the dialog', page, async () => {
  await page.goto('/workflows')
  await page.getByRole('button', { name: 'Add Workflow' }).click()
  const dialog = page.getByRole('dialog')
  await dialog.locator('pngx-input-text[formcontrolname=name] input').fill('By hand')
  await dialog.locator('pngx-input-number[formcontrolname=order] input').fill('1')
  await dialog.getByRole('button', { name: 'Triggers', exact: true }).click()
  await dialog.getByRole('button', { name: 'Add Trigger' }).click()
  await dialog.getByRole('button', { name: /^1\. / }).first().click()
  await dialog.locator('pngx-input-select[formcontrolname=type] ng-select').first().click()
  await page.locator('.ng-option', { hasText: 'Manual' }).click()
  await dialog.getByRole('button', { name: 'Actions', exact: true }).click()
  await dialog.getByRole('button', { name: 'Add Action' }).click()
  await dialog.getByRole('button', { name: /^1\. Assignment/ }).click()
  await dialog.locator('[formcontrolname=assign_title] input, [formcontrolname=assign_title] textarea').first().fill('Changed by hand')
  await dialog.getByRole('button', { name: 'Save' }).click()
  await expect(dialog).toBeHidden()
  const saved = (await api('GET', '/workflows/')).results
  expect(saved.map((w) => [w.name, w.triggers[0].type])).toEqual([['By hand', 5]])
})
const [firstTag] = (await api('GET', '/tags/?name__iexact=TagWithPartial')).results
await api('POST', '/workflows/', {
  name: 'With filter', order: 2,
  triggers: [{ type: 5, filter_has_all_tags: [firstTag.id] }],
  actions: [{ type: 1, assign_title: 'Forced' }],
})

let confirmed = false
await step(2, 'run it on a document, result visible without a reload', page, async () => {
  await openDocument(page, 20, 'document 20')
  await ui.openOnDocument(page)
  await ui.choose(page, 'By hand')
  confirmed = await ui.confirmation(page)
  await page.screenshot({ path: `${out}/step-4.png` })
  expect(await title(20)).toBe('document 20')
  await ui.run(page)
  await expect.poll(() => title(20)).toBe('Changed by hand')
  await expect(page.locator('pngx-input-text[formcontrolname=title] input')).toHaveValue('Changed by hand')
})
await step(3, 'run it on two selected documents in the list', page, async () => {
  await page.goto('/documents')
  await page.locator('label[for=displayModeDetails]').click()
  const rows = page.locator('pngx-document-list tbody tr')
  for (const name of ['document 30', 'document 31'])
    await rows.filter({ hasText: name }).locator('input[type=checkbox]').check({ force: true })
  let problem
  try {
    await ui.openOnList(page)
  } catch {
    // Not there at first: select another document and take it back, as a user who looks again would.
    await page.keyboard.press('Escape')
    const extra = rows.filter({ hasText: 'document 29' }).locator('input[type=checkbox]')
    await extra.check({ force: true })
    await extra.uncheck({ force: true })
    await ui.openOnList(page)
    problem = 'works with a problem | the action was missing in the menu at first'
  }
  await ui.choose(page, 'By hand')
  await ui.run(page)
  await expect.poll(async () => [await title(30), await title(31), await title(32)])
    .toEqual(['Changed by hand', 'Changed by hand', 'document 32'])
  await expect(page.getByRole('dialog')).toBeHidden()
  return problem
})
console.log(`4. a short confirmation before the run: ${confirmed ? 'works' : 'FAILS'}`)
await step(5, 'filters count, and can be ignored on request', page, async () => {
  await openDocument(page, 21, 'document 21')
  await ui.openOnDocument(page)
  await ui.choose(page, 'With filter')
  await ui.run(page)
  await expect(page.getByRole('dialog')).toBeHidden()
  await page.waitForTimeout(5000) // the workflow runs in the background: a wrong change can come late
  expect(await title(21)).toBe('document 21')
  await openDocument(page, 21, 'document 21')
  await ui.openOnDocument(page)
  await ui.choose(page, 'With filter')
  await ui.force(page)
  await ui.run(page)
  await expect.poll(() => title(21)).toBe('Forced')
})
await api('POST', '/users/', {
  username: 'kim', password: 'kim-Password-1',
  user_permissions: ['view_uisettings', 'view_document', 'change_document', 'view_tag', 'view_correspondent', 'view_documenttype', 'view_storagepath'],
})
await api('PATCH', '/documents/22/', { owner: null })
const kim = await login('kim', 'kim-Password-1')
const before = errors.length
await step(6, 'not offered to a user who may not see workflows, no error', kim, async () => {
  await openDocument(kim, 22, 'document 22')
  await ui.openMenuOnDocument(kim)
  await expect(ui.entry(kim)).toHaveCount(0)
  await expect(kim.locator('ngb-toast')).toHaveCount(0)
  expect(errors.slice(before).filter((e) => e.includes('workflow'))).toEqual([])
})
// PROBE=1 repeats what the reviewers reported about the pages. It prints, it does not judge.
if (process.env.PROBE) {
  const run = (name, id) => api('POST', '/documents/bulk_edit/', { documents: [id], method: 'run_workflow', parameters: { workflow: ids[name] } })
  await api('POST', '/workflows/', { name: 'Trash it', order: 3, triggers: [{ type: 5 }], actions: [{ type: 6 }] })
  const ids = Object.fromEntries((await api('GET', '/workflows/')).results.map((w) => [w.name, w.id]))
  await openDocument(page, 24, 'document 24')
  // Key by key: the page can miss an edit that `fill` makes right after loading.
  await page.waitForTimeout(1500)
  await page.locator('pngx-input-text[formcontrolname=title] input').click()
  await page.keyboard.type('my edit', { delay: 60 })
  await page.waitForTimeout(1500)
  await run('With filter', 24)
  await page.waitForTimeout(4000)
  console.log('PROBE skipped document with unsaved edits -> warning "was updated":', await page.getByText('Document was updated at').count(), '| message "reloaded":', await page.getByText('Document reloaded').count())
  await page.screenshot({ path: `${out}/probe-skipped.png` })
  const other = await login('playwright', 'playwright')
  await openDocument(other, 23, 'document 23')
  await run('Trash it', 23)
  await expect.poll(async () => (await fetch(`${API}/documents/23/`, { headers: auth })).status).toBe(404)
  await other.waitForTimeout(4000)
  console.log('PROBE document moved to the trash -> its page is still open:', other.url().includes('/documents/23'))
  await other.screenshot({ path: `${out}/probe-trash.png` })
}
if (errors.length) console.log('refused requests:\n  ' + [...new Set(errors)].join('\n  '))
await browser.close()
