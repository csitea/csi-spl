// SPL-7507 (owner HUM-10, t1 05778bc9, msg db394e71): the Qto grid view's body
// rows alternate in shade (zebra banding) by their VISIBLE position, so a column sort
// (ascending and descending) and a filter re-shade from the first row shown.
// Seeds a six-item document through the mock hub, opens it as ?view=grid and
// reads each visible row's computed background after every step: row 1, 3, 5
// share one shade, row 2, 4, 6 the other, and the two shades differ. Desktop
// and phone. RED on a grid with no alternating shades (every row the same background).
//
//   BASE_URL=<generated bundle> node tests/e2e/qto-grid-alternating-rows.test.mjs
import { createRequire } from 'node:module'
import { pathToFileURL } from 'node:url'
import { startServer } from './lib/server.mjs'
import { CHROME_LAUNCH_ARGS } from './lib/viewport.mjs'

const NAV_TIMEOUT = Number(process.env.NAV_TIMEOUT ?? 60000)
const STEP = 10000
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
        defaultViewport: { width: 1280, height: 800 },
        args: CHROME_LAUNCH_ARGS,
      })
    } catch { /* next */ }
  }
  throw new Error('puppeteer-core not resolvable: set PUPPETEER_CORE')
}

/* outline order; "keep" is in the text of four of them, so the filter hides two */
const ITEMS = [
  ['Fig', 'first keep'], ['Apple', 'second'], ['Date', 'third keep'],
  ['Banana', 'fourth'], ['Egg', 'fifth keep'], ['Cherry', 'sixth keep'],
]

/** the visible rows' titles, once they equal want; null on a timeout */
async function titlesAre(p, want) {
  return p.waitForFunction((want) => {
    const got = [...document.querySelectorAll('[data-test=ws-grid-row]')]
      .filter((r) => r.getBoundingClientRect().height > 0)
      .map((r) => r.querySelector('[data-test=ws-grid-title]')?.textContent?.trim())
    return JSON.stringify(got) === JSON.stringify(want)
  }, { timeout: STEP }, want).then(() => true).catch(() => false)
}

/** the visible rows' computed backgrounds, top to bottom */
const shades = (p) => p.evaluate(() => [...document.querySelectorAll('[data-test=ws-grid-row]')]
  .filter((r) => r.getBoundingClientRect().height > 0)
  .map((r) => getComputedStyle(r).backgroundColor))

/** true when the rows alternate A, B, A, B ... from the first one shown */
function alternates(bg) {
  if (bg.length < 3 || bg[0] === bg[1]) return false
  return bg.every((c, i) => c === bg[i % 2])
}

async function check(p, label, want) {
  const shown = await titlesAre(p, want)
  const bg = await shades(p)
  ok(`${label}: rows ${want.join(', ')}; they alternate from row 1`, shown && alternates(bg), { shown, bg })
}

async function run(browser, base, vp) {
  const p = await browser.newPage()
  await p.setViewport(vp)
  await p.goto(base + '/workspace/docs', { waitUntil: 'networkidle2', timeout: NAV_TIMEOUT })
  await p.waitForFunction(() => typeof window.__wsDocTreeCall === 'function', { timeout: NAV_TIMEOUT })
  const doc = await p.evaluate(async (items) => {
    const call = window.__wsDocTreeCall
    const d = await call('POST', '', { title: 'Zebra grid' })
    let rev = d.rev
    let ord = 0
    for (const [title, body] of items) {
      const r = await call('POST', `/${d.id}/items`, { rev, anchor: d.root, where: 'child', ord: ++ord, title, body })
      rev = r.rev
    }
    return d.id
  }, ITEMS)
  await p.goto(base + `/workspace/docs?doc=${doc}&view=grid`, { waitUntil: 'networkidle2', timeout: NAV_TIMEOUT })
  await p.waitForSelector('[data-test=ws-grid-row]', { visible: true, timeout: STEP }).catch(() => null)
  const at = `${vp.width}px`
  const titles = ITEMS.map(([t]) => t)
  await check(p, `${at} outline order`, titles)
  await p.click('[data-test=ws-grid-sort-title]')
  const asc = [...titles].sort()
  await check(p, `${at} sorted by title`, asc)
  await p.click('[data-test=ws-grid-sort-title]')
  const desc = [...asc].reverse()
  await check(p, `${at} sorted by title, descending`, desc)
  await p.type('[data-test=ws-grid-filter]', 'keep')
  const kept = desc.filter((t) => ITEMS.find(([x]) => x === t)[1].includes('keep'))
  await check(p, `${at} filtered on "keep"`, kept)
  await p.close()
}

const server = await startServer()
const browser = await launch()
try {
  await run(browser, server.base, { width: 1280, height: 800 })
  await run(browser, server.base, { width: 390, height: 844, isMobile: true, hasTouch: true })
} finally {
  await browser.close()
  await server.stop()
}

const failed = results.filter((r) => !r.ok).length
console.log(failed ? `qto-grid-alternating-rows: ${failed} FAILED` : `qto-grid-alternating-rows: all ${results.length} passed`)
process.exit(failed ? 1 : 0)
