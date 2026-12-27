// Spec 209 row W3 (SPL-8768; owner HUM-10, t1 3d9033fa): column 2 of the Views
// section, in a browser on the mock tenant. A topic, an issue and a Qto
// document carry the tag `billing`.
//
//   1440  the view `tag:billing` lists the three, each with its icon; a click
//         shows the topic in column 3; ArrowDown previews the next hit there
//         with the list kept, ArrowUp from the first wraps to the last; the
//         address keeps the hit; Enter on the document jumps to it and Back
//         returns to the view with the row chosen; the row's menu; Refresh;
//         Open in search; Edit runs the new line; a click on the open view runs
//         it again; a view that finds nothing says so; a failed search says so
//         and Try again lists the hits; the Tags tab lists the tag over every
//         kind, links to /views/t/, adds and removes a tag
//   1440  SPL-8771, the focus: after a preview it stays in the list (one ArrowDown
//         walks on, column 3 never takes it); one Enter, a double-click or the
//         row's menu Open (mouse, keyboard) puts it on the message in column 3,
//         still there 1 s later; Enter on a topic's own hit, on its message
//   390   a tap opens the topic over the list, Back returns; a tap on the issue
//         jumps, Back returns; the buttons are 44 px targets
//
// RED CONTROLS: on origin/master there is no view-hits: the first check fails
// and the run stops there. Without `@cycle` on ViewHitList.vue's list no key
// previews: the ArrowDown step fails. With `mode="flow"` there Enter does not jump. With a topics-only answer the issue and
// document rows are missing. SPL-8771 on origin/master e242a008ec: column 3 takes the focus on a
// preview, and Enter, the double-click and the topic's Enter leave it in the list (the keeper pulls
// it back); with the old fix 1a858d5cc5 Enter and the double-click fail the same way.
//
//   BASE_URL=<generated mock bundle> node tests/e2e/views-hits.test.mjs
import { startServer } from './lib/server.mjs'
import { CHROME_LAUNCH_ARGS } from './lib/viewport.mjs'
import { loadPuppeteer } from './lib/proof.mjs'

const NAV = Number(process.env.NAV_TIMEOUT ?? 60000)
const id = (x) => `[data-testid=${x}]`
const ROW = '[data-test=view-hit]'
const PANE = 'aside.live-pane'
const PREVIEW = id('view-preview')
const SESSION = { hum: 'HUM-1', email: 'member@example.com', name: 'FirstName LastName', t: 't1' }
const VIEW = '11111111-1111-4111-8111-000000000001'
const NONE = '11111111-1111-4111-8111-000000000002'
const GREEN = '11111111-1111-4111-8111-000000000003'
const TOPIC = 'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb'
const ISSUE_TASK = '00000000-0000-4000-8000-000000000001'
const DOC = 'd0c00001-0000-4000-8000-000000000001'
const ROOT = 'd0c00002-0000-4000-8000-000000000002'
const PART = 'd0c00003-0000-4000-8000-000000000003'
const row = (key) => `${ROW}[data-key="${key}"]`
const KEYS = { topic: `topics:${TOPIC}`, issue: 'issues:SPL-1', doc: `docs:${ROOT}` }
const VIEWS = [
  { view_id: VIEW, name: 'Billing', q: 'tag:billing', sort: 'newest', types: null },
  { view_id: NONE, name: 'Nothing', q: 'tag:no-such-tag', sort: 'newest', types: null },
  { view_id: GREEN, name: 'Green', q: 'green', sort: 'newest', types: null },
]
const item = (i, parent, title, body) => ({ id: i, parent, ord: 1, title, body, attrs: {}, rev: 1 })
const DOCTREE = {
  seq: 100, placeSeq: 1, folders: [], docIn: [], place: [['dn-' + DOC, 1]],
  docs: [{ id: DOC, title: 'Billing rules', description: '', rev: 1, root: ROOT, updated: '2026-12-01T10:00:00Z', tags: ['billing'], items: [item(ROOT, '', '', ''), item(PART, ROOT, 'Invoices', 'An invoice goes out on the first.')] }],
}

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
    await sleep(60)
    v = await read()
  }
  return v
}
const shown = (p, sel) => p.$eval(sel, (e) => e.checkVisibility()).catch(() => false)

