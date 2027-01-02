// SPL-10430 (owner HUM-10, t1 topic ca30bb92, 2027-01-02): "The same swipe on
// the left in the issues comment section should hide that particular comment,
// regardless of whether it has been hidden by the author of that comment or by
// somebody else ... specific for me and me only, and it should be stored
// somewhere in the local cache (aka not in the database)", "after the
// discussion has been archived, this swipe, the data ... should be removed from
// the cache" and "it should persist between the logout and login sessions".
//
// On the mock tenant, issue SPL-1, real touch events, 390 px unless named:
//   H1 a comment of another author, left-swiped: gone, one line, no archive;
//      still so after a reload; a tap on the line brings it back
//   H2 a mirrored comment hides with its source pill; the count of comments
//      and the "No comments" text do not change when all are hidden
//   H3 the same with the newest comment at the top; 360 px: no sideways scroll
//   H4 a right-to-left page: the swipe is mirrored
//   H5 desktop, the issue as a dialog: Hide from flow in the menu with its key,
//      Shift + H on the comment, Enter on the line; the dialog stays open
//   H6 a link straight to a hidden reply of a topic shows it
//   H7 the link of a hidden comment (/m/<id>) opens the issue and shows it
//   M1 the list kept before SPL-10430 part 2 still hides, and is now the member's
//   M2 signed out and in again: still hidden; another member: nothing hidden,
//      and the first one's list is still there
//   M3 two tabs of one browser: no hide is lost, both show the same
//   A1 a topic archived here: Undo keeps its marks; without Undo they go, and
//      those of another discussion stay
//   A2 an issue archived elsewhere (the hub's frame): its marks go
//   A3 an archived issue read from a link: its marks go
//   A4 (in A1) an archived topic read by the Archive page: its marks go
// Every wait is an assertion (skill e2e-no-swallowed-waits).
//
// Run:
//   BASE_URL=<generated bundle> node tests/e2e/issue-comment-hide.test.mjs
//   OUT=<dir> ... also writes phone screenshots, light and dark
import { createRequire } from 'node:module'
import { pathToFileURL } from 'node:url'
import { mkdirSync } from 'node:fs'
import { startServer } from './lib/server.mjs'
import { CHROME_LAUNCH_ARGS } from './lib/viewport.mjs'

const NAV = Number(process.env.NAV_TIMEOUT ?? 60000)
const OUT = process.env.OUT || ''
if (OUT) mkdirSync(OUT, { recursive: true })
const MARKS = 'spool.hidden-marks'
const OLD = 'spool.hidden-cards'
const ISSUE = '00000000-0000-4000-8000-000000000001'
const TOPIC = 'ca30bb92-0000-4000-8000-0000000000a0'
const id = (n) => `ca30bb92-0000-4000-8000-0000000000${n}`
const row = (o) => ({ v: 1, files: [], channel: 'issues', task_id: ISSUE, parent_task_id: null, is_parent: 0, from: 'HUM-1', from_box: 'box-wui', to: '@channel', to_box: 'box-wui', kind: 'note', ...o })
const OWN = row({ msg_id: id('01'), body: 'my own comment', ts: '2026-10-03T10:01:00Z' })
const OTHER = row({ msg_id: id('02'), from: 'HUM-2', body: 'a comment of somebody else', ts: '2026-10-03T10:02:00Z' })
const AGENT = row({ msg_id: id('03'), from: 'c-004', from_box: 'box-a', body: 'a comment of an agent', ts: '2026-10-03T10:03:00Z' })
const CARD = row({ msg_id: TOPIC, task_id: TOPIC, channel: 'alerts', is_parent: 1, body: 'hide marks topic\nsee SPL-1', ts: '2026-10-03T10:04:00Z' })
const R1 = row({ msg_id: id('a1'), task_id: TOPIC, channel: 'alerts', body: 'topic reply one', ts: '2026-10-03T10:05:00Z' })
const R2 = row({ msg_id: id('a2'), task_id: TOPIC, channel: 'alerts', body: 'topic reply two', ts: '2026-10-03T10:06:00Z' })
const ROWS = [OWN, OTHER, AGENT, CARD, R1, R2]
const SHOWN = [OWN, OTHER, AGENT, CARD].map((m) => m.msg_id)

