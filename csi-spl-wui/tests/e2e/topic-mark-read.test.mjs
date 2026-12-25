// SPL-9447 (owner HUM-10, t1 5d3f3e22 msg 68d36b37: "both the single action
// for a discussion and the multiple set action for marking the discussion as
// read - the same way the emails are marked as read in gmail"), in a REAL
// browser against the mock bundle, at 1440, 390 and 360 px. Three #alerts topics
// hold 2 unread lines each that name the reader.
//   1  Mark as read in one card's menu: its count goes, the topic does not
//      open, the #alerts row, the Channels number and Flow drop by 2, the
//      other two cards keep theirs, and the menu no longer lists the action
//   2  the 3 ticked, one of them already read: "Marked as read: 2 of 3 (1
//      skipped)", the selection empties, no card and no row has a count left
//   3  a reload keeps it
//   4  a message that comes afterwards counts as new again, on its card alone
//
// Red controls: the card's @mark-read handler removed (1 fails), the bar's
// useTopicBulkRead registration removed (2 fails).
//
// Run:
//   BASE_URL=<generated bundle> pnpm run test:e2e topic-mark-read
import { createRequire } from 'node:module'
import { pathToFileURL } from 'node:url'
import { mkdirSync } from 'node:fs'
import { startServer } from './lib/server.mjs'
import { CHROME_LAUNCH_ARGS, applyViewport, setPageViewport } from './lib/viewport.mjs'

const NAV_TIMEOUT = Number(process.env.NAV_TIMEOUT ?? 60000)
const OUT = process.env.OUT || ''
if (OUT) mkdirSync(OUT, { recursive: true })
const SIZES = [{ width: 1440, height: 900 }, { width: 390, height: 844 }, { width: 360, height: 640 }]
const id = (n) => `9447000${n}-9447-4944-8944-944794479447`
const TOPICS = [id(1), id(2), id(3)]
const line = (msg, task, at, body) => ({ v: 1, msg_id: msg, task_id: task, ts: at, from: 'CLE-07', from_box: 'box-a', to: '@channel', to_box: 'box-wui', kind: 'note', body, channel: 'alerts', parent_task_id: null, files: [], is_parent: msg === task ? 1 : 0 })
const LINES = TOPICS.flatMap((t, i) => [
  line(t, t, `2026-09-18T11:0${i}:00Z`, `@HUM-1 mark read topic ${i + 1}`),
  line(t.replace(/^9447/, '9448'), t, `2026-09-18T11:1${i}:00Z`, `@HUM-1 a reply in topic ${i + 1}`),
])
/* each topic was seen once, before its two lines came */
const CURSORS = Object.fromEntries(TOPICS.map((t) => ['t:' + t, { ts: '2026-09-18T10:00:00Z', id: '', count: 0 }]))

const results = []
const ok = (name, pass, ev) => {
  results.push({ name, ok: Boolean(pass) })
  console.log(`  ${pass ? 'OK  ' : 'FAIL'} ${name}${pass || ev === undefined ? '' : ' ' + JSON.stringify(ev)}`)
}

async function launch() {
  const require = createRequire(import.meta.url)
  for (const spec of [process.env.PUPPETEER_CORE, 'puppeteer-core'].filter(Boolean)) {
    try {
      const href = spec.startsWith('/') ? pathToFileURL(spec).href : pathToFileURL(require.resolve(spec)).href
      const mod = await import(href)
      return (mod.default ?? mod).launch({ executablePath: process.env.CHROME_PATH || '/usr/bin/google-chrome', headless: true, defaultViewport: null, args: CHROME_LAUNCH_ARGS })
    } catch { /* try the next spec */ }
  }
  throw new Error('puppeteer-core not resolvable: set PUPPETEER_CORE')
}

const card = (t) => `.spool-main article.msg[data-msg-id="${t}"]`
const BAR = '[data-test=topic-select-bar]'
/** true once fn(arg) holds in the page, false when it never does */
const until = (p, fn, arg, timeout = 8000) => p.waitForFunction(fn, { timeout }, arg).then(() => true, () => false)

