// SPL-8717 (HUM-10, t1 5f8f3c32, msg 0ae8de3e): "this lnk does not open
// anuthing - it lands here" - a /m/<msg_id> link to a message in an issue's
// own topic (channel `issues`), followed from another open topic, stopped on
// the bare Issues list: the issue lookup asked for the OPEN topic's issue
// (none), not the message's.
//
// Each case must land on /issues?issue=<key> with that issue's discussion
// showing the message, marked:
//   1. the owner's case: a lobby topic open, its reply's /m/<msg_id> link clicked
//   2. a cold /m/<msg_id>
//   3. a cold /m/<task_id> (the issue topic's link) opens the issue
// at 1440 px and 390 px, on the mock tenant (SPL-1, the seeded epic, whose discussion is topic
// 00000000-0000-4000-8000-000000000001, utils/issues.mjs mockSeedIssues).
//
// SPL-9660 (HUM-10, t1 8b801e33, msgs 48ed7a50 and 2ec267b4): "The second
// form does not open anything. It just goes to the issues listing." The two
// links were cold loads on another workspace, to rows shaped as the prd
// database holds them (read 2026-12-26):
//   4. a reply in a DONE and ARCHIVED issue's topic that has no stored
//      opening card (every row is_parent 0 in channel issues; CSI-193 was
//      archived 2026-12-24 12:12Z, before its message), the issue past the
//      first page of the list (SPL-62 of 63)
//   5. a reply in a BLOCKED issue's topic, past the first page (SPL-63)
//   6. a row of that blocked issue's topic with NO channel: an agent's
//      blocker to the owner, is_parent 1 (CSI-275, msg 4a3ae9de)
//   7. an issues-channel row whose topic is no issue's: its discussion
//      opens on the topic page with the message marked, never the bare list
//      (#issues lists only issue topics, so it is no place for it)
// 4 and 6 carry a form: it shows in the issue's Discussion, open to answer.
//
// Run: BASE_URL=<generated mock bundle> node tests/e2e/msg-link-issue-topic.test.mjs
import { createRequire } from 'node:module'
import { pathToFileURL } from 'node:url'
import { startServer } from './lib/server.mjs'
import { CHROME_LAUNCH_ARGS } from './lib/viewport.mjs'

const NAV_TIMEOUT = Number(process.env.NAV_TIMEOUT ?? 60000)
const ISSUE_KEY = 'SPL-1'
const ISSUE_TASK = '00000000-0000-4000-8000-000000000001'
const ISSUE_CARD = 'f8710000-0000-4000-8000-000000000001'
const ISSUE_MSG = 'f8710000-0000-4000-8000-000000000002'
const LOBBY_TASK = 'f8720000-0000-4000-8000-000000000001'
const CARRIER = 'f8720000-0000-4000-8000-000000000002'
/* SPL-9660: spool.mock.issues-seed = 60 makes SPL-2..61; the two issues-due rows are SPL-62 and SPL-63 */
const SEED = 60
const DONE_KEY = 'SPL-62'
const DONE_TASK = '00000000-0000-4000-8000-000000000062'
const DONE_MSG = 'f8730000-0000-4000-8000-000000000002'
const BLOCKED_KEY = 'SPL-63'
const BLOCKED_TASK = '00000000-0000-4000-8000-000000000063'
const BLOCKED_MSG = 'f8740000-0000-4000-8000-000000000002'
const BARE_MSG = 'f8740000-0000-4000-8000-000000000003'
const ORPHAN_TASK = 'f8750000-0000-4000-8000-000000000001'
const ORPHAN_MSG = 'f8750000-0000-4000-8000-000000000002'
const POLL = 'Which way?\n\n```poll\nWhich way?\n(A) The first way\n(B) The second way\n```'

const results = []
const ok = (name, pass, ev) => {
  results.push({ name, ok: pass })
  console.log(`  ${pass ? 'OK  ' : 'FAIL'} ${name}${pass || ev === undefined ? '' : ' ' + JSON.stringify(ev)}`)
}
const sleep = (ms) => new Promise((r) => setTimeout(r, ms))

