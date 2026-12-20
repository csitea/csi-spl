// SPL-8677 (owner HUM-10, t1 5f8f3c32, msgs 801c58c3 "the ui does not let
// me to change the prio ( which IS a bug" and 7aa035fc): spec 153 3.31, a
// queued row whose discussion is another workspace's topic, in a REAL
// browser, mock bundle, at 1440 and 390. The mock's queueask mode is the
// queue mode as the hub answers an admin of the operator workspace: that
// row comes with prio_set and prio_via "ask" (2/3 at its discussion's 2).
//
//   C208a  the row's prio is a 1..5 control at its value; its title names
//          the ask door, its aria-label the request
//   C208b  set to 1: the control writes the ask's own priority (the mock's
//          PUT /v1/operator/fleet-asks/{ask_id}/priority twin), the table is
//          read again and the row reads 1 from "own", the note says saved
//   C208c  the row with no discussion stays read only
//   C208d  no page error
//
// RED CONTROL (origin/master 75c9c4de87): no queueask mode and no prio_via;
// the row has no control, C208a fails.
//
//   BASE_URL=<generated mock bundle> pnpm run test:e2e monitoring-lanes-queue-ask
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
const PATH = '/monitoring/lanes?state=all&workspace=all'
const SESSION = JSON.stringify({ hum: 'HUM-1', name: 'FirstName LastName', email: 'member@example.com', t: 'mock' })
const SEED = { 'spool.mock.session': SESSION, [TOKENS_MOCK_OPERATOR_KEY]: '1', [LANES_MOCK_KEY]: 'queueask' }
const FAR = '6a1e0c55-0000-4000-8000-000000000002'
const NONE = '6a1e0c55-0000-4000-8000-000000000003'
const rowOf = (ask) => `[data-test=lanes-row][data-ask="${ask}"]`
const cellOf = (ask) => rowOf(ask) + ' [data-test=lanes-priority]'

async function open(browser, vp) {
  const ctx = await browser.createBrowserContext()
  const p = await ctx.newPage()
  const errors = []
  p.on('pageerror', (e) => errors.push(String(e && e.message).slice(0, 200)))
  await p.evaluateOnNewDocument((s) => {
    try { for (const [k, v] of Object.entries(s)) localStorage.setItem(k, v) } catch { /* about:blank */ }
  }, SEED)
  await setPageViewport(p, vp)
  await p.goto(server.base + PATH, { waitUntil: 'networkidle2', timeout: NAV_TIMEOUT })
  await applyViewport(p, vp)
  await p.waitForSelector('[data-test=lanes-row][data-ask]', { timeout: 15000 }).catch(() => null)
  return { p, ctx, errors }
}

/* the far row's prio cell: its control's value, its title, its label, its source */
const farCell = (p) => p.$eval(cellOf(FAR), (c) => {
  const sel = c.querySelector('[data-test=lanes-prio-set]')
  return { value: sel ? sel.value : '', label: sel ? sel.getAttribute('aria-label') || '' : '', title: c.getAttribute('title') || '',
    prio: c.getAttribute('data-priority') || '', source: c.getAttribute('data-priority-source') || '', lock: c.getAttribute('data-prio-lock') || '' }
}).catch(() => null)

const server = await startServer()
const browser = await launch()
try {
  for (const { tag, vp } of VIEWPORTS) {
    const s = await open(browser, vp)
    const before = await farCell(s.p)
    ok(`C208a ${tag}: the other workspace's queued row has a control at its 2, the ask door in its title, the request in its label`,
      !!before && before.value === '2' && before.lock === '' && /another workspace/i.test(before.title) && /request/i.test(before.label), before)
    if (before && before.value) {
      await s.p.select(cellOf(FAR) + ' [data-test=lanes-prio-set]', '1')
      const moved = await s.p.waitForFunction((sel) => document.querySelector(sel)?.getAttribute('data-priority-source') === 'own',
        { timeout: 15000 }, cellOf(FAR)).then(() => true, () => false)
      const after = await farCell(s.p)
      ok(`C208b ${tag}: set to 1, the ask's own priority is written and the row reads 1 from own`, moved && !!after && after.prio === '1' && after.value === '1', after)
      const note = await s.p.$eval('[data-test=lanes-prio-note]', (e) => e.textContent.trim()).catch(() => '')
      ok(`C208b2 ${tag}: the note says the priority was saved`, /1/.test(note) && note.length > 5, note)
    }
    const none = await s.p.$eval(cellOf(NONE), (c) => ({ control: !!c.querySelector('select'), lock: c.getAttribute('data-prio-lock') })).catch(() => null)
    ok(`C208c ${tag}: the row with no discussion stays read only`, !!none && !none.control && none.lock === 'no_discussion', none)
    if (process.env.SHOT_DIR) await s.p.screenshot({ path: `${process.env.SHOT_DIR}/monitoring-lanes-queue-ask-${tag}.png`, fullPage: true })
    ok(`C208d ${tag}: no page error`, s.errors.length === 0, s.errors)
    await s.ctx.close()
  }
} finally {
  await browser.close()
  await server.stop()
}

const failed = results.filter((r) => !r.ok)
console.log(`\n${results.length - failed.length}/${results.length} passed`)
process.exit(failed.length ? 1 : 0)
