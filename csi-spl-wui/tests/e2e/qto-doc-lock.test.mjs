// SPL-9823 (owner HUM-10, t1 82af69da, poll 2b119609: "locked to you"): a
// person locks one of their Qto documents to themselves and lifts the lock
// again, on the mock tenant (its -doctree-mock.ts plays the hub's PUT
// /v1/workspace/doctree/{doc}/lock, the tree's `restricted` and the head's
// `restricted_to_human`):
// - 1440 px: the tree row's right-click menu offers "Lock to me"; the dialog
//   says in one line what it does; confirmed, the row and the title line show
//   the lock sign (with its screen-reader text) and the head is locked; the
//   file menu then offers "Unlock" (no "Lock to me"), and Unlock clears both
//   signs and the head;
// - 390 px: the file menu's entry and the dialog are inside the viewport, no
//   sideways scroll; locked, the title line and the phone's list row show the
//   sign; Unlock clears it.
// Control (commit body): with WorkspaceDocView not drawing the sign, the
// title-line checks FAIL; on origin/master there is no lock entry, so the
// first check FAILS. The rule for a folder's page, no docs.write and an
// act-as session is tests/unit/doc-lock.test.mjs's.
//
//   BASE_URL=<generated bundle> node tests/e2e/qto-doc-lock.test.mjs
import { createRequire } from 'node:module'
import { pathToFileURL } from 'node:url'
import { startServer } from './lib/server.mjs'
import { CHROME_LAUNCH_ARGS } from './lib/viewport.mjs'

const NAV_TIMEOUT = Number(process.env.NAV_TIMEOUT ?? 60000)
const STEP = 15000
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
        defaultViewport: { width: 1440, height: 900 },
        args: CHROME_LAUNCH_ARGS,
      })
    } catch { /* next */ }
  }
  throw new Error('puppeteer-core not resolvable: set PUPPETEER_CORE')
}

const hub = (p, m, x, b) => p.evaluate((m, x, b) => window.__wsDocTreeCall(m, x, b), m, x, b)

async function nav(p, url) {
  const resp = await p.goto(url, { waitUntil: 'networkidle2', timeout: NAV_TIMEOUT })
  if (!resp || !resp.ok()) throw new Error(`navigation to ${url} failed: ${resp ? resp.status() : 'no response'}`)
}

/** one document at the top with one section */
async function seed(p) {
  await nav(p, server.base + '/workspace/docs')
  await p.waitForFunction(() => typeof window.__wsDocTreeCall === 'function', { timeout: NAV_TIMEOUT })
  const d = await hub(p, 'POST', '', { title: 'E2E lock me' })
  const h = await hub(p, 'GET', '/' + d.id)
  await hub(p, 'POST', `/${d.id}/items`, { rev: h.rev, anchor: h.root, where: 'child', ord: 0, title: 'Balance', body: 'Mine only.' })
  return d.id
}

async function openDoc(p, id) {
  await nav(p, `${server.base}/workspace/docs?doc=${id}&view=doc`)
  await p.waitForSelector('[data-test=ws-doc-row]', { visible: true, timeout: STEP })
}

/** the open file menu's entry ids */
async function fileMenu(p) {
  await p.click('[data-test=ws-doc-file-btn]')
  await p.waitForSelector('[data-testid=ws-doc-file-menu-print]', { visible: true, timeout: STEP })
  return p.$$eval('[data-testid^=ws-doc-file-menu-]', (els) => els.map((e) => e.getAttribute('data-testid').replace('ws-doc-file-menu-', '')))
}

/** the dialog's line, then Lock in it; the dialog closes */
async function confirmLock(p) {
  await p.waitForSelector('[data-test=ws-doc-lock-note]', { visible: true, timeout: STEP })
  const note = await p.$eval('[data-test=ws-doc-lock-note]', (n) => n.textContent.trim())
  const fit = await p.evaluate(() => {
    const r = document.querySelector('[data-test=ws-doc-lock-confirm]').getBoundingClientRect()
    return { left: r.left, right: r.right, vw: window.innerWidth, scroll: document.documentElement.scrollWidth }
  })
  await p.click('[data-test=ws-doc-lock-confirm]')
  await p.waitForSelector('[data-test=ws-doc-lock-dialog]', { hidden: true, timeout: STEP })
  return { note, fit }
}

/** the title line's sign and its screen-reader name */
const titleSign = (p) => p.evaluate(() => document.querySelector('[data-test=ws-doc-lock-sign]')?.getAttribute('aria-label') ?? '')
const fits = (f) => f.left >= 0 && f.right <= f.vw && f.scroll <= f.vw

