// SPL-7335 (HUM-10, t1 3944bfc5, msgs 4d393c33, 235e2b33, bd503755,
// ffc5d95d): Up / Down (and j / k) in the topic pane (the 3rd panel) scroll
// the newly selected reply to the pane's edge: its TOP edge when the reader
// reads newest first, its BOTTOM edge when newest last. The topic's own
// header (its text) stays pinned at the pane's top (newest first) or bottom
// (newest last) while the replies scroll under it.
//
// Against the lde mock (no hub), a 1280x800 desktop, no touch, reduced
// motion (the scroll is instant, so the box is read right after the key):
//   - a channel topic with 14 tall replies opens in the topic pane
//   - per order (newest-first, newest-last): the first card of the feed is
//     selected, Down is pressed 5 times; after each press the selected reply's
//     top (newest first) or bottom (newest last) sits on the scroller's edge
//     (1 px), unless the scroller is at its end and cannot move further
//   - Up then walks back; the same edge holds
//   - the topic header is above the replies' scroller (newest first) or below
//     it (newest last)
//
// Run:
//   BASE_URL=<generated bundle> node tests/e2e/thread-arrow-autoscroll.test.mjs
import { createRequire } from 'node:module'
import { pathToFileURL } from 'node:url'
import { startServer } from './lib/server.mjs'
import { CHROME_LAUNCH_ARGS } from './lib/viewport.mjs'

const NAV_TIMEOUT = Number(process.env.NAV_TIMEOUT ?? 60000)
const TASK = '3944bfc5-0000-4b8f-bfba-52e153b30a00'
const N = 14
const rid = (i) => `3944bfc5-0000-4b8f-bfba-52e153b30b${String(i).padStart(2, '0')}`
const row = (msg_id, min, body, is_parent) => ({
  v: 1, msg_id, task_id: TASK, ts: `2026-11-27T10:${String(min).padStart(2, '0')}:00Z`, from: 'HUM-1', from_box: 'box-wui',
  to: '@channel', to_box: 'box-wui', kind: 'note', body, channel: 'alerts', parent_task_id: null, is_parent, files: [],
})
const tall = (i) => [`autoscroll reply ${i}`, 'line two', 'line three', 'line four', 'line five'].join('\n')
const EXTRA = [row(TASK, 0, 'autoscroll topic starter', 1), ...Array.from({ length: N }, (_, i) => row(rid(i + 1), i + 1, tall(i + 1), 0))]

const results = []
const ok = (name, pass, ev) => {
  results.push({ name, ok: Boolean(pass) })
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
      return puppeteer.launch({
        executablePath: process.env.CHROME_PATH || '/usr/bin/google-chrome',
        headless: true,
        defaultViewport: null,
        args: CHROME_LAUNCH_ARGS,
      })
    } catch { /* try the next spec */ }
  }
  throw new Error('puppeteer-core not resolvable: set PUPPETEER_CORE')
}

const PANE_FEED = '.topic [role="feed"] article.msg'

/** The selected (focused) reply's box against its scroller's box, and the header's place. */
const measure = (p) => p.evaluate(() => {
  const el = document.activeElement?.closest?.('article.msg')
  const sc = el?.closest('.feed-body')
  if (!el || !sc) return null
  const r = el.getBoundingClientRect()
  const s = sc.getBoundingClientRect()
  const head = document.querySelector('aside.topic > header')?.getBoundingClientRect()
  return {
    id: el.getAttribute('data-msg-id'),
    top: Math.round(r.top - s.top),
    bottom: Math.round(s.bottom - r.bottom),
    atTop: sc.scrollTop <= 1,
    atEnd: sc.scrollTop + sc.clientHeight >= sc.scrollHeight - 1,
    headAbove: head ? head.bottom <= s.top + 1 : null,
    headBelow: head ? head.top >= s.bottom - 1 : null,
  }
})

/** The edge the order aligns to holds, or the scroller cannot move that way any more. */
function onEdge(m, order) {
  if (!m) return false
  if (order === 'newest-first') return Math.abs(m.top) <= 1 || (m.atEnd && m.top >= 0)
  return Math.abs(m.bottom) <= 1 || (m.atTop && m.bottom >= 0)
}

async function openTopic(p, order) {
  await p.evaluateOnNewDocument((extra, order) => {
    try {
      localStorage.setItem('spool.mock.session', JSON.stringify({ hum: 'HUM-1', email: 'owner@example.com', name: 'FirstName LastName', t: 't1', message_order: order }))
      localStorage.setItem('spool.mock.extra-messages', JSON.stringify(extra))
    } catch { /* private mode */ }
  }, EXTRA, order)
  await p.goto(`${srv.base}/channel/alerts?topic=${TASK}`, { waitUntil: 'networkidle2' })
  await p.waitForSelector('.spool-shell', { timeout: NAV_TIMEOUT })
  await p.waitForSelector(`.topic article.msg[data-msg-id="${rid(N)}"]`, { visible: true, timeout: 15000 })
  await sleep(600)
  /* the session's own order, as the feed reads it */
  return p.evaluate(() => document.querySelector('.topic .live-rows')?.getAttribute('data-order') || 'newest-first')
}

async function walk(p, order) {
  const page = await p.browser().newPage()
  await page.emulateMediaFeatures([{ name: 'prefers-reduced-motion', value: 'reduce' }])
  await page.setViewport({ width: 1280, height: 800, isMobile: false, hasTouch: false, deviceScaleFactor: 1 })
  const seen = await openTopic(page, order)
  ok(`${order}: the feed reads in that order`, seen === order, seen)
  const first = await page.evaluate((sel) => {
    const el = [...document.querySelectorAll(sel)][0]
    if (!el) return ''
    el.focus({ preventScroll: true })
    return el.getAttribute('data-msg-id')
  }, PANE_FEED)
  ok(`${order}: the feed's first card is selected`, Boolean(first), first)
  const m0 = await measure(page)
  ok(`${order}: the header is pinned at the pane's ${order === 'newest-first' ? 'top' : 'bottom'}`,
    m0 && (order === 'newest-first' ? m0.headAbove : m0.headBelow), m0)
  const steps = []
  for (const key of ['ArrowDown', 'ArrowDown', 'j', 'ArrowDown', 'ArrowDown', 'ArrowUp', 'k']) {
    await page.keyboard.press(key)
    await sleep(120)
    const m = await measure(page)
    steps.push({ key, ...m, edge: onEdge(m, order) })
  }
  const moved = new Set(steps.map((s) => s.id)).size >= 5
  ok(`${order}: Down / j moved the selection along the feed`, moved, steps.map((s) => s.id?.slice(-2)))
  ok(`${order}: after every key the selected reply sits on the pane's ${order === 'newest-first' ? 'top' : 'bottom'} edge`,
    moved && steps.every((s) => s.edge), steps.map(({ key, top, bottom, atTop, atEnd }) => ({ key, top, bottom, atTop, atEnd })))
  await page.close()
}

const srv = await startServer()
const browser = await launch()
try {
  const p = await browser.newPage()
  const errors = []
  p.on('pageerror', (e) => errors.push(String(e).slice(0, 200)))
  await walk(p, 'newest-first')
  await walk(p, 'newest-last')
  ok('no page errors', errors.length === 0, errors)
} finally {
  await browser.close()
  await srv.stop?.()
}

const failed = results.filter((r) => !r.ok)
console.log(`\n${results.length - failed.length}/${results.length} passed`)
process.exit(failed.length ? 1 : 0)
