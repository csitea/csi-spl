// SPL-9805, spec 078 section 3.7 (owner HUM-10, t1 88cf7e74, msg 9f792a89:
// the line between the topic list and the open discussion is a thin dark
// line "to make the border ... more clear and some kind of 3d shadow arround
// it , but subtle").
//
//   mock tenant, signed in as HUM-1, 1440x900, a topic open in #feedback.
//     W1 the line is one device pixel at ratio 1, 1.5 and 2
//     L1 every theme: the line is >= 3:1 against the list's and the
//        discussion's background (red on master)
//     L2 light and dark: the painted pixels beside the line differ from the
//        list's background and fade away from the line (red on master)
//     G1 the divider is 6 px, between the panes, transparent at rest, and
//        takes the accent while dragged
//     R1 right to left: the line is on the discussion's right, the shadow
//        falls to the right
//     C1 the discussion collapsed to its strip: no shadow
//     S1 stacked, list on top and topic on top: the accent line stays, its
//        shadow falls onto the list, pane 3 has none of its own
//     F1 forced colours: a line, no shadow; print: no shadow
//     O1 1000 px, the discussion lies over the list: its one old shadow, the
//        line on its left in both directions
//     P1 390 px: no line, no shadow
//
// Run:
//   BASE_URL=<generated bundle> pnpm run test:e2e topic-pane-line
//   OUT=<dir> adds the screenshots line-<theme>.png and line-stacked.png
import { createRequire } from 'node:module'
import { pathToFileURL } from 'node:url'
import { mkdirSync } from 'node:fs'
import { startServer } from './lib/server.mjs'
import { CHROME_LAUNCH_ARGS } from './lib/viewport.mjs'

const NAV_TIMEOUT = Number(process.env.NAV_TIMEOUT ?? 60000)
const OUT = process.env.OUT || ''
const TASK = 'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb'
const THEMES = ['light', 'dark', 'light-violet', 'light-green', 'light-yellow', 'light-orange', 'light-red']
const OVERLAY_SHADOW = /^rgba\(0, 0, 0, 0\.35\) -8px 0px 24px 0px$/
if (OUT) mkdirSync(OUT, { recursive: true })

const results = []
const ok = (name, pass, ev) => {
  results.push({ name, ok: Boolean(pass) })
  console.log(`  ${pass ? 'OK  ' : 'FAIL'} ${name}${ev === undefined ? '' : ' ' + JSON.stringify(ev)}`)
}
/* a step the later cases stand on: stop, they would measure the wrong page */
const must = (name, pass, ev) => {
  ok(name, pass, ev)
  if (!pass) throw new Error(`stopped at: ${name}`)
}

/* the ratio is a launch flag: the emulated one leaves Chrome rounding borders
   to whole CSS px (measured: 0.5px read back as 1px at an emulated 2) */
async function launch(ratio = 1) {
  const require = createRequire(import.meta.url)
  const spec = process.env.PUPPETEER_CORE || 'puppeteer-core'
  const mod = await import(pathToFileURL(spec.startsWith('/') ? spec : require.resolve(spec)).href)
  return (mod.default ?? mod).launch({ executablePath: process.env.CHROME_PATH || '/usr/bin/google-chrome', headless: true, defaultViewport: null, args: [...CHROME_LAUNCH_ARGS.filter((a) => !a.startsWith('--force-device-scale-factor')), `--force-device-scale-factor=${ratio}`] })
}

async function until(p, fn, arg, ms = 8000) {
  try {
    await p.waitForFunction(fn, { timeout: ms, polling: 100 }, arg)
    return true
  } catch (e) {
    if (e && e.name === 'TimeoutError') return false
    throw e
  }
}

