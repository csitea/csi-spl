// Spec 153 (SPL-7079): Monitoring -> Lanes opens preset on its first load:
// State = Live, Ended lanes = None, sorted by prio ascending, Workspace = the
// current workspace, with no URL parameters; ?state=all&ended=24 and Clear
// filters work as specified. Desktop (1440x900) and phone (390x844).
//
//   BASE_URL=<generated mock bundle> pnpm run test:e2e monitoring-lanes-default-view
import { createRequire } from 'node:module'
import { pathToFileURL } from 'node:url'
import { startServer } from './lib/server.mjs'
import { tapScrim } from './lib/sheet-scrim.mjs'
import { CHROME_LAUNCH_ARGS, applyViewport, setPageViewport } from './lib/viewport.mjs'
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
      return puppeteer.launch({ executablePath: process.env.CHROME_PATH || '/usr/bin/google-chrome', headless: true, defaultViewport: null, args: CHROME_LAUNCH_ARGS })
    } catch { /* try the next spec */ }
  }
  throw new Error('puppeteer-core not resolvable: set PUPPETEER_CORE')
}

const VIEWPORTS = [
  { tag: '1440', vp: { width: 1440, height: 900 } },
  { tag: '390', vp: { width: 390, height: 844, isMobile: true, hasTouch: true } },
]
const PATH = '/monitoring/lanes'
const SESSION = JSON.stringify({ hum: 'HUM-1', name: 'FirstName LastName', email: 'member@example.com', t: 'mock' })

async function open(browser, vp, path, mode = 'pipeline') {
  const ctx = await browser.createBrowserContext()
  const p = await ctx.newPage()
  const errors = []
  p.on('pageerror', (e) => errors.push(String(e && e.message).slice(0, 200)))
  await p.evaluateOnNewDocument((s) => {
    try { for (const [k, v] of Object.entries(s)) localStorage.setItem(k, v) } catch { /* about:blank */ }
  }, { 'spool.mock.session': SESSION, [TOKENS_MOCK_OPERATOR_KEY]: '1', [LANES_MOCK_KEY]: mode })
  await setPageViewport(p, vp)
  await p.goto(server.base + path, { waitUntil: 'networkidle2', timeout: NAV_TIMEOUT })
  await applyViewport(p, vp)
  await p.waitForSelector('[data-test=lanes-row]', { timeout: 15000 }).catch(() => null)
  return { p, ctx, errors }
}

async function inFilters(p, vp, fn) {
  if (vp.width > 820) return fn()
  await p.click('[data-test=lanes-filters-open]')
  await p.waitForSelector('[data-test=lanes-filters]', { visible: true, timeout: 8000 })
  try { return await fn() } finally { await tapScrim(p, 'lanes') }
}

const rowsInfo = (p) => p.$$eval('[data-test=lanes-row]', (els) => els.map((e) => ({
  agent: e.getAttribute('data-agent') || '',
  ask: e.getAttribute('data-ask') || '',
  state: e.querySelector('[data-test=lanes-state]')?.getAttribute('data-state') || '',
  ws: e.querySelector('[data-test=lanes-workspace]')?.textContent.trim() || '',
}))).catch(() => [])

