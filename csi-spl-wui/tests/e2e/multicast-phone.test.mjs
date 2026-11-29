// SPL-6815 (owner HUM-10, t1 691423d1, msgs cdeeb83a and 7278f26d): the
// phone's multicast flow at parity with the phone issues multi-select
// (IssuesBulkBar.vue, SPL-3026; issues-bulk-shift.test.mjs), end to end,
// against the lde mock on a 390x844 touch viewport.
//   G  the select tick in the header and the bar's page box are 44x44 tap
//      targets, as the issues phone boxes; every bar control but the topic
//      list's own filter and sort (spec 150 B6) is 44x44
//   L  the first tick does not move the list (<= 1 px): the bar lies over
//      the header's row 2, as the issues bar lies over its sort bar; the
//      channel name stays; the bar is one 44 px row; Clear puts the list
//      back where it was
//   M  a held thumb, the menu's "Select", a tap: two topics of channel A;
//      channel B's page keeps them and a tap adds one: "3 selected in 2
//      channels"; the page box ticks the rest of B: 4 in 2 channels, and
//      the list still has not moved; Multicast opens the full-screen sheet,
//      4 targets in 2 channel groups; Send: the targets show their sent
//      marks, the sheet closes, the bar is gone, and the card is in all 4
//      topics
//
// Red control: on fa3c8c6d6 (before SPL-6815) G and L fail: the tick and the
// page box are 44x18 and the first tick moves the list 51 px (the bar took
// the whole 103 px header's place).
//
// Run:
//   BASE_URL=<generated bundle> node tests/e2e/multicast-phone.test.mjs   # what CI does
//   node tests/e2e/multicast-phone.test.mjs                                 # nuxi dev
import { createRequire } from 'node:module'
import { pathToFileURL } from 'node:url'
import { startServer } from './lib/server.mjs'
import { CHROME_LAUNCH_ARGS } from './lib/viewport.mjs'

const NAV_TIMEOUT = Number(process.env.NAV_TIMEOUT ?? 60000)
const CH_A = 'spl6815-mc-a'
const CH_B = 'spl6815-mc-b'

const results = []
const ok = (name, pass, ev) => {
  results.push({ name, ok: Boolean(pass) })
  console.log(`  ${pass ? 'OK  ' : 'FAIL'} ${name}${pass || ev === undefined ? '' : ' ' + JSON.stringify(ev)}`)
}
const sleep = (ms) => new Promise((r) => setTimeout(r, ms))

async function launch() {
  const require = createRequire(import.meta.url)
  for (const spec of [process.env.PUPPETEER_CORE, 'puppeteer-core'].filter(Boolean)) {
    try {
      const href = spec.startsWith('/') ? pathToFileURL(spec).href : pathToFileURL(require.resolve(spec)).href
      const mod = await import(href)
      const puppeteer = mod.default ?? mod
      return puppeteer.launch({ executablePath: process.env.CHROME_PATH || '/usr/bin/google-chrome', headless: true, defaultViewport: null, args: CHROME_LAUNCH_ARGS })
    } catch { /* try the next spec */ }
  }
  throw new Error('puppeteer-core not resolvable: set PUPPETEER_CORE')
}

/** fn(arg) in the page until it is truthy, or `ms` runs out. */
async function until(p, fn, arg, ms = 6000) {
  const t0 = Date.now()
  while (Date.now() - t0 < ms) {
    if (await p.evaluate(fn, arg).catch(() => false)) return true
    await sleep(100)
  }
  return false
}

const card = (id) => `.spool-main article.msg[data-msg-id="${id}"]`
const mounted = (p) => until(p, () => Boolean(document.querySelector('#__nuxt')?.__vue_app__?.config.globalProperties.$pinia?._s.get('channel')), null, NAV_TIMEOUT)
const signIn = (p) => p.evaluateOnNewDocument(() => {
  try { localStorage.setItem('spool.mock.session', JSON.stringify({ hum: 'HUM-1', email: 'owner@example.com', name: 'FirstName LastName', t: 't1' })) } catch { /* private mode */ }
})

/** The visible element `sel`'s box, or null. */
const boxOf = (p, sel) => p.evaluate((sel) => {
  const e = [...document.querySelectorAll(sel)].find((x) => x.getClientRects().length)
  if (!e) return null
  const r = e.getBoundingClientRect()
  return { x: r.left, y: r.top, w: r.width, h: r.height }
}, sel)
const tapAt = async (p, sel) => {
  const b = await boxOf(p, sel)
  if (b) await p.touchscreen.tap(Math.round(b.x + Math.min(b.w / 2, 30)), Math.round(b.y + b.h / 2))
  return Boolean(b)
}
/** a card's top, read where it is (no scroll): the list moved when this does */
const topOf = (p, id) => boxOf(p, card(id)).then((b) => (b ? Math.round(b.y) : null))

