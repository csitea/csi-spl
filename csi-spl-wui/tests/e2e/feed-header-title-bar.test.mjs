// SPL-9801 (owner HUM-10, t1 88cf7e74, msg cb00cc4b: "In the messages, this
// should be the name of the agent or the person to whom one is messaging";
// msg 9a6c8314: "the channel title should have the same stripe and back button
// as the topic title in this view"): row 1 of FeedHeader.vue is one box in the
// colours of an open discussion's title. Real browser, mock tenant:
//
//   P (390 px, 7 themes; 360 px, light and dark) a conversation, a channel and
//     the lobby: the box, Back at rest, pressed and focused, and the line have
//     the computed look of an open discussion's, read in the same page; 1 mm
//     to 1 mm; Back 44 px; a channel's + 44 px and >= 3:1; row 2 under the box
//   D (1440, 1024 px) the same colours, no Back; the header is no taller, and
//     its words start no elsewhere, than a tag listing's, which has no box
//   C presence (on, off, busy, unavailable), the status words and the Archived
//     badge on the box, all 7 themes
//     (a computer's: on a phone the open discussion covers this header)
//   E (360 px) long names, a display name with its id in the tooltip, dir=rtl,
//     root font 20 px, the +'s keyboard ring, forced colours
//
//   BASE_URL=<generated mock bundle> [OUT=<dir>] [ONLY=<groups, e.g. PD>] node tests/e2e/feed-header-title-bar.test.mjs
import { createRequire } from 'node:module'
import { pathToFileURL } from 'node:url'
import { mkdirSync } from 'node:fs'
import { startServer } from './lib/server.mjs'
import { CHROME_LAUNCH_ARGS } from './lib/viewport.mjs'

const NAV = Number(process.env.NAV_TIMEOUT ?? 90000)
const OUT = process.env.OUT || ''
const MM = 96 / 25.4
const THEMES = ['dark', 'light', 'light-violet', 'light-green', 'light-yellow', 'light-orange', 'light-red']
const TOPIC = 'c8c8c8c8-c8c8-4c8c-8c8c-c8c8c8c8c8c8'
const GONE = 'c9c9c9c9-c9c9-4c9c-8c9c-c9c9c9c9c9c9'
const AGENT = 'CLE-11@box-desk'
const PAGES = { conversation: `/dm/${encodeURIComponent(AGENT)}`, channel: '/channel/alerts', lobby: '/lobby' }
const HEAD = '[data-test=feed-header]'
const BAR = `${HEAD} [data-test=feed-header-bar]`
const PLUS = '[data-test=feed-header-new-topic]'
const TALK = '[data-test=topic-section] .topic-head__bar'
const TITLE = '[data-test=topic-section] [data-test=topic-heading]'
if (OUT) mkdirSync(OUT, { recursive: true })

const results = []
const ok = (name, pass, ev) => {
  results.push(Boolean(pass))
  console.log(`  ${pass ? 'OK  ' : 'FAIL'} ${name}${pass || ev === undefined ? '' : ' ' + JSON.stringify(ev)}`)
}
const near = (a, b, tol = 1) => Number.isFinite(a) && Math.abs(a - b) <= tol
const same = (a, b) => Boolean(a && b) && JSON.stringify(a) === JSON.stringify(b)
const shot = (p, name) => (OUT ? p.screenshot({ path: `${OUT}/${name}.png` }) : null)
const frames = (p) => p.evaluate(() => new Promise((r) => requestAnimationFrame(() => requestAnimationFrame(() => r()))))
const root = async (p, fn, arg) => { await p.evaluate(fn, arg); await frames(p) }
const theme = (p, t) => root(p, (t) => document.documentElement.setAttribute('data-theme', t), t)

async function launch() {
  const require = createRequire(import.meta.url)
  const mod = await import(pathToFileURL(require.resolve('puppeteer-core')).href)
  return (mod.default ?? mod).launch({
    executablePath: process.env.CHROME_PATH || '/usr/bin/google-chrome',
    headless: true, defaultViewport: null, args: CHROME_LAUNCH_ARGS,
  })
}

