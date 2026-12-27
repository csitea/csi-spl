// SPL-9716 (owner HUM-10, t1 96cccb6b msg ef2cbff5): "The list of hte issues
// disappears from time to time. A long discussion with having done issues ,
// must not have an empty issues list in the issues slider - they all should be
// there ."
//
// In a real browser on the mock tenant, desktop (1440 px) and phone (360 px),
// the discussion TOPIC that three archived issues link (done, diss, todo):
//   1 the row shows, folded: "3 issues (0 open)"
//   2 unfolded, all three chips, each with the word "Archived", in the
//     aria-label too; the row does not make the page scroll sideways
//   3 a click on an archived chip opens that issue
//   4 with 40 open issues beside them (more than the Issues tab's page of 30):
//     "43 issues (40 open)", 43 chips, the archived three last
//   5 a first read that fails, a second that works: the row shows, the
//     discussion not opened again
//   6 (desktop) every try fails: 5 reads, then none; "online" brings the row
//   7 a discussion no issue links still shows no row
//   8 no page errors
// CONTROL: before SPL-9716 the read left archived issues out, so 1-3 find no
// row and 4 counts 40; a failed read was final, so 5 and 6 find no row.
//
// A read fails here by the mock hub's own parse of the query: the page's
// URLSearchParams throws a 503 for "discussion=<TOPIC>" while __failReads > 0,
// so the same case runs on a bundle from before the fix.
//
// Run:
//   BASE_URL=<generated bundle> node tests/e2e/topic-issue-row-archived.test.mjs   # what CI does
//   SHOTS=<dir> also writes the row folded and unfolded, per width
import { createRequire } from 'node:module'
import { pathToFileURL } from 'node:url'
import { startServer } from './lib/server.mjs'
import { CHROME_LAUNCH_ARGS, setPageViewport } from './lib/viewport.mjs'

const NAV_TIMEOUT = Number(process.env.NAV_TIMEOUT ?? 60000)
const WIDTHS = [1440, 360]
const TOPIC = 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa'
const UNLINKED = 'cccccccc-cccc-4ccc-8ccc-cccccccccccc'
const ROW = '[data-test=topic-issue-chips]'
const FOLD = '[data-test=topic-issue-chips-toggle]'
const CHIP = '[data-test=topic-issue-chip]'
const PANE = '[data-test=topic-section] [data-test=topic-heading]'
const DUE = [{ title: 'ended well', status: 'done' }, { title: 'dropped', status: 'diss' }, { title: 'put away undone', status: 'todo' }]

const results = []
const ok = (name, pass, ev) => {
  results.push(pass)
  console.log(`  ${pass ? 'OK  ' : 'FAIL'} ${name}${ev === undefined ? '' : ' ' + JSON.stringify(ev)}`)
}

async function launch() {
  const require = createRequire(import.meta.url)
  const spec = process.env.PUPPETEER_CORE || 'puppeteer-core'
  const mod = await import(pathToFileURL(spec.startsWith('/') ? spec : require.resolve(spec)).href)
  return (mod.default ?? mod).launch({
    executablePath: process.env.CHROME_PATH || '/usr/bin/google-chrome',
    headless: true, defaultViewport: null, args: CHROME_LAUNCH_ARGS,
  })
}

/* a page of its own storage: `seed` more open issues, the three DUE ones archived, the first `fail` reads refused */
async function newPage(browser, W, { seed = 0, fail = 0 } = {}) {
  const ctx = await browser.createBrowserContext()
  const p = await ctx.newPage()
  await setPageViewport(p, { width: W, height: W > 820 ? 900 : 780 })
  const errors = []
  p.on('pageerror', (e) => errors.push(String(e && e.message)))
  await p.evaluateOnNewDocument((due, seed, fail, topic) => {
    try {
      localStorage.setItem('spool.mock.session', JSON.stringify({ hum: 'HUM-1', email: 'dev@example.com', name: 'FirstName LastName', t: 't1' }))
      localStorage.setItem('spool.mock.issues-seed', String(seed))
      localStorage.setItem('spool.mock.issues-due', JSON.stringify(due))
      localStorage.setItem('spool.mock.issues-archived', JSON.stringify(due.map((_, k) => `SPL-${seed + 2 + k}`)))
    } catch { /* private mode */ }
    window.__failReads = fail
    window.__reads = 0
    const Real = window.URLSearchParams
    window.URLSearchParams = class extends Real {
      constructor(init) {
        if (typeof init === 'string' && init.includes(`discussion=${topic}`)) {
          window.__reads++
          if (window.__failReads > 0) {
            window.__failReads--
            throw Object.assign(new Error('spool 503 unavailable'), { status: 503, token: 'unavailable' })
          }
        }
        super(init)
      }
    }
  }, DUE, seed, fail, TOPIC)
  return { p, errors, close: () => ctx.close() }
}

