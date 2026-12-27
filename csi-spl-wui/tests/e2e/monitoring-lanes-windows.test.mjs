// Spec 153 3.41 row W1 (SPL-9611; owner HUM-10, t1 f11c6364, msg 73d32c18:
// "stil lthe lanes do not show the real situation on the boxes"): the words
// for a lane with no tmux window and a window with no lane row, in a REAL
// browser, mock bundle ('windows' mode), at 1440, 412 and 360, in English
// and, on the phones, in the locale with the longest text of each key.
//
//   C226  c-501's State reads "No window"; the reason is its title, hidden
//         until a click (a tap on a phone) shows it, whole and on the screen
//   C227  c-502's empty discussion and issue cells read "No lane"; the role
//         seat c-002 keeps "Role seat"; m-039, an ordinary lane with
//         neither, keeps its dash
//   C258  (SPL-9721) the two agents with no id read their plain names, one Live
//         and one "No window", with no console button and no control
//   C229  nothing scrolls the page sideways, no text is cut, no page error
//   C238  the default address lists c-501 with the live lanes, State reads
//         "Live, No window"; Live picked by hand, or ?state=live, drops it
//
//   BASE_URL=<generated mock bundle> pnpm run test:e2e monitoring-lanes-windows
//   SHOT_DIR=<dir> also writes a screenshot per size and locale.
import { readFileSync, readdirSync } from 'node:fs'
import { createRequire } from 'node:module'
import { pathToFileURL } from 'node:url'
import { startServer } from './lib/server.mjs'
import { tapScrim } from './lib/sheet-scrim.mjs'
import { CHROME_LAUNCH_ARGS, applyViewport, setPageViewport } from './lib/viewport.mjs'
import { TOKENS_MOCK_OPERATOR_KEY } from '../../src/utils/monitoring-tokens.mjs'
import { LANES_MOCK_KEY } from '../../src/utils/monitoring-lanes.mjs'

/** the default State's value (LANE_STATE_DEFAULT), written out so master's page reads red, not a missing export */
const LANE_STATE_DEFAULT = 'live:no_window'

const NAV_TIMEOUT = Number(process.env.NAV_TIMEOUT ?? 60000)
const results = []
const ok = (name, pass, ev) => {
  results.push({ name, ok: pass })
  console.log(`  ${pass ? 'OK  ' : 'FAIL'} ${name}${ev === undefined || pass ? '' : ' ' + JSON.stringify(ev)}`)
}

async function launch() {
  const require = createRequire(import.meta.url)
  const spec = process.env.PUPPETEER_CORE || 'puppeteer-core'
  const mod = await import(pathToFileURL(spec.startsWith('/') ? spec : require.resolve(spec)).href)
  return (mod.default ?? mod).launch({ executablePath: process.env.CHROME_PATH || '/usr/bin/google-chrome', headless: true, defaultViewport: null, args: CHROME_LAUNCH_ARGS })
}

/* the page's words per locale, and the locales whose text is the longest */
const DIR = new URL('../../i18n/locales/', import.meta.url)
const WORDS = Object.fromEntries(readdirSync(DIR).filter((f) => f.endsWith('.json'))
  .map((f) => [f.slice(0, -5), JSON.parse(readFileSync(new URL(f, DIR), 'utf8')).monitoring.lanes]))
const longest = (key) => Object.keys(WORDS).reduce((a, b) => ([...String(WORDS[b][key])].length > [...String(WORDS[a][key])].length ? b : a))
const LONG = [...new Set(['state_no_window', 'state_no_window_hint', 'no_lane'].map(longest))].filter((l) => l !== 'en')

const phone = (width, height) => ({ width, height, isMobile: true, hasTouch: true })
const RUNS = [
  { tag: '1440 en', loc: 'en', vp: { width: 1440, height: 900 } },
  ...['en', ...LONG].flatMap((loc) => [[360, 740], [412, 915]].map(([w, h]) => ({ tag: `${w} ${loc}`, loc, vp: phone(w, h) }))),
]
const SESSION = JSON.stringify({ hum: 'HUM-1', name: 'FirstName LastName', email: 'member@example.com', t: 'mock' })
const SEED = { 'spool.mock.session': SESSION, [TOKENS_MOCK_OPERATOR_KEY]: '1', [LANES_MOCK_KEY]: 'windows' }

