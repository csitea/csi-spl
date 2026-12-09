// SPL-7385 (owner HUM-10, t1 4aebdaf5): the left panel's list tabs. Poll
// 325d9800 answer A (msg db3bcad1): "Three: Channels | Tags | Recent".
// "Recent should be defined by the most visited topics that particular user
// has visited ... just the last 24 hours' most visited topics."
//
// Checks, at 1440 px and 390 px (a phone, 44 px targets):
//   tabs     three tabs, Channels | Tags | Recent, in that order, Channels
//            selected on /; no Discussions tab
//   recent   the reader's opens (spool.mock.visits, as GET /v1/me/visits)
//            ranked most opened first: C 3, B 2, A 1; B's 5 opens of 25 h
//            ago are left out (with them B would lead with 7)
//   open     a Recent row opens /t/<topic>, and that open counts (A 1 -> 2)
//   remember the tab picked survives the next load of / (the list_tab
//            preference, kept in the opt-in mock session as the hub keeps it)
//   lazy     owner form 90ead457 answer B, "Make the Recent tab load only when
//            clicked": no chunk the prerendered / or the SPA fallback names
//            with src= or modulepreload (perf-budget.py's first screen) holds
//            the Recent panel's code or its words (prefetch at idle is fine),
//            and the panel is not in the page until Recent is clicked
//
// Control: on master there is no Recent tab, so tabs / recent / remember FAIL;
// with Recent mounted eagerly, or its strings back under sidebar.*, lazy FAILS.
//
//   BASE_URL=<generated mock bundle> node tests/e2e/left-panel-list-tabs.test.mjs
import { createRequire } from 'node:module'
import { pathToFileURL } from 'node:url'
import { startServer } from './lib/server.mjs'
import { CHROME_LAUNCH_ARGS } from './lib/viewport.mjs'

