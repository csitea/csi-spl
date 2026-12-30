// SPL-3785 slice 6 (owner pick B, t1 c3e53990 poll 12414c26; the section
// strip panel file in csi-spl-doc/specs/043-spool-wui-mobile, section 5): on a
// phone the section strip slides away while the reader scrolls a pane down,
// gives its room to the pane, and comes back on a scroll up; it comes back on
// Back too, and a pane that scrolls by itself (a feed jumping to its newest
// row) never hides it.
//
// The routes are read off src/pages/** (tests/e2e/lib/page-routes.mjs) plus
// the drill-downs, as section-strip-every-level does; every one whose pane
// scrolls is checked: a scroll by script leaves the strip painted; a wheel
// down hides it (data-mobile-strip-hidden=1, not painted, inert) and the pane
// grows up into its room; a wheel up paints it again at the same y. A route
// with nothing to scroll in the mock tenant is listed, not counted. Then a
// tapped topic scrolled down and Back: the strip is painted. 390 px dark with
// motion, 360 px light with prefers-reduced-motion (no slide: transition 0s).
//
// SPL-4264 (owner HUM-10, t1 9b62ee09 msg d9d12c8c): the logo bar (TopBar's
// header.top-bar) goes and comes with the strip, the same state: on the wheel
// down it is off screen with its logo not painted (data-mobile-bars-hidden=1
// on .app-frame), the pane takes the room of both bars and a docked composer
// stays painted; on the wheel up and on Back its logo is painted again at the
// same y. Red control: without the change the logo stays painted.
// Touch (real CDP touch): a swipe up hides both bars; a scroll by code after
// the finger is up leaves them as they are (merge-by-touch-drag and
// calendar-phone-day read a card's place, then press it); a finger held
// before it moves (a hold-drag) changes nothing.
// SPL-5407: the browser pulling a pane back to its new end (the bars' room
// given to it) late, under load, leaves both bars away.
// SPL-9840 W1: at 390 px, a level-2 list, a level-3 topic and the Qto doc
// view scrolled down in landscape (740x390), then the phone turned to
// portrait (390x844) where the pane cannot scroll: the bars are back.
//
//   BASE_URL=<generated mock bundle> node tests/e2e/section-strip-scroll-hide.test.mjs
import { createRequire } from 'node:module'
import { fileURLToPath, pathToFileURL } from 'node:url'
import { dirname, join } from 'node:path'
import { startServer } from './lib/server.mjs'
import { CHROME_LAUNCH_ARGS } from './lib/viewport.mjs'
import { pageRoutes } from './lib/page-routes.mjs'

const PAGES_DIR = join(dirname(fileURLToPath(import.meta.url)), '../../src/pages')
const NAV_TIMEOUT = Number(process.env.NAV_TIMEOUT ?? 60000)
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
      return puppeteer.launch({ executablePath: process.env.CHROME_PATH || '/usr/bin/google-chrome', headless: true, defaultViewport: null, args: CHROME_LAUNCH_ARGS })
    } catch { /* next */ }
  }
  throw new Error('puppeteer-core not resolvable: set PUPPETEER_CORE')
}

/* a sample per route param, from utils/mock-data.mjs (as section-strip-every-level) */
const TOPIC = 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa'
const MSG = '11111111-1111-4111-8111-111111111111'
const SAMPLE = { name: 'lobby', peer: 'HUM-2', task_id: TOPIC, id: '', ref: 'v1.0.0' }
const ID_BY_DIR = { agents: 'CLE-07', boxes: 'box-desk', people: 'HUM-2', m: MSG, goals: 'G-1' }
function fill(path) {
  return path.replace(/\/([^/]+)\/:(\w+)/g, (_, dir, param) => `/${dir}/${encodeURIComponent((param === 'id' ? ID_BY_DIR[dir] : SAMPLE[param]) || 'x')}`)
}
const walked = pageRoutes(PAGES_DIR).filter((r) => r.layout === 'default').map((r) => fill(r.path))
const ROUTES = [...new Set([...walked, `/channel/lobby?topic=${TOPIC}`, `/t/${TOPIC}?in=${MSG}`, '/help/getting-started'])]

/* the strip, the shell's flag, and the pane that scrolls most (marked data-e2e-scroller);
   keep = measure the pane marked before: the bars away give it their room, so
   its scroll range shrinks and a re-pick by the 200 px floor can lose it */