/* load #feedback with the arrangement and open the topic */
async function open(p, base, stacked, claims = {}) {
  await p.evaluate((st, c) => {
    localStorage.setItem('spool.pane-arrange', JSON.stringify({ views: { channel: st ? 'stacked' : 'side' }, h: {} }))
    localStorage.setItem('spool.mock.session', JSON.stringify({ hum: 'HUM-1', name: 'Admin', email: 'admin@example.com', t: 'mock', ...c }))
  }, stacked, claims)
  const resp = await p.goto(`${base}/channel/feedback`, { waitUntil: 'networkidle2', timeout: NAV_TIMEOUT })
  must('#feedback answers ok', resp && resp.ok(), resp && resp.status())
  must('signed in', await until(p, () => document.querySelector('#__nuxt').__vue_app__?.config.globalProperties.$pinia._s.get('session').state === 'in'))
  await p.evaluate((id) => document.querySelector('#__nuxt').__vue_app__.config.globalProperties.$pinia._s.get('topic').openTopic(id), TASK)
  must('the discussion is open', await until(p, () => Boolean(document.querySelector('.spool-shell > .topic.live-pane'))))
}

const setRoot = (p, name, v) => p.evaluate((n, x) => (x === null ? document.documentElement.removeAttribute(n) : document.documentElement.setAttribute(n, x)), name, v)

/* the computed look: colours as [r,g,b,a] through a canvas, so color-mix()
   and oklab answers read the same as rgb() */
const look = (p) => p.evaluate(() => {
  const cv = document.createElement('canvas')
  cv.width = cv.height = 1
  const cx = cv.getContext('2d', { willReadFrequently: true })
  const rgba = (c) => { cx.clearRect(0, 0, 1, 1); cx.fillStyle = c; cx.fillRect(0, 0, 1, 1); return [...cx.getImageData(0, 0, 1, 1).data].map((v, i) => (i === 3 ? v / 255 : v)) }
  const over = (a, b) => [0, 1, 2].map((i) => a[i] * a[3] + b[i] * (1 - a[3]))
  const backdrop = (el) => { for (let e = el; e; e = e.parentElement) { const c = rgba(getComputedStyle(e).backgroundColor); if (c[3] === 1) return c.slice(0, 3) } return null }
  const lum = (c) => { const [r, g, b] = c.map((v) => { const s = v / 255; return s <= 0.03928 ? s / 12.92 : ((s + 0.055) / 1.055) ** 2.4 }); return 0.2126 * r + 0.7152 * g + 0.0722 * b }
  const contrast = (a, b) => { const [hi, lo] = [lum(a), lum(b)].sort((x, y) => y - x); return Math.round(((hi + 0.05) / (lo + 0.05)) * 100) / 100 }
  const topic = document.querySelector('.spool-shell > .topic')
  const list = document.querySelector('.spool-shell > .spool-main')
  const bar = document.querySelector('.spool-shell > .pane-divider[data-pane="topic"]')
  const cs = getComputedStyle(topic)
  const box = (el) => { if (!el) return null; const r = el.getBoundingClientRect(); return { l: r.left, r: r.right, t: r.top, b: r.bottom, w: r.width, h: r.height } }
  const side = cs.direction === 'rtl' && parseFloat(cs.borderRightWidth) > 0 ? 'Right' : 'Left'
  const bgT = backdrop(topic)
  const line = over(rgba(cs[`border${side}Color`]), bgT)
  const after = bar && getComputedStyle(bar, '::after')
  return {
    left: parseFloat(cs.borderLeftWidth), right: parseFloat(cs.borderRightWidth), top: parseFloat(cs.borderTopWidth),
    toList: contrast(line, backdrop(list)), toTopic: contrast(line, bgT),
    shadow: cs.boxShadow, topic: box(topic), list: box(list), bar: box(bar),
    after: after && { bg: after.backgroundColor, shadow: after.boxShadow, h: after.height },
    accent: (() => { const s = document.createElement('i'); s.style.color = 'var(--color-accent)'; document.body.append(s); const c = getComputedStyle(s).color; s.remove(); return c })(),
  }
})

/* the painted pixels of a strip, decoded in a page of its own */
async function pixels(p, reader, clip) {
  const b64 = await p.screenshot({ clip, encoding: 'base64' })
  return reader.evaluate(async (src) => {
    const im = new Image()
    im.src = `data:image/png;base64,${src}`
    await im.decode()
    const c = document.createElement('canvas')
    c.width = im.width; c.height = im.height
    const x = c.getContext('2d')
    x.drawImage(im, 0, 0)
    const d = x.getImageData(0, 0, im.width, im.height).data
    return Array.from({ length: im.width * im.height }, (_, i) => d[i * 4] + d[i * 4 + 1] + d[i * 4 + 2])
  }, b64)
}

