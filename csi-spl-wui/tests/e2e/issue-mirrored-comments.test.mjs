// Spec 212 row M4 part (b), SPL-9441 (owner HUM-10, t1 6e0c6a0c, msgs
// 9b37ec8e and 82052619): "each card msg having the issue-id will be shown in
// the same chronological order in the issues discussion place ... as comments
// in the issues modal dialog". The Discussion tab reads
// GET /v1/issues/{ref}/comments (the mock answers it as the hub does).
//
// In a real browser on the mock tenant, at 1440 px and at 390 px, issue SPL-1:
//   M1 the tab shows the messages elsewhere that name SPL-1, with the issue's
//      own comment, oldest first
//   M2 the issue's own comment whose body is "SPL-1" shows once, not again as
//      a mirror of itself
//   M3 a message naming only SPL-12 is not shown
//   M4 each mirrored card has a source pill "#lobby · <topic title>" linking
//      to /t/<task_id>#<msg_id>; the issue's own comment has none
//   M5 a mirrored card is read-only: its menu has no Edit and no Delete, while
//      the reader's own comment in the issue keeps Edit
//   M6 the pill opens the message in its topic (/t/<task_id>#<msg_id>, which
//      lands on the message in its channel)
//   M7 (round 1 W2) a mirrored blocker of another author offers no kind
//      picker, no Make it a task, no Make an issue, no Add emoji and no AI
//      actions; the issue's own blocker beside it does. Two readers: the mock's
//      workspace owner (Make an issue is an owner's action, ownerAllows) and an
//      admin (spool.mock.me; the kind picker and Make it a task, canSetKind)
//   M8 (round 1 T2) a long source title stays on one line with an ellipsis,
//      inside the panel, and nothing scrolls sideways
//   M9 (round 1 T2, N2) the pill reached by keyboard shows the focus ring
//      (--focus-ring-w solid) and does not stretch to the panel's width
//   M10 (round 1 T2) a source with no channel and no title reads
//      issues.comment_mirror_other ("another topic")
//   M11 (SPL-9244) with Message order "newest first" the same cards stand newest
//      first, each pill still on its own card; M1..M10 run with "newest last"
// Every wait and every goto is an assertion (skill e2e-no-swallowed-waits):
// the first one that fails stops that width and fails it.
// CONTROL: without dedupeByMsgId (utils/issue-comments.mjs) M2 fails: the
// self-referencing comment shows twice.
//
// Run:
//   BASE_URL=<generated bundle> node tests/e2e/issue-mirrored-comments.test.mjs
import { createRequire } from 'node:module'
import { pathToFileURL } from 'node:url'
import { startServer } from './lib/server.mjs'
import { CHROME_LAUNCH_ARGS } from './lib/viewport.mjs'

const NAV = Number(process.env.NAV_TIMEOUT ?? 60000)
const KEY = 'SPL-1'
const ISSUE_TASK = '00000000-0000-4000-8000-000000000001'
const COMMENT = '[data-test=issues-comment]'
const SOURCE = '[data-test=issues-comment-source]'
const INPUT = '[data-test=issues-comment-input]'

