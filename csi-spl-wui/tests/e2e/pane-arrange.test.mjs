// SPL-8708, spec 078 section 3.6 (owner HUM-10, t1 5cf02e4f, msgs 3bdb8c26,
// 6d26728c): panes 2 and 3 side by side or stacked, Outlook style, a small
// switcher in pane 3, the default in Settings -> Behaviour.
//
//   mock tenant, signed in as HUM-1, 1440x900. The hub's PUT /preferences is
//   played here (request interception); the claim a reload sees is the mock
//   session's (spool.mock.session), as GET /session would answer it.
//     S0 control: nothing picked, a topic in #feedback sits RIGHT of pane 2
//     S1 #feedback: the switcher -> stacked: pane 3 BELOW pane 2, same left
//        edge, full width; a horizontal separator between them; pane 1's
//        left and width unchanged; then -> side again
//     S2 Issues: the same, in a second view; the switch in #feedback did not
//        leave Issues stacked (per view)
//     S3 the stacked divider moves pane 3 with the keys (ArrowUp grows it)
//     D1 claim pane_arrangement=stacked, no switch, reload on /issues: stacked
//        with no click (the default from Settings applies after reload)
//     D2 Settings -> Behaviour "Topic pane position" -> Beside: one PUT
//        {pane_arrangement: side}, the claim follows, the per-view switches
//        are cleared
//     P1 at 390 px (the phone) the shell carries no data-pane-arrange and
//        the topic pane has no switcher
//   S0..S3 and D1 sign in with message_order newest-last, the list on top.
//   SPL-8867 (owner HUM-10, t1 5cf02e4f, msgs 5b961e39, 0871962b): the topic
//   on top or below the list in stacked, a swap button, the default from
//   the message order:
//     O1 newest first (the default) + stacked: pane 3 ABOVE pane 2, the swap
//        button says topic-top
//     O2 topic on top: ArrowDown on the divider grows pane 3
//     O3 the swap button -> pane 3 below pane 2; it survives a reload
//     O4 newest last + stacked, never swapped: the list on top
//   SPL-8990 (owner HUM-10, t1 5cf02e4f, msgs a96a6713, 5403c5a7): stacked,
//   the section the reader is not in is a bit blurred, the divider darker:
//     B1 a topic just opened: the topic is active, the list blurred (filter
//        blur, opacity < 1, no transition), the topic not
//     B2 a pointerdown in the list: the list active, the topic blurred
//     B3 the pointer over the blurred topic clears it at once; off it, back
//     B4 a pointerdown in the topic swaps it back
//     B5 light and dark: the divider at rest has its drag colour, not
//        transparent (red on master)
//     B6 side by side: no data-pane-focus, nothing blurred
//
// Run:
//   BASE_URL=<generated bundle> pnpm run test:e2e pane-arrange
//   OUT=<dir> adds the screenshots (side.png, stacked.png,
//   stacked-topic-top.png, stacked-list-top.png, stacked-blur-topic.png,
//   stacked-blur-light.png, stacked-blur-dark.png)
import { createRequire } from 'node:module'
import { pathToFileURL } from 'node:url'
import { mkdirSync } from 'node:fs'
import { startServer } from './lib/server.mjs'
import { CHROME_LAUNCH_ARGS } from './lib/viewport.mjs'

const NAV_TIMEOUT = Number(process.env.NAV_TIMEOUT ?? 60000)
const OUT = process.env.OUT || ''
const TASK = 'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb'
const TOGGLE = '[data-test=topic-section] [data-test=pane-arrange-toggle]'
const H_BAR = '.spool-shell > [data-testid=pane-divider-topic][data-orientation=horizontal]'
const SWAP = '[data-test=topic-section] [data-test=pane-stack-swap]'
const LIST_TOP = { message_order: 'newest-last' }
if (OUT) mkdirSync(OUT, { recursive: true })

const results = []
const ok = (name, pass, ev) => {
  results.push({ name, ok: Boolean(pass) })
  console.log(`  ${pass ? 'OK  ' : 'FAIL'} ${name}${ev === undefined ? '' : ' ' + JSON.stringify(ev)}`)
}
/* a case whose wait did not come true stops the run: the steps after it
   would only measure the wrong page */
const must = (name, pass, ev) => {
  ok(name, pass, ev)
  if (!pass) throw new Error(`stopped at: ${name}`)
}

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

