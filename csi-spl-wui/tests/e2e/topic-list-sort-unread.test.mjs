// SPL-9666 (owner HUM-10, t1 8359ccff, msgs 5efe624f, 7d8a76be, 7040e142,
// 0d45590f, 7bdd8636, 0209f025): a channel's discussion list follows the
// chosen sort alone; a discussion with unread messages no longer jumps to the
// edge. The direction is read literally from top to bottom; a sort nobody
// chose a direction for in the list starts from the person's Message order,
// and a direction chosen in the list overrides it.
//
// Mock #alerts holds five topics of known priority and last update, one of
// each priority 1 to 5; per-topic read cursors make two of them unread:
//   R1  read,   priority 1, last update 01:00
//   R2  read,   priority 2, last update 00:40
//   U5  unread, priority 5, last update 00:30   (the owner's pair: U5 vs R2)
//   N3  read,   no priority set (it sorts as 3), last update 00:22
//   U4  unread, priority 4, last update 00:10
// At 1440 and 390 px, in both Message orders, sorted by Priority and by Last
// update: with no direction chosen the list is drawn in the start direction
// (newest first: priority asc, last desc; newest last: the other one), and
// after a triangle click that contradicts the setting, in that direction,
// literally. The triangle shows the drawn direction. U4 and U5 keep their
// unread mark, and New keeps them alone.
// A message that arrives while the list is open and sorted (liveRun, the same
// sizes, Message orders and sorts): a live reply makes the read P2 card unread,
// and a new discussion of someone else (L3, no priority) comes in; each card
// lands where the chosen sort puts it, not at the unread edge.
// Red control: on a bundle of origin/master before SPL-9666 (unread at the
// edge, displayOrder turning the sorted rows) 36 of the 72 checks fail, not
// every one: all 16 order checks after a live message, and 20 others (the
// Priority order from the Message order, the triangles under newest last, most
// Last update orders). The Priority order with a chosen direction is the same
// there, so it stays green; it goes red when an unset priority does not sort as 3.
//
// Run:
//   BASE_URL=<generated bundle> pnpm run test:e2e topic-list-sort-unread
import { createRequire } from 'node:module'
import { pathToFileURL } from 'node:url'
import { startServer } from './lib/server.mjs'
import { CHROME_LAUNCH_ARGS, applyViewport, setPageViewport } from './lib/viewport.mjs'

