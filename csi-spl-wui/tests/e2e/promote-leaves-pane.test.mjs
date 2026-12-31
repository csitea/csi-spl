// SPL-9390: a reply made its own topic leaves the open pane at once, Undo
// brings it back to its place, and one message is never sent twice. The mock
// tenant's pane reads the channel store and never had the bug, so the bundle
// runs here as a deployed one (useMock 0) against the small hub below.
//   BASE_URL=<generated bundle> node tests/e2e/promote-leaves-pane.test.mjs
import puppeteer from 'puppeteer-core'
import { startServer } from './lib/server.mjs'
import { CHROME_LAUNCH_ARGS } from './lib/viewport.mjs'

const T1 = '11111111-1111-4111-8111-111111111111'
const NEW = '22222222-2222-4222-8222-222222222222'
const id = (n) => `aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaa${n}`
const [CARD, R1, R2, SUB, R3] = [1, 2, 3, 4, 5].map(id)
const MOVED = [R2, SUB]
const at = (msgId) => `2026-12-01T10:0${msgId.slice(-1)}:00Z`
const CLAIMS = { p: 'google', hum: 'HUM-1', email: 'member@example.com', name: 'FirstName LastName', t: 't1', tenants: [{ tenant_id: 't1' }] }

let failed = 0
const ok = (name, pass, ev) => {
  if (!pass) failed++
  console.log(pass ? 'PASS' : 'FAIL', name, ev === undefined ? '' : JSON.stringify(ev))
}

/* one §4.4 view element; SUB is a line under the reply R2 */
const row = (msgId) => ({ cursor: msgId, received_at: at(msgId), is_parent: msgId === CARD ? 1 : 0, env: {
  from_box: 'box-wui', to_box: 'box-wui', channel: 'devel', parent_task_id: msgId === SUB ? T1 : null,
  msg: { v: 1, msg_id: msgId, task_id: msgId === SUB ? R2 : T1, from: 'HUM-1', to: 'ALL-0', kind: 'note', body: `line ${msgId.slice(-1)}`, ts: at(msgId) } } })

function answer(hub, method, u, body) {
  const p = u.pathname
  if (p === '/config.json') return [200, {}]
  if (p === '/api/v1/auth/session') return [200, CLAIMS]
  if (p === '/v1/view/me') return [200, { id: 'HUM-1', role: 'member', permissions: [] }]
  if (p === '/v1/view/channels') return [200, { channels: [{ channel: 'devel', name: 'devel' }] }]
  const held = [CARD, R1, R2, SUB, R3].filter((m) => !(hub.promoted && MOVED.includes(m)))
  if (p === '/v1/view/topics') {
    const topic = { task_id: T1, channel: 'devel', first_ts: at(CARD), last_ts: at(R3), count: held.length, subject: 'line 1' }
    /* the channel feed holds the replies inline, so the pane has them twice */
    return [200, { topics: u.searchParams.get('channel') === 'devel' ? [{ ...topic, messages: held.map(row) }] : [] }]
  }
  if (p === `/v1/view/topics/${T1}`) {
    return [200, { messages: (u.searchParams.get('order') === 'desc' ? held.reverse() : held).slice(0, hub.window).map(row), next: null }]
  }
  if (method === 'POST' && p === `/v1/messages/${R2}/promote-topic`) {
    hub.posts++
    if (hub.refuse) return [403, { error: 'not_allowed' }]
    const undo = Boolean(body.undo)
    if (!undo && hub.promoted) return [409, { error: 'is_card' }]
    hub.promoted = !undo
    return [200, frame(undo ? 'demote' : 'promote')]
  }
  return [404, { error: 'not_found' }]
}
const frame = (kind) => ({ kind, type: kind === 'demote' ? 'topic_demoted' : 'topic_promoted', msg_id: R2, channel: 'devel', from_channel: 'devel', msg_ids: MOVED,
  ...(kind === 'demote' ? { task_id: T1, from_task: NEW } : { task_id: NEW, from_task: T1, undo: { from_task: NEW, msg_ids: MOVED } }) })

/* the mock bundle as a deployed one, and a socket the test can speak through */
function deployed() {
  let held
  Object.defineProperty(window, '__NUXT__', { configurable: true, get: () => held, set: (v) => {
    held = new Proxy(v || {}, { set(t, k, val) {
      if (k === 'config' && val?.public) Object.assign(val.public, { useMock: '0', apiBase: location.origin, authBase: location.origin })
      t[k] = val
      return true
    } })
  } })
  window.WebSocket = class {
    static OPEN = 1
    constructor() { this.readyState = 0; setTimeout(() => { this.readyState = 1; window.hubSocket = this; this.onopen?.({}) }) }
    send(s) { if (JSON.parse(s).type === 'hello') this.push({ type: 'welcome', as: 'HUM-1' }) }
    push(f) { this.onmessage?.({ data: JSON.stringify(f) }) }
    close() {}
  }
}

