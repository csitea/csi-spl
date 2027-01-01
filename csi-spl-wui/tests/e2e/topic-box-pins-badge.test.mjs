// Spec 164 11.7 row D6 part 2 (SPL-10223): a pinned discussion shows the boxes
// it runs on, proved in Chrome on the mock tenant. Owner HUM-10, t1 5457039c
// msg 829c5b33 ("As far as I can see, this is not visible on mobile"): each
// case on a phone (390x844, touch) and on a desktop (1440x900).
//
// Twenty discussions of #alerts, all naming the reader, so each is a card in
// the channel's list and a line in the Flow. A is pinned to boxes the channel
// has, B to none of them, C has a box that left the workspace and a long name,
// D is not pinned.
//
//   1  the channel's list, 2 the Flow list, 3 the open discussion's header:
//      A's names, B's warning form, C cut inside its row, D nothing
//   4  the count: 20 pinned discussions, the list and the Flow, are ONE read
//      of the channel's pins and none per discussion; none pinned = no read;
//      a /t/ link opened directly reads its own discussion once
//   5  a member without tenant.settings and a demo visitor see the badge
//   6  Unpin and the badge goes, in the list and in the Flow, and stays gone
//      when the line is opened
//   7  Hebrew (right to left) and dark
//
// SPL-10321: the page's clock is pinned. The messages are of 2026-12-30 12:00Z;
// every case reads them a day later, same year (`12-30 12:19`), and the Flow
// (2) also a year on, 2027-01-01 (`2026-12-30 12:19`, SPL-1000), the longer
// date that squeezed the desktop line's badge to 6..20 px the first days of 2027.
//
// Red controls (planted in the source, seen red): the badge taken out of
// MessageCard (1), SideHitList (2), TopicPane (3); no warning form (1, 2, 3);
// a read per badge (4); the Flow's lines noted again on every change (6).
//
//   BASE_URL=<generated bundle> OUT=<dir> node tests/e2e/topic-box-pins-badge.test.mjs
import { mkdirSync, readFileSync } from 'node:fs'
import puppeteer from 'puppeteer-core'
import { startServer } from './lib/server.mjs'
import { CHROME_LAUNCH_ARGS } from './lib/viewport.mjs'
import { pinClock } from './lib/clock.mjs'

const NAV = Number(process.env.NAV_TIMEOUT ?? 90000)
const OUT = process.env.OUT || ''
if (OUT) mkdirSync(OUT, { recursive: true })
const words = (l) => JSON.parse(readFileSync(new URL(`../../i18n/locales/${l}.json`, import.meta.url), 'utf8')).topic.box_pins
const en = words('en')
const says = (w, boxes) => w.badge.replace('{boxes}', boxes)
const PHONE = { width: 390, height: 844, isMobile: true, hasTouch: true }
const DESK = { width: 1440, height: 900 }
const LONG = 'box-' + 'with-a-very-long-name-'.repeat(4) + 'end'
const BADGE = '[data-testid=topic-box-pins-badge]'
const HEAD = `[data-test=topic-head-row2] ${BADGE}`

/* an older card also shows its day (and another year's its year), which leaves the names less room */
const OLD = Date.parse('2026-12-30T12:00:00Z')
const CLOCKS = { 'same year': Date.parse('2026-12-31T12:00:00Z'), 'last year': Date.parse('2027-01-01T12:00:00Z') }
const two = (n) => String(n).padStart(2, '0')
const task = (n) => `c0de00${two(n)}-0000-4000-8000-000000000000`
const ROWS = Array.from({ length: 20 }, (_, i) => ({
  msg_id: `c0de00${two(i)}-1111-4111-8111-111111111111`, task_id: task(i), ts: new Date(OLD + i * 60_000).toISOString(),
  from: 'CLE-001', from_box: 'box-a', to: '@channel', kind: 'note', channel: 'alerts', is_parent: 1, body: `@HUM-1 discussion ${two(i)}`,
}))
const [A, B, C, D] = [19, 18, 17, 16].map(task)
const MIXED = { [A]: ['box-a', 'box-b'], [B]: ['box-desk'], [C]: ['box-a', LONG] }
const store = (pins, more = {}) => ({
  'spool.mock.extra-messages': JSON.stringify(ROWS), 'spool.mock.topic-box-pins': JSON.stringify(pins),
  'spool.mock.channel-box-pins': JSON.stringify({ alerts: ['box-a', 'box-b', LONG] }), 'spool.mock.box-pin-reads': '[]', ...more,
})

