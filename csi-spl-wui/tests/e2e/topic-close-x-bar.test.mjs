// SPL-9804 (owner HUM-10, t1 88cf7e74): on a computer the X of an open
// discussion stands in the title's coloured bar as a round button, like Back
// on a phone (msg f3bd3264: "the x button should be in the stripe of the title
// with a similar type of formatting how it is on mobile with the back
// button"), it shows the mouse over it (msg a5ede306) and plays one very quick
// animation before the pane closes (msg 46c385e4).
//
// In a real browser on the mock tenant (no hub):
//   A  1440, both sides, the channel's and #lobby's pane, a one-line, a two-line
//      and a whole title, the pane at its narrowest and below the list: the X's
//      32 px box lies in the bar on the chosen side, its glyph is round, the
//      line stands between it and the title, the issues row starts and ends at
//      the header's edges
//   L  newest last, both sides: the same round button in the pane's top corner,
//      no line and no X in the bar
//   H  every theme: under the mouse, and with the keyboard's focus, the fill is
//      another than at rest, the X is 3:1 on it each time, its edge 3:1 on
//      what it stands on, and the title does not move
//   T  a touch screen (hover: none, pointer: coarse) has no hover look
//   C  click, Enter and Space play .is-closing and the pane is gone in 300 ms;
//      a second click does nothing more; "reduce motion" closes at once; a
//      discussion opened during the animation stays open
//   F  forced colours: the edge is drawn; R  right to left: the sides mirror
// CONTROL: on origin/master 09e80dc7a the X is in no bar: A, H and C fail.
//
//   BASE_URL=<generated bundle> node tests/e2e/topic-close-x-bar.test.mjs
//   OUT=<dir> also writes screenshots
import { createRequire } from 'node:module'
import { pathToFileURL } from 'node:url'
import { mkdirSync } from 'node:fs'
import { startServer } from './lib/server.mjs'
import { CHROME_LAUNCH_ARGS } from './lib/viewport.mjs'

const NAV = Number(process.env.NAV_TIMEOUT ?? 60000)
const OUT = process.env.OUT || ''
const SEC = '[data-test=topic-section]'
const X = `${SEC} .topic-close`
const WITH_ISSUE = 'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb'
const NO_ISSUE = 'abababab-abab-4bab-8bab-abababababab'
const LONG = 'c7c7c7c7-c7c7-4c7c-8c7c-c7c7c7c7c7c7'
const TITLE = 'Comprehensive mobile workspace arrangement: moving priority dropdowns, compacting pause controls and keeping headers under one quarter of the phone viewport height'
const THEMES = ['dark', 'light', 'light-violet', 'light-green', 'light-yellow', 'light-orange', 'light-red']
if (OUT) mkdirSync(OUT, { recursive: true })

const results = []
const ok = (name, pass, ev) => {
  results.push({ name, ok: Boolean(pass) })
  console.log(`  ${pass ? 'OK  ' : 'FAIL'} ${name}${pass || ev === undefined ? '' : ' ' + JSON.stringify(ev)}`)
}
const near = (a, b, tol = 1.1) => Number.isFinite(a) && Math.abs(a - b) <= tol

async function launch() {
  const require = createRequire(import.meta.url)
  const mod = await import(pathToFileURL(require.resolve('puppeteer-core')).href)
  return (mod.default ?? mod).launch({
    executablePath: process.env.CHROME_PATH || '/usr/bin/google-chrome',
    headless: true, defaultViewport: null, args: CHROME_LAUNCH_ARGS,
  })
}
const frames = (p, n = 2) => p.evaluate((n) => new Promise((done) => {
  const step = (k) => (k ? requestAnimationFrame(() => step(k - 1)) : done())
  step(n)
}), n)
/** Every transition and animation of the X is over. */
const settled = async (p) => {
  await frames(p)
  await p.waitForFunction((x) => [...document.querySelectorAll(x)].every((e) => e.getAnimations({ subtree: true }).length === 0), { timeout: 5000 }, X)
}