async function open(browser, base, path, width = 1440) {
  const ctx = await browser.createBrowserContext()
  const p = await ctx.newPage()
  const phone = width < 821
  await p.setViewport({ width, height: phone ? 844 : 900, isMobile: phone, hasTouch: phone })
  await p.evaluateOnNewDocument((s) => {
    const put = (store, k, v) => { if (!store.getItem(k)) store.setItem(k, JSON.stringify(v)) }
    put(localStorage, 'spool.mock.session', s.session)
    put(localStorage, 'spool.mock.views', s.views)
    put(localStorage, 'spool.mock.topic-tags', s.tags)
    put(sessionStorage, 'spool.mock.doctree', s.doctree)
  }, { session: SESSION, views: VIEWS, tags: { [TOPIC]: ['billing', 'q4'], [ISSUE_TASK]: ['billing'] }, doctree: DOCTREE })
  await p.goto(base + path, { waitUntil: 'networkidle2', timeout: NAV })
  return { p, ctx }
}
/* what the three columns show */
const state = (p) => p.evaluate(({ ROW, PANE, PREVIEW }) => {
  const vis = (s) => [...document.querySelectorAll(s)].filter((e) => e.checkVisibility())
  return {
    keys: vis(ROW).map((e) => e.dataset.key),
    icons: vis(ROW).map((e) => e.querySelector('svg[data-icon], [data-icon]')?.dataset.icon || ''),
    active: vis(ROW + '[aria-selected=true]').map((e) => e.dataset.key).join(),
    hit: new URL(location.href).searchParams.get('hit') || '',
    path: location.pathname,
    topic: vis(PANE).length > 0,
    preview: vis(PREVIEW)[0]?.dataset.type || '',
    text: vis(PREVIEW)[0]?.textContent || '',
    focusInList: Boolean(document.activeElement?.closest?.('[data-test=view-hit-list]')),
  }
}, { ROW, PANE, PREVIEW })
const at = (p, want) => until(() => state(p), want)
/* the address after a jump to `path`; it changes before the page does, so the view must be off the screen too */
const jumpedTo = (p, path) => until(() => p.evaluate(() => (document.querySelector('[data-testid=view-hits]') ? '' : location.pathname + location.search)), (u) => u.startsWith(path))

async function cycling(browser, base) {
  const { p, ctx } = await open(browser, base, `/views/v/${VIEW}`)
  let s = await at(p, (v) => v.keys.length === 3)
  if (!check('1440: the view lists the topic, the issue and the document', [KEYS.topic, KEYS.issue, KEYS.doc].every((k) => s.keys.includes(k)) && s.keys.length === 3, s.keys)) { await ctx.close(); return false }
  const icon = Object.fromEntries(s.keys.map((k, i) => [k, s.icons[i]]))
  check('1440: each with its kind\'s icon', icon[KEYS.topic] === 'hash' && icon[KEYS.issue] === 'issues' && icon[KEYS.doc] === 'notes', icon)
  check('1440: the header has the name and the line', (await p.$eval('[data-test=views-view] h2', (e) => e.textContent.trim())) === 'Billing' && (await p.$eval(id('view-line'), (e) => e.textContent)) === 'tag:billing')

  const order = s.keys
  const len = () => p.evaluate(() => history.length)
  const before = await len()
  await p.click(row(KEYS.topic))
  s = await at(p, (v) => v.topic && v.hit === KEYS.topic)
  check('1440: a click shows the topic in column 3, the list stays, the address keeps the hit', s.topic && !s.preview && s.keys.length === 3 && s.hit === KEYS.topic && s.path === `/views/v/${VIEW}`, s)
  /* walk down to the first hit, then every step on */
  await p.focus('[data-test=view-hit-list]')
  await p.keyboard.press('Home')
  await at(p, (v) => v.hit === order[0])
  const type = (k) => k.split(':')[0]
  for (const key of order.slice(1)) {
    await p.keyboard.press('ArrowDown')
    s = await at(p, (v) => v.hit === key && (type(key) === 'topics' ? v.topic : v.preview === type(key)))
    check(`1440: ArrowDown previews the next hit (${type(key)}) in column 3, column 2 kept`, s.active === key && s.hit === key && s.keys.length === 3 && s.focusInList && (type(key) === 'topics' ? s.topic && !s.preview : !s.topic && s.preview === type(key)), s)
  }
  await p.keyboard.press('Home')
  await at(p, (v) => v.hit === order[0])
  await p.keyboard.press('ArrowUp')
  s = await at(p, (v) => v.hit === order.at(-1))
  check('1440: ArrowUp from the first wraps to the last', s.active === order.at(-1) && s.hit === order.at(-1), s)
  check('1440: the whole walk is one history entry', (await len()) === before + 1, { before, now: await len() })

  await p.click(row(KEYS.doc))
  s = await at(p, (v) => v.text.includes('An invoice goes out'))
  check('1440: the document\'s preview has its text', s.preview === 'docs' && s.text.includes('Billing rules') && s.text.includes('An invoice goes out on the first.'), s.text)
  await p.keyboard.press('Enter')
  const jumped = await jumpedTo(p, '/workspace/docs')
  check('1440: Enter on the document jumps to it', jumped.includes(`/workspace/docs?doc=${DOC}`), { jumped })
  await p.goBack()
  s = await at(p, (v) => v.keys.length === 3 && v.active === KEYS.doc && v.preview === 'docs')
  check('1440: Back returns to the view, the same row chosen and previewed', s.path === `/views/v/${VIEW}` && s.active === KEYS.doc && s.preview === 'docs', s)
  await p.click(row(KEYS.issue), { count: 2 })
  const issue = await jumpedTo(p, '/issues')
  check('1440: a double-click on the issue jumps to it', issue.includes('/issues?issue=SPL-1'), { issue })
  await p.goBack()
  s = await at(p, (v) => v.active === KEYS.issue && v.preview === 'issues')
  check('1440: Back again, the issue chosen, in column 3 and in no dialog', s.preview === 'issues' && !(await p.$('[role=dialog]')), s)
  await p.click(id('view-preview-close'))
  s = await at(p, (v) => !v.preview)
  check('1440: the X closes the preview, the list stays', !s.preview && s.keys.length === 3, s)
  await ctx.close()
  return true
}

