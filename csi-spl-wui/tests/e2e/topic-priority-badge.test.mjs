// Spec 150 row B8, case C312 (SPL-4583; panel D11: "a list sorted by priority
// with no visible value cannot be read"). Real browser, mock tenant, phone 390
// then desktop 1440, the #lobby fixture topic open in the topic pane, its
// opening card in the list:
//
//   C312  card badge   nobody set it: the card shows the default `P3`
//                      (SPL-9686); set 2: `P2`; set 5: `P5`; set 3: `P3`
//                      again. In the tab that set it and, from the live frame
//                      alone, in a second tab. The card has no checkbox: the
//                      label stands in the checkbox's place all the same.
//   C315  its place    (SPL-9686; owner HUM-10, t1 8359ccff, msg 5ee7ac63) a
//                      channel with one discussion per priority 1..5, sorted
//                      by last update and by priority: every card has its
//                      label, on the centre of its checkbox (1 px) and never
//                      in the header line; hover, focus and select show the
//                      checkbox instead (never both, never neither); a phone
//                      shows it until a selection starts, which moves nothing,
//                      and no text runs under it. Font sizes 1 and 5, titles
//                      and rows, right to left. The paused and pinned-new
//                      badges stay in the header line.
//
// Red control: run it on a tree without SPL-9686: red on every C315 place line.
//
// The value is set with B7's chooser (TopicPriorityChooser); the mock hub's
// fanout is a BroadcastChannel (spool-client-mock.mjs), so the two tabs are
// two pages of one browser context.
//
//   BASE_URL=<generated bundle> node tests/e2e/topic-priority-badge.test.mjs
import { createRequire } from 'node:module'
import { pathToFileURL } from 'node:url'
import { startServer } from './lib/server.mjs'
import { CHROME_LAUNCH_ARGS } from './lib/viewport.mjs'

const LIVE = 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa'
const CLAIMS = { hum: 'HUM-1', email: 'member@example.com', name: 'FirstName LastName', t: 't1' }
const PANE = '[data-test=topic-section]'
const CHOOSER = `${PANE} [data-testid=topic-priority]`
/* the topic's card in the list (pane 2), not the root card of the open pane */
const CARD = `.feed-body article.msg[data-task-id="${LIVE}"][data-opener=true]`

const results = []
function check(name, pass, ev) {
  results.push({ name, ok: pass })
  console.log(`  ${pass ? 'OK  ' : 'FAIL'} ${name}${pass || ev === undefined ? '' : ' ' + JSON.stringify(ev)}`)
}

async function launch() {
  const require = createRequire(import.meta.url)
  const href = pathToFileURL(require.resolve('puppeteer-core')).href
  const mod = await import(href)
  const puppeteer = mod.default ?? mod
  return puppeteer.launch({
    executablePath: process.env.CHROME_PATH || '/usr/bin/google-chrome',
    headless: true,
    defaultViewport: null,
    args: CHROME_LAUNCH_ARGS,
  })
}

const sleep = (ms) => new Promise((r) => setTimeout(r, ms))
const NAV = Number(process.env.NAV_TIMEOUT ?? 90000)

async function until(p, fn, ms = 8000, arg) {
  const t0 = Date.now()
  while (Date.now() - t0 < ms) {
    if (await p.evaluate(fn, arg)) return true
    await sleep(150)
  }
  return false
}

/* The card's badge as the reader sees it: '' when there is none, null without the card. */
const badge = (sel) => {
  const card = document.querySelector(sel)
  if (!card) return null
  const b = card.querySelector('[data-testid=topic-priority-badge]')
  return b ? { text: b.textContent.trim(), data: b.getAttribute('data-priority') || '' } : ''
}

/* wait until the card's badge reads `want` in tab p */
const shows = (p, want) => until(p, ([sel, w]) => document.querySelector(sel)?.querySelector('[data-testid=topic-priority-badge]')?.textContent.trim() === w, 8000, [CARD, want])

/* C315: one #alerts discussion per priority, 1..5; 3 is nobody's choice */
const NOW = Date.now()
const id = (n) => `96869686-9686-4968-8968-9686968696${String(n).padStart(2, '0')}`
const TOPICS = [1, 2, 3, 4, 5].map(id)
const LONG = 'a long line of text that wraps on a phone and reaches the left edge of the card on every row it takes, '.repeat(4)
const row = (n) => ({ v: 1, msg_id: id(n), task_id: id(n), ts: new Date(NOW - n * 600000).toISOString(), from: 'CLE-07', from_box: 'box-a', to: '@channel', kind: 'note', body: n % 2 ? `priority ${n}` : `priority ${n} ${LONG}`, channel: 'alerts', parent_task_id: null, is_parent: 1, files: [] })
const listCard = (task) => `.feed-body article.msg[data-msg-id="${task}"]`

