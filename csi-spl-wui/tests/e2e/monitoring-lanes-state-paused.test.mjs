// Spec 179 3.4 (SPL-7196; owner HUM-10, t1 8ed88c16: "the status should be
// paused / on-hold", "available to be changed from the status ... queued
// and paused are different statuses"; poll f2c4a1ff = A): a lane's State is
// a control, in a REAL browser, mock bundle, at 1440 and 390. The mock's
// liveprio mode sends c-492 and c-493 on the mock topic (both open to the
// reader), the role seat c-001 and m-039 with no topic.
//
//   C406  c-492's State is a select at live; the role seat and the no-topic
//         lane show the state as words
//   C407  set to paused, then Cancel: nothing is sent, the row stays live
//   C408  set to paused: the confirm names the discussion and its 2 lanes;
//         Confirm pauses the discussion: both its rows read paused, still
//         under the preset State = live; the note says so
//   C409  set back to live and Confirm: both rows read live again
//   C410  no page error
//
//   BASE_URL=<generated mock bundle> pnpm run test:e2e monitoring-lanes-state-paused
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

const rowOf = (agent) => `[data-test=lanes-row][data-agent="${agent}"]`
const states = (p) => p.$$eval('[data-test=lanes-row]', (els) => Object.fromEntries(els.map((e) =>
  [e.getAttribute('data-agent'), e.querySelector('[data-test=lanes-state]')?.getAttribute('data-state') || '']))).catch(() => ({}))
const SEL = rowOf('c-492') + ' [data-test=lanes-state-set]'
const DIALOG = '[data-testid=lanes-state-confirm-body]'
const waitStates = (p, want) => p.waitForFunction((w) => {
  const got = Object.fromEntries([...document.querySelectorAll('[data-test=lanes-row]')].map((e) =>
    [e.getAttribute('data-agent'), e.querySelector('[data-test=lanes-state]')?.getAttribute('data-state')]))
  return Object.entries(w).every(([k, v]) => got[k] === v)
}, { timeout: 15000 }, want).then(() => true, () => false)

const server = await startServer()
const browser = await launch()
try {
  for (const { tag, vp } of VIEWPORTS) {
    const s = await open(browser, vp, PATH)
    const ro = await s.p.$$eval(`${rowOf('c-001')}, ${rowOf('m-039')}`, (els) => els.map((e) => !!e.querySelector('[data-test=lanes-state-set]'))).catch(() => [])
    ok(`C406 ${tag}: c-492's State is a select at live; the role seat and the no-topic lane have none`,
      !!(await s.p.$(SEL)) && (await s.p.$eval(SEL, (e) => e.value).catch(() => '')) === 'live' && ro.length === 2 && ro.every((x) => !x), ro)

    await s.p.select(SEL, 'paused')
    const asked = await s.p.waitForSelector(DIALOG, { visible: true, timeout: 10000 }).then(() => true, () => false)
    await s.p.click('[data-testid=lanes-state-confirm-cancel]').catch(() => null)
    const gone = await s.p.waitForSelector(DIALOG, { hidden: true, timeout: 10000 }).then(() => true, () => false)
    const kept = await states(s.p)
    ok(`C407 ${tag}: paused then Cancel: the confirm closes, the row stays live`, asked && gone && kept['c-492'] === 'live'
      && (await s.p.$eval(SEL, (e) => e.value).catch(() => '')) === 'live', kept)

    await s.p.select(SEL, 'paused')
    await s.p.waitForSelector(DIALOG, { visible: true, timeout: 10000 }).catch(() => null)
    const text = await s.p.$eval(DIALOG, (e) => e.textContent.trim()).catch(() => '')
    await s.p.click('[data-testid=lanes-state-confirm-confirm]').catch(() => null)
    const paused = await waitStates(s.p, { 'c-492': 'paused', 'c-493': 'paused', 'c-001': 'live' })
    const note = await s.p.$eval('[data-test=lanes-prio-note]', (e) => e.textContent.trim()).catch(() => '')
    ok(`C408 ${tag}: the confirm names the discussion and its 2 lanes; Confirm pauses both rows, kept under State = live`,
      /\(2\)/.test(text) && text.length > 20 && paused && note.length > 5, { text, note, states: await states(s.p) })

    await s.p.select(SEL, 'live')
    await s.p.waitForSelector(DIALOG, { visible: true, timeout: 10000 }).catch(() => null)
    await s.p.click('[data-testid=lanes-state-confirm-confirm]').catch(() => null)
    const back = await waitStates(s.p, { 'c-492': 'live', 'c-493': 'live' })
    ok(`C409 ${tag}: back to live: both rows read live again`, back, await states(s.p))
    if (process.env.SHOT_DIR) await s.p.screenshot({ path: `${process.env.SHOT_DIR}/monitoring-lanes-state-paused-${tag}.png`, fullPage: true })
    ok(`C410 ${tag}: no page error`, s.errors.length === 0, s.errors)
    await s.ctx.close()
  }
} finally {
  await browser.close()
  await server.stop()
}

const failed = results.filter((r) => !r.ok)
console.log(`\n${results.length - failed.length}/${results.length} passed`)
process.exit(failed.length ? 1 : 0)
