// SPL-9724 (specs 080 FR-009, 162): a message sent while the connection drops.
// The send path is its own chunk (stores/channel-send.ts), loaded with the
// first send. On prd 2026-12-27 two sends failed 6 ms apart as `TypeError`
// with no code: the load of that chunk was asked again the moment the browser
// said "online", before the network was there, and its failure was final. It
// also reloaded the tab, and of two held messages only the last was kept.
//
//   mock tenant, signed in, 390 px and 1440 px, every request aborted while
//   the network is down, the send chunk never loaded before:
//     A offline, send, "online" 2.5 s before the network answers -> the
//       message is there exactly once, same msg_id, nothing in the journal
//     B "online" but the network stays down -> one error in the connection
//       words (no snackbar beside it), the text in the box, Retry; one journal row, code `closed`;
//       the tab is not reloaded; network back + Retry -> exactly one message,
//       the same msg_id
//     C as B with two messages, a third line half typed -> one error, one
//       journal row, the second message still waits as its row, the typed
//       line stays; network back + Retry -> each message exactly once
//   CONTROL: on 2cb8dc07d8 A, B and C fail (TypeError, no code, a reload).
//
// Run:
//   pnpm run test:e2e send-network-drop      # BASE_URL=<generated bundle> as in CI
//   SHOTS=<dir> ... also writes a screenshot of each error there
import { createRequire } from 'node:module'
import { pathToFileURL } from 'node:url'
import { join } from 'node:path'
import { startServer } from './lib/server.mjs'
import { CHROME_LAUNCH_ARGS } from './lib/viewport.mjs'

const NAV_TIMEOUT = Number(process.env.NAV_TIMEOUT ?? 60000)
const SHOTS = process.env.SHOTS || ''
const BOX = 'form.composer.omnibox--global textarea'
const SEND = 'form.composer.omnibox--global [data-testid=send]'
const ERR = '[data-test=omnibox-send-error-message]'
const RETRY = '[data-test=omnibox-send-retry]'
const LOST = 'the connection dropped'

const results = []
const ok = (name, pass, ev) => {
  results.push({ name, ok: Boolean(pass) })
  console.log(`  ${pass ? 'OK  ' : 'FAIL'} ${name}${pass ? '' : ' ' + JSON.stringify(ev)}`)
}
const sleep = (ms) => new Promise((r) => setTimeout(r, ms))

async function launch() {
  const require = createRequire(import.meta.url)
  const spec = process.env.PUPPETEER_CORE || require.resolve('puppeteer-core')
  const mod = await import(pathToFileURL(spec).href)
  return (mod.default ?? mod).launch({
    executablePath: process.env.CHROME_PATH || '/usr/bin/google-chrome',
    headless: true,
    args: CHROME_LAUNCH_ARGS,
  })
}

/* the send chunk: by its module path under `nuxi dev`, by a string only
   stores/channel-send.ts holds in a generated bundle (hashed file names) */
async function sendChunkUrls(base) {
  const html = await (await fetch(base + '/channel/feedback')).text()
  const hrefs = [...new Set([...html.matchAll(/href="([^"]*\/_nuxt\/[^"]+\.js)"/g)].map((m) => new URL(m[1], base).href))]
  const out = []
  for (const h of hrefs) if ((await (await fetch(h)).text()).includes('spool.mock.hold-ack')) out.push(h)
  return out
}

