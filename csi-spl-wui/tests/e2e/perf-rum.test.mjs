// Spec 066 lane L6: the real-user timing measurement points M1..M8, proved in
// a real browser on the mock build, from the batches the page actually sends.
//
// The CI bundle is built with RUM off (perf.rum_enabled is cnf, not the mock's
// business), so this gate turns it on for its own page only: the served HTML's
// runtime config gets perfRum "1" and an api base on the bundle's own origin.
// Everything else is the shipped code path:
//   - the collector loads after onNuxtReady, its batches POST to
//     /v1/perf/samples (answered here 202 {"hub_ms"}, the hub's contract) and
//     the rest leaves in a sendBeacon on pagehide (captured)
//   - the composer types and sends (M6, M6b, M3), a message from someone else
//     arrives through the channel store's live-frame entry (M4, on the clock
//     the first 202 gave), the feed scrolls (M7), the router switches page (M5)
//   - the 30 s flush timer runs in 0.4 s
//
// M8 reconnect_live is NOT here: the mock build never opens a live socket
// (useLive.ensure returns null in mock), so no page of it can reconnect.
// tests/unit/perf-mark.test.mjs drives live-ws.mjs for M8, with its control.
//
// Checks, desktop then phone:
//   every metric but M8 appears in a captured batch: load_rail,
//   load_messages, send_ack, deliver_visible, switch_view (view=channel),
//   type_next_paint, inp, scroll_jank, with the right device; a sample has
//   only the allowed fields, and no batch carries a message id, a task id, an
//   agent id or any text that was typed or received.
//   The usage counter (SPL-7607, spec 027 ui-usage-counter.md section 2) rides
//   on the collector's start and beacons to its own endpoint,
//   /v1/perf/ui-counts, on pagehide: the samples shape is checked on the
//   samples endpoint only; any other beacon must be that counter, its body
//   {"counts": {"<key>": <n>}} and nothing else; the no-id-or-text check
//   reads every body, the counter's included.
//   The phone opens /channel/alerts on the feed with the section strip (the
//   rail) on top (SPL-3785), so load_rail is timed there too, and on / where
//   the phone opens on the full rail.
//
// Run:
//   BASE_URL=<generated mock bundle> node tests/e2e/perf-rum.test.mjs
import { createRequire } from 'node:module'
import { pathToFileURL } from 'node:url'
import { startServer } from './lib/server.mjs'
import { CHROME_LAUNCH_ARGS } from './lib/viewport.mjs'

const NAV_TIMEOUT = Number(process.env.NAV_TIMEOUT ?? 60000)
const PATH = '/channel/alerts'
const SWITCH_TO = '/lobby'
const TYPED = 'perf-typed-secret-7'
const OTHER = 'perf-other-secret-9'
const SAMPLES_PATH = '/v1/perf/samples'
const COUNTS_PATH = '/v1/perf/ui-counts'
const FIELDS = new Set(['session_id', 'metric', 'value_ms', 'device', 'outcome', 'build', 'view', 'cache', 'hidden_s', 'net', 'ratio', 'clock_err_ms',
  'visit', 'auto', 'net_ms', 'files_ms', 'start_ms', 'wait_ms', 'show_ms'])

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

/** Runs in the page before any of its scripts: beacon capture and a fast flush. */
function pageShims() {
  const T = { beacons: [] }
  window.__perfT = T
  navigator.sendBeacon = (url, body) => { T.beacons.push({ url: String(url), body: String(body) }); return true }
  const st = window.setTimeout.bind(window)
  window.setTimeout = (fn, ms, ...a) => st(fn, ms === 30000 ? 400 : ms, ...a)
}

/**
 * One page in a fresh browser context (a second page of a shared context got
 * the cached, unrewritten HTML: RUM off), RUM turned on in its HTML, batches
 * and beacons captured, signed in for the ingest (the mock has no session).
 */
