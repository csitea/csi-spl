// Spec 209 row E1 (SPL-8771; owner HUM-10, t1 3d9033fa, section 0 lines 1-10):
// the Views section end to end, in a browser on the mock tenant. One person,
// nothing seeded: they save a search, post what it finds, open the view, drag
// the button. The hub's preferences are played here: the order a drop PUTs is
// what the session hands the next load.
//
//   1440, 390  Views is right after Channels on the rail; a search saved as a
//              view; the view opened again finds the topics posted after the
//              save; Open in search opens the panel with the saved line; Views
//              dragged below Issues stays there after a reload
//   1440       list, hits and topic are three columns; each keeps its own width
//              beside Channels'; ArrowDown in column 2 previews the second hit, the focus kept
//   390        the three are three levels, one at a time, each the screen wide
//
// Every step reports by itself, so one that fails does not hide the next.
// RED CONTROLS: before the section (no row W1) every step fails; a preview that focuses
// its message fails the ArrowDown step, one that shows nothing every step on column 3.
//
//   BASE_URL=<generated mock bundle> node tests/e2e/views-section.test.mjs
import { startServer } from './lib/server.mjs'
import { CHROME_LAUNCH_ARGS } from './lib/viewport.mjs'
import { loadPuppeteer } from './lib/proof.mjs'

const NAV = Number(process.env.NAV_TIMEOUT ?? 60000)
const WAIT = 20000
const id = (x) => `[data-testid=${x}]`
const LINE = 'harvestplan'
const POSTS = [`${LINE} first field`, `${LINE} second field`]
const RAIL = `${id('sidebar-rail')} [data-reorder-id]`
const HIT = '[data-test=view-hit]'
const PANE = 'aside.live-pane'
const NEW = '[data-test=new-topic-composer]'
const PANEL_LINE = `${id('search-panel')} .side-search__q code`

const results = []
/* one step: `run` answers [passed, evidence]; a throw is a failure with its reason */
async function step(name, run) {
  const [pass, ev] = await run().catch((e) => [false, String(e.message).split('\n')[0]])
  results.push({ name, ok: Boolean(pass) })
  console.log(`  ${pass ? 'OK  ' : 'FAIL'} ${name} ${JSON.stringify(ev)}`)
}
const sleep = (ms) => new Promise((r) => setTimeout(r, ms))
/* read until want(value) holds, WAIT ms at most (a cap for a busy box); the last read is returned either way */
async function until(read, want = Boolean) {
  const end = Date.now() + WAIT
  let v = await read()
  while (!want(v) && Date.now() < end) {
    await sleep(60)
    v = await read()
  }
  return v
}
/* a wait that is part of the verdict: what did not come fails the step */
async function must(what, read, want = Boolean) {
  const v = await until(read, want)
  if (!want(v)) throw new Error(`${what}: ${JSON.stringify(v)}`)
  return v
}
const see = (p, sel) => p.waitForSelector(sel, { visible: true, timeout: WAIT })
const shown = (p, sel) => p.$$eval(sel, (els) => els.some((e) => e.checkVisibility()))
const gone = (p, sel) => must(`${sel} is gone`, async () => !await shown(p, sel))
/* the app is up and takes clicks. A read that throws is a page that loads again: the app does that
   by itself when a chunk fails, as when a container's start changes the box's network */
const ready = (p) => must('the app is up', () => p.evaluate(() => {
  const app = document.querySelector('#__nuxt')?.__vue_app__?.$nuxt
  return app?.isHydrating === false && !app['~restoreDeferredRoute']
}).catch(() => false))
const text = (p, sel) => p.$eval(sel, (e) => e.textContent.trim()).catch(() => '')