/** A page signed in to the mock on `path`, the pane of its ?topic= open. */
async function open(browser, path, { side = 'mac', order = 'newest-first', theme = 'light', width = 1440, touch = false, media = [] } = {}) {
  const ctx = await browser.createBrowserContext()
  const p = await ctx.newPage()
  p.setDefaultNavigationTimeout(NAV)
  p.errors = []
  p.on('pageerror', (e) => p.errors.push(String(e?.message).slice(0, 200)))
  await p.setViewport({ width, height: 900, isMobile: touch, hasTouch: touch, deviceScaleFactor: 1 })
  if (media.length) await p.emulateMediaFeatures(media)
  const row = { msg_id: 'd7d7d7d7-d7d7-4d7d-8d7d-d7d7d7d7d7d7', task_id: LONG, ts: '2026-12-05T09:00:00Z', from: 'HUM-1', from_box: 'box-wui', to: '@channel', kind: 'note', body: TITLE, channel: 'lobby', is_parent: 1 }
  await p.evaluateOnNewDocument((side, order, theme, extra) => {
    try {
      localStorage.setItem('spool.mock.session', JSON.stringify({ hum: 'HUM-1', email: 'member@example.com', name: 'FirstName LastName', t: 't1', close_buttons: side, message_order: order }))
      localStorage.setItem('spool.mock.extra-messages', extra)
      localStorage.setItem('spool-theme', theme)
    } catch { /* about:blank */ }
  }, side, order, theme, JSON.stringify([row]))
  await p.goto(`${srv.base}/`, { waitUntil: 'load' })
  await p.waitForSelector('[data-testid=sidebar-rail]', { timeout: NAV })
  await p.evaluate((t) => document.documentElement.setAttribute('data-theme', t), theme)
  await p.evaluate((to) => document.querySelector('#__nuxt').__vue_app__.config.globalProperties.$router.push(to).then(() => {}), path)
  await p.waitForSelector(`${SEC} [data-testid=topic-priority-select]`, { visible: true, timeout: 15000 })
  if (path.includes(WITH_ISSUE)) await p.waitForSelector(`${SEC} [data-test=topic-issue-chips-toggle]`, { visible: true, timeout: 15000 })
  await p.mouse.move(5, 895)
  await settled(p)
  p.done = async (tag) => { ok(`${tag}: no page error`, !p.errors.length, p.errors); await ctx.close() }
  return p
}
const shot = (p, name) => (OUT ? p.$(SEC).then((e) => e.screenshot({ path: `${OUT}/${name}.png` })) : null)

const read = (p) => p.evaluate((sec, x) => {
  const pane = document.querySelector(sec)
  const box = (e) => { if (!e || !e.getClientRects().length) return null; const r = e.getBoundingClientRect(); return { l: r.left, r: r.right, t: r.top, b: r.bottom, w: r.width, h: r.height } }
  const btn = [...document.querySelectorAll(x)].find((e) => e.getClientRects().length)
  const glyph = btn?.querySelector('.ui-icon')
  const head = pane.querySelector(':scope > header')
  const pad = parseFloat(getComputedStyle(head).paddingInlineStart)
  const hr = head.getBoundingClientRect()
  const b = box(btn)
  const at = b && document.elementFromPoint((b.l + b.r) / 2, (b.t + b.b) / 2)
  const bar = head.querySelector('.topic-head__bar')
  const title = head.querySelector('[data-test=topic-heading]')
  return {
    n: [...document.querySelectorAll(x)].length, x: b, glyph: box(glyph), radius: glyph && getComputedStyle(glyph).borderRadius,
    edge: glyph && getComputedStyle(glyph).borderTopWidth, hit: Boolean(at && btn.contains(at)), cursor: btn && getComputedStyle(btn).cursor,
    name: btn?.getAttribute('aria-label'), tip: btn?.title, test: btn?.dataset.test,
    bar: box(bar), rim: ((c) => `${c.outlineWidth} ${c.outlineStyle} ${c.outlineColor === getComputedStyle(head).borderBottomColor}`)(getComputedStyle(bar)), line: getComputedStyle(bar, '::before').display !== 'none' && getComputedStyle(bar, '::before').borderInlineStartWidth,
    title: box(title), lines: Math.round((title.clientHeight - 4) / parseFloat(getComputedStyle(title).lineHeight)),
    band: box(pane.querySelector('.topic-band')), toggle: box(pane.querySelector('[data-test=topic-issue-chips-toggle]')),
    pane: box(pane), inner: { l: hr.left + pad, r: hr.right - pad },
    noScroll: document.documentElement.scrollWidth <= innerWidth,
  }
}, SEC, X)