/* true once fn holds in the page; false after ms (the caller asserts it) */
async function until(p, fn, arg, ms = 8000) {
  try {
    await p.waitForFunction(fn, { timeout: ms, polling: 100 }, arg)
    return true
  } catch (e) {
    if (e && e.name === 'TimeoutError') return false
    throw e
  }
}

const account = { puts: [] }
const errors = []

async function nav(p, url) {
  const resp = await p.goto(url, { waitUntil: 'networkidle2', timeout: NAV_TIMEOUT })
  must(`nav ${url.replace(/^https?:\/\/[^/]+/, '')} answers ok`, resp && resp.ok(), resp && resp.status())
  must(`nav ${url.replace(/^https?:\/\/[^/]+/, '')} has no page error`, errors.length === 0, errors)
  must('the shell is up', await until(p, () => Boolean(document.querySelector('.spool-shell > .spool-main'))))
}

async function signIn(p, base, path, claims) {
  await p.evaluate((c) => {
    localStorage.setItem('spool.mock.session', JSON.stringify({ hum: 'HUM-1', name: 'Admin', email: 'admin@example.com', t: 'mock', ...c }))
  }, claims)
  await nav(p, base + path)
  must('signed in', await until(p, () => document.querySelector('#__nuxt').__vue_app__.config.globalProperties.$pinia._s.get('session').state === 'in'))
}

const openTopic = async (p) => {
  await p.evaluate((id) => document.querySelector('#__nuxt').__vue_app__.config.globalProperties.$pinia._s.get('topic').openTopic(id), TASK)
  must('a topic pane is open', await until(p, () => Boolean(document.querySelector('[data-test=pane-arrange-toggle]'))))
}

/* where panes 1, 2 and 3 are, and what the shell says */
const geo = (p) => p.evaluate(() => {
  const box = (el) => { if (!el) return null; const r = el.getBoundingClientRect(); return { l: Math.round(r.left), t: Math.round(r.top), r: Math.round(r.right), b: Math.round(r.bottom), w: Math.round(r.width), h: Math.round(r.height) } }
  const shell = document.querySelector('.spool-shell')
  return {
    arr: shell.getAttribute('data-pane-arrange'),
    p1: box(document.querySelector('.spool-shell > nav.sidebar')),
    p2: box(document.querySelector('.spool-shell > .spool-main')),
    p3: box(document.querySelector('.spool-shell > .topic')),
    pressed: document.querySelector('[data-test=pane-arrange-toggle]')?.getAttribute('aria-pressed') ?? null,
    hbar: Boolean(document.querySelector('.spool-shell > [data-testid=pane-divider-topic][data-orientation=horizontal]')),
    order: shell.getAttribute('data-pane-stack'),
    swap: document.querySelector('[data-test=pane-stack-swap]')?.getAttribute('data-stack-order') ?? null,
  }
})
const isSide = (g) => g.arr === 'side' && g.p3 && g.p2 && g.p3.l >= g.p2.r - 1 && Math.abs(g.p3.t - g.p2.t) <= 2 && !g.hbar && g.pressed === 'false'
const isStacked = (g) => g.arr === 'stacked' && g.p3 && g.p2 && g.p3.t >= g.p2.b - 1 && Math.abs(g.p3.l - g.p2.l) <= 2 &&
  Math.abs(g.p3.w - g.p2.w) <= 2 && g.p3.h >= 160 && g.p2.h >= 160 && g.hbar && g.pressed === 'true'
/* SPL-8867: stacked, pane 3 ABOVE pane 2 */
const isStackedTop = (g) => g.arr === 'stacked' && g.order === 'topic-top' && g.swap === 'topic-top' && g.p3 && g.p2 &&
  g.p3.t < g.p2.t && g.p3.b <= g.p2.t + 1 && Math.abs(g.p3.l - g.p2.l) <= 2 && Math.abs(g.p3.w - g.p2.w) <= 2 &&
  g.p3.h >= 160 && g.p2.h >= 160 && g.hbar && g.pressed === 'true'
const sameP1 = (a, b) => a.p1 && b.p1 && a.p1.l === b.p1.l && Math.abs(a.p1.w - b.p1.w) <= 1

async function toggle(p, want) {
  await p.click(TOGGLE)
  must(`the shell says ${want}`, await until(p, (w) => document.querySelector('.spool-shell').getAttribute('data-pane-arrange') === w, want))
  return geo(p)
}

