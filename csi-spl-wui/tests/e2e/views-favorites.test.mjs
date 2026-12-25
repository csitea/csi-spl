// Spec 209 row W2 (SPL-8767; owner HUM-10, t1 3d9033fa: "one shuld be able to
// save any search as a view"): Favorites, in a browser on the mock tenant.
//
//   1440  /s deploy -> Save as view: the dialog names it after the line; Enter
//         saves; the row is in Views, Favorites, and survives a reload; Ctrl+S
//         in the panel opens the same dialog; a taken name is said and the
//         dialog stays; the tag filter bar saves its AND; the row's menu
//         renames, edits, moves and deletes; Alt+ArrowUp and a drag move a
//         row; a deleted view's address says so; no view yet: the button opens
//         the search
//   390, 360  the calendar search saves type:calendar and Escape closes the
//         dialog only; the ⋯ button and the dialog's controls are 44 px
//         targets; Move down from the menu; no sideways scroll; every locale's
//         Save as view dialog and Favorites text is whole
//   1440, 390  the button's chunk held back: the tag page shows without it, its
//         select tick there, and nothing moves when the button comes; the same
//         in the search panel's header and in the calendar search
//
// RED CONTROL: on origin/master there is no search-save-view: the first check
// fails and the run stops there.
//
//   BASE_URL=<generated mock bundle> node tests/e2e/views-favorites.test.mjs
import { readdirSync } from 'node:fs'
import { startServer } from './lib/server.mjs'
import { CHROME_LAUNCH_ARGS } from './lib/viewport.mjs'
import { loadPuppeteer } from './lib/proof.mjs'

const NAV = Number(process.env.NAV_TIMEOUT ?? 60000)
const BOX = '[data-test=top-bar-omnibox] textarea'
const ROW = '[data-testid=view-row]'
const DIALOG = '[data-testid=view-dialog]'
const NAME = '[data-testid=view-dialog-name]'
const id = (x) => `[data-testid=${x}]`
const LOCALES = readdirSync(new URL('../../i18n/locales', import.meta.url)).map((f) => f.replace('.json', '')).sort()
const SESSION = { hum: 'HUM-1', email: 'member@example.com', name: 'FirstName LastName', t: 't1' }
const uid = (n) => `11111111-1111-4111-8111-00000000000${n}`
const SEED = ['Alpha', 'Beta', 'Gamma'].map((name, i) => ({ view_id: uid(i + 1), name, q: `tag:t${i}`, sort: 'newest', types: null }))

const results = []
function check(name, pass, ev) {
  results.push({ name, ok: Boolean(pass) })
  console.log(`  ${pass ? 'OK  ' : 'FAIL'} ${name}${ev === undefined ? '' : ' ' + JSON.stringify(ev)}`)
  return Boolean(pass)
}
const sleep = (ms) => new Promise((r) => setTimeout(r, ms))
/* read until want(value) holds or ms pass; the last read is returned either way */
async function until(read, want = Boolean, ms = 10000) {
  const end = Date.now() + ms
  let v = await read()
  while (!want(v) && Date.now() < end) {
    await sleep(80)
    v = await read()
  }
  return v
}

async function open(browser, base, path, { width = 1440, views } = {}) {
  const ctx = await browser.createBrowserContext()
  const p = await ctx.newPage()
  const phone = width < 821
  await p.setViewport({ width, height: phone ? 844 : 900, isMobile: phone, hasTouch: phone })
  await p.evaluateOnNewDocument((s, v) => {
    localStorage.setItem('spool.mock.session', JSON.stringify(s))
    if (v && !localStorage.getItem('spool.mock.views')) localStorage.setItem('spool.mock.views', JSON.stringify(v))
  }, SESSION, views)
  await p.goto(base + path, { waitUntil: 'networkidle2', timeout: NAV })
  return { p, ctx }
}
const shown = (p, sel) => p.$eval(sel, (e) => e.checkVisibility()).catch(() => false)
const rows = (p) => p.$$eval(`${ROW} .label`, (els) => els.map((e) => e.textContent.trim()))
const rowsAre = async (p, want) => {
  const got = await until(() => rows(p), (v) => v.join() === want.join())
  return { ok: got.join() === want.join(), got }
}
const focus = (p) => p.evaluate(() => document.activeElement?.dataset?.testid || (document.activeElement === document.body ? 'body' : document.activeElement?.textContent?.trim()) || '')
const type = async (p, sel, text) => {
  await p.$eval(sel, (e) => e.select())
  await p.type(sel, text)
}
const stored = (p) => p.evaluate(() => JSON.parse(localStorage.getItem('spool.mock.views') || '[]').map((v) => ({ name: v.name, q: v.q, sort: v.sort, types: v.types })))
async function pick(p, name, item) {
  const at = (await rows(p)).indexOf(name)
  await (await p.$$(`${ROW} ${id('view-row-menu')}`))[at].click()
  await p.waitForSelector(id('view-menu-' + item), { visible: true, timeout: 10000 })
  await sleep(50)
  await p.click(id('view-menu-' + item))
}