const results = []
const ok = (name, pass, ev) => {
  results.push(Boolean(pass))
  console.log(`  ${pass ? 'OK  ' : 'FAIL'} ${name}${pass || ev === undefined ? '' : ' ' + JSON.stringify(ev)}`)
}
const sleep = (ms) => new Promise((r) => setTimeout(r, ms))

async function open(view, path, seed, at = CLOCKS['same year']) {
  const p = await (await browser.createBrowserContext()).newPage()
  p.errors = []
  p.on('pageerror', (e) => p.errors.push(String(e).slice(0, 200)))
  await p.setViewport(view)
  await pinClock(p, 'UTC', at)
  await p.evaluateOnNewDocument((seed) => {
    try { for (const [k, v] of Object.entries(seed)) if (localStorage.getItem(k) === null) localStorage.setItem(k, v) } catch { /* about:blank */ }
  }, { 'spool.mock.session': JSON.stringify({ hum: 'HUM-1', email: 'dev@example.com', name: 'FirstName LastName', t: 't1' }), ...seed })
  await p.goto(srv.base + path, { waitUntil: 'networkidle2', timeout: NAV })
  await p.waitForSelector('.spool-shell', { timeout: NAV })
  return p
}
const done = (p) => p.browserContext().close()
const shot = async (p, name) => { if (OUT) await p.screenshot({ path: `${OUT}/badge-${name}.png` }) }
const reads = (p) => p.evaluate(() => JSON.parse(localStorage.getItem('spool.mock.box-pin-reads')))
const card = (t) => `.spool-main article.msg[data-opener=true][data-task-id="${t}"]`

/** A badge as a reader meets it: its name, form and words, and whether it is on screen, inside `row` and wide enough to read. */
async function badge(p, row, sel = BADGE) {
  const at = `${row} ${sel}`.trim()
  await p.waitForSelector(at, { visible: true, timeout: 8000 }).catch(() => null)
  return p.evaluate((at, row) => {
    const e = document.querySelector(at)
    if (!e) return null
    e.scrollIntoView({ block: 'center' })
    const r = e.getBoundingClientRect()
    const box = (row ? e.closest(row) : e.parentElement).getBoundingClientRect()
    const names = e.querySelector('.box-pins__names')
    const who = e.closest('.msg-meta')?.querySelector('.msg-author')
    return { who: who ? Math.round(who.getBoundingClientRect().width) : null, label: e.getAttribute('aria-label'), title: e.title, state: e.dataset.state, text: names.textContent, wide: Math.round(names.getBoundingClientRect().width),
      inside: r.left >= box.left - 0.5 && r.right <= box.right + 0.5 && r.left >= 0 && r.right <= innerWidth, cut: names.scrollWidth > names.clientWidth, scrolls: document.documentElement.scrollWidth > innerWidth }
  }, at, row)
}
const legible = (b) => b && b.inside && !b.scrolls && b.wide >= 24 && b.title === b.label
const pinned = (b, boxes, w = en) => legible(b) && b.state === 'pinned' && b.label === says(w, boxes) && b.text === boxes
const warned = (b, w = en) => legible(b) && b.state === 'none' && b.label === `${w.no_box} (box-desk)` && b.text === w.badge_none

/** Each Flow row by the discussion it points to. */
async function flowRows(p) {
  await p.click('[data-testid=sidebar-tab-flow]')
  await p.waitForSelector('[data-testid=left-entry]', { visible: true, timeout: 15000 })
  await sleep(500)
  const keys = await p.evaluate(() => document.querySelector('#__nuxt').__vue_app__.config.globalProperties.$pinia._s.get('flow').visible.map((l) => [l.task_id, l.key]))
  return (t) => `[data-testid=left-entry][data-key="${new Map(keys).get(t)}"]`
}

