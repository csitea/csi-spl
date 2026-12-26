// Spec 209 row W5 (SPL-8770; owner HUM-10, t1 3d9033fa): the hub's built-in
// view Unanswered polls, in a browser on the mock tenant. The mock keeps the
// hub's row (`builtin: true`) beside two saved views.
//
//   1440  it is first, in the reader's language, with no ⋯ button; Alt+ArrowDown
//         on it and a drag of it move nothing; a saved view dragged above it and
//         Alt+ArrowUp from the second place leave it first, and the order kept
//         is the saved views' own; its page has Open in search and Run again and
//         no Edit; it lists the polls that wait for the reader, each with the
//         messages icon; a click opens the topic in column 3; an answer there
//         and Run again take the poll off; with none left it says so, with Open in
//         search; a saved view keeps its ⋯, its Edit and its own empty words
//   390   the row is a 44 px target with no ⋯; every locale names it and has
//         its empty words, and nothing is past the screen
//
// RED CONTROLS: on origin/master the first check fails (the row has a ⋯ and the
// hub's English name in every locale). Draw the ⋯ on a builtin row, or give it a
// data-reorder-id and send it in the order: the no-controls and order checks fail.
//
//   BASE_URL=<generated mock bundle> node tests/e2e/views-unanswered-polls.test.mjs
import { readFileSync, readdirSync } from 'node:fs'
import { startServer } from './lib/server.mjs'
import { CHROME_LAUNCH_ARGS } from './lib/viewport.mjs'
import { loadPuppeteer } from './lib/proof.mjs'

const NAV = Number(process.env.NAV_TIMEOUT ?? 60000)
const id = (x) => `[data-testid=${x}]`
const ROW = id('view-row')
const HIT = '[data-test=view-hit]'
const PANE = 'aside.live-pane'
const BUILTIN = '00000000-0000-4000-8000-000000000001'
const uid = (n) => `11111111-1111-4111-8111-00000000000${n}`
const SESSION = { hum: 'HUM-1', email: 'member@example.com', name: 'FirstName LastName', t: 't1' }
const VIEWS = [
  { view_id: BUILTIN, name: 'Unanswered polls', q: 'has:poll is:unanswered', sort: 'newest', types: null, builtin: true },
  { view_id: uid(1), name: 'Alpha', q: 'tag:no-such-tag', sort: 'newest', types: null },
  { view_id: uid(2), name: 'Beta', q: 'tag:t2', sort: 'newest', types: null },
]
const fence = (q) => '```poll\n' + q + '\n(A) Yes\n(B) No\n```'
const T = (n) => `cccccccc-cccc-4ccc-8ccc-00000000000${n}`
const msg = (n, over) => ({ v: 1, msg_id: `dddddddd-dddd-4ddd-8ddd-00000000000${n}`, from: 'c-010', from_box: 'box-a', kind: 'msg', files: [], channel: 'alerts', to: '', ...over })
const MESSAGES = [
  msg(1, { task_id: T(1), ts: '2026-12-20T10:00:00Z', body: fence('Ship the first one?') }),
  msg(2, { task_id: T(2), ts: '2026-12-20T11:00:00Z', body: fence('Ship the second one?') }),
  /* answered: a later post of the reader; and a plain post, no poll */
  msg(3, { task_id: T(3), ts: '2026-12-20T09:00:00Z', body: fence('Answered already?') }),
  msg(4, { task_id: T(3), ts: '2026-12-20T09:30:00Z', from: 'HUM-1', from_box: '', body: 'Yes, done.' }),
  msg(5, { task_id: T(4), ts: '2026-12-20T12:00:00Z', body: 'No question here.' }),
]
const LOCALES = readdirSync(new URL('../../i18n/locales', import.meta.url)).map((f) => f.replace('.json', '')).sort()
const words = (code) => JSON.parse(readFileSync(new URL(`../../i18n/locales/${code}.json`, import.meta.url), 'utf8')).views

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

