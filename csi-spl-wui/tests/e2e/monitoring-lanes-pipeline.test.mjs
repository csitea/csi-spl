// Spec 153 3.32 (SPL-6827; owner HUM-10, t1 e3ea5f2a, msg 97314c6b: "a
// single line which shows how the ideas and discussoins are assigned to
// topics and issues and get done and result into features"): the ended
// lanes in the Lanes table, in a REAL browser, mock bundle, at 1440 and 390.
// The mock's pipeline mode adds, after the three live lanes, c-622 (ended
// 1 h ago, landed, in v5.0.2-c4), c-401 (ended 2 h ago, landed, in no
// release yet) and c-390 (ended 30 h ago, nothing landed).
//
//   C180  at the default 24 h: c-622 at feature with its landed commit and
//         release linked to their release notes, c-401 at done with its
//         commit and no release; c-390 is not shown
//   C181  the Ended select set to 72 h: the URL keeps ended=72 and c-390 shows
//         at ended
//   C182  ?ended=0: no ended row, the select reads None
//   C183  no page error
//
//   BASE_URL=<generated mock bundle> pnpm run test:e2e monitoring-lanes-pipeline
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
const SEED = { 'spool.mock.session': SESSION, [TOKENS_MOCK_OPERATOR_KEY]: '1', [LANES_MOCK_KEY]: 'pipeline' }
const SHA = 'a743bb4fbd2d4f37b398d8cd4d122e6e90bf1552'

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
  await p.waitForSelector('[data-test=lanes-row]', { timeout: 15000 }).catch(() => null)
  return { p, ctx, errors }
}

/* each row past the live ones as "<agent> <state> <landed> <release>", in the order shown */
const ended = (p) => p.$$eval('[data-test=lanes-row]', (els) => els.map((e) => [
  e.getAttribute('data-agent'),
  e.querySelector('[data-test=lanes-state]')?.getAttribute('data-state') || '',
  (e.querySelector('[data-test=lanes-landed]')?.textContent || '').trim(),
  (e.querySelector('[data-test=lanes-release]')?.textContent || '').trim(),
].join(' ').trim()).filter((r) => !/ live\b/.test(r))).catch(() => [])
const hrefs = (p, agent) => p.$eval(`[data-test=lanes-row][data-agent="${agent}"]`, (e) => [
  e.querySelector('[data-test=lanes-landed-link]')?.getAttribute('href') || '',
  e.querySelector('[data-test=lanes-release-link]')?.getAttribute('href') || '',
]).catch(() => [])

const server = await startServer()
const browser = await launch()
try {
  for (const { tag, vp } of VIEWPORTS) {
    const dash = vp.width > 820 ? '—' : ''
    const s = await open(browser, vp, PATH + '?state=all&ended=24')
    const day = await ended(s.p)
    ok(`C180 ${tag}: at 24 h a feature and a done row, the old ended lane not shown`,
      JSON.stringify(day) === JSON.stringify(['c-622 feature a743bb4f v5.0.2-c4', `c-401 done b0b1b2b3 ${dash}`.trim()]), day)
    const links = await hrefs(s.p, 'c-622')
    ok(`C180b ${tag}: Landed and Release link their release notes`, links[0] === '/releases/' + SHA && links[1] === '/releases/v5.0.2-c4', links)
    const none = await hrefs(s.p, 'c-401')
    ok(`C180c ${tag}: a done row has no release link`, /^\/releases\/b0b1/.test(none[0] || '') && none[1] === '', none)

    await s.p.select('[data-test=lanes-ended-select]', '72')
    const shown = await s.p.waitForSelector('[data-test=lanes-row][data-agent="c-390"]', { timeout: 15000 }).then(() => true, () => false)
    const three = await ended(s.p)
    const url = await s.p.evaluate(() => Object.fromEntries(new URL(window.location.href).searchParams))
    ok(`C181 ${tag}: 72 h shows the lane that ended 30 h ago at ended; the URL keeps it`, shown && url.ended === '72'
      && three.length === 3 && three[2].startsWith('c-390 ended'), { three, url })
    ok(`C183 ${tag}: no page error`, s.errors.length === 0, s.errors)
    await s.ctx.close()

    const zero = await open(browser, vp, PATH)
    const left = await ended(zero.p)
    const sel = await zero.p.$eval('[data-test=lanes-ended-select]', (e) => e.value).catch(() => '')
    const live = await zero.p.$$eval('[data-test=lanes-row]', (els) => els.length).catch(() => 0)
    ok(`C182 ${tag}: default (ended=0) shows no ended row, the select at None`, left.length === 0 && sel === '0' && live === 2, { left, sel, live })
    if (process.env.SHOT_DIR) await zero.p.screenshot({ path: `${process.env.SHOT_DIR}/monitoring-lanes-pipeline-${tag}.png`, fullPage: true })
    ok(`C183b ${tag}: no page error`, zero.errors.length === 0, zero.errors)
    await zero.ctx.close()
  }
} finally {
  await browser.close()
  await server.stop()
}

const failed = results.filter((r) => !r.ok)
console.log(`\n${results.length - failed.length}/${results.length} passed`)
process.exit(failed.length ? 1 : 0)