const rowOf = (agent) => `[data-test=lanes-row][data-agent="${agent}"]`
/** a cell's shown text; '' when the row has none */
const cell = (p, agent, test) => p.$$eval(`${rowOf(agent)} [data-test=${test}]`, (els) => els.map((e) => e.innerText.trim()).join('|'))

async function run(browser, { tag, loc, vp }) {
  const w = WORDS[loc]
  const ctx = await browser.createBrowserContext()
  const p = await ctx.newPage()
  const errors = []
  p.on('pageerror', (e) => errors.push(String(e && e.message).slice(0, 200)))
  /* the first blank document has no storage */
  await p.evaluateOnNewDocument((s) => { if (location.protocol.startsWith('http')) for (const [k, v] of Object.entries(s)) localStorage.setItem(k, v) }, SEED)
  await setPageViewport(p, vp)
  const res = await p.goto(`${server.base}${loc === 'en' ? '' : '/' + loc}/monitoring/lanes?workspace=all&state=all`, { waitUntil: 'networkidle2', timeout: NAV_TIMEOUT })
  if (!res || !res.ok()) throw new Error(`${tag}: the page answered ${res && res.status()}`)
  await applyViewport(p, vp)
  await p.waitForSelector(rowOf('c-501'), { timeout: 15000 })

  const why = `${rowOf('c-501')} [data-test=lanes-no-window]`
  const before = { state: await cell(p, 'c-501', 'lanes-state'), title: await p.$$eval(why, (els) => els.map((e) => e.title).join('|')) }
  let shown = null
  if (await p.$(why)) {
    await (vp.hasTouch ? p.tap(`${why} summary`) : p.click(`${why} summary`))
    shown = await p.$eval(`${why} .ln-why-text`, (e) => {
      const r = e.getBoundingClientRect()
      return { text: e.innerText.trim(), open: e.parentElement.open, inside: r.width > 0 && r.left >= 0 && r.right <= innerWidth + 1, whole: e.scrollWidth <= e.clientWidth + 1 }
    })
  }
  ok(`C226 ${tag}: State reads "${w.state_no_window}", its reason on hover and after a click or tap`,
    before.state === w.state_no_window && before.title === w.state_no_window_hint && !!shown && shown.open && shown.inside && shown.whole && shown.text === w.state_no_window_hint, { before, shown })

  const cells = {}
  for (const a of ['c-502', 'c-002', 'm-039']) cells[a] = [await cell(p, a, 'lanes-topic'), await cell(p, a, 'lanes-issues')]
  const both = (a, text) => cells[a].every((x) => x === text)
  ok(`C227 ${tag}: a window with no lane reads "${w.no_lane}" twice; a role seat and an ordinary lane keep theirs`,
    both('c-502', w.no_lane) && both('c-002', w.role_seat) && both('m-039', '—'), cells)

  const noId = await p.$$eval('[data-test=lanes-row]:not([data-agent])', (els) => els.filter((e) => e.querySelector('[data-test=lanes-brief]') && !e.dataset.ask).map((e) => ({
    name: e.querySelector('[data-test=lanes-brief]').innerText.trim(), box: e.querySelector('[data-test=lanes-box]').innerText.trim(),
    state: e.querySelector('[data-test=lanes-state]').dataset.state, controls: e.querySelectorAll('button, select').length })))
  ok(`C258 ${tag}: an agent with no id shows its plain name and machine, and nothing here ends it`,
    JSON.stringify(noId.sort((a, b) => a.name.localeCompare(b.name))) === JSON.stringify([
      { name: 'ad-hoc', box: 'box-a', state: 'live', controls: 0 }, { name: 'grok', box: 'box-a', state: 'no_window', controls: 0 }]), noId)

  const fit = await p.evaluate(() => ({ page: document.documentElement.scrollWidth - innerWidth,
    cut: [...document.querySelectorAll('[data-test=lanes-no-lane], [data-test=lanes-no-window] summary')]
      .filter((e) => { const c = e.closest('td'); return c.scrollWidth > c.clientWidth + 1 }).map((e) => e.textContent) }))
  if (process.env.SHOT_DIR) await p.screenshot({ path: `${process.env.SHOT_DIR}/lanes-windows-${tag.replace(' ', '-')}.png`, fullPage: true })
  ok(`C229 ${tag}: nothing scrolls sideways, no text is cut, no page error`, fit.page <= 1 && fit.cut.length === 0 && errors.length === 0, { fit, errors })
  await ctx.close()
}

