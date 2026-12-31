// Spec 086 T002 (owner HUM-10, t1 6a249c48, msg e5a70a0a: "sender and receiver
// on the first line of a message card"): on a phone a card's header is two
// lines, who (sender -> recipient) above, what and when below.
//
// At 390 and 360 px, touch, on #lobby and a topic (AC numbers: the spec):
//   AC1 an agent id (before "@") is never cut; AC2 the time, Add emoji and the
//   menu start below the sender; AC3 both buttons >= 44 px, the count "N >>";
//   AC4 a DM shows the sender alone, a task card the arrow and the recipient;
//   AC5 a long box name gives way, its agent id does not.
// Also: the crowded card (typed-by, seat, edited), Hebrew (right to left) and
// text at 200 %, where the recipient wraps under the sender with its arrow; and
// the machine badge (spec 164 11.7) of a pinned discussion: at 200 % the date and
// HH:MM of an earlier day stand whole beside it, at 100 % it is readable.
// No expectation depends on a font's width: whether two ids fit side by side is
// computed from what the page measures; one row surely fits, one surely does not.
//
// Run: BASE_URL=<generated bundle> pnpm run test:e2e phone-card-header
//      SHOTS=<dir> also keeps the screenshots
import { join } from 'node:path'
import puppeteer from 'puppeteer-core'
import { startServer } from './lib/server.mjs'
import { pinClock } from './lib/clock.mjs'
import { CHROME_LAUNCH_ARGS } from './lib/viewport.mjs'

const NAV_TIMEOUT = Number(process.env.NAV_TIMEOUT ?? 60000)
const SHOTS = process.env.SHOTS || ''
const TOPIC = '/t/bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb'
const LONG = 'e0860001-0000-4000-8000-000000000001'
const WIDE = LONG.slice(0, -1) + 3
/* longer than the header at any font, so it is always the part that gives way */
const BOX = 'box-desk-with-a-name-that-is-longer-than-the-whole-header-of-a-card'
const row = (n, more) => ({ v: 1, msg_id: LONG.slice(0, -1) + n, task_id: `e0860002-0000-4000-8000-00000000000${n}`,
  ts: `2026-09-18T10:1${n}:00Z`, kind: 'note', body: 'a long box name', files: [], channel: 'lobby', parent_task_id: null, ...more })
const EXTRA = [
  row(1, { from: 'CLE-07', from_box: BOX, to: 'CLE-77804', to_box: BOX }),
  row(2, { from: 'CLE-07', from_box: 'box-a', typed_by: 'HUM-1', to: 'CLE-11', to_box: 'box-desk', responsible: 'CLE-11@box-desk', edited_at: '2026-09-18T10:20:00Z' }),
  /* at 200 % each id fits the line (under its 70vw cap), the two together never do */
  row(3, { from: 'CLE-70000001', from_box: BOX, to: 'CLE-70000002', to_box: BOX }),
]
/* discussions of #alerts: pinned to two boxes of the channel, to none of them, not pinned, and one with a tag, reactions and replies too */
const PINS = { 4: ['box-a', 'box-b'], 5: ['box-desk'], 7: ['box-a', 'box-b'] }
const pin = (n, more) => row(n, { from: 'CLE-001', from_box: 'box-a', to: '@channel', channel: 'alerts', is_parent: 1, body: '@HUM-1 a discussion', ...more })
EXTRA.push(pin(4), pin(5), pin(6), pin(7, {
  edited_at: '2026-09-18T10:20:00Z', reactions: ['👍', '🎉'].map((emoji) => ({ emoji, actors: ['CLE-07'] })) }),
{ ...pin(7), msg_id: row(8).msg_id, is_parent: 0, ts: '2026-09-18T11:00:00Z', body: 'a reply, so the card has its count' })
const STORE = {
  'spool.mock.extra-messages': EXTRA, 'spool.mock.channel-box-pins': { alerts: ['box-a', 'box-b'] },
  'spool.mock.topic-box-pins': Object.fromEntries(Object.entries(PINS).map(([n, boxes]) => [row(n).task_id, boxes])),
}

const results = []
const ok = (name, pass, ev) => {
  results.push(Boolean(pass))
  console.log(`  ${pass ? 'OK  ' : 'FAIL'} ${name}${pass ? '' : ' ' + JSON.stringify(ev)}`)
}