async function open(browser, base, width) {
  const ctx = await browser.createBrowserContext()
  const p = await ctx.newPage()
  const phone = width < 821
  await p.setViewport({ width, height: phone ? 844 : 900, isMobile: phone, hasTouch: phone })
  await p.evaluateOnNewDocument(() => {
    if (!localStorage.getItem('spool.mock.session')) localStorage.setItem('spool.mock.session', JSON.stringify({ hum: 'HUM-1', email: 'member@example.com', name: 'FirstName LastName', t: 't1' }))
  })
  const hub = { order: null }
  await p.setRequestInterception(true)
  p.on('request', (r) => {
    if (r.method() !== 'PUT' || !/\/preferences(\?|$)/.test(r.url())) return void r.continue()
    const body = JSON.parse(r.postData() || '{}')
    if (body.rail_order) hub.order = body.rail_order
    void r.respond({ status: 200, contentType: 'application/json', body: '{"ok":true}' })
  })
  await p.goto(`${base}/search?q=${LINE}`, { waitUntil: 'load', timeout: NAV })
  await ready(p)
  const press = async (sel) => {
    const el = await see(p, sel)
    await (phone ? el.tap() : el.click())
  }
  return { p, ctx, hub, press, phone }
}

const railOf = (p) => p.$$eval(RAIL, (els) => els.map((e) => e.dataset.reorderId))
const push = (p, path) => p.evaluate((x) => document.querySelector('#__nuxt').__vue_app__.config.globalProperties.$router.push(x), path)
const hits = (p) => p.$$eval(HIT, (els) => els.filter((e) => e.checkVisibility()).map((e) => e.textContent))
const active = (p) => p.$$eval(HIT, (els) => els.findIndex((e) => e.getAttribute('aria-selected') === 'true'))
/* a phone's rail is on its first level only */
async function toViews({ p, phone }) {
  if (phone) await push(p, '/')
  await see(p, id('sidebar-tab-views'))
  await p.$eval(id('sidebar-tab-views'), (e) => e.click())
  await see(p, `${id('view-row')} a`)
}
async function openView(s) {
  await toViews(s)
  await s.press(`${id('view-row')} a`)
  await see(s.p, '[data-test=views-view]')
}

async function save({ p, press }) {
  await press(id('search-save-view'))
  await see(p, id('view-dialog-name'))
  await press(id('view-dialog-save'))
  await gone(p, id('view-dialog'))
  await press(id('side-search-close'))
  const kept = await p.evaluate(() => JSON.parse(localStorage.getItem('spool.mock.views') || '[]').map((v) => v.q))
  return [kept.join() === LINE, { kept }]
}
async function post({ p, press }, body) {
  await press('[data-test=feed-header-new-topic]')
  await see(p, `${NEW} textarea`)
  await p.type(`${NEW} textarea`, body)
  await must('Send is on', () => p.$eval(`${NEW} ${id('send')}`, (e) => e.getAttribute('aria-disabled')), (v) => v === 'false')
  await press(`${NEW} ${id('send')}`)
  await gone(p, NEW)
}
async function reruns(s) {
  const { p } = s
  await openView(s)
  await see(p, id('view-zero-hits'))
  await push(p, '/channel/alerts')
  for (const body of POSTS) await post(s, body)
  await openView(s)
  const found = await until(() => hits(p), (v) => v.length === 2)
  return [found.length === 2 && POSTS.every((b) => found.some((h) => h.includes(b))), { before: 0, found }]
}
async function openInSearch({ p, press }) {
  await press(id('view-open-search'))
  const line = await until(() => text(p, PANEL_LINE))
  const pass = line === LINE && await shown(p, id('search-panel'))
  await press(id('side-search-close'))
  await gone(p, id('search-panel'))
  return [pass, { line }]
}