const shown = (p) => p.$$eval('aside[data-pane="topic"] article.msg[data-msg-id]', (els) => els.map((e) => e.dataset.msgId))
const push = (p, f) => p.evaluate((f) => window.hubSocket.push(f), f)
/** Wait until the pane shows exactly `want` in time order (either reading order). */
async function pane(p, name, want) {
  const s = [...want].sort().join()
  let got = []
  for (let i = 0; i < 50; i++) {
    got = await shown(p)
    if (got.join() === s || [...got].reverse().join() === s) return ok(name, true)
    await new Promise((r) => setTimeout(r, 100))
  }
  ok(name, false, got.map((m) => m.slice(-1)))
}
async function promote(p) {
  await p.$eval(`aside[data-pane="topic"] article.msg[data-msg-id="${R2}"] [data-testid=msg-menu-btn]`, (e) => e.click())
  /* two clicks before the first answer, as an impatient hand does */
  await (await p.waitForSelector('[data-testid=msg-menu-promote-topic]', { timeout: 8000 })).evaluate((e) => { e.click(); e.click() })
}

async function run(browser, base, width) {
  const all = [CARD, R1, R2, SUB, R3]
  const left = [CARD, R1, R3]
  const hub = { posts: 0, promoted: false, refuse: true, window: 50 }
  const p = await (await browser.createBrowserContext()).newPage()
  await p.setViewport({ width, height: 800 })
  await p.setBypassServiceWorker(true)
  await p.evaluateOnNewDocument(deployed)
  await p.setRequestInterception(true)
  p.on('request', (req) => {
    const u = new URL(req.url())
    if (!/^\/(v1|api)\/|^\/config\.json$/.test(u.pathname)) return req.continue()
    const [status, body] = answer(hub, req.method(), u, JSON.parse(req.postData() || '{}'))
    if (process.env.E2E_VERBOSE) console.log(status, req.method(), u.pathname + u.search)
    return req.respond({ status, contentType: 'application/json', body: JSON.stringify(body) })
  })
  const open = () => p.goto(`${base}/t/${T1}`, { waitUntil: 'networkidle2' })
  await open()
  await pane(p, `${width} the topic opens with its replies`, all)

  await promote(p)
  const said = await p.waitForSelector('[data-test=error-snackbar]', { timeout: 8000 }).then(() => true, () => false)
  ok(`${width} refused: the reason is shown, one request`, said && hub.posts === 1, { said, posts: hub.posts })
  await pane(p, `${width} refused: the reply stays`, all)

  Object.assign(hub, { posts: 0, refuse: false })
  await promote(p)
  await p.waitForSelector('[data-testid=move-toast-undo]', { timeout: 8000 })
  await pane(p, `${width} the promoted reply and its own line leave the pane`, left)
  ok(`${width} two clicks send one request`, hub.posts === 1, hub.posts)

  hub.window = 1 /* a very long topic: the read after Undo does not reach the reply */
  await p.$eval('[data-testid=move-toast-undo]', (e) => e.click())
  await pane(p, `${width} Undo puts them back in their place`, all)
  hub.window = 50

  await open() /* for its first seconds a page reuses a settled feed read (spool-client liveReader), here the Undo's */
  await pane(p, `${width} after a reload the topic is whole`, all)
  hub.promoted = true
  await push(p, frame('promote'))
  await pane(p, `${width} promoted in another window: they leave here too`, left)
  await open()
  await pane(p, `${width} after a reload they are still gone`, left)
  hub.promoted = false
  await push(p, frame('demote'))
  await pane(p, `${width} undone in another window after the reload: they are back`, all)
  await p.close()
}

const srv = await startServer()
const browser = await puppeteer.launch({ executablePath: process.env.CHROME_PATH || '/usr/bin/google-chrome', headless: true, args: CHROME_LAUNCH_ARGS })
try {
  for (const width of [360, 1440]) await run(browser, srv.base, width).catch((e) => ok(`${width} harness`, false, String(e)))
} finally {
  await browser.close()
  await srv.stop()
}
console.log(failed ? `FAIL ${failed} check(s)` : 'PASS all checks')
process.exit(failed ? 1 : 0)
