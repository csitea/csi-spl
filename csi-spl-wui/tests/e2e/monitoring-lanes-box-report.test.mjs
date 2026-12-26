// Spec 153 3.41 (SPL-9611; owner HUM-10, t1 f11c6364, msg 73d32c18: "stil
// lthe lanes do not show the real situation on the boxes"): a box whose
// newest report is 20 minutes old, in a REAL browser, mock bundle ('silent'
// mode), at 1440, 412 and 360, in English and, on the phones, in the locale
// with the longest text of each key; the reader's clock is not UTC.
//
//   C251  box-a is named once with the UTC time of its report, box-b never
//   C252  the default list keeps box-a's live lanes (c-085, c-511), read
//         "No report", the reason on hover and after a click or tap; its
//         paused lane and box-b's live one keep their words; the State filter
//         names all three on the desktop
//   C253  nothing scrolls sideways, no text is cut, no page error
//   C254  box-a reports again: after a Refresh, no page load, the line is
//         gone and its lanes read Live
//
//   BASE_URL=<generated mock bundle> pnpm run test:e2e monitoring-lanes-box-report
//   SHOT_DIR=<dir> also writes a screenshot per size and locale.
import { readFileSync, readdirSync } from 'node:fs'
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
  const spec = process.env.PUPPETEER_CORE || 'puppeteer-core'
  const mod = await import(pathToFileURL(spec.startsWith('/') ? spec : require.resolve(spec)).href)
  return (mod.default ?? mod).launch({ executablePath: process.env.CHROME_PATH || '/usr/bin/google-chrome', headless: true, defaultViewport: null, args: CHROME_LAUNCH_ARGS })
}

/* the page's words per locale, and the locales whose text is the longest */
const DIR = new URL('../../i18n/locales/', import.meta.url)
const WORDS = Object.fromEntries(readdirSync(DIR).filter((f) => f.endsWith('.json'))
  .map((f) => [f.slice(0, -5), JSON.parse(readFileSync(new URL(f, DIR), 'utf8')).monitoring.lanes]))
const longest = (key) => Object.keys(WORDS).reduce((a, b) => ([...String(WORDS[b][key])].length > [...String(WORDS[a][key])].length ? b : a))
const LONG = [...new Set(['state_no_report', 'state_no_report_hint', 'box_no_report'].map(longest))].filter((l) => l !== 'en')

const phone = (width, height) => ({ width, height, isMobile: true, hasTouch: true })
const RUNS = [
  { tag: '1440 en', loc: 'en', vp: { width: 1440, height: 900 } },
  ...['en', ...LONG].flatMap((loc) => [[360, 740], [412, 915]].map(([w, h]) => ({ tag: `${w} ${loc}`, loc, vp: phone(w, h) }))),
]
const SESSION = JSON.stringify({ hum: 'HUM-1', name: 'FirstName LastName', email: 'member@example.com', t: 'mock' })
const SEED = { 'spool.mock.session': SESSION, [TOKENS_MOCK_OPERATOR_KEY]: '1', [LANES_MOCK_KEY]: 'silent' }

const stateOf = (agent) => `[data-test=lanes-row][data-agent="${agent}"] [data-test=lanes-state]`
/** a lane's state as shown: its control's chosen word, else the words themselves */
const stateText = (p, agent) => p.$$eval(stateOf(agent), (els) => els.map((e) => {
  const s = e.querySelector('select')
  return (s ? s.selectedOptions[0].textContent : e.innerText).trim()
}).join('|'))
const lines = (p) => p.$$eval('[data-test=lanes-silent-box]', (els) => els.map((e) => e.innerText.trim()))