/* six see-through px of the divider: [0] far from the line, [5] beside it.
   The far end meets the list; the shadow deepens towards the line. */
function falls(px, bg) {
  const off = px.map((v) => Math.abs(v - bg))
  return off[5] >= 9 && off[5] > off[0] && off.every((v, i) => i === 0 || v >= off[i - 1])
}
const listBg = (p) => p.evaluate(() => getComputedStyle(document.querySelector('.spool-shell')).backgroundColor.match(/[\d.]+/g).slice(0, 3).reduce((a, v) => a + Number(v), 0))

/* a browser of its own per ratio, the line's width in device pixels */
async function ratioCase(base, ratio) {
  const b = await launch(ratio)
  try {
    const p = await b.newPage()
    await p.setBypassServiceWorker(true)
    await p.setViewport({ width: 1440, height: 900, deviceScaleFactor: 0 })
    await p.goto(`${base}/login`, { waitUntil: 'domcontentloaded', timeout: NAV_TIMEOUT })
    await open(p, base, false)
    const dpr = await p.evaluate(() => devicePixelRatio)
    const w = (await look(p)).left
    ok(`W1 ratio ${ratio}: the line is one device pixel`, dpr === ratio && Math.abs(w * ratio - 1) < 0.02, { dpr, w })
    if (OUT) await p.screenshot({ path: `${OUT}/line-ratio-${ratio}.png` })
  } finally {
    await b.close()
  }
}

async function sideCases(p, reader) {
  for (const theme of THEMES) {
    await setRoot(p, 'data-theme', theme)
    const g = await look(p)
    ok(`L1 ${theme}: the line is at least 3:1 against both panes`, g.toList >= 3 && g.toTopic >= 3, { list: g.toList, topic: g.toTopic })
    if (theme !== 'light' && theme !== 'dark') continue
    const px = await pixels(p, reader, { x: g.bar.l, y: 500, width: 6, height: 1 })
    const bg = await listBg(p)
    ok(`L2 ${theme}: a soft shadow, deepest beside the line`, falls(px, bg), { px, bg })
    if (OUT) await p.screenshot({ path: `${OUT}/line-${theme}.png` })
  }
  await setRoot(p, 'data-theme', 'light')
  const g = await look(p)
  ok('G1 the divider is 6 px and fills the room between the panes', g.bar.w === 6 && Math.abs(g.bar.l - g.list.r) < 0.02 && Math.abs(g.bar.r - g.topic.l) < 0.02, { list: g.list, bar: g.bar, topic: g.topic })
  ok('G1 at rest the divider draws nothing', g.after.bg === 'rgba(0, 0, 0, 0)' && g.after.shadow === 'none', g.after)
  const drag = await p.evaluate(() => {
    const b = document.querySelector('.spool-shell > .pane-divider[data-pane="topic"]')
    b.setAttribute('data-dragging', '1')
    const c = getComputedStyle(b, '::after').backgroundColor
    b.removeAttribute('data-dragging')
    return c
  })
  ok('G1 dragged, the divider takes the accent', drag === g.accent, { drag, accent: g.accent })
  return g
}

async function rtlCase(p, reader) {
  await setRoot(p, 'dir', 'rtl')
  const g = await look(p)
  ok('R1 right to left: the line is on the right only', g.topic.r <= g.list.l && g.right > 0 && g.left === 0 && g.toList >= 3, { left: g.left, right: g.right, toList: g.toList })
  const px = await pixels(p, reader, { x: g.bar.l, y: 500, width: 6, height: 1 })
  ok('R1 right to left: the shadow falls to the right', falls(px.reverse(), await listBg(p)), px)
  await setRoot(p, 'dir', 'ltr')
}