const results = []
const ok = (name, pass, ev) => {
  results.push({ name, ok: Boolean(pass) })
  console.log(`  ${pass ? 'OK  ' : 'FAIL'} ${name}${ev === undefined || pass ? '' : ' ' + JSON.stringify(ev)}`)
}
const sleep = (ms) => new Promise((r) => setTimeout(r, ms))
async function until(p, fn, arg, what, ms = 8000) {
  try { await p.waitForFunction(fn, { timeout: ms, polling: 100 }, arg) } catch (e) { throw new Error(`${what}: ${String(e && e.message).split('\n')[0]}`) }
}

async function launch() {
  const require = createRequire(import.meta.url)
  for (const spec of [process.env.PUPPETEER_CORE, 'puppeteer-core'].filter(Boolean)) {
    try {
      const href = spec.startsWith('/') ? pathToFileURL(spec).href : pathToFileURL(require.resolve(spec)).href
      const mod = await import(href)
      return (mod.default ?? mod).launch({ executablePath: process.env.CHROME_PATH || '/usr/bin/google-chrome', headless: true, defaultViewport: null, args: CHROME_LAUNCH_ARGS })
    } catch { /* try the next spec */ }
  }
  throw new Error('puppeteer-core not resolvable: set PUPPETEER_CORE')
}

const claims = (hum, order) => ({ hum, email: 'owner@example.com', name: 'FirstName LastName', t: 't1', message_order: order })
/* a browser of its own; `seed` is written once, before the first load */
async function open(browser, { w = 390, order = 'newest-last', seed = {} } = {}) {
  const ctx = await browser.createBrowserContext()
  const p = await ctx.newPage()
  p.errors = []
  p.on('pageerror', (e) => p.errors.push(String(e).slice(0, 200)))
  p.setDefaultNavigationTimeout(NAV)
  await p.evaluateOnNewDocument((kv) => {
    if (location.protocol === 'about:' || localStorage.getItem('e2e.seeded')) return
    localStorage.setItem('e2e.seeded', '1')
    for (const [k, v] of Object.entries(kv)) localStorage.setItem(k, JSON.stringify(v))
  }, { 'spool.mock.session': claims('HUM-1', order), 'spool.mock.extra-messages': ROWS, ...seed })
  await p.emulateFocusedPage?.(true)
  await p.setViewport({ width: w, height: w > 600 ? 900 : 844, isMobile: w <= 600, hasTouch: w <= 600, deviceScaleFactor: 2 })
  return p
}

const card = (m) => `[data-test=issues-comment][data-msg-id="${m}"]`
const LINE = '[data-testid=hidden-cards-line]'
const seen = (sel) => [...document.querySelectorAll(sel)].some((e) => e.getClientRects().length)
const unseen = (sel) => ![...document.querySelectorAll(sel)].some((e) => e.getClientRects().length)
const has = (p, sel) => p.evaluate(seen, sel)
const marks = (p, hum = 'HUM-1') => p.evaluate((k, h) => (JSON.parse(localStorage.getItem(k) || '{}')[h] || []).map((m) => m[0]).sort(), MARKS, hum)
const same = (a, b) => JSON.stringify(a.slice().sort()) === JSON.stringify(b.slice().sort())

/* the comments and lines of the list, in DOM order */
const flow = (p) => p.evaluate(() => [...document.querySelectorAll('#issues-comment-flow [data-test=issues-comment], #issues-comment-flow [data-testid=hidden-cards-line]')]
  .map((e) => (e.matches('button') ? `LINE:${e.dataset.hiddenIds}` : e.dataset.msgId)))

async function openIssue(p, base, { path = '/issues?issue=SPL-1', wait = card(OWN.msg_id) } = {}) {
  const resp = await p.goto(base + path, { waitUntil: 'load' })
  if (!resp || !resp.ok()) throw new Error(`goto ${path}: HTTP ${resp ? resp.status() : 'none'}`)
  await until(p, seen, wait, `${path} shows ${wait}`, NAV)
  await sleep(500)
}