async function run(browser, { tag, loc, vp }) {
  const w = WORDS[loc]
  const ctx = await browser.createBrowserContext()
  const p = await ctx.newPage()
  const errors = []
  p.on('pageerror', (e) => errors.push(String(e && e.message).slice(0, 200)))
  await p.emulateTimezone('Pacific/Auckland')
  /* the first blank document has no storage */
  await p.evaluateOnNewDocument((s) => { if (location.protocol.startsWith('http')) for (const [k, v] of Object.entries(s)) localStorage.setItem(k, v) }, SEED)
  await setPageViewport(p, vp)
  const from = Date.now()
  const res = await p.goto(`${server.base}${loc === 'en' ? '' : '/' + loc}/monitoring/lanes`, { waitUntil: 'networkidle2', timeout: NAV_TIMEOUT })
  if (!res || !res.ok()) throw new Error(`${tag}: the page answered ${res && res.status()}`)
  await applyViewport(p, vp)
  await p.waitForSelector(stateOf('c-085'), { timeout: 15000 })

  /* 20 minutes before any second of the load; near midnight UTC the text has its date */
  const times = new Set()
  for (let t = from - 1000; t <= Date.now() + 1000; t += 1000) {
    const [at, day] = [new Date(t - 1200000).toISOString(), new Date(t).toISOString().slice(0, 10)]
    times.add((at.startsWith(day) ? '' : at.slice(0, 10) + ' ') + at.slice(11, 16) + 'Z')
  }
  const shown = await lines(p)
  const want = [...times].map((t) => w.box_no_report.replace('{box}', 'box-a').replace('{time}', t))
  ok(`C251 ${tag}: box-a is named once with the UTC time of its last report`, shown.length === 1 && want.includes(shown[0]), { shown, want })

  const why = `${stateOf('c-085')} [data-test=lanes-no-report]`
  const got = {}
  for (const a of ['c-085', 'c-511', 'c-512', 'm-039']) got[a] = await stateText(p, a)
  /* a phone's filter row is in its sheet */
  const preset = vp.width > 820 ? await p.$eval('[data-test=lanes-filter-state]', (e) => e.selectedOptions[0]?.textContent.trim()) : null
  const title = await p.$$eval(why, (els) => els.map((e) => e.title).join('|'))
  let open = null
  if (await p.$(why)) {
    await (vp.hasTouch ? p.tap(`${why} summary`) : p.click(`${why} summary`))
    open = await p.$eval(`${why} .ln-why-text`, (e) => {
      const r = e.getBoundingClientRect()
      return { text: e.innerText.trim(), inside: r.width > 0 && r.left >= 0 && r.right <= innerWidth + 1, whole: e.scrollWidth <= e.clientWidth + 1 }
    })
  }
  /* m-039 is on the default list only in the mock workspace, as c-085 */
  ok(`C252 ${tag}: its live lanes read "${w.state_no_report}" with the reason, a paused one and box-b's keep theirs`,
    got['c-085'] === w.state_no_report && got['c-511'] === w.state_no_report && got['c-512'] === w.state_paused && got['m-039'] === w.state_live
      && (preset === null || preset === `${w.state_live}, ${w.state_no_window}, ${w.state_no_report}`) && title === w.state_no_report_hint && !!open && open.inside && open.whole && open.text === w.state_no_report_hint, { got, preset, title, open })

  const fit = await p.evaluate(() => ({ page: document.documentElement.scrollWidth - innerWidth,
    cut: [...document.querySelectorAll('[data-test=lanes-silent-box], [data-test=lanes-no-report] summary')]
      .filter((e) => { const c = e.closest('td') || e; return c.scrollWidth > c.clientWidth + 1 }).map((e) => e.textContent) }))
  if (process.env.SHOT_DIR) await p.screenshot({ path: `${process.env.SHOT_DIR}/lanes-box-report-${tag.replace(' ', '-')}.png`, fullPage: true })
  ok(`C253 ${tag}: nothing scrolls sideways, no text is cut, no page error`, fit.page <= 1 && fit.cut.length === 0 && errors.length === 0, { fit, errors })

  await p.evaluate((k) => { window.__sameLoad = true; localStorage.setItem(k, '') }, LANES_MOCK_KEY)
  await p.click('[data-test=lanes-refresh]')
  await p.waitForFunction(() => !document.querySelector('[data-agent="c-511"]'), { timeout: 15000 })
  const after = { lines: await lines(p), state: await stateText(p, 'c-085'), sameLoad: await p.evaluate(() => window.__sameLoad === true) }
  ok(`C254 ${tag}: once it reports again the line is gone and its lane reads "${w.state_live}", no page load`,
    shown.length === 1 && after.lines.length === 0 && after.state === w.state_live && after.sameLoad, { shown, after })
  await ctx.close()
}

const server = await startServer()
const browser = await launch()
try {
  for (const r of RUNS) await run(browser, r)
} finally {
  await browser.close()
  await server.stop()
}

const failed = results.filter((r) => !r.ok)
console.log(`\n${results.length - failed.length}/${results.length} passed`)
process.exit(failed.length ? 1 : 0)