const row = (n, more) => ({ msg_id: `d${n}d8d8d8-d8d8-4d8d-8d8d-d8d8d8d8d8d8`, ts: '2026-12-05T09:00:00Z', from: 'HUM-1', from_box: 'box-wui', kind: 'note', is_parent: 1, ...more })
const SEED = {
  'spool.mock.session': { hum: 'HUM-1', email: 'member@example.com', name: 'FirstName LastName', t: 't1' },
  'spool.mock.human-status': { 'HUM-2': { state: 'unavailable', note: 'On leave' }, 'HUM-3': { state: 'busy', note: 'In a meeting' } },
  'spool.mock.extra-messages': [
    row(1, { task_id: TOPIC, to: '@channel', channel: 'lobby', body: 'An open discussion' }),
    row(2, { task_id: GONE, to: 'CLE-11', to_box: 'box-desk', body: 'An archived discussion', archived_at: '2026-12-06T09:00:00Z', archived_by: 'HUM-1' }),
    /* a page opens a discussion it holds a row of */
    row(3, { task_id: GONE, to: 'CLE-11', to_box: 'box-desk', body: 'A line the page names the discussion by, much longer than the room it has beside the name of the agent in this header', is_parent: 0 }),
  ],
}
/** Signed in, no transitions; p.open(path) is a tap's route change. */
async function start(width) {
  const phone = width < 821
  const ctx = await browser.createBrowserContext()
  const p = await ctx.newPage()
  p.setDefaultNavigationTimeout(NAV)
  await p.setViewport({ width, height: phone ? 844 : 900, isMobile: phone, hasTouch: phone, deviceScaleFactor: 1 })
  await p.evaluateOnNewDocument((seed) => {
    try { for (const [k, v] of Object.entries(seed)) localStorage.setItem(k, JSON.stringify(v)) } catch { /* about:blank */ }
  }, SEED)
  await p.goto(`${srv.base}/lobby`, { waitUntil: 'load' })
  await p.waitForSelector(HEAD, { visible: true, timeout: NAV })
  await p.addStyleTag({ content: '*, *::before { transition: none !important; animation: none !important; }' })
  const push = (to) => p.evaluate((to) => document.querySelector('#__nuxt').__vue_app__.config.globalProperties.$router.push(to).then(() => {}), to)
  p.open = async (to, sel = HEAD) => { await push(to); await p.waitForSelector(sel, { visible: true, timeout: 15000 }); await frames(p) }
  /* a conversation's title is its peer's, not the last page's */
  p.dm = async (id) => {
    await p.open(`/dm/${encodeURIComponent(id)}`)
    await p.waitForFunction((id) => document.querySelector('.feed-header__title')?.title === id, { timeout: 5000 }, id)
    await frames(p)
  }
  /* the mock reads no display names: the names the app holds */
  p.names = (names) => p.evaluate((names) => { document.querySelector('#__nuxt').__vue_app__.$nuxt.payload.state['$sspool.human-names'] = names }, names)
  /* the discussion open beside its conversation; on a phone it covers this header */
  p.archived = async () => { await p.dm(AGENT); await p.open(`/dm/${encodeURIComponent(AGENT)}?topic=${GONE}`, '[data-test=feed-header-archived]') }
  p.done = () => ctx.close()
  return p
}

/** The computed look of a box: its colours, Back's button and the line. */
const look = (p, sel) => p.evaluate((sel) => {
  const pick = (e, props, pseudo) => { const c = e && getComputedStyle(e, pseudo); return c ? Object.fromEntries(props.map((k) => [k, c[k]])) : null }
  const bar = document.querySelector(sel)
  const back = bar?.querySelector('.mobile-back')
  return {
    bar: pick(bar, ['display', 'alignItems', 'backgroundColor', 'borderRadius']),
    back: pick(back, ['width', 'height', 'backgroundColor', 'borderColor', 'order']),
    glyph: pick(back?.querySelector('svg'), ['width', 'height', 'padding', 'border', 'borderRadius', 'backgroundColor', 'color', 'scale']),
    line: pick(bar, ['content', 'height', 'marginInline', 'borderInlineStart'], '::before'),
  }
}, sel)
/** Back held down (left before the button is up, so no click), and its keyboard ring. */
async function states(p, sel) {
  const back = `${sel} .mobile-back`
  const b = await p.$eval(back, (e) => { const r = e.getBoundingClientRect(); return { x: r.left + r.width / 2, y: r.top + r.height / 2 } }).catch(() => null)
  if (!b) return null
  await p.mouse.move(b.x, b.y)
  await p.mouse.down()
  await frames(p)
  const pressed = (await look(p, sel)).glyph
  await p.mouse.move(b.x + 100, b.y + 300)
  await p.mouse.up()
  await p.keyboard.press('Shift')
  await p.focus(back)
  const ring = await p.$eval(back, (e) => { const c = getComputedStyle(e); return [c.outlineStyle, c.outlineWidth, c.outlineColor, c.outlineOffset, c.borderRadius] })
  await p.evaluate(() => document.activeElement?.blur())
  return { pressed, ring }
}
const fullLook = async (p, sel) => ({ ...(await look(p, sel)), ...(await states(p, sel)) })
const textColour = (p, sel) => p.$eval(sel, (e) => getComputedStyle(e).color).catch(() => null)

