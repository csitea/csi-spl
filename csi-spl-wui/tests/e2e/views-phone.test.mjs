// Spec 209 row W4 (SPL-8769; section 7.1): the Views section on a phone,
// 390x844, in a browser on the mock tenant.
//
//   levels   1 the list -> 2 the hits -> 3 a topic, one panel at a time; Back
//            (the browser's and the chevron) walks 3 -> 2 -> 1; the same from a
//            tag, back on the Tags tab; an issue jumps and Back returns to
//            level 2, then 1; a view's own address opens level 2 with the list
//            under it
//   44 px    EVERY control of the section, not a list of names: both tabs, a
//            row's sheet, the three dialogs, the hits and a hit's sheet, no
//            view yet, no hit, a deleted view, a failed search
//   order    Move up and Move down from the row's sheet; a finger's drag moves
//            nothing; the ⋯ is shown without a hover; a row with no ⋯ (the
//            built-in view has none, row W5) is still a 44 px target
//   16 px    the dialog's fields, so iOS does not zoom
//
// RED CONTROLS: without ViewHitList.vue's `.side-hit__open` rule the chosen
// hit's Open is under 44 px; without its `.side-hit__menu` rule the ⋯ of the
// issue is mid-row and takes the tap meant for the hit. Without ViewsPane.vue's
// `.views-landing > a` rule the deleted view's link is 21 px high.
// `.views-row__more { opacity: 0 }` with a :hover rule (a hover-only ⋯) fails
// the ⋯ check.
//
//   BASE_URL=<generated mock bundle> node tests/e2e/views-phone.test.mjs
import { startServer } from './lib/server.mjs'
import { CHROME_LAUNCH_ARGS } from './lib/viewport.mjs'
import { loadPuppeteer } from './lib/proof.mjs'

const NAV = Number(process.env.NAV_TIMEOUT ?? 60000)
const id = (x) => `[data-testid=${x}]`
const TOPIC = 'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb'
const ISSUE_TASK = '00000000-0000-4000-8000-000000000001'
const uid = (n) => `11111111-1111-4111-8111-00000000000${n}`
const HIT = (key) => `[data-test=view-hit][data-key="${key}"] .side-hit__text`
const VIEWS = [['Billing', 'tag:billing'], ['Nothing', 'tag:no-such-tag'], ['Third', 'tag:q4']]
  .map(([name, q], i) => ({ view_id: uid(i + 1), name, q, sort: 'newest', types: null }))
const SEED = {
  'spool.mock.session': { hum: 'HUM-1', email: 'member@example.com', name: 'FirstName LastName', t: 't1' },
  'spool.mock.views': VIEWS,
  'spool.mock.topic-tags': { [TOPIC]: ['billing', 'q4'], [ISSUE_TASK]: ['billing'] },
}

const results = []
function check(name, pass, ev) {
  results.push({ name, ok: Boolean(pass) })
  console.log(`  ${pass ? 'OK  ' : 'FAIL'} ${name}${ev === undefined ? '' : ' ' + JSON.stringify(ev)}`)
}
const sleep = (ms) => new Promise((r) => setTimeout(r, ms))
/* read until want(value) holds or ms pass; the last read is returned either way */
async function until(read, want = Boolean, ms = 20000) {
  const end = Date.now() + ms
  let v = await read()
  while (!want(v) && Date.now() < end) {
    await sleep(60)
    v = await read()
  }
  return v
}
const shown = (p, sel) => p.$eval(sel, (e) => e.checkVisibility()).catch(() => false)

async function open(browser, base, path, seed = {}) {
  const ctx = await browser.createBrowserContext()
  const p = await ctx.newPage()
  await p.setViewport({ width: 390, height: 844, isMobile: true, hasTouch: true })
  await p.evaluateOnNewDocument((s) => {
    for (const [k, v] of Object.entries(s)) if (!localStorage.getItem(k)) localStorage.setItem(k, JSON.stringify(v))
  }, { ...SEED, ...seed })
  await p.goto(base + path, { waitUntil: 'networkidle2', timeout: NAV })
  return { p, ctx }
}

