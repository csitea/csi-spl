// SPL-7512 (owner HUM-10, t1 05778bc9, msg fd12bdaa): "the meta column should
// be also grid ediable in the grid view". Seeds a two-item document through
// the mock hub, opens it as ?view=grid, clicks the Meta cell of row 1, types
// two lines and presses Enter; then checks the hub's grid read carries the
// attrs (the op reached the mock), the view is remounted (Outline, then Grid)
// and the cell shows the lines read back. A second edit changes one line and
// removes the other, Escape leaves an edit unsaved, and emptying the cell
// drops every key, and a "constructor" line does not lose the edit. RED on a
// read-only Meta cell (no input opens).
//
//   BASE_URL=<generated bundle> node tests/e2e/qto-grid-meta-edit.test.mjs
import { createRequire } from 'node:module'
import { pathToFileURL } from 'node:url'
import { startServer } from './lib/server.mjs'
import { CHROME_LAUNCH_ARGS } from './lib/viewport.mjs'

const NAV_TIMEOUT = Number(process.env.NAV_TIMEOUT ?? 60000)
const STEP = 10000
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
        defaultViewport: { width: 1280, height: 800 },
        args: CHROME_LAUNCH_ARGS,
      })
    } catch { /* next */ }
  }
  throw new Error('puppeteer-core not resolvable: set PUPPETEER_CORE')
}

const ROW1 = '[data-test=ws-grid-row][data-outline="1"]'
const CELL = `${ROW1} [data-test=ws-grid-meta]`
const INPUT = `${ROW1} [data-test=ws-grid-input-meta]`

/** the doc's items' attrs as the mock hub holds them, by title */
const stored = (p, doc) => p.evaluate(async (doc) => {
  const r = await window.__wsDocTreeCall('GET', `/${doc}/grid`)
  return Object.fromEntries(r.items.map((it) => [it.title, it.attrs]))
}, doc)

/** row 1's meta cell text once it equals want; the text either way */
async function cellIs(p, want) {
  await p.waitForFunction((sel, want) => document.querySelector(sel)?.textContent?.trim() === want,
    { timeout: STEP }, CELL, want).catch(() => null)
  return p.evaluate((sel) => document.querySelector(sel)?.textContent?.trim() ?? null, CELL)
}

/** open row 1's meta cell, replace its text with lines, end with key */
async function editMeta(p, lines, key = 'Enter') {
  await p.click(CELL)
  const open = await p.waitForSelector(INPUT, { visible: true, timeout: STEP }).then(() => true).catch(() => false)
  if (!open) return false
  await p.evaluate((sel) => document.querySelector(sel)?.select(), INPUT)
  await p.keyboard.press('Backspace')
  for (const [i, l] of lines.entries()) {
    if (i) {
      await p.keyboard.down('Shift')
      await p.keyboard.press('Enter')
      await p.keyboard.up('Shift')
    }
    await p.keyboard.type(l)
  }
  await p.keyboard.press(key)
  await p.waitForFunction((sel) => !document.querySelector(sel), { timeout: STEP }, INPUT).catch(() => null)
  return true
}

async function menuPick(p, id) {
  await p.waitForFunction(() => !document.querySelector('[data-test=ws-doc-file-menu]'), { timeout: STEP }).catch(() => null)
  await p.click('[data-test=ws-doc-file-btn]').catch(() => null)
  const sel = `[data-test=ws-doc-file-menu-${id}]`
  await p.waitForSelector(sel, { visible: true, timeout: STEP }).catch(() => null)
  await p.click(sel).catch(() => null)
}

/** Outline, then Grid: the grid view remounts and reads the doc from the hub */
async function remount(p) {
  await menuPick(p, 'view_doc')
  await p.waitForFunction(() => !document.querySelector('[data-test=ws-grid-view]'), { timeout: STEP }).catch(() => null)
  await menuPick(p, 'view_grid')
  await p.waitForSelector(ROW1, { visible: true, timeout: STEP }).catch(() => null)
}

async function run(browser, base) {
  const p = await browser.newPage()
  await p.goto(base + '/workspace/docs', { waitUntil: 'networkidle2', timeout: NAV_TIMEOUT })
  await p.waitForFunction(() => typeof window.__wsDocTreeCall === 'function', { timeout: NAV_TIMEOUT })
  const doc = await p.evaluate(async () => {
    const call = window.__wsDocTreeCall
    const d = await call('POST', '', { title: 'Meta grid' })
    let rev = d.rev
    let ord = 0
    for (const title of ['Invoice', 'Receipt']) {
      const r = await call('POST', `/${d.id}/items`, { rev, anchor: d.root, where: 'child', ord: ++ord, title, body: '' })
      rev = r.rev
    }
    return d.id
  })
  await p.goto(base + `/workspace/docs?doc=${doc}&view=grid`, { waitUntil: 'networkidle2', timeout: NAV_TIMEOUT })
  await p.waitForSelector(ROW1, { visible: true, timeout: STEP }).catch(() => null)

  const opened = await editMeta(p, ['category:travel', 'status: open'])
  ok('a click on an empty Meta cell opens its editor', opened)
  const s1 = await stored(p, doc)
  ok('Enter saves the lines as the item\'s attrs (the hub op)', JSON.stringify(s1.Invoice) === '{"category":"travel","status":"open"}'
    && JSON.stringify(s1.Receipt) === '{}', s1)
  await remount(p)
  const shown1 = await cellIs(p, 'category: travel\nstatus: open')
  ok('after a remount the cell shows them read back', shown1 === 'category: travel\nstatus: open', shown1)

  await editMeta(p, ['status: paid'])
  const s2 = await stored(p, doc)
  ok('a changed line is set and a removed line dropped', JSON.stringify(s2.Invoice) === '{"status":"paid"}', s2)

  await editMeta(p, ['status: lost'], 'Escape')
  const s3 = await stored(p, doc)
  const shown3 = await cellIs(p, 'status: paid')
  ok('Escape leaves the cell unsaved', JSON.stringify(s3.Invoice) === '{"status":"paid"}' && shown3 === 'status: paid', { s3, shown3 })

  await editMeta(p, [])
  const s4 = await stored(p, doc)
  await remount(p)
  const shown4 = await cellIs(p, '')
  ok('an emptied cell removes the meta', JSON.stringify(s4.Invoice) === '{}' && shown4 === '', { s4, shown4 })

  // R7 W1: a line named like an Object.prototype member ("constructor") must
  // not throw and silently drop the whole edit (RED on 71a91a1bda: {}).
  await editMeta(p, ['status: done', 'constructor'])
  const s5 = await stored(p, doc)
  const err5 = await p.$('[data-test=ws-docs-error]').then((e) => !!e)
  ok('a "constructor" line keeps the rest of the edit', JSON.stringify(s5.Invoice) === '{"status":"done"}' && !err5, { s5, err5 })
  await p.close()
}

const server = await startServer()
const browser = await launch()
try {
  await run(browser, server.base)
} finally {
  await browser.close()
  await server.stop()
}

const failed = results.filter((r) => !r.ok).length
console.log(failed ? `qto-grid-meta-edit: ${failed} FAILED` : `qto-grid-meta-edit: all ${results.length} passed`)
process.exit(failed ? 1 : 0)