/** Every card on screen or below it: its names, and where the header's parts stand. */
const cardsOf = (p) => p.evaluate(() => [...document.querySelectorAll('article.msg[data-msg-id]')].filter((c) => c.getClientRects().length).map((c) => {
  const box = (el) => { const r = el?.getClientRects().length ? el.getBoundingClientRect() : null; return r && { l: r.left, r: r.right, t: r.top, b: r.bottom, w: r.width, h: r.height } }
  const cut = (el) => (el ? el.scrollWidth > el.clientWidth : null)
  const names = [...c.querySelectorAll('.msg-meta .msg-author')].map((el) => {
    const id = el.querySelector('.msg-author__id')
    const at = el.querySelector('.msg-author__box')
    return { text: el.textContent, at: box(el), id: box(id), box: box(at), idCut: cut(id || el), boxCut: cut(at) }
  })
  return { id: c.dataset.msgId, card: box(c), room: box(c.querySelector('.msg-meta')).w, names, arrow: box(c.querySelector('.msg-to-arrow')), time: box(c.querySelector('.msg-time')),
    emoji: box(c.querySelector('[data-testid=msg-emoji-btn]')), menu: box(c.querySelector('[data-testid=msg-menu-btn]')),
    count: c.querySelector('[data-test=topic-replies]:not([data-zero])')?.textContent.trim() }
}))

async function open(browser, base, path, vp, scale = '') {
  const p = await browser.newPage()
  await pinClock(p) /* 09-18 is an earlier day of the same year on any day this runs */
  await p.evaluateOnNewDocument((all) => { try { for (const k in all) localStorage.setItem(k, JSON.stringify(all[k])) } catch { /* about:blank */ } }, STORE)
  await p.setViewport({ ...vp, isMobile: true, hasTouch: true, deviceScaleFactor: 2 })
  await p.goto(base + path, { waitUntil: 'networkidle2', timeout: NAV_TIMEOUT })
  await p.waitForSelector('article.msg[data-msg-id] [data-testid=msg-menu-btn]', { timeout: NAV_TIMEOUT })
  if (scale) await p.evaluate((s) => { document.documentElement.style.fontSize = s }, scale)
  await p.evaluate(() => new Promise((r) => requestAnimationFrame(() => requestAnimationFrame(r))))
  return p
}

/** AC1-AC3 on every card of the page, plus: nothing of the header leaves the card. */
function judge(tag, cards) {
  const bad = (f) => cards.filter((c) => !f(c))
  ok(`${tag} AC1 no agent id is cut`, cards.length && !bad((c) => c.names.every((n) => !n.idCut)).length, bad((c) => c.names.every((n) => !n.idCut)))
  const below = (c) => [c.time, c.emoji, c.menu].every((x) => x && x.t >= c.names[0].at.b)
  ok(`${tag} AC2 the time, Add emoji and the menu are below the sender`, !bad(below).length, bad(below))
  const oneLine = (c) => Math.abs((c.menu.t + c.menu.b) - (c.time.t + c.time.b)) <= 4 && Math.abs(c.menu.t - c.emoji.t) <= 1
  ok(`${tag} AC2 and share one line (SPL-4731: the menu never drops alone)`, !bad(oneLine).length, bad(oneLine))
  const tap = (c) => [c.emoji, c.menu].every((x) => x.w >= 44 && x.h >= 44) && (!c.count || /^(\d+\/)?\d+ >>$/.test(c.count))
  ok(`${tag} AC3 both buttons are 44 px or more, the count reads "N >>"`, !bad(tap).length, bad(tap))
  const inside = (c) => [...c.names.map((n) => n.at), c.time, c.menu].every((x) => x.l >= c.card.l - 0.5 && x.r <= c.card.r + 0.5)
  ok(`${tag} the header stays inside the card`, !bad(inside).length, bad(inside))
}

/** The recipient stands beside the sender when both whole ids fit the line, else under it; `sure`: the form this row must have. */
function placed(tag, c, sure) {
  const [from, to] = c.names
  const gap = Math.max(to.at.l - c.arrow.r, c.arrow.l - to.at.r) /* the same in both forms, mirrored in Hebrew */
  const need = (from.id || from.at).w + 2 + c.arrow.w + gap + (to.id || to.at).w /* 2: the 4 px gap less the arrow's -2 px margin */
  const under = need > c.room
  const isUnder = to.at.t >= from.at.b - 0.5
  ok(`${tag} the recipient is ${under ? 'under' : 'beside'} the sender, the arrow with it`,
    isUnder === under && (sure === undefined || under === sure) && c.arrow.t < to.at.b && c.arrow.b > to.at.t, { need, sure, ...c })
}

