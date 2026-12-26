// SPL-8561: the hub refuses every kind change in an archived discussion (409
// topic_archived, spec 041 3.1), so the page offers none. Mock tenant, an admin:
//   archived  a reply's badge shows its kind but is no button, Shift + K opens
//             nothing, its menu has no Make it a task (and, at 390 px, no Kind)
//   restored  by the header's Archived badge, no reload: all of them are back
//   issue     Shift + K on an issue row (KindKeyHost) opens the menu while the
//             issue's discussion is live, nothing once it is archived
// Every wait is an assertion: the first one that fails ends the run red.
//   BASE_URL=<generated bundle> node tests/e2e/kind-archived-topic.test.mjs
import { createRequire } from 'node:module'
import { pathToFileURL } from 'node:url'
import { startServer } from './lib/server.mjs'
import { CHROME_LAUNCH_ARGS } from './lib/viewport.mjs'

const NAV = Number(process.env.NAV_TIMEOUT ?? 60000)
const TOPIC = 'f8561000-0000-4000-8000-0000000000a1'
const REPLY = 'f8561000-0000-4000-8000-0000000000a3'
const ISSUE_TASK = '00000000-0000-4000-8000-000000000002' // SPL-2, the first issue made here
const row = (msg_id, task_id, o) => ({
  v: 1, msg_id, task_id, ts: '2026-12-01T10:00:00Z', from: 'HUM-2', from_box: 'box-wui', to: '@channel', to_box: 'box-wui',
  kind: 'note', body: 'spl-8561', channel: 'alerts', parent_task_id: null, is_parent: 1, files: [], ...o,
})
const AT = { archived_at: '2026-12-02T10:00:00Z', archived_by: 'HUM-1' }
const extra = (at) => [
  row(TOPIC, TOPIC, at), // its own task: the mock's unarchive answer names no task
  row(REPLY, TOPIC, { is_parent: 0, kind: 'blocker', ts: '2026-12-01T10:01:00Z' }),
  row('f8561000-0000-4000-8000-0000000000a4', ISSUE_TASK, { channel: 'issues', ...at }),
]
const PANE = '[data-test=topic-section]'
const REPLY_SEL = `${PANE} article.msg[data-msg-id="${REPLY}"]`
const results = []
const ok = (name, pass, ev) => {
  results.push(Boolean(pass))
  console.log(`  ${pass ? 'OK  ' : 'FAIL'} ${name}${pass || ev === undefined ? '' : ' ' + JSON.stringify(ev)}`)
}
const has = (p, sel) => p.waitForSelector(sel, { visible: true, timeout: 15000 })
const gone = (p, sel) => p.waitForSelector(sel, { hidden: true, timeout: 8000 })

