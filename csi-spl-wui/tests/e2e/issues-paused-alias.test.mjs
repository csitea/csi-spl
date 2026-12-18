// SPL-7681 (owner 2026-12-17: "THE ISSUES GETS A STATUS PAUSED"; rdb 0401):
// paused is a status of its own, no longer onhold's alias (SPL-6895). In a
// real browser, mock bundle, 1440:
//
//   1  /issues?status=paused lists the row seeded paused only, and
//      /issues?status=onhold the row seeded onhold only; the address keeps
//      paused. CONTROL: status=wip lists the other row only
//   2  the paused row shows 04-paused, the held row 06-on-hold
//   3  a row's right-click menu has Pause / set on-hold; it sets onhold
//   4  Lanes: a row's right-click menu has the same item, usable on a lane with
//      an open issue, disabled with the reason on a lane with none
//   5  no page errors
//
//   BASE_URL=<generated mock bundle> pnpm run test:e2e issues-paused-alias
import { createRequire } from 'node:module'
import { pathToFileURL } from 'node:url'
import { startServer } from './lib/server.mjs'
import { CHROME_LAUNCH_ARGS } from './lib/viewport.mjs'
import { TOKENS_MOCK_OPERATOR_KEY } from '../../src/utils/monitoring-tokens.mjs'
import { LANES_MOCK_KEY } from '../../src/utils/monitoring-lanes.mjs'

const NAV_TIMEOUT = Number(process.env.NAV_TIMEOUT ?? 60000)
const results = []
const ok = (name, pass, ev) => {
  results.push({ name, ok: pass })
  console.log(`  ${pass ? 'OK  ' : 'FAIL'} ${name}${ev === undefined || pass ? '' : ' ' + JSON.stringify(ev)}`)
}

async function launch() {
  const require = createRequire(import.meta.url)
  for (const spec of [process.env.PUPPETEER_CORE, 'puppeteer-core'].filter(Boolean)) {
    try {
      const href = spec.startsWith('/') ? pathToFileURL(spec).href : pathToFileURL(require.resolve(spec)).href
      const mod = await import(href)
      const puppeteer = mod.default ?? mod
      return puppeteer.launch({ executablePath: process.env.CHROME_PATH || '/usr/bin/google-chrome', headless: true, defaultViewport: { width: 1440, height: 900 }, args: CHROME_LAUNCH_ARGS })
    } catch { /* try the next spec */ }
  }
  throw new Error('puppeteer-core not resolvable: set PUPPETEER_CORE')
}

const SESSION = JSON.stringify({ hum: 'HUM-1', name: 'FirstName LastName', email: 'member@example.com', t: 'mock' })
const DUE = JSON.stringify([
  { title: 'Held on purpose', status: 'onhold', mine: true },
  { title: 'Seeded as paused', status: 'paused', mine: true },
  { title: 'Still running', status: 'wip', mine: true },
])
const SEED = { 'spool.mock.session': SESSION, 'spool.mock.issues-due': DUE, [TOKENS_MOCK_OPERATOR_KEY]: '1', [LANES_MOCK_KEY]: '1' }
const ROW = '[data-test=issues-row]'

async function open(browser, path, errors) {
  const ctx = await browser.createBrowserContext()
  const p = await ctx.newPage()
  p.on('pageerror', (e) => errors.push(String(e && e.message).slice(0, 200)))
  await p.evaluateOnNewDocument((s) => {
    try { for (const [k, v] of Object.entries(s)) localStorage.setItem(k, v) } catch { /* about:blank */ }
  }, SEED)
  await p.goto(server.base + path, { waitUntil: 'networkidle2', timeout: NAV_TIMEOUT })
  return { p, ctx }
}
/* the rows once the list has settled on the same keys twice */
async function rows(p) {
  await p.waitForSelector(ROW, { timeout: 15000 }).catch(() => null)
  let last = ''
  for (let i = 0; i < 40; i++) {
    const now = (await p.$$eval(ROW, (els) => els.map((e) => e.getAttribute('data-key')).sort())).join()
    if (now && now === last) return now.split(',')
    last = now
    await new Promise((r) => setTimeout(r, 150))
  }
  return last ? last.split(',') : []
}
async function rightClick(p, selector) {
  const box = await p.$eval(selector, (el) => { const b = el.getBoundingClientRect(); return { x: b.x + Math.min(40, b.width / 2), y: b.y + b.height / 2 } })
  await p.mouse.click(box.x, box.y, { button: 'right' })
}