function rows(base) {
  const common = { v: 1, files: [], from: 'HUM-1', from_box: 'box-wui', to: '@channel', to_box: 'box-wui', kind: 'note' }
  return [
    { ...common, channel: 'issues', msg_id: ISSUE_CARD, task_id: ISSUE_TASK, is_parent: 1, body: 'the issue discussion opens', ts: '2026-12-15T11:50:00Z' },
    { ...common, channel: 'issues', msg_id: ISSUE_MSG, task_id: ISSUE_TASK, is_parent: 0, body: 'the poll the owner was asked', ts: '2026-12-15T11:58:00Z' },
    { ...common, channel: 'lobby', msg_id: LOBBY_TASK, task_id: LOBBY_TASK, is_parent: 1, body: 'the polls loop', ts: '2026-12-20T12:00:00Z' },
    { ...common, channel: 'lobby', msg_id: CARRIER, task_id: 'f8720000-0000-4000-8000-000000000003', parent_task_id: LOBBY_TASK, is_parent: 0, body: `see ${base}/m/${ISSUE_MSG}`, ts: '2026-12-20T12:36:00Z' },
    /* SPL-9660 4: CSI-193's shape, replies only, no opening card stored */
    { ...common, channel: 'issues', msg_id: 'f8730000-0000-4000-8000-000000000001', task_id: DONE_TASK, is_parent: 0, body: 'the done issue, first comment', ts: '2026-12-23T12:08:46Z' },
    { ...common, from: 'c-003', to: 'HUM-1', kind: 'blocker', channel: 'issues', msg_id: DONE_MSG, task_id: DONE_TASK, is_parent: 0, body: POLL, ts: '2026-12-24T19:04:10Z' },
    /* SPL-9660 5 and 6: CSI-275's shape, an issues reply and channel-less top rows */
    { ...common, from: 'c-003', to: 'HUM-1', channel: null, msg_id: 'f8740000-0000-4000-8000-000000000001', task_id: BLOCKED_TASK, is_parent: 1, body: 'the blocked issue, an agent row with no channel', ts: '2026-12-24T16:14:06Z' },
    { ...common, channel: 'issues', msg_id: BLOCKED_MSG, task_id: BLOCKED_TASK, is_parent: 0, body: 'the blocked issue comment', ts: '2026-12-24T16:19:40Z' },
    { ...common, from: 'c-003', to: 'HUM-1', kind: 'blocker', channel: null, msg_id: BARE_MSG, task_id: BLOCKED_TASK, is_parent: 1, body: POLL, ts: '2026-12-24T18:06:10Z' },
    /* SPL-9660 7: an issues-channel topic no issue owns */
    { ...common, channel: 'issues', msg_id: ORPHAN_MSG, task_id: ORPHAN_TASK, is_parent: 0, body: 'a comment of no issue', ts: '2026-12-24T20:00:00Z' },
  ]
}

const DUE = [
  { title: 'a done issue past the first page', status: 'done', deadline: '2026-12-01T10:00:00Z' },
  { title: 'a blocked issue past the first page', status: 'blocked', deadline: '2026-12-01T10:00:00Z' },
]

async function launch() {
  const require = createRequire(import.meta.url)
  for (const spec of [process.env.PUPPETEER_CORE, 'puppeteer-core'].filter(Boolean)) {
    try {
      const href = spec.startsWith('/') ? pathToFileURL(spec).href : pathToFileURL(require.resolve(spec)).href
      const mod = await import(href)
      const puppeteer = mod.default ?? mod
      return puppeteer.launch({
        executablePath: process.env.CHROME_PATH || '/usr/bin/google-chrome',
        headless: true,
        defaultViewport: null,
        args: CHROME_LAUNCH_ARGS,
      })
    } catch { /* try the next spec */ }
  }
  throw new Error('puppeteer-core not resolvable: set PUPPETEER_CORE')
}

