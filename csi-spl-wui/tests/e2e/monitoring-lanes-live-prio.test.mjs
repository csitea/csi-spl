// Spec 153 3.34 (SPL-6994; owner HUM-10, t1 202514b9, msgs c25f5951 "also
// the live rows in the lanes must have setable priority" and 9053d274; t1
// b9e4d0f4, msg 72f12378 "it should be also sorted by default by prio as
// follows"): a live row's Prio, in a REAL browser, mock bundle, at 1440 and
// 390. The mock's liveprio mode sends four live rows, newest write first:
// c-492 on the mock topic at 3 (settable), c-493 on it too but held at 1 by
// SPL-4421 (settable), the role seat c-001 at 1 and m-039 with no topic at
// 3 (both read only).
//
//   C194  /monitoring/lanes with no query shows the prio-1 rows first, the
//         hub's order within a prio, and writes no sort into the URL
//   C195  c-492's select set to 2: the PUT goes to its topic, the table is
//         read again, the row reads 2 and moves up
//   C196  c-493 set to 2 stays at 1: the note names SPL-4421
//   C197  the role seat and the no-topic lane have no select; their title says why
//   C198  no page error
//
//   BASE_URL=<generated mock bundle> pnpm run test:e2e monitoring-lanes-live-prio
import { createRequire } from 'node:module'
import { pathToFileURL } from 'node:url'
import { startServer } from './lib/server.mjs'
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
const SEED = { 'spool.mock.session': SESSION, [TOKENS_MOCK_OPERATOR_KEY]: '1', [LANES_MOCK_KEY]: 'liveprio' }

async function open(browser, vp, path) {
  const ctx = await browser.createBrowserContext()
  const p = await ctx.newPage()
  const errors = []
  p.on('pageerror', (e) => errors.push(String(e && e.message).slice(0, 200)))
  await p.evaluateOnNewDocument((s) => {
    try { for (const [k, v] of Object.entries(s)) localStorage.setItem(k, v) } catch { /* about:blank */ }
  }, SEED)
  await setPageViewport(p, vp)
  await p.goto(server.base + path, { waitUntil: 'networkidle2', timeout: NAV_TIMEOUT })
  await applyViewport(p, vp)
  await p.waitForSelector('[data-test=lanes-row][data-agent]', { timeout: 15000 }).catch(() => null)
  return { p, ctx, errors }
}

/* every row as "<agent> <prio>" in the order shown */
const rows = (p) => p.$$eval('[data-test=lanes-row]', (els) => els.map((e) =>
  e.getAttribute('data-agent') + ' ' + (e.querySelector('[data-test=lanes-priority]')?.getAttribute('data-priority') || '-'))).catch(() => [])
const rowOf = (agent) => `[data-test=lanes-row][data-agent="${agent}"]`
const note = (p) => p.$eval('[data-test=lanes-prio-note]', (e) => e.textContent.trim()).catch(() => '')

const server = await startServer()
const browser = await launch()
try {
  for (const { tag, vp } of VIEWPORTS) {
    const s = await open(browser, vp, PATH)
    const before = await rows(s.p)
    const query = await s.p.evaluate(() => window.location.search)
    ok(`C194 ${tag}: no query: the prio-1 rows first, the hub's order within a prio, no sort in the URL`,
      JSON.stringify(before) === JSON.stringify(['c-493 1', 'c-001 1', 'c-492 3', 'm-039 3']) && !/sort=/.test(query), { before, query })

    const sel = rowOf('c-492') + ' [data-test=lanes-prio-set]'
    const control = await s.p.$(sel)
    ok(`C195 ${tag}: the live row's prio is a control at its value`, !!control && (await s.p.$eval(sel, (e) => e.value)) === '3')
    if (control) {
      await s.p.select(sel, '2')
      const moved = await s.p.waitForFunction((r) => document.querySelector(r + ' [data-test=lanes-priority]')?.getAttribute('data-priority') === '2',
        { timeout: 15000 }, rowOf('c-492')).then(() => true, () => false)
      const after = await rows(s.p)
      ok(`C195b ${tag}: set to 2 on its topic, the table is read again: the row reads 2 and moves up`, moved
        && JSON.stringify(after) === JSON.stringify(['c-493 1', 'c-001 1', 'c-492 2', 'm-039 3']), after)
      const n = await note(s.p)
      ok(`C195c ${tag}: the note says the priority was saved`, /2/.test(n) && n.length > 5, n)
    }

    const held = rowOf('c-493') + ' [data-test=lanes-prio-set]'
    if (await s.p.$(held)) {
      await s.p.select(held, '2')
      const named = await s.p.waitForFunction(() => /SPL-4421/.test(document.querySelector('[data-test=lanes-prio-note]')?.textContent || ''),
        { timeout: 15000 }).then(() => true, () => false)
      const prio = await s.p.$eval(rowOf('c-493') + ' [data-test=lanes-priority]', (e) => e.getAttribute('data-priority')).catch(() => '')
      ok(`C196 ${tag}: set to 2, the lane stays at 1 and the note names SPL-4421`, named && prio === '1', { note: await note(s.p), prio })
    } else ok(`C196 ${tag}: c-493 has a control`, false)

    const ro = await s.p.$$eval(`${rowOf('c-001')}, ${rowOf('m-039')}`, (els) => els.map((e) => {
      const cell = e.querySelector('[data-test=lanes-priority]')
      return { control: !!cell.querySelector('select'), lock: cell.getAttribute('data-prio-lock'), title: cell.getAttribute('title') || '' }
    })).catch(() => [])
    ok(`C197 ${tag}: the role seat and the no-topic lane: no control, the reason in words`, ro.length === 2 && ro.every((r) => !r.control && r.title.length > 10)
      && ro.map((r) => r.lock).sort().join() === 'no_discussion,role_seat', ro)
    if (process.env.SHOT_DIR) await s.p.screenshot({ path: `${process.env.SHOT_DIR}/monitoring-lanes-live-prio-${tag}.png`, fullPage: true })
    ok(`C198 ${tag}: no page error`, s.errors.length === 0, s.errors)
    await s.ctx.close()
  }
} finally {
  await browser.close()
  await server.stop()
}

const failed = results.filter((r) => !r.ok)
console.log(`\n${results.length - failed.length}/${results.length} passed`)
process.exit(failed.length ? 1 : 0)
