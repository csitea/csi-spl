// SPL-9331 / SPL-9540 (owner HUM-10, t1 96cccb6b): the open discussion's
// title. Msgs 587cbf7b, 49555bc5, 82ee21f2, e9774173, 12250a1a, f7279fac,
// 3948f4f5, 0850da09. Real browser, mock tenant:
//
//   R (360, 390, 430 px) three rows: the issues band (the issues' line, then
//     pause and Archive at the right end, the last 2 mm from the screen edge),
//     the title's bar from 1 mm to 1 mm with Back inside it at its left
//     edge (SPL-9713, msg f7fde9cb), the buttons (prio at the left edge, +T,
//     the three height cells at the right end) on one 44 px line;
//     the DOM order is the drawn order; no sideways scroll. SPL-9683 (msg
//     977b4350, 6d307d4f): the prio label to
//     the prio box 2 mm, the box to +T 3 mm (1 px tolerance). The same with no
//     linked issue (pause and Archive do not move), archived, paused, and with
//     the tags open (the title and the buttons do not move)
//   G (320, 360, 390, 430 px; root font 16, 18, 20 px) the same gaps and bar,
//     the row still one line with the height cells at its right end, no
//     sideways scroll, the title 2 lines at most; screenshots at 360 / 18 px
//     light and dark
//   L (390, 1440 px) a long title is exactly 2 lines, its title attribute
//     holds it all, a tap or click shows it whole, the next cuts it
//   C (390, 1440 px, light and dark) the title's background and text are the
//     unread badge's, and an #issues title's link has the badge's text colour,
//     hovered and focused too
//   W (1440, 1024 px, both panes; SPL-9685, msgs 44f9496c, 7b87d32b) a
//     computer's three rows: the issues' line, then pause, 3 mm, Archive, the
//     last at the row's right end; the title and the close X; prio, 3 mm, +T,
//     the pane buttons and height cells at the right end; light and dark
//   E (1440 px) the same with newest
//     last and the Windows X, a 380 px pane, the pane below the list, the
//     issues opened, paused, archived, no right to archive
//   H (360, 390 px, both panes; SPL-9713, msg abcb5e00) a real swipe down the
//     replies: the pause / Archive row and the buttons row take no height, the
//     bar with Back stays; a swipe back: all are where they were; a row
//     holding the focus stays; a list too short to stay scrollable hides
//     nothing for good; paused, archived, the title whole
//   K (390 px, both panes) a tap on Back leaves the discussion, the title is
//     not opened by it; the title still opens on its own tap; dir=rtl mirrors
//   B (360 px, each of the 7 themes), P (320 and 820 px, light and dark; the
//     wait pane) both panes, a title of 1 and of 2 lines (SPL-9727, msgs
//     91cd73f6, 857fabc0, 094b1de9): Back is a filled round button, neither
//     the title's white nor the bar's colour, a thin line between it and the
//     title; its edge on the bar and its arrow are 3:1 or more; pressed and
//     keyboard-focused it is drawn differently; its 44 px take the tap to
//     the corners; the bar is no higher than the title or 44 px; the same
//     button in the wait pane; forced colours keep edge, arrow and line
//   F (390, 1440 px) from the first painted title nothing in the header moves while
//     its lazy parts mount
//
//   BASE_URL=<generated mock bundle> [OUT=<dir>] [ONLY=<groups, e.g. WE>] node tests/e2e/open-topic-title-rows.test.mjs
import { createRequire } from 'node:module'
import { pathToFileURL } from 'node:url'
import { mkdirSync } from 'node:fs'
import { startServer } from './lib/server.mjs'
import { CHROME_LAUNCH_ARGS } from './lib/viewport.mjs'

const NAV = Number(process.env.NAV_TIMEOUT ?? 90000)
const OUT = process.env.OUT || ''
const MM = 96 / 25.4
const WITH_ISSUE = 'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb' // SPL-1 links it
const NO_ISSUE = 'abababab-abab-4bab-8bab-abababababab'
const LONG = 'c7c7c7c7-c7c7-4c7c-8c7c-c7c7c7c7c7c7' // no linked issue
const ISSUE_TASK = '00000000-0000-4000-8000-000000000002'
const TITLE = 'Comprehensive mobile workspace arrangement: moving priority dropdowns, compacting pause controls and keeping headers under one quarter of the phone viewport height'
const CLAIMS = { hum: 'HUM-1', email: 'member@example.com', name: 'FirstName LastName', t: 't1' }
const SEC = '[data-test=topic-section]'
if (OUT) mkdirSync(OUT, { recursive: true })

const results = []
const ok = (name, pass, ev) => {
  results.push({ name, ok: Boolean(pass) })
  console.log(`  ${pass ? 'OK  ' : 'FAIL'} ${name}${pass || ev === undefined ? '' : ' ' + JSON.stringify(ev)}`)
}
const near = (a, b, tol = 1) => Number.isFinite(a) && Math.abs(a - b) <= tol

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
const has = (p, sel) => p.waitForSelector(`${SEC} ${sel}`, { timeout: 15000 }).then(() => true, () => false)

