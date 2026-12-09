// SPL-7584 (owner HUM-10, csitea #laskut a221b6c4, msg 47b589aa): "why the
// sorting by Meta is not allowed, it should be because the sum:<<number>>
// would have allowed the sorting by sums". Seeds a document through the mock
// hub whose items hold mixed sum values (a decimal comma, a point, spaces as
// thousands separators, a negative, one item without a sum), opens it as
// ?view=grid and picks "sum" in the Meta column's sort control: the rows sort
// by the sums as numbers, the Meta sort button turns it descending with the
// row without a sum still last, the shades follow the sorted rows, a Meta
// filter narrows inside the sort, and the empty choice goes back to document
// order. RED on a grid with no Meta sort control.
//
//   BASE_URL=<generated bundle> node tests/e2e/qto-grid-meta-sort.test.mjs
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

/* [title, attrs], in document order */
const ITEMS = [
  ['Hotel', { sum: '1 441,41', category: 'travel' }],
  ['Notes', {}],
  ['Train', { sum: '200', category: 'travel' }],
  ['Refund', { sum: '-5', category: 'travel' }],
  ['Lunch', { sum: '99,9', category: 'food' }],
  ['Laptop', { sum: '1 000.50', category: 'office' }],
]
const DOC_ORDER = ['Hotel', 'Notes', 'Train', 'Refund', 'Lunch', 'Laptop']
const KEY = '[data-test=ws-grid-sort-meta-key]'
const BTN = '[data-test=ws-grid-sort-meta]'

async function seed(p) {
  return p.evaluate(async (items) => {
    const call = window.__wsDocTreeCall
    const d = await call('POST', '', { title: 'Sums grid' })
    let rev = d.rev
    let ord = 0
    for (const [title, attrs] of items) {
      const r = await call('POST', `/${d.id}/items`, { rev, anchor: d.root, where: 'child', ord: ++ord, title, body: '' })
      rev = r.rev
      if (Object.keys(attrs).length) await call('PATCH', `/${d.id}/items/${r.item}`, { rev: 1, field: 'attrs', value: JSON.stringify(attrs) })
    }
    return d.id
  }, ITEMS)
}

const readTitles = (p) => p.evaluate(() => [...document.querySelectorAll('[data-test=ws-grid-row]')]
  .map((r) => r.querySelector('[data-test=ws-grid-title]')?.textContent?.trim()))

/** the rows' titles once they equal want; the last seen list on a timeout */
async function titlesAre(p, want) {
  const hit = await p.waitForFunction((want) => JSON.stringify([...document.querySelectorAll('[data-test=ws-grid-row]')]
    .map((r) => r.querySelector('[data-test=ws-grid-title]')?.textContent?.trim())) === JSON.stringify(want),
  { timeout: STEP }, want).then(() => true).catch(() => false)
  return hit ? true : await readTitles(p)
}

async function step(p, label, want) {
  const got = await titlesAre(p, want)
  ok(`${label}: rows ${want.join(', ')}`, got === true, got === true ? undefined : got)
}

/** every odd visible row carries the alternate shade, no even one does */
const shadesFollow = (p) => p.evaluate(() => [...document.querySelectorAll('[data-test=ws-grid-row]')]
  .every((r, i) => r.classList.contains('wsgrid__row--alt') === (i % 2 === 1)))

async function run(browser, base) {
  const p = await browser.newPage()
  await p.goto(base + '/workspace/docs', { waitUntil: 'networkidle2', timeout: NAV_TIMEOUT })
  await p.waitForFunction(() => typeof window.__wsDocTreeCall === 'function', { timeout: NAV_TIMEOUT })
  const doc = await seed(p)
  await p.goto(base + `/workspace/docs?doc=${doc}&view=grid`, { waitUntil: 'networkidle2', timeout: NAV_TIMEOUT })
  await step(p, 'the grid opens in document order', DOC_ORDER)

  const keys = await p.waitForSelector(KEY, { visible: true, timeout: STEP })
    .then(() => p.$eval(KEY, (s) => [...s.options].map((o) => o.value)), () => null)
  ok('the Meta column offers the keys the rows hold', JSON.stringify(keys) === JSON.stringify(['', 'category', 'sum']), keys)
  if (!keys) return p.close()

  await p.select(KEY, 'sum')
  await step(p, 'picking sum sorts by the sums as numbers, the row without one last', ['Refund', 'Lunch', 'Train', 'Laptop', 'Hotel', 'Notes'])
  const asc = await p.$eval('[data-test=ws-grid-col-meta]', (th) => th.getAttribute('aria-sort'))
  ok('the Meta header says ascending', asc === 'ascending', asc)
  ok('the shades follow the sorted rows', await shadesFollow(p))

  await p.click(BTN)
  await step(p, 'the Meta sort button turns it descending, the row without a sum still last', ['Hotel', 'Laptop', 'Train', 'Lunch', 'Refund', 'Notes'])

  await p.type('[data-test=ws-grid-filter-meta]', 'travel')
  await step(p, 'a Meta filter narrows inside the sort', ['Hotel', 'Train', 'Refund'])
  ok('the shades follow the narrowed rows', await shadesFollow(p))
  await p.click('[data-test=ws-grid-filter-clear]')
  await step(p, 'clearing the filters keeps the sort', ['Hotel', 'Laptop', 'Train', 'Lunch', 'Refund', 'Notes'])

  await p.select(KEY, '')
  await step(p, 'the empty choice goes back to document order', DOC_ORDER)
  await p.close()
}

const server = await startServer()
const browser = await launch()
try {
  await run(browser, server.base)
} finally {
  await browser.close()
  await server.stop()
}

const failed = results.filter((r) => !r.ok).length
console.log(failed ? `qto-grid-meta-sort: ${failed} FAILED` : `qto-grid-meta-sort: all ${results.length} passed`)
process.exit(failed || !results.length ? 1 : 0)