/* A list card's label and checkbox as drawn, px from the card's top left:
   `at` = the label's centre, `box` = the checkbox's (null when not drawn). */
const place = (p, task, scroll = true) => p.evaluate(([sel, scroll]) => {
  const el = document.querySelector(sel)
  if (!el) return null
  if (scroll) el.scrollIntoView({ block: 'center' })
  const c = el.getBoundingClientRect()
  const mid = (r) => ({ x: r.left + r.width / 2 - c.left, y: r.top + r.height / 2 - c.top })
  const hits = (a, b) => a.left < b.right - 0.5 && b.left < a.right - 0.5 && a.top < b.bottom - 0.5 && b.top < a.bottom - 0.5
  const seen = (e) => {
    for (let n = e; n && n !== el; n = n.parentElement) {
      const s = getComputedStyle(n)
      if (s.opacity !== '1' || s.visibility !== 'visible' || s.display === 'none') return false
    }
    return Boolean(e?.getClientRects().length)
  }
  const label = el.querySelector('[data-testid=topic-priority-badge]')
  const box = el.querySelector('[data-test=topic-select-box]')
  const l = label?.getBoundingClientRect()
  /* every line of text under the header, by its own rects */
  const lines = []
  for (const part of el.querySelectorAll('.msg-main > :not(.msg-meta)')) {
    const range = document.createRange()
    range.selectNodeContents(part)
    lines.push(...range.getClientRects())
  }
  const under = l ? document.elementFromPoint(l.left + l.width / 2, l.top + l.height / 2) : null
  return {
    text: label?.textContent.trim() || '',
    name: label?.getAttribute('aria-label') || '',
    inHead: Boolean(label?.closest('.msg-meta')),
    labelSeen: seen(label),
    boxSeen: seen(box),
    at: l ? mid(l) : null,
    box: box ? mid(box.getBoundingClientRect()) : null,
    inside: Boolean(l) && l.top >= c.top - 0.5 && l.bottom <= c.bottom + 0.5 && l.left >= c.left - 0.5,
    offAvatar: Boolean(l) && !hits(l, el.querySelector(':scope > .avatar').getBoundingClientRect()),
    offText: Boolean(l) && lines.length > 0 && !lines.some((r) => hits(l, r)),
    takesPointer: Boolean(label) && Boolean(under) && label.contains(under),
    card: { w: c.width, h: c.height },
    textLeft: Math.min(...lines.map((r) => r.left)) - c.left,
  }
}, [listCard(task), scroll])
const same = (a, b) => Boolean(a && b) && Math.abs(a.x - b.x) <= 1 && Math.abs(a.y - b.y) <= 1
/* the label alone, and the checkbox alone */
const labelOnly = (g) => g.labelSeen && !g.boxSeen
const boxOnly = (g) => g.boxSeen && !g.labelSeen

/* A tab signed in to the mock, with the fixture topic open in the topic pane. */
async function openTab(browser, base, width) {
  const p = await browser.newPage()
  const phone = width < 600
  await p.setViewport({ width, height: phone ? 844 : 900, isMobile: phone, hasTouch: phone })
  await p.evaluateOnNewDocument((claims) => {
    window.__errs = []
    window.addEventListener('error', (e) => window.__errs.push(String(e.message || '')))
    try { localStorage.setItem('spool.mock.session', JSON.stringify(claims)) } catch { /* about:blank */ }
  }, CLAIMS)
  await p.goto(`${base}/`, { waitUntil: 'load', timeout: NAV })
  await p.waitForSelector('[data-testid=sidebar-rail]', { timeout: NAV })
  await p.evaluate(async (to) => {
    await document.querySelector('#__nuxt').__vue_app__.config.globalProperties.$router.push(to)
  }, `/lobby?topic=${LIVE}`)
  await p.waitForSelector(`${CHOOSER} select[data-testid=topic-priority-select]`, { timeout: 15000 })
  await p.waitForSelector(CARD, { timeout: 15000 })
  return p
}

/* the acting tab in front (a hidden headless page does not paint), then pick
   the priority from the native <select> dropdown (SPL-7386) */