/* SPL-8771: who has the focus. A preview leaves it in the list, so one key press walks on;
   an open (Enter, a double-click, the menu's Open) puts it on the message in column 3, to stay */
const focused = (p) => p.evaluate((PANE) => {
  const a = document.activeElement
  return { inList: Boolean(a?.closest?.('[data-test=view-hit-list]')), onMsg: a?.matches?.(`${PANE} article`) ? a.dataset.msgId : '' }
}, PANE)
async function opened(p, name, msg, open) {
  await open()
  const first = await until(() => focused(p), (f) => f.onMsg === msg, 5000)
  await sleep(1000)
  const later = await focused(p)
  return check(`1440: ${name}: the focus is on the message in column 3, and still 1 s later`, first.onMsg === msg && later.onMsg === msg, { first, later })
}
async function focusKept(browser, base) {
  const { p, ctx } = await open(browser, base, `/views/v/${GREEN}`)
  const [one, two] = (await at(p, (v) => v.keys.length === 2)).keys
  const [msg, msg2] = await Promise.all([one, two].map((k) => p.$eval(row(k), (e) => e.dataset.msgId)))
  /* every focus column 3 takes: a key pressed while it has it is lost, however short */
  await p.evaluate((PANE) => {
    window.__paneFocus = []
    document.addEventListener('focusin', (e) => { if (e.target.closest?.(PANE)) window.__paneFocus.push(e.target.dataset?.msgId || e.target.tagName) }, true)
  }, PANE)
  await p.click(row(one))
  await until(() => state(p), (v) => v.active === one, 3000)
  await p.keyboard.press('ArrowDown')
  const s = await until(() => state(p), (v) => v.active === two, 3000)
  await until(() => p.$(`${PANE} article[data-msg-id="${msg2}"].search-focus`))
  const took = await p.evaluate(() => window.__paneFocus)
  check('1440: a click on a message hit, then one ArrowDown at once: the next hit is chosen, column 3 never took the focus', s.active === two && !took.length, { active: s.active, took })
  const toOne = async (how) => {
    await p.click(row(two))
    await until(() => p.$(`${PANE} article[data-msg-id="${msg2}"].search-focus`))
    if (how === 'key') await p.keyboard.press('ArrowDown')
    else await p.click(row(one))
    await until(() => p.$(`${PANE} article[data-msg-id="${msg}"]`))
  }
  await toOne('key')
  check('1440: a preview of the message leaves the focus in the list', (await focused(p)).inList)
  await opened(p, 'ArrowDown, then one Enter', msg, () => p.keyboard.press('Enter'))
  await p.click(row(two))
  await opened(p, 'a double-click', msg, () => p.click(row(one), { count: 2 }))
  await toOne('click')
  await p.click(`${row(one)} ${id('left-entry-menu')}`)
  await until(() => shown(p, id('view-hit-menu')))
  await opened(p, 'the row\'s menu, Open (mouse)', msg, () => p.click(`${id('view-hit-menu')} [role=menuitem]`))
  await toOne('click')
  await p.keyboard.press('ContextMenu')
  await until(() => shown(p, id('view-hit-menu')))
  await opened(p, 'the row\'s menu, Open (keyboard)', msg, () => p.keyboard.press('Enter'))
  /* a topic's own hit has no message: its open focuses the topic's */
  await p.goto(`${base}/views/v/${VIEW}`, { waitUntil: 'networkidle2', timeout: NAV })
  await at(p, (v) => v.keys.length === 3)
  await p.click(row(KEYS.topic))
  await until(() => p.$(`${PANE} article[data-task-id="${TOPIC}"]`))
  await opened(p, 'Enter on a topic hit', await p.$eval(`${PANE} article[data-task-id="${TOPIC}"]`, (e) => e.dataset.msgId), () => p.keyboard.press('Enter'))
  await ctx.close()
}