/* the left and the right edge of what is on the screen, in reading order */
const edges = (p, list = 'nav.sidebar') => p.evaluate((sels) => sels.map((s) => {
  const e = [...document.querySelectorAll(s)].find((x) => x.checkVisibility())
  const r = e?.getBoundingClientRect()
  return r && r.width ? [Math.round(r.left), Math.round(r.right)] : null
}), [list, '.feed-col', PANE])
const wide = ([l, r]) => r - l
async function threeColumns({ p, press }) {
  await press(HIT)
  const c = await until(() => edges(p), (v) => v.every(Boolean))
  const pass = c.every(Boolean) && c.every((x) => wide(x) >= 200) && c[0][1] <= c[1][0] + 1 && c[1][1] <= c[2][0] + 1
  return [pass && await shown(p, id('sidebar-views')), { columns: c }]
}
const listAndTopic = async (p) => { const c = await edges(p); return [c[0], c[2]].map((x) => x && wide(x)) }
/* a divider dragged 80 px to the right */
async function resize(p, pane) {
  const r = await (await see(p, id('pane-divider-' + pane))).boundingBox()
  const [x, y] = [r.x + r.width / 2, r.y + r.height / 2]
  await p.mouse.move(x, y)
  await p.mouse.down()
  await p.mouse.move(x + 80, y, { steps: 4 })
  await p.mouse.up()
}
async function ownWidths(s) {
  const { p } = s
  const topic = await p.evaluate((b) => document.querySelector('#__nuxt').__vue_app__.config.globalProperties.$pinia._s.get('channel').messages.find((m) => m.body === b).task_id, POSTS[0])
  const inChannels = async () => {
    await push(p, `/channel/alerts?topic=${topic}`)
    await must('Channels is on the screen', () => shown(p, id('sidebar-panel-channels')))
    await see(p, PANE)
    return listAndTopic(p)
  }
  const inViews = async () => { await openView(s); await s.press(HIT); await see(p, PANE) }
  const first = await inChannels()
  await inViews()
  const start = await until(() => listAndTopic(p), (v) => v.join() === first.join())
  await resize(p, 'topic') // first: a wider list would squeeze a wide topic
  await resize(p, 'sidebar')
  const want = [first[0] + 80, first[1] - 80].join()
  const views = await until(() => listAndTopic(p), (v) => v.join() === want)
  const channels = await until(inChannels, (v) => v.join() === first.join())
  await inViews()
  const back = await until(() => listAndTopic(p), (v) => v.join() === views.join())
  return [start.join() === first.join() && views.join() === want && channels.join() === first.join() && back.join() === views.join(), { first, start, views, channels, back }]
}
/* one key, pressed once column 3 shows the first hit. The page records every focus column 3 takes
   (the list's keeper takes it back at once) and every message marked as shown (after its focus) */
async function arrowDown({ p, press }) {
  await p.evaluate((sel) => {
    const { took, marked } = window.__seen = { took: [], marked: [] }
    document.addEventListener('focusin', (e) => { if (e.target.closest(sel)) took.push(e.target.className || e.target.tagName) }, true)
    new MutationObserver((all) => { for (const { target: t } of all) if (t.matches(`${sel} .search-focus`)) marked.push(t.textContent) })
      .observe(document.body, { subtree: true, attributeFilter: ['class'] })
  }, PANE)
  await press(HIT)
  const rows = await hits(p)
  const [one, two] = rows[0].includes(POSTS[0]) ? POSTS : [...POSTS].reverse()
  const shows = (at, body, other) => must(`hit ${at + 1} in column 3`, async () => {
    const seen = await p.evaluate((sel, body, other) => {
      const pane = document.querySelector(sel)?.textContent || ''
      const { took, marked } = window.__seen
      return { shown: pane.includes(body), other: pane.includes(other), marked: marked.some((m) => m.includes(body)), inList: Boolean(document.activeElement?.closest('[data-test=view-hit-list]')), took }
    }, PANE, body, other)
    return { active: await active(p), ...seen }
  }, (v) => v.active === at && v.shown && !v.other && v.marked)
  const before = await shows(0, one, two)
  await p.keyboard.press('ArrowDown')
  const after = await shows(1, two, one)
  return [rows.length === 2 && rows[1].includes(two) && before.inList && after.inList && !after.took.length, { hits: rows.length, before, after }]
}
async function threeLevels(s) {
  const { p } = s
  /* the list itself: the rail's strip stays above every level */
  const widths = async () => (await edges(p, id('sidebar-views'))).map((x) => (x ? wide(x) : 0))
  const only = (at) => until(widths, (v) => v.every((w, i) => (i === at ? w === 390 : w === 0)))
  await toViews(s)
  const seen = [await only(0)]
  await s.press(`${id('view-row')} a`)
  seen.push(await only(1))
  await s.press(`${HIT} .side-hit__text`)
  seen.push(await only(2))
  await p.goBack()
  seen.push(await only(1))
  return [seen.join(';') === '390,0,0;0,390,0;0,0,390;0,390,0', { seen }]
}