async function clickValue(p, n) {
  await p.bringToFront()
  await p.select(`${CHOOSER} select[data-testid=topic-priority-select]`, String(n))
}

async function run(browser, base, width) {
  const tag = width < 600 ? `phone ${width}` : `desktop ${width}`
  const a = await openTab(browser, base, width)
  const b = await openTab(browser, base, width)
  check(`${tag}: C312 a topic nobody set: its card shows the default P3 in both tabs`,
    (await shows(a, 'P3')) && (await shows(b, 'P3')),
    { a: await a.evaluate(badge, CARD), b: await b.evaluate(badge, CARD) })

  /* the open discussion's own first card: no checkbox, the same place */
  const pane = await a.evaluate((sel) => {
    const el = document.querySelector(sel)
    const l = el?.querySelector('[data-testid=topic-priority-badge]')?.getBoundingClientRect()
    if (!l) return null
    const c = el.getBoundingClientRect()
    return { box: Boolean(el.querySelector('[data-test=topic-select-box]')), x: l.left + l.width / 2 - c.left, y: l.top + l.height / 2 - c.top, h: c.height }
  }, `${PANE} article.msg[data-task-id="${LIVE}"][data-opener=true]`)
  const [cx, cy] = width < 600 ? [9.5, 60] : [24, 60]
  check(`${tag}: C312 a card without a checkbox: the label stands in the checkbox's place`,
    Boolean(pane) && !pane.box && Math.abs(pane.x - cx) <= 1.5 && Math.abs(pane.y - Math.max(pane.h / 2, cy)) <= 1.5, pane)

  /* the card's size, its text and its time in tab b, which hears a new value late */
  const layout = () => b.evaluate((sel) => [sel, `${sel} .msg-main > :not(.msg-meta)`, `${sel} .msg-time`].map((s) => {
    const r = document.querySelector(s).getBoundingClientRect()
    const c = document.querySelector(sel).getBoundingClientRect()
    return [r.left - c.left, r.top - c.top, r.width, r.height].map(Math.round).join()
  }).join(' '), CARD)
  const early = await layout()
  for (const n of [2, 5]) {
    await clickValue(a, n)
    const inA = await shows(a, `P${n}`)
    check(`${tag}: C312 set ${n}: the card shows P${n} in the tab that set it`,
      inA && (await a.evaluate(badge, CARD))?.data === String(n), await a.evaluate(badge, CARD))
    const inB = await shows(b, `P${n}`)
    check(`${tag}: C312 set ${n}: the other tab's card shows P${n} from the live frame`, inB, await b.evaluate(badge, CARD))
  }

  const late = await layout()
  check(`${tag}: C312 a priority that arrives late moves nothing on the card`, early === late, { early, late })

  await clickValue(a, 3)
  const backA = await shows(a, 'P3')
  const backB = await shows(b, 'P3')
  check(`${tag}: C312 set back to 3: P3 in both tabs`, backA && backB,
    { a: await a.evaluate(badge, CARD), b: await b.evaluate(badge, CARD) })

  const errs = [...await a.evaluate(() => window.__errs || []), ...await b.evaluate(() => window.__errs || [])]
    .filter((e) => !/dynamically imported module/.test(e))
  check(`${tag}: no window error`, errs.length === 0, { errs })
  await a.close()
  await b.close()
}

/* ---- C315 ---------------------------------------------------------------- */

async function openList(browser, base, width) {
  const ctx = await browser.createBrowserContext()
  const p = await ctx.newPage()
  const phone = width < 600
  await p.setViewport({ width, height: phone ? 844 : 900, isMobile: phone, hasTouch: phone })
  await p.evaluateOnNewDocument((claims, extra, prio) => {
    window.__errs = []
    window.addEventListener('error', (e) => window.__errs.push(String(e.message || '')))
    try {
      localStorage.setItem('spool.mock.session', JSON.stringify(claims))
      localStorage.setItem('spool.mock.extra-messages', JSON.stringify(extra))
      localStorage.setItem('spool.mock.priorities', JSON.stringify(prio))
    } catch { /* about:blank */ }
  }, CLAIMS, [1, 2, 3, 4, 5].map(row), { [id(1)]: 1, [id(2)]: 2, [id(4)]: 4, [id(5)]: 5 })
  await p.goto(`${base}/channel/alerts`, { waitUntil: 'networkidle2', timeout: NAV })
  await p.waitForSelector(listCard(id(5)), { timeout: NAV })
  await p.waitForSelector('[data-testid=topic-list-control]', { timeout: 10000 })
  return { ctx, p }
}

