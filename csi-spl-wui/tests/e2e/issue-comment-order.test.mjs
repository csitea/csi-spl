// SPL-9244 (owner HUM-10, t1 cf354a6b, msg f9e16425): "the flow of the comments
// should be set to flow according to the pre-pending or appending setting in the
// ui for topics and discussions . And there should be control to rerverse the
// direction of the flow in the modal dialog of the issue".
//
// One seeded mock issue with 14 comments, at 1440 and 390 px, for both values of
// Settings -> Behaviour -> "Message order":
//   O1 the order, and the comment box beside the newest comment
//   O2 newest last: the issue opens at its newest comment
//   O3 a comment that arrives live, and one deleted above, leave the comment
//      being read where it is; the new one is at the newest end
//   O4 the reader's own comment lands at the newest end, in view
//   O5 the control says what is shown, reverses on the keyboard, keeps the
//      account's setting, and a reload keeps the choice; a half-typed comment
//      stays unsent; reversing back lets the setting rule again, at once
//   O6 (1440) with the discussion filling the dialog the box and the control stay in view
//   O7 an issue with 60 comments shows its newest one (the dialog read limit 50,
//      oldest first, and dropped the rest; the mock cuts at the limit as the hub)
//   O8 open it with the newest last, New issue, Cancel, open it again: the newest
//      is in view again (round 2 of the review)
//   O9 the landing obeys the reader: one who scrolls up in the very frame the
//      issue landed stays there, also when a comment grows after it; with the
//      reader still, a comment that grows leaves the newest end in view
//   O10 no comment: the empty text, no control, the issue opens at its top; one comment: the box on its
//      newest side, in both orders
//   O11 (SPL-10413) the control is an icon in the row of the tabs, 0.5cm before
//      the size controls and as high; its words are its tooltip and name; a tap
//      44 px around it hits it; on History it is hidden and nothing moves; the
//      tabs' text has a contrast of 4.5 in every theme
//
// CONTROL: on origin/master there is no control, the order is always oldest
// first and the read is the oldest 50, so O1 (newest first), O5, O7 and O8 fail.
// On 5125d5ab01 (the landing re-applied after any scroll it did not make) O9 fails.
//
//   BASE_URL=<generated bundle> pnpm run test:e2e issue-comment-order
//   SHOTS=<dir> ... keeps screenshots of both orders, light and dark
import { mkdirSync } from 'node:fs'
import { join } from 'node:path'
import puppeteer from 'puppeteer-core'
import { startServer } from './lib/server.mjs'
import { CHROME_LAUNCH_ARGS, setPageViewport, applyViewport } from './lib/viewport.mjs'

const NAV = Number(process.env.NAV_TIMEOUT ?? 60000)
const SHOTS = process.env.SHOTS || ''
/* createMockIssues: `spool.mock.issues-seed` = 1 seeds SPL-2 with this task */
const KEY = 'SPL-2'
const TASK = '00000000-0000-4000-8000-000000000002'
const N = 14
const INPUT = '[data-test=issues-comment-input]'
const CONTROL = '[data-test=issues-comment-order]'
const CHOICE = 'spool.issue-comment-order'
const LABEL = { 'newest-first': 'Newest at the top', 'newest-last': 'Newest at the bottom' }

const results = []
const ok = (name, pass, ev) => {
  results.push({ name, ok: Boolean(pass) })
  console.log(`  ${pass ? 'OK  ' : 'FAIL'} ${name}${ev === undefined ? '' : ' ' + JSON.stringify(ev)}`)
}
const until = (p, fn, ...args) => p.waitForFunction(fn, { timeout: 8000, polling: 100 }, ...args).then(() => true, () => false)
const row = (id, body, at) => ({
  v: 1, msg_id: id, task_id: TASK, ts: at, received_at: at, from: 'HUM-7', from_box: 'box-wui', to: 'ALL-0', to_box: 'box-wui',
  kind: 'note', body, files: [], channel: 'issues', parent_task_id: null, is_parent: 0,
})
const T0 = Date.now() - 3600e3
const seedRows = (n) => Array.from({ length: n }, (_, i) => row(`seed-${i}`, `seed ${i}\n\nsecond line\n\nthird line`, new Date(T0 + i * 1000).toISOString()))
const SEED = seedRows(N)
/* more than the 50 rows one read of the dialog used to take */
const LONG = 60