const openTopic = async (p, base, id) => {
  await p.goto(`${base}/t/${id}`, { waitUntil: 'networkidle2', timeout: NAV_TIMEOUT })
  await p.waitForSelector(PANE, { visible: true, timeout: NAV_TIMEOUT })
}
const rowText = (p, timeout = 10000) => p.waitForSelector(FOLD, { visible: true, timeout })
  .then((h) => h.evaluate((b) => b.textContent.replace(/\s+/g, ' ').trim())).catch(() => '')
const chipsOf = async (p) => {
  await p.click(FOLD).catch(() => {})
  await p.waitForSelector(CHIP, { visible: true, timeout: 5000 }).catch(() => {})
  return p.$$eval(CHIP, (cs) => cs.map((c) => ({ key: c.dataset.key, text: c.textContent.replace(/\s+/g, ' ').trim(), aria: c.getAttribute('aria-label') })))
}
async function shot(p, name) {
  if (process.env.SHOTS) await p.screenshot({ path: `${process.env.SHOTS}/${name}.png` })
}

async function archivedRow(browser, base, W) {
  const { p, errors, close } = await newPage(browser, W)
  await openTopic(p, base, TOPIC)
  const line = await rowText(p)
  ok(`1 ${W}: a discussion whose issues are all archived shows its row, none open`, line === '3 issues (0 open)', line)
  await shot(p, `row-folded-${W}`)
  const chips = await chipsOf(p)
  const wide = await p.evaluate(() => document.documentElement.scrollWidth - document.documentElement.clientWidth)
  await shot(p, `row-unfolded-${W}`)
  ok(`2 ${W}: unfolded, all three chips say Archived, in the aria-label too, and nothing scrolls sideways`,
    chips.length === 3 && chips.every((c) => / Archived$/.test(c.text) && /^Linked issue SPL-\d+: (done|diss|todo), Archived$/.test(c.aria)) && wide <= 0, { chips, wide })
  await p.click(`${CHIP}[data-key="SPL-2"]`).catch(() => {})
  const opened = await p.waitForFunction((title) => new URLSearchParams(location.search).get('issue') === 'SPL-2' &&
    document.querySelector('[data-test=issue-discussions]') &&
    (document.body.innerText.includes(title) || [...document.querySelectorAll('input, textarea')].some((i) => i.value === title)),
  { timeout: 10000 }, DUE[0].title).then(() => true).catch(() => false)
  ok(`3 ${W}: a click on an archived chip opens that issue`, opened, await p.evaluate(() => location.pathname + location.search))
  await openTopic(p, base, UNLINKED)
  /* the row's read ends after the pane is drawn: give it its time before counting none */
  await new Promise((r) => setTimeout(r, 1500))
  ok(`7 ${W}: a discussion no issue links shows no row`, await p.$(ROW) === null)
  ok(`8 ${W}: no page errors`, errors.length === 0, errors)
  await close()
}

async function manyIssues(browser, base, W) {
  const { p, close } = await newPage(browser, W, { seed: 40 })
  await openTopic(p, base, TOPIC)
  const line = await rowText(p)
  const chips = await chipsOf(p)
  const last = chips.slice(-3).map((c) => c.key).sort()
  ok(`4 ${W}: 40 open and 3 archived issues: all 43 counted and drawn, the archived ones last`,
    line === '43 issues (40 open)' && chips.length === 43 && last.join() === 'SPL-42,SPL-43,SPL-44' && chips.slice(0, 40).every((c) => !/Archived/.test(c.text)),
    { line, n: chips.length, last })
  await close()
}

async function failedReads(browser, base, W) {
  const one = await newPage(browser, W, { fail: 1 })
  await openTopic(one.p, base, TOPIC)
  const line = await rowText(one.p)
  ok(`5 ${W}: the first read fails, the row still comes, the discussion not opened again`, line === '3 issues (0 open)',
    { line, reads: await one.p.evaluate(() => window.__reads) })
  await one.close()
  if (W < 821) return
  const all = await newPage(browser, W, { fail: 1000 })
  await openTopic(all.p, base, TOPIC)
  await all.p.waitForFunction(() => window.__reads >= 5, { timeout: 25000 }).catch(() => {})
  /* the pause after the 5th would be longer than any before it (8 s): none comes */
  await new Promise((r) => setTimeout(r, 9000))
  const tries = await all.p.evaluate(() => { window.__failReads = 0; return window.__reads })
  const before = await all.p.$(ROW)
  await all.p.evaluate(() => window.dispatchEvent(new Event('online')))
  const back = await rowText(all.p)
  ok(`6 ${W}: every try fails: 5 reads and no more, then "online" brings the row`, tries === 5 && before === null && back === '3 issues (0 open)', { tries, back })
  await all.close()
}

const server = await startServer()
const browser = await launch()
try {
  for (const W of WIDTHS) {
    console.log(`-- ${W} px`)
    await archivedRow(browser, server.base, W)
    await manyIssues(browser, server.base, W)
    await failedReads(browser, server.base, W)
  }
} finally {
  await browser.close()
  await server.stop()
}
const failed = results.filter((r) => !r).length
console.log(`\n${results.length - failed}/${results.length} passed`)
process.exit(failed ? 1 : 0)
