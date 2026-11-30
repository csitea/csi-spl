// Spec 071 7.8 "click to render" + 8.8.1 "WUI summary + refresh" (SPL-6239
// row T15; owner HUM-10, t1 78f0138c, msg cfc8ec2b: "the means to see the
// RAM and disk utilization rates on the boxes within 10s of a click on a
// refresh button"; poll 1a89fe8b answer 1: B, measured again on Refresh
// "even if it takes 30-60 s"). The mock hub answers POST
// /v1/tenant/box-stats/refresh with mockBoxRefresh (mock-data.mjs): box-desk
// fresh (CPU 12.5%, 16 of 32 GiB RAM), box-a and box-b never; the opt-in
// spool.mock.box-refresh plays the wait (delay_ms) and a silent box-desk
// (stale).
//
//   R1 with tenant.settings: the Refresh button on the table's header
//   R2 while the refresh runs: the button is disabled, busy, and says htop,
//      df and du are being measured, up to 45 s
//   R3 the fresh row is in the table within 10 s of the click, in place:
//      CPU 12.5%, RAM 16 GiB / 32 GiB (50%), a seconds age, no State mark;
//      a never box reads "No current sample yet." in its State; the button
//      is free again and shows when the last refresh ended
//   R4 a silent box: its old row stays (CPU 23.4%, never blank) with the
//      stale mark
//   R5 without tenant.settings (audit.read only): the readings, no button
//   R6 at 375 px: the button works and the page never scrolls sideways
//
// Red control: drop the stale branch of mergeBoxRefresh (box-resources.mjs,
// keep only `fresh` states): R4 fails (no stale mark).
//
// Run:
//   BASE_URL=<generated bundle> pnpm run test:e2e box-refresh
// The test drives Chrome through puppeteer-core, as every e2e here does
// (spec 7.8 says Playwright; the suite has none).
import { createRequire } from 'node:module'
import { pathToFileURL } from 'node:url'
import { startServer } from './lib/server.mjs'
import { CHROME_LAUNCH_ARGS, applyViewport, setPageViewport } from './lib/viewport.mjs'

const NAV_TIMEOUT = Number(process.env.NAV_TIMEOUT ?? 60000)
const DELAY_MS = 1500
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

/** One row's visible cells, its state and the button's state. */
const readRow = (p, box) => p.evaluate((id) => {
  const tr = document.querySelector(`[data-test=box-summary-row][data-box="${id}"]`)
  const cells = {}
  for (const td of tr ? tr.querySelectorAll('td') : []) {
    if (getComputedStyle(td).display !== 'none') cells[td.getAttribute('data-col')] = (td.textContent || '').trim()
  }
  return { cells, state: tr ? tr.getAttribute('data-state') || '' : null, stateText: (tr?.querySelector('td[data-col=state]')?.textContent || '').trim() }
}, box)

const readButton = (p) => p.evaluate(() => {
  const b = document.querySelector('[data-test=box-refresh]')
  if (!b) return null
  return {
    disabled: b.disabled,
    busy: b.getAttribute('data-busy'),
    inHead: Boolean(b.closest('[data-test=box-summary] .bst__head')),
    text: (b.textContent || '').trim(),
    last: (document.querySelector('[data-test=box-refresh-last]')?.textContent || '').trim(),
  }
})

const noXScroll = (p) => p.evaluate(() => document.scrollingElement.scrollWidth <= window.innerWidth + 1)

async function open(vp, { me = null, knob = null } = {}) {
  const p = await browser.newPage()
  const errors = []
  p.on('pageerror', (e) => errors.push(String(e && e.message || e)))
  await setPageViewport(p, vp)
  await p.evaluateOnNewDocument((m, k) => {
    try {
      if (m) localStorage.setItem('spool.mock.me', JSON.stringify(m)); else localStorage.removeItem('spool.mock.me')
      if (k) localStorage.setItem('spool.mock.box-refresh', JSON.stringify(k)); else localStorage.removeItem('spool.mock.box-refresh')
    } catch { /* private mode */ }
  }, me, knob)
  await p.goto(server.base + '/monitoring/boxes', { waitUntil: 'networkidle2', timeout: NAV_TIMEOUT })
  await applyViewport(p, vp)
  await p.waitForSelector('[data-test=box-summary-row][data-box=box-desk] td[data-col=snap]', { timeout: NAV_TIMEOUT })
  return { p, errors }
}