async function desktop(p, id) {
  await openDoc(p, id)
  const row = `[data-test=ws-docs-tree] [data-test=file-tree-row][data-key="d:${id}"]`
  await p.waitForSelector(row, { visible: true, timeout: STEP })
  await p.click(row, { button: 'right' })
  await p.waitForSelector('[data-testid=qto-doc-menu-delete]', { visible: true, timeout: STEP })
  const items = await p.$$eval('[data-testid^=qto-doc-menu-]', (els) => els.map((e) => e.getAttribute('data-testid').replace('qto-doc-menu-', '')))
  ok('1440: the tree row menu offers Lock to me, not Unlock', items.includes('lock') && !items.includes('unlock'), items)
  await p.click('[data-testid=qto-doc-menu-lock]')
  const c = await confirmLock(p)
  ok('1440: the dialog says nobody else, no admin and no agent reads it', /admin/.test(c.note) && /agent/.test(c.note), c.note)
  await p.waitForSelector(`${row} [data-test=file-tree-badge]`, { visible: true, timeout: STEP })
  const sr = await p.$eval(`${row} [data-test=file-tree-badge] .sr-only`, (n) => n.textContent.trim())
  ok('1440: the tree row shows the lock sign with its screen-reader text', sr === 'Locked to you', sr)
  ok('1440: the title line shows the lock sign', (await titleSign(p)) === 'Locked to you')
  ok('1440: the head is locked', (await hub(p, 'GET', '/' + id)).restricted_to_human !== '')
  const menu = await fileMenu(p)
  ok('1440: the file menu now offers Unlock, not Lock to me', menu.includes('unlock') && !menu.includes('lock'), menu)
  await p.click('[data-testid=ws-doc-file-menu-unlock]')
  await p.waitForSelector(`${row} [data-test=file-tree-badge]`, { hidden: true, timeout: STEP })
  ok('1440: unlocked, the title sign is gone', (await titleSign(p)) === '')
  ok('1440: unlocked, the head is open', (await hub(p, 'GET', '/' + id)).restricted_to_human === '')
}

async function phone(p, id) {
  await p.setViewport({ width: 390, height: 844, isMobile: true, hasTouch: true })
  await openDoc(p, id)
  const menu = await fileMenu(p)
  const entry = await p.$eval('[data-testid=ws-doc-file-menu-lock]', (e) => {
    const r = e.getBoundingClientRect()
    return { left: r.left, right: r.right, vw: window.innerWidth, scroll: document.documentElement.scrollWidth }
  }).catch(() => null)
  ok('390: the file menu offers Lock to me inside the viewport, no sideways scroll', menu.includes('lock') && entry && fits(entry), { menu, entry })
  await p.click('[data-testid=ws-doc-file-menu-lock]')
  const c = await confirmLock(p)
  ok('390: the dialog and its Lock fit, no sideways scroll', fits(c.fit), c.fit)
  await p.waitForSelector('[data-test=ws-doc-lock-sign]', { visible: true, timeout: STEP })
  ok('390: the title line shows the lock sign', (await titleSign(p)) === 'Locked to you')
  await nav(p, server.base + '/workspace/docs')
  const row = `[data-test=ws-docs-body] [data-test=file-tree-row][data-key="d:${id}"]`
  await p.waitForSelector(row, { visible: true, timeout: STEP })
  ok("390: the phone's list row shows the lock sign", Boolean(await p.$(`${row} [data-test=file-tree-badge]`)))
  await openDoc(p, id)
  await fileMenu(p)
  await p.click('[data-testid=ws-doc-file-menu-unlock]')
  await p.waitForSelector('[data-test=ws-doc-lock-sign]', { hidden: true, timeout: STEP })
  ok('390: unlocked, the sign is gone and the head is open', (await hub(p, 'GET', '/' + id)).restricted_to_human === '')
}

const server = await startServer()
const browser = await launch()
try {
  const p = await browser.newPage()
  p.on('pageerror', (e) => ok('no page error', false, { error: String(e) }))
  const id = await seed(p)
  await desktop(p, id)
  await phone(p, id)
  await p.close()
} catch (e) {
  ok('the test ran to its end', false, { error: String(e?.message ?? e) })
} finally {
  await browser.close()
  await server.stop()
}

const failed = results.filter((r) => !r.ok).length
console.log(failed ? `qto-doc-lock: ${failed} FAILED` : `qto-doc-lock: all ${results.length} passed`)
process.exit(failed ? 1 : 0)