async function sortBy(p, value) {
  if (await p.$eval('[data-testid=topic-list-control]', (el) => el.getAttribute('data-sort')) === value) return
  if (!await p.$('[data-testid=topic-list-sort-group]')) await p.click('[data-testid=topic-list-sort]')
  await p.waitForSelector(`[data-testid=topic-list-sort-${value}]`, { timeout: 5000 })
  await p.click(`[data-testid=topic-list-sort-${value}]`)
  await p.keyboard.press('Escape')
  await p.waitForFunction((v) => document.querySelector('[data-testid=topic-list-control]')?.getAttribute('data-sort') === v, { timeout: 5000 }, value)
  /* the keyboard's focus and the pointer off the cards */
  await p.evaluate(() => document.activeElement?.blur())
  await p.mouse.move(1, 1)
  await sleep(300)
}

const clip = (p, m) => p.evaluate((m) => document.querySelector(`[data-testid=card-clip-${m}]`)?.click(), m).then(() => sleep(300))
const root = (p, name, value) => p.evaluate(([n, v]) => document.documentElement.setAttribute(n, v), [name, value]).then(() => sleep(300))
const all = async (p, scroll = true) => { const out = []; for (const t of TOPICS) out.push(await place(p, t, scroll)); return out }

/* the pictures of the READY: SHOT_DIR=<dir>, light and dark */
async function shot(p, name) {
  if (!process.env.SHOT_DIR) return
  for (const theme of ['dark', 'light']) {
    await root(p, 'data-theme', theme)
    await p.screenshot({ path: `${process.env.SHOT_DIR}/${name}-${theme}.png` })
  }
  await root(p, 'data-theme', 'dark')
}

/* the first discussion ticked: by its box on a desktop, from its menu on a phone */
async function startSelecting(p, phone) {
  if (!phone) await p.$eval(`${listCard(id(1))} [data-test=topic-select-box]`, (e) => e.click())
  else {
    await p.$eval(`${listCard(id(1))} [data-testid=msg-menu-btn]`, (e) => e.click())
    await p.waitForSelector('[data-testid=msg-menu-topic-select]', { visible: true, timeout: 5000 })
    await p.$eval('[data-testid=msg-menu-topic-select]', (e) => e.click())
  }
  await p.waitForSelector(`${listCard(id(1))}.msg--ticked`, { timeout: 5000 })
  await p.evaluate(() => document.activeElement?.blur())
  await p.mouse.move(1, 1)
  await sleep(300)
}

async function resting(p, tag, phone) {
  for (const sort of ['last', 'priority']) {
    await sortBy(p, sort)
    const g = await all(p)
    check(`${tag}: C315 sorted by ${sort}: every card shows its label, P1 to P5, and no checkbox`, g.every((x, i) => x && x.text === `P${i + 1}` && labelOnly(x)), g)
    if (phone) check(`${tag}: C315 sorted by ${sort}: the text starts 19 px into the card, 25 from the screen edge (SPL-10192)`, g.every((x) => Math.abs(x.textLeft - 19) <= 1), g.map((x) => x.textLeft))
    check(`${tag}: C315 sorted by ${sort}: no label in the header line; it takes no pointer; a screen reader reads "Priority Pn"`, g.every((x, i) => !x.inHead && !x.takesPointer && x.name === `Priority P${i + 1}`), g)
    if (!phone) check(`${tag}: C315 sorted by ${sort}: the label's centre is the checkbox's (1 px)`, g.every((x) => same(x.at, x.box)), g)
    await shot(p, `${tag.replace(' ', '-')}-${sort}-plain`)
  }
  for (const mode of ['titles', 'rows']) {
    await clip(p, mode)
    for (const size of ['1', '5', '3']) {
      await root(p, 'data-font-size', size)
      const g = await all(p)
      check(`${tag}: C315 ${mode}, font size ${size}: the label is inside its card, off the avatar and the text`, g.every((x) => x.inside && x.offAvatar && x.offText), g)
    }
  }
}

