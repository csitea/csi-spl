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
const EXTRA = [A, B, C, D]

const results = []
const ok = (name, pass, ev) => {
  results.push({ name, ok: pass })
  console.log(`  ${pass ? 'OK  ' : 'FAIL'} ${name}${ev === undefined ? '' : ' ' + JSON.stringify(ev)}`)
}
const until = (p, fn, arg, ms = 10000) => p.waitForFunction(fn, { timeout: ms, polling: 200 }, arg).then(() => true).catch(() => false)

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

async function page(browser, w, errors) {
  const p = await browser.newPage()
  await p.evaluateOnNewDocument((rows) => {
    try { localStorage.setItem('spool.mock.extra-messages', JSON.stringify(rows)) } catch { /* no storage */ }
  }, EXTRA)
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

/* the issue open, its Discussion tab holding `n` cards (Escape closes the dialog, so each check reopens it) */
async function openIssue(p, base, n) {
  await p.goto(`${base}/issues?issue=${KEY}`, { waitUntil: 'load', timeout: NAV })
  const open = await until(p, (sel) => !!document.querySelector(sel), INPUT, NAV)
  return open && until(p, ([sel, k]) => document.querySelectorAll(sel).length >= k, [COMMENT, n])
}

/* the card menu of the comment `id`: does it offer Edit / Delete? */
async function menuOf(p, base, id) {
  await openIssue(p, base, 3)
  const fired = await p.evaluate((sel, id) => {
    const c = [...document.querySelectorAll(sel)].find((x) => x.getAttribute('data-msg-id') === id)
    if (!c) return false
    const r = c.getBoundingClientRect()
    c.dispatchEvent(new MouseEvent('contextmenu', { bubbles: true, cancelable: true, button: 0, clientX: Math.round(r.left + 20), clientY: Math.round(r.top + 10) }))
    return true
  }, COMMENT, id)
  const up = fired && await until(p, () => !!document.querySelector('[data-testid=msg-menu]'), null, 5000)
  const items = await p.evaluate(() => ({ edit: !!document.querySelector('[data-testid=msg-menu-edit]'), del: !!document.querySelector('[data-testid=msg-menu-delete]') }))
  return { up, ...items }
}

async function run(browser, base, w) {
  const errors = []
  const p = await page(browser, w, errors)
  const tag = String(w)
  try {
    const landed = await openIssue(p, base, 3)
    const list = await cards(p)
    const ids = list.map((c) => c.id)
    ok(`${tag} M1 the mirrored messages and the own comment, oldest first`, landed && ids.join() === [A.msg_id, D.msg_id, B.msg_id].join(), { ids })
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
    const mm = await menuOf(p, base, A.msg_id)
    const own = await menuOf(p, base, B.msg_id)
    await openIssue(p, base, 3)
    ok(`${tag} M5 a mirrored card's menu has no Edit and no Delete`, mm.up && !mm.edit && !mm.del, mm)
    ok(`${tag} M5 CONTROL the reader's own comment keeps Edit`, own.up && own.edit, own)
    await p.evaluate((sel, id) => {
      const pill = [...document.querySelectorAll(sel)].find((x) => (x.getAttribute('href') || '').endsWith(id))
      if (pill) pill.click()
    }, SOURCE, A.msg_id)
    /* /t/<task_id>#<msg_id> hands over to the message's place (pages/t/[task_id].vue openMessage): the channel, that card on screen */
    const went = await until(p, (id) => !location.pathname.endsWith('/issues') && location.hash.includes(id) && !!document.querySelector(`article.msg[data-msg-id="${id}"]`), A.msg_id, NAV)
    ok(`${tag} M6 the pill opens the message in its topic`, went, { at: await p.evaluate(() => location.pathname + location.hash) })
    const real = errors.filter((e) => !/dynamically imported module|Importing a module script failed/.test(e))
    ok(`${tag} no page error`, real.length === 0, real)
  } finally {
    await p.close()
  }
}

const server = await startServer()
const browser = await launch()
try {
  for (const w of [1440, 390]) await run(browser, server.base, w)
} finally {
  await browser.close()
  await server.stop()
}

const failed = results.filter((r) => !r.ok)
console.log(failed.length ? `FAIL: ${failed.length}/${results.length}` : `issue-mirrored-comments: ${results.length}/${results.length} passed`)
process.exit(failed.length ? 1 : 0)