/* O9: what happens in the page in the first frame that shows the landing: the
   scroller off its top, the newest comment in view */
function atLanding(act, newest) {
  const tick = () => {
    const card = document.querySelector(`[data-msg-id="${newest}"]`)
    let s = card
    while (s && !/auto|scroll/.test(getComputedStyle(s).overflowY)) s = s.parentElement
    if (!s || s.scrollTop <= 0 || card.getBoundingClientRect().bottom > innerHeight) { requestAnimationFrame(tick); return }
    window.__landedAt = s.scrollTop
    if (act === 'up') s.scrollTop = 0
    else document.querySelector('[data-msg-id="seed-50"]').style.minHeight = '700px'
  }
  requestAnimationFrame(tick)
}

async function openIssue(browser, base, width, order, folds = null, seed = SEED, act = '') {
  const vp = width > 820 ? { width, height: 900 } : { width, height: 844, isMobile: true, hasTouch: true }
  const ctx = await browser.createBrowserContext()
  const p = await ctx.newPage()
  p.errors = []
  p.on('pageerror', (e) => p.errors.push(String(e).slice(0, 200)))
  await setPageViewport(p, vp)
  await p.evaluateOnNewDocument((order, seed, folds) => {
    localStorage.setItem('spool.mock.session', JSON.stringify({ hum: 'HUM-1', email: 'dev@example.com', name: 'FirstName LastName', t: 't1', message_order: order }))
    localStorage.setItem('spool.mock.issues-seed', '1')
    localStorage.setItem('spool.mock.extra-messages', JSON.stringify(seed))
    if (folds) localStorage.setItem('spool.issue-dialog-collapsed', JSON.stringify(folds))
  }, order, seed, folds)
  if (act) await p.evaluateOnNewDocument(atLanding, act, `seed-${seed.length - 1}`)
  await load(p, base, vp, Math.min(seed.length, N))
  return { p, ctx, vp }
}
async function load(p, base, vp, count = N) {
  await p.goto(`${base}/issues?issue=${KEY}`, { waitUntil: 'load', timeout: NAV })
  await applyViewport(p, vp)
  await p.waitForSelector(INPUT, { timeout: NAV })
  await until(p, (n) => document.querySelectorAll('[data-test=issues-comment]').length >= n, count)
  await settled(p)
}

/** the discussion's place on screen has not moved for 15 frames */
const settled = (p) => p.evaluate(() => new Promise((done) => {
  let last = NaN, still = 0, n = 0
  const tick = () => {
    const y = document.querySelector('[data-test=issues-comment-input]')?.getBoundingClientRect().top
    still = Math.abs(y - last) < 1 ? still + 1 : 0
    last = y
    if (still >= 15 || ++n > 300) done()
    else requestAnimationFrame(tick)
  }
  tick()
}))

/** a frame of the mock hub, as another tab sends it (mockFanout) */
const frame = (p, f) => p.evaluate((f) => {
  const bc = new BroadcastChannel('spool.mock.live')
  bc.postMessage({ ...f, tab: 'e2e' })
  bc.close()
}, f)