async function sideStackedSide(p, label, shotName) {
  const g0 = await geo(p)
  ok(`${label}: side first (pane 3 right of pane 2)`, isSide(g0), g0)
  if (shotName && OUT) await p.screenshot({ path: `${OUT}/side.png` })
  const g1 = await toggle(p, 'stacked')
  ok(`${label}: switched -> stacked: pane 3 below pane 2, full width, horizontal divider`, isStacked(g1), g1)
  ok(`${label}: pane 1 did not move or resize`, sameP1(g0, g1), { before: g0.p1, after: g1.p1 })
  if (shotName && OUT) await p.screenshot({ path: `${OUT}/stacked.png` })
  return { g0, g1 }
}

/* SPL-8867: newest first (no message_order claim) puts the topic on top;
   the swap button turns it over and the choice survives a reload; newest
   last puts the list on top */
async function stackOrderCases(p, base) {
  await p.evaluate(() => localStorage.removeItem('spool.pane-arrange'))
  await signIn(p, base, '/channel/feedback', {})
  await openTopic(p)
  const g0 = await toggle(p, 'stacked')
  ok('O1 newest first + stacked: pane 3 above pane 2, same left edge, full width', isStackedTop(g0), g0)
  if (OUT) await p.screenshot({ path: `${OUT}/stacked-topic-top.png` })
  await p.focus(H_BAR)
  await p.keyboard.press('ArrowDown')
  await p.keyboard.press('ArrowDown')
  ok('O2 topic on top: ArrowDown x2 on the divider grows pane 3 by 32 px', await until(p, (h) => Math.abs(document.querySelector('.spool-shell > .topic').getBoundingClientRect().height - (h + 32)) <= 1, g0.p3.h), { h0: g0.p3.h, h1: (await geo(p)).p3.h })
  await p.click(SWAP)
  must('O3 the shell says list-top', await until(p, () => document.querySelector('.spool-shell').getAttribute('data-pane-stack') === 'list-top'))
  const g1 = await geo(p)
  ok('O3 swapped: pane 3 below pane 2', isStacked(g1) && g1.order === 'list-top' && g1.swap === 'list-top', g1)
  if (OUT) await p.screenshot({ path: `${OUT}/stacked-list-top.png` })
  await signIn(p, base, '/channel/feedback', {})
  await openTopic(p)
  const g2 = await geo(p)
  const st = await p.evaluate(() => JSON.parse(localStorage.getItem('spool.pane-arrange') || '{}'))
  ok('O3 after a reload: still the list on top, stored per view', isStacked(g2) && g2.order === 'list-top' && st.order?.channel === 'list-top', { g2, st })
  await p.evaluate(() => localStorage.setItem('spool.pane-arrange', JSON.stringify({ views: { channel: 'stacked' }, h: {} })))
  await signIn(p, base, '/channel/feedback', LIST_TOP)
  await openTopic(p)
  const g3 = await geo(p)
  ok('O4 newest last + stacked, never swapped: the list on top', isStacked(g3) && g3.order === 'list-top', g3)
}