/** A signed-in tab on #feedback whose send chunk is not loaded, and its network switch. */
async function openTab(browser, base, urls, width) {
  const ctx = await browser.createBrowserContext()
  const p = await ctx.newPage()
  const net = { down: false, chunk: false }
  const posts = []
  let loads = 0
  p.on('framenavigated', (f) => { if (f === p.mainFrame()) loads++ })
  await p.setBypassServiceWorker(true)
  await p.setCacheEnabled(false)
  await p.setRequestInterception(true)
  p.on('request', (r) => {
    const sendChunk = urls.includes(r.url().split('?')[0]) || r.url().includes('/stores/channel-send')
    if (net.down || (sendChunk && !net.chunk)) return void r.abort('internetdisconnected')
    if (r.method() === 'POST' && /\/events$/.test(r.url())) posts.push(...(JSON.parse(r.postData() || '{}').events || []))
    void r.continue()
  })
  await p.setViewport({ width, height: 844 })
  await p.goto(base + '/channel/feedback', { waitUntil: 'domcontentloaded', timeout: NAV_TIMEOUT })
  await p.evaluate(() => {
    localStorage.removeItem('spool.drafts')
    localStorage.setItem('spool.mock.session', JSON.stringify({ hum: 'HUM-1', name: 'Admin', email: 'admin@example.com', t: 'mock' }))
  })
  await p.reload({ waitUntil: 'networkidle2', timeout: NAV_TIMEOUT })
  await p.waitForSelector(BOX, { timeout: NAV_TIMEOUT })
  await sleep(600)
  const cdp = await p.createCDPSession()
  await cdp.send('Network.enable')
  loads = 0
  return {
    p, net, close: () => ctx.close(), loads: () => loads,
    online: (on) => cdp.send('Network.emulateNetworkConditions', { offline: !on, latency: 0, downloadThroughput: -1, uploadThroughput: -1 }),
    networkBack: () => { net.down = false; net.chunk = true },
    async send(text) {
      await p.type(BOX, text)
      await p.click(SEND)
      await sleep(200)
    },
    /** What the reader sees of `texts`, and the omnibox-send rows of the event journal. */
    async read(texts) {
      const s = await p.evaluate((ts, box, err, retry) => ({
        cards: [...document.querySelectorAll('.spool-main article.msg[data-msg-id]')]
          .map((el) => ({ text: (el.querySelector('.msg-body')?.textContent || '').trim(), id: el.getAttribute('data-msg-id'), waiting: Boolean(el.querySelector('[data-test=msg-sending]')) }))
          .filter((c) => ts.includes(c.text)),
        box: document.querySelector(box)?.value ?? null,
        errors: [...document.querySelectorAll(`${err}, [data-test=error-snackbar-item]`)].map((e) => e.textContent.trim()),
        retry: Boolean(document.querySelector(retry)),
        queued: JSON.parse(sessionStorage.getItem('spl.event-log.queue.v1') || '[]'),
      }), texts, BOX, ERR, RETRY)
        /* a reload with no network leaves Chrome's own error page: nothing of ours to read */
        .catch(() => ({ cards: [], box: null, errors: [], retry: false, queued: [] }))
      const rows = [...posts, ...s.queued].filter((e) => e.source === 'omnibox-send')
      const journal = [...new Map(rows.map((e) => [e.error_id, e.code])).values()]
      return { cards: s.cards, box: s.box, errors: s.errors, retry: s.retry, journal, loads }
    },
    landed: (n, texts) => p.waitForFunction((k, ts) => {
      const hit = [...document.querySelectorAll('.spool-main article.msg[data-msg-id]')]
        .filter((el) => ts.includes((el.querySelector('.msg-body')?.textContent || '').trim()))
      return hit.length >= k && hit.every((el) => !el.querySelector('[data-test=msg-sending]'))
    }, { timeout: 12000 }, n, texts).catch(() => null),
  }
}

const once = (cards, texts) => cards.length === texts.length && texts.every((t) => cards.some((c) => c.text === t && !c.waiting))

async function caseA(t, w) {
  const texts = [`drop a ${w}`]
  t.net.down = true
  await t.online(false)
  await t.p.waitForFunction(() => navigator.onLine === false, { timeout: 10000 })
  await t.send(texts[0])
  const held = await t.read(texts)
  ok(`A ${w} offline: one row, waiting, no error`, held.cards.length === 1 && held.cards[0].waiting && !held.errors.length, held)
  await t.online(true)
  await sleep(2500)
  t.networkBack()
  await t.landed(1, texts)
  await sleep(800)
  const s = await t.read(texts)
  ok(`A ${w} network back: exactly one message, same msg_id, no error, no journal row, no reload`,
    once(s.cards, texts) && s.cards[0].id === held.cards[0]?.id && !s.errors.length && !s.journal.length && s.loads === 0, s)
}

async function caseBC(t, w, name, texts, typed) {
  t.net.down = true
  for (const x of texts) await t.send(x).catch(() => null)
  if (typed) await t.p.type(BOX, typed).catch(() => null)
  const held = await t.read(texts)
  await t.p.waitForSelector(ERR, { timeout: 15000 }).catch(() => null)
  await sleep(1500)
  if (SHOTS) await t.p.screenshot({ path: join(SHOTS, `send-network-drop-${name}-${w}.png`) })
  const s = await t.read(texts)
  ok(`${name} ${w} still down: ONE error in the connection words, with Retry, no reload`,
    s.errors.length === 1 && s.errors[0].includes(LOST) && s.retry && s.loads === 0, s)
  ok(`${name} ${w} still down: the text is kept`, s.box === (typed || texts[0])
    && s.cards.length === texts.length - 1 && s.cards.every((c) => c.waiting), s)
  ok(`${name} ${w} still down: one journal row, with a code`, s.journal.length === 1 && s.journal[0] === 'closed', s)
  t.networkBack()
  await t.p.click(RETRY).catch(() => null)
  await t.landed(texts.length, texts)
  await sleep(500)
  const r = await t.read(texts)
  ok(`${name} ${w} network back, Retry: each message exactly once, under its first msg_id`, once(r.cards, texts) && !r.errors.length
    && r.cards.every((c) => held.cards.some((h) => h.id === c.id && h.text === c.text)), { held: held.cards, r })
}

const server = await startServer()
const browser = await launch()
try {
  const urls = await sendChunkUrls(server.base)
  for (const w of [390, 1440]) {
    const tabs = []
    for (let i = 0; i < 3; i++) tabs.push(await openTab(browser, server.base, urls, w))
    await Promise.all([
      caseA(tabs[0], w),
      caseBC(tabs[1], w, 'B', [`drop b ${w}`], ''),
      caseBC(tabs[2], w, 'C', [`drop c1 ${w}`, `drop c2 ${w}`], 'half a line'),
    ])
    await Promise.all(tabs.map((t) => t.close()))
  }
} finally {
  await browser.close()
  await server.stop()
}

const failed = results.filter((r) => !r.ok)
console.log(failed.length ? `FAIL: ${failed.length}/${results.length}` : `${results.length}/${results.length} checks passed`)
process.exit(failed.length ? 1 : 0)