/** The shell signed in, then `to` pushed: a topic's pane open with its header's lazy parts in. */
async function open(browser, width, to, { archived = '', paused = null, theme = '', claims = {}, policy = 'everyone' } = {}) {
  const phone = width < 821
  const ctx = await browser.createBrowserContext()
  const p = await ctx.newPage()
  p.setDefaultNavigationTimeout(NAV)
  await p.setViewport({ width, height: phone ? 844 : 900, isMobile: phone, hasTouch: phone, deviceScaleFactor: 1 })
  const row = { msg_id: 'd7d7d7d7-d7d7-4d7d-8d7d-d7d7d7d7d7d7', task_id: LONG, ts: '2026-12-05T09:00:00Z', from: 'HUM-1', from_box: 'box-wui', to: '@channel', kind: 'note', body: TITLE, channel: 'lobby', is_parent: 1, ...(archived ? { archived_at: archived } : {}) }
  await p.evaluateOnNewDocument((claims, extra, paused, theme, policy) => {
    try {
      localStorage.setItem('spool.mock.session', JSON.stringify(claims))
      localStorage.setItem('spool.mock.archive_policy', policy)
      localStorage.setItem('spool.mock.role', 'developer')
      localStorage.setItem('spool.mock.issues-seed', '1')
      localStorage.setItem('spool.mock.extra-messages', extra)
      if (paused) localStorage.setItem('spool.mock.paused-topics', paused)
      if (theme) localStorage.setItem('spool-theme', theme)
    } catch { /* about:blank */ }
  }, { ...CLAIMS, ...claims }, JSON.stringify([row]), paused && JSON.stringify(paused), theme, policy)
  await p.goto(`${srv.base}/`, { waitUntil: 'load' })
  await p.waitForSelector('[data-testid=sidebar-rail]', { timeout: NAV })
  p.push = (to) => p.evaluate((to) => document.querySelector('#__nuxt').__vue_app__.config.globalProperties.$router.push(to).then(() => {}), to)
  p.done = () => ctx.close()
  if (theme) await p.evaluate((t) => document.documentElement.setAttribute('data-theme', t), theme)
  if (to) {
    await p.push(to)
    await ready(p)
  }
  return p
}
async function ready(p) {
  await has(p, '[data-testid=topic-priority-select]')
  await has(p, '[data-testid=card-clip-control]')
  /* the level-3 panel slides in: its place is final once the animation is over */
  await p.waitForFunction((sec) => document.querySelector(sec)?.getAnimations().length === 0, { timeout: 5000 }, SEC).catch(() => {})
}
const shot = (p, name) => (OUT ? p.screenshot({ path: `${OUT}/${name}.png` }) : null)

/** Every header part's box, the pane's facts and the controls' DOM order. */
const read = (p) => p.evaluate((sec) => {
  const head = document.querySelector(`${sec} > header`)
  const box = (sel) => {
    const e = head?.querySelector(sel)
    const r = e?.getBoundingClientRect()
    return r && r.width > 0 && r.height > 0 ? { l: r.left, r: r.right, t: r.top, b: r.bottom, w: r.width, h: r.height, cy: (r.top + r.bottom) / 2 } : null
  }
  const parts = {
    issues: '[data-test=topic-issue-chips-toggle]', pause: '[data-testid=topic-pause-btn]', archive: '[data-testid=topic-archive-btn]',
    pausedBadge: '[data-testid=paused-badge]', archivedBadge: '[data-test=archived-badge]', title: '[data-test=topic-heading]',
    band: '[data-test=topic-band]', bar: '.topic-head__bar', back: '[data-testid=mobile-back]', label: '[data-testid=topic-priority] .topic-prio__label', prio: '[data-testid=topic-priority-select]', add: '[data-testid=topic-tag-add-btn]',
    clip: '[data-testid=card-clip-control]', row: '[data-test=topic-head-row2]', tags: '[data-testid=topic-tags-bar]',
  }
  const out = { vw: innerWidth, noScroll: document.documentElement.scrollWidth <= innerWidth }
  for (const [k, sel] of Object.entries(parts)) out[k] = box(sel)
  const all = [...(head?.querySelectorAll('*') ?? [])]
  const css = (sel) => { const e = head?.querySelector(sel); return e ? getComputedStyle(e) : {} }
  const disc = css(`${parts.back} > svg`)
  out.disc = box(`${parts.back} > svg`)
  out.paint = { bar: css(parts.bar).backgroundColor, title: css(parts.title).backgroundColor, titleFg: css(parts.title).color, disc: disc.backgroundColor, arrow: disc.color, edge: disc.borderTopColor, discRound: disc.borderTopLeftRadius, round: css(parts.bar).borderTopLeftRadius }
  const line = head?.querySelector(parts.bar) ? getComputedStyle(head.querySelector(parts.bar), '::before') : {}
  out.line = { content: line.content, h: parseFloat(line.height), w: parseFloat(line.borderInlineStartWidth), style: line.borderInlineStartStyle, color: line.borderInlineStartColor, before: parseFloat(line.marginInlineStart), after: parseFloat(line.marginInlineEnd) }
  out.order = ['issues', 'pause', 'archive', 'back', 'title', 'prio', 'add', 'clip'].filter((k) => out[k])
  out.inOrder = out.order.every((k, i) => !i || all.indexOf(head.querySelector(parts[out.order[i - 1]])) < all.indexOf(head.querySelector(parts[k])))
  return out
}, SEC)

function rowsHold(tag, s, last) {
  const end = last === 'archivedBadge' ? s.archivedBadge : s.archive
  ok(`${tag}: the band's last control ends 2 mm from the screen edge`, end && near(s.vw - end.r, 2 * MM), { end, vw: s.vw })
  ok(`${tag}: the title's bar is alone under the band, 1 mm to 1 mm`, s.bar && end && near(s.bar.l, MM) && near(s.vw - s.bar.r, MM) && s.bar.t >= end.b - 1, { bar: s.bar, end })
  barHolds(tag, s)
  const line = [s.prio, s.add, s.clip].filter(Boolean)
  ok(`${tag}: prio${s.add ? ', +T' : ''} and the height cells are one line under the bar, left to right`,
    s.prio && s.clip && s.bar && line.every((b, i) => near(b.cy, s.prio.cy, 2) && (!i || b.l >= line[i - 1].r - 0.5)) && s.prio.t >= s.bar.b - 1, { line, bar: s.bar })
  ok(`${tag}: prio is a 44 px target, the cells end the row`, s.prio?.h >= 43.5 && s.vw - s.clip.r <= 12, { prio: s.prio, clip: s.clip })
  gapsHold(tag, s)
  ok(`${tag}: keyboard order is the drawn order; no sideways scroll`, s.inOrder && s.noScroll, { order: s.order })
}

/* SPL-9713 (owner HUM-10, t1 96cccb6b msg f7fde9cb, verbatim in spec 150):
   Back inside the bar at its start edge, the title right of it; SPL-9727: a round tinted button, then a thin line */
