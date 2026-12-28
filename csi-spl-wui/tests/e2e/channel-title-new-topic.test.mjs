// SPL-6883 (owner HUM-10, t1 0dc58c29, msgs 75b2dbf3 and 9365018d; spec 189
// section 9): the small plus beside the channel name opens the new-topic
// dialog, the second UI path to the composer's new topic. Against the lde
// mock (no hub), on the generated bundle.
//   D  1280x800 desktop:
//      - the plus is on the title row: its box overlaps the channel name's
//        line, it starts 12 px (+-3) right of the name's end, and it is above
//        the filter / sort / select row (row 2), not in it
//      - it is half the 2.5rem round + of the Calendar page (.cal-main__new;
//        the Issues + is 2rem since SPL-8729), +-1 px, round, and its fill is
//        >= 3:1 on the accent, the title bar it stands on (SPL-9801; before,
//        with no bar, a lighter accent)
//      - a click opens a dialog the multicast prompt's size (UiDialog md)
//      - Esc closes it and no topic was created; so does its close cross
//      - a send creates exactly one new topic in this channel whose first
//        message is the typed text (is_parent 1, no parent), and the dialog
//        closes
//   P  390x844 touch: the plus is on row 1 above row 2, half the round +
//      (1.25rem of 2.5rem at the phone's root size) with a 44 px tap box;
//      a tap opens the full-screen sheet; a send creates one topic
//
// Red control: on the base (no plus) every D and P check after the first
// fails: the plus is not found.
//
// Run:
//   BASE_URL=<generated bundle> node tests/e2e/channel-title-new-topic.test.mjs   # what CI does
//   node tests/e2e/channel-title-new-topic.test.mjs                                 # nuxi dev
import { createRequire } from 'node:module'
import { pathToFileURL } from 'node:url'
import { startServer } from './lib/server.mjs'
import { CHROME_LAUNCH_ARGS } from './lib/viewport.mjs'

const NAV_TIMEOUT = Number(process.env.NAV_TIMEOUT ?? 60000)
const CH_D = 'spl6883-new-topic-desk'
const CH_P = 'spl6883-new-topic-phone'
const PLUS = '[data-test=feed-header-new-topic]'
const DLG = '[data-test=new-topic-dialog]'
const CAL_NEW = '[data-test=calendar-new]'
const FIELD = '[data-test=new-topic-composer] textarea'
const SEND = '[data-test=new-topic-composer] [data-testid=send]'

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

const mounted = (p) => until(p, () => Boolean(document.querySelector('#__nuxt')?.__vue_app__?.config.globalProperties.$pinia?._s.get('channel')), null, NAV_TIMEOUT)
const signIn = (p) => p.evaluateOnNewDocument(() => {
  try { localStorage.setItem('spool.mock.session', JSON.stringify({ hum: 'HUM-1', email: 'owner@example.com', name: 'FirstName LastName', t: 't1' })) } catch { /* private mode */ }
})

/** A fresh channel with one seed topic, opened; the seed's msg_id. */
const seed = (p, ch) => p.evaluate(async (ch) => {
  const app = document.querySelector('#__nuxt').__vue_app__
  const store = app.config.globalProperties.$pinia._s.get('channel')
  await store.createChannel(ch).catch(() => {})
  await app.config.globalProperties.$router.push('/channel/' + ch)
  await new Promise((r) => setTimeout(r, 500))
  const row = await store.send('spl6883 seed topic', undefined, undefined, undefined, 1)
  return row.msg_id
}, ch)

/** This channel's topic openings (is_parent 1) in the store: { body, task_id, parent }. */
const openings = (p, ch) => p.evaluate((ch) => {
  const store = document.querySelector('#__nuxt').__vue_app__.config.globalProperties.$pinia._s.get('channel')
  return store.messages
    .filter((m) => (m.channel || ch) === ch && Number(m.is_parent) === 1)
    .map((m) => ({ body: String(m.body || ''), task_id: m.task_id, parent: m.parent_task_id || null }))
}, ch)

