// SPL-9203 (owner HUM-10, t1 ea77bd23 msgs 4e61c524, 2eb5b432: "when I
// perform a search , the url has to change so that the it will reflect he
// search I am having", "by copying the url from the search and running a
// different browser [...] I should be able to save the same search results";
// spec 197 FR-US-18). In a real browser on the mock tenant:
//  - an Omnibox search writes ?q= on the page that is open; refining it
//    replaces the address, no history entry;
//  - that address in a fresh browser context opens the same hits;
//  - a preview keeps it; the X, a hit opened for real and a rail section
//    take it out; Back after those shows no search nobody asked for;
//  - /search?q=&sort= keeps the search in the address on home;
//  - the docs grid's own ?q= filter is no search;
//  - a phone's tapped hit has an address without the search, Back has it.
// RED CONTROL: on the base (origin/master) step 1 fails, ?q= is never written.
//
//   BASE_URL=<generated mock bundle> node tests/e2e/search-url.test.mjs
import { startServer } from './lib/server.mjs'
import { CHROME_LAUNCH_ARGS } from './lib/viewport.mjs'
import { loadPuppeteer } from './lib/proof.mjs'

const NAV_TIMEOUT = Number(process.env.NAV_TIMEOUT ?? 60000)
const BOX = '[data-test=top-bar-omnibox] textarea'
const PANEL = '[data-testid=search-panel]'
const HIT = `${PANEL} [data-testid=left-entry]`
const LIST = `${PANEL} [data-testid=left-list][data-mode=search]`
const CAL = `${HIT}[data-type=calendars]`
const X = `${PANEL} [data-testid=side-search-close]`

const results = []
const ok = (name, pass, ev) => {
  results.push({ name, ok: Boolean(pass) })
  console.log(`  ${pass ? 'OK  ' : 'FAIL'} ${name}${ev === undefined ? '' : ' ' + JSON.stringify(ev)}`)
}

async function until(fn, ms = 6000) {
  const end = Date.now() + ms
  let v = await fn()
  while (!v && Date.now() < end) {
    await new Promise((r) => setTimeout(r, 50))
    v = await fn()
  }
  return v
}

const server = await startServer()
const puppeteer = await loadPuppeteer()
const browser = await puppeteer.launch({
  executablePath: process.env.CHROME_PATH || '/usr/bin/google-chrome',
  headless: true,
  defaultViewport: { width: 1440, height: 900 },
  args: CHROME_LAUNCH_ARGS,
})
const errors = []

/** a page of its own browser context: no storage shared with any other */
async function reader(viewport) {
  const ctx = await browser.createBrowserContext()
  const p = await ctx.newPage()
  if (viewport) await p.setViewport(viewport)
  p.on('pageerror', (e) => errors.push(String(e && e.message)))
  await p.evaluateOnNewDocument(() => {
    try {
      localStorage.setItem('spool.mock.session', JSON.stringify({ hum: 'HUM-1', email: 'member@example.com', name: 'FirstName LastName', t: 't1' }))
    } catch { /* opaque origin on the very first document */ }
  })
  const at = () => new URL(p.url())
  return {
    p, at,
    q: () => at().searchParams.get('q'),
    path: () => at().pathname,
    go: (to) => p.goto(new URL(to, server.base).href, { waitUntil: 'networkidle2', timeout: NAV_TIMEOUT }),
    hits: () => p.$$eval(HIT, (els) => els.map((e) => e.getAttribute('data-key'))),
    hitsShown: () => until(() => p.$(HIT)),
    panel: () => p.$eval(PANEL, (el) => el.getClientRects().length > 0).catch(() => false),
    async search(line) {
      await p.waitForSelector(BOX, { visible: true, timeout: NAV_TIMEOUT })
      await p.click(BOX)
      await p.$eval(BOX, (el) => { el.value = ''; el.dispatchEvent(new Event('input', { bubbles: true })) })
      await p.type(BOX, line)
      await p.$eval('[data-test=omnibox-search]', (el) => el.click())
    },
  }
}