async function tools(browser, base) {
  const { p, ctx } = await open(browser, base, `/views/v/${VIEW}`)
  await at(p, (v) => v.keys.length === 3)
  await p.click(`${row(KEYS.issue)} ${id('left-entry-menu')}`)
  await until(() => shown(p, id('view-hit-menu')))
  const items = await p.$$eval(`${id('view-hit-menu')} [role=menuitem]`, (els) => els.map((e) => e.textContent.trim()))
  check('1440: the row\'s menu: Open, Copy link, Open in a new tab', items.join() === 'Open,Copy link,Open in a new tab', { items })
  await p.keyboard.press('Escape')

  /* another tab renames nothing here: the topic loses its tag, and Refresh reads it */
  const tag = (tags) => p.evaluate((t) => localStorage.setItem('spool.mock.topic-tags', JSON.stringify(t)), tags)
  await tag({ [TOPIC]: ['q4'], [ISSUE_TASK]: ['billing'] })
  await p.click(id('view-refresh'))
  let s = await at(p, (v) => v.keys.length === 2)
  check('1440: Refresh runs the view again', s.keys.length === 2 && !s.keys.includes(KEYS.topic), s.keys)
  await tag({ [TOPIC]: ['billing', 'q4'], [ISSUE_TASK]: ['billing'] })
  await p.click(`${id('view-row')} a[aria-current=page]`)
  s = await at(p, (v) => v.keys.length === 3)
  check('1440: a click on the open view\'s own row runs it again', s.keys.length === 3, s.keys)

  await p.click(id('view-open-search'))
  const q = await until(() => p.$eval(`${id('search-panel')} .side-search__q code`, (e) => e.textContent).catch(() => ''))
  check('1440: Open in search opens the panel with the line', q === 'tag:billing', { q })
  await p.click(id('side-search-close'))
  await until(async () => !(await shown(p, id('search-panel'))))

  await p.click(id('view-edit'))
  await p.waitForSelector(id('view-dialog-q'), { visible: true, timeout: 10000 })
  await p.$eval(id('view-dialog-q'), (e) => e.select())
  await p.type(id('view-dialog-q'), 'tag:q4')
  await p.click(id('view-dialog-save'))
  s = await at(p, (v) => v.keys.join() === KEYS.topic)
  check('1440: Edit changes the line and the hits follow', s.keys.join() === KEYS.topic, s.keys)

  await p.goto(`${base}/views/v/${NONE}`, { waitUntil: 'networkidle2', timeout: NAV })
  const zero = await until(() => p.$eval(id('view-zero-hits'), (e) => e.textContent).catch(() => ''))
  check('1440: a view that finds nothing says so, with Open in search', zero.includes('Nothing matches this search now.') && zero.includes('Open in search'), { zero })
  await p.evaluate(() => localStorage.setItem('spool.mock.search-fault', JSON.stringify({ status: 500, token: 'internal' })))
  await p.goto(`${base}/views/v/${VIEW}`, { waitUntil: 'networkidle2', timeout: NAV })
  check('1440: a failed search says so', await until(() => shown(p, '[data-test=view-error]')))
  await p.evaluate(() => localStorage.removeItem('spool.mock.search-fault'))
  await p.click('[data-test=view-error-retry]')
  s = await at(p, (v) => v.keys.length > 0)
  check('1440: Try again lists the hits', s.keys.length > 0, s.keys)
  await ctx.close()
}