/* Views from its place to just past Issues: the mouse, or a finger held first */
async function dragBelowIssues(s) {
  const { p, hub, phone } = s
  if (phone) await push(p, '/')
  await see(p, id('sidebar-tab-views'))
  await p.$eval(id('sidebar-tab-channels'), (e) => { e.click(); e.scrollIntoView({ inline: 'start', block: 'nearest' }) })
  const mid = (x) => p.$eval(`${RAIL}[data-reorder-id=${x}]`, (e) => { const r = e.getBoundingClientRect(); return { x: r.left + r.width / 2, y: r.top + r.height / 2 } })
  let [last, same] = [-1, 0]
  await must('the strip is at rest', async () => { const { x } = await mid('views'); same = x === last ? same + 1 : 0; last = x; return same }, (n) => n >= 5)
  const [a, b] = [await mid('views'), await mid('issues')]
  const to = (i) => [a.x + ((b.x - a.x + (phone ? 4 : 0)) * i) / 6, a.y + ((b.y - a.y + (phone ? 0 : 4)) * i) / 6]
  const [down, move, up] = phone
    ? [() => p.touchscreen.touchStart(a.x, a.y), (x, y) => p.touchscreen.touchMove(x, y), () => p.touchscreen.touchEnd()]
    : [async () => { await p.mouse.move(a.x, a.y); await p.mouse.down() }, (x, y) => p.mouse.move(x, y), () => p.mouse.up()]
  const was = await railOf(p)
  await down()
  /* the hold that makes a press a drag (450 ms), on the page's own clock: its timer is due first */
  if (phone) await p.evaluate(() => new Promise((r) => setTimeout(r, 500)))
  for (let i = 1; i <= 6; i++) await move(...to(i))
  await up()
  const below = (r) => r.indexOf('views') === r.indexOf('issues') + 1
  const dropped = await until(() => railOf(p), below)
  const order = await until(async () => hub.order, Boolean)
  /* the hub's part: the next load's session carries the order it was sent */
  await p.evaluate((o) => localStorage.setItem('spool.mock.session', JSON.stringify({ ...JSON.parse(localStorage.getItem('spool.mock.session')), rail_order: o })), order)
  await p.reload({ waitUntil: 'load', timeout: NAV })
  await ready(p)
  await see(p, id('sidebar-tab-views'))
  const after = await railOf(p)
  return [!below(was) && below(dropped) && Boolean(order) && after.join() === dropped.join(), { was, dropped, after }]
}

async function journey(browser, base, width) {
  const s = await open(browser, base, width)
  const { p } = s
  const at = (name, run) => step(`${width}: ${name}`, () => run(s))
  await at('Views is right after Channels on the rail', async () => {
    const rail = await until(() => railOf(p), (r) => r.length > 0)
    return [rail.indexOf('channels') === 0 && rail.indexOf('views') === 1, { rail }]
  })
  await at('a search is saved as a view', save)
  await at('opening the view again finds the two topics posted after the save', reruns)
  if (s.phone) {
    await at('the list, the hits and the topic are three levels, each the screen wide', threeLevels)
  } else {
    await at('the list, the hits and the topic are three columns side by side', threeColumns)
    await at('ArrowDown in column 2 previews the second hit in column 3', arrowDown)
    await at('Views starts from Channels\' widths, then each keeps its own', ownWidths)
  }
  await at('Open in search opens the panel with the saved line', openInSearch)
  await at('Views dragged below Issues stays there after a reload', dragBelowIssues)
  await s.ctx.close()
}

const srv = await startServer()
const browser = await (await loadPuppeteer()).launch({ executablePath: process.env.CHROME_PATH || '/usr/bin/google-chrome', headless: true, defaultViewport: null, args: CHROME_LAUNCH_ARGS })
try {
  await Promise.all([1440, 390].map((w) => journey(browser, srv.base, w)))
} finally {
  await browser.close()
  await srv.stop()
}
const failed = results.filter((r) => !r.ok)
console.log(`views-section: ${results.length - failed.length}/${results.length} passed`)
process.exit(failed.length || results.length !== 14 ? 1 : 0)