/** Boxes of the header, and how far the page scrolls sideways. */
const facts = (p) => p.evaluate((HEAD, BAR, PLUS) => {
  const box = (e) => { const r = e?.getBoundingClientRect(); return r && r.width ? { l: r.left, r: r.right, t: r.top, b: r.bottom, w: r.width, h: r.height } : null }
  const q = (s) => document.querySelector(s)
  const h = q(`${HEAD} .feed-header__title`)
  const plus = q(PLUS)
  const before = plus && getComputedStyle(plus, '::before')
  const title = document.createRange()
  title.selectNodeContents(h)
  return {
    vw: innerWidth, head: box(q(HEAD)), bar: box(q(BAR)), back: box(q(`${HEAD} .mobile-back`)), who: box(q(`${HEAD} .feed-header__who`)),
    title: box(h), words: box(title), status: box(q('[data-test=feed-header-status-text]')), dot: box(q('[data-test=feed-header-status]')),
    row2: box(q('[data-test=feed-header-row2]')), badge: box(q(`${HEAD} [data-test=archived-badge]`)),
    plus: box(plus), tap: before && before.content !== 'none' ? { w: parseFloat(before.width), h: parseFloat(before.height) } : null,
    noScroll: document.documentElement.scrollWidth <= innerWidth && q(HEAD).scrollWidth <= q(HEAD).clientWidth,
  }
}, HEAD, BAR, PLUS)
const inside = (a, b) => Boolean(a && b) && a.l >= b.l - 0.5 && a.r <= b.r + 0.5 && a.t >= b.t - 0.5 && a.b <= b.b + 0.5

/** WCAG contrasts on the box, painted by the browser: color-mix and all. */
const contrasts = (p) => p.evaluate((BAR, PLUS) => {
  const ctx = Object.assign(document.createElement('canvas'), { width: 1, height: 1 }).getContext('2d', { willReadFrequently: true })
  const lum = (c) => {
    ctx.clearRect(0, 0, 1, 1); ctx.fillStyle = '#000'; ctx.fillStyle = c; ctx.fillRect(0, 0, 1, 1)
    const [r, g, b] = [...ctx.getImageData(0, 0, 1, 1).data].map((v) => { const s = v / 255; return s <= 0.04045 ? s / 12.92 : ((s + 0.055) / 1.055) ** 2.4 })
    return 0.2126 * r + 0.7152 * g + 0.0722 * b
  }
  const cr = (a, b) => { const [x, y] = [lum(a), lum(b)].sort((m, n) => n - m); return Math.round((x + 0.05) / (y + 0.05) * 100) / 100 }
  const css = (s) => { const e = document.querySelector(s); return e && getComputedStyle(e) }
  const bar = css(BAR).backgroundColor
  const dot = css('[data-test=feed-header-status]')
  /* the shadow's colours, the innermost first: rim, or rim, ring, rim */
  const rings = dot ? dot.boxShadow.match(/(?:rgba?|color|oklab)\([^)]*\)/g) || [] : []
  const text = (s) => { const c = css(s); return c && cr(c.color, bar) }
  const plus = css(PLUS)
  return {
    title: text(`${BAR} .feed-header__title`), status: text('[data-test=feed-header-status-text]'), badge: text(`${BAR} .archived-badge`), topic: text(`${BAR} .feed-header__topic-title`),
    dot: dot && rings.length ? [cr(dot.backgroundColor, rings[0]), ...rings.slice(1).map((c, i) => cr(c, rings[i])), cr(rings.at(-1), bar)] : null, rings: rings.length,
    plus: plus && { edge: cr(plus.borderTopColor, bar), glyph: cr(plus.color, plus.backgroundColor) },
  }
}, BAR, PLUS)

const oneBox = (s) => s.bar && s.back && near(s.bar.l, MM) && near(s.vw - s.bar.r, MM) && s.back.w >= 43.5 && s.back.h >= 43.5 && near(s.back.l, s.bar.l) && inside(s.title, s.bar) && s.title.l > s.back.r

