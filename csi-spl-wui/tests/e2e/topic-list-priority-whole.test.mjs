// SPL-9668 part 2 (spec 150 3.2; owner HUM-10, t1 8359ccff msg 5efe624f: "if I
// have selected that I want priority ascending order, on the top should be: 1.
// the priority 1, 1, 1, 1 2. 2, 2, 2 ..."): a channel's discussion list sorted
// by Priority covers the whole channel, not the loaded pages.
//
// The mock pages #alerts as the hub does (`spool.mock.topic-pages`, 20 topics a
// page): 60 topics, T59 the oldest. T59 is priority 1, T58 is 2, T57 is 5, the
// rest unset (3). By last update these three are on the last page. At 1440 and
// 390 px:
//   - Last update: T59 is not in the list; Priority: T59, T58 stand first with
//     older pages left (T57 not loaded), and no "Sorted: the N topics loaded"
//     snackbar was ever drawn;
//   - Load more to the end: every topic once, in priority order, T57 last;
//   - a reload keeps it: T59 first again;
//   - a priority set to 1 on a topic not loaded brings its card to the top, one
//     set on a loaded card moves it; a live reply in a topic not loaded puts it
//     first of its priority; no reload;
//   - a live reply in T57 (5), not loaded, draws no card; Load more skips no page;
//   - the triangle: T57 (5) first;
//   - newest last: 1 at the bottom, Load more above; 1 at the top, Load more below;
//   - a hub that does not know sort=: the loaded rows are sorted, Load more
//     reaches T59 and it stands first, no error.
//
// Run:
//   BASE_URL=<generated bundle> pnpm run test:e2e topic-list-priority-whole
import { createRequire } from 'node:module'
import { pathToFileURL } from 'node:url'
import { startServer } from './lib/server.mjs'
import { CHROME_LAUNCH_ARGS, applyViewport, setPageViewport } from './lib/viewport.mjs'

const NAV = Number(process.env.NAV_TIMEOUT ?? 90000)
const N = 60
const id = (n) => `96689668-9668-4968-8968-9668966800${String(n).padStart(2, '0')}`
const T0 = Date.parse('2026-10-18T12:00:00Z')
const row = (msgId, n, ts, isParent, body) => ({
  v: 1, msg_id: msgId, task_id: id(n), ts, received_at: ts, from: 'HUM-2', from_box: 'box-wui', to: '@channel', to_box: 'box-wui',
  kind: 'note', body, files: [], channel: 'alerts', parent_task_id: null, is_parent: isParent,
})
const EXTRA = Array.from({ length: N }, (_, n) => row(id(n), n, new Date(T0 - n * 60000).toISOString(), 1, `topic ${n}`)).reverse()
const PRIO = { [id(59)]: 1, [id(58)]: 2, [id(57)]: 5 }
const THREES = Array.from({ length: 57 }, (_, n) => n)

const results = []
const ok = (name, pass, ev) => {
  results.push({ name, ok: pass })
  console.log(`  ${pass ? 'OK  ' : 'FAIL'} ${name}${ev === undefined || pass ? '' : ' ' + JSON.stringify(ev)}`)
}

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

/* the seeded topics in drawn order, top first, by number */
const drawn = (p) => p.evaluate((base) => [...document.querySelectorAll('article.msg[data-msg-id]')]
  .filter((el) => !el.closest('[data-test=topic-section]')).map((el) => el.getAttribute('data-msg-id'))
  .filter((v) => v.startsWith(base)).map((v) => Number(v.slice(-2))), id(0).slice(0, -2))

/* waits for the drawn order to satisfy `pred`; the last order read either way */
async function until(p, pred, ms = 8000) {
  const t0 = Date.now()
  let list = await drawn(p)
  while (!pred(list) && Date.now() - t0 < ms) {
    await new Promise((r) => setTimeout(r, 100))
    list = await drawn(p)
  }
  return list
}
const starts = (...head) => (l) => l.slice(0, head.length).join() === head.join()