const read = (p, keep = false) => p.evaluate((keep) => {
  /* the element's middle is painted by it (or by what it sits in) */
  const paints = (el) => {
    if (!el) return false
    const r = el.getBoundingClientRect()
    const cs = getComputedStyle(el)
    if (cs.display === 'none' || cs.visibility === 'hidden' || !(r.width > 0 && r.height > 0) || r.bottom <= 0) return false
    const hit = document.elementFromPoint(Math.min(r.left + r.width / 2, innerWidth - 1), r.top + r.height / 2)
    return Boolean(hit) && (el.contains(hit) || hit.contains(el))
  }
  const bar = document.querySelector('.app-frame > header.top-bar')
  const logo = bar?.querySelector('[data-test=top-bar-logo]')
  const dock = document.querySelector('.top-bar .composer--dock')
  const strip = document.querySelector('[data-testid=sidebar-rail]')
  const nav = document.querySelector('.spool-shell > .sidebar')
  const shell = document.querySelector('.spool-shell')
  let painted = false
  let top = null
  if (strip) {
    const r = strip.getBoundingClientRect()
    const cs = getComputedStyle(strip)
    if (cs.display !== 'none' && cs.visibility !== 'hidden' && r.width > 0 && r.height > 0 && r.bottom > 0) {
      const hit = document.elementFromPoint(Math.min(r.left + r.width / 2, innerWidth - 1), r.top + r.height / 2)
      painted = Boolean(hit) && (strip.contains(hit) || hit.contains(strip))
      top = Math.round(r.top)
    }
  }
  const panes = [...document.querySelectorAll('.spool-shell > .spool-main *, .spool-shell > .topic *')].filter((e) => {
    if (!e.getClientRects().length || e.closest('[role=dialog], dialog')) return false
    const oy = getComputedStyle(e).overflowY
    /* SPL-9713: the bars stay over a pane that scrolls no further than the room
       they would give it, at most what stands above it (+ 16 px) */
    const room = Math.max(200, e.getBoundingClientRect().top + 16)
    return (oy === 'auto' || oy === 'scroll') && e.scrollHeight - e.clientHeight >= room && e.clientHeight >= 150
  })
  const kept = keep ? document.querySelector('[data-e2e-scroller]') : null
  document.querySelectorAll('[data-e2e-scroller]').forEach((e) => e.removeAttribute('data-e2e-scroller'))
  const pane = kept?.isConnected && kept.getClientRects().length ? kept : panes.sort((a, b) => b.clientHeight - a.clientHeight)[0]
  pane?.setAttribute('data-e2e-scroller', '1')
  const pr = pane?.getBoundingClientRect()
  return {
    shell: Boolean(shell),
    level: shell?.getAttribute('data-mobile-level'),
    hidden: shell?.getAttribute('data-mobile-strip-hidden') ?? null,
    barsHidden: document.querySelector('.app-frame')?.getAttribute('data-mobile-bars-hidden') ?? null,
    logo: paints(logo),
    logoTop: logo ? Math.round(logo.getBoundingClientRect().top) : null,
    barBottom: bar ? Math.round(bar.getBoundingClientRect().bottom) : null,
    barH: bar ? Math.round(bar.getBoundingClientRect().height) : 0,
    barSlide: bar ? getComputedStyle(bar).transitionDuration : null,
    dock: dock ? paints(dock) : null,
    inert: Boolean(nav?.inert),
    slide: nav ? getComputedStyle(nav).transitionDuration : null,
    painted,
    top,
    pane: pane ? { x: Math.round(pr.left + pr.width / 2), y: Math.round(pr.top + pr.height / 2), top: Math.round(pr.top), sy: Math.round(pane.scrollTop) } : null,
  }
}, keep)

/* SPL-5441: a page still navigating (a goto that timed out under load, a
   redirect of the app's own) destroys the context a read runs in. That is
   "not settled yet", never a crash of the whole run: read again. */
const NAVIGATING = /Execution context was destroyed|Cannot find context|detached Frame/
async function readSafe(p, keep = false) {
  try { return await read(p, keep) } catch (e) {
    if (!NAVIGATING.test(String(e?.message))) throw e
    return { shell: false, navigating: true, pane: null }
  }
}