async function tags(browser, base) {
  const { p, ctx } = await open(browser, base, '/views')
  await p.click(id('views-tab-tags'))
  const list = () => p.$$eval(`${id('views-tags')} ${id('topic-tag-row')}`, (els) => els.map((e) => [e.dataset.tag, e.querySelector('[data-testid=topic-tag-count] [aria-hidden]').textContent, e.querySelector('a').getAttribute('href')].join(' ')).sort())
  const rows = await until(list, (v) => v.length === 2)
  check('1440: the Tags tab counts the tag on every kind and links to /views/t/', rows.join() === 'billing 3 /views/t/billing,q4 1 /views/t/q4', { rows })
  await p.click(`${id('topic-tag-row')}[data-tag=billing] a`)
  let s = await at(p, (v) => v.keys.length === 3)
  check('1440: a tag lists the topic, the issue and the document', s.path === '/views/t/billing' && s.keys.length === 3, s)
  check('1440: a tag page has Save as view and no Edit', await until(() => shown(p, id('tag-save-view'))) && !(await p.$(id('view-edit'))))
  const toggle = `${id('topic-tag-row')}[data-tag=q4] ${id('topic-tag-toggle')}`
  await p.click(toggle)
  s = await at(p, (v) => v.path === '/views/t/billing,q4' && v.keys.length === 1)
  check('1440: + adds a tag: only what carries both', s.path === '/views/t/billing,q4' && s.keys.join() === KEYS.topic, s)
  await p.click(toggle)
  await at(p, (v) => v.path === '/views/t/billing' && v.keys.length === 3)
  await p.click(`${id('topic-tag-row')}[data-tag=billing] ${id('topic-tag-toggle')}`)
  s = await at(p, (v) => v.path === '/views')
  check('1440: the last tag removed leads to /views', s.path === '/views', s)
  await ctx.close()
}

async function phone(browser, base) {
  const { p, ctx } = await open(browser, base, '/', 390)
  await p.waitForSelector(id('sidebar-tab-views'), { timeout: NAV })
  await p.$eval(id('sidebar-tab-views'), (e) => e.click())
  await until(() => shown(p, id('view-row')))
  await p.tap(`${id('view-row')} a`)
  let s = await at(p, (v) => v.keys.length === 3)
  check('390: a tap on the view lists its hits', s.keys.length === 3, s)
  const fit = await p.evaluate((sels) => ({
    small: sels.flatMap((x) => [...document.querySelectorAll(x)]).filter((e) => e.checkVisibility()).map((e) => { const b = e.getBoundingClientRect(); return [e.dataset.testid, Math.round(b.width), Math.round(b.height)] }).filter(([, w, h]) => w < 44 || h < 44),
    wide: document.documentElement.scrollWidth > innerWidth,
  }), [id('view-open-search'), id('view-refresh'), id('view-edit'), id('left-entry-menu')])
  check('390: the buttons are 44 px targets, nothing past the screen', !fit.small.length && !fit.wide, fit)
  await p.tap(`${row(KEYS.topic)} .side-hit__text`)
  s = await at(p, (v) => v.topic)
  check('390: a tap on the topic opens it over the list', s.topic && !s.keys.length, s)
  await p.goBack()
  s = await at(p, (v) => !v.topic && v.keys.length === 3)
  check('390: Back returns to the list, the row chosen', !s.topic && s.keys.length === 3 && s.active === KEYS.topic, s)
  await p.tap(`${row(KEYS.issue)} .side-hit__text`)
  const issue = await jumpedTo(p, '/issues')
  check('390: a tap on the issue jumps to it', issue.includes('/issues?issue=SPL-1'), { issue })
  await until(() => p.evaluate(() => document.readyState === 'complete'))
  /* the issue is a sheet with an entry of its own on a phone: the first Back closes it, the next leaves /issues */
  await until(() => shown(p, '[data-test=issues-list], [role=dialog]'))
  await p.evaluate(() => history.back())
  await until(() => p.evaluate(() => !location.search.includes('issue=')))
  await p.evaluate(() => history.back())
  s = await at(p, (v) => v.keys.length === 3)
  check('390: Back returns to the list, the issue chosen', s.active === KEYS.issue && s.path === `/views/v/${VIEW}`, s)
  await ctx.close()
}

const puppeteer = await loadPuppeteer()
const { base, stop } = await startServer()
const browser = await puppeteer.launch({ headless: true, executablePath: process.env.CHROME_PATH || undefined, args: CHROME_LAUNCH_ARGS })
try {
  if (await cycling(browser, base)) {
    await focusKept(browser, base)
    await tools(browser, base)
    await tags(browser, base)
    await phone(browser, base)
  }
} finally {
  await browser.close()
  await stop?.()
}
const failed = results.filter((r) => !r.ok)
console.log(`views-hits: ${results.length - failed.length}/${results.length} passed`)
process.exit(failed.length ? 1 : 0)