const store = (p, name, fn, ...args) => p.evaluate((name, src, args) => {
  const s = document.querySelector('#__nuxt').__vue_app__.config.globalProperties.$pinia._s.get(name)
  return new Function('s', 'args', `return (${src})(s, ...args)`)(s, args)
}, name, String(fn), args)

async function open(browser, vp, { old = false } = {}) {
  const ctx = await browser.createBrowserContext()
  const p = await ctx.newPage()
  const errors = []
  p.on('pageerror', (e) => errors.push(String(e).slice(0, 200)))
  await p.evaluateOnNewDocument((extra, prio, old) => {
    /* the mock tenant's 4 s poll reads page 1 again and would drop the pages Load more brought; a live tab has no poll */
    const every = window.setInterval
    window.setInterval = (fn, ms, ...a) => (ms === 4000 ? 0 : every(fn, ms, ...a))
    window.__snackbars = 0
    new MutationObserver(() => { if (document.querySelector('[data-testid=topic-list-window]')) window.__snackbars++ }).observe(document, { childList: true, subtree: true })
    try {
      if (localStorage.getItem('spool.mock.topic-pages')) return
      localStorage.setItem('spool.mock.session', JSON.stringify({ hum: 'HUM-1', email: 'hum-1@example.com', name: 'FirstName LastName', t: 't1' }))
      localStorage.setItem('spool.mock.extra-messages', JSON.stringify(extra))
      localStorage.setItem('spool.mock.priorities', JSON.stringify(prio))
      localStorage.setItem('spool.mock.topic-pages', JSON.stringify({ size: 20, old }))
    } catch { /* about:blank */ }
  }, EXTRA, PRIO, old)
  await setPageViewport(p, vp)
  await load(p, vp)
  return { ctx, p, errors }
}

async function load(p, vp) {
  await p.goto(server.base + '/channel/alerts', { waitUntil: 'networkidle2', timeout: NAV })
  await applyViewport(p, vp)
  await p.waitForSelector('[data-testid=topic-list-control]', { timeout: 10000 })
  await until(p, (l) => l.length > 0)
}

async function sortBy(p, value) {
  if (!(await p.$('[data-testid=topic-list-sort-group]'))) await p.click('[data-testid=topic-list-sort]')
  await p.waitForSelector(`[data-testid=topic-list-sort-${value}]`, { timeout: 5000 })
  await p.click(`[data-testid=topic-list-sort-${value}]`)
  await p.keyboard.press('Escape')
}

async function flip(p) {
  await p.click('[data-testid=topic-list-sort]')
  await p.waitForSelector('[data-testid=topic-list-sort-dir-priority]', { timeout: 5000 })
  await p.click('[data-testid=topic-list-sort-dir-priority]')
  await p.keyboard.press('Escape')
}

/* clicks Load more until it goes; the number of clicks */
async function loadAll(p) {
  let clicks = 0
  await moreAt(p)
  while (clicks < 10 && await p.$('[data-testid=load-more]')) {
    await p.$eval('[data-testid=load-more]', (b) => b.click())
    clicks++
    await p.waitForFunction(() => !document.querySelector('[data-testid=load-more][aria-busy=true]'), { timeout: 8000 })
    await new Promise((r) => setTimeout(r, 150))
  }
  return clicks
}

/* where Load more stands, 'above' or 'below' the cards; the button comes once the short-list fill has read page 2. '' = never */
const moreAt = (p) => p.waitForSelector('[data-testid=load-more]', { timeout: 8000 }).then(() => p.evaluate(() => {
  const b = document.querySelector('[data-testid=load-more]')
  const card = document.querySelector('article.msg[data-msg-id]')
  return b && card ? (b.compareDocumentPosition(card) & Node.DOCUMENT_POSITION_FOLLOWING ? 'above' : 'below') : ''
}), () => '')