try {
  const a = await reader()
  await a.go('/channel/lobby')
  await a.search('/s green')
  await a.hitsShown()
  await until(() => a.q())
  ok('1 an Omnibox search writes ?q= on the page that is open', a.q() === 'green' && a.path().endsWith('/channel/lobby'), { url: a.p.url() })

  const len = await a.p.evaluate(() => history.length)
  await a.search('/s type:cal')
  await until(() => a.q() === 'type:cal')
  await until(async () => (await a.hits()).some((k) => k.startsWith('calendars:')))
  ok('2 a refined search replaces it, no history entry', a.q() === 'type:cal' && (await a.p.evaluate(() => history.length)) === len, { url: a.p.url(), len })

  const want = await a.hits()
  const b = await reader()
  await b.go(a.p.url())
  await b.hitsShown()
  ok('3 the copied address in a fresh browser context opens the same hits', want.length > 0 && JSON.stringify(await b.hits()) === JSON.stringify(want) && b.q() === 'type:cal' && await b.panel(), { want, got: await b.hits(), url: b.p.url() })
  await b.p.reload({ waitUntil: 'networkidle2', timeout: NAV_TIMEOUT })
  await b.hitsShown()
  ok('4 a reload keeps the search', JSON.stringify(await b.hits()) === JSON.stringify(want) && b.q() === 'type:cal', { url: b.p.url() })

  await a.p.click(CAL)
  await until(() => a.path().endsWith('/calendar') && a.q())
  ok('5 a preview moves the page and keeps the search in the address', a.path().endsWith('/calendar') && Boolean(a.at().searchParams.get('event')) && a.q() === 'type:cal' && await a.panel(), { url: a.p.url() })
  await a.p.click(X)
  await until(() => a.q() === null)
  ok('6 the X takes the search out, the rest of the address stays', a.q() === null && Boolean(a.at().searchParams.get('event')) && !(await a.panel()), { url: a.p.url() })

  await b.p.click(CAL)
  await until(() => b.path().endsWith('/calendar') && b.q())
  await b.p.$eval(LIST, (el) => el.focus())
  await b.p.keyboard.press('Enter')
  await until(async () => !(await b.p.$(PANEL)) && b.q() === null)
  ok('7 a hit opened for real: the search is out of the address', b.q() === null && b.path().endsWith('/calendar') && !(await b.p.$(PANEL)), { url: b.p.url() })

  await b.go('/channel/lobby')
  await b.search('/s green')
  await until(() => b.q() === 'green')
  await b.p.click('[data-testid=sidebar-tab-dm]')
  await until(async () => !(await b.p.$(PANEL)) && b.q() === null)
  ok('8 a section picked on the rail ends the search, address included', b.q() === null && !(await b.p.$(PANEL)), { url: b.p.url() })

  await b.go('/search?q=green&sort=relevance')
  await b.hitsShown()
  await until(() => !b.path().endsWith('/search') && b.q())
  ok('9 a /search?q=&sort= link: home, the panel, the search kept in the address', !b.path().endsWith('/search') && b.q() === 'green' && b.at().searchParams.get('sort') === 'relevance' && await b.panel(), { url: b.p.url() })

  await b.go('/workspace/docs?view=grid&q=1')
  await until(() => b.p.$('[data-test=ws-grid-filter]'))
  ok('10 the docs grid keeps its own ?q= filter: no search opens', b.q() === '1' && !(await b.p.$(PANEL)) && Boolean(await b.p.$('[data-test=ws-grid-filter]')), { url: b.p.url() })

  const m = await reader({ width: 390, height: 844, isMobile: true, hasTouch: true })
  await m.go('/channel/lobby?q=green')
  await m.hitsShown()
  const link = m.p.url()
  ok('11 phone: the address opens the search', m.q() === 'green' && await m.panel(), { url: link })
  await m.p.$eval(`${HIT}[data-type=messages]`, (el) => el.click())
  await until(async () => !(await m.panel()) && m.p.url() !== link)
  ok('12 phone: a tapped hit shows, its address names no search', !(await m.panel()) && m.q() === null, { url: m.p.url() })
  await m.p.evaluate(() => history.back())
  await until(async () => (await m.panel()) && m.q() === 'green')
  ok('13 phone: Back shows the list again, the search in the address', await m.panel() && m.q() === 'green', { url: m.p.url() })

  ok('14 no page errors', errors.length === 0, errors)
} finally {
  await browser.close()
  await server.stop()
}
const failed = results.filter((x) => !x.ok).length
console.log(`search-url: ${results.length - failed}/${results.length} passed`)
process.exit(failed ? 1 : 0)