/** The second line of the discussions of #alerts: is each part of the time whole, how much of the badge's names shows. */
async function badges(browser, base, vp, scale) {
  const p = await open(browser, base, '/channel/alerts', vp, scale)
  const tag = `${vp.width} badge ${scale ? '200%' : '100%'}`
  await p.waitForFunction((n) => document.querySelectorAll('article.msg [data-testid=topic-box-pins-badge]').length >= n, { timeout: NAV_TIMEOUT }, 3)
  judge(tag, await cardsOf(p))
  for (const [n, what, state] of [[4, 'two boxes', 'pinned'], [5, 'No box', 'none'], [6, 'no badge']]) {
    const got = await p.evaluate((id) => {
      const c = document.querySelector(`article.msg[data-msg-id="${id}"]`)
      const rect = (sel) => c.querySelector(`.msg-meta ${sel}`)?.getBoundingClientRect()
      const time = rect('.msg-time')
      const mid = (r) => (r.top + r.bottom) / 2
      const whole = (r) => Boolean(r) && r.left >= time.left - 0.5 && r.right <= time.right + 0.5 && Math.abs(mid(r) - mid(time)) <= 4
      return { text: c.querySelector('.msg-time').textContent.trim(), w: time.width, day: whole(rect('.msg-time__day')), hm: whole(rect('.msg-time__hm')),
        state: c.querySelector('.box-pins')?.dataset.state, badge: rect('.box-pins')?.width, names: rect('.box-pins__names')?.width }
    }, row(n).msg_id)
    ok(`${tag}, ${what}: the date and HH:MM are both visible`, got.state === state && /^09-18 \d\d:\d\d$/.test(got.text) && got.day && got.hm, got)
    if (state && !scale) ok(`${tag}, ${what}: and the badge is readable`, got.names >= 24, got)
  }
  await p.evaluate(() => document.querySelector('.msg-meta .box-pins--none')?.scrollIntoView({ block: 'center' }))
  if (SHOTS) await p.screenshot({ path: join(SHOTS, `phone-card-header-${tag.replace(/\W+/g, '-')}.png`) })
  await p.close()
}

const server = await startServer()
const browser = await puppeteer.launch({ executablePath: process.env.CHROME_PATH || '/usr/bin/google-chrome', headless: true, args: CHROME_LAUNCH_ARGS })
try {
  for (const vp of [{ width: 390, height: 844 }, { width: 360, height: 780 }]) {
    for (const [name, path, scale] of [['lobby', '/lobby'], ['topic', TOPIC], ['he', '/he/lobby'], ['200%', '/lobby', '32px']]) {
      const p = await open(browser, server.base, path, vp, scale)
      const cards = await cardsOf(p)
      const tag = `${vp.width} ${name}`
      judge(tag, cards)
      const long = cards.find((c) => c.id === LONG)
      if (long) {
        const [from, to] = long.names
        ok(`${tag} AC5 a long box name gives way, small, right after its whole agent id`,
          from.boxCut && !from.idCut && !to.idCut && from.box?.l >= from.id?.r - 0.5 && from.text === `CLE-07@${BOX}`, long)
        placed(`${tag} short ids:`, long, scale ? undefined : false)
        placed(`${tag} long ids:`, cards.find((c) => c.id === WIDE), scale ? true : undefined)
      }
      if (name === 'lobby') console.log(`  INFO ${tag}: ${cards.filter((c) => c.card.b > 0 && c.card.t < vp.height).length} cards on screen`)
      if (name === 'topic') ok(`${tag} AC4 a task card shows the arrow and the recipient`, cards.some((c) => c.arrow && c.names.length === 2), cards)
      if (SHOTS) await p.screenshot({ path: join(SHOTS, `phone-card-header-${tag.replace(/\W+/g, '-')}.png`) })
      await p.close()
    }
    const dm = await open(browser, server.base, '/dm/GRK-03@box-a', vp)
    const cards = await cardsOf(dm)
    judge(`${vp.width} dm`, cards)
    ok(`${vp.width} dm AC4 the sender alone: no arrow, no recipient`, cards.every((c) => !c.arrow && c.names.length === 1), cards)
    await dm.close()
    for (const scale of ['', '32px']) await badges(browser, server.base, vp, scale)
  }
} finally {
  await browser.close()
  await server.stop()
}
const failed = results.filter((r) => !r).length
console.log(`\nphone-card-header: ${results.length - failed}/${results.length} passed`)
process.exit(failed ? 1 : 0)