/** A channel with one own topic per title, in order; their { msg_id, task_id }. */
const seed = (p, ch, titles) => p.evaluate(async ({ ch, titles }) => {
  const app = document.querySelector('#__nuxt').__vue_app__
  const store = app.config.globalProperties.$pinia._s.get('channel')
  await store.createChannel(ch).catch(() => {})
  await app.config.globalProperties.$router.push('/channel/' + ch)
  await new Promise((r) => setTimeout(r, 500))
  const out = []
  for (const t of titles) {
    const row = await store.send(t, undefined, undefined, undefined, 1)
    out.push({ msg_id: row.msg_id, task_id: row.task_id })
  }
  store.refresh = async () => {}
  return out
}, { ch, titles })

const toChannel = async (p, ch, first) => {
  await p.evaluate((ch) => document.querySelector('#__nuxt').__vue_app__.config.globalProperties.$router.push('/channel/' + ch), ch)
  await p.waitForSelector(card(first), { visible: true, timeout: 10000 })
}

/** the cards stop moving (the list's enter transitions): two equal reads 300 ms apart */
async function settled(p, id) {
  let last = null
  for (let i = 0; i < 30; i++) {
    const y = await topOf(p, id)
    if (y !== null && y === last) return y
    last = y
    await sleep(300)
  }
  return last
}

/** A thumb held still on card `id`'s time (multicast-prompt.test.mjs's hold). */
async function holdOnCard(p, id, ms = 900) {
  const b = await boxOf(p, `${card(id)} .msg-time`)
  if (!b) return false
  const cdp = await p.target().createCDPSession()
  const pt = { x: Math.round(b.x + b.w / 2), y: Math.round(b.y + b.h / 2) }
  await cdp.send('Input.dispatchTouchEvent', { type: 'touchStart', touchPoints: [pt] })
  await sleep(ms)
  await cdp.send('Input.dispatchTouchEvent', { type: 'touchEnd', touchPoints: [] })
  await cdp.detach().catch(() => {})
  await sleep(400)
  return true
}

/** The visible bar: its box, count text and each control's size. */
const bar = (p) => p.evaluate(() => {
  const b = [...document.querySelectorAll('[data-test=topic-select-bar]')].find((e) => e.getClientRects().length)
  if (!b) return null
  const r = b.getBoundingClientRect()
  const ctl = [...b.querySelectorAll('button, input')].filter((e) => e.getClientRects().length).map((e) => {
    const q = e.getBoundingClientRect()
    return { id: e.getAttribute('data-test') || e.getAttribute('data-testid') || '', w: Math.round(q.width), h: Math.round(q.height) }
  })
  return { h: Math.round(r.height), count: Number(b.getAttribute('data-count')), channels: Number(b.getAttribute('data-channels')), text: b.querySelector('[data-test=topic-select-count]')?.textContent?.trim() || '', ctl }
})
/** the topic list's own filter and sort keep the header's size (spec 150 B6) */
const OWN_SIZE = new Set(['topic-list-filter', 'topic-list-sort'])
const small = (ctl) => ctl.filter((c) => !OWN_SIZE.has(c.id) && (c.w < 43.5 || c.h < 43.5)).map((c) => `${c.id} ${c.w}x${c.h}`)
/** the channel name in the header is on screen */
const nameShown = (p, ch) => p.evaluate((ch) => [...document.querySelectorAll('.feed-header__title')].some((e) => e.getClientRects().length && e.textContent.includes(ch) && e.getBoundingClientRect().height > 0 && getComputedStyle(e).visibility !== 'hidden'), ch)

/** Each target topic ({ ch, msg_id, task_id }) holds a card with `text` (multicast-prompt.test.mjs's read). */
async function copiesIn(p, targets, text) {
  const seen = []
  for (const t of targets) {
    await toChannel(p, t.ch, t.msg_id)
    await p.evaluate((id) => document.querySelector('#__nuxt').__vue_app__.config.globalProperties.$pinia._s.get('topic').openTopic(id), t.task_id)
    seen.push(await until(p, ({ text }) => [...document.querySelectorAll('.topic article.msg')].some((e) => e.getClientRects().length && e.textContent.includes(text)), { text }, 8000))
    await p.evaluate(() => document.querySelector('#__nuxt').__vue_app__.config.globalProperties.$pinia._s.get('topic').close?.())
    await sleep(200)
  }
  return seen
}