async function mediaCases(p) {
  const cdp = await p.createCDPSession()
  await cdp.send('Emulation.setEmulatedMedia', { media: '', features: [{ name: 'forced-colors', value: 'active' }] })
  const f = await look(p)
  ok('F1 forced colours: a line, no shadow', f.left > 0 && f.shadow === 'none' && f.toTopic >= 3, { left: f.left, shadow: f.shadow, toTopic: f.toTopic })
  await cdp.send('Emulation.setEmulatedMedia', { media: 'print', features: [] })
  const pr = await look(p)
  ok('F1 print: no shadow', pr.shadow === 'none', pr.shadow)
  await cdp.send('Emulation.setEmulatedMedia', { media: '', features: [] })
  await cdp.detach()
}

async function stackedCases(p, reader, base) {
  for (const order of ['newest-last', 'newest-first']) {
    await open(p, base, true, { message_order: order })
    await setRoot(p, 'data-theme', 'light')
    const g = await look(p)
    const listOnTop = g.list.t < g.topic.t
    must(`S1 ${order}: the ${order === 'newest-last' ? 'list' : 'topic'} is on top`, listOnTop === (order === 'newest-last'), { list: g.list, topic: g.topic })
    ok(`S1 ${order}: the accent line stays, 2 px`, g.after.bg === g.accent && g.after.h === '2px', g.after)
    const y = Number(/ 0px (-?[\d.]+)px /.exec(g.after.shadow)?.[1] ?? 0)
    ok(`S1 ${order}: its shadow falls onto the list, pane 3 has none`, (listOnTop ? y < 0 : y > 0) && g.shadow === 'none', { line: g.after.shadow, topic: g.shadow })
    if (OUT && listOnTop) await p.screenshot({ path: `${OUT}/line-stacked.png` })
  }
}

const srv = await startServer()
const browser = await launch()
const errors = []
try {
  const reader = await browser.newPage()
  const p = await browser.newPage()
  p.on('pageerror', (e) => errors.push(String(e).slice(0, 200)))
  await p.setBypassServiceWorker(true)
  await p.setViewport({ width: 1440, height: 900 })
  const first = await p.goto(`${srv.base}/channel/feedback`, { waitUntil: 'networkidle2', timeout: NAV_TIMEOUT })
  must('the first load answers ok', first && first.ok(), first && first.status())
  await open(p, srv.base, false)

  ok('W1 ratio 1: the line is one device pixel', (await look(p)).left === 1)
  await sideCases(p, reader)
  await rtlCase(p, reader)
  await mediaCases(p)

  await p.evaluate(() => document.querySelector('.spool-shell').setAttribute('data-collapse-threads', '1'))
  const c1 = await look(p)
  ok('C1 collapsed to its strip: no shadow', c1.shadow === 'none' && c1.topic.w < 60, { shadow: c1.shadow, w: c1.topic.w })

  await stackedCases(p, reader, srv.base)

  for (const ratio of [1.5, 2]) await ratioCase(srv.base, ratio)

  await open(p, srv.base, false)
  await p.setViewport({ width: 1000, height: 900 })
  must('O1 the discussion lies over the list', await until(p, () => getComputedStyle(document.querySelector('.spool-shell > .topic')).position === 'fixed'))
  for (const dir of ['ltr', 'rtl']) {
    await setRoot(p, 'dir', dir)
    const o = await look(p)
    ok(`O1 ${dir}: one shadow, the old one; the line on the left`, OVERLAY_SHADOW.test(o.shadow) && o.left > 0 && o.right === 0, { shadow: o.shadow, left: o.left, right: o.right })
  }
  await setRoot(p, 'dir', 'ltr')

  await p.setViewport({ width: 390, height: 844 })
  must('P1 the phone', await until(p, () => !document.querySelector('.spool-shell').hasAttribute('data-pane-arrange')))
  const ph = await look(p)
  ok('P1 390 px: no line, no shadow', ph.left === 0 && ph.right === 0 && ph.shadow === 'none', { left: ph.left, right: ph.right, shadow: ph.shadow })
  ok('no page error', errors.length === 0, errors)
} catch (e) {
  ok(String((e && e.message) || e), false)
} finally {
  await browser.close()
  await srv.stop()
}
const failed = results.filter((r) => !r.ok)
console.log(`\n${results.length - failed.length}/${results.length} passed`)
process.exit(failed.length ? 1 : 0)
