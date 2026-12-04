// SPL-7228 (owner HUM-10, t1 6731a275, msgs fa73f592 + b255805e: "there
// should be the "jump to lane" option in the right click menu of the topics
// which will open the lanes view with the lane of the topic selected ( if it
// exists )"). Real browser, mock tenant, desktop 1440, the operator admin's
// mock (spool.mock.operator_admin) so the mock answers the fleet's lanes:
//
//   J1 lane     a #lobby topic card on the mock lanes' topic (5e7b15c9...,
//               lane c-085@box-a), right-clicked: "Jump to lane" follows
//               Open and is usable; a click opens Monitoring -> Lanes at
//               ?lane=c-085@box-a with that row selected
//   J2 no lane  the lobby topic bbbb... (no lane works on it), right-clicked:
//               the entry is listed, disabled, its reason "No lane for this
//               topic"; a click leaves the page where it is
//
//   BASE_URL=<generated bundle> node tests/e2e/topic-menu-jump-lane.test.mjs
import { createRequire } from 'node:module'
import { pathToFileURL } from 'node:url'
import { startServer } from './lib/server.mjs'
import { CHROME_LAUNCH_ARGS } from './lib/viewport.mjs'
import { TOKENS_MOCK_OPERATOR_KEY } from '../../src/utils/monitoring-tokens.mjs'
import { LANES_MOCK_TOPIC } from '../../src/utils/monitoring-lanes.mjs'

const NAV = Number(process.env.NAV_TIMEOUT ?? 90000)
/* the mock lobby's own topic card (no lane works on it) */
const NO_LANE_CARD = '22222222-2222-4222-8222-222222222222'
/* a #lobby topic card on the mock lanes' topic, added through spool.mock.extra-messages */
const LANE_CARD = 'c7228c72-28c7-4228-8c72-28c7228c7228'
const LANE = 'c-085@box-a'
const CLAIMS = { hum: 'HUM-1', email: 'member@example.com', name: 'FirstName LastName', t: 't1' }
const EXTRA = [{ msg_id: LANE_CARD, task_id: LANES_MOCK_TOPIC, ts: '2026-12-03T18:50:00Z', from: 'HUM-1', from_box: 'box-wui', to: '@channel', kind: 'note', body: 'A topic with a lane', channel: 'lobby', is_parent: 1 }]
const ITEM = '[data-testid=msg-menu-jump-lane]'
const card = (id) => `.spool-main article.msg[data-msg-id="${id}"]`

const results = []
function check(name, pass, ev) {
  results.push({ name, ok: Boolean(pass) })
  console.log(`  ${pass ? 'OK  ' : 'FAIL'} ${name}${pass || ev === undefined ? '' : ' ' + JSON.stringify(ev)}`)
}

async function launch() {
  const require = createRequire(import.meta.url)
  const href = pathToFileURL(require.resolve('puppeteer-core')).href
  const mod = await import(href)
  const puppeteer = mod.default ?? mod
  return puppeteer.launch({
    executablePath: process.env.CHROME_PATH || '/usr/bin/google-chrome',
    headless: true,
    defaultViewport: null,
    args: CHROME_LAUNCH_ARGS,
  })
}

const sleep = (ms) => new Promise((r) => setTimeout(r, ms))
async function until(p, fn, ms = 10000, arg) {
  const t0 = Date.now()
  while (Date.now() - t0 < ms) {
    if (await p.evaluate(fn, arg).catch(() => false)) return true
    await sleep(150)
  }
  return false
}

/** A tab signed in to the mock as the operator admin, #lobby open with the extra card. */
async function openLobby(browser, base) {
  const ctx = await browser.createBrowserContext()
  const p = await ctx.newPage()
  await p.setViewport({ width: 1440, height: 900 })
  await p.evaluateOnNewDocument((claims, extra, opKey) => {
    window.__errs = []
    window.addEventListener('error', (e) => window.__errs.push(String(e.message || '')))
    try {
      localStorage.setItem('spool.mock.session', JSON.stringify(claims))
      localStorage.setItem('spool.mock.extra-messages', JSON.stringify(extra))
      localStorage.setItem(opKey, '1')
    } catch { /* about:blank */ }
  }, CLAIMS, EXTRA, TOKENS_MOCK_OPERATOR_KEY)
  await p.goto(`${base}/`, { waitUntil: 'load', timeout: NAV })
  await p.waitForSelector('[data-testid=sidebar-rail]', { timeout: NAV })
  await p.evaluate(async () => {
    await document.querySelector('#__nuxt').__vue_app__.config.globalProperties.$router.push('/lobby')
  })
  return { p, ctx }
}

