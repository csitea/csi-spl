// Spec 209 row W1 (SPL-8766; owner HUM-10, t1 3d9033fa: "add the views
// section", "just after the channels button by default"): the Views rail
// button and its empty section, in a browser.
//
//   1440  Views is the second rail tab; a click opens /views with its own
//         left panel (Favorites | Tags) beside the middle pane; the tabs'
//         click and arrow keys; a /views/t/ and a /views/v/ link pick their
//         tab; Channels on the rail brings the conversation back; an order
//         stored before Views draws it right after Channels; the pane width
//         starts from Channels'; dragging moves it; an address the section
//         does not have is not found; Channels picked while the Views page
//         still loads keeps the reader on the channel (the last pick wins)
//   390, 360  a tap shows the list at level 1; the tabs are 44 px targets;
//         no sideways scroll; in every shipped locale the two tab names are
//         whole and no text leaves the panel
//
// RED CONTROL: on origin/master there is no sidebar-tab-views: the first
// check fails and the run stops there.
//
//   BASE_URL=<generated mock bundle> node tests/e2e/views-rail.test.mjs
import { createRequire } from 'node:module'
import { readdirSync } from 'node:fs'
import { pathToFileURL } from 'node:url'
import { startServer } from './lib/server.mjs'
import { CHROME_LAUNCH_ARGS } from './lib/viewport.mjs'

const NAV = Number(process.env.NAV_TIMEOUT ?? 90000)
const STEP = 15000
const TAB = '[data-testid=sidebar-tab-views]'
const LOCALES = readdirSync(new URL('../../i18n/locales', import.meta.url)).map((f) => f.replace('.json', '')).sort()
const SESSION = { hum: 'HUM-1', email: 'member@example.com', name: 'FirstName LastName', t: 't1' }
/* the rail as stored before Views, Channels not first */
const STORED = ['issues', 'dm', 'channels', 'topics', 'flow', 'archive', 'events', 'people', 'agents', 'boxes', 'calendar', 'monitoring', 'reporting', 'notes', 'expenses']

