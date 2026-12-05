// 080 T006 (FR-009, AC8; mobile §3.3): send when the network is back. A
// member on a train presses Enter with no signal: before T006 the row went
// away after the ack timeout and Retry posted under a NEW msg_id.
//
//   mock tenant, signed in as HUM-1 (spool.mock.session), 1440x900:
//     AC8 CDP Network.emulateNetworkConditions offline, send a line on
//         #feedback -> its row stays, marked "waiting for network"
//         (data-waiting=network), and the box is empty
//     AC8 back online -> the row is sent: exactly ONE card with that text,
//         no longer waiting, under the msg_id the waiting row had
//     CONTROL: before T006 the offline send was stored at once by the mock
//         (no waiting mark: the first check fails).
//     SPL-7333 N1: the send path is its own chunk (stores/channel-send.ts),
//         loaded with the first send. A tab that went offline before that
//         chunk arrived (every request for it aborted here, from the first
//         page load) sends a line -> it still waits as one row; back online
//         with the chunk reachable -> exactly one card, same msg_id.
//         CONTROL: on 276179c83 that send rejected: no row (first check fails).
//
// Run:
//   pnpm run test:e2e offline-send-queue
//   BASE_URL=<generated bundle> pnpm run test:e2e offline-send-queue   # what CI does
//   SHOTS=<dir> ... also writes a screenshot per step there
import { createRequire } from 'node:module'
import { pathToFileURL } from 'node:url'
import { join } from 'node:path'
import { startServer } from './lib/server.mjs'
import { CHROME_LAUNCH_ARGS } from './lib/viewport.mjs'

const NAV_TIMEOUT = Number(process.env.NAV_TIMEOUT ?? 60000)
const SHOTS = process.env.SHOTS || ''
const HUM = 'HUM-1'
const BOX = 'form.composer.omnibox--global textarea'
const TEXT = `q offline ${Date.now().toString(36)}`

const results = []
const ok = (name, pass, ev) => {
  results.push({ name, ok: pass })
  console.log(`  ${pass ? 'OK  ' : 'FAIL'} ${name}${ev === undefined ? '' : ' ' + JSON.stringify(ev)}`)
}
const sleep = (ms) => new Promise((r) => setTimeout(r, ms))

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
        args: CHROME_LAUNCH_ARGS,
      })
    } catch { /* try the next spec */ }
  }
  throw new Error('puppeteer-core not resolvable: set PUPPETEER_CORE')
}

async function settle(p) {
  await p.waitForSelector(BOX, { timeout: NAV_TIMEOUT })
  await p.waitForSelector('.spool-shell', { timeout: NAV_TIMEOUT })
  await sleep(600)
}

/* every card in the feed whose body is our line */
const cards = (p, text) => p.evaluate((t) => [...document.querySelectorAll('.spool-main article.msg[data-msg-id]')]
  .filter((el) => (el.querySelector('.msg-body')?.textContent || '').trim() === t)
  .map((el) => ({
    msgId: el.getAttribute('data-msg-id'),
    waiting: el.querySelector('[data-test=msg-sending]')?.getAttribute('data-waiting') || '',
    label: (el.querySelector('[data-test=msg-sending]')?.textContent || '').trim(),
  })), text)

