// Spec 066 section 14.4 (SPL-9763): the four waiting times of a build, timed
// in the lab BEFORE it is released: load_messages (first and repeat visit),
// switch_view, send_ack and type_next_paint, on a throttled phone.
//
// The page times itself: the numbers are the samples the shipped collector
// posts, not a second stopwatch. Each arm (base, the same base again, head) is
// a generated mock bundle served from disk by this file, gzipped, with the
// collector turned on in its HTML. The rounds are interleaved and the order of
// the arms turns each round, so a busy machine slows all of them alike. The
// second base arm is the noise: whatever it shows is no change of the code.
//
// What it cannot see: the hub. The mock answers in the page, so a slower API
// is not in these numbers.
//
//   BASE_DIST=<public dir> HEAD_DIST=<public dir> OUT=<file.json> [N=8] \
//     node tests/e2e/perf-wait-lab.timing.mjs
//
// It writes {"kind":"wui-wait-lab","samples":[[arm, round, metric, ms, visit]]}
// and judges nothing: csi-spl-orc `do_spl_wui_wait_lab` runs it and compares.
import { createRequire } from 'node:module'
import { createServer } from 'node:http'
import { existsSync, readFileSync, statSync, writeFileSync } from 'node:fs'
import { extname, join, normalize } from 'node:path'
import { pathToFileURL } from 'node:url'
import { gzipSync } from 'node:zlib'
import { CHROME_LAUNCH_ARGS } from './lib/viewport.mjs'

const need = (k) => { if (!process.env[k]) { console.error(`FATAL ${k} must be set`); process.exit(2) } return process.env[k] }
const ARMS = [['base', need('BASE_DIST')], ['base2', need('BASE_DIST')], ['head', need('HEAD_DIST')]]
const OUT = need('OUT')
const N = Number(process.env.N || 8)
const PATH = '/channel/alerts'
const WAIT_MS = 30000
/* a mid phone on a slow 4G: CPU 4x, 150 ms round trip, 1.6 Mbit/s down */
const PHONE = { width: 390, height: 844, isMobile: true, hasTouch: true, deviceScaleFactor: 3 }
const CPU = 4
const NET = { offline: false, latency: 150, downloadThroughput: 1.6e6 / 8, uploadThroughput: 750e3 / 8 }
const TYPES = { '.html': 'text/html; charset=utf-8', '.js': 'text/javascript; charset=utf-8', '.css': 'text/css; charset=utf-8', '.json': 'application/json', '.svg': 'image/svg+xml', '.png': 'image/png', '.webp': 'image/webp', '.woff2': 'font/woff2' }
const sleep = (ms) => new Promise((r) => setTimeout(r, ms))

function fileOf(root, pathname) {
  const p = normalize(decodeURIComponent(pathname)).replace(/^(\.\.[/\\])+/, '')
  for (const c of [p, `${p}.html`, join(p, 'index.html')]) {
    const f = join(root, c)
    if (existsSync(f) && statSync(f).isFile()) return f
  }
  return join(root, '200.html')
}