async function places(name, view) {
  const p = await open(view, '/channel/alerts', store(MIXED))
  let a = await badge(p, card(A))
  let b = await badge(p, card(B))
  let c = await badge(p, card(C))
  ok(`1 ${name}, channel list: the pinned card names its boxes`, pinned(a, 'box-a, box-b'), a)
  ok(`1 ${name}, channel list: no shared box = the warning form`, warned(b), b)
  ok(`1 ${name}, channel list: a long name is cut inside its row, the sender still named`, pinned(c, `box-a, ${LONG}`) && c.cut && c.who >= 48, c)
  ok(`1 ${name}, channel list: an unpinned card has none`, await p.$(card(D)) && !(await p.$(`${card(D)} ${BADGE}`)))
  await shot(p, `${name}-list`)
  await done(p)

  for (const [year, at] of Object.entries(CLOCKS)) {
    const f = await open(view, '/', store(MIXED), at)
    const row = await flowRows(f)
    ;[a, b, c] = [await badge(f, row(A)), await badge(f, row(B)), await badge(f, row(C))]
    ok(`2 ${name}, Flow, ${year}: the pinned line names its boxes`, pinned(a, 'box-a, box-b'), a)
    ok(`2 ${name}, Flow, ${year}: no shared box = the warning form`, warned(b), b)
    ok(`2 ${name}, Flow, ${year}: a long name is cut inside its row`, pinned(c, `box-a, ${LONG}`) && c.cut, c)
    ok(`2 ${name}, Flow, ${year}: an unpinned line has none`, await f.$(row(D)) && !(await f.$(`${row(D)} ${BADGE}`)))
    await shot(f, `${name}-flow-${year.replace(' ', '-')}`)
    ok(`2 ${name}, ${year}: no page errors`, !p.errors.length && !f.errors.length, [p.errors, f.errors])
    await done(f)
  }

  for (const [t, what, good] of [[A, 'names its boxes', (h) => pinned(h, 'box-a, box-b')], [B, 'the warning form', (h) => warned(h)], [C, 'a long name shows whole', (h) => pinned(h, `box-a, ${LONG}`) && !h.cut]]) {
    const h = await open(view, `/channel/alerts?topic=${t}`, store(MIXED))
    await h.waitForSelector('[data-test=topic-head-row2]', { visible: true, timeout: 15000 })
    const got = await badge(h, '', HEAD)
    ok(`3 ${name}, header: ${what}`, good(got), got)
    await shot(h, `${name}-header-${t === A ? 'pinned' : t === B ? 'none' : 'long'}`)
    await done(h)
  }
  const d = await open(view, `/channel/alerts?topic=${D}`, store(MIXED))
  await d.waitForSelector('[data-test=topic-head-row2]', { visible: true, timeout: 15000 })
  await sleep(1500)
  ok(`3 ${name}, header: an unpinned discussion has none`, !(await d.$(HEAD)))
  await done(d)
}

async function count(name, view) {
  const all = Object.fromEntries(ROWS.map((r) => [r.task_id, ['box-a']]))
  const p = await open(view, '/channel/alerts', store(all))
  await badge(p, card(A))
  /* a long list draws the rows near the viewport: walk it, so every card asks */
  const seen = new Set()
  for (let i = 0; i < 20; i++) {
    const at = card(task(19 - i))
    if (!(await p.$(at))) await p.evaluate(() => document.querySelector('.spool-main .feed-body')?.scrollBy(0, 400))
    await sleep(60)
    if (await badge(p, at)) seen.add(i)
  }
  await flowRows(p)
  const lines = await p.$$eval(`[data-testid=left-entry] ${BADGE}`, (e) => e.length)
  const got = await reads(p)
  ok(`4 ${name}: 20 pinned discussions, a card and a Flow line each`, seen.size === 20 && lines === 20, { cards: seen.size, lines })
  ok(`4 ${name}: they are one read of the channel's pins`, JSON.stringify(got) === '["channel alerts"]', got)
  await done(p)

  const none = await open(view, '/channel/alerts', store({}))
  await none.waitForSelector(card(A), { visible: true, timeout: 15000 })
  await sleep(1500)
  ok(`4 ${name}: none pinned = no read`, (await reads(none)).length === 0 && !(await none.$(BADGE)), await reads(none))
  await done(none)

  const link = await open(view, `/t/${A}`, store(MIXED))
  const h = await badge(link, '', HEAD)
  await sleep(1000)
  const asked = await reads(link)
  ok(`4 ${name}: a /t/ link shows it, with at most one read of its discussion`, pinned(h, 'box-a, box-b') && asked.filter((r) => r.startsWith('topic ')).length <= 1 && asked.length <= 2, { h, asked })
  await done(link)
}