const results = []
function check(name, pass, ev) {
  results.push({ name, ok: Boolean(pass) })
  console.log(`  ${pass ? 'OK  ' : 'FAIL'} ${name}${ev === undefined ? '' : ' ' + JSON.stringify(ev)}`)
  return pass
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

const sleep = (ms) => new Promise((r) => setTimeout(r, ms))
/* read until want(value) holds or ms pass; the last read is returned either way */
async function until(read, want, ms = STEP) {
  const end = Date.now() + ms
  let v = await read()
  while (!want(v) && Date.now() < end) {
    await sleep(100)
    v = await read()
  }
  return v
}

async function open(browser, base, path, { width, touch = false, order, before }) {
  const p = await browser.newPage()
  if (before) await before(p)
  await p.setViewport({ width, height: 844, isMobile: touch, hasTouch: touch })
  await p.evaluateOnNewDocument((s) => localStorage.setItem('spool.mock.session', JSON.stringify(s)), order ? { ...SESSION, rail_order: order } : SESSION)
  await p.goto(`${base}${path}`, { waitUntil: 'networkidle2', timeout: NAV })
  await p.waitForSelector('[data-testid=sidebar-rail] [data-reorder-id]', { timeout: NAV })
  return p
}

const railOf = (p) => p.$$eval('[data-testid=sidebar-rail] [data-reorder-id]', (els) => els.map((e) => e.getAttribute('data-reorder-id')))
/* what the reader sees of the section, in one read */
const state = (p) => p.evaluate(() => {
  const seen = (sel) => Boolean(document.querySelector(sel)?.checkVisibility({ visibilityProperty: true }))
  return {
    path: location.pathname,
    tab: document.querySelector('[data-testid=sidebar-rail] [aria-selected=true]')?.getAttribute('data-reorder-id') || '',
    sub: document.querySelector('[data-testid=views-tabs] [aria-selected=true]')?.dataset.testid || '',
    panel: seen('[data-testid=sidebar-panel-views]'),
    favorites: seen('[data-testid=views-panel-favorites]'),
    tags: seen('[data-testid=views-panel-tags]'),
    channels: seen('[data-testid=sidebar-panel-channels]'),
    page: ['views-index', 'views-view', 'views-tag'].find((x) => seen(`[data-test=${x}]`)) || '',
    title: document.querySelector('.feed-col[data-test^=views-] h2')?.textContent.trim() || '',
    focus: document.activeElement?.dataset?.testid || '',
    wide: document.documentElement.scrollWidth > innerWidth,
  }
})
const at = (p, want) => until(() => state(p), want)
const push = (p, path) => p.evaluate((x) => document.querySelector('#__nuxt').__vue_app__.config.globalProperties.$router.push(x), path)

async function desktop(browser, base) {
  const p = await open(browser, base, '/channel/feedback', { width: 1440 })
  const rail = await railOf(p)
  if (!check('1440: Views is the second rail tab, right after Channels', rail[0] === 'channels' && rail[1] === 'views', { rail })) return p.close()
  await p.click(TAB)
  let s = await at(p, (v) => v.page === 'views-index' && v.favorites)
  check('1440: a click opens /views, its own list beside the middle pane', s.path === '/views' && s.tab === 'views' && s.panel && !s.channels && s.page === 'views-index' && s.title === 'Views', s)
  check('1440: Favorites is the open tab, Tags the other', s.sub === 'views-tab-favorites' && s.favorites && !s.tags, s)
  await p.click('[data-testid=views-tab-tags]')
  s = await at(p, (v) => v.tags)
  check('1440: a click on Tags shows its panel, the page stays', s.tags && !s.favorites && s.path === '/views', s)
  await p.keyboard.press('ArrowLeft')
  s = await at(p, (v) => v.favorites && v.focus === 'views-tab-favorites')
  check('1440: an arrow key moves to Favorites, the focus with it', s.favorites && s.focus === 'views-tab-favorites', s)
  await p.keyboard.press('End')
  s = await at(p, (v) => v.tags && v.focus === 'views-tab-tags')
  check('1440: End goes to the last tab', s.tags && s.focus === 'views-tab-tags', s)

  await push(p, '/views/v/11111111-1111-4111-8111-111111111111')
  s = await at(p, (v) => v.page === 'views-view' && v.favorites)
  check('1440: a view link shows its page and Favorites', s.page === 'views-view' && s.favorites && s.tab === 'views', s)
  await push(p, '/views/t/billing,q4-plan')
  s = await at(p, (v) => v.page === 'views-tag' && v.tags)
  check('1440: a tag link names its tags and shows Tags', s.page === 'views-tag' && s.tags && s.title === '#billing + #q4-plan', s)

  await push(p, '/views')
  await at(p, (v) => v.page === 'views-index')
  await p.click('[data-testid=sidebar-tab-channels]')
  s = await at(p, (v) => v.channels && v.path === '/channel/feedback')
  check('1440: Channels on the rail brings the conversation back', s.channels && !s.panel && s.path === '/channel/feedback', s)

  /* the drag: Views (second) pulled one place down */
  const box = (id) => p.$eval(`[data-testid=sidebar-rail] [data-reorder-id=${id}]`, (e) => { const r = e.getBoundingClientRect(); return { x: r.left + r.width / 2, y: r.top + r.height / 2 } })
  const from = await box('views')
  const to = await box('dm')
  await p.mouse.move(from.x, from.y)
  await p.mouse.down()
  for (let i = 1; i <= 6; i++) await p.mouse.move(from.x, from.y + ((to.y - from.y + 4) * i) / 6)
  const mid = await until(() => railOf(p), (r) => r[2] === 'views', 5000)
  check('1440: Views is dragged like any other tab', mid[1] === 'dm' && mid[2] === 'views', { mid })
  await p.mouse.up()
  await p.close()

  const q = await open(browser, base, '/views', { width: 1440, order: STORED })
  const old = await until(() => railOf(q), (r) => r[0] === 'issues')
  check('1440: an order stored before Views draws it right after Channels', old[0] === 'issues' && old.indexOf('views') === old.indexOf('channels') + 1 && old.at(-1) === 'archive', { old })
  s = await at(q, (v) => v.page === 'views-index' && v.favorites)
  check('1440: a cold load of /views opens the section', s.tab === 'views' && s.favorites && s.page === 'views-index', s)
  await q.close()

  const r = await open(browser, base, '/views/t/billing', { width: 1440 })
  s = await at(r, (v) => v.page === 'views-tag' && v.tags)
  check('1440: a cold tag link opens on Tags', s.page === 'views-tag' && s.tags && s.title === '#billing', s)
  await r.close()
  const n = await browser.newPage()
  await n.setViewport({ width: 1440, height: 844 })
  await n.goto(`${base}/views/x/y`, { waitUntil: 'networkidle2', timeout: NAV })
  const lost = await until(() => n.evaluate(() => document.body.innerText.includes('The page does not exist') && !document.querySelector('[data-test^=views-]')), Boolean)
  check('1440: an address the section does not have is not found', lost)
  await n.close()
}

/* the page of Views is held on its way while Channels is picked: it may not
   arrive afterwards. The held requests prove the page was still loading, so
   nothing may answer its scripts before the hold sees them: a context of its
   own, no HTTP cache, no service worker, whatever the cases before it loaded.
   Scripts are told by type, not by name: `nuxi dev` serves the page as a .vue
   address, and a .js filter held nothing there. */
async function lastPick(browser, base) {
  const ctx = await browser.createBrowserContext()
  const held = []
  let hold = false
  const p = await open(ctx, base, '/channel/feedback', { width: 1440, before: async (page) => {
    await page.setBypassServiceWorker(true)
    await page.setCacheEnabled(false)
    await page.setRequestInterception(true)
    page.on('request', (r) => { if (hold && r.resourceType() === 'script') held.push(r); else void r.continue() })
  } })
  /* the channel's own late scripts are in: what is held next is Views' */
  await p.waitForNetworkIdle({ idleTime: 1000, timeout: STEP })
  hold = true
  await p.click(TAB)
  const loading = await until(() => state(p), (v) => held.length > 0 || v.path === '/views')
  if (!check('1440: the Views page is held while it loads (nothing held: the next check would test nothing)', held.length > 0 && loading.path === '/channel/feedback' && loading.tab === 'views', { held: held.length, path: loading.path, tab: loading.tab })) return ctx.close()
  await p.click('[data-testid=sidebar-tab-channels]')
  hold = false
  await Promise.all(held.map((r) => r.continue()))
  await p.waitForNetworkIdle({ idleTime: 1000, timeout: STEP })
  const s = await state(p)
  check('1440: Channels picked while the Views page loads stays on the channel', s.path === '/channel/feedback' && s.tab === 'channels' && s.channels && !s.panel, { held: held.length, ...s })
  /* control: with nothing on its way the same two clicks still open Views */
  await p.click(TAB)
  const v = await at(p, (x) => x.page === 'views-index' && x.favorites)
  check('1440: control: Views picked last opens /views', v.path === '/views' && v.tab === 'views', v)
  await ctx.close()
}

/* Channels' stored width is Views' first one; then each keeps its own */
async function widths(browser, base) {
  const p = await browser.newPage()
  await p.setViewport({ width: 1440, height: 844 })
  await p.evaluateOnNewDocument((s) => {
    localStorage.setItem('spool.mock.session', JSON.stringify(s))
    if (!localStorage.getItem('spool.pane-widths')) localStorage.setItem('spool.pane-widths', JSON.stringify({ views: { default: { sidebar: 260 }, channel: { sidebar: 340 } } }))
  }, SESSION)
  await p.goto(`${base}/channel/feedback`, { waitUntil: 'networkidle2', timeout: NAV })
  if (!(await p.$(TAB))) { check('1440 widths: the Views tab is there', false); return p.close() }
  const sidebar = () => p.$eval('nav.sidebar', (e) => Math.round(e.getBoundingClientRect().width))
  const ch = await until(sidebar, (w) => w === 340)
  await p.click(TAB)
  await at(p, (v) => v.favorites)
  const vw = await until(sidebar, (w) => w === ch)
  check('1440: a Views pane never resized is as wide as Channels\'', ch === 340 && vw === 340, { ch, vw })
  await p.close()
}

/* the section at level 1 on a phone; a locale's texts are whole */
const fit = (p) => p.evaluate(() => {
  const tabs = [...document.querySelectorAll('[data-testid=views-tabs] [role=tab]')]
  const panel = document.querySelector('[data-testid=sidebar-views]')?.getBoundingClientRect()
  const text = [...document.querySelectorAll('.views-empty, [data-testid=views-tags]')].find((e) => e.checkVisibility())?.getBoundingClientRect()
  return {
    lang: document.documentElement.lang,
    raw: /\bviews\.|sidebar\.views/.test(document.querySelector('[data-testid=sidebar-panel-views]')?.textContent || ''),
    tabs: tabs.map((e) => ({ t: e.textContent.trim(), h: Math.round(e.getBoundingClientRect().height), cut: e.scrollWidth > e.clientWidth })),
    inside: Boolean(panel && text && text.left >= panel.left - 1 && text.right <= panel.right + 1 && text.height > 0),
    wide: document.documentElement.scrollWidth > innerWidth,
  }
})
async function phone(browser, base, width) {
  for (const code of LOCALES) {
    const tag = `${width} ${code}`
    /* its own context: the language cookie of the locale before would redirect / */
    const ctx = await browser.createBrowserContext()
    const p = await open(ctx, base, code === 'en' ? '/' : `/${code}`, { width, touch: true })
    if (!(await p.$(TAB))) { check(`${tag}: the Views tab is there`, false); await ctx.close(); return }
    await p.$eval(TAB, (e) => e.click())
    const s = await at(p, (v) => v.favorites)
    if (code === 'en') check(`${tag}: a tap shows the list at level 1`, s.tab === 'views' && s.panel && s.favorites && !s.channels && s.page === '', s)
    for (const id of ['favorites', 'tags']) {
      await p.$eval(`[data-testid=views-tab-${id}]`, (e) => e.click())
      await at(p, (v) => v[id])
      const f = await until(() => fit(p), (v) => v.inside) // each tab reads its list first (rows W2, W3)
      check(`${tag}: ${id} fits, whole tab names, 44 px targets`, f.lang.startsWith(code) && !f.raw && f.inside && !f.wide && f.tabs.length === 2 && f.tabs.every((x) => x.t && x.h >= 44 && !x.cut), f)
    }
    await ctx.close()
  }
}

const srv = await startServer()
const browser = await launch()
try {
  await desktop(browser, srv.base)
  if (results.every((r) => r.ok)) {
    await lastPick(browser, srv.base)
    await widths(browser, srv.base)
    await phone(browser, srv.base, 390)
    await phone(browser, srv.base, 360)
  }
} finally {
  await browser.close()
  await srv.stop()
}
const failed = results.filter((r) => !r.ok)
console.log(`views-rail: ${results.length - failed.length}/${results.length} passed`)
if (failed.length) {
  console.log(failed.map((r) => '  FAIL ' + r.name).join('\n'))
  process.exit(1)
}