function barHolds(tag, s, rtl = false) {
  const { bar: b, back: k, title: h, paint: c } = s
  ok(`${tag}: Back is in the title's bar at its ${rtl ? 'right' : 'left'} edge, 44 px, centred, the title beside it`,
    b && k && h && k.t >= b.t - 0.5 && k.b <= b.b + 0.5 && near(k.cy, b.cy) && k.w >= 43.5 && k.h >= 43.5 && (rtl ? near(k.r, b.r) && h.r <= k.l + 0.5 && near(h.l, b.l) : near(k.l, b.l) && h.l >= k.r - 0.5 && near(h.r, b.r)), { b, k, h })
  ok(`${tag}: the bar is one band with round ends; Back is a filled round button, its fill neither the title's text colour nor the bar's`, c.bar === c.title && parseFloat(c.round) > 0 && discHolds(s), { c, disc: s.disc })
  lineHolds(tag, s, rtl)
}
/** The drawn circle: its edge the title's text colour, its fill between that and the bar's, with room of the bar on every side. */
function discHolds({ paint: c, disc: d, back: k }) {
  return d && tinted(c.disc, c.titleFg, c.bar) && c.edge === c.titleFg && c.discRound === '50%' && near(d.w, d.h, 0.1) && d.w >= 30 &&
    near(d.cy, k.cy, 0.6) && near(d.l + d.r, k.l + k.r) && d.t - k.t >= 2 && k.b - d.b >= 2 && d.l - k.l >= 2 && k.r - d.r >= 2
}
/** Seen beside the text's colour it is another one (1.1:1 or more), and nowhere near the bar's (2:1 or more). */
const tinted = (fill, text, bar) => ratio(fill, text) >= 1.1 && ratio(fill, bar) >= 2
/** SPL-9727 (msg 094b1de9: "one small vertical bar"): Back is at the bar's start and the title at its end
    (barHolds), so what lies between them is the line and its room, and nothing else. */
function lineHolds(tag, { bar: b, back: k, title: h, disc: d, line: l, paint: c }, rtl = false) {
  const gap = rtl ? k.l - h.r : h.l - k.r
  ok(`${tag}: a thin line stands between Back and the title, with room, no higher than the button, at most 5 px of the title's width`,
    l.content === '""' && l.style === 'solid' && l.w === 1 && l.before > 0 && l.after > 0 && near(gap, l.before + l.w + l.after, 0.1) && gap <= 5 &&
    l.h <= d.h && l.h >= d.h * 0.7 && l.h < b.h && ratio(l.color, c.bar) >= 1.5, { gap, l, disc: d.h, bar: c.bar })
}

/* SPL-9683 (owner HUM-10, t1 96cccb6b msg 977b4350; msg 6d307d4f: "the space between the +T and the draw box should be 3 mm.");
   SPL-9713: Back left this row, the label starts it (the row's own 4 px in from the bar's edge) */
function gapsHold(tag, s) {
  ok(`${tag}: the prio label starts the row at the left edge`, s.label && near(s.label.l, MM + 4), { label: s.label })
  ok(`${tag}: the prio box starts 2 mm after the label`, s.label && s.prio && near(s.prio.l - s.label.r, 2 * MM), { label: s.label, prio: s.prio })
  if (s.add) ok(`${tag}: +T starts 3 mm after the prio box`, near(s.add.l - s.prio.r, 3 * MM), { prio: s.prio, add: s.add })
}

/* G: the gaps and the one row at each phone width and root font */
async function fontRows(width, px, theme = '') {
  const p = await open(browser, width, `/lobby?topic=${LONG}`, { theme })
  await has(p, '[data-testid=topic-tag-add-btn]')
  await p.evaluate((px) => { document.documentElement.style.fontSize = `${px}px` }, px)
  await frames(p, 3)
  const s = await read(p)
  const tag = `G ${width} ${px}px${theme ? ' ' + theme : ''}`
  if (theme) await shot(p, `gaps-${width}-${px}-${theme}`)
  gapsHold(tag, s)
  barHolds(tag, s)
  const line = [s.label, s.prio, s.add, s.clip]
  ok(`${tag}: prio, +T and the height cells are one row, the cells at its right end; no sideways scroll`,
    line.every((b) => b && near(b.cy, s.prio.cy, 2)) && line.every((b, i) => !i || b.l >= line[i - 1].r - 0.5) && s.vw - s.clip.r <= 12 && s.noScroll, { line, vw: s.vw, noScroll: s.noScroll })
  const tf = await titleFacts(p)
  ok(`${tag}: the title is 2 lines at most`, tf.lines <= 2, tf)
  await p.done()
}

/** The mock's channel pane does not read the opening card, which decides who may pause: pin it, as a card click does. */
async function pinCard(p, id = WITH_ISSUE) {
  if (id === WITH_ISSUE) await has(p, '[data-test=topic-issue-chips-toggle]')
  await has(p, '[data-testid=topic-priority-select]')
  await p.evaluate((id) => {
    const s = document.querySelector('#__nuxt').__vue_app__.config.globalProperties.$pinia._s.get('topic')
    s.rootMsg = s.messages.find((m) => m.is_parent && m.task_id === id) || { ...s.messages[0], from: 'HUM-1', is_parent: 1 }
  }, id)
  await has(p, '[data-testid=topic-pause-btn]')
  await has(p, '[data-testid=topic-tag-add-btn]')
}

