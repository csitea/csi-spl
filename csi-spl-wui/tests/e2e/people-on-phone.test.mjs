// SPL-10434 (spec 087 3.6): on a phone a link to People opens the list of
// people (level 1). It showed level 2, one line that asks to pick a person.
//   L  a visit, a /fi visit and a reload of /people     O  one person in all
//   T  an entry an older build tagged level 2, reloaded
//   B  a person's card, then Back (the chevron, the browser)
//   D  /people/<id> opened directly is the card; its chevron shows the list
//   R  the app goes to /people from a card (a person was removed)
//   N  a link to People inside the app, from a channel, twice
//   W  1440 px: the list beside the middle panel, as before
// at 390 and 700 px (the tablet strip, 600..820 px), W at 1440 px.
// Red control (n=1, origin/master 523ee18a7b): 11/29, level 2 with no row.
//   BASE_URL=<generated mock bundle> node tests/e2e/people-on-phone.test.mjs
import { loadPuppeteer } from './lib/proof.mjs'
import { startServer } from './lib/server.mjs'
import { CHROME_LAUNCH_ARGS } from './lib/viewport.mjs'

const results = [], errors = []
const ok = (name, pass, ev) => {
  results.push(pass)
  console.log(`  ${pass ? 'OK  ' : 'FAIL'} ${name}${pass ? '' : ' ' + JSON.stringify(ev)}`)
}

/** What the reader sees: the level, the path, the person rows, the card. */
const read = (p) => p.evaluate(() => {
  const vis = (e) => Boolean(e) && getComputedStyle(e).visibility !== 'hidden' && e.getBoundingClientRect().height > 0
  return {
    level: document.querySelector('.spool-shell')?.getAttribute('data-mobile-level') || '',
    path: location.pathname,
    tab: document.querySelector('[data-testid=sidebar-tab-people]')?.getAttribute('aria-selected') === 'true',
    rows: [...document.querySelectorAll('#sidebar-panel-people a[href*="/people/HUM-"]')].filter(vis).length,
    hint: vis(document.querySelector('[data-test=people-empty]')),
    card: vis(document.querySelector('.person-card')),
    xscroll: document.scrollingElement.scrollWidth > innerWidth,
  }
}).catch(() => ({ level: '', path: '', rows: 0 }))

/** One check: want(state) must hold on two reads in a row within 8 s. */
async function see(p, name, want) {
  let held = false
  let s = await read(p)
  for (const end = Date.now() + 8000; Date.now() < end && !(held && want(s)); s = await read(p)) {
    held = want(s)
    await new Promise((r) => setTimeout(r, 120))
  }
  ok(name, want(s), s)
}
const LIST = (s) => s.level === '1' && s.path.endsWith('/people') && s.tab && s.rows > 0 && !s.hint && !s.xscroll
const CARD = (s) => s.level === '2' && /\/people\/HUM-[^/]+$/.test(s.path) && s.card

const srv = await startServer()
const browser = await (await loadPuppeteer()).launch({ executablePath: process.env.CHROME_PATH || '/usr/bin/google-chrome', headless: true, defaultViewport: null, args: CHROME_LAUNCH_ARGS })

/* each tab is a context of its own, so its history starts at this path */
async function tab(width, path, run) {
  const ctx = await browser.createBrowserContext()
  const p = await ctx.newPage()
  p.on('pageerror', (e) => errors.push(String(e?.message || e)))
  await p.setViewport({ width, height: 860, isMobile: width <= 820, hasTouch: width <= 820 })
  await p.evaluateOnNewDocument(() => {
    try { localStorage.setItem('spool.mock.session', JSON.stringify({ hum: 'HUM-1', email: 'member@example.com', name: 'FirstName LastName', t: 't1' })) } catch { /* opaque origin */ }
  })
  await p.goto(srv.base + path, { waitUntil: 'networkidle2', timeout: 60000 })
  await run(p)
  await ctx.close()
}
const tapRow = (p) => p.evaluate(() => document.querySelector('#sidebar-panel-people a[href*="/people/HUM-"]')?.click())
const tapBack = (p) => p.evaluate(() => [...document.querySelectorAll('.spool-main [data-testid=mobile-back]')].find((e) => e.offsetParent)?.click())
const toPeople = (p) => p.evaluate(() => { void document.querySelector('#__nuxt').__vue_app__.config.globalProperties.$router.push('/people') })

async function phone(w) {
  await tab(w, '/people', async (p) => {
    await see(p, `L ${w} a visit to /people shows the list of people`, LIST)
    await p.reload({ waitUntil: 'networkidle2' })
    await see(p, `L ${w} a reload shows it again`, LIST)
    await p.evaluate(() => history.replaceState({ ...history.state, splLevel: 2 }, ''))
    await p.reload({ waitUntil: 'networkidle2' })
    await see(p, `T ${w} an entry tagged level 2 opens on the list`, LIST)
    for (const [how, back] of [['the chevron', tapBack], ['browser Back', () => p.evaluate(() => history.back())]]) {
      await tapRow(p)
      await see(p, `B ${w} a tap on a person opens the card`, CARD)
      await back(p)
      await see(p, `B ${w} ${how} returns to the list`, LIST)
    }
  })
  await tab(w, '/people/HUM-2', async (p) => {
    await see(p, `D ${w} /people/<id> opened directly is the card`, CARD)
    await tapBack(p)
    await see(p, `D ${w} its chevron shows the list`, (s) => s.level === '1' && s.tab && s.rows > 0)
  })
  await tab(w, '/people/HUM-2', async (p) => {
    await toPeople(p)
    await see(p, `R ${w} the app goes to People from a card: the list`, LIST)
  })
  await tab(w, '/channel/alerts', async (p) => {
    await toPeople(p)
    await see(p, `N ${w} a link to People from a channel shows the list`, LIST)
    await toPeople(p)
    await see(p, `N ${w} the same link again keeps it`, LIST)
  })
}

try {
  for (const w of [390, 700]) await phone(w)
  await tab(390, '/fi/people', async (p) => {
    await see(p, 'L 390 /fi/people shows the list of people', LIST)
    await p.evaluate(() => Object.assign(document.querySelector('#__nuxt').__vue_app__.config.globalProperties.$pinia._s.get('roster'), { roster: { 'box-wui': ['HUM-1'] }, online: ['HUM-1@box-wui'] }))
    await see(p, 'O 390 a workspace with one person lists that one', (s) => LIST(s) && s.rows === 1)
  })
  await tab(1440, '/people', async (p) => {
    await see(p, 'W 1440 the list stands beside the middle panel', (s) => s.path === '/people' && s.tab && s.rows > 0 && s.hint)
    await tapRow(p)
    await see(p, 'W 1440 a person opens beside the list', (s) => s.card && s.rows > 0)
  })
  ok('no page errors', errors.length === 0, errors.slice(0, 3))
} finally {
  await browser.close()
  await srv.stop()
}
const passed = results.filter(Boolean).length
console.log(`\npeople-on-phone: ${passed}/${results.length} passed`)
if (passed !== results.length) process.exit(1)