const look = (p) => p.evaluate((control, input) => {
  const cards = [...document.querySelectorAll('[data-test=issues-comment]')]
  const box = document.querySelector(input)
  let s = box
  while (s && !/auto|scroll/.test(getComputedStyle(s).overflowY)) s = s.parentElement
  /* a textarea scrolls by itself: its own parents hold the page's scroller */
  if (s === box) for (s = box.parentElement; s && !/auto|scroll/.test(getComputedStyle(s).overflowY);) s = s.parentElement
  const v = s.getBoundingClientRect()
  const dock = document.querySelector('form.composer--dock')?.getBoundingClientRect().top ?? innerHeight
  const inView = (el) => { const r = el.getBoundingClientRect(); return r.height > 0 && r.top >= v.top - 1 && r.bottom <= Math.min(v.bottom, dock) + 1 }
  const btn = document.querySelector(control)
  const session = document.querySelector('#__nuxt').__vue_app__.config.globalProperties.$pinia._s.get('session')
  return {
    ids: cards.map((c) => c.getAttribute('data-msg-id')),
    text: cards.map((c) => c.textContent),
    seen: cards.filter(inView).map((c) => c.getAttribute('data-msg-id')),
    boxAbove: Boolean(cards[0] && box.compareDocumentPosition(cards[0]) & Node.DOCUMENT_POSITION_FOLLOWING),
    boxSeen: inView(box),
    label: btn?.title ?? null,
    controlSeen: Boolean(btn && btn.getBoundingClientRect().top >= 0 && btn.getBoundingClientRect().bottom <= innerHeight),
    setting: session.claims?.message_order,
    typed: box.value,
    top: Math.round(s.scrollTop),
    xScroll: s.scrollWidth > s.clientWidth + 1,
  }
}, CONTROL, INPUT)

const seeds = (l) => l.ids.filter((id) => id.startsWith('seed-')).map((id) => Number(id.slice(5)))
const ordered = (l, order) => {
  const s = seeds(l)
  const up = s.every((n, i) => i === 0 || s[i - 1] < n)
  const down = s.every((n, i) => i === 0 || s[i - 1] > n)
  return s.length >= N - 1 && (order === 'newest-last' ? up && !l.boxAbove : down && l.boxAbove)
}
const newestOf = (l, order) => (order === 'newest-last' ? l.ids[l.ids.length - 1] : l.ids[0])
const cardTop = (p, id) => p.evaluate((id) => document.querySelector(`[data-msg-id="${id}"]`)?.getBoundingClientRect().top ?? null, id)

async function shot(p, name) {
  if (!SHOTS) return
  mkdirSync(SHOTS, { recursive: true })
  for (const scheme of ['light', 'dark']) {
    await p.evaluate((s) => { document.documentElement.dataset.theme = s }, scheme)
    await p.screenshot({ path: join(SHOTS, `issue-comment-order-${name}-${scheme}.png`) })
  }
}

