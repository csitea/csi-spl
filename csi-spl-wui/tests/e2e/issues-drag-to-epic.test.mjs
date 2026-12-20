// SPL-8738 (owner HUM-10, t1 4fc6ac7a msg 17ef396e): "I should be able to just
// drag and drop issues form the right pane in the issues to the left epics
// pane". An issue row, in the list view and in the status view, drags onto an
// epic row of the Epics panel: the row highlights, the drop sets the issue's
// epic (read back from the row's epic tag, the panel count and the epic's own
// list), and a drop on the epic it already has does nothing.
//
//   pnpm run test:e2e issues-drag-to-epic
//   BASE_URL=<generated bundle> pnpm run test:e2e issues-drag-to-epic
import { mkdtempSync } from 'node:fs'
import { tmpdir } from 'node:os'
import { join } from 'node:path'
import { createRequire } from 'node:module'
import { pathToFileURL } from 'node:url'
import { startServer } from './lib/server.mjs'
import { CHROME_LAUNCH_ARGS } from './lib/viewport.mjs'

const NAV_TIMEOUT = Number(process.env.NAV_TIMEOUT ?? 60000)
const results = []
const ok = (name, pass, ev) => {
  results.push({ name, ok: pass })
  console.log(`  ${pass ? 'OK  ' : 'FAIL'} ${name}${ev === undefined ? '' : ' ' + JSON.stringify(ev)}`)
}

async function launch() {
  const require = createRequire(import.meta.url)
  for (const spec of [process.env.PUPPETEER_CORE, 'puppeteer-core'].filter(Boolean)) {
    try {
      const href = spec.startsWith('/') ? pathToFileURL(spec).href : pathToFileURL(require.resolve(spec)).href
      const mod = await import(href)
      const puppeteer = mod.default ?? mod
      return puppeteer.launch({
        executablePath: process.env.CHROME_PATH || '/usr/bin/google-chrome',
        headless: true,
        defaultViewport: { width: 1400, height: 900 },
        args: CHROME_LAUNCH_ARGS,
      })
    } catch { /* next */ }
  }
  throw new Error('puppeteer-core not resolvable: set PUPPETEER_CORE')
}

const EPIC = '[data-testid=sidebar-epic][data-key="SPL-1"]'
const row = (k) => `[data-test=issues-row][data-key="${k}"]`
const epicCount = (p) => p.$eval(`${EPIC} [data-testid=sidebar-epic-count]`, (el) => el.textContent.trim())
const rowEpic = (p, k) => p.$eval(row(k), (el) => el.querySelector('[data-test=issues-row-epic]')?.textContent.trim() || '')

/* the page's and the panel's own drag handlers, a real DataTransfer; what the
   epic row showed while the issue hovered it, and whether it took the drop */
function dragToEpic(p, key) {
  return p.evaluate((from, to) => {
    const src = document.querySelector(from)
    const dst = document.querySelector(to)
    if (!src || !dst) return { missing: true }
    const dt = new DataTransfer()
    const draggable = src.getAttribute('draggable')
    src.dispatchEvent(new DragEvent('dragstart', { bubbles: true, cancelable: true, dataTransfer: dt }))
    const over = new DragEvent('dragover', { bubbles: true, cancelable: true, dataTransfer: dt })
    dst.dispatchEvent(over)
    return new Promise((resolve) => requestAnimationFrame(() => {
      const highlight = dst.getAttribute('data-drop') === 'true'
      const drop = new DragEvent('drop', { bubbles: true, cancelable: true, dataTransfer: dt })
      dst.dispatchEvent(drop)
      src.dispatchEvent(new DragEvent('dragend', { bubbles: true, cancelable: true, dataTransfer: dt }))
      resolve({ draggable, accepted: over.defaultPrevented, highlight, dropped: drop.defaultPrevented })
    }))
  }, row(key), EPIC)
}