const isRound = (s) => s.glyph && near(s.glyph.w, s.glyph.h, 0.1) && s.glyph.w >= 26 && s.glyph.w <= 28 && s.radius === '50%' && s.edge === '2px'
const isTarget = (s) => s.n === 1 && s.x && s.x.w >= 32 && s.x.h >= 32 && s.hit && s.cursor === 'pointer' && s.name === 'Close' && s.tip === 'Close'
function inBar(tag, s, end) {
  ok(`${tag}: one X, a 32 px target named Close, its glyph round`, isTarget(s) && isRound(s), s)
  ok(`${tag}: it lies in the title's bar, at the ${end ? 'end' : 'start'}, the line between it and the title`,
    s.x && s.bar && s.x.l >= s.bar.l && s.x.r <= s.bar.r && s.x.t >= s.bar.t && s.x.b <= s.bar.b && s.line === '1px'
      && (end ? near(s.x.r, s.bar.r - 1) && near(s.x.l - s.title.r, 4) : near(s.x.l, s.bar.l + 1) && near(s.title.l - s.x.r, 4)), s)
  ok(`${tag}: the issues row and the bar go from edge to edge of the header`,
    s.bar && near(s.band.l, s.inner.l) && near(s.band.r, s.inner.r) && near(s.bar.l, s.inner.l) && near(s.bar.r, s.inner.r)
      && (!s.toggle || near(s.toggle.l, s.inner.l)) && s.noScroll, s)
  ok(`${tag}: the edge goes round the bar and takes no room: the bar is as high as the title or the X`,
    s.rim === '1px solid true' && s.bar && near(s.bar.h, Math.max(32, s.title.h), 0.1), s)
}

async function geometryCases(browser) {
  for (const side of ['mac', 'windows']) {
    const end = side === 'windows'
    const chan = await open(browser, `/channel/lobby?topic=${WITH_ISSUE}`, { side })
    const s = await read(chan)
    inBar(`A ${side} channel`, s, end)
    ok(`A ${side} channel: the pane's own data-test stays`, s.test === 'topic-pane-close', s.test)
    for (const theme of OUT ? ['dark', 'light'] : []) {
      await chan.evaluate((t) => document.documentElement.setAttribute('data-theme', t), theme)
      await settled(chan)
      await shot(chan, `newest-first-${side}-${theme}`)
    }
    await chan.click(`${SEC} [data-test=pane-arrange-toggle]`)
    await settled(chan)
    inBar(`A ${side} below the list`, await read(chan), end)
    await chan.done(`A ${side} channel`)

    const live = await open(browser, `/lobby?topic=${LONG}`, { side })
    await live.addStyleTag({ content: `${SEC} { width: 320px !important; }` })
    await settled(live)
    const two = await read(live)
    ok(`A ${side} #lobby, 320 px: the long title has 2 lines`, two.lines === 2 && two.test === 'live-topic-close', two)
    inBar(`A ${side} #lobby, 2 lines`, two, end)
    await live.click(`${SEC} [data-test=topic-heading]`)
    await settled(live)
    const whole = await read(live)
    ok(`A ${side} #lobby: a click shows the title whole`, whole.lines > 2, whole.lines)
    inBar(`A ${side} #lobby, whole`, whole, end)
    await live.done(`A ${side} #lobby`)
  }
}

async function newestLastCases(browser) {
  for (const side of ['mac', 'windows']) for (const theme of ['light', 'dark']) {
    const p = await open(browser, `/channel/lobby?topic=${WITH_ISSUE}`, { side, theme, order: 'newest-last' })
    const s = await read(p)
    const end = side === 'windows'
    ok(`L ${side} ${theme}: the round X in the pane's top corner, on the issues row`, isTarget(s) && isRound(s)
      && s.x.t - s.pane.t <= 8 && (end ? near(s.pane.r - s.x.r, 14) : near(s.x.l - s.pane.l, 15, 1.6)) && s.x.b <= s.band.b + 8, s)
    ok(`L ${side} ${theme}: the bar at the bottom has the title alone, no line`, s.line === false && s.bar && s.title.l - s.bar.l <= 2 && s.bar.t > s.x.b, s)
    await hoverLooks(p, `L ${side} ${theme}`)
    await shot(p, `newest-last-${side}-${theme}`)
    await p.done(`L ${side} ${theme}`)
  }
}