async function open(browser, base, path, { width = 1440, messages = MESSAGES } = {}) {
  const ctx = await browser.createBrowserContext()
  const p = await ctx.newPage()
  const phone = width < 821
  await p.setViewport({ width, height: phone ? 844 : 900, isMobile: phone, hasTouch: phone })
  await p.evaluateOnNewDocument((s) => {
    const put = (k, v) => { if (!localStorage.getItem(k)) localStorage.setItem(k, JSON.stringify(v)) }
    put('spool.mock.session', s.session)
    put('spool.mock.views', s.views)
    put('spool.mock.extra-messages', s.messages)
  }, { session: SESSION, views: VIEWS, messages })
  await p.goto(base + path, { waitUntil: 'networkidle2', timeout: NAV })
  return { p, ctx }
}
const rows = (p) => p.$$eval(ROW, (els) => els.map((e) => ({ name: e.querySelector('.label').textContent.trim(), menu: Boolean(e.querySelector('button')) })))
const names = async (p) => (await rows(p)).map((r) => r.name).join()
const stored = (p) => p.evaluate(() => JSON.parse(localStorage.getItem('spool.mock.views')).map((v) => v.name).join())
const hits = (p) => p.$$eval(HIT, (els) => els.filter((e) => e.checkVisibility()).map((e) => ({ key: e.dataset.key, icon: e.querySelector('[data-icon]')?.dataset.icon || '' })))
const FIRST = 'Unanswered polls,Alpha,Beta'

async function drag(p, from, to) {
  const mid = (i) => p.$$eval(`${ROW} a`, (els, n) => { const b = els[n].getBoundingClientRect(); return { x: b.left + 40, y: b.top + b.height / 2 } }, i)
  const [a, b] = [await mid(from), await mid(to)]
  const past = b.y > a.y ? 6 : -6
  await p.mouse.move(a.x, a.y)
  await p.mouse.down()
  for (let i = 1; i <= 6; i++) await p.mouse.move(a.x, a.y + ((b.y - a.y + past) * i) / 6)
  await p.mouse.up()
  await sleep(500) // useDragReorder swallows a click for 400 ms after a drop
}
async function altKey(p, at, key) {
  await (await p.$$(`${ROW} a`))[at].focus()
  await p.keyboard.down('Alt')
  await p.keyboard.press(key)
  await p.keyboard.up('Alt')
}

async function pinned(browser, base) {
  const { p, ctx } = await open(browser, base, '/views')
  const list = await until(() => rows(p), (v) => v.length === 3)
  check('1440: Unanswered polls is first with no ⋯; the saved views have theirs', list.map((r) => `${r.name}:${r.menu}`).join() === 'Unanswered polls:false,Alpha:true,Beta:true', list)
  check('1440: no Alt + arrow is announced on it', (await p.$$eval(`${ROW} a`, (els) => els.map((e) => e.hasAttribute('aria-keyshortcuts')).join())) === 'false,true,true')
  await altKey(p, 0, 'ArrowDown')
  await drag(p, 0, 2)
  check('1440: Alt+ArrowDown and a drag of it move nothing', (await names(p)) === FIRST && (await stored(p)) === FIRST, await names(p))
  await altKey(p, 1, 'ArrowUp')
  await sleep(300)
  check('1440: the first saved view does not go above it', (await names(p)) === FIRST && !(await p.$(id('views-refused'))), await names(p))
  await p.goto(`${base}/views`, { waitUntil: 'networkidle2', timeout: NAV })
  await until(() => rows(p), (v) => v.length === 3)
  await drag(p, 2, 0)
  const want = 'Unanswered polls,Beta,Alpha'
  const now = await until(() => names(p), (v) => v === want, 3000)
  check('1440: a saved view dragged to the top lands below it, and the hub took the order', now === want && (await stored(p)) === want && !(await p.$(id('views-refused'))), { now, stored: await stored(p) })
  await altKey(p, 1, 'ArrowDown')
  check('1440: Alt+ArrowDown on a saved view says its place in the list', (await until(() => p.$eval(`${id('views-favorites')} [role=status]`, (e) => e.textContent.trim()))).includes('3') && (await names(p)) === FIRST, await names(p))
  await ctx.close()
}