async function openPage(browser, base, phone, path) {
  const tag = phone ? 'phone' : 'desktop'
  const ctx = await browser.createBrowserContext()
  const p = await ctx.newPage()
  const posts = []
  const errors = []
  p.on('pageerror', (e) => errors.push(String(e).slice(0, 200)))
  if (process.env.E2E_VERBOSE) p.on('console', (m) => console.log(`    [${tag} console] ${m.text().slice(0, 160)}`))
  await p.setRequestInterception(true)
  p.on('request', async (req) => {
    try {
      const url = req.url()
      if (req.isNavigationRequest() && req.resourceType() === 'document' && url.startsWith(base)) {
        const html = await (await fetch(url)).text()
        const body = html.replace(/perfRum:"0"/, 'perfRum:"1"').replace(/apiBase:"[^"]*"/, `apiBase:"${base}"`)
        return req.respond({ status: 200, contentType: 'text/html; charset=utf-8', body })
      }
      if (url === `${base}/v1/perf/samples` && req.method() === 'POST') {
        posts.push(String(req.postData() || ''))
        return req.respond({ status: 202, contentType: 'application/json', body: JSON.stringify({ hub_ms: Date.now() }) })
      }
      return req.continue()
    } catch {
      return req.continue().catch(() => {})
    }
  })
  await p.evaluateOnNewDocument(pageShims)
  if (phone) await p.setViewport({ width: 390, height: 844, isMobile: true, hasTouch: true })
  else await p.setViewport({ width: 1440, height: 900 })
  await p.goto(base + path, { waitUntil: 'networkidle2', timeout: NAV_TIMEOUT })
  await p.evaluate(() => {
    document.querySelector('#__nuxt').__vue_app__.config.globalProperties.$pinia._s.get('session').state = 'in'
  })
  return { ctx, p, posts, errors, tag }
}

/** The metrics in the batches POSTed so far (the 30 s flush runs every 0.4 s here). */
const posted = (page) => {
  const seen = new Set()
  for (const b of page.posts) {
    try { for (const s of JSON.parse(b).samples || []) seen.add(s.metric) } catch { /* the shape check is collect()'s */ }
  }
  return seen
}
/** Wait until every metric in `want` is in a POSTed batch, or `max` runs out
    (a metric that never comes fails its check below, as before). */
async function untilPosted(page, want, max = 8000) {
  const end = Date.now() + max
  while (Date.now() < end && !want.every((m) => posted(page).has(m))) await sleep(100)
}

/** The usage counter's body (spec 027 ui-usage-counter.md section 2): {"counts": {"<key>": 1..1000}} and nothing else. */
function countsBodyOk(body) {
  try {
    const j = JSON.parse(body)
    const keys = Object.keys(j)
    if (keys.length !== 1 || keys[0] !== 'counts' || !j.counts || typeof j.counts !== 'object' || Array.isArray(j.counts)) return false
    return Object.values(j.counts).every((n) => Number.isInteger(n) && n >= 1 && n <= 1000)
  } catch { return false }
}

const pathOf = (url) => new URL(url, 'http://beacon.invalid').pathname

/**
 * pagehide (the final beacons), then every sample the page sent, whether every
 * samples body had the wire shape, and the beacons that are neither samples
 * nor the usage counter's (its own endpoint and body). `bodies` is every body.
 */
async function collect(page) {
  await page.p.evaluate(() => window.dispatchEvent(new Event('pagehide')))
  await sleep(300)
  const beacons = await page.p.evaluate(() => window.__perfT.beacons)
  const toSamples = beacons.filter((b) => pathOf(b.url) === SAMPLES_PATH).map((b) => b.body)
  const others = beacons.filter((b) => pathOf(b.url) !== SAMPLES_PATH)
  const strangers = others.filter((b) => pathOf(b.url) !== COUNTS_PATH || !countsBodyOk(b.body))
  const rumBodies = [...page.posts, ...toSamples]
  const samples = []
  let shapeOk = true
  for (const b of rumBodies) {
    try {
      const j = JSON.parse(b)
      if (Object.keys(j).some((k) => k !== 'samples' && k !== 'dropped')) shapeOk = false
      for (const s of j.samples || []) samples.push(s)
    } catch { shapeOk = false }
  }
  console.log(`  ${page.tag}: ${page.posts.length} POST + ${toSamples.length} samples beacon + ${others.length} other beacon, ${samples.length} samples: ${[...new Set(samples.map((s) => s.metric))].join(' ')}`)
  return { bodies: [...rumBodies, ...others.map((b) => b.body)], samples, shapeOk, strangers }
}