/** The glyph's colours as sRGB numbers, and the colour it stands on. */
const look = (p) => p.evaluate((x) => {
  const btn = document.querySelector(x)
  const ctx = Object.assign(document.createElement('canvas'), { width: 1, height: 1 }).getContext('2d', { willReadFrequently: true })
  const rgb = (c) => { ctx.clearRect(0, 0, 1, 1); ctx.fillStyle = c; ctx.fillRect(0, 0, 1, 1); return [...ctx.getImageData(0, 0, 1, 1).data].slice(0, 3) }
  const g = getComputedStyle(btn.querySelector('.ui-icon'))
  const corner = getComputedStyle(btn).position === 'absolute'
  const under = getComputedStyle(corner ? btn.closest('.topic') : btn.parentElement).backgroundColor
  const t = document.querySelector('[data-test=topic-heading]').getBoundingClientRect()
  return { fill: rgb(g.backgroundColor), x: rgb(g.color), edge: rgb(g.borderTopColor), under: rgb(under), title: [t.left, t.top, t.width, t.height].map(Math.round).join() }
}, X)
const lum = (c) => { const [r, g, b] = c.map((v) => { const s = v / 255; return s <= 0.04045 ? s / 12.92 : ((s + 0.055) / 1.055) ** 2.4 }); return 0.2126 * r + 0.7152 * g + 0.0722 * b }
const contrast = (a, b) => { const [hi, lo] = [lum(a), lum(b)].sort((m, n) => n - m); return (hi + 0.05) / (lo + 0.05) }

async function hoverLooks(p, tag) {
  const rest = await look(p)
  await p.hover(X)
  await settled(p)
  const hover = await look(p)
  await shot(p, `hover-${tag.replace(/\W+/g, '-')}`)
  await p.mouse.move(5, 895)
  await settled(p)
  const back = await look(p)
  await p.focus(`${SEC} [data-test=topic-heading]`)
  /* a key first, so the focus is the keyboard's (:focus-visible) */
  await p.keyboard.press('Shift')
  await p.focus(X)
  await settled(p)
  const focus = await look(p)
  const ring = await p.$eval(X, (e) => e.matches(':focus-visible') && getComputedStyle(e).outlineWidth)
  await p.evaluate(() => document.activeElement.blur())
  await settled(p)
  const c = { rest: contrast(rest.x, rest.fill), hover: contrast(hover.x, hover.fill), edge: contrast(rest.edge, rest.under), step: contrast(hover.fill, rest.fill) }
  ok(`${tag}: under the mouse the fill changes, and goes back after`, String(hover.fill) !== String(rest.fill) && c.step >= 1.5 && String(back.fill) === String(rest.fill), { rest, hover, back, c })
  ok(`${tag}: the X is 3:1 on both fills, the edge 3:1 on what it stands on`, c.rest >= 3 && c.hover >= 3 && c.edge >= 3, c)
  ok(`${tag}: the keyboard's focus has the same fill and a ring`, String(focus.fill) === String(hover.fill) && ring === '2px', { focus, ring })
  ok(`${tag}: the title does not move`, rest.title === hover.title && rest.title === focus.title, { rest, hover, focus })
}

async function themeCases(browser) {
  const p = await open(browser, `/channel/lobby?topic=${WITH_ISSUE}`)
  for (const theme of THEMES) {
    await p.evaluate((t) => document.documentElement.setAttribute('data-theme', t), theme)
    await settled(p)
    await hoverLooks(p, `H ${theme}`)
  }
  await p.done('H themes')
  const t = await open(browser, `/channel/lobby?topic=${WITH_ISSUE}`, { width: 1024, touch: true })
  const none = await t.evaluate(() => matchMedia('(hover: none) and (pointer: coarse)').matches)
  const rest = await look(t)
  await t.hover(X)
  await settled(t)
  const over = await look(t)
  ok('T 1024 touch: a coarse pointer, and no hover look', none && String(rest.fill) === String(over.fill), { none, rest, over })
  await t.done('T 1024 touch')
}

/** Run `act` in the page on the X; ms until the pane is gone (null after 2 s), and whether .is-closing was seen. */
const closeBy = (p, act) => p.evaluate(async (x, sec, act) => {
  const btn = document.querySelector(x)
  let seen = false
  const obs = new MutationObserver(() => { seen ||= btn.classList.contains('is-closing') })
  obs.observe(btn, { attributes: true })
  const t0 = performance.now()
  btn.click()
  if (act === 'twice') { await Promise.resolve(); btn.click() }
  if (act === 'macrotask') await new Promise((r) => { const c = new MessageChannel(); c.port1.onmessage = r; c.port2.postMessage(0) })
  if (act === 'macrotask') return { gone: !document.querySelector(sec), seen }
  while (document.querySelector(sec) && performance.now() - t0 < 2000) await new Promise((r) => requestAnimationFrame(r))
  return { ms: document.querySelector(sec) ? null : Math.round(performance.now() - t0), seen }
}, X, SEC, act)