/* the level, and which of the three panels are on the screen */
const state = (p) => p.evaluate(() => {
  const vis = (s) => [...document.querySelectorAll(s)].filter((e) => e.checkVisibility())
  return {
    level: Number(document.querySelector('.spool-shell')?.dataset.mobileLevel || 0),
    list: vis('[data-testid=sidebar-views]').length > 0,
    tab: vis('[data-testid=views-tabs] [aria-selected=true]').map((e) => e.id).join(),
    hits: vis('[data-test=view-hit]').length,
    active: vis('[data-test=view-hit][aria-selected=true]').map((e) => e.dataset.key).join(),
    topic: vis('aside.live-pane').length > 0,
    path: location.pathname,
  }
})
const at = (p, want) => until(() => state(p), want)
const one = (s) => [s.list, s.hits > 0, s.topic].filter(Boolean).length === 1

/* every control inside `roots` that a finger can reach, under 44 px either way */
const small = (p, roots) => p.evaluate((list) => {
  const sel = 'a[href], button, input, select, textarea, [role=button], [role=tab], [role=menuitem]'
  const all = [...new Set(list.flatMap((r) => [...document.querySelectorAll(r)]).flatMap((r) => [...r.querySelectorAll(sel)]))]
    .filter((e) => e.checkVisibility({ opacityProperty: true, visibilityProperty: true }))
  return {
    n: all.length,
    small: all.map((e) => { const b = e.getBoundingClientRect(); return [e.dataset.testid || e.dataset.test || e.textContent.trim().slice(0, 24), Math.round(b.width * 10) / 10, Math.round(b.height * 10) / 10] })
      .filter(([, w, h]) => w < 44 || h < 44),
    wide: document.documentElement.scrollWidth > innerWidth,
  }
}, roots)
const PANEL = [id('sidebar-views')]
const MAIN = ['.views-cols']
/* `n`: the fewest controls the surface has, so an empty read never passes; an
   opening sheet or dialog slides in, so it is read until it is at rest */
async function finger(p, name, roots, n) {
  const f = await until(() => small(p, roots), (v) => v.n >= n && !v.small.length, 3000)
  check(`44 px: ${name}`, f.n >= n && !f.small.length && !f.wide, f)
}

async function levels(browser, base) {
  const { p, ctx } = await open(browser, base, '/')
  await p.waitForSelector(id('sidebar-tab-views'), { timeout: NAV })
  await p.$eval(id('sidebar-tab-views'), (e) => e.click())
  await until(() => shown(p, id('view-row')))
  let s = await state(p)
  check('level 1: the list alone', s.level === 1 && s.list && one(s), s)
  await p.tap(`${id('view-row')} a`)
  s = await at(p, (v) => v.level === 2 && v.hits === 2)
  check('level 2: a tap on the view shows its hits alone', s.level === 2 && s.hits === 2 && one(s), s)
  await p.tap(HIT(`topics:${TOPIC}`))
  s = await at(p, (v) => v.level === 3 && v.topic)
  check('level 3: a tap on the topic shows it alone', s.level === 3 && s.topic && one(s), s)
  await p.goBack()
  s = await at(p, (v) => v.level === 2 && v.hits === 2)
  check('Back: 3 -> 2, the hit still chosen', s.level === 2 && one(s) && s.active === `topics:${TOPIC}`, s)
  await until(() => shown(p, id('search-hit-open')))
  await finger(p, 'a chosen hit, with its Open', MAIN, 7)
  await p.goBack()
  s = await at(p, (v) => v.level === 1 && v.list)
  check('Back: 2 -> 1, on Favorites', s.level === 1 && one(s) && s.tab === 'views-tab-favorites', s)

  /* a tag, and the chevron in place of the browser's Back */
  await p.tap(id('views-tab-tags'))
  await until(() => shown(p, `${id('topic-tag-row')}[data-tag=billing]`))
  await p.tap(`${id('topic-tag-row')}[data-tag=billing] a`)
  s = await at(p, (v) => v.level === 2 && v.hits === 2)
  check('level 2: a tap on the tag shows its hits alone', s.level === 2 && s.hits === 2 && one(s) && s.path === '/views/t/billing', s)
  await p.tap(HIT(`topics:${TOPIC}`))
  await at(p, (v) => v.level === 3 && v.topic)
  await p.tap(`aside.live-pane ${id('mobile-back')}`)
  s = await at(p, (v) => v.level === 2 && v.hits === 2)
  check('chevron: 3 -> 2', s.level === 2 && one(s), s)
  await p.tap(`.views-cols ${id('mobile-back')}`)
  s = await at(p, (v) => v.level === 1 && v.list)
  check('chevron: 2 -> 1, on Tags', s.level === 1 && one(s) && s.tab === 'views-tab-tags', s)
  await ctx.close()
}