/** SPL-9685: every part of a computer's head, wherever in the pane it is drawn. */
const desk = (p) => p.evaluate((sec) => {
  const pane = document.querySelector(sec)
  const box = (sel) => {
    const e = [...(pane?.querySelectorAll(sel) ?? [])].find((e) => e.getClientRects().length)
    const r = e?.getBoundingClientRect()
    return r ? { l: r.left, r: r.right, t: r.top, b: r.bottom, cy: (r.top + r.bottom) / 2 } : null
  }
  const band = ':is(.topic-band, header)'
  return {
    noScroll: document.documentElement.scrollWidth <= innerWidth, pr: pane?.getBoundingClientRect().right,
    band: box('.topic-band'), issues: box('[data-test=topic-issue-chips-toggle]'), chip: box('[data-test=topic-issue-chip]'),
    pause: box(`${band} [data-testid=topic-pause-btn]`) || box(`${band} [data-testid=paused-badge]`), archive: box(`${band} [data-testid=topic-archive-btn]`) || box(`${band} [data-test=archived-badge]`),
    title: box('[data-test=topic-heading]'), x: box('header .topic-close'), bar: box('.topic-head__bar'), prio: box('[data-testid=topic-priority-select]'), add: box('[data-testid=topic-tag-add-btn]'),
    arrange: box('[data-test=pane-arrange-toggle]'), clip: box('[data-testid=card-clip-control]'), feed: box('.feed-body'),
    cut: [...(pane?.querySelectorAll('.topic-band :is(.topic-pause__label, .topic-archive__label)') ?? [])].some((e) => e.getClientRects().length && e.scrollWidth > e.clientWidth + 1),
  }
}, SEC)
/** W: the three rows. win = the X at the end; last = newest last (the title pinned at the pane's bottom). */
function deskHold(tag, s, { win = false, last = false } = {}) {
  const row = [s.issues, s.pause, s.archive].filter(Boolean)
  const line = (b) => b && b.cy >= s.band.t && b.cy <= s.band.t + (last ? 46 : 32)
  ok(`${tag}: pause, 3 mm, Archive on the issues row, in that order`, s.band && s.pause && s.archive && row.every((b, i) => line(b) && (!i || b.l >= row[i - 1].r - 0.5)) && near(s.archive.l - s.pause.r, 3 * MM), s)
  const end = s.pr - 14
  ok(`${tag}: Archive is the last, at the row's right end${win && last ? ', 3 mm before the corner X' : ''}`, s.archive && near(s.archive.r, win && last ? s.x.l - 3 * MM : end), { archive: s.archive, x: s.x, end })
  /* SPL-9804: the X is in the title's bar; newest last leaves it in the pane's top corner */
  const inBar = (b) => b && b.l >= s.bar.l && b.r <= s.bar.r && b.t >= s.bar.t && b.b <= s.bar.b
  ok(`${tag}: the title row has the title${last ? ', the X stands on the issues row' : ' and the X in one bar'}`, s.title && s.x && s.band && s.bar && inBar(s.title) && (last ? s.bar.t > s.feed.b - 1 : s.bar.t >= s.band.b - 1) && (last ? line(s.x) : inBar(s.x) && (win ? s.x.l >= s.title.r : s.x.r <= s.title.l)) && near(s.bar.r, end), s)
  const buttons = [s.prio, s.add, s.arrange, s.clip]
  ok(`${tag}: prio, 3 mm, +T, then the pane buttons and height cells at the right end, one row under the title`, buttons.every((b, i) => b && near(b.cy, s.prio.cy, 3) && b.t >= s.title.b - 1 && (!i || b.l >= buttons[i - 1].r - 0.5)) && near(s.add.l - s.prio.r, 3 * MM) && s.pr - s.clip.r <= 50, buttons)
  ok(`${tag}: no sideways scroll, no button's word cut`, s.noScroll && !s.cut, s.cut)
}
async function deskCase(tag, width, to, opts = {}, act = null) {
  const p = await open(browser, width, to, opts)
  if (to.startsWith('/channel')) await pinCard(p, to.split('=')[1])
  await has(p, '[data-testid=topic-tag-add-btn]')
  await has(p, opts.paused ? '[data-testid=paused-badge]' : opts.archived ? '[data-test=archived-badge]' : '[data-testid=topic-archive-btn]')
  if (act) await act(p)
  await frames(p, 3)
  const s = await desk(p)
  await shot(p, `desk-${tag.replace(/\W+/g, '-')}`)
  if (opts.policy) ok(`W ${tag}: who may not pause or archive sees neither button; the row stays`, s.band && !s.pause && !s.archive && near(s.band.b - s.band.t, 32), s)
  else if (opts.archived) ok(`W ${tag}: the Archived badge stands at the right end of the row, no pause`, s.archive && !s.pause && near(s.archive.r, s.pr - 14) && s.archive.b <= s.title.t, s)
  else deskHold(`W ${tag}`, s, { win: opts.claims?.close_buttons === 'windows', last: opts.claims?.message_order === 'newest-last' })
  await p.done()
  return s
}
const CHAN = `/channel/lobby?topic=${WITH_ISSUE}`
const LIVE = `/lobby?topic=${LONG}`
async function deskRows() {
  for (const w of [1440, 1024]) {
    await deskCase(`${w} issues`, w, CHAN)
    await deskCase(`${w} no issue`, w, `/channel/lobby?topic=${NO_ISSUE}`)
    await deskCase(`${w} lobby pane`, w, LIVE)
  }
  for (const theme of ['light', 'dark']) { await deskCase(`1440 issues ${theme}`, 1440, CHAN, { theme }); await deskCase(`1440 lobby pane ${theme}`, 1440, LIVE, { theme }) }
}
async function deskEdges() {
  for (const close_buttons of ['mac', 'windows']) for (const message_order of ['newest-first', 'newest-last']) {
    await deskCase(`1440 ${message_order} ${close_buttons}`, 1440, CHAN, { claims: { message_order, close_buttons } })
  }
  await deskCase('1440 newest-last no issue', 1440, `/channel/lobby?topic=${NO_ISSUE}`, { claims: { message_order: 'newest-last' } })
  await deskCase('1440 pane 380', 1440, CHAN, {}, (p) => p.addStyleTag({ content: `${SEC} { width: 380px !important; }` }))
  await deskCase('1440 below the list', 1440, CHAN, {}, (p) => p.click(`${SEC} [data-test=pane-arrange-toggle]`))
  const o = await deskCase('1440 issues opened', 1440, CHAN, {}, async (p) => { await p.click(`${SEC} [data-test=topic-issue-chips-toggle]`); await has(p, '[data-test=topic-issue-chip]') })
  ok('W 1440 issues opened: the issues open under the line, above the title', o.chip && o.chip.t >= o.issues.b - 1 && o.chip.b <= o.title.t, o)
  await deskCase('1440 paused', 1440, LIVE, { paused: { [LONG]: { paused_by: 'HUM-2', paused_at: '2026-12-05T10:00:00Z' } } })
  await deskCase('1440 archived', 1440, LIVE, { archived: '2026-12-06T09:00:00Z' })
  await deskCase('1440 no right', 1440, LIVE, { policy: 'admins' })
}