async function closeCases(browser) {
  for (const [name, path] of [['channel', `/channel/lobby?topic=${WITH_ISSUE}`], ['#lobby', `/lobby?topic=${LONG}`]]) for (const side of ['mac', 'windows']) {
    const p = await open(browser, path, { side })
    const r = await closeBy(p, 'twice')
    ok(`C ${name} ${side}: a click (and a second one) plays the animation, the pane is gone in 300 ms`, r.seen && r.ms !== null && r.ms >= 100 && r.ms <= 300, r)
    await p.done(`C ${name} ${side}`)
    const m = await open(browser, path, { side, media: [{ name: 'prefers-reduced-motion', value: 'reduce' }] })
    const q = await closeBy(m, 'macrotask')
    ok(`C ${name} ${side}: with "reduce motion" the pane is gone at once, no animation`, q.gone && !q.seen, q)
    await m.done(`C ${name} ${side} reduced`)
  }
  for (const key of ['Enter', 'Space']) {
    const p = await open(browser, `/channel/lobby?topic=${WITH_ISSUE}`)
    await p.focus(X)
    await p.keyboard.press(key)
    ok(`C ${key} on the X closes the pane`, await p.waitForSelector(SEC, { hidden: true, timeout: 5000 }).then(() => true, () => false))
    await p.done(`C ${key}`)
  }
  await openDuring(browser)
}

/** Another discussion opened while the animation plays stays open. */
async function openDuring(browser) {
  const p = await open(browser, `/channel/lobby?topic=${WITH_ISSUE}`)
  const r = await p.evaluate(async (x, sec, next) => {
    const topic = document.querySelector('#__nuxt').__vue_app__.config.globalProperties.$pinia._s.get('topic')
    document.querySelector(x).click()
    await new Promise((r) => requestAnimationFrame(r))
    const during = document.querySelector(x)?.classList.contains('is-closing')
    topic.openTopic(next)
    await new Promise((r) => setTimeout(r, 400))
    return { during, open: Boolean(document.querySelector(sec)), id: topic.parentTaskId, left: document.querySelector(x)?.classList.contains('is-closing') }
  }, X, SEC, NO_ISSUE)
  ok('C a discussion opened during the animation stays open', r.during && r.open && r.id === NO_ISSUE && r.left === false, r)
  const again = await closeBy(p, 'once')
  ok('C its own X closes it after that', again.ms !== null && again.ms <= 300, again)
  await p.done('C opened during')
}

async function otherModes(browser) {
  const f = await open(browser, `/channel/lobby?topic=${WITH_ISSUE}`, { media: [{ name: 'forced-colors', value: 'active' }] })
  const s = await read(f)
  const c = await look(f)
  ok('F forced colours: the round edge and the X are drawn', isRound(s) && contrast(c.edge, c.fill) >= 3 && contrast(c.x, c.fill) >= 3, { s, c })
  await shot(f, 'forced-colours')
  await f.done('F forced colours')
  const r = await open(browser, `/channel/lobby?topic=${WITH_ISSUE}`)
  await r.evaluate(() => document.documentElement.setAttribute('dir', 'rtl'))
  await settled(r)
  const m = await read(r)
  ok('R right to left: the start side is the right, the line between', isTarget(m) && isRound(m) && m.bar && near(m.x.r, m.bar.r - 1) && near(m.x.l - m.title.r, 4), m)
  await shot(r, 'rtl')
  await r.done('R right to left')
}

const srv = await startServer()
const browser = await launch()
try {
  for (const part of [geometryCases, newestLastCases, themeCases, closeCases, otherModes]) {
    try { await part(browser) } catch (e) { ok(`harness ${part.name}`, false, String(e?.stack || e).slice(0, 400)) }
  }
} finally {
  await browser.close().catch(() => {})
  await srv.stop?.()
}
const failed = results.filter((r) => !r.ok)
console.log(`\ntopic-close-x-bar: ${results.length - failed.length}/${results.length} passed`)
process.exit(failed.length || !results.length ? 1 : 0)