async function run(browser, base, phone) {
  const page = await openPage(browser, base, phone, PATH)
  const { p, errors, tag } = page
  await p.waitForSelector('article.msg[data-msg-id]', { timeout: NAV_TIMEOUT })
  /* the load's batch is in, so the first 202 has given deliver_visible its clock */
  await untilPosted(page, ['load_messages', 'load_rail'])

  /* M6 + M6b: type in the composer; one keydown handler is made slow so an Event Timing entry exists */
  await p.evaluate(() => {
    let slow = true
    document.addEventListener('keydown', () => {
      if (!slow) return
      slow = false
      const t = performance.now()
      while (performance.now() - t < 40) { /* a long task on purpose */ }
    }, true)
  })
  const ta = (await p.$('form.composer.omnibox--global textarea')) ? 'form.composer.omnibox--global textarea' : 'form.composer textarea'
  await p.focus(ta)
  await p.type(ta, TYPED, { delay: 15 })
  /* M3: send it (Enter, or GO when Enter is a newline here) */
  await p.keyboard.press('Enter')
  await sleep(300)
  const stillThere = await p.evaluate((sel) => (document.querySelector(sel) || {}).value || '', ta)
  if (stillThere.includes(TYPED)) {
    const go = await p.$('form.composer [data-testid=send]')
    if (go) await go.click()
  }
  await untilPosted(page, ['send_ack', 'type_next_paint'])

  /* M4: a message from someone else arrives live (after the first 202 gave the clock) */
  const delivered = await p.evaluate((other) => {
    const ch = document.querySelector('#__nuxt').__vue_app__.config.globalProperties.$pinia._s.get('channel')
    const id = `00000000-0000-4000-8000-${String(Date.now()).slice(-12)}`
    ch.ingestLive({ msg_id: id, task_id: id, channel: 'alerts', from: 'HUM-9', from_box: 'box-wui', to: 'ALL-0', kind: 'note', body: other, files: [], is_parent: 1, received_at: new Date(Date.now() - 40).toISOString() })
    return Boolean(ch.lastLive)
  }, OTHER)
  await untilPosted(page, ['deliver_visible'])

  /* M7: a scroll burst in the feed */
  await p.evaluate(async () => {
    const el = document.querySelector('.feed-body')
    if (!el) return
    if (el.scrollHeight <= el.clientHeight + 40) {
      const pad = document.createElement('div')
      pad.style.height = '3000px'
      el.appendChild(pad)
    }
    for (let i = 0; i < 12; i++) {
      el.scrollTop += 60
      await new Promise((r) => requestAnimationFrame(r))
    }
  })
  await untilPosted(page, ['scroll_jank'])

  /* M5: switch to another page (the lobby is a channel) */
  await p.evaluate((to) => document.querySelector('#__nuxt').__vue_app__.config.globalProperties.$router.push(to), SWITCH_TO)
  await p.waitForSelector('article.msg[data-msg-id]', { timeout: NAV_TIMEOUT })
  await untilPosted(page, ['switch_view'])

  const secrets = await p.evaluate(() => {
    const st = document.querySelector('#__nuxt').__vue_app__.config.globalProperties.$pinia.state.value
    const ids = []
    for (const v of Object.values(st)) {
      for (const m of (v && Array.isArray(v.messages) ? v.messages : [])) ids.push(String(m.msg_id || ''), String(m.task_id || ''))
    }
    return ids.filter((x) => x.length >= 8)
  })
  const { bodies, samples, shapeOk, strangers } = await collect(page)
  await page.ctx.close()

  const by = (m) => samples.filter((s) => s.metric === m)
  /* SPL-3785: on a phone the feed is the open panel with the section strip
     (the rail) on top of it, so the rail's first tab is timed there too */
  for (const m of ['load_rail', 'load_messages', 'send_ack', 'deliver_visible', 'type_next_paint', 'inp', 'scroll_jank']) {
    ok(`${tag}: ${m} in a captured batch, device=${tag}`, by(m).length > 0 && by(m).every((s) => s.device === tag), by(m).slice(0, 2))
  }
  const sw = by('switch_view')
  ok(`${tag}: switch_view in a captured batch, view=channel, device=${tag}`, sw.length > 0 && sw.every((s) => s.device === tag) && sw.some((s) => s.view === 'channel'), sw.slice(0, 2))
  const dv = by('deliver_visible')
  ok(`${tag}: the live message reached the feed`, delivered)
  ok(`${tag}: deliver_visible carries its clock error bound`, dv.length > 0 && dv.every((s) => Number.isInteger(s.clock_err_ms) && s.clock_err_ms <= 250), dv)
  /* SPL-9762: the opening time in parts, from this Chrome's own timings; and
     this browser is under automation, so every sample says so */
  const partsOf = (s) => ['net_ms', 'files_ms', 'start_ms', 'wait_ms', 'show_ms'].map((k) => s[k])
  ok(`${tag}: load_messages carries its five parts, which add up to it within 3 ms, and its visit`, by('load_messages').length === 1 && by('load_messages').every((s) =>
    partsOf(s).every((v) => Number.isInteger(v) && v >= 0) && Math.abs(partsOf(s).reduce((a, b) => a + b, 0) - s.value_ms) <= 3 && s.files_ms > 0 && ['first', 'repeat'].includes(s.visit)), by('load_messages'))
  ok(`${tag}: every sample of this automated browser is marked`, samples.length > 0 && samples.every((s) => s.auto === true))
  const extra = samples.filter((s) => Object.keys(s).some((k) => !FIELDS.has(k)))
  ok(`${tag}: every sample has only the allowed fields; bodies are {samples, dropped}`, shapeOk && extra.length === 0, extra.slice(0, 2))
  ok(`${tag}: every other beacon is the usage counter's: ${COUNTS_PATH}, body {counts} only`, strangers.length === 0, strangers.slice(0, 2))
  const all = bodies.join('\n')
  const leaked = [TYPED, OTHER, 'HUM-', 'alerts', 'lobby', '/channel', ...secrets].filter((x) => all.includes(x))
  ok(`${tag}: no id or text in any batch (${secrets.length} store ids checked)`, leaked.length === 0 && secrets.length > 0, leaked.slice(0, 3))
  ok(`${tag}: no page error`, errors.length === 0, errors.slice(0, 3))
}