const TOPIC = 'f5921200-0000-4000-8000-0000000000a1'
const row = (o) => ({ v: 1, files: [], channel: 'lobby', parent_task_id: null, from: 'HUM-1', from_box: 'box-wui', to: '@channel', to_box: 'box-wui', kind: 'note', ...o })
/* oldest first: A (TOPIC's card), D (a reply in TOPIC), B (the issue's own), C (SPL-12 only) */
const A = row({ msg_id: 'f5921200-0000-4000-8000-0000000000a2', task_id: TOPIC, is_parent: 1, body: 'Release plan for the hub\nsee SPL-1 for the steps', ts: '2020-01-01T10:00:00Z' })
const D = row({ msg_id: 'f5921200-0000-4000-8000-0000000000a3', task_id: 'f5921200-0000-4000-8000-0000000000a4', parent_task_id: TOPIC, is_parent: 0, body: 'blocked on SPL-1, ask first', ts: '2020-01-01T10:30:00Z' })
const B = row({ msg_id: 'f5921200-0000-4000-8000-0000000000a5', task_id: ISSUE_TASK, channel: 'issues', is_parent: 0, body: 'SPL-1', ts: '2020-01-01T11:00:00Z' })
const C = row({ msg_id: 'f5921200-0000-4000-8000-0000000000a6', task_id: TOPIC, parent_task_id: TOPIC, is_parent: 0, body: 'only SPL-12 here', ts: '2020-01-01T12:00:00Z' })
/* M7: a blocker of another author mirrored from TOPIC, and one in the issue itself */
const E = row({ msg_id: 'f5921200-0000-4000-8000-0000000000a7', task_id: TOPIC, parent_task_id: TOPIC, is_parent: 0, from: 'HUM-2', kind: 'blocker', body: 'SPL-1 is blocked by the hub', ts: '2020-01-01T13:00:00Z' })
const F = row({ msg_id: 'f5921200-0000-4000-8000-0000000000a8', task_id: ISSUE_TASK, channel: 'issues', is_parent: 0, from: 'HUM-2', kind: 'blocker', body: 'blocked here too', ts: '2020-01-01T13:30:00Z' })
/* M8: a topic whose title is far wider than a phone */
const LONG_TASK = 'f5921200-0000-4000-8000-0000000000a9'
const G = row({ msg_id: 'f5921200-0000-4000-8000-0000000000b1', task_id: LONG_TASK, is_parent: 1, body: `${'Quarterly migration of every tenant database '.repeat(4)}\nsee SPL-1`, ts: '2020-01-01T14:00:00Z' })
/* M10: a topic with no channel and an empty first line, so no title */
const H = row({ msg_id: 'f5921200-0000-4000-8000-0000000000b2', task_id: 'f5921200-0000-4000-8000-0000000000b3', channel: '', is_parent: 1, body: '\nSPL-1 named where nothing names the place', ts: '2020-01-01T14:30:00Z' })
const EXTRA = [A, B, C, D, E, F, G, H]
const ALL = [A, D, B, E, F, G, H].map((m) => m.msg_id)