async function whoSees() {
  for (const [who, me] of [['a member without tenant.settings', { role: 'developer', permissions: ['topics.read', 'notes.send', 'channels.edit'] }], ['a demo visitor', { role: 'demo_user', permissions: ['topics.read'] }]]) {
    const p = await open(PHONE, '/channel/alerts', store(MIXED, { 'spool.mock.me': JSON.stringify(me) }))
    const a = await badge(p, card(A))
    ok(`5 ${who} sees the badge`, pinned(a, 'box-a, box-b'), a)
    await p.touchscreen.tap(...await p.$eval(`${card(A)} [data-testid=msg-menu-btn]`, (e) => { const r = e.getBoundingClientRect(); return [r.left + r.width / 2, r.top + r.height / 2] }))
    await p.waitForSelector('[data-testid=msg-menu-copy]', { visible: true, timeout: 8000 })
    await sleep(600)
    ok(`5 ${who} has no Pin to box… in the menu`, !(await p.$('[data-testid$=-menu-topic-box-pins]')))
    await done(p)
  }
}

async function unpin() {
  const p = await open(DESK, '/channel/alerts', store(MIXED))
  const row = await flowRows(p)
  await badge(p, row(A))
  await p.click(row(A), { button: 'right' })
  await p.waitForSelector('[data-testid$=-menu-topic-box-unpin]', { visible: true, timeout: 8000 })
  await p.click('[data-testid$=-menu-topic-box-unpin]')
  const gone = (at) => p.waitForSelector(`${at} ${BADGE}`, { hidden: true, timeout: 5000 }).then(() => true, () => false)
  ok('6 Unpin takes the badge off the Flow line and the card', (await gone(row(A))) && (await gone(card(A))) && Boolean(await p.$(row(A))))
  /* watched all the time: a badge that comes back goes again with the next read of the list */
  await p.evaluate((at) => {
    window.__back = 0
    new MutationObserver(() => { if (document.querySelector(at)) window.__back++ }).observe(document.body, { childList: true, subtree: true })
  }, `${row(A)} ${BADGE}`)
  const unread = `${row(D)} [data-testid=left-entry-unread]`
  const was = Boolean(await p.$(unread))
  await p.click(row(D))
  await p.waitForSelector(unread, { hidden: true, timeout: 5000 })
  await sleep(1200)
  const back = await p.evaluate(() => window.__back)
  ok('6 opening another line does not bring it back, not for a moment', was && back === 0 && Boolean(await p.$(`${row(B)} ${BADGE}`)), { was, back })
  await done(p)
}

async function hebrewDark() {
  const he = words('he')
  const p = await open(PHONE, '/he/channel/alerts', store(MIXED, { 'spool-theme': 'dark' }))
  const [a, b] = [await badge(p, card(A)), await badge(p, card(B))]
  const page = await p.evaluate(() => [document.documentElement.dir, document.documentElement.dataset.theme])
  ok('7 Hebrew, dark: both forms, right to left', pinned(a, 'box-a, box-b', he) && warned(b, he) && page.join() === 'rtl,dark', { a, b, page })
  await shot(p, 'phone-he-dark')
  await done(p)
}

const srv = await startServer()
const browser = await puppeteer.launch({ executablePath: process.env.CHROME_PATH || '/usr/bin/google-chrome', headless: true, defaultViewport: null, args: CHROME_LAUNCH_ARGS })
try {
  for (const [name, view] of [['phone', PHONE], ['desktop', DESK]]) {
    await places(name, view)
    await count(name, view)
  }
  await whoSees()
  await unpin()
  await hebrewDark()
} finally {
  await browser.close()
  await srv.stop()
}
const good = results.filter(Boolean).length
console.log(`\ntopic-box-pins-badge: ${good}/${results.length} passed`)
process.exit(good === results.length ? 0 : 1)
