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
  ]
}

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
const state = (p) => p.evaluate((msgId) => {
  const el = [...document.querySelectorAll(`article.msg[data-msg-id="${msgId}"]`)].find((e) => e.getBoundingClientRect().height > 0)
  const notice = document.querySelector('[data-testid="open-msg-notice"]')
  return {
    path: location.pathname,
    issue: new URLSearchParams(location.search).get('issue') || '',
    shown: Boolean(el && el.closest('.issues-talk__panel')),
    lit: Boolean(el && (el.classList.contains('open-focus') || el.classList.contains('search-focus'))),
    notice: notice ? notice.getAttribute('data-reason') : '',
  }
}, ISSUE_MSG)

/* poll until the issue shows the message marked, a notice shows, or 20 s pass;
   the mark must be seen (it ends after its hold), the place must hold */
async function landed(p, wantMark) {
  const start = Date.now()
  let lit = false
  let last = null
  while (Date.now() - start < 20000) {
    last = await state(p)
    lit = lit || last.lit
    if (last.notice) break
    if (last.path.endsWith('/issues') && last.issue === ISSUE_KEY && last.shown && (lit || !wantMark)) break
    await sleep(100)
  }
  const pass = Boolean(last && !last.notice && last.path.endsWith('/issues') && last.issue === ISSUE_KEY && last.shown && (lit || !wantMark))
  return { ok: pass, lit, last }
}

async function boot(p, base) {
  const errors = []
  p.on('pageerror', (e) => errors.push(String(e).slice(0, 300)))
  await p.evaluateOnNewDocument((r) => {
    try { localStorage.setItem('spool.mock.extra-messages', JSON.stringify(r)) } catch { /* private mode */ }
  }, rows(base))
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
