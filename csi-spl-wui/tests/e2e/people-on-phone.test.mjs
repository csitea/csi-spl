// SPL-10434: on a phone a link to People opens the list of people. A direct
// visit or a reload of /people showed the middle panel alone, one line that
// asks to pick a person, with the list a level below it.
//
//   L  a visit, a locale visit and a reload of /people: level 1, the People
//      section selected, person rows on screen
//   T  an entry an older build tagged level 2 opens on the list on a reload
//   B  a person's card, then Back (the chevron, the browser): the list again
//   D  /people/<id> opened directly is the card; the chevron shows the list
//   N  a link to People inside the app, from a channel: the list of people
//   R  the app going to People from a card (a person was removed): the list
//   O  a workspace with one person lists that one
//   W  1440 px: the list beside the middle panel, as before
// L, T, B, D, R and N at 390 and at 700 px (the tablet strip, 600..820 px).
//
// Red control: on origin/master every L, T, R, N, O cell fails (level 2).
//
//   BASE_URL=<generated mock bundle> node tests/e2e/people-on-phone.test.mjs
//   OUT=<dir> also writes a screenshot per width
import { createRequire } from 'node:module'
import { pathToFileURL } from 'node:url'
import { join } from 'node:path'
import { startServer } from './lib/server.mjs'
import { CHROME_LAUNCH_ARGS } from './lib/viewport.mjs'