async function phoneRows(width) {
  const p = await open(browser, width, `/channel/lobby?topic=${WITH_ISSUE}`)
  await pinCard(p)
  const a = await read(p)
  await shot(p, `rows-${width}-issues`)
  rowsHold(`R ${width} issues`, a)
  ok(`R ${width} issues: the issues' line, pause and Archive share the band`, a.issues && a.pause && a.archive && near(a.issues.cy, a.pause.cy, 2) && a.issues.l <= 12 && a.title.t - a.archive.b <= 12 && near(a.pause.cy, a.archive.cy, 2) && a.issues.r <= a.pause.l && near(a.archive.l - a.pause.r, 3 * MM) && a.pause.w >= 43.5 && a.archive.w >= 43.5, a)
  await p.click(`${SEC} [data-testid=topic-tag-add-btn]`)
  await has(p, '[data-testid=topic-tags-bar]')
  const t = await read(p)
  ok(`R ${width} tags open: they wrap under the buttons; title and buttons stay`, t.tags && t.tags.t >= t.clip.b - 1 && t.noScroll && ['title', 'back', 'prio', 'add', 'clip'].every((k) => near(t[k].l, a[k].l) && near(t[k].t, a[k].t) && near(t[k].w, a[k].w)), { a, t })
  /* #lobby's own pane (LiveTopicPane): the same rows, no issues' line */
  await p.push(`/lobby?topic=${LONG}`)
  await p.waitForFunction((sec) => !document.querySelector(`${sec} [data-test=topic-issue-chips]`) && document.querySelector(`${sec} [data-test=topic-heading]`)?.textContent.includes('Comprehensive'), { timeout: 15000 }, SEC).catch(() => {})
  await has(p, '[data-testid=topic-pause-btn]')
  await ready(p)
  const n = await read(p)
  await shot(p, `rows-${width}-no-issues`)
  rowsHold(`R ${width} no issues`, n)
  ok(`R ${width} no issues: pause and Archive are where they were`, n.pause && n.archive && !n.issues && near(n.pause.l, a.pause.l) && near(n.pause.t, a.pause.t) && near(n.archive.l, a.archive.l), { a, n })
  await p.done()
}

async function phoneBadges(width) {
  const p = await open(browser, width, `/lobby?topic=${LONG}`, { paused: { [LONG]: { paused_by: 'HUM-2', paused_at: '2026-12-05T10:00:00Z' } } })
  await has(p, '[data-testid=paused-badge]')
  const s = await read(p)
  await shot(p, `rows-${width}-paused`)
  rowsHold(`R ${width} paused`, s)
  ok(`R ${width} paused: the badge stands in pause's place`, s.pausedBadge && !s.pause && s.archive && s.pausedBadge.r <= s.archive.l && near(s.pausedBadge.cy, s.archive.cy, 2), s)
  await p.done()
  const q = await open(browser, width, `/lobby?topic=${LONG}`, { archived: '2026-12-06T09:00:00Z' })
  await has(q, '[data-test=archived-badge]')
  const r = await read(q)
  await shot(q, `rows-${width}-archived`)
  rowsHold(`R ${width} archived`, r, 'archivedBadge')
  await q.done()
}

const titleFacts = (p) => p.$eval(`${SEC} [data-test=topic-heading]`, (e) => {
  const cs = getComputedStyle(e)
  return {
    lines: Math.round((e.clientHeight - parseFloat(cs.paddingTop) - parseFloat(cs.paddingBottom)) / parseFloat(cs.lineHeight)),
    cut: e.scrollHeight > e.clientHeight + 1, whole: e.title.includes(e.textContent.trim()), expanded: e.getAttribute('aria-expanded'),
  }
})
async function longTitle(width) {
  const p = await open(browser, width, `/channel/lobby?topic=${LONG}`)
  await p.waitForFunction((sec) => document.querySelector(`${sec} [data-test=topic-heading]`)?.textContent.includes('Comprehensive'), { timeout: 15000 }, SEC)
  /* the narrow desktop pane: 100 characters run past 2 lines there too */
  if (width > 820) await p.addStyleTag({ content: `${SEC} { width: 400px !important; }` })
  await frames(p)
  const H = `${SEC} [data-test=topic-heading]`
  const hit = () => (width < 821 ? p.tap(H) : p.click(H))
  const a = await titleFacts(p)
  ok(`L ${width}: a long title is exactly 2 lines, cut, whole in its title attribute`, a.lines === 2 && a.cut && a.whole && a.expanded === 'false', a)
  await hit(); await frames(p)
  const b = await titleFacts(p)
  ok(`L ${width}: a ${width < 821 ? 'tap' : 'click'} shows it whole`, b.lines > 2 && !b.cut && b.expanded === 'true', b)
  await hit(); await frames(p)
  const c = await titleFacts(p)
  ok(`L ${width}: the next cuts it at 2 lines again`, c.lines === 2 && c.cut, c)
  await p.done()
}

/** The title's (and its link's) computed colours beside a real .badge-unread's. */
const colours = (p) => p.evaluate((sec) => {
  const b = document.createElement('span')
  b.className = 'badge-unread'
  b.textContent = '3'
  document.querySelector('.spool-shell').append(b)
  const of = (e) => { const s = getComputedStyle(e); return { bg: s.backgroundColor, fg: s.color } }
  const badge = of(b)
  b.remove()
  const link = document.querySelector(`${sec} [data-test=topic-heading-issue-link]`)
  return { badge, title: of(document.querySelector(`${sec} [data-test=topic-heading]`)), link: link && of(link).fg }
}, SEC)
async function colourCase(width, theme) {
  const p = await open(browser, width, `/channel/lobby?topic=${LONG}`, { theme })
  const tag = `C ${width} ${theme}`
  const a = await colours(p)
  await shot(p, `colour-${width}-${theme}`)
  ok(`${tag}: the title has the unread badge's background and text colour`, a.title.bg === a.badge.bg && a.title.fg === a.badge.fg, a)
  await p.push(`/channel/issues?topic=${ISSUE_TASK}`)
  const L = `${SEC} [data-test=topic-heading-issue-link]`
  const linked = await has(p, '[data-test=topic-heading-issue-link]')
  const b = linked ? await colours(p) : {}
  await shot(p, `colour-${width}-${theme}-issue`)
  ok(`${tag}: an #issues title's link has the badge's text colour`, linked && b.link === b.badge.fg && b.title.bg === b.badge.bg, b)
  if (linked) {
    await p.hover(L)
    const h = (await colours(p)).link
    await p.focus(L)
    const f = (await colours(p)).link
    ok(`${tag}: the same hovered and focused`, h === b.badge.fg && f === b.badge.fg, { h, f })
  }
  await p.done()
}