/** The cards' new counts, the #alerts row's, the Channels and Flow numbers (0 = none drawn), and the address. */
const counts = (p) => p.evaluate((sels) => {
  const n = (sel) => parseInt(document.querySelector(sel)?.textContent.trim() || '0', 10) || 0
  return {
    cards: sels.map((s) => n(`${s} [data-test=topic-unread]`)),
    row: n('#sidebar-panel-channels a.nav-item[data-key="alerts"] [data-testid=channel-unread]'),
    channels: n('[data-testid=sidebar-tab-channels-count]'),
    flow: n('[data-testid=sidebar-tab-flow-count]'),
    path: location.pathname,
  }
}, TOPICS.map(card))
/** The three cards read exactly `want`; the counts either way. */
async function cardsRead(p, want) {
  const hit = await until(p, ([sels, w]) => sels.every((s, i) => document.querySelector(s) && (parseInt(document.querySelector(`${s} [data-test=topic-unread]`)?.textContent.trim() || '0', 10) || 0) === w[i]), [TOPICS.map(card), want])
  return { hit, ...(await counts(p)) }
}

async function open(p, size) {
  await p.goto(`${server.base}/channel/alerts`, { waitUntil: 'networkidle2', timeout: NAV_TIMEOUT })
  await applyViewport(p, size)
  await p.waitForSelector(card(TOPICS[2]), { visible: true, timeout: NAV_TIMEOUT })
}

/** The card's own menu, opened by its ⋯ button (the phone's sheet too); its entries' ids. */
async function openMenu(p, t) {
  await p.evaluate((sel) => {
    const el = document.querySelector(sel)
    el.scrollIntoView({ block: 'center' })
    el.querySelector('[data-testid=msg-menu-btn]').click()
  }, card(t))
  await p.waitForSelector('[data-testid=msg-menu-copy]', { visible: true, timeout: 8000 })
  return p.evaluate(() => [...document.querySelectorAll('[data-testid=msg-menu] [role=menuitem]')].map((e) => e.getAttribute('data-testid').replace('msg-menu-', '')))
}
/** A real click where the reader sees `sel`: scrolled into view (a phone's bar is a strip that
    scrolls sideways), at rest, and on top at its middle; false when it never is. */
async function tap(p, sel) {
  const seen = await until(p, (q) => {
    const el = document.querySelector(q)
    if (!el) return false
    el.scrollIntoView({ block: 'nearest', inline: 'nearest', behavior: 'instant' })
    const r = el.getBoundingClientRect()
    const at = [r.x, r.y].join()
    const still = window.tapAt === at
    window.tapAt = at
    return still && el.contains(document.elementFromPoint(r.x + r.width / 2, r.y + r.height / 2))
  }, sel)
  if (seen) await p.click(sel)
  return seen
}
const pick = (p, item) => p.evaluate((i) => document.querySelector(`[data-testid=msg-menu-${i}]`)?.click(), item)
const menuGone = (p) => until(p, () => !document.querySelector('[data-testid=msg-menu]'))

async function one(p, size, tag) {
  const was = await cardsRead(p, [2, 2, 2])
  ok(`${tag} the three cards show 2 new each`, was.hit, was)
  const ids = await openMenu(p, TOPICS[0])
  ok(`${tag} 1 the card's menu lists Mark as read`, ids.includes('mark-read'), ids)
  if (OUT) await p.screenshot({ path: `${OUT}/${tag}-menu.png` })
  if (size.width < 768) {
    const box = await p.evaluate(() => ({ bottom: document.querySelector('[data-testid=msg-menu-archive]').getBoundingClientRect().bottom, height: innerHeight }))
    ok(`${tag} 1 Archive is still on screen without scrolling`, box.bottom <= box.height, box)
  }
  ok(`${tag} 1 Mark as read can be clicked where it is drawn`, await tap(p, '[data-testid=msg-menu-mark-read]'))
  const now = await cardsRead(p, [0, 2, 2])
  ok(`${tag} 1 that card has no count left, the other two keep theirs`, now.hit, now)
  ok(`${tag} 1 the topic did not open`, now.path === was.path, now)
  ok(`${tag} 1 the #alerts row, the Channels number and Flow drop by its 2`, was.row > 2 && now.row === was.row - 2 && now.channels === was.channels - 2 && now.flow === was.flow - 2, { was, now })
  /* a fresh page before each further menu: on a phone the closing sheet's history
     step back arrives a moment later and would close a menu opened before it */
  await open(p, size)
  const after = await openMenu(p, TOPICS[0])
  ok(`${tag} 1 its menu no longer lists it`, !after.includes('mark-read'), after)
  await open(p, size)
}