const results = []
const ok = (name, pass, ev) => {
  results.push({ name, ok: pass })
  console.log(`  ${pass ? 'OK  ' : 'FAIL'} ${name}${ev === undefined ? '' : ' ' + JSON.stringify(ev)}`)
}
/* a wait is an assertion: a timeout throws, naming what did not happen, and stops the width */
async function until(p, fn, arg, what, ms = 10000) {
  try {
    await p.waitForFunction(fn, { timeout: ms, polling: 200 }, arg)
  } catch (e) {
    throw new Error(`${what}: ${String(e && e.message).split('\n')[0]}`)
  }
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

/* the admin's me(): a role in KIND_SETTER_ROLES, no tenant_owner */
const ADMIN = { role: 'admin', permissions: ['topics.read', 'notes.send', 'topics.manage'] }

async function page(browser, w, errors, me = null, order = 'newest-last') {
  const p = await browser.newPage()
  await p.evaluateOnNewDocument((rows, me, order) => {
    try {
      localStorage.setItem('spool.mock.session', JSON.stringify({ hum: 'HUM-1', email: 'dev@example.com', name: 'FirstName LastName', t: 't1', message_order: order }))
      localStorage.setItem('spool.mock.extra-messages', JSON.stringify(rows))
      if (me) localStorage.setItem('spool.mock.me', JSON.stringify(me))
      else localStorage.removeItem('spool.mock.me')
    } catch { /* no storage */ }
  }, EXTRA, me, order)
  p.on('pageerror', (e) => errors.push(String(e).slice(0, 200)))
  p.setDefaultNavigationTimeout(NAV)
  await p.setViewport({ width: w, height: w > 600 ? 900 : 844, isMobile: w <= 600, hasTouch: w <= 600 })
  return p
}

/* the cards in the Discussion tab, in DOM order */
const cards = (p) => p.$$eval(COMMENT, (els) => els.map((el) => {
  const prev = el.previousElementSibling
  const pill = prev && prev.matches('[data-test=issues-comment-source]') ? prev : null
  return { id: el.getAttribute('data-msg-id') || '', mirrored: el.getAttribute('data-mirrored') === '1', pill: pill ? pill.textContent.trim() : '', href: pill ? pill.getAttribute('href') || '' : '' }
}))

/* the issue open, its Discussion tab holding every card (Escape closes the dialog, so each check reopens it) */
async function openIssue(p, base) {
  const resp = await p.goto(`${base}/issues?issue=${KEY}`, { waitUntil: 'load', timeout: NAV })
  if (!resp || !resp.ok()) throw new Error(`goto /issues?issue=${KEY}: HTTP ${resp ? resp.status() : 'no response'}`)
  await until(p, (sel) => !!document.querySelector(sel), INPUT, 'the issue window opens', NAV)
  await until(p, ([sel, k]) => document.querySelectorAll(sel).length >= k, [COMMENT, ALL.length], `the Discussion tab holds ${ALL.length} cards`)
}

/* the card menu of the comment `id`: the ids of the items it offers */
async function menuOf(p, base, id) {
  await openIssue(p, base)
  const fired = await p.evaluate((sel, id) => {
    const c = [...document.querySelectorAll(sel)].find((x) => x.getAttribute('data-msg-id') === id)
    if (!c) return false
    const r = c.getBoundingClientRect()
    c.dispatchEvent(new MouseEvent('contextmenu', { bubbles: true, cancelable: true, button: 0, clientX: Math.round(r.left + 20), clientY: Math.round(r.top + 10) }))
    return true
  }, COMMENT, id)
  if (!fired) throw new Error(`no card ${id} to open the menu of`)
  await until(p, () => !!document.querySelector('[data-testid=msg-menu] [role=menuitem]'), null, `the menu of ${id} opens`, 5000)
  return p.$$eval('[data-testid=msg-menu] [role=menuitem][data-testid^="msg-menu-"]', (els) => els.map((e) => e.getAttribute('data-testid').slice('msg-menu-'.length)))
}

/* M7: the controls a card offers outside its menu */
const controlsOf = (p, id) => p.evaluate((sel, id) => {
  const c = [...document.querySelectorAll(sel)].find((x) => x.getAttribute('data-msg-id') === id)
  const emoji = c && c.querySelector('[data-testid=msg-emoji-btn]')
  return { card: !!c, kindBtn: !!(c && c.querySelector('[data-testid=kind-badge-btn]')), emoji: !!emoji && !emoji.disabled }
}, COMMENT, id)
const CHANGERS = ['edit', 'delete', 'kind', 'make-task', 'make-issue', 'react', 'merge-prev', 'merge-next', 'move-topic', 'promote-topic', 'ai-more']
const changers = (items) => items.filter((i) => CHANGERS.includes(i) || i.startsWith('ai-'))

/* M8: the long title's pill, measured */
const longPill = (p, sel, id) => p.evaluate((sel, id) => {
  const pill = [...document.querySelectorAll(sel)].find((x) => (x.getAttribute('href') || '').endsWith(id))
  const panel = document.querySelector('#issues-talk-panel-discussion')
  if (!pill || !panel) return { found: false }
  const text = pill.querySelector('.issue-comment-source__text')
  const r = pill.getBoundingClientRect()
  const pr = panel.getBoundingClientRect()
  return {
    found: true, oneLine: r.height < 30, ellipsis: !!text && getComputedStyle(text).textOverflow === 'ellipsis' && text.scrollWidth > text.clientWidth,
    inside: r.left >= pr.left - 0.5 && r.right <= pr.right + 0.5, panelNoX: panel.scrollWidth <= panel.clientWidth + 1,
    pageNoX: document.documentElement.scrollWidth <= window.innerWidth,
  }
}, sel, id)

/* M9: Shift + Tab from the mirrored card lands on its pill, just before it */
async function pillByKeyboard(p, id) {
  await p.evaluate((sel, id) => {
    const c = [...document.querySelectorAll(sel)].find((x) => x.getAttribute('data-msg-id') === id)
    if (c) c.focus()
  }, COMMENT, id)
  await p.keyboard.down('Shift')
  await p.keyboard.press('Tab')
  await p.keyboard.up('Shift')
  return p.evaluate((sel, id) => {
    const el = document.activeElement
    if (!el || !el.matches(sel)) return { focused: false, at: el ? el.outerHTML.slice(0, 80) : '' }
    const cs = getComputedStyle(el)
    const panel = document.querySelector('#issues-talk-panel-discussion')
    return {
      focused: (el.getAttribute('href') || '').endsWith(id), visible: el.matches(':focus-visible'), style: cs.outlineStyle, width: cs.outlineWidth,
      narrow: !!panel && el.getBoundingClientRect().width < panel.getBoundingClientRect().width - 20,
    }
  }, SOURCE, id)
}

/* M1-M5: the list, its pills, and the read-only menu */
async function listChecks(p, base, tag) {
  await openIssue(p, base)
  const list = await cards(p)
  const ids = list.map((c) => c.id)
  ok(`${tag} M1 the mirrored messages and the own comments, oldest first`, ids.join() === ALL.join(), { ids })
  ok(`${tag} M2 the own comment naming its own key shows once`, ids.filter((x) => x === B.msg_id).length === 1, { ids })
  ok(`${tag} M3 a message naming only SPL-12 is not shown`, !ids.includes(C.msg_id), { ids })
  const byId = Object.fromEntries(list.map((c) => [c.id, c]))
  const a = byId[A.msg_id] || {}
  const d = byId[D.msg_id] || {}
  const b = byId[B.msg_id] || {}
  ok(`${tag} M4 each mirrored card names its source topic and links to the message`,
    a.mirrored && d.mirrored && a.pill === '#lobby · Release plan for the hub' && d.pill === a.pill &&
    a.href.endsWith(`/t/${TOPIC}#${A.msg_id}`) && d.href.endsWith(`/t/${TOPIC}#${D.msg_id}`), { a, d })
  ok(`${tag} M4 the issue's own comment has no source pill`, !b.mirrored && !b.pill, b)
  const h = byId[H.msg_id] || {}
  ok(`${tag} M10 a source with no channel and no title reads "another topic"`, h.mirrored && h.pill === 'another topic', h)
  const mm = await menuOf(p, base, A.msg_id)
  const own = await menuOf(p, base, B.msg_id)
  ok(`${tag} M5 a mirrored card's menu has no Edit and no Delete`, !mm.includes('edit') && !mm.includes('delete'), mm)
  ok(`${tag} M5 CONTROL the reader's own comment keeps Edit`, own.includes('edit'), own)
}

/* M7: a blocker of another author, mirrored (E) and the issue's own (F), as `who` reads them */
async function blockerChecks(p, base, tag, who) {
  const mirrored = await menuOf(p, base, E.msg_id)
  const native = await menuOf(p, base, F.msg_id)
  ok(`${tag} M7 ${who}: a mirrored blocker's menu offers nothing that changes it, and keeps Open and Copy link`,
    changers(mirrored).length === 0 && mirrored.includes('open') && mirrored.includes('copy'), mirrored)
  await openIssue(p, base)
  const mc = await controlsOf(p, E.msg_id)
  const nc = await controlsOf(p, F.msg_id)
  ok(`${tag} M7 ${who}: a mirrored blocker has no kind picker and no Add emoji`, mc.card && !mc.kindBtn && !mc.emoji, mc)
  return { native, nc }
}

async function adminChecks(browser, base, tag, w, p) {
  const owner = await blockerChecks(p, base, tag, 'owner')
  ok(`${tag} M7 CONTROL owner: the issue's own blocker offers Make an issue and Add emoji`, owner.native.includes('make-issue') && owner.nc.emoji, owner)
  const errors = []
  const q = await page(browser, w, errors, ADMIN)
  try {
    const admin = await blockerChecks(q, base, tag, 'admin')
    ok(`${tag} M7 CONTROL admin: the issue's own blocker offers Make it a task and the kind picker`, admin.native.includes('make-task') && admin.nc.kindBtn, admin)
  } finally {
    ok(`${tag} M7 admin page: no page error`, errors.length === 0, errors)
    await q.close()
  }
}

/* M11: the same list with the newest at the top */
async function newestFirst(browser, base, w) {
  const tag = String(w)
  const errors = []
  const p = await page(browser, w, errors, null, 'newest-first')
  try {
    await openIssue(p, base)
    const list = await cards(p)
    const ids = list.map((c) => c.id)
    ok(`${tag} M11 newest first: the mirrored messages and the own comments, newest first`, ids.join() === ALL.slice().reverse().join(), { ids })
    const own = [B.msg_id, F.msg_id]
    ok(`${tag} M11 newest first: each mirrored card keeps its own pill, an own comment has none`,
      list.every((c) => (own.includes(c.id) ? !c.mirrored && !c.pill : c.mirrored && c.href.endsWith(c.id))), list)
  } catch (e) {
    ok(`${tag} M11 stopped at the first failed wait`, false, String(e && e.message))
  } finally {
    ok(`${tag} M11 no page error`, errors.length === 0, errors)
    await p.close()
  }
}

async function run(browser, base, w) {
  const errors = []
  const p = await page(browser, w, errors)
  const tag = String(w)
  try {
    await listChecks(p, base, tag)
    await adminChecks(browser, base, tag, w, p)
    const lp = await longPill(p, SOURCE, G.msg_id)
    ok(`${tag} M8 a long source title: one line, an ellipsis, inside the panel, no sideways scroll`, lp.found && lp.oneLine && lp.ellipsis && lp.inside && lp.panelNoX && lp.pageNoX, lp)
    const ring = await pillByKeyboard(p, A.msg_id)
    ok(`${tag} M9 the pill reached by keyboard shows the focus ring and keeps its own width`, ring.focused && ring.visible && ring.style === 'solid' && parseFloat(ring.width) >= 1 && ring.narrow, ring)
    await p.evaluate((sel, id) => {
      const pill = [...document.querySelectorAll(sel)].find((x) => (x.getAttribute('href') || '').endsWith(id))
      if (pill) pill.click()
    }, SOURCE, A.msg_id)
    /* /t/<task_id>#<msg_id> hands over to the message's place (pages/t/[task_id].vue openMessage): the channel, that card on screen */
    await until(p, (id) => !location.pathname.endsWith('/issues') && location.hash.includes(id) && !!document.querySelector(`article.msg[data-msg-id="${id}"]`), A.msg_id, 'the pill opens the message in its topic', NAV)
    ok(`${tag} M6 the pill opens the message in its topic`, true, { at: await p.evaluate(() => location.pathname + location.hash) })
  } catch (e) {
    ok(`${tag} stopped at the first failed wait`, false, String(e && e.message))
  } finally {
    const real = errors.filter((e) => !/dynamically imported module|Importing a module script failed/.test(e))
    ok(`${tag} no page error`, real.length === 0, real)
    await p.close()
  }
}

const server = await startServer()
const browser = await launch()
try {
  for (const w of [1440, 390]) {
    await run(browser, server.base, w)
    await newestFirst(browser, server.base, w)
  }
} finally {
  await browser.close()
  await server.stop()
}

const failed = results.filter((r) => !r.ok)
console.log(failed.length ? `FAIL: ${failed.length}/${results.length}` : `issue-mirrored-comments: ${results.length}/${results.length} passed`)
process.exit(failed.length ? 1 : 0)