/* a real CDP touch: down in the middle of the replies, moved by dy, up; the read waits for the bars to settle */
async function swipe(p, dy) {
  const at = await p.$eval(`${SEC} .feed-body`, (e) => { const r = e.getBoundingClientRect(); return { x: r.left + r.width / 2, y: r.top + r.height / 2 } })
  const cdp = await p.createCDPSession()
  const pt = (y) => [{ x: at.x, y: Math.round(y), id: 1 }]
  await cdp.send('Input.dispatchTouchEvent', { type: 'touchStart', touchPoints: pt(at.y) })
  for (let i = 1; i <= 6; i++) { await cdp.send('Input.dispatchTouchEvent', { type: 'touchMove', touchPoints: pt(at.y + (dy * i) / 6) }); await frames(p, 1) }
  await cdp.send('Input.dispatchTouchEvent', { type: 'touchEnd', touchPoints: [] })
  await cdp.detach()
  /* past the state's quiet window (STRIP_QUIET_MS 400) and the 0.2 s slide */
  await p.evaluate(() => new Promise((r) => setTimeout(r, 700)))
}
const away = (p) => p.evaluate(() => document.querySelector('.spool-shell').getAttribute('data-mobile-strip-hidden') === '1')
/** The replies' list made `room` px longer than its box (null: 2000 px of it). */
const pad = (p, room = null) => p.evaluate((sec, room) => {
  const l = document.querySelector(`${sec} .feed-body`)
  l.querySelector('[data-e2e-pad]')?.remove()
  const d = document.createElement('div')
  d.setAttribute('data-e2e-pad', '')
  d.style.cssText = 'flex: none; height: 2000px'
  l.append(d)
  if (room !== null) d.style.height = `${Math.max(0, 2000 - (l.scrollHeight - l.clientHeight) + room)}px`
  l.scrollTop = 0
  return l.scrollHeight - l.clientHeight
}, SEC, room)
const PANES = [['channel pane', `/channel/lobby?topic=${LONG}`], ['lobby pane', `/lobby?topic=${LONG}`]]
const sameBoxes = (a, b, keys) => keys.every((k) => !a[k] === !b[k] && (!a[k] || (near(a[k].t, b[k].t) && near(a[k].l, b[k].l) && near(a[k].h, b[k].h))))

async function scrolledCase(tag, width, to, opts = {}, act = null) {
  const p = await open(browser, width, to, opts)
  await has(p, '[data-testid=topic-tag-add-btn]')
  await has(p, opts.archived ? '[data-test=archived-badge]' : '[data-testid=topic-archive-btn]')
  if (act) await act(p)
  await pad(p)
  await frames(p, 3)
  const a = await read(p)
  await shot(p, `scroll-${tag.replace(/\W+/g, '-')}-rest`)
  ok(`H ${tag}: at rest the pause / Archive row, the bar with Back and the buttons row are drawn`, a.band && a.bar && a.back && a.row && a.prio, a)
  await swipe(p, -300)
  const b = await read(p)
  await shot(p, `scroll-${tag.replace(/\W+/g, '-')}-down`)
  ok(`H ${tag}: scrolled down, both rows take no height; the bar with Back stays, first in the pane`, await away(p) && !b.band && !b.row && !b.prio && b.bar && b.back && b.title && near(b.bar.h, a.bar.h) && b.noScroll, b)
  barHolds(`H ${tag} scrolled`, b)
  await swipe(p, 120)
  const c = await read(p)
  ok(`H ${tag}: scrolled up, all are back where they were`, !(await away(p)) && sameBoxes(a, c, ['band', 'pause', 'archive', 'bar', 'back', 'title', 'row', 'prio', 'clip']), { a, c })
  return p
}
async function scrolled() {
  for (const width of [360, 390]) for (const [name, to] of PANES) {
    const p = await scrolledCase(`${width} ${name}`, width, to)
    /* the reader's focus in a row keeps that row, the other goes */
    for (const [sel, stays, goes] of [['[data-testid=topic-archive-btn]', 'band', 'row'], ['[data-testid=topic-priority-select]', 'row', 'band']]) {
      if (!(await p.$(`${SEC} ${sel}`))) { ok(`H ${width} ${name}: ${sel} is there to focus`, false); continue }
      await pad(p)
      await p.focus(`${SEC} ${sel}`)
      await swipe(p, -300)
      const f = await read(p)
      ok(`H ${width} ${name}: focus in the ${stays} keeps it, the ${goes} goes`, await away(p) && f[stays] && !f[goes], f)
      await p.evaluate(() => document.activeElement?.blur())
      await swipe(p, 120)
    }
    /* a list that would no longer scroll with the bars away: they are never gone for good */
    for (const room of [0, 20, 60, 120, 200, 260]) {
      const range = await pad(p, room)
      await swipe(p, -300)
      const s = await read(p)
      const l = await p.$eval(`${SEC} .feed-body`, (e) => ({ y: e.scrollTop, range: e.scrollHeight - e.clientHeight }))
      ok(`H ${width} ${name}: a list ${room} px longer than its box: the rows are there, or it still scrolls back to them`, near(range, room) && ((s.band && s.row) || l.y > 8), { range, l, away: await away(p), band: s.band, row: s.row })
      await swipe(p, 400)
      const u = await read(p)
      ok(`H ${width} ${name}: ... and a swipe back leaves them drawn`, u.band && u.row && !(await away(p)), { band: u.band, row: u.row })
    }
    await p.done()
  }
  const [, live] = PANES[1]
  const done = async (p) => (await p).done()
  await done(scrolledCase('360 paused', 360, live, { paused: { [LONG]: { paused_by: 'HUM-2', paused_at: '2026-12-05T10:00:00Z' } } }))
  await done(scrolledCase('360 archived', 360, live, { archived: '2026-12-06T09:00:00Z' }))
  await done(scrolledCase('360 title whole', 360, live, {}, (p) => p.tap(`${SEC} [data-test=topic-heading]`)))
  for (const theme of ['light', 'dark']) await done(scrolledCase(`360 18px ${theme}`, 360, live, { theme }, (p) => p.evaluate(() => { document.documentElement.style.fontSize = '18px' })))
}