const NAV = Number(process.env.NAV_TIMEOUT ?? 90000)
const STEP = 15000
const A = 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa'
const B = 'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb'
const C = 'cccccccc-cccc-4ccc-8ccc-cccccccccccc'
const H = 60 * 60 * 1000
const results = []
function check(name, pass, ev) {
  results.push({ name, ok: pass })
  console.log(`  ${pass ? 'OK  ' : 'FAIL'} ${name}${ev === undefined ? '' : ' ' + JSON.stringify(ev)}`)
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

const sleep = (ms) => new Promise((r) => setTimeout(r, ms))
/* read until want(value) holds or ms pass; the last read is returned either way */
async function until(read, want, ms = STEP) {
  const t0 = Date.now()
  let v = await read()
  while (!want(v) && Date.now() - t0 < ms) {
    await sleep(100)
    v = await read()
  }
  return v
}

const TABS = '[data-testid=channels-subtabs] [role=tab]'
const tabIds = (p) => p.$$eval(TABS, (els) => els.map((el) => el.dataset.testid)).catch(() => [])
const selected = (p) => p.$$eval(TABS, (els) => els.filter((el) => el.getAttribute('aria-selected') === 'true').map((el) => el.dataset.testid)).catch(() => [])
const recentRows = (p) => p.$$eval('[data-testid=recent-topic-row]', (els) => els.filter((el) => el.getClientRects().length)
  .map((el) => [el.dataset.task, el.querySelector('[data-testid=recent-topic-count] [aria-hidden=true]')?.textContent.trim()])).catch(() => [])
const path = (p) => p.evaluate(() => decodeURIComponent(location.pathname))
/* the Recent panel's own markers: its template's test ids and its en words,
   its gate word recent_tab.visits too (a-135 R7 W1: no sidebar file names it) */
const RECENT_MARKERS = ['recent-topic-row', 'recent-topics-empty', 'No topic opened in the last 24 hours', 'most opened first. Click one to open it', 'Opens in the last 24 hours']

/* perf-budget.py's first screen of a document: <script src=> and <link rel=modulepreload> */
async function firstScreenChunks(doc) {
  const html = await (await fetch(server.base + doc)).text()
  return [...new Set([
    ...[...html.matchAll(/<script\b[^>]*\bsrc="(\/_nuxt\/[A-Za-z0-9._-]+\.js)"/g)].map((m) => m[1]),
    ...[...html.matchAll(/<link\b[^>]*>/g)].map((m) => m[0]).filter((tag) => /\brel="modulepreload"/.test(tag))
      .map((tag) => (tag.match(/\bhref="(\/_nuxt\/[A-Za-z0-9._-]+\.js)"/) || [])[1]).filter(Boolean),
  ])]
}

async function lazyRecent() {
  for (const doc of ['/index.html', '/200.html']) {
    const chunks = await firstScreenChunks(doc)
    const hits = []
    for (const src of chunks) {
      const body = await (await fetch(server.base + src)).text()
      for (const mk of RECENT_MARKERS) if (body.includes(mk)) hits.push(`${src}: ${mk}`)
    }
    check(`${doc} names its first-screen chunks`, chunks.length > 0, chunks.length)
    check(`${doc}: no Recent code or words on the first screen (B: load on click)`, hits.length === 0, hits)
  }
}

/* the opens, seeded once per page (a reload keeps what the page recorded since) */
function opensSeed(now) {
  const at = (h) => now - h * H
  return [
    ...[1, 2, 3].map((h) => ({ task_id: C, at: at(h) })),
    ...[1, 2].map((h) => ({ task_id: B, at: at(h) })),
    ...[25, 25, 25, 25, 25].map((h) => ({ task_id: B, at: at(h) })),
    { task_id: A, at: at(4) },
  ]
}

async function open(browser, width, height) {
  const p = await browser.newPage()
  await p.setViewport(width < 821 ? { width, height, isMobile: true, hasTouch: true } : { width, height })
  await p.evaluateOnNewDocument((opens) => {
    try {
      if (localStorage.getItem('spool.mock.visits') === null) localStorage.setItem('spool.mock.visits', JSON.stringify(opens))
      if (localStorage.getItem('spool.mock.session') === null) {
        localStorage.setItem('spool.mock.session', JSON.stringify({ hum: 'HUM-1', name: 'FirstName LastName', email: 'member@example.com', t: 'mock' }))
      }
    } catch { /* no storage: the checks fail */ }
  }, opensSeed(Date.now()))
  await p.goto(server.base + '/', { waitUntil: 'networkidle2', timeout: NAV })
  await p.waitForSelector('[data-testid=channels-subtabs]', { visible: true, timeout: STEP }).catch(() => null)
  return p
}

async function run(browser, width, height) {
  const phone = width < 821
  const press = (sel) => (phone ? p.tap(sel) : p.click(sel))
  const p = await open(browser, width, height)

  const tabs = await tabIds(p)
  check(`${width}: three tabs, Channels | Tags | Recent`, tabs.join() === 'channels-subtab-channels,channels-subtab-tags,channels-subtab-recent', tabs)
  const names = await p.$$eval(TABS, (els) => els.map((el) => el.textContent.trim())).catch(() => [])
  check(`${width}: the tabs read Channels, Tags, Recent`, names.join() === 'Channels,Tags,Recent', names)
  check(`${width}: no Discussions tab anywhere`, !(await p.$('[data-testid$=-discussions]')))
  check(`${width}: / opens on Channels`, (await selected(p)).join() === 'channels-subtab-channels')
  if (phone) {
    const heights = await p.$$eval(TABS, (els) => els.map((el) => Math.round(el.getBoundingClientRect().height))).catch(() => [])
    check('390: the three tabs are 44 px targets', heights.length === 3 && heights.every((h) => h >= 44), heights)
  }

  check(`${width}: the Recent panel is not built before its tab is clicked`, !(await p.$('[data-testid=channels-subpanel-recent], [data-testid=recent-topics-loading]')))
  await press('[data-testid=channels-subtab-recent]').catch(() => null)
  check(`${width}: Recent selected after a ${phone ? 'tap' : 'click'}`, (await until(() => selected(p), (s) => s.join() === 'channels-subtab-recent')).join() === 'channels-subtab-recent')
  const rows = await until(() => recentRows(p), (r) => r.length === 3)
  check(`${width}: Recent = most opened in 24 h first (C 3, B 2, A 1); opens of 25 h ago left out`,
    JSON.stringify(rows) === JSON.stringify([[C, '3'], [B, '2'], [A, '1']]), rows)
  const titles = await p.$$eval('[data-testid=recent-topic-row] .label', (els) => els.map((el) => el.textContent.trim())).catch(() => [])
  check(`${width}: each row shows its topic title`, titles.length === 3 && titles.every((x) => x && !/^[0-9a-f]{8}$/.test(x)), titles)

  /* the next load, from the front door: a reload of /lobby opens the rail's
     default section (tabForPath has none for /lobby), as on master */
  await p.goto(server.base + '/', { waitUntil: 'networkidle2', timeout: NAV })
  await p.waitForSelector('[data-testid=channels-subtabs]', { visible: true, timeout: STEP }).catch(() => null)
  check(`${width}: the picked tab (Recent) survives the next load`, (await until(() => selected(p), (s) => s.join() === 'channels-subtab-recent')).join() === 'channels-subtab-recent', await selected(p))

  await until(() => recentRows(p), (r) => r.length === 3)
  await press(`[data-testid=recent-topic-row][data-task="${A}"]`).catch(() => null)
  check(`${width}: a Recent row opens /t/<topic>`, (await until(() => path(p), (v) => v.endsWith('/t/' + A))).endsWith('/t/' + A), await path(p))
  /* the visit hook loads with import() (form 90ead457 B), so the count lands a moment after the route */
  const after = await until(() => p.evaluate((a) => JSON.parse(localStorage.getItem('spool.mock.visits') || '[]').filter((o) => o.task_id === a).length, A), (n) => n === 2)
  check(`${width}: that open counts (A: 1 -> 2 opens)`, after === 2, after)

  /* a page that names its place opens its own tab, not the remembered Recent (a-135 R7 W3) */
  await p.goto(server.base + '/channel/general', { waitUntil: 'networkidle2', timeout: NAV })
  await p.waitForSelector('[data-testid=channels-subtabs]', { visible: true, timeout: STEP }).catch(() => null)
  await sleep(500)
  check(`${width}: a cold load of /channel/general opens Channels, not the remembered Recent`, (await selected(p)).join() === 'channels-subtab-channels', await selected(p))

  if (process.env.SHOT_DIR) await p.screenshot({ path: `${process.env.SHOT_DIR}/left-panel-list-tabs-${width}.png` })
  await p.close()
}

const server = await startServer()
const browser = await launch()
try {
  console.log('-- first screen')
  await lazyRecent()
  console.log('-- 1440x900')
  await run(browser, 1440, 900)
  console.log('-- 390x740 phone')
  const ctx = await browser.createBrowserContext()
  await run(ctx, 390, 740)
} finally {
  await browser.close()
  await server.stop()
}

const failed = results.filter((r) => !r.ok).length
console.log(failed ? `left-panel-list-tabs: ${failed} FAILED` : `left-panel-list-tabs: all ${results.length} passed`)
process.exit(failed ? 1 : 0)
