// SPL-7335 (HUM-10, t1 3944bfc5, msgs 4d393c33, 235e2b33, bd503755,
// ffc5d95d): Up / Down (and j / k) in the topic pane (the 3rd panel) scroll
// the newly selected reply to the pane's edge: its TOP edge when the reader
// reads newest first, its BOTTOM edge when newest last. The topic's own
// header (its text) stays pinned at the pane's top (newest first) or bottom
// (newest last) while the replies scroll under it.
//
// Against the lde mock (no hub), a 1280x800 desktop, no touch, once per
// order (newest-first, newest-last) and per motion (reduced: the scroll is
// instant; smooth: the default, R7 N1), each walk on its own page:
//   - a channel topic with 14 tall replies opens in the topic pane
//   - the first card of the feed is selected (newest last: the oldest, far
//     above the pane, which opens at its newest end), Down is pressed 5
//     times; after each press, once the step's watch has ended (the
//     scroller's data-edge-settling is gone) and the pane stood still for 5
//     frames, the selected reply's top (newest first) or bottom (newest last)
//     sits on the scroller's edge (1 px), unless the scroller is at its end
//   - Up then walks back; the same edge holds
//   - the topic header is above the replies' scroller (newest first) or below
//     it (newest last)
//   - R7 W1: newest last, with the collapse triangle at either corner
//     (close_buttons mac = start, windows = end; the walk checks the side): no control of the header is
//     covered by the triangle (elementFromPoint at each control's ends)
//   - no page error on any walk's page (R7 W2)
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

/** The selected (focused) reply's box against its scroller's visible box, and the header's place.
 * The visible box is the one pane-edge.mjs aligns to: inside the scroller's
 * border (clientTop + clientHeight). The topic scroller has a 1 px bottom
 * border, so its border box read a reply on the edge as 1..2 px off
 * (SPL-7534: 735.06 - 733.53 = 1.53 -> 2). */