/* where the page is and whether the issue's discussion shows the message, marked */
const state = (p, msg = ISSUE_MSG) => p.evaluate((msgId) => {
  const el = [...document.querySelectorAll(`article.msg[data-msg-id="${msgId}"]`)].find((e) => e.getBoundingClientRect().height > 0)
  const notice = document.querySelector('[data-testid="open-msg-notice"]')
  const field = el && el.querySelector('[data-testid="poll-form"] fieldset')
  return {
    form: Boolean(field && !field.disabled),
    path: location.pathname,
    issue: new URLSearchParams(location.search).get('issue') || '',
    shown: Boolean(el && el.closest('.issues-talk__panel')),
    lit: Boolean(el && (el.classList.contains('open-focus') || el.classList.contains('search-focus'))),
    notice: notice ? notice.getAttribute('data-reason') : '',
  }
}, msg)

/* poll until the issue shows the message marked, a notice shows, or 20 s pass;
   the mark must be seen (it ends after its hold), the place must hold */
async function landed(p, wantMark, key = ISSUE_KEY, msg = ISSUE_MSG, wantForm = false) {
  const start = Date.now()
  let lit = false
  let last = null
  while (Date.now() - start < 20000) {
    last = await state(p, msg)
    lit = lit || last.lit
    if (last.notice) break
    if (last.path.endsWith('/issues') && last.issue === key && last.shown && (lit || !wantMark) && (last.form || !wantForm)) break
    await sleep(100)
  }
  const pass = Boolean(last && !last.notice && last.path.endsWith('/issues') && last.issue === key && last.shown && (lit || !wantMark) && (last.form || !wantForm))
  return { ok: pass, lit, last }
}

/* SPL-9660 7: the topic page /t/<task> with ORPHAN_MSG on screen and marked */
async function discussionLanded(p) {
  const start = Date.now()
  let lit = false
  let last = null
  const read = () => p.evaluate((msgId, task) => {
    const el = [...document.querySelectorAll(`article.msg[data-msg-id="${msgId}"]`)].find((e) => e.getBoundingClientRect().height > 0)
    return {
      path: location.pathname,
      shown: Boolean(el),
      lit: Boolean(el && (el.classList.contains('open-focus') || el.classList.contains('search-focus'))),
      want: task,
    }
  }, ORPHAN_MSG, ORPHAN_TASK)
  while (Date.now() - start < 20000) {
    last = await read()
    lit = lit || last.lit
    if (last.path.endsWith(`/t/${ORPHAN_TASK}`) && last.shown && lit) break
    await sleep(100)
  }
  return { ok: Boolean(last && last.path.endsWith(`/t/${ORPHAN_TASK}`) && last.shown && lit), lit, last }
}

async function boot(p, base) {
  const errors = []
  p.on('pageerror', (e) => errors.push(String(e).slice(0, 300)))
  await p.evaluateOnNewDocument((r, seed, due, archived) => {
    try {
      localStorage.setItem('spool.mock.extra-messages', JSON.stringify(r))
      localStorage.setItem('spool.mock.issues-seed', String(seed))
      localStorage.setItem('spool.mock.issues-due', JSON.stringify(due))
      localStorage.setItem('spool.mock.issues-archived', JSON.stringify(archived))
    } catch { /* private mode */ }
  }, rows(base), SEED, DUE, [DONE_KEY])
  let shell = false
  for (let attempt = 0; attempt < 2 && !shell; attempt++) {
    await p.goto(`${base}/channel/lobby?topic=${LOBBY_TASK}`, { waitUntil: 'domcontentloaded', timeout: NAV_TIMEOUT })
    shell = await p.waitForSelector('.spool-shell', { timeout: attempt === 0 ? 20000 : NAV_TIMEOUT }).then(() => true, () => false)
  }
  if (!shell) throw new Error('no shell ' + JSON.stringify(errors.slice(0, 4)))
  /* a generated bundle reloads once while the shell settles (msg-deep-links.test.mjs) */
  await p.evaluate(() => { window.__issueBoot = 1 })
  const reloaded = await p.waitForFunction(() => window.__issueBoot !== 1, { timeout: 2000 }).then(() => true, () => false)
  if (reloaded) await p.waitForSelector('.spool-shell', { timeout: 15000 })
  return errors
}

const LINK_SEL = `aside.live-pane article.msg[data-msg-id="${CARRIER}"] a.msg-link[href*="/m/${ISSUE_MSG}"]`