async function phone(width) {
  const themes = width === 390 ? THEMES : ['light', 'dark']
  const p = await start(width)
  await p.open(`/lobby?topic=${TOPIC}`, TITLE)
  const talk = {}
  for (const t of themes) { await theme(p, t); talk[t] = { box: await fullLook(p, TALK), text: await textColour(p, TITLE) } }
  for (const [name, path] of Object.entries(PAGES)) {
    await p.open(path)
    const s = await facts(p)
    ok(`P ${width} ${name}: one box, 1 mm to 1 mm, Back 44 px at its start, then the name; one line is 44 px high`, oneBox(s) && near(s.bar.h, 44), s)
    ok(`P ${width} ${name}: row 2 under the box, no sideways scroll`, s.bar && s.row2.t >= s.bar.b - 0.5 && s.noScroll, s)
    if (name === 'conversation') ok(`P ${width} conversation: the presence dot and the status words are in the box, the words under the name`, inside(s.dot, s.bar) && inside(s.status, s.bar) && s.status.t >= s.title.b - 1, s)
    if (name === 'channel') ok(`P ${width} channel: the + in the box, its tap box 44 px`, inside(s.plus, s.bar) && s.tap?.w >= 43.5 && s.tap?.h >= 43.5, s)
    for (const t of themes) {
      await theme(p, t)
      const mine = { box: await fullLook(p, BAR), text: await textColour(p, `${HEAD} .feed-header__title`) }
      ok(`P ${width} ${name} ${t}: the box, the name, Back (rest, pressed, focused) and the line look as an open discussion's`, talk[t].box.pressed && same(mine, talk[t]), { mine, talk: talk[t] })
      if (['light', 'dark'].includes(t)) await shot(p, `${name}-${width}-${t}`)
    }
  }
  await p.done()
}

async function computer(width) {
  const p = await start(width)
  await p.open(`/lobby?topic=${TOPIC}`, TITLE)
  const talk = {}
  for (const t of THEMES) { await theme(p, t); talk[t] = [await textColour(p, TITLE), await p.$eval(TITLE, (e) => getComputedStyle(e).backgroundColor)] }
  await p.open('/tag/billing')
  const plain = await facts(p)
  const plainBar = (await look(p, BAR)).bar
  ok(`D ${width} tag listing: its row has no box`, plainBar?.display === 'contents', plainBar)
  for (const [name, path] of Object.entries(PAGES)) {
    await p.open(path)
    const s = await facts(p)
    const start = name === 'channel' ? s.words : s.dot
    ok(`D ${width} ${name}: no Back; no taller than the header without the box; the row starts where it did`, s.bar && !s.back && s.head.h <= plain.head.h + 0.5 && near(start.l, plain.words.l) && s.row2.t >= s.bar.b && inside(s.bar, s.head) && s.noScroll, { s, plain })
    for (const t of THEMES) {
      await theme(p, t)
      const mine = [await textColour(p, `${HEAD} .feed-header__title`), (await look(p, BAR)).bar?.backgroundColor]
      ok(`D ${width} ${name} ${t}: the colours of an open discussion's title`, same(mine, talk[t]), { mine, talk: talk[t] })
      if (['light', 'dark'].includes(t)) await shot(p, `${name}-${width}-${t}`)
    }
  }
  await p.done()
}

async function colours(width) {
  const p = await start(width)
  const seen = { on: AGENT, off: 'HUM-12@box-wui', busy: 'HUM-3@box-wui', unavailable: 'HUM-2@box-wui' }
  for (const [state, peer] of Object.entries(seen)) {
    await p.dm(peer)
    const is = await p.$eval('[data-test=feed-header-status]', (e) => ({ on: e.classList.contains('on'), ring: e.dataset.status || '' }))
    ok(`C ${width} ${state}: the dot says so`, state === 'on' ? is.on : !is.on && is.ring === (state === 'off' ? '' : state), is)
    for (const t of THEMES) {
      await theme(p, t)
      const c = await contrasts(p)
      ok(`C ${width} ${state} ${t}: the dot, its ring and its rim are each >= 3:1 on the next; the status words read as well as the name`, c.dot && c.rings === (['on', 'off'].includes(state) ? 1 : 3) && c.dot.every((n) => n >= 3) && c.status === c.title && c.title >= (t === 'light' ? 3 : 4.5), c)
      if (t === 'light-violet') await shot(p, `presence-${state}-${width}`)
    }
  }
  if (width > 820) {
    await p.archived()
    for (const t of THEMES) {
      await theme(p, t)
      const c = await contrasts(p)
      ok(`C ${width} archived ${t}: the badge and the discussion's title read as well as the name`, c.badge && c.badge === c.title && c.topic === c.title, c)
    }
    const s = await facts(p)
    ok(`C ${width} archived: the badge whole in the box, after the name and its words`, inside(s.badge, s.bar) && inside(s.title, s.bar) && s.badge.l > s.status.r && s.noScroll, s)
    await shot(p, `conversation-archived-${width}`)
  }
  await p.open(PAGES.channel)
  for (const t of THEMES) {
    await theme(p, t)
    const c = await contrasts(p)
    ok(`C ${width} + ${t}: its edge on the box and its sign are >= 3:1`, c.plus?.edge >= 3 && c.plus?.glyph >= 3, c)
  }
  await p.done()
}

