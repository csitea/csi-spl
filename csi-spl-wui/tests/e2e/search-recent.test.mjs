// SPL-10436 (PH-18): on a phone the last five searches stand at the top of a
// bare search, newest first; a tap runs one, one control removes them all, and
// a sign-out leaves none of them for the next member. A computer shows none.
// RED CONTROL: on 489be929e8 no list exists, so every phone case fails.
//
//   BASE_URL=<generated mock bundle> node tests/e2e/search-recent.test.mjs
//   SHOT_DIR=<dir>   also writes screenshots there
import { startServer } from './lib/server.mjs'
import { CHROME_LAUNCH_ARGS, setPageViewport } from './lib/viewport.mjs'
import { loadPuppeteer } from './lib/proof.mjs'

const NAV_TIMEOUT = Number(process.env.NAV_TIMEOUT ?? 60000)
const KEY = 'spool.recent-searches'
const PANEL = '[data-testid=search-panel]'
const HELP = `${PANEL} [data-test=search-help]`
const ROW = `${PANEL} [data-test=search-recent-row]`
const CLEAR = `${PANEL} [data-test=search-recent-clear]`
const PHONE = { width: 390, height: 844 }
const NARROW = { width: 360, height: 740 }
const DESKTOP = { width: 1440, height: 900 }
const LONG = 'deploy '.repeat(40).trim()
const QUERIES = ['type:channel one', 'two', 'three', 'four', LONG, 'six', 'two']
const WANT = ['two', 'six', LONG, 'four', 'three']

const results = []
const ok = (name, pass, ev) => {
  results.push(Boolean(pass))
  console.log(`  ${pass ? 'OK  ' : 'FAIL'} ${name}${ev === undefined ? '' : ' ' + JSON.stringify(ev)}`)
}
const same = (a, b) => JSON.stringify(a) === JSON.stringify(b)

const server = await startServer()
const puppeteer = await loadPuppeteer()
const browser = await puppeteer.launch({
  executablePath: process.env.CHROME_PATH || '/usr/bin/google-chrome',
  headless: true,
  args: CHROME_LAUNCH_ARGS,
})
const errors = []
const page = await browser.newPage()
page.on('pageerror', (e) => errors.push(String(e && e.message)))

const signIn = (hum, t) => page.evaluate((s) => localStorage.setItem('spool.mock.session', JSON.stringify(s)), { hum, email: 'member@example.com', name: 'FirstName LastName', t })
const go = (path) => page.goto(server.base + path, { waitUntil: 'load', timeout: NAV_TIMEOUT })
/** a bare search, its help drawn (the list is above it, in the same paint or the next) */
async function bare(locale = '') {
  await go(`${locale && '/' + locale}/search`)
  await page.waitForSelector(HELP, { visible: true, timeout: NAV_TIMEOUT })
  await page.waitForFunction((sel) => document.querySelector(sel).getAnimations().length === 0, { timeout: NAV_TIMEOUT }, PANEL)
}
const rows = () => page.$$eval(ROW, (els) => els.map((e) => e.textContent.trim()))
/** the rows once they are `want`, or as they are at the cap */
async function settled(want) {
  const end = Date.now() + 4000
  let got = await rows()
  while (!same(got, want) && Date.now() < end) {
    await new Promise((r) => setTimeout(r, 50))
    got = await rows()
  }
  return got
}
async function check(name, want) {
  const got = await settled(want)
  ok(name, same(got, want), same(got, want) ? undefined : got)
}
async function answered(q) {
  await page.waitForFunction((sel, want) => {
    const side = document.querySelector(sel)
    return side && side.dataset.q === want && side.querySelector('[data-testid=left-entry], [data-test=side-search-empty]')
  }, { timeout: NAV_TIMEOUT }, PANEL, q)
}
async function run(q) {
  await go(`/search?q=${encodeURIComponent(q)}`)
  await answered(q)
}
const shot = async (name) => { if (process.env.SHOT_DIR) await page.screenshot({ path: `${process.env.SHOT_DIR}/${name}.png` }) }