/* K: Back is the title's sibling, so its tap leaves and never opens the title */
async function backTap() {
  for (const [name, to] of PANES) {
    const p = await open(browser, 390, to)
    await has(p, '[data-testid=topic-tag-add-btn]')
    await p.tap(`${SEC} [data-test=topic-heading]`)
    await frames(p)
    ok(`K ${name}: a tap on the title opens it whole, Back centred beside it`, (await titleFacts(p)).expanded === 'true')
    barHolds(`K ${name} whole`, await read(p))
    await p.tap(`${SEC} [data-test=topic-heading]`)
    await p.evaluate(() => { document.documentElement.dir = 'rtl' })
    await frames(p, 3)
    const r = await read(p)
    barHolds(`K ${name} rtl`, r, true)
    ok(`K ${name} rtl: no sideways scroll`, r.noScroll)
    await p.evaluate((sec) => {
      document.documentElement.dir = 'ltr'
      const h = document.querySelector(`${sec} [data-test=topic-heading]`)
      window.__opened = 0
      new MutationObserver(() => { window.__opened++ }).observe(h, { attributes: true, attributeFilter: ['aria-expanded'] })
    }, SEC)
    await frames(p, 3)
    const nested = await p.$(`${SEC} [data-test=topic-heading] [data-testid=mobile-back]`)
    await p.tap(`${SEC} [data-testid=mobile-back]`)
    const left = await p.waitForFunction((sec) => { const e = document.querySelector(sec); return !e || !e.getClientRects().length }, { timeout: 5000 }, SEC).then(() => true, () => false)
    ok(`K ${name}: a tap on Back leaves the discussion and does not open the title`, left && !nested && (await p.evaluate(() => window.__opened)) === 0)
    await p.done()
  }
}

/** WCAG contrast of two computed colours: rgb(), or a color-mix's color(srgb 0..1). */
function ratio(a, b) {
  const lum = (v) => {
    const [r, g, b] = v.match(/[\d.]+/g).map((n) => Number(n) / (v.startsWith('color(') ? 1 : 255)).map((n) => (n <= 0.03928 ? n / 12.92 : ((n + 0.055) / 1.055) ** 2.4))
    return 0.2126 * r + 0.7152 * g + 0.0722 * b
  }
  const [hi, lo] = [lum(a), lum(b)].sort((x, y) => y - x)
  return (hi + 0.05) / (lo + 0.05)
}
const THEMES = ['dark', 'light', 'light-violet', 'light-green', 'light-yellow', 'light-orange', 'light-red']
const BACK = `${SEC} [data-testid=mobile-back]`
/** Back held down, then left with the button still down, so no click: a mouse, as headless Chrome sets no :active on a CDP touch. */
async function pressed(p, look) {
  const { back: k, title: h } = await read(p)
  await p.mouse.move((k.l + k.r) / 2, k.cy)
  await p.mouse.down()
  await frames(p)
  const on = await p.$eval(BACK, (e) => e.matches(':active'))
  const s = await read(p)
  await look?.()
  await p.mouse.move((h.l + h.r) / 2, h.b + 200)
  await p.mouse.up()
  await frames(p)
  return { on, ...s }
}
/** Back focused from the keyboard, then left again: its ring. */
async function focusRing(p, look) {
  await p.keyboard.press('Tab') // a key was the last input: focus() is then :focus-visible
  await p.focus(BACK)
  await frames(p)
  const s = await p.$eval(BACK, (e) => { const c = getComputedStyle(e); return { on: e.matches(':focus-visible'), style: c.outlineStyle, color: c.outlineColor, w: parseFloat(c.outlineWidth), off: parseFloat(c.outlineOffset) } })
  await look?.()
  await p.evaluate(() => document.activeElement?.blur())
  return s
}
async function buttonThemes(tag, p, name, themes) {
  for (const theme of themes) {
    await p.evaluate((t) => document.documentElement.setAttribute('data-theme', t), theme)
    await frames(p)
    const s = await read(p)
    const { paint: c } = s
    const pic = (state) => (['light', 'dark'].includes(theme) ? () => shot(p, `button-${name}-${theme}-${state}`) : undefined)
    await pic('rest')?.()
    barHolds(`${tag} ${theme}`, s)
    ok(`${tag} ${theme}: the arrow on the button and the button's edge on the bar are 3:1 or more`, ratio(c.arrow, c.disc) >= 3 && ratio(c.edge, c.bar) >= 3, c)
    const d = await pressed(p, pic('pressed'))
    ok(`${tag} ${theme}: pressed, it is drawn differently, its edge and arrow still 3:1`, d.on && d.paint.disc !== c.disc && d.paint.arrow !== c.arrow && d.disc.w < s.disc.w - 1 && ratio(d.paint.arrow, d.paint.disc) >= 3 && ratio(d.paint.edge, d.paint.bar) >= 3, { on: d.on, rest: c, pressed: d.paint, w: [s.disc.w, d.disc.w] })
    const f = await focusRing(p, pic('focus'))
    ok(`${tag} ${theme}: keyboard focus draws a ring on the bar, inside the target, 3:1`, f.on && f.style === 'solid' && f.w >= 2 && f.off + f.w <= 0 && ratio(f.color, c.bar) >= 3, { f, bar: c.bar })
  }
}
/** Which of the target's corners (4 px in: it has the icon buttons' --radius-sm) and middle a tap reaches Back at. */
const reached = (p) => p.$eval(BACK, (e) => {
  const r = e.getBoundingClientRect()
  return [[r.left + 4, r.top + 4], [r.right - 4, r.top + 4], [r.left + 4, r.bottom - 4], [r.right - 4, r.bottom - 4], [r.left + r.width / 2, r.top + r.height / 2]]
    .map(([x, y]) => e.contains(document.elementFromPoint(x, y)))
})
async function forcedColours(tag, p) {
  const cdp = await p.createCDPSession()
  await cdp.send('Emulation.setEmulatedMedia', { features: [{ name: 'forced-colors', value: 'active' }] })
  await frames(p, 3)
  const s = await read(p)
  const on = await p.evaluate(() => matchMedia('(forced-colors: active)').matches)
  ok(`${tag} forced colours: the button's edge and the line stand on the bar and the arrow on the button, 3:1 or more`, on && ratio(s.paint.edge, s.paint.bar) >= 3 && s.line.w === 1 && ratio(s.line.color, s.paint.bar) >= 3 && ratio(s.paint.arrow, s.paint.disc) >= 3, { on, c: s.paint, line: s.line })
  const d = await pressed(p)
  ok(`${tag} forced colours: pressed, it is smaller`, d.on && d.disc.w < s.disc.w - 1, [s.disc.w, d.disc.w])
  await cdp.send('Emulation.setEmulatedMedia', { features: [] })
  await cdp.detach()
}
/* B: Back reads as a button */
async function backButton(width) {
  for (const [name, to] of PANES) for (const lines of [2, 1]) {
    const p = await open(browser, width, to)
    await has(p, '[data-testid=topic-tag-add-btn]')
    if (lines === 1) await p.$eval(`${SEC} [data-test=topic-heading]`, (e) => { e.textContent = 'Short' })
    await frames(p, 3)
    const tag = `B ${width} ${name} ${lines}-line title`
    const s = await read(p)
    ok(`${tag}: the bar is as high as the title or Back's 44 px, no higher; the title has the rest of it but the line's 5 px`, (await titleFacts(p)).lines === lines && near(s.bar.h, Math.max(44, s.title.h)) && s.bar.w - 44 - s.title.w <= 5.5 && s.noScroll, { bar: s.bar, title: s.title })
    const hits = await reached(p)
    ok(`${tag}: the 44 px target takes the tap to its corners, not the circle alone`, hits.every(Boolean), hits)
    if (lines === 2) await buttonThemes(tag, p, `${width}-${name.split(' ')[0]}`, width === 360 ? THEMES : ['light', 'dark'])
    else barHolds(tag, s)
    if (lines === 2 && width === 360) await forcedColours(tag, p)
    await p.done()
  }
}
/* the pane's place while its chunk loads: the same button */
async function waitButton() {
  const p = await open(browser, 360, '')
  await p.push('/lobby')
  await p.setRequestInterception(true)
  const held = []
  p.on('request', (r) => { if (/\/_nuxt\/.*\.js$/.test(r.url())) held.push(r); else r.continue().catch(() => {}) })
  await p.push(`/lobby?topic=${LONG}`)
  const there = await p.waitForSelector('[data-testid=topic-pane-wait] [data-testid=mobile-back]', { timeout: 15000 }).then(() => true, () => false)
  const c = there && await p.evaluate(() => {
    const bar = document.querySelector('[data-testid=topic-pane-wait] .topic-head__bar')
    const d = bar.querySelector('[data-testid=mobile-back] > svg')
    const s = getComputedStyle(d)
    const l = getComputedStyle(bar, '::before')
    return { line: l.content === '""' && l.borderInlineStartWidth === '1px', text: getComputedStyle(bar.querySelector('.topic-heading__title')).color, bar: getComputedStyle(bar).backgroundColor, disc: s.backgroundColor, arrow: s.color, round: s.borderTopLeftRadius, w: d.getBoundingClientRect().width, barH: bar.getBoundingClientRect().height }
  })
  await shot(p, 'button-wait')
  ok('B 360 wait pane: the same round button and line on the bar', c && c.line && tinted(c.disc, c.text, c.bar) && ratio(c.arrow, c.disc) >= 3 && c.round === '50%' && c.w >= 30 && near(c.barH, 44), c)
  for (const r of held) await r.continue().catch(() => {})
  await p.done()
}