/* a topic's priority changed elsewhere: the hub holds it, then its frame comes */
async function prioFrame(p, n, priority) {
  await p.evaluate((t, v) => {
    const held = JSON.parse(localStorage.getItem('spool.mock.priorities'))
    localStorage.setItem('spool.mock.priorities', JSON.stringify({ ...held, [t]: v }))
  }, id(n), priority)
  await store(p, 'channel', (s, f) => { s.applyPriority(f) }, { type: 'topic_priority', task_id: id(n), priority, channel: 'alerts' })
}

/* a reply someone posts now in topic `n`: the hub holds it, then its frame comes */
async function liveReply(p, n) {
  const reply = row(id(99).replace(/^9668/, '9669'), n, new Date().toISOString(), 0, 'live reply')
  await p.evaluate((r) => localStorage.setItem('spool.mock.extra-messages', JSON.stringify([...JSON.parse(localStorage.getItem('spool.mock.extra-messages')), r])), reply)
  await store(p, 'channel', (s, r) => { s.ingestLive(r) }, reply)
}

async function wholeRun(browser, vp) {
  const tag = `${vp.width}px`
  const { ctx, p, errors } = await open(browser, vp)
  try {
    const last = await until(p, starts(0, 1, 2))
    ok(`${tag}: by Last update the priority 1 discussion is not in the list (it is past page 1)`, starts(0, 1, 2)(last) && !last.includes(59) && last.length < N, last)
    await sortBy(p, 'priority')
    const top = await until(p, starts(59, 58, 0, 1))
    ok(`${tag}: by Priority it stands first, then the 2, then the 3s by last update; older pages are left`, starts(59, 58, 0, 1)(top) && !top.includes(57) && (await moreAt(p)) === 'below', top)
    const clicks = await loadAll(p)
    const all = await until(p, (l) => l.length === N)
    ok(`${tag}: Load more (${clicks} clicks) reaches every discussion once, in order, the 5 last`, clicks > 0 && all.join() === [59, 58, ...THREES, 57].join(), all)
    ok(`${tag}: no "Sorted: the N topics loaded" snackbar was drawn`, (await p.evaluate(() => window.__snackbars)) === 0)

    await load(p, vp)
    const again = await until(p, starts(59, 58, 0))
    ok(`${tag}: a reload keeps the order from the first page`, starts(59, 58, 0)(again) && !again.includes(57), again)
    await prioFrame(p, 57, 1)
    const up = await until(p, starts(57, 59, 58, 0))
    ok(`${tag}: priority 1 set on a discussion not loaded brings it to the top, no reload`, starts(57, 59, 58, 0)(up), up)
    await prioFrame(p, 3, 2)
    const moved = await until(p, starts(57, 59, 3, 58, 0))
    ok(`${tag}: priority 2 set on a loaded one moves its card`, starts(57, 59, 3, 58, 0)(moved), moved)
    ok(`${tag}: T55 is not loaded yet (not vacuous)`, !moved.includes(55), moved)
    await liveReply(p, 55)
    const live = await until(p, starts(57, 59, 3, 58, 55, 0))
    ok(`${tag}: a live reply in a discussion not loaded puts it first of its priority`, starts(57, 59, 3, 58, 55, 0)(live), live)
    await prioFrame(p, 57, 5)
    await flip(p)
    const five = await until(p, starts(57, 55, 0, 1))
    ok(`${tag}: the other direction puts the 5 first`, starts(57, 55, 0, 1)(five) && !five.includes(59), five)
    ok(`${tag}: no page error`, errors.length === 0, errors)
  } finally {
    await ctx.close()
  }
}