async function saving(browser, base) {
  const { p, ctx } = await open(browser, base, '/channel/lobby')
  await p.waitForSelector(BOX, { visible: true, timeout: NAV })
  await p.click(BOX)
  await p.type(BOX, '/s deploy')
  await p.$eval('[data-test=omnibox-search]', (el) => el.click())
  await until(() => shown(p, id('search-panel')))
  if (!check('1440: /s deploy has Save as view in its header', await until(() => shown(p, id('search-save-view'))))) return ctx.close()
  const line = await p.$$eval(`${id('search-panel')} h2, ${id('search-save-view')}, ${id('side-search-close')}`, (els) => els.map((e) => { const b = e.getBoundingClientRect(); return Math.round(b.top + b.height / 2) }))
  check('1440: the title, the button and the close button are on one line', line.length === 3 && Math.max(...line) - Math.min(...line) <= 3, { line })
  await p.click(id('search-save-view'))
  await p.waitForSelector(NAME, { visible: true, timeout: 10000 })
  const offered = await until(() => p.$eval(NAME, (e) => [e.value, document.activeElement === e].join()), (v) => v === 'deploy,true')
  check('1440: the dialog offers the line as the name, the field focused', offered === 'deploy,true', { offered })
  await type(p, NAME, 'Deploys')
  await p.keyboard.press('Enter')
  await until(async () => !(await p.$(DIALOG)))
  check('1440: Enter saves the search', JSON.stringify(await stored(p)) === JSON.stringify([{ name: 'Deploys', q: 'deploy', sort: 'newest', types: null }]), await stored(p))
  const said = await p.$eval(`${id('search-panel')} .view-save [role=status]`, (e) => e.textContent)
  check('1440: it says so, and the focus is on the button again', said.includes('Deploys') && (await focus(p)) === 'search-save-view', { said, focus: await focus(p) })

  await p.keyboard.down('Control')
  await p.keyboard.press('s')
  await p.keyboard.up('Control')
  check('1440: Ctrl+S in the panel opens the same dialog', await until(() => shown(p, NAME)))
  await type(p, NAME, 'dEPLOYS')
  await p.keyboard.press('Enter')
  const err = await until(() => p.$eval(id('view-dialog-error'), (e) => e.textContent.trim()).catch(() => ''))
  check('1440: a taken name is said, the dialog stays', err === 'You already have a view with this name.' && await shown(p, NAME), { err })
  await p.keyboard.press('Escape')
  await until(async () => !(await p.$(DIALOG)))
  check('1440: Escape closes the dialog, the search stays', await shown(p, id('search-panel')) && (await stored(p)).length === 1)

  await p.click(id('sidebar-tab-views'))
  let r = await rowsAre(p, ['Deploys'])
  check('1440: the view is in Favorites', r.ok, r)
  await p.reload({ waitUntil: 'networkidle2', timeout: NAV })
  r = await rowsAre(p, ['Deploys'])
  check('1440: it survives a reload', r.ok, r)
  await p.click(`${ROW} a`)
  const at = await until(() => p.evaluate(() => [location.pathname.split('/').slice(0, 3).join('/'), document.querySelector('[data-test=views-view] h2')?.textContent.trim(), document.querySelector('[data-testid=view-row] a')?.getAttribute('aria-current')].join()), (v) => v === '/views/v,Deploys,page')
  check('1440: a click opens its address, named, the row current', at === '/views/v,Deploys,page', { at })

  await p.goto(`${base}/tag/billing,q4-plan`, { waitUntil: 'networkidle2', timeout: NAV })
  await until(() => shown(p, id('tag-save-view')))
  await p.click(id('tag-save-view'))
  await p.waitForSelector(NAME, { visible: true, timeout: 10000 })
  await p.click(id('view-dialog-save'))
  await until(async () => (await stored(p)).length === 2)
  const tag = (await stored(p))[1]
  check('1440: the tag filter bar saves its tags', tag?.q === 'tag:billing tag:q4-plan' && tag.name === tag.q, tag)
  await ctx.close()
}