const server = await startServer()
const browser = await launch()
try {
  for (const { tag, vp } of VIEWPORTS) {
    const a = await open(browser, vp, PATH, 'pipeline')
    const { p } = a
    const rows = await rowsInfo(p)
    const endedVal = await p.$eval('[data-test=lanes-ended-select]', (e) => e.value).catch(() => '')
    const search = await p.evaluate(() => window.location.search)
    const filters = await inFilters(p, vp, () => p.evaluate(() => ({
      state: document.querySelector('[data-test=lanes-filter-state]')?.value ?? null,
      workspace: document.querySelector('[data-test=lanes-filter-workspace]')?.value ?? null,
      box: document.querySelector('[data-test=lanes-filter-box]')?.value ?? null,
      vendor: document.querySelector('[data-test=lanes-filter-vendor]')?.value ?? null,
    })))
    const sortInfo = await p.evaluate((phone) => (phone
      ? { col: document.querySelector('[data-test=lanes-sorted-by]')?.getAttribute('data-sort') || '', text: document.querySelector('[data-test=lanes-sorted-by]')?.textContent.trim() || '' }
      : { col: document.querySelector('[data-test=lanes-col-priority]')?.getAttribute('aria-sort') || '', mark: document.querySelector('[data-test=lanes-sort-priority] .sheet-sort-mark')?.textContent || '' }),
    vp.width <= 820)

    ok(`1 ${tag}: first load shows State=live and no window (SPL-9611), Workspace=mock, Ended=0, no URL params`,
      filters.state === 'live:no_window' && filters.workspace === 'mock' && filters.box === '' && filters.vendor === '' && endedVal === '0' && search === '',
      { filters, endedVal, search })
    ok(`2 ${tag}: prio ascending is shown`,
      vp.width <= 820 ? sortInfo.col === 'priority' && /prio/i.test(sortInfo.text) : sortInfo.col === 'ascending' && sortInfo.mark === '▲',
      sortInfo)
    ok(`3 ${tag}: only live mock rows show (no ended row, no w2 row)`,
      rows.map((r) => r.agent).join(',') === 'c-085,m-039' && rows.every((r) => r.state === 'live' && r.ws === 'Mock workspace'),
      rows)
    if (vp.width > 820) {
      ok(`4 ${tag}: Clear filters is hidden at preset`, (await p.$('[data-test=lanes-filter-clear]')) === null)
    } else {
      const dot = await p.$eval('[data-test=lanes-filters-open]', (b) => b.getAttribute('data-active')).catch(() => '')
      ok(`4 ${tag}: phone Filters dot is off at preset`, dot === 'false', dot)
    }

    await inFilters(p, vp, () => p.select('[data-test=lanes-filter-state]', ''))
    await p.waitForFunction(() => new URLSearchParams(window.location.search).get('state') === 'all', { timeout: 8000 }).catch(() => null)
    const afterAll = await p.evaluate(() => window.location.search)
    ok(`5 ${tag}: switching State to All writes ?state=all`, afterAll === '?state=all', afterAll)

    await inFilters(p, vp, async () => { if (await p.$('[data-test=lanes-filter-clear]')) await p.click('[data-test=lanes-filter-clear]') })
    await p.waitForFunction(() => window.location.search === '', { timeout: 8000 }).catch(() => null)
    const afterClear = await p.evaluate(() => window.location.search)
    const rowsBack = await rowsInfo(p)
    ok(`6 ${tag}: Clear filters returns to preset and drops ?state=all`, afterClear === '' && rowsBack.map((r) => r.agent).join(',') === 'c-085,m-039', { afterClear, rowsBack })
    ok(`7 ${tag}: no page error`, a.errors.length === 0, a.errors)
    await a.ctx.close()

    const b = await open(browser, vp, PATH + '?state=all&ended=24', 'pipeline')
    const bRows = await rowsInfo(b.p)
    const bEnded = await b.p.$eval('[data-test=lanes-ended-select]', (e) => e.value).catch(() => '')
    const bState = await inFilters(b.p, vp, () => b.p.$eval('[data-test=lanes-filter-state]', (e) => e.value))
    const bSearch = await b.p.evaluate(() => window.location.search)
    ok(`8 ${tag}: ?state=all&ended=24 opens All states and 24 h ended for mock workspace`,
      bEnded === '24' && bState === '' && bRows.map((r) => r.agent).join(',') === 'c-085,c-622,c-401,m-039' && bSearch === '?state=all&ended=24',
      { bEnded, bState, bSearch, bRows: bRows.map((r) => r.agent) })
    await b.ctx.close()

    const c = await open(browser, vp, PATH, 'queue')
    const cRows = await rowsInfo(c.p)
    ok(`9 ${tag}: queue mock on first load shows live mock rows only (no queued row)`,
      cRows.map((r) => r.agent).join(',') === 'c-085,m-039' && cRows.every((r) => !r.ask && r.state === 'live'),
      cRows)
    await c.ctx.close()

    const d = await open(browser, vp, PATH + '?lane=a-277%40box-b', 'pipeline')
    const dRows = await rowsInfo(d.p)
    const dSel = await d.p.waitForFunction(() => {
      const e = document.querySelector('[data-test=lanes-row][data-lane="a-277@box-b"]')
      if (!e || e.getAttribute('data-selected') !== '1' || e.getAttribute('aria-current') !== 'true') return null
      const r = e.getBoundingClientRect()
      return r.top >= 0 && r.bottom <= window.innerHeight ? e.getAttribute('data-agent') : null
    }, { timeout: 15000 }).then((h) => h.jsonValue(), () => '')
    const dFilters = await inFilters(d.p, vp, () => d.p.evaluate(() => ({
      state: document.querySelector('[data-test=lanes-filter-state]')?.value ?? null,
      workspace: document.querySelector('[data-test=lanes-filter-workspace]')?.value ?? null,
    })))
    const dSearch = await d.p.evaluate(() => window.location.search)
    ok(`10 ${tag}: bare ?lane=a-277%40box-b skips preset so other-workspace lane shows, is selected, and keeps URL`,
      dSel === 'a-277' && dRows.map((r) => r.agent).join(',') === 'c-085,a-277,m-039'
      && dFilters.state === '' && dFilters.workspace === '' && decodeURIComponent(dSearch) === '?lane=a-277@box-b',
      { dSel, dRows: dRows.map((r) => r.agent), dFilters, dSearch })
    await d.ctx.close()

    const e = await open(browser, vp, PATH + '?state=gone&workspace=w9', 'pipeline')
    const eRows = await rowsInfo(e.p)
    const eSearch = await e.p.evaluate(() => window.location.search)
    ok(`11 ${tag}: bad filter values without ?lane= fall back to preset and drop bad params`,
      eRows.map((r) => r.agent).join(',') === 'c-085,m-039' && eSearch === '',
      { eRows: eRows.map((r) => r.agent), eSearch })
    await e.ctx.close()
  }
} finally {
  await browser.close()
  await server.stop()
}

const failed = results.filter((r) => !r.ok)
console.log(`\n${results.length - failed.length}/${results.length} passed`)
process.exit(failed.length ? 1 : 0)