/* W1: a live reply past the loaded end waits for its page; Load more goes on where the pages ended */
async function pastEndRun(browser, vp) {
  const tag = `${vp.width}px, past the end`
  const { ctx, p, errors } = await open(browser, vp)
  try {
    await sortBy(p, 'priority')
    /* 30 cards = the short-list fill is done */
    const before = await until(p, (l) => l.length === 30 && starts(59, 58, 0)(l))
    await liveReply(p, 57)
    await p.waitForFunction((t) => document.querySelector('#__nuxt').__vue_app__.config.globalProperties.$pinia._s.get('channel').priorityFor(t) === 5, { timeout: 8000 }, id(57))
    await new Promise((r) => setTimeout(r, 300))
    const after = await drawn(p)
    ok(`${tag}: a live reply for the 5, not loaded, draws no card ahead of the pages left`, before.length === 30 && !before.includes(57) && after.join() === before.join(), after)
    const whole = [59, 58, ...THREES, 57]
    let inOrder = true
    let clicks = 0
    for (let n = after.length; clicks < 10 && await p.$('[data-testid=load-more]'); clicks++) {
      await p.$eval('[data-testid=load-more]', (b) => b.click())
      const list = await until(p, (l) => l.length > n)
      n = list.length
      inOrder &&= list.join() === whole.slice(0, n).join()
    }
    ok(`${tag}: each Load more (${clicks}) draws the next discussions, none skipped, the 5 last`, clicks > 0 && inOrder && (await drawn(p)).join() === whole.join(), await drawn(p))
    ok(`${tag}: no page error`, errors.length === 0, errors)
  } finally {
    await ctx.close()
  }
}

async function newestLastRun(browser, vp) {
  const tag = `${vp.width}px, newest last`
  const { ctx, p, errors } = await open(browser, vp)
  try {
    await store(p, 'session', (s) => { s.setViewPref('message_order', 'newest-last') })
    await sortBy(p, 'priority')
    /* inside one priority the last updated is on top in both directions, so an older 3 stands above the 2 */
    const end = (l) => l[0] === 0 && l.slice(-2).join() === '58,59'
    const low = await until(p, end)
    ok(`${tag}: 1 stands at the bottom, where this reader's list opens, Load more above`, end(low) && !low.includes(57) && (await moreAt(p)) === 'above', low)
    await flip(p)
    const top = await until(p, starts(59, 58, 0))
    ok(`${tag}: 1 chosen at the top stands there, Load more below`, starts(59, 58, 0)(top) && (await moreAt(p)) === 'below', top)
    ok(`${tag}: no page error`, errors.length === 0, errors)
  } finally {
    await ctx.close()
  }
}

async function oldHubRun(browser, vp) {
  const tag = `${vp.width}px, a hub without sort=`
  const { ctx, p, errors } = await open(browser, vp, { old: true })
  try {
    await sortBy(p, 'priority')
    const part = await until(p, starts(0, 1, 2))
    ok(`${tag}: the loaded discussions are listed`, starts(0, 1, 2)(part) && !part.includes(59), part)
    await loadAll(p)
    const all = await until(p, (l) => l.length === N)
    ok(`${tag}: Load more reaches the rest, sorted by priority here`, all.join() === [59, 58, ...THREES, 57].join(), all)
    ok(`${tag}: no error notice, no page error`, !(await store(p, 'channel', (s) => s.error)) && errors.length === 0, errors)
  } finally {
    await ctx.close()
  }
}

const server = await startServer()
const browser = await launch()
try {
  /* one browser profile per run, so the eight run side by side */
  await Promise.all([{ width: 1440, height: 900 }, { width: 390, height: 844 }].flatMap((vp) => [wholeRun, pastEndRun, newestLastRun, oldHubRun].map((run) => run(browser, vp))))
} finally {
  await browser.close()
  await server.stop()
}

const failed = results.filter((r) => !r.ok)
console.log(failed.length ? `FAIL: ${failed.length}/${results.length} checks failed` : `${results.length}/${results.length} checks passed`)
process.exit(failed.length ? 1 : 0)