async function managing(browser, base) {
  const { p, ctx } = await open(browser, base, '/views', { views: SEED })
  let r = await rowsAre(p, ['Alpha', 'Beta', 'Gamma'])
  check('1440: the saved views, in their order', r.ok, r)
  await pick(p, 'Beta', 'rename')
  await p.waitForSelector(NAME, { visible: true, timeout: 10000 })
  check('1440: Rename asks for the name alone', !(await p.$(id('view-dialog-q'))))
  await type(p, NAME, 'Bravo')
  await p.keyboard.press('Enter')
  r = await rowsAre(p, ['Alpha', 'Bravo', 'Gamma'])
  check('1440: renamed', r.ok, r)
  await until(async () => !(await p.$(DIALOG)))
  await pick(p, 'Bravo', 'edit')
  await p.waitForSelector(id('view-dialog-q'), { visible: true, timeout: 10000 })
  await type(p, id('view-dialog-q'), 'release notes')
  await p.select(id('view-dialog-sort'), 'relevance')
  await p.click(id('view-dialog-save'))
  const edited = await until(() => stored(p), (v) => v[1]?.q === 'release notes')
  check('1440: Edit search changes the line and the order of results', edited[1]?.q === 'release notes' && edited[1].sort === 'relevance' && edited[1].name === 'Bravo', edited[1])
  await until(async () => !(await p.$(DIALOG)))

  await pick(p, 'Alpha', 'down')
  r = await rowsAre(p, ['Bravo', 'Alpha', 'Gamma'])
  check('1440: Move down', r.ok, r)
  await (await p.$$(`${ROW} a`))[2].focus()
  await p.keyboard.down('Alt')
  await p.keyboard.press('ArrowUp')
  await p.keyboard.press('ArrowUp') // at once: the first is still on its way
  await p.keyboard.up('Alt')
  r = await rowsAre(p, ['Gamma', 'Bravo', 'Alpha'])
  const still = (await until(() => focus(p), (v) => v === 'Gamma', 3000)).slice(0, 40)
  check('1440: Alt+ArrowUp twice moves a focused row two places, the focus with it', r.ok && still === 'Gamma', { r, still })
  const mid = (i) => p.$$eval(`${ROW} a`, (els, n) => { const b = els[n].getBoundingClientRect(); return { x: b.left + 40, y: b.top + b.height / 2 } }, i)
  const [from, to] = [await mid(0), await mid(2)]
  await p.mouse.move(from.x, from.y)
  await p.mouse.down()
  for (let i = 1; i <= 6; i++) await p.mouse.move(from.x, from.y + ((to.y - from.y + 4) * i) / 6)
  await p.mouse.up()
  r = await rowsAre(p, ['Bravo', 'Alpha', 'Gamma'])
  const kept = await until(() => stored(p), (v) => v.map((x) => x.name).join() === 'Bravo,Alpha,Gamma', 3000)
  check('1440: a drag moves a row, is kept, and opens nothing', r.ok && kept.at(-1).name === 'Gamma' && new URL(p.url()).pathname === '/views', { r, url: p.url() })

  await sleep(500) // useDragReorder swallows a click for 400 ms after a drop
  await (await p.$$(`${ROW} a`))[1].click()
  check('1440: a later click opens the view', await until(() => p.url().endsWith('/views/v/' + uid(1))), { url: p.url() })
  await pick(p, 'Alpha', 'delete')
  await p.waitForSelector(id('view-delete-confirm'), { visible: true, timeout: 10000 })
  await p.click(id('view-delete-cancel'))
  await until(async () => !(await p.$(id('view-delete-confirm'))))
  check('1440: Cancel deletes nothing', (await stored(p)).length === 3)
  await pick(p, 'Alpha', 'delete')
  await p.waitForSelector(id('view-delete-confirm'), { visible: true, timeout: 10000 })
  await p.click(id('view-delete-confirm'))
  r = await rowsAre(p, ['Bravo', 'Gamma'])
  const next = await until(() => focus(p), (v) => v === 'Gamma', 3000)
  check('1440: Delete asks once, then the row is gone and the next one has the focus', r.ok && next === 'Gamma', { r, next })
  const gone = await until(() => shown(p, id('view-not-found')))
  await p.click(`${id('view-not-found')} a`).catch(() => {})
  await until(() => shown(p, '[data-test=views-index]'))
  check('1440: the deleted view\'s address says so and leads back to /views', gone && new URL(p.url()).pathname === '/views', { gone, url: p.url() })
  await ctx.close()

  const e = await open(browser, base, '/views')
  await until(() => shown(e.p, id('views-empty')))
  await e.p.click(id('views-empty-action'))
  check('1440: with no view yet, the button opens the search', await until(() => shown(e.p, id('search-panel'))))
  await e.ctx.close()
  const f = await open(browser, base, '/tag/billing', { views: Array.from({ length: 100 }, (_, i) => ({ ...SEED[0], view_id: `v${i}`, name: `n${i}` })) })
  await until(() => shown(f.p, id('tag-save-view')))
  await f.p.click(id('tag-save-view'))
  const off = await until(() => f.p.$eval(id('tag-save-view'), (b) => b.disabled && b.title), Boolean)
  check('1440: at 100 views the button is off and says why', String(off).startsWith('You already have 100 views'), { off })
  await f.ctx.close()
}