try {
  await setPageViewport(page, PHONE)
  await go('/login')
  await signIn('HUM-1', 't1')

  await bare()
  await check('nothing searched yet: no list', [])
  for (const q of QUERIES) await run(q)
  await bare()
  await check('390 px: the last five, newest first, the one run twice once', WANT)
  await shot('recent-390')

  const top = await page.evaluate((row, help) => {
    const r = document.querySelector(row)
    return Boolean(r) && r.getBoundingClientRect().bottom <= document.querySelector(help).getBoundingClientRect().top
  }, ROW, HELP)
  ok('the list stands above the help', top)

  for (const [vp, locale] of [[PHONE, ''], [NARROW, ''], [NARROW, 'nl'], [NARROW, 'mk'], [NARROW, 'el'], [NARROW, 'he']]) {
    await setPageViewport(page, vp)
    await bare(locale)
    await settled(WANT)
    const m = await page.evaluate((sel, clear) => {
      const hits = [...document.querySelectorAll(`${sel}, ${clear}`)].map((b) => b.getBoundingClientRect())
      const scroll = document.querySelector('.side-search__scroll')
      const [head, all] = [document.querySelector('.search-recent__head h3'), document.querySelector(clear)].map((e) => e && e.getBoundingClientRect())
      return {
        n: hits.length,
        low: Math.min(...hits.map((r) => r.height)),
        out: hits.filter((r) => r.left < 0 || r.right > innerWidth).length,
        x: scroll.scrollWidth - scroll.clientWidth,
        apart: Boolean(head && all) && (head.right <= all.left || all.right <= head.left),
      }
    }, ROW, CLEAR)
    ok(`${vp.width} px ${locale || 'en'}: each control is >= 44 px and inside the screen`, m.n === 6 && m.low >= 44 && !m.out && m.x <= 0 && m.apart, m)
    await shot(`recent-${vp.width}-${locale || 'en'}`)
  }

  await setPageViewport(page, PHONE)
  await bare()
  const long = (await settled(WANT)).indexOf(LONG)
  if (long >= 0) await (await page.$$(ROW))[long].tap()
  const ran = long >= 0 && await answered(LONG).then(() => true, () => false)
  ok('a tap on the cut long search runs all of it', ran)
  await bare()
  await check('and puts it on top', [LONG, ...WANT.filter((q) => q !== LONG)])

  await signIn('HUM-1', 't2')
  await bare()
  await check('another workspace has its own list', [])
  await run('other workspace')
  await signIn('HUM-2', 't1')
  await bare()
  await check('another member has their own list', [])
  await signIn('HUM-1', 't1')

  await setPageViewport(page, DESKTOP)
  await bare()
  /* narrowed (no reload), the same page draws the list; wide again, it goes */
  await page.setViewport({ width: 800, height: 900 })
  const there = (await settled([LONG, ...WANT.filter((q) => q !== LONG)])).length
  await page.setViewport(DESKTOP)
  const wide = { there, rows: (await settled([])).length, help: Boolean(await page.$(HELP)) }
  ok('1440 px: the help alone', same(wide, { there: 5, rows: 0, help: true }), wide)
  await shot('recent-1440')

  await setPageViewport(page, PHONE)
  await bare()
  await settled([LONG, ...WANT.filter((q) => q !== LONG)])
  const clear = await page.$(CLEAR)
  if (clear) await clear.tap()
  await check('Clear all removes the rows', [])
  await bare()
  ok('and they stay away; the other workspace keeps its own', Boolean(clear) && same(await settled([]), [])
    && same(await page.evaluate((k) => Object.values(JSON.parse(localStorage.getItem(k) || '{}')), KEY), [['other workspace']]))

  /* a sign-out with the answer still on screen, then the next member in the same tab */
  await run('secret plan')
  const before = await page.evaluate((k) => localStorage.getItem(k) || '', KEY)
  await page.evaluate(() => document.querySelector('#__nuxt').__vue_app__.config.globalProperties.$pinia._s.get('session').logout())
  await page.waitForFunction(() => location.pathname.endsWith('/login'), { timeout: NAV_TIMEOUT })
  const after = await page.evaluate((k) => localStorage.getItem(k), KEY)
  ok('sign-out removes them from this browser', before.includes('secret plan') && after === null, { before, after })
  await signIn('HUM-2', 't1')
  await page.evaluate(async () => {
    const g = document.querySelector('#__nuxt').__vue_app__.config.globalProperties
    g.$pinia._s.get('session').adopt({ hum: 'HUM-2', t: 't1' })
    await g.$router.push('/')
  })
  await page.waitForFunction(() => !location.pathname.endsWith('/login'), { timeout: NAV_TIMEOUT })
  /* their own first search is kept: whatever the panel had left was written before it */
  await page.evaluate(() => document.querySelector('#__nuxt').__vue_app__.config.globalProperties.$pinia._s.get('search').openPanel('their own'))
  await answered('their own')
  const kept = () => page.evaluate((k) => localStorage.getItem(k) || '', KEY)
  let next = await kept()
  for (const end = Date.now() + 4000; !next.includes('their own') && Date.now() < end; next = await kept()) await new Promise((r) => setTimeout(r, 50))
  ok('the next member in this tab is not given them', next.includes('their own') && !next.includes('secret plan'), next || undefined)
  ok('no page errors', errors.length === 0, errors.length ? errors.slice(0, 3) : undefined)
} finally {
  await browser.close()
  await server.stop()
}

const failed = results.filter((r) => !r).length
console.log(failed ? `search-recent: ${failed} of ${results.length} FAILED` : `search-recent: all ${results.length} passed`)
process.exit(failed ? 1 : 0)