/* O11 */
const THEMES = ['light', 'light-violet', 'light-green', 'light-yellow', 'light-orange', 'light-red', 'dark']
const talkRow = (p) => p.evaluate((control) => {
  const box = (e) => { const r = e.getBoundingClientRect(); return { l: r.left, r: r.right, t: r.top, b: r.bottom, h: r.height } }
  const btn = document.querySelector(control)
  const row = document.querySelector('.issues-talk__bar')
  const o = row.getBoundingClientRect()
  const clip = row.querySelector('[data-testid=card-clip-control]')
  const tabs = [...row.querySelectorAll('[data-test=issues-talk-tab]')]
  return {
    btn: btn && box(btn), clip: box(clip), inRow: row.contains(btn), text: btn?.textContent.trim(), name: btn?.getAttribute('aria-label'), title: btn?.title,
    rem: parseFloat(getComputedStyle(document.documentElement).fontSize),
    cut: tabs.some((t) => t.scrollWidth > t.clientWidth),
    shown: btn && getComputedStyle(btn).visibility, tabs: tabs.map(box), over: row.scrollWidth - row.clientWidth, row: box(row),
    at: [btn, clip, ...tabs].filter(Boolean).map((e) => { const r = e.getBoundingClientRect(); return [e === tabs[1] ? 0 : r.left - o.left, r.top - o.top, r.height].map(Math.round).join() }).join(' '),
  }
}, CONTROL)
/** does a press 21 px above, below, left and right of the control's middle hit it? */
const tapped = (p) => p.evaluate((control) => {
  const btn = document.querySelector(control)
  btn.scrollIntoView({ block: 'center' })
  const r = btn.getBoundingClientRect()
  return [[0, -21], [0, 21], [-21, 0], [21, 0]].map(([x, y]) => btn.contains(document.elementFromPoint(r.left + r.width / 2 + x, r.top + r.height / 2 + y)))
}, CONTROL)
/** the lowest contrast of a tab's text on its fill, over the themes */
const contrast = (p, themes) => p.evaluate((themes) => {
  const was = document.documentElement.dataset.theme
  const ctx = document.createElement('canvas').getContext('2d', { willReadFrequently: true })
  const lum = (c) => {
    ctx.fillStyle = c
    ctx.fillRect(0, 0, 1, 1)
    const [r, g, b] = [...ctx.getImageData(0, 0, 1, 1).data].map((v) => (v / 255 <= 0.04045 ? v / 255 / 12.92 : ((v / 255 + 0.055) / 1.055) ** 2.4))
    return 0.2126 * r + 0.7152 * g + 0.0722 * b
  }
  const all = themes.map((theme) => {
    document.documentElement.dataset.theme = theme
    return Math.min(...[...document.querySelectorAll('[data-test=issues-talk-tab]')].map((el) => {
      const s = getComputedStyle(el)
      const [a, b] = [lum(s.color), lum(s.backgroundColor)]
      return Math.round((Math.max(a, b) + 0.05) / (Math.min(a, b) + 0.05) * 100) / 100
    }))
  })
  if (was) document.documentElement.dataset.theme = was
  else delete document.documentElement.dataset.theme
  return all
}, themes)
async function inRow(p, tag, width) {
  const top = await p.evaluate(() => { const s = document.querySelector('.issues-detail-in')?.parentElement; return s?.scrollTop ?? 0 })
  const r = await talkRow(p)
  const gap = r.btn ? (r.clip.l - r.btn.r) : null
  ok(`${tag} O11 the control is in the tabs' row, 0.5cm before the size controls, as high`, r.inRow && Math.abs(gap - 18.9) <= 2 && Math.abs(r.btn.t - r.clip.t) <= 1 && Math.abs(r.btn.h - r.clip.h) <= 1, { gap, btn: r.btn, clip: r.clip })
  ok(`${tag} O11 an icon, no text; its words are the tooltip and the name`, r.text === '' && r.name === r.title && Object.values(LABEL).includes(r.name), { text: r.text, name: r.name, title: r.title })
  /* 2.2rem: 20 % under the 2.75rem before */
  const high = width > 820 ? 2.2 * r.rem : 44
  ok(`${tag} O11 the tabs are ${width > 820 ? '20 % lower, 2.2rem' : '44 px high'}, on one line`, r.tabs.every((t) => Math.abs(t.h - high) <= 1), r.tabs)
  ok(`${tag} O11 the row fits: nothing overlaps, runs out or is cut`, r.over <= 0 && !r.cut && r.tabs[1].r <= (r.btn?.l ?? 0) && r.clip.r <= r.row.r + 1, r)
  if (width <= 820) {
    const taps = await tapped(p)
    ok(`${tag} O11 the control is a full tap target`, taps.every(Boolean), taps)
  }
  const low = await contrast(p, THEMES)
  ok(`${tag} O11 the tabs' text has a contrast of 4.5 in every theme`, low.every((c) => c >= 4.5), low)
  await p.$eval('#issues-talk-tab-history', (el) => el.click())
  const hist = await talkRow(p)
  ok(`${tag} O11 History: the control is hidden and nothing in the row moves`, hist.shown === 'hidden' && hist.at === r.at, { was: r.at, now: hist.at, shown: hist.shown })
  await p.$eval('#issues-talk-tab-discussion', (el) => el.click())
  await p.evaluate((y) => { const s = document.querySelector('.issues-detail-in')?.parentElement; if (s) s.scrollTop = y }, top)
  await settled(p)
}