async function settle(p, max = 8000) {
  const end = Date.now() + max
  let prev = ''
  while (Date.now() < end) {
    const s = await readSafe(p)
    const key = JSON.stringify(s)
    if (s.shell && key === prev) return s
    prev = key
    await sleep(200)
  }
  /* SPL-5441 (W2): no app shell after `max` ms is a page that never
     settled; the caller fails it, never counts it as "nothing to scroll" */
  const s = await readSafe(p)
  return s.shell ? s : { ...s, unsettled: true }
}

/* SPL-5441: a goto that fails or times out is tried once more; a second
   failure is returned, so its step fails with that message, and nothing
   reads a page that is still navigating (1 of 4 runs died that way, load
   150..214). */
async function nav(p, url) {
  let err = ''
  for (let i = 0; i < 2; i++) {
    try { await p.goto(url, { waitUntil: 'networkidle2' }); return '' } catch (e) { err = String(e?.message ?? e).split('\n')[0] }
  }
  return err
}
/* SPL-5441: a step that cannot run (a goto that failed twice, a page that
   never settled) is that step's FAIL line, and the block after it is not
   run on a page that is not the one it checks. True when the step is good. */
const step = (name, navErr, s) => {
  if (navErr) { ok(`${name}: the page loads (2 tries)`, false, { error: navErr }); return false }
  if (s?.unsettled) { ok(`${name}: the page settles (the app shell is there)`, false, s); return false }
  return true
}
/* the marked pane, scrolled by code; false when the page lost it */
const scrollBy = (p, dy, to) => p.evaluate((dy, to) => {
  const sc = document.querySelector('[data-e2e-scroller]')
  if (!sc) return false
  sc.scrollTop = to ?? sc.scrollTop + dy
  return true
}, dy, to ?? null).catch(() => false)

const wheel = async (p, at, dy) => {
  await p.mouse.move(at.x, at.y)
  for (let i = 0; i < 3; i++) { await p.mouse.wheel({ deltaY: dy / 3 }); await sleep(60) }
  await sleep(500)
}

/* SPL-5407: under load the 0.2 s slide can still be painting 500 ms after
   the wheel (load 150: hidden=1, logo still at its place). Wait for it,
   bounded, and only while the strip stays away: a strip that comes back
   is read at once, and a logo that never leaves still fails after 3 s. */
async function readAway(p, max = 3000) {
  const end = Date.now() + max
  let s = await readSafe(p, true)
  while (s.hidden === '1' && (s.painted || s.logo) && Date.now() < end) { await sleep(100); s = await readSafe(p, true) }
  return s
}

/* SPL-5407: under load settle() can return on a page whose content is not
   in yet (4x CPU: 2 of 8 had no pane, so the wheel was skipped). Wait,
   bounded, for the page at `path` and a pane of its own. */
async function settlePane(p, path, max = 8000) {
  const end = Date.now() + max
  await p.waitForFunction((h) => location.pathname === h, { timeout: max }, path).catch(() => null)
  let s = await settle(p)
  while (!s.pane && Date.now() < end) { await sleep(200); s = await settle(p, 2000) }
  return s
}

/* a real CDP touch: down at `at`, after `hold` ms moved by dy in 6 steps, up */
async function swipe(p, at, dy, hold = 0) {
  const cdp = await p.createCDPSession()
  const pt = (y) => [{ x: at.x, y: Math.round(y), id: 1 }]
  await cdp.send('Input.dispatchTouchEvent', { type: 'touchStart', touchPoints: pt(at.y) })
  if (hold) await sleep(hold)
  for (let i = 1; i <= 6; i++) { await cdp.send('Input.dispatchTouchEvent', { type: 'touchMove', touchPoints: pt(at.y + (dy * i) / 6) }); await sleep(16) }
  await cdp.send('Input.dispatchTouchEvent', { type: 'touchEnd', touchPoints: [] })
  await cdp.detach().catch(() => {})
}