async function several(p, tag) {
  const was = await cardsRead(p, [0, 2, 2])
  await openMenu(p, TOPICS[0])
  await pick(p, 'topic-select')
  await p.waitForSelector(BAR, { visible: true, timeout: 8000 }).catch(() => {})
  await menuGone(p)
  for (const t of TOPICS.slice(1)) await p.click(`${card(t)} .msg-select-hit`)
  ok(`${tag} 2 three topics are ticked`, await until(p, (b) => document.querySelector(b)?.getAttribute('data-count') === '3', BAR))
  if (OUT) await p.screenshot({ path: `${OUT}/${tag}-bar.png` })
  ok(`${tag} 2 the bar's Mark as read can be clicked where it is drawn`, await tap(p, `${BAR} [data-test=topic-select-act-read]`))
  const said = await until(p, () => document.querySelector('[data-testid=topic-bulk-toast-text]')?.textContent.trim() === 'Marked as read: 2 of 3 (1 skipped)')
  ok(`${tag} 2 the snackbar reads "Marked as read: 2 of 3 (1 skipped)"`, said, await p.evaluate(() => document.querySelector('[data-testid=topic-bulk-toast-text]')?.textContent || ''))
  ok(`${tag} 2 the selection empties (no bar)`, await until(p, (b) => !document.querySelector(b), BAR))
  const now = await cardsRead(p, [0, 0, 0])
  ok(`${tag} 2 no card has a count left, nothing opened`, now.hit && now.path === was.path, now)
  ok(`${tag} 2 the row, the Channels number and Flow drop by the two topics' 4`, now.row === was.row - 4 && now.channels === was.channels - 4 && now.flow === was.flow - 4, { was, now })
}

async function later(p, size, tag) {
  await open(p, size)
  const kept = await cardsRead(p, [0, 0, 0])
  ok(`${tag} 3 a reload keeps all three read`, kept.hit, kept)
  await p.evaluate((m) => {
    const k = 'spool.mock.extra-messages'
    localStorage.setItem(k, JSON.stringify([...JSON.parse(localStorage.getItem(k)), m]))
  }, line('94490002-9447-4944-8944-944794479447', TOPICS[1], new Date(Date.now() + 1000).toISOString(), '@HUM-1 one more line'))
  await open(p, size)
  const now = await cardsRead(p, [0, 1, 0])
  ok(`${tag} 4 a later message counts as new again, on its card alone`, now.hit, now)
}

const server = await startServer()
const browser = await launch()
try {
  for (const size of SIZES) {
    const tag = String(size.width)
    const ctx = await browser.createBrowserContext()
    const p = await ctx.newPage()
    const errors = []
    p.on('pageerror', (e) => errors.push(String(e).slice(0, 200)))
    await p.evaluateOnNewDocument((lines, cursors) => {
      try {
        localStorage.setItem('spool.mock.session', JSON.stringify({ hum: 'HUM-1', email: 'hum-1@example.com', name: 'FirstName LastName', t: 't1' }))
        if (localStorage.getItem('spool.mock.extra-messages')) return
        localStorage.setItem('spool.mock.extra-messages', JSON.stringify(lines))
        localStorage.setItem('spool.read-cursors', JSON.stringify(cursors))
      } catch { /* about:blank */ }
    }, LINES, CURSORS)
    await setPageViewport(p, size)
    await open(p, size)
    await one(p, size, tag)
    await several(p, tag)
    await later(p, size, tag)
    ok(`${tag} no page errors`, errors.length === 0, errors)
    await ctx.close()
  }
} finally {
  await browser.close()
  await server.stop()
}

const failed = results.filter((r) => !r.ok)
console.log(`\ntopic-mark-read: ${results.length - failed.length}/${results.length} passed`)
process.exit(failed.length ? 1 : 0)