/* O3: reading seed-7 in the middle of the list */
async function reading(p, tag, order) {
  await p.evaluate(() => document.querySelector('[data-msg-id="seed-7"]').scrollIntoView({ block: 'center' }))
  await settled(p)
  const before = await cardTop(p, 'seed-7')
  await frame(p, { type: 'message', row: row('live-1', 'arrived live\n\nsecond line', new Date().toISOString()) })
  const came = await until(p, () => Boolean(document.querySelector('[data-msg-id="live-1"]')))
  await settled(p)
  const after = await cardTop(p, 'seed-7')
  const l = await look(p)
  ok(`${tag} O3 a live comment lands at the newest end`, came && newestOf(l, order) === 'live-1', { newest: newestOf(l, order) })
  ok(`${tag} O3 the comment being read does not move`, Math.abs(after - before) <= 1, { before, after })
  const above = order === 'newest-last' ? 'seed-2' : 'seed-12'
  await frame(p, { type: 'message_deleted', msg_id: above, task_id: TASK })
  const gone = await until(p, (id) => !document.querySelector(`[data-msg-id="${id}"]`), above)
  await settled(p)
  const then = await cardTop(p, 'seed-7')
  ok(`${tag} O3 nor when a comment above it is deleted`, gone && Math.abs(then - before) <= 1, { gone, before, then })
}

/* O4 */
async function sending(p, tag, order) {
  const text = `my own comment ${tag}`
  await p.focus(INPUT)
  await p.type(INPUT, text)
  await p.keyboard.press('Enter')
  await until(p, (t) => [...document.querySelectorAll('[data-test=issues-comment]')].some((c) => c.textContent.includes(t)), text)
  await settled(p)
  const l = await look(p)
  const id = newestOf(l, order)
  ok(`${tag} O4 my comment is at the newest end and in view`, l.text[l.ids.indexOf(id)].includes(text) && l.seen.includes(id), { id, seen: l.seen })
}

/* O5 */
async function reversing(p, tag, order, reload) {
  const other = order === 'newest-last' ? 'newest-first' : 'newest-last'
  const first = await look(p)
  ok(`${tag} O5 the control says what is shown`, first.label === LABEL[order], { label: first.label })
  if (first.label === null) return
  await p.type(INPUT, 'half typed')
  await p.click(CONTROL)
  await settled(p)
  const l = await look(p)
  ok(`${tag} O5 the control reverses the order and its words`, ordered(l, other) && l.label === LABEL[other], { seeds: seeds(l), label: l.label })
  ok(`${tag} O5 the account's setting is unchanged`, l.setting === order, { setting: l.setting })
  ok(`${tag} O5 a half-typed comment stays, unsent`, l.typed === 'half typed' && l.ids.length === first.ids.length, { typed: l.typed })
  ok(`${tag} O5 the control stays on screen`, l.controlSeen)
  await p.$eval(INPUT, (el) => { el.value = ''; el.dispatchEvent(new Event('input', { bubbles: true })) })
  await reload()
  const r = await look(p)
  ok(`${tag} O5 a reload keeps it`, ordered(r, other) && r.label === LABEL[other], { label: r.label })
  /* the person's choice here beats a change of the setting */
  const set = (v) => p.evaluate((v) => document.querySelector('#__nuxt').__vue_app__.config.globalProperties.$pinia._s.get('session').setViewPref('message_order', v), v)
  await p.focus(CONTROL)
  await p.keyboard.press('Enter')
  await settled(p)
  const back = await look(p)
  const kept = await p.evaluate((k) => localStorage.getItem(k), CHOICE)
  ok(`${tag} O5 Enter on the control reverses back, and no choice is kept`, ordered(back, order) && !kept, { label: back.label, kept })
  await set(other)
  await settled(p)
  const now = await look(p)
  ok(`${tag} O5 then a change of the setting shows at once`, ordered(now, other), { label: now.label })
}

