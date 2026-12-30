// SPL-9548 (spec 039): on a phone the Create button of a new issue does not
// move when the form's lazy Discussions block arrives. The block stood above
// Create, so its script, landing after the form was on screen, pushed Create
// down under the finger: the tap hit the block's heading, no issue was
// created and nothing said so.
//
// At 390 px and 360 px, light and dark, touch, with the block's script held:
//   1 the script is asked for, held, and the form stands without the block
//   2 the script let go, the block shows and Create's top is the same (1 px)
//   3 a tap where Create stood before the block came creates the issue
//   4 the block is below everything else in the form, so it pushes nothing
//   5 no page errors
// At both widths, with the block's script failing to load:
//   6 the page does not reload, the form keeps the typed title
//   7 Create creates the issue
// CONTROL: origin/master before SPL-9548 fails 2, 3 and 4 (the block above
// Create), 6 and 7 (the failed script reloaded the page, the form was gone).
//
//   BASE_URL=<generated bundle> pnpm run test:e2e issue-create-steady-phone
//   SHOT_DIR=<dir> ... keeps the screenshots there
import { mkdtempSync } from 'node:fs'
import { tmpdir } from 'node:os'
import { join } from 'node:path'
import puppeteer from 'puppeteer-core'
import { startServer } from './lib/server.mjs'
import { CHROME_LAUNCH_ARGS, setPageViewport, applyViewport } from './lib/viewport.mjs'

const NAV_TIMEOUT = Number(process.env.NAV_TIMEOUT ?? 60000)
const shot = process.env.SHOT_DIR || mkdtempSync(join(tmpdir(), 'spl-e2e-'))
const CREATE = '[data-test=issues-create]'
const BLOCK = '[data-test=issues-detail] [data-test=issue-discussions]'
/* only the block's own script holds this name; a build that folds the block
   into another script leaves nothing to hold, and check 1 fails */
const MARK = 'issue-discussion-input'
const results = []
const ok = (name, pass, ev) => {
  results.push({ name, ok: pass })
  console.log(`  ${pass ? 'OK  ' : 'FAIL'} ${name}${ev === undefined ? '' : ' ' + JSON.stringify(ev)}`)
}
/* true or false: only for a wait whose answer is part of a check */
const wait = (p, fn, ...args) => p.waitForFunction(fn, { timeout: 8000 }, ...args).then(() => true, () => false)

const bodies = new Map()
const isBlockScript = (url) => {
  if (!bodies.has(url)) bodies.set(url, fetch(url).then((r) => r.text()).then((s) => s.includes(MARK)))
  return bodies.get(url)
}

/* onBlock(request) gets the block's script; every other request goes on */
async function newIssueForm(browser, base, { width, theme, title, onBlock }) {
  const vp = { width, height: 844, isMobile: true, hasTouch: true }
  const p = await (await browser.createBrowserContext()).newPage()
  await setPageViewport(p, vp)
  const errors = []
  p.on('pageerror', (e) => errors.push(String(e && e.message)))
  await p.evaluateOnNewDocument((t) => {
    try {
      localStorage.setItem('spool.mock.session', JSON.stringify({ hum: 'HUM-1', email: 'dev@example.com', name: 'FirstName LastName', t: 't1' }))
      localStorage.setItem('spool-theme', t)
    } catch { /* private mode */ }
  }, theme)
  await p.setRequestInterception(true)
  p.on('request', async (r) => {
    const mine = r.resourceType() === 'script' && r.url().startsWith(base) && await isBlockScript(r.url())
    await (mine ? onBlock(r) : r.continue())
  })
  const res = await p.goto(base + '/issues', { waitUntil: 'networkidle2', timeout: NAV_TIMEOUT })
  if (!res?.ok()) throw new Error(`GET /issues answered ${res ? res.status() : 'nothing'}`)
  await applyViewport(p, vp)
  await (await p.waitForSelector('[data-test=issues-new]', { visible: true, timeout: NAV_TIMEOUT })).tap()
  await p.waitForSelector('[data-test=issues-detail-title]', { visible: true, timeout: 5000 })
  await p.type('[data-test=issues-new-attr_context]', 'why')
  await p.type('[data-test=issues-detail-title]', title)
  return { p, errors }
}
const topOf = (p) => p.$eval(CREATE, (el) => el.getBoundingClientRect().top)
const created = (p, title) => wait(p, (name) => {
  const key = document.querySelector('[data-test=issues-detail-key]')?.textContent.trim()
  return Boolean(key && new URL(location.href).searchParams.get('issue') === key
    && document.querySelector('[data-test=issues-detail-title]')?.value === name)
}, title)