async function network(cdp, offline) {
  await cdp.send('Network.emulateNetworkConditions', { offline, latency: 0, downloadThroughput: -1, uploadThroughput: -1 })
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

/** SPL-7333 N1: an offline send whose chunk never loaded still waits, then lands once. */
async function chunkNeverLoaded(server, browser) {
  const urls = await sendChunkUrls(server.base)
  const p = await browser.newPage()
  const errors = []
  p.on('pageerror', (e) => errors.push(String(e).slice(0, 200)))
  await p.setBypassServiceWorker(true)
  await p.setCacheEnabled(false)
  let block = true
  let aborted = 0
  await p.setRequestInterception(true)
  p.on('request', (r) => {
    const hit = urls.includes(r.url().split('?')[0]) || r.url().includes('/stores/channel-send')
    if (block && hit) { aborted++; return void r.abort('internetdisconnected') }
    void r.continue()
  })
  await p.setViewport({ width: 1440, height: 900 })
  await p.goto(server.base + '/channel/feedback', { waitUntil: 'networkidle2', timeout: NAV_TIMEOUT })
  await p.evaluate((hum) => {
    localStorage.removeItem('spool.drafts')
    localStorage.setItem('spool.mock.session', JSON.stringify({ hum, name: 'Admin', email: 'admin@example.com', t: 'mock' }))
  }, HUM)
  await p.reload({ waitUntil: 'networkidle2', timeout: NAV_TIMEOUT })
  await settle(p)
  const cdp = await p.createCDPSession()
  await cdp.send('Network.enable')
  const text = `${TEXT} chunk`
  await network(cdp, true)
  await p.waitForFunction(() => navigator.onLine === false, { timeout: 10000 })
  await p.focus(BOX)
  await p.type(BOX, text)
  await p.click('form.composer.omnibox--global [data-testid=send]')
  await p.waitForFunction((t) => [...document.querySelectorAll('.spool-main article.msg[data-msg-id]')]
    .some((el) => (el.querySelector('.msg-body')?.textContent || '').trim() === t), { timeout: 10000 }, text).catch(() => null)
  await sleep(500)
  const offline = await cards(p, text)
  if (SHOTS) await p.screenshot({ path: join(SHOTS, 'offline-send-queue-chunk-waiting.png') })
  ok('N1 offline, send chunk never loaded: the line stays as one row marked "waiting for network"',
    aborted > 0 && offline.length === 1 && offline[0].waiting === 'network', { aborted, urls: urls.length, offline })
  block = false
  await network(cdp, false)
  await p.waitForFunction((t) => {
    const hit = [...document.querySelectorAll('.spool-main article.msg[data-msg-id]')]
      .filter((el) => (el.querySelector('.msg-body')?.textContent || '').trim() === t)
    return hit.length >= 1 && hit.every((el) => !el.querySelector('[data-test=msg-sending]'))
  }, { timeout: 15000 }, text).catch(() => null)
  await sleep(800)
  const online = await cards(p, text)
  ok('N1 online, chunk reachable: exactly one message, same msg_id, no longer waiting',
    online.length === 1 && online[0].waiting === '' && online[0].msgId === (offline[0] && offline[0].msgId), { offline, online })
  ok('N1 no page error', errors.length === 0, errors)
  await p.close()
}

const server = await startServer()
const browser = await launch()
try {
  const p = await browser.newPage()
  const errors = []
  p.on('pageerror', (e) => errors.push(String(e).slice(0, 200)))
  await p.setViewport({ width: 1440, height: 900 })
  await p.goto(server.base + '/channel/feedback', { waitUntil: 'networkidle2', timeout: NAV_TIMEOUT })
  await p.evaluate((hum) => {
    localStorage.removeItem('spool.drafts')
    localStorage.setItem('spool.mock.session', JSON.stringify({ hum, name: 'Admin', email: 'admin@example.com', t: 'mock' }))
  }, HUM)
  await p.reload({ waitUntil: 'networkidle2', timeout: NAV_TIMEOUT })
  await settle(p)
  const cdp = await p.createCDPSession()
  await cdp.send('Network.enable')

  /* AC8: offline -> the row waits */
  await network(cdp, true)
  await p.waitForFunction(() => navigator.onLine === false, { timeout: 10000 })
  await p.focus(BOX)
  await p.type(BOX, TEXT)
  await p.click('form.composer.omnibox--global [data-testid=send]')
  await p.waitForFunction((t) => [...document.querySelectorAll('.spool-main article.msg[data-msg-id]')]
    .some((el) => (el.querySelector('.msg-body')?.textContent || '').trim() === t), { timeout: 10000 }, TEXT).catch(() => null)
  await sleep(500)
  const offline = await cards(p, TEXT)
  const boxAfter = await p.evaluate((sel) => { const el = document.querySelector(sel); return el ? el.value : null }, BOX)
  if (SHOTS) await p.screenshot({ path: join(SHOTS, 'offline-send-queue-waiting.png') })
  ok('AC8 offline: the sent line stays as one row marked "waiting for network"',
    offline.length === 1 && offline[0].waiting === 'network' && offline[0].label.length > 0, { offline })
  ok('AC8 offline: the box is empty (the line is held, not handed back)', boxAfter === '', { boxAfter })
  await sleep(1500)
  const stillOne = await cards(p, TEXT)
  ok('AC8 offline: nothing is sent while offline', stillOne.length === 1 && stillOne[0].waiting === 'network', { stillOne })

  /* AC8: online -> exactly one message, same msg_id */
  await network(cdp, false)
  await p.waitForFunction((t) => {
    const hit = [...document.querySelectorAll('.spool-main article.msg[data-msg-id]')]
      .filter((el) => (el.querySelector('.msg-body')?.textContent || '').trim() === t)
    return hit.length >= 1 && hit.every((el) => !el.querySelector('[data-test=msg-sending]'))
  }, { timeout: 15000 }, TEXT).catch(() => null)
  await sleep(800)
  const online = await cards(p, TEXT)
  if (SHOTS) await p.screenshot({ path: join(SHOTS, 'offline-send-queue-sent.png') })
  ok('AC8 online: exactly one message, sent under the same msg_id, no longer waiting',
    online.length === 1 && online[0].waiting === '' && online[0].msgId === (offline[0] && offline[0].msgId), { offline, online })
  ok('no page error', errors.length === 0, errors)
  await p.close()
  await chunkNeverLoaded(server, browser)
} finally {
  await browser.close()
  await server.stop()
}

const failed = results.filter((r) => !r.ok)
console.log(failed.length ? `FAIL: ${failed.length}/${results.length}` : `${results.length}/${results.length} checks passed`)
process.exit(failed.length ? 1 : 0)