/** Right-click a middle card; the menu's items as `<testid>[:off]`, once Jump to lane has left 'loading'. */
async function rightClickMenu(p, sel) {
  await p.waitForSelector(sel, { timeout: 15000 })
  for (let i = 0; i < 2; i++) {
    await p.click(sel, { button: 'right' })
    const settled = await until(p, (item) => {
      const el = document.querySelector(item)
      return Boolean(el) && !/Loading/.test(el.getAttribute('title') || '')
    }, 10000, ITEM)
    if (settled) break
    await p.keyboard.press('Escape')
  }
  return p.evaluate(() => [...document.querySelectorAll('[data-testid=msg-menu] [role=menuitem]')]
    .map((e) => e.getAttribute('data-testid') + (e.getAttribute('aria-disabled') === 'true' ? ':off' : '')))
}

const server = await startServer()
const browser = await launch()
let code = 0
try {
  /* ---- J1: a topic with a lane ------------------------------------------- */
  const a = await openLobby(browser, server.base)
  const items = await rightClickMenu(a.p, card(LANE_CARD))
  check('J1 the topic menu lists Jump to lane right after Open, usable',
    items.includes('msg-menu-jump-lane') && items.indexOf('msg-menu-jump-lane') === items.indexOf('msg-menu-open') + 1, items)
  await a.p.click(ITEM)
  const landed = await until(a.p, (lane) => location.pathname.endsWith('/monitoring/lanes') && new URLSearchParams(location.search).get('lane') === lane, 15000, LANE)
  const where = await a.p.evaluate(() => location.pathname + location.search)
  check('J1 Jump to lane opens Monitoring -> Lanes at ?lane=c-085@box-a', landed, where)
  const selected = await until(a.p, (lane) => {
    const row = document.querySelector(`[data-test=lanes-row][data-lane="${lane}"]`)
    return row?.getAttribute('data-selected') === '1' && row.getAttribute('aria-current') === 'true'
  }, 15000, LANE)
  const marked = await a.p.evaluate(() => [...document.querySelectorAll('[data-test=lanes-row][data-selected="1"]')].map((r) => r.getAttribute('data-lane')))
  check("J1 the topic's lane row is the one row selected", selected && marked.length === 1, marked)
  const errsA = (await a.p.evaluate(() => window.__errs || [])).filter((e) => !/dynamically imported module/.test(e))
  check('J1 no window error', errsA.length === 0, errsA)
  await a.ctx.close()

  /* ---- J2: a topic with no lane ------------------------------------------ */
  const b = await openLobby(browser, server.base)
  const none = await rightClickMenu(b.p, card(NO_LANE_CARD))
  check('J2 the topic menu lists Jump to lane, disabled', none.includes('msg-menu-jump-lane:off'), none)
  const why = await b.p.evaluate((sel) => document.querySelector(sel)?.getAttribute('title') || '', ITEM)
  check('J2 its reason reads "No lane for this topic"', why === 'No lane for this topic', why)
  const before = await b.p.evaluate(() => location.pathname + location.search)
  await b.p.evaluate((sel) => document.querySelector(sel)?.click(), ITEM)
  await sleep(800)
  const after = await b.p.evaluate(() => location.pathname + location.search)
  const stillOpen = await b.p.evaluate((sel) => Boolean(document.querySelector(sel)), ITEM)
  check('J2 a click on it goes nowhere and keeps the menu open', after === before && stillOpen, { before, after, stillOpen })
  const errsB = (await b.p.evaluate(() => window.__errs || [])).filter((e) => !/dynamically imported module/.test(e))
  check('J2 no window error', errsB.length === 0, errsB)
  await b.ctx.close()
} catch (e) {
  console.error(e)
  code = 1
} finally {
  await browser.close()
  await server.stop()
}
const failed = results.filter((r) => !r.ok)
console.log(`\ntopic-menu-jump-lane: ${results.length - failed.length}/${results.length} passed`)
if (failed.length || code) process.exit(1)