async function boxOf(p, sel) {
  const b = await p.evaluate((sel) => {
    const e = [...document.querySelectorAll(sel)].find((x) => x.getClientRects().length)
    if (!e) return null
    e.scrollIntoView({ block: 'center' })
    const r = e.getBoundingClientRect()
    return { x: r.left, y: r.top, w: r.width, h: r.height }
  }, sel)
  if (!b) throw new Error(`nothing on screen for ${sel}`)
  return b
}

/* a finger over `sel` by `dx` (< 0 left) from 20 px inside the edge it leaves */
async function slide(p, sel, dx, mid) {
  const b = await boxOf(p, sel)
  const x = dx < 0 ? b.x + b.w - 20 : b.x + 20
  const y = b.y + Math.min(b.h / 2, 30)
  const cdp = await p.target().createCDPSession()
  const at = (px) => [{ x: Math.round(px), y: Math.round(y), id: 1, radiusX: 4, radiusY: 4, force: 1 }]
  await cdp.send('Input.dispatchTouchEvent', { type: 'touchStart', touchPoints: at(x) })
  for (let i = 1; i <= 12; i++) {
    await cdp.send('Input.dispatchTouchEvent', { type: 'touchMove', touchPoints: at(x + (dx * i) / 12) })
    await sleep(16)
  }
  const out = mid ? await mid() : null
  await cdp.send('Input.dispatchTouchEvent', { type: 'touchEnd', touchPoints: [] })
  await cdp.detach()
  return out
}
async function hide(p, sel, dx = -220, mid) {
  const out = await slide(p, sel, dx, mid)
  await until(p, unseen, sel, `the swipe hides ${sel}`, 4000)
  return out
}
async function tapLine(p) {
  await boxOf(p, LINE)
  await sleep(300) /* Chrome makes no click of a tap in the frame after a scroll */
  const b = await boxOf(p, LINE)
  await p.touchscreen.tap(Math.round(b.x + b.w / 2), Math.round(b.y + b.h / 2))
}

async function shots(p, name) {
  if (!OUT) return
  for (const scheme of ['light', 'dark']) {
    await p.evaluate((s) => { document.documentElement.dataset.theme = s }, scheme)
    await sleep(150)
    await p.screenshot({ path: `${OUT}/${name}-${scheme}.png` })
  }
  await p.evaluate(() => { document.documentElement.dataset.theme = 'light' })
}

const strip = (p, sel) => () => p.evaluate((sel) => {
  const s = document.querySelector(`${sel} [data-testid=swipe-hide-reveal]`)
  return { hide: Boolean(s), armed: Boolean(s && s.hasAttribute('data-armed')), text: s ? s.textContent.trim() : '', archive: Boolean(document.querySelector('[data-testid=swipe-archive-reveal]')) }
}, sel)