const server = await startServer()
const browser = await launch()
const errors = []
try {
  const held = await open(browser, '/issues?status=onhold&view=list', errors)
  const onhold = await rows(held.p)
  const paused = await open(browser, '/issues?status=paused&view=list', errors)
  const pausedRows = await rows(paused.p)
  const addr = new URL(paused.p.url()).searchParams.get('status')
  ok('1 status=paused lists the paused row only, status=onhold the held row only; the address keeps paused',
    onhold.length === 1 && pausedRows.length === 1 && pausedRows[0] !== onhold[0] && addr === 'paused', { onhold, pausedRows, addr })
  const wip = await open(browser, '/issues?status=wip&view=list', errors)
  const running = await rows(wip.p)
  ok('1 CONTROL status=wip lists the running row only', running.length >= 1 && !running.some((k) => onhold.includes(k) || pausedRows.includes(k)), { running, onhold, pausedRows })

  const code = async (s) => s.p.$$eval(`${ROW} [data-test=issues-row-status] .issues-status-code`, (els) => els.map((e) => e.textContent.trim()))
  const heldCodes = await code(held)
  const pausedCodes = await code(paused)
  ok('2 the paused row shows 04-paused, the held row 06-on-hold', pausedCodes.join() === '04-paused' && heldCodes.join() === '06-on-hold', { pausedCodes, heldCodes })

  /* the unfiltered list: under status=wip a held row leaves the list */
  const key = running[0]
  const all = await open(browser, '/issues?view=list', errors)
  await rows(all.p)
  await rightClick(all.p, `${ROW}[data-key="${key}"]`)
  await all.p.waitForSelector('[data-test=issues-ctxmenu-hold]', { visible: true, timeout: 5000 }).catch(() => null)
  const label = await all.p.$eval('[data-test=issues-ctxmenu-hold]', (el) => el.textContent.trim()).catch(() => '')
  await all.p.click('[data-test=issues-ctxmenu-hold]').catch(() => null)
  const set = await all.p.waitForFunction((k) => document.querySelector(`[data-test=issues-row][data-key="${k}"] [data-test=issues-row-status]`)?.getAttribute('data-status') === 'onhold', { timeout: 8000 }, key).then(() => true, () => false)
  ok('3 the row menu offers Pause / set on-hold and it sets onhold', label === 'Pause / set on-hold' && set, { label, set })

  const lanes = await open(browser, '/monitoring/lanes', errors)
  await lanes.p.waitForSelector('[data-test=lanes-row][data-agent="c-085"]', { timeout: 15000 }).catch(() => null)
  const title = await lanes.p.$eval('[data-test=lanes-row][data-agent="c-085"] [data-test=lanes-issue-link]', (el) => el.getAttribute('title')).catch(() => '')
  await rightClick(lanes.p, '[data-test=lanes-row][data-agent="c-085"]')
  await lanes.p.waitForSelector('[data-test=lanes-ctxmenu-hold]', { visible: true, timeout: 5000 }).catch(() => null)
  const usable = await lanes.p.$eval('[data-test=lanes-ctxmenu-hold]', (el) => ({ text: el.textContent.trim(), off: el.getAttribute('aria-disabled') })).catch(() => null)
  await lanes.p.keyboard.press('Escape')
  await lanes.p.waitForFunction(() => !document.querySelector('[data-test=lanes-ctxmenu]'), { timeout: 5000 }).catch(() => null)
  await rightClick(lanes.p, '[data-test=lanes-row][data-agent="m-039"]')
  await lanes.p.waitForSelector('[data-test=lanes-ctxmenu-hold]', { visible: true, timeout: 5000 }).catch(() => null)
  const locked = await lanes.p.$eval('[data-test=lanes-ctxmenu-hold]', (el) => ({ off: el.getAttribute('aria-disabled'), why: el.getAttribute('title') })).catch(() => null)
  ok('4 a lane row menu: Pause / set on-hold, usable on a lane with an open issue, locked with the reason on one with none; issue titles are status labels',
    usable?.text === 'Pause / set on-hold' && usable.off === null && locked?.off === 'true' && locked.why === 'This lane has no open issue to set on-hold' && title === '03-wip',
    { usable, locked, title })

  for (const s of [held, paused, wip, all, lanes]) await s.ctx.close()
  const mine = errors.filter((e) => !/Failed to fetch dynamically imported module/.test(e))
  ok('5 no page errors', mine.length === 0, mine)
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
