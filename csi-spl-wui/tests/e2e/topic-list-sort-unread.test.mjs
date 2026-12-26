// SPL-9666 (owner HUM-10, t1 8359ccff, msgs 5efe624f, 7d8a76be, 7040e142,
// 0d45590f, 7bdd8636, 0209f025): a channel's discussion list follows the
// chosen sort alone; a discussion with unread messages no longer jumps to the
// edge. The direction is read literally from top to bottom; a sort nobody
// chose a direction for in the list starts from the person's Message order,
// and a direction chosen in the list overrides it.
//
// Mock #alerts holds four topics of known priority and last update; per-topic
// read cursors make two of them unread:
//   R1  read,   priority 1, last update 01:00
//   R2  read,   priority 2, last update 00:40
//   U5  unread, priority 5, last update 00:30   (the owner's pair: U5 vs R2)
//   U4  unread, priority 4, last update 00:10
// At 1440 and 390 px, in both Message orders, sorted by Priority and by Last
// update: with no direction chosen the list is drawn in the start direction
// (newest first: priority asc, last desc; newest last: the other one), and
// after a triangle click that contradicts the setting, in that direction,
// literally. The triangle shows the drawn direction. U4 and U5 keep their
// unread mark, and New keeps them alone.
// Red control: origin/master before SPL-9666 (unread at the edge, displayOrder
// turning the sorted rows): every Priority check and the Last update checks
// with a chosen direction fail.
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
const NAME = { [R1]: 'R1', [R2]: 'R2', [U5]: 'U5', [U4]: 'U4' }
const at = (hm) => `2026-10-18T${hm}:00.000Z`
const row = (msgId, task, ts, isParent, body) => ({
  v: 1, msg_id: msgId, task_id: task, ts, received_at: ts, from: 'HUM-2', from_box: 'box-wui', to: '@channel', to_box: 'box-wui',
  kind: 'note', body, files: [], channel: 'alerts', parent_task_id: null, is_parent: isParent,
})
const EXTRA = [
  row(U4, U4, at('00:00'), 1, 'unread topic, priority 4'),
  row(id(14), U4, at('00:10'), 0, 'unread reply on P4'),
  row(U5, U5, at('00:20'), 1, 'unread topic, priority 5'),
  row(id(15), U5, at('00:30'), 0, 'unread reply on P5'),
  row(R2, R2, at('00:40'), 1, 'read topic, priority 2'),
  row(R1, R1, at('01:00'), 1, 'read topic, priority 1'),
]
const PRIORITIES = { [R1]: 1, [R2]: 2, [U5]: 5, [U4]: 4 }
const CURSORS = {
  [`t:${U4}`]: { ts: at('00:05'), id: '', count: 0 },
  [`t:${U5}`]: { ts: at('00:25'), id: '', count: 0 },
  [`t:${R2}`]: { ts: at('02:00'), id: '', count: 0 },
  [`t:${R1}`]: { ts: at('02:00'), id: '', count: 0 },
}
/* top to bottom */
const ORDER = {
  priority: { asc: ['R1', 'R2', 'U4', 'U5'], desc: ['U5', 'U4', 'R2', 'R1'] },
  last: { desc: ['R1', 'R2', 'U5', 'U4'], asc: ['U4', 'U5', 'R2', 'R1'] },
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

/* the four topics in drawn order (top first), with their unread mark */
function drawn(p) {
  return p.evaluate((names) => {
    const els = [...document.querySelectorAll('article.msg[data-msg-id]')].filter((el) => names[el.getAttribute('data-msg-id')] && !el.closest('[data-test=topic-section]'))
    return els.map((el) => ({ n: names[el.getAttribute('data-msg-id')], unread: Boolean(el.querySelector('[data-test=topic-unread]')) }))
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

async function run(browser, vp, order) {
  const tag = `${vp.width}px, ${order}`
  const ctx = await browser.createBrowserContext()
  const p = await ctx.newPage()
  const errors = []
  p.on('pageerror', (e) => errors.push(String(e).slice(0, 200)))
  try {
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
    const marks = await poll(() => drawn(p), (l) => l.length === 4 && l.filter((c) => c.unread).length === 2)
    ok(`${tag}: the four topics are drawn, U4 and U5 carry the unread mark (not vacuous)`, marks.length === 4 && marks.filter((c) => c.unread).map((c) => c.n).sort().join() === 'U4,U5', { list: marks })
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
    for (const order of ['newest-first', 'newest-last']) await run(browser, vp, order)
  }
} finally {
  await browser.close()
  await server.stop()
}

const failed = results.filter((r) => !r.ok)
console.log(failed.length ? `FAIL: ${failed.length}/${results.length} checks failed` : `${results.length}/${results.length} checks passed`)
process.exit(failed.length ? 1 : 0)
