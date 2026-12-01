// SPL-6894 (owner HUM-10, csitea 486aae0a, msgs 56e83759, 9baeec3f): a saved
// spec 050 collapse never hides the work. The owner had collapsed the thread
// pane with its triangle; every topic then opened as a strip, and the strip's
// expand control was hard to see: opacity 0.5, the muted colour, and its 24 px
// box ran 1 px past the 22 px inside of the 24 px strip (two 1 px seams).
//
//   mock tenant, signed in as HUM-1, /channel/lobby
//     O  every combination of the three saved collapse flags (2^3), at 1440
//        and 1100 px: opening a topic by ?topic= (and by a card click while
//        the middle pane shows its cards) leaves the opened topic visible
//        (thread pane >= 280 px, inside the viewport, not a strip), and every
//        strip left collapsed shows its control inside the viewport, inside
//        its strip, and on top (elementFromPoint hits it)
//     S  all three panes as strips, close_buttons unset / mac / windows,
//        LTR and RTL, at 1440 and 1100 px, in all 7 themes: each strip's
//        control sits inside its strip and the viewport, is on top, has
//        opacity 1, and its glyph has >= 3:1 contrast against the strip
//
// Run:
//   BASE_URL=<generated bundle> pnpm run test:e2e collapsed-strip-visible
import { createRequire } from 'node:module'
import { pathToFileURL } from 'node:url'
import { startServer } from './lib/server.mjs'
import { CHROME_LAUNCH_ARGS } from './lib/viewport.mjs'

const NAV_TIMEOUT = Number(process.env.NAV_TIMEOUT ?? 60000)
const PATH = '/channel/lobby'
const CARD = '.spool-main article.msg[data-task-id]'
const PANES = ['channels', 'topic', 'threads']
const TOPIC_MIN = 280
const WIDTHS = [1440, 1100]
const THEMES = ['dark', 'light', 'light-violet', 'light-green', 'light-yellow', 'light-orange', 'light-red']
const CLOSE = [null, 'mac', 'windows']