async function run(browser, base, width, order) {
  const tag = `${width} ${order}`
  const { p, ctx, vp } = await openIssue(browser, base, width, order)
  const l = await look(p)
  ok(`${tag} O1 the comments and the box follow the setting`, ordered(l, order), { seeds: seeds(l), boxAbove: l.boxAbove })
  ok(`${tag} O1 no sideways scroll`, !l.xScroll)
  await inRow(p, tag, width)
  if (order === 'newest-last') ok(`${tag} O2 it opens at the newest comment, the box in view`, l.seen.includes(`seed-${N - 1}`) && l.boxSeen, { seen: l.seen, box: l.boxSeen })
  else await p.evaluate((s) => document.querySelector(s)?.scrollIntoView({ block: 'start' }), CONTROL)
  await shot(p, `${width}-${order}`)
  await reading(p, tag, order)
  await sending(p, tag, order)
  await reversing(p, tag, order, () => load(p, base, vp))
  ok(`${tag} no page error`, p.errors.length === 0, p.errors)
  await ctx.close()
}

/* O6: SPL-9230's collapsed parts, the discussion is the dialog's body */
async function full(browser, base, order) {
  const tag = `1440 full ${order}`
  const { p, ctx } = await openIssue(browser, base, 1440, order, { desc: true, fields: true, actions: true })
  const open = await look(p)
  ok(`${tag} O6 opens at the newest comment, box and control in view`, open.seen.includes(`seed-${N - 1}`) && open.boxSeen && open.controlSeen, { seen: open.seen, box: open.boxSeen, control: open.controlSeen })
  await shot(p, `full-${order}`)
  await reading(p, tag, order)
  const mid = await look(p)
  ok(`${tag} O6 the box stays in view in the middle of the list`, mid.boxSeen, { box: mid.boxSeen })
  await sending(p, tag, order)
  await ctx.close()
}

/* O7 */
async function long(browser, base, width, order) {
  const tag = `${width} ${order}`
  const { p, ctx } = await openIssue(browser, base, width, order, null, seedRows(LONG))
  const l = await look(p)
  const got = seeds(l)
  const newest = `seed-${LONG - 1}`
  ok(`${tag} O7 ${LONG} comments: the newest one is shown, at the newest end`, newestOf(l, order) === newest, { newest: newestOf(l, order) })
  ok(`${tag} O7 ${LONG} comments: every one is shown, in order`, got.length === LONG && ordered(l, order), { shown: got.length })
  if (order === 'newest-last') ok(`${tag} O7 it opens at the newest comment`, l.seen.includes(newest), { seen: l.seen })
  await ctx.close()
}

/* O8: round 2 of the review. New issue left the old issue's "shown once" mark
   behind, so the issue opened again kept its place instead of the newest end */
async function reopened(browser, base) {
  const tag = '1440 newest-last reopen'
  const { p, ctx } = await openIssue(browser, base, 1440, 'newest-last', null, seedRows(LONG))
  const newest = `seed-${LONG - 1}`
  /* away from the newest end, so only a fresh landing brings it back */
  await p.evaluate(() => document.querySelector('[data-msg-id="seed-3"]')?.scrollIntoView({ block: 'center' }))
  await settled(p)
  /* the open dialog lies over the New issue button: its own click, as the
     button runs it (startCreate with the issue still open) */
  await p.$eval('[data-test=issues-new]', (el) => el.click())
  const creating = await until(p, () => Boolean(document.querySelector('[data-test=issues-newrow-cancel]')))
  if (creating) await p.$eval('[data-test=issues-newrow-cancel]', (el) => el.click())
  await until(p, () => !document.querySelector('[data-test=issues-newrow-cancel]'))
  await p.click(`[data-test=issues-row][data-key="${KEY}"] .issues-c-key`)
  await p.waitForSelector(INPUT, { timeout: NAV })
  const back = await until(p, (id) => Boolean(document.querySelector(`[data-msg-id="${id}"]`)), newest)
  await settled(p)
  const l = await look(p)
  ok(`${tag} O8 New issue, Cancel, the issue again: it opens at the newest comment`, creating && back && l.seen.includes(newest), { creating, back, seen: l.seen })
  ok(`${tag} O8 no page error`, p.errors.length === 0, p.errors)
  await ctx.close()
}

/* O9: round 1 of the rewrite's review. The landing put the view back after any
   scroll it had not made itself */
