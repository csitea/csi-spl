// Spec 107 E6, T086 (owner Q33 = A): the Working hours dialog and the hours
// panel name the workspace the hours go to - the session's active one, since
// GET / PUT /v1/me/hours carry no workspace and the hub books to the active
// one. In a REAL browser against the mock bundle, a member of two workspaces.
//
//   1  desktop, workspace B active: the panel says "Hours go to Workspace B"
//   2  the day's Working hours dialog says the same, data-workspace = t2
//   3  CONTROL: the same member with workspace A active reads Workspace A in
//      both: the name follows the active workspace, it is not fixed text
//   4  412x915 phone: the dialog's line is there, no sideways scroll
//
// Red on the tree before T086: neither line exists (steps 1..4 fail).
//
// Run:
//   BASE_URL=<generated mock bundle> pnpm run test:e2e hours-workspace
import { createRequire } from 'node:module'
import { pathToFileURL } from 'node:url'
import { E2E_TODAY, pinClock } from './lib/clock.mjs'
import { startServer } from './lib/server.mjs'
import { CHROME_LAUNCH_ARGS, applyViewport, setPageViewport } from './lib/viewport.mjs'
import { calAddDays, calWeekStart } from '../../src/utils/calendar-year.mjs'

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
        defaultViewport: null,
        args: CHROME_LAUNCH_ARGS,
      })
    } catch { /* try the next spec */ }
  }
  throw new Error('puppeteer-core not resolvable: set PUPPETEER_CORE')
}

const LINE = (d) => `[data-test=calendar-hours-line][data-day="${d}"]`
const until = (p, fn, arg, ms) => p.waitForFunction(fn, { timeout: ms }, arg).then(() => true, () => false)
const lastWed = calAddDays(calWeekStart(E2E_TODAY), -5)
const TENANTS = [{ tenant_id: 't1', display_name: 'Workspace A' }, { tenant_id: 't2', display_name: 'Workspace B' }]

/** a fresh page on last week, signed in as a member of A and B with `active` the active workspace */
async function open(browser, vp, active) {
  const ctx = await browser.createBrowserContext()
  const p = await ctx.newPage()
  const errors = []
  p.on('pageerror', (e) => errors.push(String(e && e.message).slice(0, 200)))
  await p.evaluateOnNewDocument((s) => {
    try {
      localStorage.setItem('spool.mock.session', JSON.stringify({ hum: 'HUM-1', name: 'Admin', email: 'admin@example.com', t: s.active, active_tenant: s.active, tenants: s.tenants }))
    } catch { /* about:blank */ }
  }, { active, tenants: TENANTS })
  await pinClock(p)
  await setPageViewport(p, vp)
  await p.goto(`${server.base}/calendar?d=${lastWed}`, { waitUntil: 'networkidle2', timeout: NAV_TIMEOUT })
  await applyViewport(p, vp)
  await until(p, (d) => Boolean(document.querySelector(`[data-test=calendar-hours-line][data-day="${d}"]`)), lastWed, 15000)
  return { p, ctx, errors }
}

const named = (p, sel) => p.waitForSelector(sel, { visible: true, timeout: 10000 })
  .then((el) => el.evaluate((e) => ({ text: e.textContent.trim(), id: e.getAttribute('data-workspace') })))
  .catch(() => null)

async function dialogName(p) {
  await p.click(LINE(lastWed))
  return named(p, '[data-test=hours-day] [data-test=hours-day-workspace]')
}

const server = await startServer()
const browser = await launch()
try {
  /* ---- 1, 2 workspace B active ---- */
  const b = await open(browser, { width: 1440, height: 900 }, 't2')
  const panelB = await named(b.p, '[data-test=hours-panel] [data-test=hours-panel-workspace]')
  ok('1 the hours panel says "Hours go to Workspace B"', panelB?.text === 'Hours go to Workspace B' && panelB.id === 't2', panelB)
  const dlgB = await dialogName(b.p)
  ok('2 the Working hours dialog says "Hours go to Workspace B"', dlgB?.text === 'Hours go to Workspace B' && dlgB.id === 't2', dlgB)
  ok('1, 2: no unexpected page errors', b.errors.length === 0, b.errors)
  await b.ctx.close()

  /* ---- 3 CONTROL: workspace A active ---- */
  const a = await open(browser, { width: 1440, height: 900 }, 't1')
  const panelA = await named(a.p, '[data-test=hours-panel] [data-test=hours-panel-workspace]')
  const dlgA = await dialogName(a.p)
  ok('3 CONTROL: with A active both read "Hours go to Workspace A"',
    panelA?.text === 'Hours go to Workspace A' && panelA.id === 't1' && dlgA?.text === 'Hours go to Workspace A' && dlgA.id === 't1', { panelA, dlgA })
  await a.ctx.close()

  /* ---- 4 phone ---- */
  const ph = await open(browser, { width: 412, height: 915, isMobile: true, hasTouch: true }, 't2')
  const dlgPh = await dialogName(ph.p)
  const wide = await ph.p.evaluate(() => document.documentElement.scrollWidth - document.documentElement.clientWidth)
  ok('4 412x915: the dialog names Workspace B, no sideways scroll', dlgPh?.text === 'Hours go to Workspace B' && wide <= 1, { dlgPh, wide })
  await ph.ctx.close()
} finally {
  await browser.close()
  await server.stop()
}

const failed = results.filter((r) => !r.ok)
console.log(`\nhours-workspace: ${results.length - failed.length}/${results.length} passed`)
if (failed.length) process.exit(1)