async function swapsOnDesktop(p, tag) {
  await p.hover(`${listCard(id(3))} .msg-body`)
  await sleep(200)
  /* no scroll: it would move another card under the pointer */
  const h = await all(p, false)
  check(`${tag}: C315 hover: the checkbox instead of the label, on that card only`, h.every((x, i) => (i === 2 ? boxOnly(x) : labelOnly(x))), h)
  await shot(p, `${tag.replace(' ', '-')}-hover`)
  await p.mouse.move(1, 1)
  await p.focus(listCard(id(4)))
  await sleep(200)
  const f = await all(p)
  check(`${tag}: C315 keyboard focus: the checkbox instead of the label, on that card only`, f.every((x, i) => (i === 3 ? boxOnly(x) : labelOnly(x))), f)
  await p.evaluate(() => document.activeElement?.blur())
}

/* the other badges stay in the header line: my own new discussion, then paused */
async function headBadges(p, tag) {
  const mine = await p.evaluate(async () => {
    const ch = document.querySelector('#__nuxt').__vue_app__.config.globalProperties.$pinia._s.get('channel')
    return (await ch.send('my own new discussion', undefined, undefined, undefined, 1)).msg_id
  })
  await p.waitForSelector(`${listCard(mine)} .msg-meta > [data-test=topic-pinned-new]`, { timeout: 5000 }).catch(() => {})
  /* the live frame of a pause, as another tab's */
  await p.evaluate((task_id) => {
    const bc = new BroadcastChannel('spool.mock.live')
    bc.postMessage({ type: 'topic_paused', task_id, paused: true, paused_by: 'HUM-1', paused_at: new Date().toISOString(), pause_reason: '' })
    bc.close()
  }, await p.$eval(listCard(mine), (e) => e.getAttribute('data-task-id')))
  await p.waitForSelector(`${listCard(mine)} [data-testid=paused-badge]`, { timeout: 5000 }).catch(() => {})
  const inHead = (sel) => p.evaluate((s) => Boolean(document.querySelector(s)?.getClientRects().length), `${listCard(mine)} .msg-meta ${sel}`)
  const got = { paused: await inHead('[data-testid=paused-badge]'), fresh: await inHead('[data-test=topic-pinned-new]'), label: await place(p, mine) }
  check(`${tag}: C315 the paused and the pinned-new badges stay in the header line, the label in its place`,
    got.paused && got.fresh && got.label?.text === 'P3' && !got.label.inHead && labelOnly(got.label), got)
}

async function placed(browser, base, width) {
  const phone = width < 600
  const tag = phone ? `phone ${width}` : `desktop ${width}`
  const { ctx, p } = await openList(browser, base, width)
  await resting(p, tag, phone)
  if (!phone) await swapsOnDesktop(p, tag)
  const before = await all(p)
  await startSelecting(p, phone)
  const s = await all(p)
  check(`${tag}: C315 selecting: every card shows its checkbox and no label`, s.every(boxOnly), s)
  check(`${tag}: C315 selecting: the checkbox stands where the label stood (1 px)`, s.every((x, i) => same(x.box, before[i].at)), { before, s })
  check(`${tag}: C315 selecting moves nothing: the cards keep their size, the text its left edge`, s.every((x, i) => Math.abs(x.card.h - before[i].card.h) <= 0.5 && Math.abs(x.textLeft - before[i].textLeft) <= 0.5), { before, s })
  await shot(p, `${tag.replace(' ', '-')}-selecting`)
  await root(p, 'dir', 'rtl')
  const rs = await all(p)
  await p.keyboard.press('Escape')
  await p.waitForFunction(() => !document.querySelector('.msg--ticked'), { timeout: 5000 })
  await p.evaluate(() => document.activeElement?.blur())
  await sleep(300)
  const rl = await all(p)
  check(`${tag}: C315 right to left: the label again, at the checkbox's place on the right, off the text`,
    rl.every((x, i) => labelOnly(x) && x.at.x > x.card.w / 2 && same(x.at, rs[i].box) && x.offText), { rs, rl })
  await root(p, 'dir', 'ltr')
  await headBadges(p, tag)
  const errs = (await p.evaluate(() => window.__errs || [])).filter((e) => !/dynamically imported module/.test(e))
  check(`${tag}: C315 no window error`, errs.length === 0, { errs })
  await ctx.close()
}

const server = await startServer()
const browser = await launch()
let code = 0
try {
  for (const w of [390, 360, 1440]) {
    await run(browser, server.base, w)
    await placed(browser, server.base, w)
  }
} catch (e) {
  console.error(e)
  code = 1
} finally {
  await browser.close()
  await server.stop()
}
const failed = results.filter((r) => !r.ok)
console.log(`\ntopic-priority-badge: ${results.length - failed.length}/${results.length} passed`)
if (failed.length || code) process.exit(1)