async function jumps(browser, base) {
  /* the view's own address: its list is under it */
  const { p, ctx } = await open(browser, base, `/views/v/${uid(1)}`)
  let s = await at(p, (v) => v.level === 2 && v.hits === 2)
  check('a view\'s address opens level 2', s.level === 2 && one(s), s)
  await p.tap(`[data-test=view-hit][data-key="issues:SPL-1"] ${id('left-entry-menu')}`)
  await until(() => shown(p, id('view-hit-menu')))
  await finger(p, 'a hit\'s sheet', [id('view-hit-menu')], 3)
  /* how far the ⋯ ends from its row's end: the issue is chosen now, the topic is not */
  const ends = await p.$$eval('[data-test=view-hit]', (els) => els.map((e) => Math.round(e.getBoundingClientRect().right - e.querySelector('[data-testid=left-entry-menu]').getBoundingClientRect().right)))
  check('the ⋯ is at the end of every row, chosen or not', ends.length === 2 && ends.every((x) => x >= 0 && x <= 8), ends)
  await p.evaluate(() => history.back())
  await until(async () => !(await p.$(id('view-hit-menu'))))
  s = await state(p)
  check('Back closes the hit\'s sheet, not the view', !(await p.$(id('view-hit-menu'))) && s.level === 2 && s.hits === 2, s)
  await p.tap(HIT('issues:SPL-1'))
  const jumped = await until(() => p.evaluate(() => location.pathname === '/issues' && !document.querySelector('[data-testid=view-hits]')))
  check('a tap on the issue, after its sheet, jumps to it', jumped, p.url().replace(base, ''))
  if (!jumped) return ctx.close() // a Back from here would leave the app
  await until(() => shown(p, '[data-test=issues-list], [role=dialog]'))
  /* the issue is a sheet with an entry of its own: the first Back closes it */
  await p.evaluate(() => history.back())
  await until(() => p.evaluate(() => !location.search.includes('issue=')))
  await p.evaluate(() => history.back()).catch(() => {}) // a slow page: the check below says it
  s = await at(p, (v) => v.level === 2 && v.hits === 2)
  check('Back from the issue: level 2 of the view, the issue chosen', s.level === 2 && one(s) && s.active === 'issues:SPL-1' && s.path === `/views/v/${uid(1)}`, s)
  await p.tap(`.views-cols ${id('mobile-back')}`)
  s = await at(p, (v) => v.level === 1 && v.list)
  check('then level 1, on the Views list', s.level === 1 && one(s) && s.tab === 'views-tab-favorites', s)
  await ctx.close()
}