const NAV = Number(process.env.NAV_TIMEOUT ?? 90000)
const CHANNEL = '/channel/alerts'
const id = (n) => `96669666-9666-4966-8966-9666966600${String(n).padStart(2, '0')}`
const R1 = id(1)
const R2 = id(2)
const U5 = id(3)
const U4 = id(4)
const N3 = id(5)
/* L3 arrives live (liveRun) */
const L3 = id(6)
const NAME = { [R1]: 'R1', [R2]: 'R2', [N3]: 'N3', [U5]: 'U5', [U4]: 'U4', [L3]: 'L3' }
const at = (hm) => `2026-10-18T${hm}:00.000Z`
const row = (msgId, task, ts, isParent, body) => ({
  v: 1, msg_id: msgId, task_id: task, ts, received_at: ts, from: 'HUM-2', from_box: 'box-wui', to: '@channel', to_box: 'box-wui',
  kind: 'note', body, files: [], channel: 'alerts', parent_task_id: null, is_parent: isParent,
})
const EXTRA = [
  row(U4, U4, at('00:00'), 1, 'unread topic, priority 4'),
  row(id(14), U4, at('00:10'), 0, 'unread reply on P4'),
  row(U5, U5, at('00:20'), 1, 'unread topic, priority 5'),
  row(N3, N3, at('00:22'), 1, 'read topic, no priority set'),
  row(id(15), U5, at('00:30'), 0, 'unread reply on P5'),
  row(R2, R2, at('00:40'), 1, 'read topic, priority 2'),
  row(R1, R1, at('01:00'), 1, 'read topic, priority 1'),
]
/* N3 has none on purpose: the list must sort it as 3 */
const PRIORITIES = { [R1]: 1, [R2]: 2, [U5]: 5, [U4]: 4 }
const CURSORS = {
  /* the reader has read the channel: only what comes later (L3's first message) is new there */
  'ch:alerts': { ts: at('02:00'), id: '' },
  [`t:${U4}`]: { ts: at('00:05'), id: '', count: 0 },
  [`t:${U5}`]: { ts: at('00:25'), id: '', count: 0 },
  [`t:${N3}`]: { ts: at('02:00'), id: '', count: 0 },
  [`t:${R2}`]: { ts: at('02:00'), id: '', count: 0 },
  [`t:${R1}`]: { ts: at('02:00'), id: '', count: 0 },
}
/* top to bottom */
const ORDER = {
  priority: { asc: ['R1', 'R2', 'N3', 'U4', 'U5'], desc: ['U5', 'U4', 'N3', 'R2', 'R1'] },
  last: { desc: ['R1', 'R2', 'U5', 'N3', 'U4'], asc: ['U4', 'N3', 'U5', 'R2', 'R1'] },
}
/* after a live reply on R2 */
const AFTER_REPLY = {
  priority: ORDER.priority,
  last: { desc: ['R2', 'R1', 'U5', 'N3', 'U4'], asc: ['U4', 'N3', 'U5', 'R1', 'R2'] },
}
/* then after L3 arrives: two priority 3 cards, the last updated first in both directions */
const AFTER_NEW = {
  priority: { asc: ['R1', 'R2', 'L3', 'N3', 'U4', 'U5'], desc: ['U5', 'U4', 'L3', 'N3', 'R2', 'R1'] },
  last: { desc: ['L3', 'R2', 'R1', 'U5', 'N3', 'U4'], asc: ['U4', 'N3', 'U5', 'R1', 'R2', 'L3'] },
}
const START = { 'newest-first': { priority: 'asc', last: 'desc' }, 'newest-last': { priority: 'desc', last: 'asc' } }
const other = (d) => (d === 'asc' ? 'desc' : 'asc')

const results = []
const ok = (name, pass, ev) => {
  results.push({ name, ok: pass })
  console.log(`  ${pass ? 'OK  ' : 'FAIL'} ${name}${ev === undefined ? '' : ' ' + JSON.stringify(ev)}`)
}
const sleep = (ms) => new Promise((r) => setTimeout(r, ms))

async function launch() {
  const require = createRequire(import.meta.url)
  for (const spec of [process.env.PUPPETEER_CORE, 'puppeteer-core'].filter(Boolean)) {
    try {
      const href = spec.startsWith('/') ? pathToFileURL(spec).href : pathToFileURL(require.resolve(spec)).href
      const mod = await import(href)
      const puppeteer = mod.default ?? mod
      return puppeteer.launch({ executablePath: process.env.CHROME_PATH || '/usr/bin/google-chrome', headless: true, args: CHROME_LAUNCH_ARGS })
    } catch { /* try the next spec */ }
  }
  throw new Error('puppeteer-core not resolvable: set PUPPETEER_CORE')
}

async function poll(fn, pred, ms = 8000) {
  const t0 = Date.now()
  let s = await fn()
  while (!pred(s) && Date.now() - t0 < ms) {
    await sleep(200)
    s = await fn()
  }
  return s
}

/* the test's topics in drawn order (top first), with their unread mark and priority label (always there, SPL-9686: 3 when nobody set it) */
function drawn(p) {
  return p.evaluate((names) => {
    const els = [...document.querySelectorAll('article.msg[data-msg-id]')].filter((el) => names[el.getAttribute('data-msg-id')] && !el.closest('[data-test=topic-section]'))
    return els.map((el) => ({ n: names[el.getAttribute('data-msg-id')], unread: Boolean(el.querySelector('[data-test=topic-unread]')), prio: el.querySelector('[data-testid=topic-priority-badge]')?.getAttribute('data-priority') || '' }))
  }, NAME)
}
const seq = (list) => list.map((c) => c.n).join(' ')