/* the controls a finger needs, and nothing past the screen */
const fit = (p, sels) => p.evaluate((list) => ({
  small: list.flatMap((s) => [...document.querySelectorAll(s)]).filter((e) => e.checkVisibility()).map((e) => { const b = e.getBoundingClientRect(); return [e.dataset.testid, Math.round(b.width), Math.round(b.height)] }).filter(([, w, h]) => w < 44 || h < 44),
  out: list.flatMap((s) => [...document.querySelectorAll(s)]).filter((e) => e.checkVisibility()).filter((e) => { const b = e.getBoundingClientRect(); return b.left < -1 || b.right > innerWidth + 1 || e.scrollWidth > e.clientWidth + 1 }).map((e) => e.dataset.testid),
  wide: document.documentElement.scrollWidth > innerWidth,
}), sels)
const fits = (f) => !f.small.length && !f.out.length && !f.wide

async function phone(browser, base, width) {
  const { p, ctx } = await open(browser, base, '/calendar', { width, views: SEED })
  await p.waitForSelector('[data-test=calphone-search]', { visible: true, timeout: NAV })
  await p.click('[data-test=calphone-search]')
  await p.waitForSelector('[data-test=calphone-search-input]', { visible: true, timeout: 10000 })
  await p.type('[data-test=calphone-search-input]', 'planning')
  await until(() => shown(p, id('calendar-search-save-view')))
  const head = await fit(p, [id('calendar-search-save-view')])
  check(`${width}: the calendar search has Save as view, 44 px`, await shown(p, id('calendar-search-save-view')) && fits(head), head)
  await p.click(id('calendar-search-save-view'))
  await p.waitForSelector(NAME, { visible: true, timeout: 10000 })
  await p.keyboard.press('Escape')
  await until(async () => !(await p.$(DIALOG)))
  check(`${width}: Escape closes the dialog, not the calendar search`, !(await p.$(DIALOG)) && await shown(p, '[data-test=calphone-search-input]'))
  await p.click(id('calendar-search-save-view'))
  await p.waitForSelector(NAME, { visible: true, timeout: 10000 })
  await p.click(id('view-dialog-save'))
  const got = (await until(() => stored(p), (v) => v.length === 4)).at(-1)
  check(`${width}: it saves type:calendar and the line`, got.q === 'type:calendar planning', got)
  await ctx.close()

  for (const code of LOCALES) {
    const at = await open(browser, base, code === 'en' ? '/' : `/${code}`, { width, views: code === 'en' ? SEED : undefined })
    const q = at.p
    await q.waitForSelector(id('sidebar-tab-views'), { timeout: NAV })
    await q.$eval(id('sidebar-tab-views'), (e) => e.click())
    if (code === 'en') {
      await rowsAre(q, ['Alpha', 'Beta', 'Gamma'])
      const f = await fit(q, [`${ROW} a`, `${ROW} button`])
      check(`${width}: Favorites' rows and their ⋯ are 44 px targets`, fits(f), f)
      const at0 = (await q.$$(`${ROW} button`))[0]
      await at0.tap()
      await q.waitForSelector(id('view-menu-down'), { visible: true, timeout: 10000 })
      await sleep(300)
      await (await q.$(id('view-menu-down'))).tap()
      const r = await rowsAre(q, ['Beta', 'Alpha', 'Gamma'])
      check(`${width}: Move down from the sheet`, r.ok, r)
      await at.ctx.close()
      continue
    }
    await until(() => shown(q, id('views-empty')))
    const empty = await fit(q, [id('views-empty'), id('views-empty-action')])
    const emptyText = await q.$eval(id('views-empty'), (e) => e.textContent).catch(() => 'views.')
    await q.goto(`${base}/${code}/tag/billing`, { waitUntil: 'networkidle2', timeout: NAV })
    await until(() => shown(q, id('tag-save-view')))
    await q.$eval(id('tag-save-view'), (e) => e.click())
    await until(() => shown(q, NAME))
    const dialog = await fit(q, [NAME, id('view-dialog-save'), id('view-dialog-cancel')])
    const dialogText = await q.$eval('.ui-dialog', (e) => e.textContent).catch(() => 'views.')
    check(`${width} ${code}: the empty list and the dialog fit, in words`, !empty.out.length && !empty.wide && fits(dialog) && !/views\./.test(emptyText + dialogText), { empty, dialog })
    await at.ctx.close()
  }
}