/* SPL-8990: the stacked sections' blur and the divider's resting colour */
const blurOf = (p) => p.evaluate(() => {
  const look = (el) => { const cs = getComputedStyle(el); return { blur: /blur\(/.test(cs.filter), opacity: Number(cs.opacity), tr: cs.transitionDuration } }
  return {
    focus: document.querySelector('.spool-shell').getAttribute('data-pane-focus'),
    list: look(document.querySelector('.spool-shell > .spool-main')),
    topic: look(document.querySelector('.spool-shell > .topic')),
  }
})
const blurred = (x) => x.blur && x.opacity < 1 && x.opacity >= 0.8 && /^0s(, 0s)*$/.test(x.tr)
const sharp = (x) => !x.blur && x.opacity === 1
/* the pointer on pane 1 and no focus, so neither :hover nor :focus-within clears a blur */
async function rest(p) {
  await p.mouse.move(4, 450)
  await p.evaluate(() => document.activeElement && document.activeElement.blur && document.activeElement.blur())
}
const choose = (p, sel) => p.evaluate((s) => document.querySelector(s).dispatchEvent(new PointerEvent('pointerdown', { bubbles: true, pointerType: 'mouse' })), sel)

async function blurCases(p, base) {
  await p.evaluate(() => localStorage.setItem('spool.pane-arrange', JSON.stringify({ views: { channel: 'stacked' }, h: {} })))
  await signIn(p, base, '/channel/feedback', LIST_TOP)
  await openTopic(p)
  must('B stacked', isStacked(await geo(p)))
  await rest(p)
  const b1 = await blurOf(p)
  ok('B1 a topic just opened: the topic is active, the list blurred, the topic not', b1.focus === 'topic' && blurred(b1.list) && sharp(b1.topic), b1)
  await choose(p, '.spool-shell > .spool-main')
  await rest(p)
  must('B2 the shell says list', await until(p, () => document.querySelector('.spool-shell').getAttribute('data-pane-focus') === 'list'))
  const b2 = await blurOf(p)
  ok('B2 a pointerdown in the list: the list active, the topic blurred', blurred(b2.topic) && sharp(b2.list), b2)
  if (OUT) await p.screenshot({ path: `${OUT}/stacked-blur-topic.png` })
  const t = (await geo(p)).p3
  await p.mouse.move(t.l + t.w / 2, t.t + t.h / 2)
  const b3 = await blurOf(p)
  await rest(p)
  const b3b = await blurOf(p)
  ok('B3 the pointer over the blurred topic clears it at once; off it, blurred again', sharp(b3.topic) && b3.focus === 'list' && blurred(b3b.topic), { b3, b3b })
  await choose(p, '.spool-shell > .topic')
  await rest(p)
  must('B4 the shell says topic', await until(p, () => document.querySelector('.spool-shell').getAttribute('data-pane-focus') === 'topic'))
  const b4 = await blurOf(p)
  ok('B4 a pointerdown in the topic: the topic active, the list blurred', blurred(b4.list) && sharp(b4.topic), b4)
  for (const theme of ['light', 'dark']) {
    const c = await p.evaluate((th, sel) => {
      document.documentElement.setAttribute('data-theme', th)
      const bar = document.querySelector(sel)
      const at = getComputedStyle(bar, '::after').backgroundColor
      bar.setAttribute('data-dragging', '1')
      const drag = getComputedStyle(bar, '::after').backgroundColor
      bar.removeAttribute('data-dragging')
      return { at, drag }
    }, theme, H_BAR)
    ok(`B5 ${theme}: the divider at rest has its drag colour`, c.at === c.drag && c.at !== 'rgba(0, 0, 0, 0)', c)
    if (OUT) await p.screenshot({ path: `${OUT}/stacked-blur-${theme}.png` })
  }
  await toggle(p, 'side')
  await rest(p)
  const b6 = await blurOf(p)
  ok('B6 side by side: no data-pane-focus, nothing blurred', b6.focus === null && sharp(b6.list) && sharp(b6.topic), b6)
}

const srv = await startServer()
const browser = await launch()
try {
  const p = await browser.newPage()
  p.on('pageerror', (e) => errors.push(String(e).slice(0, 200)))
  /* the PWA worker answers a second navigation from its cache, with no
     network response to assert: every navigation here goes to the server */
  await p.setBypassServiceWorker(true)
  await p.setRequestInterception(true)
  p.on('request', (req) => {
    if (req.method() === 'PUT' && /\/preferences(\?|$)/.test(req.url())) {
      try { account.puts.push(JSON.parse(req.postData() || '{}')) } catch { account.puts.push(null) }
      return req.respond({ status: 200, contentType: 'application/json', body: '{"ok":true}' })
    }
    return req.continue()
  })
  await p.setViewport({ width: 1440, height: 900 })
  await nav(p, srv.base + '/channel/feedback')
  await p.evaluate(() => localStorage.removeItem('spool.pane-arrange'))
  await signIn(p, srv.base, '/channel/feedback', LIST_TOP)

  /* S0 + S1: #feedback */
  await openTopic(p)
  const s1 = await sideStackedSide(p, 'S1 #feedback', true)
  /* S3: the horizontal divider, keyboard */
  await p.focus(H_BAR)
  const h0 = s1.g1.p3.h
  await p.keyboard.press('ArrowUp')
  await p.keyboard.press('ArrowUp')
  ok('S3 ArrowUp x2 on the stacked divider grows pane 3 by 32 px', await until(p, (h) => Math.abs(document.querySelector('.spool-shell > .topic').getBoundingClientRect().height - (h + 32)) <= 1, h0), { h0, h1: (await geo(p)).p3.h })
  const back = await toggle(p, 'side')
  ok('S1 #feedback: switched -> side again', isSide(back), back)
  await toggle(p, 'stacked')

  /* S2: Issues, a second view: #feedback's stacked switch is not Issues' */
  await p.evaluate(() => document.querySelector('#__nuxt').__vue_app__.config.globalProperties.$router.push('/issues'))
  must('on /issues', await until(p, () => location.pathname.endsWith('/issues')))
  await openTopic(p)
  await sideStackedSide(p, 'S2 Issues', false)
  const back2 = await toggle(p, 'side')
  ok('S2 Issues: switched -> side again', isSide(back2), back2)
  const stored = await p.evaluate(() => JSON.parse(localStorage.getItem('spool.pane-arrange') || '{}'))
  ok('S2 the switches are per view: channel stacked, issues side', stored.views?.channel === 'stacked' && stored.views?.issues === 'side', stored)

  /* O1..O4 (SPL-8867): the stack order */
  await stackOrderCases(p, srv.base)

  /* B1..B6 (SPL-8990): the blurred section, the divider's colour */
  await blurCases(p, srv.base)

  /* D1: the Settings default applies after a reload, in a view never switched */
  await p.evaluate(() => localStorage.removeItem('spool.pane-arrange'))
  await signIn(p, srv.base, '/issues', { pane_arrangement: 'stacked', ...LIST_TOP })
  await openTopic(p)
  const d1 = await geo(p)
  ok('D1 claim stacked, no switch, after reload: pane 3 below pane 2', isStacked(d1), d1)

  /* D2: Settings -> Behaviour, Beside: one PUT, every view follows */
  await p.evaluate(() => localStorage.setItem('spool.pane-arrange', JSON.stringify({ views: { channel: 'stacked' }, h: {} })))
  await nav(p, srv.base + '/settings/behaviour')
  must('the Topic pane position radio is there', await until(p, () => Boolean(document.querySelector('[data-test=pane_arrangement-side]'))))
  ok('D2 the radio shows the claim (Below)', await p.$eval('[data-test=pane_arrangement-stacked]', (el) => el.checked))
  const before = account.puts.length
  await p.click('[data-test=pane_arrangement-side]')
  ok('D2 one PUT {pane_arrangement: side}', await until(p, () => document.querySelector('[data-test=pane_arrangement-side]').checked) &&
    account.puts.length === before + 1 && account.puts[before]?.pane_arrangement === 'side' && Object.keys(account.puts[before]).length === 1, account.puts.slice(before))
  /* the radio turns checked with the claim, before the save resolves and
     clears the switches: wait for the clear, then read both (SPL-8990: the
     gate read the store in that gap, n=2 of 2 on a loaded box) */
  await until(p, () => Object.keys(JSON.parse(localStorage.getItem('spool.pane-arrange') || '{}').views || {}).length === 0)
  const after = await p.evaluate(() => ({
    claim: document.querySelector('#__nuxt').__vue_app__.config.globalProperties.$pinia._s.get('session').claims?.pane_arrangement,
    store: JSON.parse(localStorage.getItem('spool.pane-arrange') || '{}'),
  }))
  ok('D2 the claim follows and the per-view switches are cleared', after.claim === 'side' && Object.keys(after.store.views || {}).length === 0, after)

  /* P1: the phone ignores the arrangement */
  await p.setViewport({ width: 390, height: 844 })
  await p.evaluate(() => localStorage.setItem('spool.pane-arrange', JSON.stringify({ views: { channel: 'stacked' }, h: {} })))
  await nav(p, srv.base + '/channel/feedback')
  await p.evaluate((id) => document.querySelector('#__nuxt').__vue_app__.config.globalProperties.$pinia._s.get('topic').openTopic(id), TASK)
  must('P1 the phone shows the topic', await until(p, () => Boolean(document.querySelector('[data-test=topic-section]'))))
  const ph = await p.evaluate(() => ({ arr: document.querySelector('.spool-shell').getAttribute('data-pane-arrange'), sw: Boolean(document.querySelector('[data-test=pane-arrange-toggle]')) }))
  ok('P1 at 390 px: no data-pane-arrange, no switcher', ph.arr === null && !ph.sw, ph)
  ok('no page error', errors.length === 0, errors)
} catch (e) {
  ok(String(e && e.message || e), false)
} finally {
  await browser.close()
  await srv.stop()
}
const failed = results.filter((r) => !r.ok)
console.log(`\n${results.length - failed.length}/${results.length} passed`)
process.exit(failed.length ? 1 : 0)