async function clickLink(p, phone) {
  const found = await p.waitForSelector(LINK_SEL, { visible: true, timeout: 20000 }).then(() => true, () => false)
  if (!found) return false
  const at = await p.$eval(LINK_SEL, (a) => {
    a.scrollIntoView({ block: 'center' })
    const r = a.getClientRects()[0]
    const x = r.left + Math.min(r.width / 2, 20)
    const y = r.top + r.height / 2
    const hit = document.elementFromPoint(x, y)
    return { x, y, onLink: Boolean(hit && a.contains(hit)) }
  })
  if (!at.onLink) return false
  if (phone) await p.touchscreen.tap(at.x, at.y)
  else await p.mouse.click(at.x, at.y)
  return true
}

const srv = await startServer()
const browser = await launch()
try {
  for (const vp of [
    { name: '1440px', phone: false, size: { width: 1440, height: 900 } },
    { name: '390px', phone: true, size: { width: 390, height: 844, isMobile: true, hasTouch: true } },
  ]) {
    const p = await browser.newPage()
    p.setDefaultNavigationTimeout(NAV_TIMEOUT)
    await p.setViewport(vp.size)
    const errors = await boot(p, srv.base)

    /* 1. the owner's case: the link followed from another open topic */
    const clicked = await clickLink(p, vp.phone)
    ok(`${vp.name} the /m/<msg_id> link is rendered in the open lobby topic and on top`, clicked, { sel: LINK_SEL })
    if (clicked) {
      const got = await landed(p, true)
      ok(`${vp.name} link from another open topic: opens ${ISSUE_KEY} with the message shown and marked`, got.ok, got)
    }

    /* 2. a cold /m/<msg_id> */
    await p.goto(`${srv.base}/m/${ISSUE_MSG}`, { waitUntil: 'domcontentloaded', timeout: NAV_TIMEOUT })
    const cold = await landed(p, true)
    ok(`${vp.name} cold /m/<msg_id>: opens ${ISSUE_KEY} with the message shown and marked`, cold.ok, cold)

    /* 3. a cold /m/<task_id> of the issue topic opens the issue */
    await p.goto(`${srv.base}/m/${ISSUE_TASK}`, { waitUntil: 'domcontentloaded', timeout: NAV_TIMEOUT })
    const topic = await landed(p, false)
    ok(`${vp.name} cold /m/<task_id> of the issue topic: opens ${ISSUE_KEY}`, topic.ok, topic)

    /* SPL-9660: the owner's two links, cold, as the prd rows are shaped */
    for (const c of [
      { name: `4. done and archived ${DONE_KEY}, a topic with no stored card`, key: DONE_KEY, msg: DONE_MSG, form: true },
      { name: `5. blocked ${BLOCKED_KEY}, past the first page`, key: BLOCKED_KEY, msg: BLOCKED_MSG, form: false },
      { name: `6. blocked ${BLOCKED_KEY}, a row with no channel`, key: BLOCKED_KEY, msg: BARE_MSG, form: true },
    ]) {
      await p.goto(`${srv.base}/m/${c.msg}`, { waitUntil: 'domcontentloaded', timeout: NAV_TIMEOUT })
      const got = await landed(p, true, c.key, c.msg, c.form)
      ok(`${vp.name} cold /m/<msg_id> ${c.name}: opens ${c.key} with the message shown and marked${c.form ? ', its form open to answer' : ''}`, got.ok, got)
    }

    /* 7. no issue owns the topic: its discussion in #issues, the message marked */
    await p.goto(`${srv.base}/m/${ORPHAN_MSG}`, { waitUntil: 'domcontentloaded', timeout: NAV_TIMEOUT })
    const orphan = await discussionLanded(p)
    ok(`${vp.name} cold /m/<msg_id> 7. a topic no issue owns: opens its discussion on the topic page with the message marked, not the bare list`, orphan.ok, orphan)

    ok(`${vp.name} no page error`, errors.length === 0, errors.slice(0, 3))
    await p.close()
  }
} finally {
  await browser.close()
  await srv.stop()
}

const failed = results.filter((r) => !r.ok)
console.log(`\nmsg-link-issue-topic: ${results.length - failed.length}/${results.length} passed`)
if (failed.length) {
  for (const f of failed) console.log(`  FAILED: ${f.name}`)
  process.exit(1)
}