/* the button's own chunk, by its class name in the served text */
async function buttonChunk(browser, base) {
  const ctx = await browser.createBrowserContext()
  const p = await ctx.newPage()
  await p.evaluateOnNewDocument((s) => localStorage.setItem('spool.mock.session', JSON.stringify(s)), SESSION)
  const scripts = []
  p.on('response', (r) => { if (new URL(r.url()).pathname.endsWith('.js')) scripts.push(r) })
  await p.goto(`${base}/tag/billing`, { waitUntil: 'networkidle2', timeout: NAV })
  await until(() => shown(p, id('tag-save-view')))
  const texts = await Promise.all(scripts.map((r) => r.text().catch(() => '')))
  await ctx.close()
  return scripts.filter((r, i) => texts[i].includes('view-save__btn')).map((r) => new URL(r.url()).pathname)
}
/* every request for the chunk waits until release() */
async function holdChunk(p, paths) {
  const waiting = []
  let held = true
  await p.setRequestInterception(true)
  p.on('request', (r) => {
    if (held && paths.includes(new URL(r.url()).pathname)) waiting.push(r)
    else void r.continue()
  })
  return { asked: () => waiting.length > 0, release: () => { held = false; for (const r of waiting) void r.continue() } }
}
const boxes = (p, sels) => p.evaluate((list) => list.map((s) => {
  const e = [...document.querySelectorAll(s)].find((x) => x.checkVisibility())
  const b = e?.getBoundingClientRect()
  return b ? [b.left, b.top, b.width, b.height].map((n) => Math.round(n * 10) / 10).join() : ''
}), sels)