/* every frame from the first painted title: each part's place, once drawn, is its last one */
async function nothingJumps(width) {
  const p = await open(browser, width, '')
  await p.push('/lobby')
  await p.evaluate((sec) => {
    window.__seen = {}
    const at = { title: '[data-test=topic-heading]', back: '[data-testid=mobile-back]', prio: '[data-testid=topic-priority-select]', add: '[data-testid=topic-tag-add-btn]', clip: '[data-testid=card-clip-control]', pause: '[data-testid=topic-pause-btn]', archive: '[data-testid=topic-archive-btn]' }
    if (innerWidth > 820) delete at.back
    const tick = () => {
      const head = document.querySelector(`${sec}:not([data-testid=topic-pane-wait]) > header`)
      if (head?.querySelector(at.title)?.textContent.includes('Comprehensive')) {
        const h = head.getBoundingClientRect()
        for (const [k, sel] of Object.entries(at)) {
          const r = head.querySelector(sel)?.getBoundingClientRect()
          if (r?.width) (window.__seen[k] ??= new Set()).add([r.left - h.left, r.top - h.top].map(Math.round).join())
        }
      }
      requestAnimationFrame(tick)
    }
    requestAnimationFrame(tick)
  }, SEC)
  /* every later chunk is held, so the lazy parts land after the title on every run */
  await p.setRequestInterception(true)
  p.on('request', (r) => {
    if (/\/_nuxt\/.*\.(js|css)$/.test(r.url())) setTimeout(() => r.continue().catch(() => {}), 300)
    else r.continue().catch(() => {})
  })
  await p.push(`/lobby?topic=${LONG}`)
  await ready(p)
  await has(p, '[data-testid=topic-tag-add-btn]')
  await frames(p, 5)
  const seen = await p.evaluate(() => Object.fromEntries(Object.entries(window.__seen).map(([k, v]) => [k, [...v]])))
  ok(`F ${width}: nothing in the header moves while its lazy parts mount`, Object.keys(seen).length === (width < 821 ? 7 : 6) && Object.values(seen).every((v) => v.length === 1), seen)
  await p.done()
}

const srv = await startServer()
const browser = await launch()
try {
  const groups = {
    R: async () => { for (const w of [360, 390, 430]) { await phoneRows(w); await phoneBadges(w) } },
    G: async () => {
      for (const w of [320, 360, 390, 430]) for (const px of [16, 18, 20]) await fontRows(w, px)
      for (const t of ['light', 'dark']) await fontRows(360, 18, t)
    },
    L: async () => { for (const w of [390, 1440]) await longTitle(w) },
    C: async () => { for (const w of [390, 1440]) for (const t of ['light', 'dark']) await colourCase(w, t) },
    W: deskRows,
    E: deskEdges,
    H: scrolled,
    K: backTap,
    B: async () => { await backButton(360) },
    P: async () => { for (const w of [320, 820]) await backButton(w); await waitButton() },
    F: async () => { for (const w of [390, 1440]) await nothingJumps(w) },
  }
  for (const [k, run] of Object.entries(groups)) if (!process.env.ONLY || process.env.ONLY.includes(k)) await run()
} catch (e) {
  ok('the run ends without an error', false, String(e?.stack || e))
} finally {
  await browser.close()
  await srv.stop()
}
const failed = results.filter((r) => !r.ok)
console.log(`\nopen-topic-title-rows: ${results.length - failed.length}/${results.length} passed`)
process.exit(failed.length || !results.length ? 1 : 0)