const CASES = {
  async H1(p, base) {
    await openIssue(p, base)
    const before = await flow(p)
    await boxOf(p, card(OTHER.msg_id))
    await shots(p, 'issue-comment-hide-before')
    const s = await hide(p, card(OTHER.msg_id), -220, strip(p, card(OTHER.msg_id)))
    ok('H1 the strip is the hide one, armed, with its words, and never the archive one', s.hide && s.armed && s.text && !s.archive, s)
    const after = await flow(p)
    ok("H1 another author's comment is gone and one line stands in its place", same([after.join()], [before.join().replace(OTHER.msg_id, `LINE:${OTHER.msg_id}`)]), { before, after })
    ok('H1 nothing was archived', !(await has(p, '[data-testid=archive-toast]')) && await has(p, '[data-test=issues-comment-input]'))
    await shots(p, 'issue-comment-hide-hidden')
    await openIssue(p, base)
    ok('H1 after a reload it is still hidden', same([(await flow(p)).join()], [after.join()]), await flow(p))
    await hide(p, card(AGENT.msg_id))
    ok("H1 the agent's comment beside it joins the one line", (await flow(p)).includes(`LINE:${OTHER.msg_id} ${AGENT.msg_id}`), await flow(p))
    await tapLine(p)
    await until(p, seen, card(OTHER.msg_id), 'a tap on the line shows the comment')
    ok('H1 a tap on the line brings them back in place, and nothing is kept', same([(await flow(p)).join()], [before.join()]) && !(await marks(p)).length, await flow(p))
    await shots(p, 'issue-comment-hide-shown-again')
  },
  async H2(p, base) {
    await openIssue(p, base)
    const before = await flow(p)
    await hide(p, card(CARD.msg_id))
    ok('H2 a mirrored comment (a topic starter in its own place) hides, with its source pill', !(await has(p, '[data-test=issues-comment-source]')), await flow(p))
    for (const m of [OWN, OTHER, AGENT]) await hide(p, card(m.msg_id))
    ok('H2 all hidden: one line with all four, and no "No comments"', (await flow(p)).length === 1 && same((await flow(p))[0].slice(5).split(' '), SHOWN) && !(await has(p, '[data-test=issues-comment-empty]')), await flow(p))
    await tapLine(p)
    await until(p, seen, card(OWN.msg_id), 'a tap on the line shows the comments')
    ok('H2 a tap brings all four back in place, the source pill too', (await flow(p)).join() === before.join() && await has(p, '[data-test=issues-comment-source]'), await flow(p))
  },
  async H3(p, base) {
    await openIssue(p, base)
    const before = await flow(p)
    await hide(p, card(OTHER.msg_id))
    const after = await flow(p)
    ok('H3 newest at the top: the line stands in place', before[0] === CARD.msg_id && after.join() === before.join().replace(OTHER.msg_id, `LINE:${OTHER.msg_id}`), after)
    ok('H3 360 px: nothing scrolls sideways', await p.evaluate(() => document.documentElement.scrollWidth <= window.innerWidth))
  },
  async H4(p, base) {
    await openIssue(p, base, { path: '/he/issues?issue=SPL-1' })
    ok('H4 the page is right to left', await p.evaluate(() => document.documentElement.dir === 'rtl'))
    await hide(p, card(OTHER.msg_id), 220)
    ok('H4 a swipe towards the start hides the comment', same(await marks(p), [OTHER.msg_id]), await marks(p))
  },
  async H5(p, base) {
    await openIssue(p, base)
    await p.click(card(OTHER.msg_id), { button: 'right', offset: { x: 12, y: 10 } })
    await until(p, seen, '[data-testid=msg-menu-hide-flow]', 'the menu offers Hide from flow')
    ok('H5 the menu names the key', await p.$eval('[data-testid=msg-menu-hide-flow]', (e) => e.getAttribute('aria-keyshortcuts')) === 'Shift+H')
    await p.click('[data-testid=msg-menu-hide-flow]')
    await until(p, unseen, card(OTHER.msg_id), 'the menu entry hides the comment')
    await p.focus(card(AGENT.msg_id))
    await p.keyboard.down('Shift')
    await p.keyboard.press('KeyH')
    await p.keyboard.up('Shift')
    await until(p, unseen, card(AGENT.msg_id), 'Shift + H hides the comment')
    await until(p, (sel) => document.activeElement?.matches(sel), LINE, 'the focus is on the line')
    await p.keyboard.press('Enter')
    await until(p, seen, card(AGENT.msg_id), 'Enter on the line shows the comments')
    await until(p, (sel) => document.activeElement?.matches(sel), card(OTHER.msg_id), 'the focus is on the first comment that came back')
    ok('H5 Shift + H hides, Enter on the line shows, the dialog stays open', await has(p, card(OTHER.msg_id)) && await has(p, '[role=dialog] #issues-comment-flow'))
  },
  async H6(p, base) {
    const reply = `.topic article.msg[data-msg-id="${R1.msg_id}"]`
    await openIssue(p, base, { path: `/channel/alerts?topic=${TOPIC}#${R1.msg_id}`, wait: `.topic article.msg[data-msg-id="${R2.msg_id}"]` })
    await until(p, seen, reply, 'a link straight to a hidden message shows it')
    ok('H6 a link straight to a hidden message shows it', true)
  },
  async H7(p, base) {
    await openIssue(p, base, { path: `/m/${OTHER.msg_id}` })
    await until(p, seen, card(OTHER.msg_id), 'the link of a hidden comment shows it')
    ok('H7 the link of a hidden comment opens the issue and shows the comment', await p.evaluate(() => location.search.includes('issue=SPL-1')))
    ok('H7 and the other hidden comment stays behind its line', (await flow(p)).filter((x) => x.startsWith('LINE:')).join() === `LINE:${CARD.msg_id}`, await flow(p))
  },
  async M1(p, base) {
    await openIssue(p, base)
    await until(p, unseen, card(OTHER.msg_id), 'the old list still hides')
    const old = await p.evaluate((k) => localStorage.getItem(k), OLD)
    ok('M1 the old list is now the list of the signed-in member', old === null && same(await marks(p), [OTHER.msg_id, 'gone-long-ago']), { old, now: await marks(p) })
  },
  async M2(p, base) {
    await openIssue(p, base)
    await hide(p, card(OTHER.msg_id))
    await openIssue(p, base, { path: '/lobby?settings=security', wait: '[data-test=settings-signout]' })
    await p.evaluate(() => document.querySelector('[data-test=settings-signout]').click())
    await until(p, () => location.pathname.endsWith('/login'), null, 'signed out', NAV)
    const signIn = (hum) => p.evaluate((c) => localStorage.setItem('spool.mock.session', JSON.stringify(c)), claims(hum, 'newest-last'))
    await signIn('HUM-2')
    await openIssue(p, base)
    ok('M2 another member on this browser: nothing is hidden', await has(p, card(OTHER.msg_id)) && !(await has(p, LINE)))
    ok("M2 and the first member's list is still there", same(await marks(p), [OTHER.msg_id]), await marks(p))
    await signIn('HUM-1')
    await openIssue(p, base)
    ok('M2 signed in again: still hidden', !(await has(p, card(OTHER.msg_id))) && await has(p, LINE))
  },
  async M3(p, base) {
    await openIssue(p, base)
    const q = await p.browserContext().newPage()
    await q.emulateFocusedPage?.(true)
    await q.setViewport(p.viewport())
    await openIssue(q, base)
    await hide(p, card(OTHER.msg_id))
    await until(q, unseen, card(OTHER.msg_id), 'the other tab hides it too')
    /* in turns: localStorage has no lock for two writes in the same instant */
    await q.bringToFront()
    await hide(q, card(OWN.msg_id))
    await until(p, unseen, card(OWN.msg_id), 'the first tab hides it too')
    await p.bringToFront()
    await hide(p, card(AGENT.msg_id))
    await until(q, unseen, card(AGENT.msg_id), 'the other tab hides the third')
    ok('M3 two tabs hide in turns: every hide is kept', same(await marks(p), [OWN, OTHER, AGENT].map((m) => m.msg_id)), await marks(p))
    ok('M3 and both tabs show the same', same(await flow(p), await flow(q)), [await flow(p), await flow(q)])
  },
  async A1(p, base) {
    await openIssue(p, base)
    await hide(p, card(OTHER.msg_id))
    const reply = (m) => `.topic article.msg[data-msg-id="${m}"]`
    await openIssue(p, base, { path: `/channel/alerts?topic=${TOPIC}`, wait: reply(R2.msg_id) })
    await hide(p, reply(R1.msg_id))
    const both = [OTHER.msg_id, R1.msg_id]
    ok('A1 the two hides are kept', same(await marks(p), both), await marks(p))
    await slide(p, reply(R2.msg_id), -220)
    await until(p, seen, '[data-testid=archive-toast-undo]', 'the topic is archived, with Undo')
    await p.evaluate(() => document.querySelector('[data-testid=archive-toast-undo]').click())
    await until(p, unseen, '[data-testid=archive-toast]', 'Undo closes the snackbar')
    await sleep(9000)
    ok('A1 Undo keeps the marks, also after every wait has passed', same(await marks(p), both), await marks(p))
    await openIssue(p, base, { path: `/channel/alerts?topic=${TOPIC}`, wait: reply(R2.msg_id) })
    await slide(p, reply(R2.msg_id), -220)
    await until(p, seen, '[data-testid=archive-toast-undo]', 'the topic is archived again')
    ok('A1 while Undo is offered the marks are still kept', same(await marks(p), both), await marks(p))
    await until(p, unseen, '[data-testid=archive-toast]', 'the snackbar leaves', 15000)
    await sleep(300)
    ok("A1 without Undo the topic's marks go, those of the issue stay", same(await marks(p), [OTHER.msg_id]), await marks(p))
    /* A4: a mark left of it (made in a browser that was closed then) goes when the Archive page reads the topic */
    await p.evaluate((k, m) => localStorage.setItem(k, JSON.stringify({ 'HUM-1': m })), MARKS, [[R1.msg_id, TOPIC], OTHER_MARK])
    /* inside the app: the mock forgets its archived topics at a page load */
    await p.evaluate(() => document.querySelector('#__nuxt').__vue_app__.config.globalProperties.$router.push('/archive'))
    await until(p, () => document.body.innerText.includes('hide marks topic') && location.pathname === '/archive', null, 'the Archive page lists the topic')
    await until(p, (k) => !localStorage.getItem(k).includes('0000000000a1'), MARKS, 'the Archive page ends the mark of an archived topic')
    ok("A4 the Archive page reads the topic: its mark goes, another discussion's stays", same(await marks(p), ['other-msg']), await marks(p))
  },
  async A2(p, base) {
    await openIssue(p, base)
    await hide(p, card(OTHER.msg_id))
    ok('A2 the hide is kept first', same(await marks(p), ['other-msg', OTHER.msg_id]), await marks(p))
    await p.evaluate((task) => {
      const bc = new BroadcastChannel('spool.mock.live')
      bc.postMessage({ type: 'issue', op: 'archive', tab: 'e2e', issue: { key: 'SPL-1', number: 1, title: 'x', task_id: task }, descendants: [] })
      bc.close()
    }, ISSUE)
    await until(p, (k) => !(JSON.parse(localStorage.getItem(k) || '{}')['HUM-1'] || []).some((m) => m[0].endsWith('02')), MARKS, "the issue's marks go", 12000)
    ok("A2 an issue archived elsewhere: its marks go, another discussion's stay", same(await marks(p), ['other-msg']), await marks(p))
  },
  async A3(p, base) {
    await openIssue(p, base, { wait: '[data-test=issues-comment-input]' })
    await until(p, (k) => !localStorage.getItem(k).includes('000000000002'), MARKS, 'its marks go')
    ok("A3 an archived issue read from a link: its marks go, another discussion's stay", same(await marks(p), ['other-msg']), await marks(p))
  },
}
const OTHER_MARK = ['other-msg', 'other-topic']
const SETUP = {
  H3: { w: 360, order: 'newest-first' },
  H5: { w: 1440 },
  H6: { w: 1440, seed: { [OLD]: [R1.msg_id] } },
  H7: { seed: { [OLD]: [OTHER.msg_id, CARD.msg_id] } },
  M1: { seed: { [OLD]: ['gone-long-ago', OTHER.msg_id] } },
  A2: { seed: { [MARKS]: { 'HUM-1': [OTHER_MARK] } } },
  A3: { seed: { [MARKS]: { 'HUM-1': [OTHER_MARK, [OTHER.msg_id, ISSUE]] }, 'spool.mock.issues-archived': ['SPL-1'] } },
}

const server = await startServer()
const browser = await launch()
const only = (process.env.ONLY || '').split(',').filter(Boolean)
/* each case has a browser context of its own, so a few run side by side */
async function runCase(name) {
  const p = await open(browser, SETUP[name])
  try {
    await CASES[name](p, server.base)
  } catch (e) {
    ok(`${name} stopped at the first failed wait`, false, String(e && e.message))
  }
  const real = p.errors.filter((e) => !/dynamically imported module|Importing a module script failed/.test(e))
  ok(`${name} no page error`, !real.length, real)
  await p.browserContext().close()
}
const queue = Object.keys(CASES).filter((name) => !only.length || only.includes(name)).reverse()
const SIDE_BY_SIDE = 3
try {
  await Promise.all(Array.from({ length: SIDE_BY_SIDE }, async () => { while (queue.length) await runCase(queue.pop()) }))
} finally {
  await browser.close()
  await server.stop()
}

const failed = results.filter((r) => !r.ok)
console.log(failed.length ? `FAIL: ${failed.length}/${results.length}` : `issue-comment-hide: ${results.length}/${results.length} passed`)
process.exit(failed.length ? 1 : 0)