const measure = (p) => p.evaluate(() => {
  const el = document.activeElement?.closest?.('article.msg')
  const sc = el?.closest('.feed-body')
  if (!el || !sc) return null
  const r = el.getBoundingClientRect()
  const s = sc.getBoundingClientRect()
  const head = document.querySelector('aside.topic > header')?.getBoundingClientRect()
  return {
    id: el.getAttribute('data-msg-id'),
    top: Math.round(r.top - (s.top + sc.clientTop)),
    bottom: Math.round(s.top + sc.clientTop + sc.clientHeight - r.bottom),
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

/** Resolves when the pane stood still for 5 frames (scroll, content height,
 * the selected reply's box) and no step watch runs; false at the cap. */
const settled = (p) => p.evaluate(() => new Promise((res) => {
  let last = ''
  let same = 0
  let n = 0
  const f = () => {
    const sc = document.querySelector('aside.topic .feed-body')
    const el = document.activeElement?.closest?.('article.msg')
    const key = [sc?.scrollTop, sc?.scrollHeight, el?.getBoundingClientRect().top, el?.getAttribute('data-msg-id')].join()
    same = key === last && sc && !sc.hasAttribute('data-edge-settling') ? same + 1 : 0
    last = key
    if (same >= 5) res(true)
    else if (++n > 900) res(false)
    else requestAnimationFrame(f)
  }
  requestAnimationFrame(f)
}))

/** Starts recording the pane scroller's scrollTop on each scroll event (R7 W1
 * on 8d812545f: a smooth step must animate, not jump in one frame). */
const recordScroll = (p) => p.evaluate(() => {
  const sc = document.querySelector('aside.topic .feed-body')
  window.__stepScroll = sc ? [sc.scrollTop] : []
  if (sc && !sc.__recording) {
    sc.__recording = true
    sc.addEventListener('scroll', () => window.__stepScroll?.push(sc.scrollTop), { passive: true })
  }
})

/** The recorded step: its start, end, and whether it passed a value at least
 * 2 px strictly between them. */
const stepPath = (p) => p.evaluate(() => {
  const v = window.__stepScroll || []
  const from = v[0] ?? 0
  const to = v[v.length - 1] ?? 0
  const lo = Math.min(from, to) + 2
  const hi = Math.max(from, to) - 2
  return { from: Math.round(from), to: Math.round(to), n: v.length, between: v.some((x) => x > lo && x < hi) }
})

async function openTopic(p, order, closeButtons) {
  await p.evaluateOnNewDocument((extra, order, closeButtons) => {
    try {
      localStorage.setItem('spool.mock.session', JSON.stringify({ hum: 'HUM-1', email: 'owner@example.com', name: 'FirstName LastName', t: 't1', message_order: order, close_buttons: closeButtons }))
      localStorage.setItem('spool.mock.extra-messages', JSON.stringify(extra))
    } catch { /* private mode */ }
  }, EXTRA, order, closeButtons)
  await p.goto(`${srv.base}/channel/alerts?topic=${TASK}`, { waitUntil: 'networkidle2' })
  await p.waitForSelector('.spool-shell', { timeout: NAV_TIMEOUT })
  await p.waitForSelector(`.topic article.msg[data-msg-id="${rid(N)}"]`, { visible: true, timeout: 15000 })
  await settled(p)
  /* the session's own order, as the feed reads it */
  return p.evaluate(() => document.querySelector('.topic .live-rows')?.getAttribute('data-order') || 'newest-first')
}

/** The header's controls the collapse triangle covers: at each control's two
 * ends (3 px in, mid height) elementFromPoint is the triangle, not the control. */
const coveredControls = (p) => p.evaluate(() => {
  const tri = document.querySelector('aside.topic > .pane-collapse')
  const hits = []
  for (const c of document.querySelectorAll('aside.topic > header :is(button, a, input, [role="button"])')) {
    const r = c.getBoundingClientRect()
    if (!r.width || !r.height) continue
    for (const x of [r.left + 3, r.right - 3]) {
      const at = document.elementFromPoint(x, r.top + r.height / 2)
      if (tri && at && tri.contains(at)) hits.push(`${c.className || c.tagName} @${Math.round(x)}`)
    }
  }
  return { tri: Boolean(tri), side: tri?.getAttribute('data-collapse-side') || '', hits }
})

async function walk(order, motion, closeButtons = 'mac') {
  const label = `${order}, ${motion}, ${closeButtons}`
  const page = await browser.newPage()
  const errors = []
  page.on('pageerror', (e) => errors.push(String(e).slice(0, 200)))
  await page.emulateMediaFeatures([{ name: 'prefers-reduced-motion', value: motion === 'smooth' ? 'no-preference' : 'reduce' }])
  await page.setViewport({ width: 1280, height: 800, isMobile: false, hasTouch: false, deviceScaleFactor: 1 })
  const seen = await openTopic(page, order, closeButtons)
  ok(`${label}: the feed reads in that order`, seen === order, seen)
  const first = await page.evaluate((sel) => {
    const el = [...document.querySelectorAll(sel)][0]
    if (!el) return ''
    el.focus({ preventScroll: true })
    return el.getAttribute('data-msg-id')
  }, PANE_FEED)
  ok(`${label}: the feed's first card is selected`, Boolean(first), first)
  const m0 = await measure(page)
  ok(`${label}: the header is pinned at the pane's ${order === 'newest-first' ? 'top' : 'bottom'}`,
    m0 && (order === 'newest-first' ? m0.headAbove : m0.headBelow), m0)
  if (order === 'newest-last') {
    const cov = await coveredControls(page)
    const side = closeButtons === 'windows' ? 'end' : 'start'
    ok(`${label}: no header control under the collapse triangle at its ${side} corner (R7 W1)`, cov.tri && cov.side === side && cov.hits.length === 0, cov)
  }
  const steps = []
  let prev = first
  for (const key of ['ArrowDown', 'ArrowDown', 'j', 'ArrowDown', 'ArrowDown', 'ArrowUp', 'k']) {
    await recordScroll(page)
    await page.keyboard.press(key)
    await page.waitForFunction((was) => (document.activeElement?.closest?.('article.msg')?.getAttribute('data-msg-id') || was) !== was, { timeout: 5000 }, prev).catch(() => {})
    const calm = await settled(page)
    const m = await measure(page)
    prev = m?.id || prev
    const path = await stepPath(page)
    steps.push({ key, calm, ...m, edge: calm && onEdge(m, order), path })
  }
  const moved = new Set(steps.map((s) => s.id)).size >= 5
  ok(`${label}: Down / j moved the selection along the feed`, moved, steps.map((s) => s.id?.slice(-2)))
  ok(`${label}: after every key the selected reply sits on the pane's ${order === 'newest-first' ? 'top' : 'bottom'} edge`,
    moved && steps.every((s) => s.edge), steps.map(({ key, calm, top, bottom, atTop, atEnd }) => ({ key, calm, top, bottom, atTop, atEnd })))
  if (motion === 'smooth') {
    const long = steps.filter((s) => Math.abs(s.path.to - s.path.from) > 40)
    ok(`${label}: each step that scrolls more than 40 px animates through the values between (R7 W1 on 8d812545f)`,
      long.length > 0 && long.every((s) => s.path.between), steps.map(({ key, path }) => ({ key, ...path })))
  }
  ok(`${label}: no page errors (R7 W2)`, errors.length === 0, errors)
  await page.close()
}

const srv = await startServer()
const browser = await launch()
try {
  for (const motion of ['reduced', 'smooth']) {
    await walk('newest-first', motion)
    await walk('newest-last', motion)
  }
  await walk('newest-last', 'reduced', 'windows')
} finally {
  await browser.close()
  await srv.stop?.()
}

const failed = results.filter((r) => !r.ok)
console.log(`\n${results.length - failed.length}/${results.length} passed`)
process.exit(failed.length ? 1 : 0)