/** on a phone the filter row is in its sheet: open it for `fn`, close it after */
async function inFilters(p, vp, fn) {
  if (vp.width > 820) return fn()
  await p.click('[data-test=lanes-filters-open]')
  await p.waitForSelector('[data-test=lanes-filters]', { visible: true, timeout: 8000 })
  try { return await fn() } finally { await tapScrim(p, 'lanes') }
}
const agentsOf = (p) => p.$$eval('[data-test=lanes-row]', (els) => els.map((e) => e.getAttribute('data-agent')).sort().join(','))

/* C238 (SPL-9611): the default list shows Live and No window together; a state picked by hand only that one */
async function defaultList(browser, { tag, vp }) {
  const w = WORDS.en
  const ctx = await browser.createBrowserContext()
  const p = await ctx.newPage()
  const errors = []
  p.on('pageerror', (e) => errors.push(String(e && e.message).slice(0, 200)))
  await p.evaluateOnNewDocument((s) => { if (location.protocol.startsWith('http')) for (const [k, v] of Object.entries(s)) localStorage.setItem(k, v) }, SEED)
  await setPageViewport(p, vp)
  const go = async (q) => {
    await p.goto(`${server.base}/monitoring/lanes${q}`, { waitUntil: 'networkidle2', timeout: NAV_TIMEOUT })
    await applyViewport(p, vp)
    await p.waitForSelector(rowOf('c-502'), { timeout: 15000 })
  }
  await go('')
  const first = { rows: await agentsOf(p), search: await p.evaluate(() => location.search) }
  const control = await inFilters(p, vp, () => p.$eval('[data-test=lanes-filter-state]', (e) => ({ value: e.value, label: e.selectedOptions[0]?.textContent.trim() || '' })))
  ok(`C238 ${tag}: the default address lists the no-window lane with the live ones, State reads "${w.state_live}, ${w.state_no_window}"`,
    first.search === '' && first.rows.split(',').includes('c-501') && first.rows.split(',').includes('c-502')
      && control.value === LANE_STATE_DEFAULT && control.label === `${w.state_live}, ${w.state_no_window}`, { first, control })
  await inFilters(p, vp, () => p.select('[data-test=lanes-filter-state]', 'live'))
  await p.waitForFunction(() => new URLSearchParams(location.search).get('state') === 'live', { timeout: 8000 }).catch(() => null)
  await p.waitForFunction((sel) => !document.querySelector(sel), { timeout: 8000 }, rowOf('c-501')).catch(() => null)
  const picked = { rows: await agentsOf(p), search: await p.evaluate(() => location.search) }
  ok(`C238 ${tag}: Live picked by hand drops the no-window lane and writes ?state=live`,
    picked.search === '?state=live' && !picked.rows.split(',').includes('c-501') && picked.rows.split(',').includes('c-502'), picked)
  await go('?state=live')
  const linked = await agentsOf(p)
  ok(`C238 ${tag}: an address naming ?state=live keeps its meaning, no page error`, !linked.split(',').includes('c-501') && linked.split(',').includes('c-502') && errors.length === 0, { linked, errors })
  await ctx.close()
}

const server = await startServer()
const browser = await launch()
try {
  for (const r of RUNS) await run(browser, r)
  for (const r of RUNS.filter((x) => x.loc === 'en')) await defaultList(browser, r)
} finally {
  await browser.close()
  await server.stop()
}

const failed = results.filter((r) => !r.ok)
console.log(`\n${results.length - failed.length}/${results.length} passed`)
process.exit(failed.length ? 1 : 0)