const results = []
const ok = (name, pass, ev) => {
  results.push({ name, ok: Boolean(pass) })
  console.log(`  ${pass ? 'OK  ' : 'FAIL'} ${name}${pass || ev === undefined ? '' : ' ' + JSON.stringify(ev)}`)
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

/* in the page: the thread pane and every collapsed strip with its control */
const probe = () => {
  const sh = document.querySelector('.spool-shell')
  const W = window.innerWidth
  const H = window.innerHeight
  const box = (r) => ({ l: Math.round(r.left * 10) / 10, r: Math.round(r.right * 10) / 10, t: Math.round(r.top), b: Math.round(r.bottom) })
  const rgb = (s) => (s.match(/[\d.]+/g) || []).map(Number)
  const lum = ([r, g, b]) => {
    const f = (c) => { c /= 255; return c <= 0.03928 ? c / 12.92 : ((c + 0.055) / 1.055) ** 2.4 }
    return 0.2126 * f(r) + 0.7152 * f(g) + 0.0722 * f(b)
  }
  /* the first opaque background from the control up: what the glyph is drawn on */
  const bgOf = (el) => {
    for (let e = el; e; e = e.parentElement) {
      const c = rgb(getComputedStyle(e).backgroundColor)
      if (c.length >= 3 && (c.length < 4 || c[3] > 0.5)) return c.slice(0, 3)
    }
    return [255, 255, 255]
  }
  const SEL = { channels: '.spool-shell > .sidebar', topic: '.spool-shell > .spool-main', threads: '.spool-shell > aside.topic' }
  const pane = document.querySelector(SEL.threads)
  const pr = pane ? pane.getBoundingClientRect() : null
  const strips = {}
  for (const name of Object.keys(SEL)) {
    if (!sh || sh.getAttribute(`data-collapse-${name}`) !== '1') continue
    const strip = document.querySelector(SEL[name])
    const btn = document.querySelector(`[data-test=pane-collapse-${name}]`)
    if (!strip || !btn) { strips[name] = { missing: !strip ? 'strip' : 'button' }; continue }
    const s = strip.getBoundingClientRect()
    const b = btn.getBoundingClientRect()
    const hit = document.elementFromPoint(b.left + b.width / 2, b.top + b.height / 2)
    const cs = getComputedStyle(btn)
    const fg = rgb(cs.color).slice(0, 3)
    const bg = bgOf(btn)
    const [hi, lo] = [lum(fg), lum(bg)].sort((x, y) => y - x)
    strips[name] = {
      strip: box(s),
      btn: box(b),
      inStrip: b.left >= s.left - 0.01 && b.right <= s.right + 0.01,
      inView: b.left >= 0 && b.right <= W && b.top >= 0 && b.bottom <= H,
      onTop: Boolean(hit && btn.contains(hit)),
      opacity: Number(cs.opacity),
      contrast: Math.round(((hi + 0.05) / (lo + 0.05)) * 100) / 100,
    }
  }
  return {
    W,
    dir: document.documentElement.dir || 'ltr',
    url: location.pathname + location.search,
    pane: pr ? box(pr) : null,
    paneWidth: pr ? Math.round(pr.width) : 0,
    threadsCollapsed: sh ? sh.getAttribute('data-collapse-threads') === '1' : null,
    strips,
  }
}

/* the opened topic is on screen: a real pane, inside the viewport */
const topicShown = (s) => Boolean(s.pane) && s.paneWidth >= TOPIC_MIN && !s.threadsCollapsed && s.pane.l >= 0 && s.pane.r <= s.W + 0.5
/* every strip's control is reachable: in the viewport, in its strip, on top */
const stripsReachable = (s) => Object.values(s.strips).every((x) => x.inView && x.inStrip && x.onTop)
const stripsVisible = (s) => Object.values(s.strips).every((x) => x.opacity === 1 && x.contrast >= 3)

async function waitFor(p, pred, ms = 8000) {
  const t0 = Date.now()
  let s = await p.evaluate(probe)
  while (Date.now() - t0 < ms && !pred(s)) {
    await sleep(150)
    s = await p.evaluate(probe)
  }
  return s
}

async function page(browser, { width, collapsed, close = null, path = PATH, waitCard = true }) {
  const ctx = await browser.createBrowserContext()
  const p = await ctx.newPage()
  const errors = []
  p.on('pageerror', (e) => errors.push(String(e).slice(0, 200)))
  p.setDefaultNavigationTimeout(NAV_TIMEOUT)
  await p.evaluateOnNewDocument((kv, cb) => {
    try {
      localStorage.setItem('spool.mock.session', JSON.stringify({ hum: 'HUM-1', email: 'owner@example.com', name: 'FirstName LastName', t: 't1', close_buttons: cb }))
      if (sessionStorage.getItem('e2e-seeded') !== '1') {
        for (const k of Object.keys(kv)) localStorage.setItem(k, kv[k])
        sessionStorage.setItem('e2e-seeded', '1')
      }
    } catch { /* private mode */ }
  }, { 'spool.pane-collapsed': JSON.stringify(collapsed) }, close)
  await p.setViewport({ width, height: 900, isMobile: false, hasTouch: false, deviceScaleFactor: 1 })
  await p.goto(`${srv.base}${path}`, { waitUntil: 'networkidle2' })
  if (waitCard) await p.waitForSelector(CARD, { visible: true, timeout: NAV_TIMEOUT })
  else await p.waitForSelector('.spool-shell', { timeout: NAV_TIMEOUT })
  await sleep(500)
  return { p, ctx, errors }
}

async function clickCard(p) {
  const card = await p.$(CARD)
  await card.evaluate((a) => a.scrollIntoView({ block: 'center' }))
  await sleep(300)
  const at = await card.evaluate((a) => {
    const r = (a.querySelector('.card-body') || a).getBoundingClientRect()
    return { x: r.left + Math.min(40, r.width / 4), y: r.top + r.height / 2 }
  })
  await p.mouse.click(at.x, at.y)
}

const combos = []
for (let m = 0; m < 8; m++) combos.push({ channels: Boolean(m & 1), topic: Boolean(m & 2), threads: Boolean(m & 4) })
const tagOf = (c) => PANES.map((n) => (c[n] ? n[0].toUpperCase() : '-')).join('')

const srv = await startServer()
const browser = await launch()
try {
  let taskId = ''
  {
    const { p, ctx } = await page(browser, { width: 1440, collapsed: {} })
    taskId = await p.$eval(CARD, (a) => a.getAttribute('data-task-id'))
    await ctx.close()
  }

  /* ---- O: every saved collapse, opened by ?topic= and by a card click ---- */
  for (const width of WIDTHS) {
    for (const c of combos) {
      const tag = `O ${width} ${tagOf(c)}`
      {
        const { p, ctx, errors } = await page(browser, { width, collapsed: c, path: `${PATH}?topic=${taskId}`, waitCard: false })
        const s = await waitFor(p, (x) => topicShown(x) && stripsReachable(x))
        ok(`${tag} ?topic=: the opened topic is visible`, topicShown(s), s)
        ok(`${tag} ?topic=: every strip's control is in view, in its strip, on top`, stripsReachable(s), s.strips)
        ok(`${tag} ?topic=: no page error`, errors.length === 0, errors)
        await ctx.close()
      }
      if (c.topic) continue /* the middle pane is a strip: no card to click */
      {
        const { p, ctx, errors } = await page(browser, { width, collapsed: c })
        await clickCard(p)
        const s = await waitFor(p, (x) => topicShown(x) && stripsReachable(x))
        ok(`${tag} card click: the opened topic is visible`, topicShown(s), s)
        ok(`${tag} card click: every strip's control is in view, in its strip, on top`, stripsReachable(s), s.strips)
        ok(`${tag} card click: no page error`, errors.length === 0, errors)
        await ctx.close()
      }
    }
  }

  /* ---- S: three strips, every corner rule, both directions, every theme ---- */
  for (const width of WIDTHS) {
    for (const close of CLOSE) {
      const { p, ctx, errors } = await page(browser, { width, close, collapsed: { channels: true, topic: true, threads: false }, path: `${PATH}?topic=${taskId}`, waitCard: false })
      await waitFor(p, topicShown)
      await p.click('[data-test=pane-collapse-threads]')
      /* the resting look, not the hover / focus one the click leaves */
      await p.mouse.move(width / 2, 300)
      await p.evaluate(() => document.activeElement && document.activeElement.blur())
      const three = await waitFor(p, (x) => Object.keys(x.strips).length === 3)
      ok(`S ${width} ${close} all three panes are strips`, Object.keys(three.strips).length === 3, three.strips)
      for (const dir of ['ltr', 'rtl']) {
        await p.evaluate((d) => { document.documentElement.dir = d }, dir)
        for (const theme of THEMES) {
          await p.evaluate((t) => { document.documentElement.setAttribute('data-theme', t) }, theme)
          await sleep(200) /* the 0.12 s colour / opacity transition */
          const s = await p.evaluate(probe)
          const tag = `S ${width} ${close} ${dir} ${theme}`
          ok(`${tag}: each control in its strip, in view, on top`, Object.keys(s.strips).length === 3 && stripsReachable(s), s.strips)
          ok(`${tag}: each control at opacity 1, glyph contrast >= 3:1`, Object.keys(s.strips).length === 3 && stripsVisible(s), s.strips)
        }
      }
      ok(`S ${width} ${close} no page error`, errors.length === 0, errors)
      await ctx.close()
    }
  }
} catch (e) {
  ok('the suite ran to its end', false, String(e).slice(0, 300))
} finally {
  await browser.close()
  await srv.stop?.()
}

const failed = results.filter((r) => !r.ok)
console.log(`collapsed-strip-visible: ${results.length - failed.length}/${results.length} passed`)
process.exit(failed.length ? 1 : 0)