const NAV_TIMEOUT = Number(process.env.NAV_TIMEOUT ?? 60000)
const OUT = process.env.OUT || ''
const PHONES = [{ width: 390, height: 844 }, { width: 700, height: 900 }]
const results = []
const ok = (name, pass, ev) => {
  results.push({ name, ok: pass })
  console.log(`  ${pass ? 'OK  ' : 'FAIL'} ${name}${pass || ev === undefined ? '' : ' ' + JSON.stringify(ev)}`)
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

/** What the reader sees: the level, the path, the person rows and the card. */
const read = (p) => p.evaluate(() => {
  const vis = (e) => Boolean(e) && getComputedStyle(e).visibility !== 'hidden' && e.getBoundingClientRect().width > 0 && e.getBoundingClientRect().height > 0
  const rows = [...document.querySelectorAll('#sidebar-panel-people a[href*="/people/HUM-"]')].filter(vis)
  return {
    level: document.querySelector('.spool-shell')?.getAttribute('data-mobile-level') || '',
    path: location.pathname,
    tab: document.querySelector('[data-testid=sidebar-tab-people]')?.getAttribute('aria-selected') === 'true',
    rows: rows.length,
    hint: vis(document.querySelector('[data-test=people-empty]')),
    card: vis(document.querySelector('.person-card')),
    xscroll: document.scrollingElement.scrollWidth > innerWidth,
  }
}).catch(() => ({ level: '', path: '', rows: 0 }))

/** Polls until want(state) holds on two reads in a row; the last state after `max` ms. */
async function until(p, want, max = 8000) {
  const end = Date.now() + max
  let held = false
  let s = await read(p)
  while (Date.now() < end) {
    const now = want(s)
    if (now && held) return s
    held = now
    await new Promise((r) => setTimeout(r, 120))
    s = await read(p)
  }
  return s
}

const isList = (s) => s.level === '1' && s.path.endsWith('/people') && s.tab && s.rows > 0 && !s.hint && !s.xscroll
const isCard = (s) => s.level === '2' && /\/people\/HUM-[^/]+$/.test(s.path) && s.card
const expectList = async (p, name) => { const s = await until(p, isList); ok(name, isList(s), s) }
const expectCard = async (p, name) => { const s = await until(p, isCard); ok(name, isCard(s), s) }

const srv = await startServer()
const browser = await launch()
const errors = []
/* each tab is its own history: a cell starts from about:blank */
async function tab(viewport, path, member = 'HUM-1') {
  const ctx = await browser.createBrowserContext()
  const p = await ctx.newPage()
  p.setDefaultNavigationTimeout(NAV_TIMEOUT)
  p.on('pageerror', (e) => errors.push(String(e?.message || e)))
  const phone = viewport.width <= 820
  await p.setViewport({ ...viewport, isMobile: phone, hasTouch: phone })
  await p.evaluateOnNewDocument((hum) => {
    try { localStorage.setItem('spool.mock.session', JSON.stringify({ hum, email: 'member@example.com', name: 'FirstName LastName', t: 't1' })) } catch { /* opaque origin */ }
  }, member)
  await p.goto(srv.base + path, { waitUntil: 'networkidle2' })
  return { p, close: () => ctx.close() }
}
const tapRow = (p) => p.evaluate(() => document.querySelector('#sidebar-panel-people a[href*="/people/HUM-"]')?.click())
const tapBack = (p) => p.evaluate(() => [...document.querySelectorAll('.spool-main [data-testid=mobile-back]')].find((e) => e.offsetParent)?.click())
const follow = (p, path) => p.evaluate((to) => { void document.querySelector('#__nuxt').__vue_app__.config.globalProperties.$router.push(to) }, path)

async function phoneCells(vp) {
  const w = vp.width
  const a = await tab(vp, '/people')
  await expectList(a.p, `L ${w} a visit to /people shows the list of people`)
  if (OUT) await a.p.screenshot({ path: join(OUT, `people-${w}.png`) })
  await a.p.reload({ waitUntil: 'networkidle2' })
  await expectList(a.p, `L ${w} a reload shows it again`)
  await a.p.evaluate(() => history.replaceState({ ...history.state, splLevel: 2 }, ''))
  await a.p.reload({ waitUntil: 'networkidle2' })
  await expectList(a.p, `T ${w} an entry tagged level 2 opens on the list`)
  await tapRow(a.p)
  await expectCard(a.p, `B ${w} a tap on a person opens the card`)
  await tapBack(a.p)
  await expectList(a.p, `B ${w} the chevron returns to the list`)
  await tapRow(a.p)
  await until(a.p, isCard)
  await a.p.evaluate(() => history.back())
  await expectList(a.p, `B ${w} browser Back returns to the list`)
  await a.close()

  const d = await tab(vp, '/people/HUM-2')
  await expectCard(d.p, `D ${w} /people/<id> opened directly is the card`)
  await tapBack(d.p)
  const s = await until(d.p, (x) => x.level === '1' && x.tab && x.rows > 0)
  ok(`D ${w} its chevron shows the list`, s.level === '1' && s.tab && s.rows > 0, s)
  await d.close()

  /* what a removal does once the person is gone: the page goes to /people */
  const r = await tab(vp, '/people/HUM-2')
  await until(r.p, isCard)
  await follow(r.p, '/people')
  await expectList(r.p, `R ${w} from a card the app's own way to People is the list`)
  await r.close()

  const n = await tab(vp, '/channel/alerts')
  await until(n.p, (x) => x.level === '2')
  await follow(n.p, '/people')
  await expectList(n.p, `N ${w} a link to People from a channel shows the list of people`)
  await follow(n.p, '/people')
  await expectList(n.p, `N ${w} the same link again keeps it`)
  await n.close()
}

try {
  for (const vp of PHONES) await phoneCells(vp)

  const fi = await tab(PHONES[0], '/fi/people')
  await expectList(fi.p, 'L 390 /fi/people shows the list of people')
  /* one person: the roster the sidebar reads holds the reader alone */
  await fi.p.evaluate(() => {
    const roster = document.querySelector('#__nuxt').__vue_app__.config.globalProperties.$pinia._s.get('roster')
    roster.roster = { 'box-wui': ['HUM-1'] }
    roster.online = ['HUM-1@box-wui']
  })
  const one = await until(fi.p, (s) => isList(s) && s.rows === 1)
  ok('O 390 a workspace with one person lists that one', isList(one) && one.rows === 1, one)
  await fi.close()

  const wide = await tab({ width: 1440, height: 900 }, '/people')
  const beside = (s) => s.path === '/people' && s.tab && s.rows > 0 && s.hint
  const w = await until(wide.p, beside)
  ok('W 1440 the list stands beside the middle panel, as before', beside(w), w)
  await tapRow(wide.p)
  const c = await until(wide.p, (s) => s.card && s.rows > 0)
  ok('W 1440 a person opens beside the list', c.card && c.rows > 0, c)
  await wide.close()

  ok('no page errors', errors.length === 0, errors.slice(0, 3))
} finally {
  await browser.close()
  await srv.stop()
}

const failed = results.filter((r) => !r.ok)
console.log(`\npeople-on-phone: ${results.length - failed.length}/${results.length} passed`)
if (failed.length) process.exit(1)