async function openPop(p) {
  if (!(await p.$('[data-testid=topic-list-sort-group]'))) await p.click('[data-testid=topic-list-sort]')
  await p.waitForSelector('[data-testid=topic-list-sort-group]', { timeout: 5000 })
}
async function chooseSort(p, value) {
  await openPop(p)
  await p.click(`[data-testid=topic-list-sort-${value}]`)
  await p.waitForFunction((v) => document.querySelector('[data-testid=topic-list-control]')?.getAttribute('data-sort') === v, { timeout: 5000 }, value)
}
const triangle = (p, key) => p.$eval(`[data-testid=topic-list-sort-dir-${key}]`, (el) => el.getAttribute('data-dir'))
async function chooseFilter(p, value) {
  if (!(await p.$('[data-testid=topic-list-filter-group]'))) await p.click('[data-testid=topic-list-filter]')
  await p.waitForSelector(`[data-testid=topic-list-filter-${value}]`, { timeout: 5000 })
  await p.click(`[data-testid=topic-list-filter-${value}]`)
  await p.waitForFunction((v) => document.querySelector('[data-testid=topic-list-control]')?.getAttribute('data-filter') === v, { timeout: 5000 }, value)
  await p.keyboard.press('Escape')
}

/* a fresh browser profile on #alerts, the list drawn in `order` with its unread marks */
async function openList(browser, vp, order) {
  const ctx = await browser.createBrowserContext()
  const p = await ctx.newPage()
  const errors = []
  p.on('pageerror', (e) => errors.push(String(e).slice(0, 200)))
  await p.evaluateOnNewDocument((extra, prio, cursors) => {
    try {
      localStorage.setItem('spool.mock.session', JSON.stringify({ hum: 'HUM-1', email: 'hum-1@example.com', name: 'FirstName LastName', t: 't1' }))
      localStorage.setItem('spool.mock.extra-messages', JSON.stringify(extra))
      localStorage.setItem('spool.mock.priorities', JSON.stringify(prio))
      localStorage.setItem('spool.read-cursors', JSON.stringify(cursors))
    } catch { /* about:blank */ }
  }, EXTRA, PRIORITIES, CURSORS)
  await setPageViewport(p, vp)
  await p.goto(server.base + CHANNEL, { waitUntil: 'networkidle2', timeout: NAV })
  await applyViewport(p, vp)
  await p.waitForSelector(`article.msg[data-msg-id="${R1}"]`, { timeout: NAV })
  await p.waitForSelector('[data-testid=topic-list-control]', { timeout: 10000 })
  await p.evaluate((o) => document.querySelector('#__nuxt').__vue_app__.config.globalProperties.$pinia._s.get('session').setViewPref('message_order', o), order)
  const marks = await poll(() => drawn(p), (l) => l.length === 5 && l.filter((c) => c.unread).length === 2)
  return { ctx, p, errors, marks }
}

/* the hub holds one more row (the mock's extra lines) and the socket delivers it into the open list */
const deliver = (p, r) => p.evaluate((r) => {
  const ts = new Date().toISOString()
  const live = { ...r, ts, received_at: ts }
  const extra = JSON.parse(localStorage.getItem('spool.mock.extra-messages') || '[]')
  localStorage.setItem('spool.mock.extra-messages', JSON.stringify([...extra, live]))
  document.querySelector('#__nuxt').__vue_app__.config.globalProperties.$pinia._s.get('channel').ingestLive(live)
}, r)

/* the card `n` is drawn unread, so the message is in the list; then the order.
   Under Priority the order is the same before and after a reply: only the mark tells it came. */
async function landed(p, n, want) {
  const came = await poll(() => drawn(p), (l) => l.some((c) => c.n === n && c.unread))
  const list = await poll(() => drawn(p), (l) => seq(l) === want)
  return { unread: came.some((c) => c.n === n && c.unread) && list.some((c) => c.n === n && c.unread), got: seq(list) }
}