/** `reach` brings the surface up with the chunk held; `sels` keep their boxes when the button comes. */
async function still(browser, base, paths, { name, width, path, reach, sels, btn }) {
  const ctx = await browser.createBrowserContext()
  const p = await ctx.newPage()
  const phone = width < 821
  await p.setViewport({ width, height: phone ? 844 : 900, isMobile: phone, hasTouch: phone })
  await p.evaluateOnNewDocument((s) => localStorage.setItem('spool.mock.session', JSON.stringify(s)), SESSION)
  const chunk = await holdChunk(p, paths)
  await p.goto(base + path, { waitUntil: 'networkidle2', timeout: NAV })
  await reach(p)
  /* the page is there and at rest (its cards slide in) while the chunk is held */
  let before = []
  const up = await until(async () => {
    const now = await boxes(p, sels)
    const rest = now.every(Boolean) && now.join('|') === before.join('|')
    before = now
    return rest && chunk.asked()
  })
  const early = await shown(p, id(btn))
  chunk.release()
  const came = await until(() => shown(p, id(btn)))
  const after = await boxes(p, sels)
  check(`${width}: ${name} does not wait for the button, and does not move when it comes`, up && !early && came && before.join('|') === after.join('|'), { up, early, came, before, after })
  await ctx.close()
}
async function held(browser, base) {
  const paths = await buttonChunk(browser, base)
  if (!check('the button has its own chunk', paths.length === 1, { paths })) return
  /* a topic tagged from its channel, then its tag page: the way topic-tag-bulk.test.mjs goes */
  const tagPage = async (p) => {
    await until(() => p.evaluate(() => { const s = document.querySelector('#__nuxt')?.__vue_app__?.config.globalProperties.$pinia?._s; return Boolean(s?.get('channel') && s.get('topic-tags')) }), Boolean, NAV)
    await p.evaluate(async () => {
      const g = document.querySelector('#__nuxt').__vue_app__.config.globalProperties
      const row = await g.$pinia._s.get('channel').send('held chunk', undefined, undefined, undefined, 1)
      await g.$pinia._s.get('topic-tags').addTag(row.task_id, 'held')
      void g.$router.push('/tag/held')
    })
  }
  const search = async (p) => {
    await p.waitForSelector(BOX, { visible: true, timeout: NAV })
    await p.click(BOX)
    await p.type(BOX, '/s deploy')
    await p.$eval('[data-test=omnibox-search]', (el) => el.click())
  }
  const calendar = async (p) => {
    await p.waitForSelector('[data-test=calphone-search]', { visible: true, timeout: NAV })
    await p.click('[data-test=calphone-search]')
    await p.waitForSelector('[data-test=calphone-search-input]', { visible: true, timeout: 10000 })
    await p.type('[data-test=calphone-search-input]', 'planning')
  }
  for (const width of [1440, 390]) {
    await still(browser, base, paths, { name: 'the tag page', width, path: '/channel/alerts', reach: tagPage, btn: 'tag-save-view', sels: ['[data-test=feed-header]', '[data-test=feed-header] [data-test=topic-select-listed]', id('tag-filter-bar'), '.spool-main article.msg'] })
    await still(browser, base, paths, { name: 'the search panel', width, path: '/channel/lobby', reach: search, btn: 'search-save-view', sels: ['.side-search__head', '.side-search__title', id('side-search-close')] })
  }
  await still(browser, base, paths, { name: 'the calendar search', width: 390, path: '/calendar', reach: calendar, btn: 'calendar-search-save-view', sels: ['.calsearch__head', '[data-test=calphone-search-input]', '.calsearch__body'] })
}

const srv = await startServer()
const browser = await (await loadPuppeteer()).launch({ executablePath: process.env.CHROME_PATH || '/usr/bin/google-chrome', headless: true, defaultViewport: null, args: CHROME_LAUNCH_ARGS })
try {
  await saving(browser, srv.base)
  if (results.every((r) => r.ok)) {
    await held(browser, srv.base)
    await managing(browser, srv.base)
    await Promise.all([390, 360].map((w) => phone(browser, srv.base, w))) // each page is its own context
  }
} finally {
  await browser.close()
  await srv.stop()
}
const failed = results.filter((r) => !r.ok)
console.log(`views-favorites: ${results.length - failed.length}/${results.length} passed`)
if (failed.length) {
  console.log(failed.map((r) => '  FAIL ' + r.name).join('\n'))
  process.exit(1)
}