async function open(browser, url, at, width = 1280) {
  const p = await (await browser.createBrowserContext()).newPage()
  p.on('pageerror', (e) => ok('no page error', false, String(e).slice(0, 200)))
  await p.evaluateOnNewDocument((rows) => {
    if (window.origin === 'null') return // a sandboxed frame has no storage
    localStorage.setItem('spool.mock.session', JSON.stringify({ hum: 'HUM-1', email: 'owner@example.com', name: 'FirstName LastName', t: 't1' }))
    localStorage.setItem('spool.mock.extra-messages', JSON.stringify(rows))
    localStorage.setItem('spool.mock.me', JSON.stringify({ role: 'admin', permissions: ['topics.read', 'notes.send', 'topics.manage'] }))
  }, extra(at))
  await p.setViewport({ width, height: 844, isMobile: width < 600, hasTouch: width < 600 })
  const r = await p.goto(url, { waitUntil: 'networkidle2', timeout: NAV })
  if (!r?.ok()) throw new Error(`goto ${url}: HTTP ${r?.status()}`)
  return p
}
/* Shift + K on the focused `sel`: did the kind menu open? Shut again after. */
async function shiftK(p, sel) {
  await p.$eval(sel, (el) => {
    el.dispatchEvent(new PointerEvent('pointerdown', { bubbles: true }))
    if (!el.hasAttribute('tabindex')) el.setAttribute('tabindex', '-1')
    el.focus({ preventScroll: true })
  })
  await p.keyboard.down('Shift')
  await p.keyboard.press('K')
  await p.keyboard.up('Shift')
  const opened = await p.waitForSelector('[data-testid=kind-picker]', { visible: true, timeout: 2500 }).then(() => true, () => false)
  if (opened) await p.keyboard.press('Escape')
  await gone(p, '[data-testid=kind-picker]')
  return opened
}
/* what the reply offers: its badge, and the ids of its menu */
async function offers(p, name, want, id) {
  const badge = await p.$eval(`${REPLY_SEL} .kind`, (el) => ({ tag: el.tagName, kind: el.dataset.kind }))
  ok(`${name}: the badge shows blocker and is ${want ? 'a' : 'no'} button`, badge.kind === 'blocker' && (badge.tag === 'BUTTON') === want, badge)
  await p.$eval(REPLY_SEL, (c) => {
    const r = c.getBoundingClientRect()
    c.dispatchEvent(new MouseEvent('contextmenu', { bubbles: true, cancelable: true, clientX: r.left + 20, clientY: r.top + 10 }))
  })
  await has(p, '[data-testid=msg-menu] [role=menuitem]')
  const ids = await p.$$eval('[role=menuitem][data-testid^="msg-menu-"]', (els) => els.map((e) => e.dataset.testid.slice(9)))
  ok(`${name}: the menu ${want ? 'offers' : 'has no'} ${id}`, ids.length > 0 && ids.includes(id) === want, ids)
  const sheet = await p.$('[data-testid=sheet-backdrop]') // the phone's menu
  if (!sheet) await p.waitForFunction(() => document.activeElement?.closest('[data-testid=msg-menu]'), { timeout: 8000 }) // Escape is the menu's own key
  await (sheet ? sheet.click({ offset: { x: 20, y: 20 } }) : p.keyboard.press('Escape'))
  await gone(p, '[data-testid=msg-menu]')
}
async function topic(browser, base, width, ids) {
  const p = await open(browser, `${base}/t/${TOPIC}`, AT, width)
  await has(p, REPLY_SEL)
  await has(p, `${PANE} button[data-test=archived-badge]`)
  for (const want of [false, true]) {
    const name = `${width} ${want ? 'restored' : 'archived'}`
    for (const id of ids) await offers(p, name, want, id)
    if (width > 600) ok(`${name}: Shift + K opens ${want ? 'the kind menu' : 'nothing'}`, (await shiftK(p, REPLY_SEL)) === want)
    if (want) break
    await p.click(`${PANE} button[data-test=archived-badge]`)
    await gone(p, `${PANE} [data-test=archived-badge]`)
  }
}
async function issue(browser, base, at, want) {
  const p = await open(browser, `${base}/issues`, at)
  await (await has(p, '[data-test=issues-new]')).click()
  await (await has(p, '[data-test=issues-newrow-title]')).type('kind-archived issue')
  await p.keyboard.press('Enter')
  await has(p, 'tr.issues-row[data-key="SPL-2"]')
  ok(`issue ${at ? 'archived' : 'live'}: Shift + K opens ${want ? 'the kind menu' : 'nothing'}`, (await shiftK(p, 'tr.issues-row[data-key="SPL-2"]')) === want)
}

const srv = await startServer()
const mod = await import(pathToFileURL(createRequire(import.meta.url).resolve(process.env.PUPPETEER_CORE || 'puppeteer-core')).href)
const browser = await (mod.default ?? mod).launch({ executablePath: process.env.CHROME_PATH || '/usr/bin/google-chrome', headless: true, defaultViewport: null, args: CHROME_LAUNCH_ARGS })
const step = (fn) => fn.catch((e) => ok('every wait ends', false, String(e?.message)))
await step(topic(browser, srv.base, 1280, ['make-task']))
await step(topic(browser, srv.base, 390, ['kind', 'make-task']))
await step(issue(browser, srv.base, null, true))
await step(issue(browser, srv.base, AT, false))
await browser.close()
await srv.stop()
const bad = results.filter((r) => !r).length
console.log(`\nkind-archived-topic: ${results.length - bad}/${results.length} passed`)
process.exit(bad ? 1 : 0)