/** A phone landing on / opens on the rail: M1 is timed there, with device=phone. */
async function railRun(browser, base) {
  const page = await openPage(browser, base, true, '/')
  await page.p.waitForSelector('[data-testid=sidebar-tab-flow]', { visible: true, timeout: NAV_TIMEOUT })
  await untilPosted(page, ['load_rail'])
  const { samples, strangers } = await collect(page)
  await page.ctx.close()
  const rail = samples.filter((s) => s.metric === 'load_rail')
  ok('phone on /: load_rail in a captured batch, device=phone, with its cache', rail.length === 1 && rail[0].device === 'phone' && ['cold', 'warm'].includes(rail[0].cache), rail)
  ok(`phone on /: every other beacon is the usage counter's: ${COUNTS_PATH}, body {counts} only`, strangers.length === 0, strangers.slice(0, 2))
  ok('phone on /: no page error', page.errors.length === 0, page.errors.slice(0, 3))
}

const browser = await launch()
const server = await startServer()
try {
  for (const phone of [false, true]) await run(browser, server.base, phone)
  await railRun(browser, server.base)
} finally {
  await browser.close()
  await server.stop()
}

const failed = results.filter((r) => !r.ok)
console.log(`\n${results.length - failed.length}/${results.length} checks passed`)
if (failed.length) {
  console.error('FAILED:', failed.map((r) => r.name).join(' | '))
  process.exit(1)
}