/** One arm: its bundle on a free port, and the samples its pages posted. */
async function serveArm(root) {
  const samples = []
  const cache = new Map()
  const answer = (file, base) => {
    if (!cache.has(file)) {
      let body = readFileSync(file)
      if (file.endsWith('.html')) body = Buffer.from(String(body).replace(/perfRum:"0"/, 'perfRum:"1"').replace(/apiBase:"[^"]*"/, `apiBase:"${base}"`))
      cache.set(file, gzipSync(body))
    }
    return cache.get(file)
  }
  const server = createServer((req, res) => {
    const url = new URL(req.url, 'http://lab.invalid')
    if (req.method === 'POST') {
      let body = ''
      req.on('data', (d) => { body += d })
      req.on('end', () => {
        if (url.pathname === '/v1/perf/samples') samples.push(...(JSON.parse(body).samples || []))
        res.writeHead(202, { 'content-type': 'application/json' })
        res.end(JSON.stringify({ hub_ms: Date.now() }))
      })
      return
    }
    const file = fileOf(root, url.pathname)
    res.writeHead(200, {
      'content-type': TYPES[extname(file)] || 'application/octet-stream',
      'content-encoding': 'gzip',
      'cache-control': url.pathname.startsWith('/_nuxt/') ? 'public, max-age=31536000, immutable' : 'no-cache',
    })
    res.end(answer(file, `http://${req.headers.host}`))
  })
  await new Promise((r) => server.listen(0, '127.0.0.1', r))
  return { samples, base: `http://127.0.0.1:${server.address().port}`, stop: () => server.close() }
}

/** In the page before its scripts: the collector's 30 s flush runs in 0.4 s. */
function fastFlush() {
  const st = window.setTimeout.bind(window)
  window.setTimeout = (fn, ms, ...a) => st(fn, ms === 30000 ? 400 : ms, ...a)
}

async function open(ctx, arm) {
  const p = await ctx.newPage()
  await p.setViewport(PHONE)
  await p.evaluateOnNewDocument(fastFlush)
  const cdp = await p.createCDPSession()
  await cdp.send('Network.enable')
  await cdp.send('Network.emulateNetworkConditions', NET)
  await cdp.send('Emulation.setCPUThrottlingRate', { rate: CPU })
  await p.goto(arm.base + PATH, { waitUntil: 'load', timeout: 90000 })
  await p.waitForSelector('article.msg[data-msg-id]', { timeout: WAIT_MS })
  await p.evaluate(() => { document.querySelector('#__nuxt').__vue_app__.config.globalProperties.$pinia._s.get('session').state = 'in' })
  return p
}

/** Wait for a posted sample of `metric` after index `from`; a metric that never comes fails the run. */
async function posted(arm, metric, from) {
  for (const end = Date.now() + WAIT_MS; Date.now() < end; await sleep(50)) {
    if (arm.samples.slice(from).some((s) => s.metric === metric)) return
  }
  throw new Error(`no ${metric} sample was posted in ${WAIT_MS} ms`)
}

/** Type and send: Enter, or GO where Enter is a new line. */
async function send(p, box, text) {
  await p.focus(box)
  await p.type(box, text, { delay: 60 })
  await p.keyboard.press('Enter')
  await sleep(500)
  if (await p.$eval(box, (el, t) => el.value.includes(t), text)) await p.click('form.composer [data-testid=send]')
  await sleep(500)
}

/** One visit pair: a first visit, then a repeat visit that also types, sends and switches. */
async function round(browser, arm) {
  const ctx = await browser.createBrowserContext()
  const from = arm.samples.length
  try {
    const first = await open(ctx, arm)
    await posted(arm, 'load_messages', from)
    await first.close()
    const again = arm.samples.length
    const p = await open(ctx, arm)
    await posted(arm, 'load_messages', again)
    const box = (await p.$('form.composer.omnibox--global textarea')) ? 'form.composer.omnibox--global textarea' : 'form.composer textarea'
    /* two sends: the first feed change after the collector loaded is only its
       baseline (perfFeedPair), so a send that comes that early is not timed */
    await send(p, box, 'lab one')
    await send(p, box, 'lab two')
    await posted(arm, 'send_ack', again)
    await posted(arm, 'type_next_paint', again)
    await p.evaluate(() => document.querySelector('#__nuxt').__vue_app__.config.globalProperties.$router.push('/lobby'))
    await posted(arm, 'switch_view', again)
  } finally {
    await ctx.close()
  }
  return arm.samples.slice(from)
}

async function launch() {
  const require = createRequire(import.meta.url)
  const spec = process.env.PUPPETEER_CORE || require.resolve('puppeteer-core')
  const mod = await import(pathToFileURL(spec).href)
  return (mod.default ?? mod).launch({ executablePath: process.env.CHROME_PATH || '/usr/bin/google-chrome', headless: true, args: CHROME_LAUNCH_ARGS })
}

const METRICS = ['load_messages', 'switch_view', 'send_ack', 'type_next_paint']
const browser = await launch()
const arms = []
const samples = []
try {
  for (const [name, root] of ARMS) arms.push({ name, ...(await serveArm(root)) })
  await round(browser, arms[0]) /* the warm-up, not counted */
  for (let n = 0; n < N; n++) {
    for (let i = 0; i < arms.length; i++) {
      const arm = arms[(n + i) % arms.length]
      for (const s of await round(browser, arm)) {
        if (METRICS.includes(s.metric)) samples.push([arm.name, n, s.metric, s.value_ms, s.visit || null])
      }
    }
    console.log(`round ${n + 1}/${N}`)
  }
} finally {
  await browser.close()
  for (const a of arms) a.stop()
}
writeFileSync(OUT, JSON.stringify({ kind: 'wui-wait-lab', rounds: N, samples }))