const names = (p) => p.$$eval(`${id('view-row')} .label`, (els) => els.map((e) => e.textContent.trim()).join())
async function sheet(p, n) {
  await (await p.$$(id('view-row-menu')))[n].tap()
  await p.waitForSelector(id('view-menu-down'), { visible: true, timeout: 10000 })
  await sleep(300) // it slides in: a tap during it lands beside the item
}
async function order(browser, base) {
  const { p, ctx } = await open(browser, base, '/')
  await p.waitForSelector(id('sidebar-tab-views'), { timeout: NAV })
  await p.$eval(id('sidebar-tab-views'), (e) => e.click())
  await until(() => names(p), (v) => v === 'Billing,Nothing,Third')
  await finger(p, 'Favorites', PANEL, 8)
  const more = await p.$$eval(id('view-row-menu'), (els) => els.map((e) => e.checkVisibility({ opacityProperty: true, visibilityProperty: true })))
  check('every ⋯ is shown without a hover', more.length === 3 && more.every(Boolean), more)
  await sheet(p, 0)
  await finger(p, 'a row\'s sheet', [id('view-menu')], 5)
  await (await p.$(id('view-menu-down'))).tap()
  let now = await until(() => names(p), (v) => v === 'Nothing,Billing,Third')
  check('Move down', now === 'Nothing,Billing,Third', now)
  await until(async () => !(await p.$(id('view-menu'))))
  await sheet(p, 2)
  await (await p.$(id('view-menu-up'))).tap()
  now = await until(() => names(p), (v) => v === 'Nothing,Third,Billing')
  check('Move up', now === 'Nothing,Third,Billing', now)
  await until(async () => !(await p.$(id('view-menu'))))
  const [a, b] = await p.$$eval(`${id('view-row')} a`, (els) => [els[0], els[2]].map((e) => { const r = e.getBoundingClientRect(); return { x: r.left + 40, y: r.top + r.height / 2 } }))
  await p.touchscreen.touchStart(a.x, a.y)
  for (let i = 1; i <= 6; i++) await p.touchscreen.touchMove(a.x, a.y + ((b.y - a.y) * i) / 6)
  await p.touchscreen.touchEnd()
  await sleep(300)
  now = await names(p)
  check('a finger\'s drag moves no row', now === 'Nothing,Third,Billing', now)

  for (const item of ['rename', 'edit']) {
    await sheet(p, 0)
    await (await p.$(id('view-menu-' + item))).tap()
    await p.waitForSelector(id('view-dialog-name'), { visible: true, timeout: 10000 })
    await finger(p, `the ${item} dialog`, ['.ui-dialog'], item === 'edit' ? 5 : 3)
    const px = await p.$$eval('.ui-dialog input, .ui-dialog select', (els) => els.map((e) => parseFloat(getComputedStyle(e).fontSize)))
    check(`16 px: the ${item} dialog's fields`, px.length > 0 && px.every((x) => x >= 16), px)
    await p.tap(id('view-dialog-cancel'))
    await until(async () => !(await p.$(id('view-dialog'))))
  }
  await sheet(p, 0)
  await (await p.$(id('view-menu-delete'))).tap()
  await p.waitForSelector(id('view-delete-confirm'), { visible: true, timeout: 10000 })
  await finger(p, 'the delete dialog', ['.ui-dialog'], 2)
  await p.tap(id('view-delete-cancel'))
  await until(async () => !(await p.$(id('view-delete-confirm'))))
  await p.$eval(id('view-row-menu'), (e) => e.remove())
  await finger(p, 'a row with no ⋯', [id('view-row') + ':first-child'], 1)
  await p.tap(id('views-tab-tags'))
  await until(() => shown(p, id('topic-tag-row')))
  await finger(p, 'Tags', PANEL, 6)
  await ctx.close()
}

/* level 2, and the states with a button of their own */
async function states(browser, base) {
  const see = async (name, path, sel, roots, n, seed) => {
    const { p, ctx } = await open(browser, base, path, seed)
    if (roots === PANEL) {
      await p.waitForSelector(id('sidebar-tab-views'), { timeout: NAV })
      await p.$eval(id('sidebar-tab-views'), (e) => e.click())
    }
    const up = await until(() => shown(p, sel))
    check(`${name}: shown`, up)
    await finger(p, name, roots, n)
    await ctx.close()
  }
  const fault = { 'spool.mock.search-fault': { status: 500, token: 'internal' } }
  for (const go of [
    () => see('a view\'s hits', `/views/v/${uid(1)}`, '[data-test=view-hit]', MAIN, 6),
    () => see('a tag\'s hits', '/views/t/billing', '[data-test=view-hit]', MAIN, 6),
    () => see('a view with no hit', `/views/v/${uid(2)}`, id('view-zero-hits'), MAIN, 5),
    () => see('a deleted view', `/views/v/${uid(9)}`, id('view-not-found'), MAIN, 2),
    () => see('a failed search', `/views/v/${uid(1)}`, '[data-test=view-error-retry]', MAIN, 5, fault),
    () => see('no view yet', '/', id('views-empty-action'), PANEL, 3, { 'spool.mock.views': [] }),
  ]) await go()
}

const srv = await startServer()
const browser = await (await loadPuppeteer()).launch({ executablePath: process.env.CHROME_PATH || '/usr/bin/google-chrome', headless: true, defaultViewport: null, args: CHROME_LAUNCH_ARGS })
try {
  /* each its own context, two pages at a time: more starve each other on a busy box */
  const run = (f) => f(browser, srv.base).catch((e) => check(`${f.name}: ran to its end`, false, String(e.message)))
  await Promise.all([run(levels).then(() => run(jumps)).then(() => run(order)), run(states)])
} finally {
  await browser.close()
  await srv.stop()
}
const failed = results.filter((r) => !r.ok)
console.log(`views-phone: ${results.length - failed.length}/${results.length} passed`)
if (failed.length) {
  console.log(failed.map((r) => '  FAIL ' + r.name).join('\n'))
  process.exit(1)
}