async function obeys(browser, base, width) {
  const tag = `${width} newest-last`
  const newest = `seed-${LONG - 1}`
  const landed = (p) => until(p, () => window.__landedAt > 0)
  const up = await openIssue(browser, base, width, 'newest-last', null, seedRows(LONG), 'up')
  const came = await landed(up.p)
  await settled(up.p)
  const l = await look(up.p)
  ok(`${tag} O9 scrolled up at once after the opening: the place stays`, came && l.top === 0 && !l.seen.includes(newest), { came, top: l.top })
  await up.p.evaluate(() => { document.querySelector('[data-msg-id="seed-50"]').style.minHeight = '700px' })
  await settled(up.p)
  const later = await look(up.p)
  ok(`${tag} O9 also when a comment below grows`, came && later.top === 0, { top: later.top })
  ok(`${tag} O9 no page error`, up.p.errors.length === 0, up.p.errors)
  await up.ctx.close()
  const still = await openIssue(browser, base, width, 'newest-last', null, seedRows(LONG), 'grow')
  const grew = await landed(still.p)
  await settled(still.p)
  const end = await look(still.p)
  ok(`${tag} O9 a comment grows, the reader has not moved: the newest stays in view`, grew && end.seen.includes(newest), { grew, seen: end.seen })
  await still.ctx.close()
}

/* O10 */
async function few(browser, base, width, order) {
  const tag = `${width} ${order}`
  const empty = '[data-test=issues-comment-empty]'
  const none = await openIssue(browser, base, width, order, null, [])
  const shown = await until(none.p, (s) => document.querySelectorAll(s).length === 1, empty)
  const l = await look(none.p)
  ok(`${tag} O10 no comment: the empty text once, no control`, shown && l.ids.length === 0 && l.label === null, { shown, ids: l.ids, label: l.label })
  ok(`${tag} O10 no comment: the issue opens at its top`, l.top === 0, { top: l.top })
  ok(`${tag} O10 no comment: no page error`, none.p.errors.length === 0, none.p.errors)
  await none.ctx.close()
  const one = await openIssue(browser, base, width, order, null, seedRows(1))
  const o = await look(one.p)
  const noText = await one.p.evaluate((s) => !document.querySelector(s), empty)
  ok(`${tag} O10 one comment: the box beside it, the control shown`, o.ids.join() === 'seed-0' && o.boxAbove === (order === 'newest-first') && o.label === LABEL[order] && noText, { ids: o.ids, boxAbove: o.boxAbove, label: o.label, noText })
  ok(`${tag} O10 one comment: no page error`, one.p.errors.length === 0, one.p.errors)
  await one.ctx.close()
}

/* O11 on the narrowest phone in use */
async function narrow(browser, base) {
  const { p, ctx } = await openIssue(browser, base, 360, 'newest-first', null, seedRows(1))
  const r = await talkRow(p)
  ok('360 O11 the row fits: nothing overlaps, runs out or is cut', r.btn && r.over <= 0 && !r.cut && r.tabs[1].r <= r.btn.l && r.btn.r < r.clip.l && r.clip.r <= r.row.r + 1, r)
  await ctx.close()
}

const server = await startServer()
const browser = await puppeteer.launch({ executablePath: process.env.CHROME_PATH || '/usr/bin/google-chrome', headless: true, defaultViewport: null, args: CHROME_LAUNCH_ARGS })
try {
  for (const order of ['newest-first', 'newest-last']) {
    for (const width of [1440, 390]) await run(browser, server.base, width, order)
    await full(browser, server.base, order)
    for (const width of [1440, 390]) await long(browser, server.base, width, order)
    for (const width of [1440, 390]) await few(browser, server.base, width, order)
  }
  await reopened(browser, server.base)
  await narrow(browser, server.base)
  for (const width of [1440, 390]) await obeys(browser, server.base, width)
} finally {
  await browser.close()
  await server.stop()
}
const failed = results.filter((r) => !r.ok)
console.log(failed.length ? `FAIL: ${failed.length}/${results.length}` : `${results.length}/${results.length} checks passed`)
process.exit(failed.length ? 1 : 0)