const flat = []
const srv = await startServer()
const browsers = []
try {
  /* one browser per width: the wheel is real input, and a background tab of
     a shared browser never gets it (Input.dispatchMouseEvent times out) */
  /* SPL-5441: a throw in one width is that width's FAIL line, never a run
     that dies with no summary while the other width is still checking */
  await Promise.all([[390, 'dark', 'no-preference'], [360, 'light', 'reduce']].map(([width, scheme, motion]) => (async () => {
    const tag = `${width}px ${scheme} motion=${motion}`
    const browser = await launch()
    browsers.push(browser)
    const p = await browser.newPage()
    p.setDefaultNavigationTimeout(NAV_TIMEOUT)
    await p.emulateMediaFeatures([{ name: 'prefers-color-scheme', value: scheme }, { name: 'prefers-reduced-motion', value: motion }])
    await p.evaluateOnNewDocument(() => localStorage.setItem('spool.mock.session', JSON.stringify({ hum: 'HUM-1', email: 'member@example.com', name: 'FirstName LastName', t: 't1' })))
    await p.setViewport({ width, height: 844, isMobile: true, hasTouch: true })
    /* reduced motion: no slide (the app's reduce rule leaves 1e-05s) */
    const slideOk = (s) => motion === 'reduce' ? parseFloat(s.slide) < 0.01 : parseFloat(s.slide) >= 0.1
    let touchRoute = ''
    for (const route of ROUTES) {
      const navErr = await nav(p, `${srv.base}${route}`)
      if (!step(`${tag} ${route}`, navErr)) continue
      const s0 = await settle(p)
      if (!step(`${tag} ${route}`, '', s0)) continue
      if (!s0.pane || !s0.painted) { flat.push(`${tag} ${route}`); continue }
      touchRoute ||= route
      const scrolled = await scrollBy(p, 150)
      await sleep(500)
      const byScript = await readSafe(p)
      if (!scrolled || !(await scrollBy(p, 0, 0))) { ok(`${tag} ${route}: its pane is still there to scroll`, false, { scrolled, ...byScript }); continue }
      await sleep(500)
      await wheel(p, s0.pane, 600)
      const down = await readAway(p)
      await wheel(p, s0.pane, -200)
      const up = await readSafe(p, true)
      ok(`${tag} ${route}: a scroll by script leaves the strip painted`, byScript.painted && byScript.hidden === null, byScript)
      ok(`${tag} ${route}: wheel down: strip away (hidden=1, not painted, inert), the pane takes its room${motion === 'reduce' ? ', no slide' : ''}`,
        down.hidden === '1' && !down.painted && down.inert && down.pane && down.pane.top < s0.pane.top - 30 && slideOk(down), { before: s0.pane.top, ...down })
      ok(`${tag} ${route}: wheel up: the strip is painted again at the same y`, up.painted && up.hidden === null && !up.inert && up.top === s0.top, { before: s0.top, ...up })
      const barSlideOk = motion === 'reduce' ? parseFloat(down.barSlide) < 0.01 : parseFloat(down.barSlide) >= 0.1
      ok(`${tag} ${route}: wheel down: the logo bar is away too (bars-hidden=1, off screen, logo not painted), the pane takes both rooms, a docked composer stays${motion === 'reduce' ? ', no slide' : ''}`,
        s0.logo && down.barsHidden === '1' && !down.logo && down.barBottom <= 0 && Boolean(down.pane) && down.pane.top <= s0.pane.top - s0.barH - 30 && barSlideOk && (s0.dock !== true || down.dock === true),
        { before: { logo: s0.logo, pane: s0.pane?.top, barH: s0.barH, dock: s0.dock }, barsHidden: down.barsHidden, logo: down.logo, barBottom: down.barBottom, pane: down.pane?.top, barSlide: down.barSlide, dock: down.dock })
      ok(`${tag} ${route}: wheel up: the logo bar is painted again at the same y`, up.logo && up.barsHidden === null && up.logoTop === s0.logoTop, { before: s0.logoTop, logo: up.logo, logoTop: up.logoTop, barsHidden: up.barsHidden })
    }
    /* touch: a swipe hides both bars, a scroll by code after it moves nothing, nor does a hold-drag */
    await (async () => {
      const tNav = await nav(p, `${srv.base}${touchRoute}`)
      if (!step(`${tag} touch ${touchRoute}`, tNav)) return
      const t0 = await settle(p)
      if (!step(`${tag} touch ${touchRoute}`, '', t0)) return
      if (!t0.pane) { ok(`${tag} touch ${touchRoute}: a pane to swipe`, false, t0); return }
      await swipe(p, t0.pane, -300)
      await sleep(500)
      const tAway = await readSafe(p)
      ok(`${tag} touch ${touchRoute}: a swipe up hides both bars`, tAway.hidden === '1' && tAway.barsHidden === '1' && !tAway.logo, { hidden: tAway.hidden, bars: tAway.barsHidden, logo: tAway.logo })
      await swipe(p, t0.pane, -60)
      /* SPL-5441 (W3): a scroll by code that found no pane checked nothing */
      const tScrolled = await scrollBy(p, -120)
      await sleep(500)
      const tCode = await readSafe(p)
      ok(`${tag} touch: a scroll by code right after the finger is up leaves both bars away`, tScrolled && tCode.hidden === '1' && tCode.barsHidden === '1', { scrolled: tScrolled, hidden: tCode.hidden, bars: tCode.barsHidden })
      await swipe(p, t0.pane, 200, 400)
      await sleep(500)
      const tHold = await readSafe(p)
      ok(`${tag} touch: a finger held 400 ms, then moved down, changes neither bar`, tHold.hidden === '1' && tHold.barsHidden === '1', { hidden: tHold.hidden, bars: tHold.barsHidden })
    })()
    /* SPL-5407: a late pull-back. A pane at its end grows when the bars go and
       the browser pulls scrollTop back to the new end; on a slow phone that
       lands after the quiet window, a wheel still fresh. Planted: a 3000 px
       spacer, a wheel 300 px past the pane's own range, so it stops within the
       spacer (no pull-back of its own), then, past
       STRIP_QUIET_MS and a new wheel event, the spacer shrinks so the pane's
       end is 100 px above the reader. Red control: without the guard the
       strip comes back. */
    await (async () => {
      const eNav = await nav(p, `${srv.base}${touchRoute}`)
      if (!step(`${tag} late pull-back ${touchRoute}`, eNav)) return
      const e0 = await settle(p)
      if (!step(`${tag} late pull-back ${touchRoute}`, '', e0)) return
      /* SPL-5441 (W3): no pane, or a pane lost before the spacer, is a FAIL */
      const range = !e0.pane ? null : await p.evaluate(() => {
        const sc = document.querySelector('[data-e2e-scroller]')
        if (!sc) return null
        const d = document.createElement('div')
        d.setAttribute('data-e2e-spacer', '')
        d.style.height = '3000px'
        const r = sc.scrollHeight - sc.clientHeight
        sc.append(d)
        return r
      }).catch(() => null)
      if (range === null) { ok(`${tag} late pull-back ${touchRoute}: its pane is there to plant the spacer in`, false, { pane: e0.pane }); return }
      await wheel(p, e0.pane, range + 300)
      await sleep(700)
      const eAway = await readSafe(p, true)
      const cut = await p.evaluate(() => {
        const sc = document.querySelector('[data-e2e-scroller]')
        const d = document.querySelector('[data-e2e-spacer]')
        if (!sc || !d) return false
        const cut = sc.scrollHeight - sc.clientHeight - (sc.scrollTop - 100)
        document.dispatchEvent(new WheelEvent('wheel', { deltaY: 1 }))
        d.style.height = `${Math.max(0, 3000 - cut)}px`
        return true
      }).catch(() => false)
      await sleep(700)
      const eBack = await readSafe(p, true)
      ok(`${tag} ${touchRoute}: the browser pulling a pane back to its new end, late, leaves both bars away`,
        cut && Boolean(eAway.pane) && eAway.hidden === '1' && eAway.barsHidden === '1' && Boolean(eBack.pane) && eBack.pane.sy < eAway.pane.sy - 50 && eBack.hidden === '1' && eBack.barsHidden === '1',
        { cut, away: eAway.hidden, sy: eAway.pane?.sy, after: eBack.hidden, bars: eBack.barsHidden, syAfter: eBack.pane?.sy })
    })()
    /* Back brings it back: Help, a tapped help page scrolled down, then Back */
    await (async () => {
      const hNav = await nav(p, `${srv.base}/help`)
      if (!step(`${tag} /help`, hNav)) return
      if (!step(`${tag} /help`, '', await settle(p))) return
      const href = await p.evaluate(() => { const a = document.querySelector('.spool-main a[href*="/help/"]'); a?.click(); return a?.getAttribute('href') ?? null })
      const h2 = href ? await settlePane(p, href) : await settle(p)
      if (h2.pane) await wheel(p, h2.pane, 600)
      const away = await readAway(p)
      await p.goBack().catch(() => null)
      const back = await settle(p)
      ok(`${tag} a tapped help page (${href}) scrolled down: away; then Back: the strip is painted`, Boolean(h2.pane) && away.hidden === '1' && back.painted && back.hidden === null, { away: away.hidden, ...back })
      ok(`${tag} a tapped help page scrolled down: the logo bar away; then Back: the logo is painted`, away.barsHidden === '1' && !away.logo && back.logo && back.barsHidden === null, { away: away.barsHidden, awayLogo: away.logo, back: back.barsHidden, backLogo: back.logo })
    })()
    /* SPL-9840 W1: a level-2 list, a level-3 topic and the Qto doc view, each
       scrolled down in landscape (740x390), its pane planted 450 px longer than
       its box; turned to portrait (390x844) that pane cannot scroll, so no
       scroll could bring the bars back: the turn does */
    if (width === 390) {
      for (const route of ['/channel/lobby', `/channel/lobby?topic=${TOPIC}`, '/workspace/docs']) {
        await p.setViewport({ width: 740, height: 390, isMobile: true, hasTouch: true })
        const rNav = await nav(p, `${srv.base}${route}`)
        if (!step(`${tag} turn ${route}`, rNav)) continue
        if (!step(`${tag} turn ${route}`, '', await settle(p))) continue
        const at = await p.evaluate(() => {
          const panes = [...document.querySelectorAll('.spool-shell > .spool-main *, .spool-shell > .topic *')].filter((e) => {
            const oy = getComputedStyle(e).overflowY
            return e.getClientRects().length && !e.closest('[role=dialog], dialog') && (oy === 'auto' || oy === 'scroll') && e.clientHeight >= 60
          })
          const sc = panes.sort((a, b) => b.clientHeight - a.clientHeight)[0]
          if (!sc) return null
          document.querySelectorAll('[data-e2e-scroller]').forEach((e) => e.removeAttribute('data-e2e-scroller'))
          sc.setAttribute('data-e2e-scroller', '1')
          for (const c of sc.children) c.style.setProperty('display', 'none', 'important')
          const d = document.createElement('div')
          d.style.height = `${sc.clientHeight + 450}px`
          sc.append(d)
          /* the pane's own padding counts too: the range is 450 px, no more */
          d.style.height = `${sc.clientHeight + 450 - (sc.scrollHeight - sc.clientHeight - 450)}px`
          sc.scrollTop = 0
          /* landscape is short: the docked composer covers the pane's middle, so
             the wheel goes to the first point of the pane it paints itself */
          const r = sc.getBoundingClientRect()
          const x = Math.round(r.left + r.width / 2)
          for (let y = Math.round(r.top) + 10; y < r.bottom; y += 10) if (sc.contains(document.elementFromPoint(x, y))) return { x, y }
          return null
        }).catch(() => null)
        if (!at) { ok(`${tag} turn ${route}: a pane to plant`, false); continue }
        await sleep(700)
        await wheel(p, at, 300)
        const tAway = await readAway(p)
        /* a person turns the phone well after the last wheel: past STRIP_INPUT_MS */
        await sleep(1000)
        await p.setViewport({ width: 390, height: 844, isMobile: true, hasTouch: true })
        let tBack = await readSafe(p, true)
        for (let i = 0; i < 20 && !(tBack.painted && tBack.logo); i++) { await sleep(200); tBack = await readSafe(p, true) }
        const range = await p.evaluate(() => { const sc = document.querySelector('[data-e2e-scroller]'); return sc ? sc.scrollHeight - sc.clientHeight : null }).catch(() => null)
        ok(`${tag} turn ${route}: the bars away in landscape, turned to portrait where its pane cannot scroll: the bars are back`,
          tAway.hidden === '1' && tAway.barsHidden === '1' && range !== null && range <= 1 && tBack.painted && tBack.logo && tBack.hidden === null && tBack.barsHidden === null,
          { level: tAway.level, away: tAway.hidden, bars: tAway.barsHidden, range, back: { painted: tBack.painted, logo: tBack.logo, hidden: tBack.hidden, bars: tBack.barsHidden, level: tBack.level } })
      }
    }
    await p.close()
  })().catch((e) => ok(`${width}px ${scheme} motion=${motion}: the run completes`, false, { error: String(e?.message ?? e).split('\n')[0] }))))
} finally {
  await Promise.all(browsers.map((b) => b.close()))
  await srv.stop()
}

for (const f of flat) console.log(`  FLAT ${f}: nothing scrolls in the mock tenant, not counted`)
const failed = results.filter((r) => !r.ok)
console.log(`\nsection-strip-scroll-hide: ${results.length - failed.length}/${results.length} passed (${ROUTES.length} routes x 2; ${flat.length} with nothing to scroll)`)
process.exit(failed.length || !results.length ? 1 : 0)