/* W1: a message arrives while the list is open and a sort is chosen */
async function liveRun(browser, vp, order, sort) {
  const tag = `${vp.width}px, ${order}, ${sort}, live`
  const { ctx, p, errors } = await openList(browser, vp, order)
  try {
    await chooseSort(p, sort)
    const start = START[order][sort]
    await deliver(p, row(id(16), R2, '', 0, 'live reply on P2'))
    const want = AFTER_REPLY[sort][start].join(' ')
    const reply = await landed(p, 'R2', want)
    ok(`${tag}: a reply makes R2 unread and it lands by ${sort} ${start} (no direction chosen): ${want}`, reply.unread && reply.got === want, reply)
    const chosen = other(start)
    await p.click(`[data-testid=topic-list-sort-dir-${sort}]`)
    await deliver(p, row(L3, L3, '', 1, 'live new topic, no priority set'))
    const want2 = AFTER_NEW[sort][chosen].join(' ')
    const fresh = await landed(p, 'L3', want2)
    ok(`${tag}: a new discussion L3 is unread and lands by ${sort} ${chosen} chosen in the list: ${want2}`, fresh.unread && fresh.got === want2, fresh)
    ok(`${tag}: no page error`, errors.length === 0, errors)
  } finally {
    await ctx.close()
  }
}

async function run(browser, vp, order) {
  const tag = `${vp.width}px, ${order}`
  const { ctx, p, errors, marks } = await openList(browser, vp, order)
  try {
    ok(`${tag}: the five topics are drawn, U4 and U5 carry the unread mark (not vacuous)`, marks.length === 5 && marks.filter((c) => c.unread).map((c) => c.n).sort().join() === 'U4,U5', { list: marks })
    const badges = Object.fromEntries((await drawn(p)).map((c) => [c.n, c.prio]))
    ok(`${tag}: the cards hold priority 1, 2, none set (shown as 3), 4 and 5`, ['R1', 'R2', 'N3', 'U4', 'U5'].map((n) => badges[n]).join() === '1,2,3,4,5', { badges })
    for (const sort of ['priority', 'last']) {
      await chooseSort(p, sort)
      const start = START[order][sort]
      ok(`${tag}, ${sort}, no direction chosen: the triangle shows ${start}`, (await triangle(p, sort)) === start, { dir: await triangle(p, sort) })
      const want = ORDER[sort][start].join(' ')
      const got = await poll(() => drawn(p), (l) => seq(l) === want)
      ok(`${tag}, ${sort} ${start} (from the Message order): ${want}`, seq(got) === want, { got: seq(got) })
      /* a direction chosen in the list that contradicts the setting */
      await p.click(`[data-testid=topic-list-sort-dir-${sort}]`)
      const chosen = other(start)
      await poll(() => triangle(p, sort), (d) => d === chosen, 4000)
      ok(`${tag}, ${sort}: one click flips the triangle to ${chosen}`, (await triangle(p, sort)) === chosen, { dir: await triangle(p, sort) })
      const want2 = ORDER[sort][chosen].join(' ')
      const got2 = await poll(() => drawn(p), (l) => seq(l) === want2)
      ok(`${tag}, ${sort} ${chosen} chosen in the list, read top to bottom: ${want2}`, seq(got2) === want2, { got: seq(got2) })
    }
    await p.keyboard.press('Escape')
    await chooseFilter(p, 'new')
    const kept = await poll(() => drawn(p), (l) => seq(l).split(' ').sort().join() === 'U4,U5')
    ok(`${tag}: New keeps U4 and U5 only, each with its mark`, seq(kept).split(' ').sort().join() === 'U4,U5' && kept.every((c) => c.unread), { kept })
    ok(`${tag}: no page error`, errors.length === 0, errors)
  } finally {
    await ctx.close()
  }
}

const server = await startServer()
const browser = await launch()
try {
  for (const vp of [{ width: 1440, height: 900 }, { width: 390, height: 844 }]) {
    for (const order of ['newest-first', 'newest-last']) {
      await run(browser, vp, order)
      for (const sort of ['priority', 'last']) await liveRun(browser, vp, order, sort)
    }
  }
} finally {
  await browser.close()
  await server.stop()
}

const failed = results.filter((r) => !r.ok)
console.log(failed.length ? `FAIL: ${failed.length}/${results.length} checks failed` : `${results.length}/${results.length} checks passed`)
process.exit(failed.length ? 1 : 0)