async function edges() {
  const p = await start(360)
  const holds = async (tag) => { const s = await facts(p); ok(`E ${tag}: one box round it all, row 2 under it, no sideways scroll`, oneBox(s) && inside(s.who, s.bar) && s.row2.t >= s.bar.b - 0.5 && s.noScroll, s); return s }
  await p.open(`/channel/${'a-long-channel-name-'.repeat(4)}end`)
  const long = await holds('a long channel name')
  ok('E a long channel name: the + beside it, inside the box', inside(long.plus, long.bar) && long.plus.l >= long.title.r, long)
  await shot(p, 'channel-360-long')
  await p.dm(AGENT)
  await root(p, () => { document.querySelector('.feed-header__title').textContent = 'an-agent-with-a-very-long-id-0123456789@and-its-box-with-a-long-name-too' })
  await holds('a long name with its box')
  await shot(p, 'conversation-360-long')
  await p.names({ 'HUM-2': 'FirstName LastName' })
  await p.dm('HUM-2@box-wui')
  const name = await p.$eval('.feed-header__title', (e) => [e.textContent.trim(), e.title])
  ok('E a person: the display name, the id in the tooltip', name[0] === 'FirstName LastName' && name[1] === 'HUM-2@box-wui', name)
  await holds('a person who is away')
  await p.open(PAGES.channel)
  await root(p, () => { document.documentElement.dir = 'rtl' })
  const r = await facts(p)
  ok('E dir=rtl: Back at the right end, the name left of it, then the +', r.bar && r.back && near(r.back.r, r.bar.r) && r.title.r < r.back.l && r.plus.r <= r.title.l && near(r.bar.l, MM, 1.5) && near(r.vw - r.bar.r, MM, 1.5) && r.row2.t >= r.bar.b - 0.5, r)
  await shot(p, 'channel-360-rtl')
  await root(p, () => { document.documentElement.dir = 'ltr'; document.documentElement.style.fontSize = '20px' })
  await holds('root font 20 px')
  await root(p, () => { document.documentElement.style.fontSize = '' })
  await p.keyboard.press('Shift')
  await p.focus(PLUS)
  const ring = await p.$eval(PLUS, (e) => { const c = getComputedStyle(e); return [c.outlineStyle, c.outlineColor, getComputedStyle(e.closest('[data-test=feed-header-bar]')).color] })
  ok("E the +'s keyboard ring is drawn in the text's colour", ring[0] === 'solid' && ring[1] === ring[2], ring)
  await p.dm(AGENT)
  const cdp = await p.createCDPSession()
  await cdp.send('Emulation.setEmulatedMedia', { features: [{ name: 'forced-colors', value: 'active' }] })
  await frames(p)
  const f = await p.evaluate((BAR) => {
    const c = (s, x) => getComputedStyle(document.querySelector(s), x)
    return { on: matchMedia('(forced-colors: active)').matches, title: c('.feed-header__title').color, bg: c(BAR).backgroundColor, line: c(BAR, '::before').borderInlineStartWidth, dot: c('[data-test=feed-header-status]').backgroundColor, rim: c('[data-test=feed-header-status]').boxShadow }
  }, BAR)
  ok('E forced colours: the name, the line and the dot are drawn', f.on && f.title !== f.bg && f.line === '1px' && f.dot !== f.bg && f.rim !== 'none', f)
  await shot(p, 'conversation-360-forced')
  await p.done()
}

const srv = await startServer()
const browser = await launch()
try {
  const groups = {
    P: [() => phone(360), () => phone(390)],
    D: [() => computer(1440), () => computer(1024)],
    C: [() => colours(390), () => colours(1440), () => colours(1024)],
    E: [edges],
  }
  for (const [k, runs] of Object.entries(groups)) {
    if (process.env.ONLY && !process.env.ONLY.includes(k)) continue
    for (const run of runs) await run().catch((e) => ok(`${k} ends without an error`, false, String(e?.stack || e).slice(0, 400)))
  }
} finally {
  await browser.close()
  await srv.stop()
}
const passed = results.filter(Boolean).length
console.log(`\nfeed-header-title-bar: ${passed}/${results.length} passed`)
process.exit(passed === results.length && passed ? 0 : 1)