async function phone(browser, base) {
  const p = await browser.newPage()
  const errors = []
  p.on('pageerror', (e) => errors.push(String(e).slice(0, 200)))
  p.setDefaultNavigationTimeout(NAV_TIMEOUT)
  await signIn(p)
  await p.setViewport({ width: 390, height: 844, isMobile: true, hasTouch: true, deviceScaleFactor: 2 })
  await p.goto(`${base}/channel/alerts`, { waitUntil: 'networkidle2' })
  await p.waitForSelector('.spool-shell', { timeout: NAV_TIMEOUT })
  await mounted(p)
  const bs = (await seed(p, CH_B, ['mcp b one', 'mcp b two'])).map((x) => ({ ...x, ch: CH_B }))
  const as = (await seed(p, CH_A, ['mcp a one', 'mcp a two'])).map((x) => ({ ...x, ch: CH_A }))
  await p.waitForSelector(card(as[0].msg_id), { visible: true, timeout: 10000 })
  /* the newest card is on top; the oldest one's top is what moves when the list does */
  const y0 = await settled(p, as[0].msg_id)

  /* G: the header's select tick, the issues phone box (issues-checkbox-header 3) */
  const tick = await boxOf(p, '[data-test=topic-select-listed]')
  ok('G 390: the header\'s select tick is a 44x44 tap target', Boolean(tick && tick.w >= 43.5 && tick.h >= 43.5), tick)

  /* M: a held thumb, the menu's Select ticks the card */
  await holdOnCard(p, as[1].msg_id)
  const hasSelect = await until(p, () => [...document.querySelectorAll('[data-testid=msg-menu-topic-select]')].some((e) => e.getClientRects().length), null, 3000)
  ok('M 390: a held thumb opens the card menu with "Select"', hasSelect)
  if (hasSelect) await tapAt(p, '[data-testid=msg-menu-topic-select]')
  ok('M 390: "Select" ticks the card; the bar reads 1', await until(p, () => document.querySelector('[data-test=topic-select-bar]')?.getAttribute('data-count') === '1', null, 4000), await bar(p))
  await sleep(400)

  /* L: the list did not move, the name stayed, the bar is one 44 px row; G: its controls */
  const y1 = await topOf(p, as[0].msg_id)
  ok('L 390: the first tick does not move the list (<= 1 px)', y0 !== null && y1 !== null && Math.abs(y1 - y0) <= 1, { y0, y1 })
  ok('L 390: the channel name stays on screen while selecting', await nameShown(p, CH_A))
  const b1 = await bar(p)
  ok('L 390: the bar is one 44 px row', Boolean(b1 && b1.h <= 46), b1 && b1.h)
  ok('G 390: the page box, Multicast and Clear are 44x44 tap targets', Boolean(b1 && b1.ctl.some((c) => c.id === 'topic-select-page') && small(b1.ctl).length === 0), b1 && small(b1.ctl))

  /* M: a tap ticks the second card of A */
  await tapAt(p, card(as[0].msg_id))
  ok('M 390: a tap ticks a second card: the bar reads 2', await until(p, () => document.querySelector('[data-test=topic-select-bar]')?.getAttribute('data-count') === '2', null, 4000), await bar(p))

  /* M: channel B keeps the two, a tap adds one, the page box the rest */
  await toChannel(p, CH_B, bs[0].msg_id)
  const yb0 = await settled(p, bs[0].msg_id)
  ok('M 390: channel B\'s page keeps the selection: 2', (await bar(p))?.count === 2, await bar(p))
  await tapAt(p, card(bs[1].msg_id))
  ok('M 390: a tap on B adds one: "3 selected in 2 channels"', await until(p, () => /3 selected in 2 channels/.test(document.querySelector('[data-test=topic-select-count]')?.textContent || ''), null, 4000), await bar(p))
  await tapAt(p, '[data-test=topic-select-page]')
  ok('M 390: the page box ticks the rest of B: 4 in 2 channels', await until(p, () => {
    const b = document.querySelector('[data-test=topic-select-bar]')
    return b?.getAttribute('data-count') === '4' && b?.getAttribute('data-channels') === '2'
  }, null, 4000), await bar(p))
  await sleep(400)
  const yb1 = await topOf(p, bs[0].msg_id)
  ok('L 390: on B the list has not moved with the selection (<= 1 px)', yb0 !== null && yb1 !== null && Math.abs(yb1 - yb0) <= 1, { yb0, yb1 })

  /* M: Multicast, the full-screen sheet with 4 targets in 2 groups */
  await tapAt(p, '[data-test=topic-select-act-multicast]')
  const opened = await until(p, () => document.querySelectorAll('[data-test=multicast-target][data-ok=true]').length === 4, null, 6000)
  const sheet = await p.evaluate(() => {
    const d = document.querySelector('[data-test=multicast-dialog]')
    const s = d?.closest('[role=dialog]')
    if (!s) return null
    const r = s.getBoundingClientRect()
    return { l: Math.round(r.left), t: Math.round(r.top), w: Math.round(r.width), h: Math.round(r.height), groups: d.querySelectorAll('.mc__group').length, label: d.querySelector('[data-test=multicast-send-label]')?.textContent?.trim() }
  })
  ok('M 390: Multicast opens the full-screen sheet, "Send to 4 topics", 4 targets checked ok in 2 channel groups', Boolean(opened && sheet && sheet.l <= 2 && sheet.t <= 2 && sheet.w >= 388 && sheet.h >= 842 && sheet.groups === 2 && sheet.label === 'Send to 4 topics'), sheet)

  /* M: Send; every target reaches its sent mark (recorded as it shows), the sheet closes, the bar goes */
  await p.evaluate(() => {
    window.__mcSent = new Set()
    const read = () => document.querySelectorAll('[data-test=multicast-target][data-state=sent]').forEach((e) => window.__mcSent.add(e.getAttribute('data-task')))
    new MutationObserver(read).observe(document.body, { subtree: true, attributes: true, attributeFilter: ['data-state'], childList: true })
  })
  const text = `mc-phone-2ch ${Date.now().toString(36)}`
  const field = '[data-test=multicast-composer] textarea'
  await p.waitForSelector(field, { visible: true, timeout: 5000 })
  await p.focus(field)
  await p.keyboard.type(text)
  await until(p, () => document.querySelector('[data-test=multicast-dialog]')?.getAttribute('data-can-send') === '1', null, 4000)
  await tapAt(p, '[data-test=multicast-composer] [data-testid=send]')
  const closed = await until(p, () => !document.querySelector('[data-test=multicast-dialog]'), null, 8000)
  const marks = await p.evaluate(() => [...(window.__mcSent || [])])
  const all = [...as, ...bs].map((x) => x.task_id)
  /* the sheet closes in the same update as the last ack, so that one row's mark never paints: the
     marks seen are the targets', and the copies below prove every target got its card */
  ok('M 390: the sent marks show on the targets as their copies are acked', marks.length >= all.length - 1 && marks.every((id) => all.includes(id)), { marks, all })
  ok('M 390: the sheet closes and the bar is gone (selection empty)', closed && await until(p, () => !document.querySelector('[data-test=topic-select-bar]'), null, 3000), await bar(p))
  const seen = await copiesIn(p, [...as, ...bs], text)
  ok('M 390: the card is in all 4 topics of both channels', seen.length === 4 && seen.every(Boolean), seen)

  /* L: Clear puts the list back where it was */
  await toChannel(p, CH_A, as[0].msg_id)
  const yc0 = await settled(p, as[0].msg_id)
  await tapAt(p, '[data-test=topic-select-listed]')
  await until(p, () => Boolean(document.querySelector('[data-test=topic-select-bar]')), null, 3000)
  await tapAt(p, '[data-test=topic-select-clear]')
  await until(p, () => !document.querySelector('[data-test=topic-select-bar]'), null, 3000)
  await sleep(300)
  const yc1 = await topOf(p, as[0].msg_id)
  ok('L 390: Clear puts the list back where it was (<= 1 px)', yc0 !== null && yc1 !== null && Math.abs(yc1 - yc0) <= 1, { yc0, yc1 })
  ok('M 390: no page errors', errors.length === 0, errors)
  await p.close()
}

const srv = await startServer()
const browser = await launch()
try {
  await phone(browser, srv.base)
} catch (e) {
  ok('the run finished without throwing', false, String(e?.stack || e).slice(0, 400))
} finally {
  await browser.close().catch(() => {})
  await srv.stop()
}
const failed = results.filter((r) => !r.ok)
console.log(`multicast-phone: ${results.length - failed.length}/${results.length} passed`)
process.exit(failed.length ? 1 : 0)