async function fresh() {
  console.log('-- 1440x900: a refresh, box-desk answers')
  const { p, errors } = await open({ width: 1440, height: 900 }, { knob: { delay_ms: DELAY_MS } })
  await p.waitForSelector('[data-test=box-refresh]', { timeout: NAV_TIMEOUT })
  const idle = await readButton(p)
  ok('R1 the Refresh button on the table\'s header', Boolean(idle) && idle.inHead && !idle.disabled && idle.busy === '0', idle)
  const t0 = Date.now()
  await p.click('[data-test=box-refresh]')
  await p.waitForFunction(() => document.querySelector('[data-test=box-refresh]')?.getAttribute('data-busy') === '1', { timeout: 5000 }).catch(() => null)
  const busy = await readButton(p)
  ok('R2 while it runs: disabled, busy, measuring htop, df and du up to 45 s', Boolean(busy) && busy.disabled && busy.busy === '1'
    && /htop/.test(busy.text) && /\b45\b/.test(busy.text), busy)
  await p.waitForFunction(() => document.querySelector('[data-test=box-summary-row][data-box=box-desk] td[data-col=cpu]')?.textContent?.trim() === '12.5%', { timeout: 10000 }).catch(() => null)
  const ms = Date.now() - t0
  const desk = await readRow(p, 'box-desk')
  ok('R3 the fresh row within 10 s of the click, in place', ms < 10000 && desk.cells.cpu === '12.5%' && desk.cells.ram === '16 GiB / 32 GiB (50%)'
    && /\(\d+s ago\)$/.test(desk.cells.snap || '') && desk.state === 'fresh' && desk.stateText === '', { ms, desk })
  const never = await readRow(p, 'box-a')
  ok('R3 a never box reads "No current sample yet." in its State', never.state === 'never' && never.stateText === 'No current sample yet.'
    && never.cells.none === 'No current sample yet.', never)
  await p.waitForFunction(() => !document.querySelector('[data-test=box-refresh]')?.disabled, { timeout: 5000 }).catch(() => null)
  const after = await readButton(p)
  ok('R3 the button is free again and shows when the last refresh ended', Boolean(after) && !after.disabled && after.busy === '0' && after.last.length > 0, after)
  ok('R1-R3 no page errors', errors.length === 0, errors)
  await p.close()
}

async function stale() {
  console.log('-- 1440x900: a refresh, box-desk silent')
  const { p, errors } = await open({ width: 1440, height: 900 }, { knob: { stale: ['box-desk'] } })
  await p.waitForSelector('[data-test=box-refresh]', { timeout: NAV_TIMEOUT })
  await p.click('[data-test=box-refresh]')
  await p.waitForFunction(() => document.querySelector('[data-test=box-summary-row][data-box=box-desk]')?.getAttribute('data-state'), { timeout: 10000 }).catch(() => null)
  const desk = await readRow(p, 'box-desk')
  ok('R4 a silent box keeps its old row with the stale mark, never blank', desk.state === 'stale' && desk.stateText === 'No answer within the wait'
    && desk.cells.cpu === '23.4%' && desk.cells.ram === '12 GiB / 32 GiB (38%)', desk)
  ok('R4 no page errors', errors.length === 0, errors)
  await p.close()
}

async function noSettings() {
  console.log('-- 1440x900 with audit.read, without tenant.settings')
  const { p, errors } = await open({ width: 1440, height: 900 }, { me: { role: 'product_owner', permissions: ['messages.read', 'audit.read'] } })
  const desk = await readRow(p, 'box-desk')
  const btn = await readButton(p)
  ok('R5 without tenant.settings: the readings, no button', btn === null && desk.cells.cpu === '23.4%', { btn, desk })
  ok('R5 no page errors', errors.length === 0, errors)
  await p.close()
}

async function phone() {
  console.log('-- 375x812 phone')
  const { p, errors } = await open({ width: 375, height: 812 })
  await p.waitForSelector('[data-test=box-refresh]', { timeout: NAV_TIMEOUT })
  await p.click('[data-test=box-refresh]')
  await p.waitForFunction(() => document.querySelector('[data-test=box-summary-row][data-box=box-desk] td[data-col=cpu]')?.textContent?.trim() === '12.5%', { timeout: 10000 }).catch(() => null)
  const desk = await readRow(p, 'box-desk')
  ok('R6 phone: the refresh fills the row', desk.cells.cpu === '12.5%', desk)
  ok('R6 phone: no sideways scroll', await noXScroll(p))
  ok('R6 no page errors', errors.length === 0, errors)
  await p.close()
}

const server = await startServer()
const browser = await launch()
try {
  await fresh()
  await stale()
  await noSettings()
  await phone()
} finally {
  await browser.close()
  await server.stop()
}

const failed = results.filter((r) => !r.ok)
console.log(`\n${results.length - failed.length}/${results.length} passed`)
process.exit(failed.length ? 1 : 0)