async function steadyCase(browser, base, width, theme) {
  const at = `${width} ${theme}`
  const title = `Steady ${at}`
  let arrived
  const held = new Promise((resolve) => { arrived = resolve })
  const { p, errors } = await newIssueForm(browser, base, { width, theme, title, onBlock: arrived })
  const script = await Promise.race([held, new Promise((resolve) => { setTimeout(resolve, 8000) })])
  /* everything else the form asked for is in: one request, the held one, is left */
  await p.waitForNetworkIdle({ concurrency: 1, idleTime: 500, timeout: 8000 })
  ok(`1 ${at}: the block's script is held and the form stands without the block`, Boolean(script) && !(await p.$(BLOCK)))
  if (!script) return
  const spot = await p.$eval(CREATE, (el) => { const r = el.getBoundingClientRect(); return { x: r.left + r.width / 2, y: r.top + r.height / 2, top: r.top, bottom: r.bottom, vh: innerHeight } })
  await script.continue()
  const shown = await wait(p, (sel) => document.querySelector(sel)?.getBoundingClientRect().height > 0, BLOCK)
  await p.waitForNetworkIdle({ idleTime: 500, timeout: 8000 })
  const after = await topOf(p)
  await p.screenshot({ path: `${shot}/spl-9548-${width}-${theme}.png` })
  ok(`2 ${at}: the block arrives and Create stays where it was`, shown && Math.abs(after - spot.top) <= 1, { shown, before: spot.top, after })
  const below = await p.evaluate((sel) => {
    const block = document.querySelector(sel)
    const rest = [...document.querySelectorAll('[data-test=issues-create], [data-test=issues-props]')]
    return Boolean(block) && rest.length === 2 && rest.every((el) => el.getBoundingClientRect().bottom <= block.getBoundingClientRect().top)
  }, BLOCK)
  await p.touchscreen.tap(spot.x, spot.y)
  ok(`3 ${at}: a tap where Create stood before the block came creates the issue`, spot.bottom <= spot.vh && await created(p, title), { y: spot.y })
  ok(`4 ${at}: the block is below Create and the properties`, below)
  ok(`5 ${at}: no page errors`, errors.length === 0, errors)
  await p.close()
}

async function failedCase(browser, base, width) {
  const title = `Failed ${width}`
  let formOpen = true
  let refused = 0
  /* refused while the form is open only: the opened issue has its own copy of
     the block, whose failure still reloads the page, and the mock's issues do
     not outlive a reload */
  const { p } = await newIssueForm(browser, base, { width, theme: 'light', title, onBlock: (r) => {
    if (!formOpen) return r.continue()
    refused++
    return r.abort()
  } })
  await p.waitForNetworkIdle({ idleTime: 500, timeout: 8000 })
  const kept = await p.evaluate(() => document.querySelector('[data-test=issues-detail-title]')?.value)
  const block = await p.$(BLOCK)
  ok(`6 ${width}: the block's script fails to load, the form stays with its title`, refused > 0 && !block && kept === title, { refused, kept })
  formOpen = false
  await (await p.waitForSelector(CREATE, { visible: true, timeout: 5000 })).tap()
  ok(`7 ${width}: and Create creates the issue`, await created(p, title))
  await p.close()
}

const server = await startServer()
const browser = await puppeteer.launch({ executablePath: process.env.CHROME_PATH || '/usr/bin/google-chrome', headless: true, args: CHROME_LAUNCH_ARGS })
const guard = (name, run) => run.catch((e) => ok(`${name} ran to its end`, false, String(e && e.message).slice(0, 200)))
try {
  /* each case has its own storage and page: a width's three run side by side */
  for (const width of [390, 360]) {
    await Promise.all([
      ...['light', 'dark'].map((theme) => guard(`steady ${width} ${theme}`, steadyCase(browser, server.base, width, theme))),
      guard(`failed ${width}`, failedCase(browser, server.base, width)),
    ])
  }
} finally {
  await browser.close()
  await server.stop()
}
const failed = results.filter((r) => !r.ok)
console.log(`\n${results.length - failed.length}/${results.length} passed (shots: ${shot})`)
process.exit(failed.length ? 1 : 0)