async function polls(browser, base) {
  const { p, ctx } = await open(browser, base, '/views')
  await until(() => rows(p), (v) => v.length === 3)
  await p.click(`${ROW} a`)
  let h = await until(() => hits(p), (v) => v.length > 0)
  const ours = [`messages:${MESSAGES[1].msg_id}`, `messages:${MESSAGES[0].msg_id}`]
  if (!check('1440: it lists the two polls that wait, not the answered one', h.map((x) => x.key).join() === ours.join(), h)) return ctx.close()
  check('1440: each with the messages icon', h.length > 0 && h.every((x) => x.icon === 'messages'), h)
  const head = await p.evaluate(() => ['view-open-search', 'view-refresh', 'view-edit'].map((x) => Boolean(document.querySelector(`[data-testid=${x}]`))).join())
  check('1440: Open in search and Run again, no Edit', head === 'true,true,false', { head })
  check('1440: the header has its name', (await p.$eval('[data-test=views-view] h2', (e) => e.textContent.trim())) === 'Unanswered polls')
  check('1440: the mock reads both terms: no warning', !(await p.$(id('view-warnings'))))

  await p.click(`${HIT}[data-key="${ours[0]}"]`)
  const pane = await until(() => p.$eval(PANE, (e) => (e.checkVisibility() ? e.textContent : '')).catch(() => ''), (v) => v.includes('Ship the second one?'))
  check('1440: a click opens the topic in column 3, the list kept', pane.includes('Ship the second one?') && (await hits(p)).length === 2 && new URL(p.url()).pathname === `/views/v/${BUILTIN}`, { url: p.url() })
  await p.click(`${PANE} ${id('poll-option')}`)
  await until(() => p.$eval(`${PANE} ${id('poll-state')}`, (e) => e.dataset.state === 'sent'))
  await p.click(id('view-refresh'))
  h = await until(() => hits(p), (v) => v.length === 1)
  check('1440: an answer and Run again take the poll off', h.map((x) => x.key).join() === ours[1], h)
  await ctx.close()

  const e = await open(browser, base, `/views/v/${BUILTIN}`, { messages: MESSAGES.slice(2) })
  const zero = () => until(() => e.p.$eval(id('view-zero-hits'), (x) => x.textContent).catch(() => ''))
  let text = await zero()
  check('1440: with no poll left it says so, with Open in search', text.includes('No poll is waiting for your answer.') && text.includes('Open in search') && !text.includes('Nothing matches'), { text })
  await e.p.goto(`${base}/views/v/${uid(1)}`, { waitUntil: 'networkidle2', timeout: NAV })
  text = await zero()
  check('1440: a saved view keeps its own empty words and its Edit', text.includes('Nothing matches this search now.') && await shown(e.p, id('view-edit')), { text })
  await e.ctx.close()
}

async function phone(browser, base, code) {
  const w = words(code)
  const { p, ctx } = await open(browser, base, code === 'en' ? '/' : `/${code}`, { width: 390, messages: MESSAGES.slice(2) })
  await p.waitForSelector(id('sidebar-tab-views'), { timeout: NAV })
  await p.$eval(id('sidebar-tab-views'), (e) => e.click())
  await until(() => shown(p, `${ROW} a`))
  const row = await p.$eval(ROW, (e) => {
    const a = e.querySelector('a')
    const l = e.querySelector('.label')
    const b = a.getBoundingClientRect()
    return { name: l.textContent.trim(), h: Math.round(b.height), menu: Boolean(e.querySelector('button')), out: b.right > innerWidth + 1 || l.scrollWidth > l.clientWidth + 1, wide: document.documentElement.scrollWidth > innerWidth }
  })
  await p.tap(`${ROW} a`)
  const zero = await until(() => p.$eval(`${id('view-zero-hits')} p`, (e) => e.textContent.trim()).catch(() => ''))
  check(`390 ${code}: the row is named, 44 px, with no ⋯; its empty words`, row.name === w.builtin_unanswered_polls && row.h >= 44 && !row.menu && !row.out && !row.wide && zero === w.unanswered_polls_empty, { row, zero })
  await ctx.close()
}

const puppeteer = await loadPuppeteer()
const { base, stop } = await startServer()
const browser = await puppeteer.launch({ headless: true, executablePath: process.env.CHROME_PATH || undefined, args: CHROME_LAUNCH_ARGS })
try {
  await pinned(browser, base)
  await polls(browser, base)
  /* four pages at a time: one by one the 19 locales take over a minute */
  const left = [...LOCALES]
  await Promise.all(Array.from({ length: 4 }, async () => { while (left.length) await phone(browser, base, left.shift()) }))
} finally {
  await browser.close()
  await stop?.()
}
const failed = results.filter((r) => !r.ok)
console.log(`views-unanswered-polls: ${results.length - failed.length}/${results.length} passed`)
process.exit(failed.length ? 1 : 0)