const shot = process.env.SHOT_DIR || mkdtempSync(join(tmpdir(), 'spl-e2e-'))
const server = await startServer()
const browser = await launch()
try {
  const p = await browser.newPage()
  const errors = []
  p.on('pageerror', (e) => errors.push(String(e && e.message)))
  // a signed-in mock tenant: epic SPL-1 and two issues with no epic (SPL-2, SPL-3)
  await p.evaluateOnNewDocument(() => {
    try {
      localStorage.setItem('spool.mock.session', JSON.stringify({ hum: 'HUM-1', email: 'dev@example.com', name: 'FirstName LastName', t: 't1' }))
      localStorage.setItem('spool.mock.issues-seed', '2')
    } catch { /* private mode */ }
  })
  await p.goto(server.base + '/issues', { waitUntil: 'networkidle2', timeout: NAV_TIMEOUT })
  await p.waitForSelector('[data-test=issues-page]', { visible: true, timeout: NAV_TIMEOUT })
  await p.waitForSelector(EPIC, { visible: true, timeout: 5000 })
  await p.waitForSelector(row('SPL-3'), { visible: true, timeout: 5000 })
  const count0 = await epicCount(p)

  // 1) the list view (the default): drag SPL-2 onto epic SPL-1
  const d1 = await dragToEpic(p, 'SPL-2')
  ok('1 in the list view an issue row drags; the epic row highlights and takes the drop', d1.draggable === 'true' && d1.accepted && d1.highlight && d1.dropped, d1)
  await p.waitForFunction((sel) => document.querySelector(sel)?.querySelector('[data-test=issues-row-epic]'), { timeout: 5000 }, row('SPL-2')).catch(() => {})
  await p.waitForFunction((sel, was) => document.querySelector(sel)?.textContent.trim() !== was, { timeout: 5000 }, `${EPIC} [data-testid=sidebar-epic-count]`, count0).catch(() => {})
  const e1 = { epic: await rowEpic(p, 'SPL-2'), count0, count: await epicCount(p), highlightLeft: await p.$eval(EPIC, (el) => el.getAttribute('data-drop')) }
  await p.screenshot({ path: `${shot}/SPL-8738-drag-to-epic-list.png` }).catch(() => {})
  ok('2 the issue joined the epic: its row names the epic, the panel count grew by one, no highlight left',
    e1.epic === 'random' && e1.count0 === '0/0' && e1.count === '0/1' && e1.highlightLeft === null, e1)

  // 3) a drop on the epic it already has is a no-op: no highlight, not taken
  const d3 = await dragToEpic(p, 'SPL-2')
  ok('3 a drop on the epic it already has does nothing', !d3.accepted && !d3.highlight && !d3.dropped && (await epicCount(p)) === '0/1', d3)

  // 4) the status view: SPL-3 drags onto the epic too
  await p.click('[data-test=issues-view][data-value="status"]')
  await p.waitForSelector('[data-test=issues-group-h]', { visible: true, timeout: 5000 })
  const d4 = await dragToEpic(p, 'SPL-3')
  await p.waitForFunction((sel) => document.querySelector(sel)?.textContent.trim() === '0/2', { timeout: 5000 }, `${EPIC} [data-testid=sidebar-epic-count]`).catch(() => {})
  const e4 = { ...d4, epic: await rowEpic(p, 'SPL-3'), count: await epicCount(p) }
  ok('4 in the status view an issue row drops on the epic and joins it', d4.draggable === 'true' && d4.dropped && e4.epic === 'random' && e4.count === '0/2', e4)

  // 5) read the epic back from the hub: the epic's own list holds both issues
  await p.click(EPIC)
  await p.waitForFunction(() => /[?&]epic=SPL-1/.test(location.search), { timeout: 5000 }).catch(() => {})
  await p.waitForFunction((a, b) => document.querySelector(a) && document.querySelector(b), { timeout: 5000 }, row('SPL-2'), row('SPL-3')).catch(() => {})
  const listed = await p.$$eval('[data-test=issues-row]', (els) => els.map((e) => e.getAttribute('data-key')))
  ok('5 the epic\'s list (?epic=SPL-1) holds the two dropped issues', listed.includes('SPL-2') && listed.includes('SPL-3'), listed)

  const mine = errors.filter((e) => !/Failed to fetch dynamically imported module/.test(e))
  ok('6 no page errors', mine.length === 0, mine)
} finally {
  await browser.close()
  await server.stop()
}

const failed = results.filter((r) => !r.ok)
console.log(`\n${results.length - failed.length}/${results.length} passed`)
if (failed.length) {
  console.log(failed.map((r) => r.name).join('\n'))
  process.exit(1)
}