/** The visible element's box and computed facts. */
const facts = (p, sel) => p.evaluate((sel) => {
  const e = [...document.querySelectorAll(sel)].find((x) => x.getClientRects().length)
  if (!e) return null
  const r = e.getBoundingClientRect()
  const cs = getComputedStyle(e)
  const tap = getComputedStyle(e, '::before')
  return { x: r.left, y: r.top, w: r.width, h: r.height, r: r.right, b: r.bottom, radius: cs.borderRadius, bg: cs.backgroundColor, tapInset: tap.content !== 'none' ? tap.inset || tap.top : '' }
}, sel)

/** Relative luminance of an rgb()/rgba()/color(srgb ...) string, or -1. */
function lum(css) {
  const n = String(css || '').match(/[\d.]+/g)
  if (!n || n.length < 3) return -1
  let [r, g, b] = n.slice(0, 3).map(Number)
  if (/color\(srgb/.test(css)) { r *= 255; g *= 255; b *= 255 }
  const f = (c) => { c /= 255; return c <= 0.03928 ? c / 12.92 : ((c + 0.055) / 1.055) ** 2.4 }
  return 0.2126 * f(r) + 0.7152 * f(g) + 0.0722 * f(b)
}

/** WCAG contrast of two computed colours (R7 W1). */
const contrast = (a, b) => { const [x, y] = [lum(a), lum(b)].sort((m, n) => n - m); return (x + 0.05) / (y + 0.05) }
const THEMES = ['dark', 'light', 'light-violet', 'light-green', 'light-yellow', 'light-orange', 'light-red']

/** The plus's computed fill and glyph as rgb(): a 1x1 canvas resolves any
    CSS colour form (color-mix gives oklab() / color(srgb ...)). */
const colours = (p) => p.evaluate((s) => {
  const e = document.querySelector(s)
  if (!e) return null
  const cs = getComputedStyle(e)
  const ctx = document.createElement('canvas').getContext('2d')
  const rgb = (c) => { ctx.clearRect(0, 0, 1, 1); ctx.fillStyle = '#000'; ctx.fillStyle = c; ctx.fillRect(0, 0, 1, 1); const d = ctx.getImageData(0, 0, 1, 1).data; return `rgb(${d[0]}, ${d[1]}, ${d[2]})` }
  return { bg: rgb(cs.backgroundColor), fg: rgb(cs.color) }
}, PLUS)

/** SPL-6883 R7 W1: the glyph clears WCAG 1.4.11's 3:1 on the fill, at rest and on hover, in all 7 themes. */
async function glyphContrast(p) {
  const was = await p.evaluate(() => document.documentElement.getAttribute('data-theme'))
  for (const theme of THEMES) {
    await p.evaluate((t) => document.documentElement.setAttribute('data-theme', t), theme)
    await p.mouse.move(0, 0)
    await new Promise((r) => setTimeout(r, 250))
    const rest = await colours(p)
    await p.hover(PLUS)
    await new Promise((r) => setTimeout(r, 250))
    const hov = await colours(p)
    const cr = rest ? contrast(rest.bg, rest.fg) : 0
    const ch = hov ? contrast(hov.bg, hov.fg) : 0
    ok(`D ${theme}: the + glyph is >= 3:1 on its fill, at rest and on hover`, cr >= 3 && ch >= 3, { rest: cr.toFixed(2), hover: ch.toFixed(2), restC: rest, hovC: hov })
  }
  await p.evaluate((w) => { const r = document.documentElement; if (w === null) r.removeAttribute('data-theme'); else r.setAttribute('data-theme', w) }, was)
  await p.mouse.move(0, 0)
}

/** The channel name's text end (a Range over the h2's text: the h2 box may be wider). */
const titleEnd = (p) => p.evaluate(() => {
  const h = [...document.querySelectorAll('[data-test=feed-header] .feed-header__title')].find((x) => x.getClientRects().length)
  if (!h) return null
  const rg = document.createRange()
  rg.selectNodeContents(h)
  const rs = [...rg.getClientRects()]
  const last = rs[rs.length - 1]
  return last ? { r: last.right, t: last.top, b: last.bottom } : null
})

async function typeInDialog(p, text) {
  await p.waitForSelector(FIELD, { visible: true, timeout: 5000 })
  await p.focus(FIELD)
  await p.keyboard.type(text)
  await until(p, (a) => document.querySelector(a.f)?.value === a.t, { f: FIELD, t: text }, 3000)
}

async function placement(d) {
  const plus = await facts(d, PLUS)
  ok('D desktop: the small plus is on the channel page header', Boolean(plus), plus)
  const end = await titleEnd(d)
  const row2 = await facts(d, '[data-test=feed-header-row2]')
  const gap = plus && end ? Math.round(plus.x - end.r) : null
  ok('D desktop: it starts ~3 mm (12 +-3 px) right of the channel name\'s end', gap !== null && Math.abs(gap - 12) <= 3, { gap, plus, end })
  ok('D desktop: it is on the name\'s line (its box overlaps the name\'s line box)', Boolean(plus && end && plus.y < end.b && plus.b > end.t), { plus, end })
  ok('D desktop: it is above the filter / sort / select row, not in it', Boolean(plus && row2 && plus.b <= row2.y + 0.5), { plus, row2 })
  return plus
}

async function sizeAndColour(d, base, plus) {
  const resp = await d.goto(`${base}/calendar`, { waitUntil: 'networkidle2' })
  if (!resp?.ok()) throw new Error(`/calendar answered ${resp?.status()}`)
  await d.waitForSelector(CAL_NEW, { visible: true, timeout: 15000 })
  const fab = await facts(d, CAL_NEW)
  ok('D desktop: the Calendar page round + is there to compare with', Boolean(fab), fab)
  const half = Boolean(plus && fab && Math.abs(plus.w - fab.w / 2) <= 1 && Math.abs(plus.h - fab.h / 2) <= 1)
  ok('D desktop: the plus is half the Calendar + (w and h, +-1 px)', half, { plus: plus && [plus.w, plus.h], fab: fab && [fab.w, fab.h] })
  ok('D desktop: same round shape (border-radius 50%)', Boolean(plus && /50%|9999|px/.test(plus.radius) && plus.radius === fab?.radius), { plus: plus?.radius, fab: fab?.radius })
  ok('D desktop: its fill is >= 3:1 on the accent (the Calendar +, the bar it is on)', Boolean(plus && fab && contrast(plus.bg, fab.bg) >= 3), { plus: plus?.bg, fab: fab?.bg })
}

async function cancelPaths(d, before) {
  await d.click(PLUS)
  ok('D desktop: a click opens the new-topic dialog', await until(d, (s) => [...document.querySelectorAll(s)].some((e) => e.getClientRects().length), DLG, 4000))
  const panel = await d.evaluate((s) => {
    const p = document.querySelector(s)?.closest('.ui-dialog')
    return p ? { md: p.classList.contains('md'), w: Math.round(p.getBoundingClientRect().width), max: getComputedStyle(p).maxWidth } : null
  }, DLG)
  ok('D desktop: it is the multicast prompt\'s size (UiDialog md, 560 px wide at 1280)', Boolean(panel && panel.md && panel.w === 560), panel)
  ok('D desktop: the caret can go into its own composer', Boolean(await d.$(FIELD)))
  await typeInDialog(d, 'spl6883 cancelled line')
  await d.keyboard.press('Escape')
  ok('D desktop: Esc closes it', await until(d, (s) => ![...document.querySelectorAll(s)].some((e) => e.getClientRects().length), DLG, 3000))
  await sleep(500)
  ok('D desktop: ... and no topic was created', (await openings(d, CH_D)).length === before, await openings(d, CH_D))
  await d.click(PLUS)
  await d.waitForSelector(DLG, { visible: true, timeout: 4000 }).catch(() => {})
  await d.click('.ui-dialog [data-testid=ui-dialog-close]').catch(() => {})
  ok('D desktop: the close cross closes it too, nothing created', await until(d, (s) => ![...document.querySelectorAll(s)].some((e) => e.getClientRects().length), DLG, 3000) && (await openings(d, CH_D)).length === before)
}

async function sendPath(p, ch, tag) {
  const before = await openings(p, ch)
  const text = `spl6883 ${tag} first message`
  await typeInDialog(p, text)
  await until(p, (s) => document.querySelector(s)?.getAttribute('aria-disabled') === 'false', SEND, 3000)
  await p.click(SEND)
  ok(`${tag}: a send closes the dialog`, await until(p, (s) => ![...document.querySelectorAll(s)].some((e) => e.getClientRects().length), DLG, 6000))
  await until(p, (a) => document.querySelector('#__nuxt').__vue_app__.config.globalProperties.$pinia._s.get('channel').messages.some((m) => m.body === a), text, 6000)
  const after = await openings(p, ch)
  const fresh = after.filter((a) => !before.some((b) => b.task_id === a.task_id))
  ok(`${tag}: exactly one new topic, its first message the typed text, no parent`, fresh.length === 1 && fresh[0].body === text && !fresh[0].parent, { fresh })
}

async function desktop(browser, base) {
  const d = await browser.newPage()
  const errors = []
  d.on('pageerror', (e) => errors.push(String(e).slice(0, 200)))
  d.setDefaultNavigationTimeout(NAV_TIMEOUT)
  await signIn(d)
  await d.setViewport({ width: 1280, height: 800 })
  await d.goto(`${base}/channel/alerts`, { waitUntil: 'networkidle2' })
  await d.waitForSelector('.spool-shell', { timeout: NAV_TIMEOUT })
  await mounted(d)
  await seed(d, CH_D)
  await d.waitForSelector(PLUS, { visible: true, timeout: 8000 }).catch(() => {})
  const plus = await placement(d)
  await glyphContrast(d)
  const before = (await openings(d, CH_D)).length
  await cancelPaths(d, before)
  await d.click(PLUS)
  await d.waitForSelector(DLG, { visible: true, timeout: 4000 }).catch(() => {})
  await sendPath(d, CH_D, 'D desktop')
  await sizeAndColour(d, base, plus)
  ok('D desktop: no page errors', errors.length === 0, errors)
  await d.close()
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
  await seed(p, CH_P)
  await p.waitForSelector(PLUS, { visible: true, timeout: 8000 }).catch(() => {})
  const plus = await facts(p, PLUS)
  const row2 = await facts(p, '[data-test=feed-header-row2]')
  const end = await titleEnd(p)
  ok('P 390: the plus is on the name\'s line, above row 2', Boolean(plus && end && row2 && plus.y < end.b && plus.b > end.t && plus.b <= row2.y + 0.5), { plus, end, row2 })
  const rem = await p.evaluate(() => parseFloat(getComputedStyle(document.documentElement).fontSize))
  const tapBox = plus ? plus.w - 2 * parseFloat(plus.tapInset || '0') : 0
  ok('P 390: it is half the round + here too (1.25rem of 2.5rem, +-1 px)', Boolean(plus && Math.abs(plus.w - 1.25 * rem) <= 1), { w: plus?.w, rem })
  ok('P 390: its tap box is >= 44 px', tapBox >= 43.5, { tapBox, plus })
  ok('P 390: it fits the screen', Boolean(plus && plus.r <= 390), plus)
  if (plus) await p.touchscreen.tap(Math.round(plus.x + plus.w / 2), Math.round(plus.y + plus.h / 2))
  ok('P 390: a tap opens the dialog', await until(p, (s) => [...document.querySelectorAll(s)].some((e) => e.getClientRects().length), DLG, 4000))
  const sheet = await p.evaluate((s) => { const e = document.querySelector(s)?.closest('.ui-dialog'); return e ? Math.round(e.getBoundingClientRect().width) : 0 }, DLG)
  ok('P 390: ... as the full-screen sheet', sheet >= 388, { sheet })
  await sendPath(p, CH_P, 'P 390')
  ok('P 390: no page errors', errors.length === 0, errors)
  await p.close()
}

const srv = await startServer()
const browser = await launch()
try {
  await desktop(browser, srv.base)
  await phone(browser, srv.base)
} finally {
  await browser.close()
  await srv.stop()
}

const failed = results.filter((r) => !r.ok)
console.log(`\nchannel-title-new-topic: ${results.length - failed.length}/${results.length} passed`)
process.exit(failed.length ? 1 : 0)
