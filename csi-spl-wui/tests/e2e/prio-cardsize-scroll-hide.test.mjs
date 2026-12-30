// SPL-5380 (owner HUM-10, t1 56f50ebb msgs 859f9742, 6b4f264b: "The preo and
// card sizing control should also be hidden while scrolling." - "Exactly
// during the time when all the other controls are hiding"): the header's
// second row (SPL-5349: the topic's 1..5 priority bar, the topic list's
// filter and sort, the card-size control) goes and comes with the section
// strip and the logo bar, on their one state (layouts/default stripAway,
// data-mobile-strip-hidden), never a scroll listener of its own.
//
// Phone, 390 px: on the channel page (feed header row 2) and on an open topic
// (topic head row 2) a wheel down hides the strip AND the row (not painted);
// a wheel up paints both again, the row at the same y. SPL-9713 (owner, t1
// 96cccb6b msgs f7fde9cb, abcb5e00): Back is in the open topic's title bar
// and stays; the row goes as a whole. A row with keyboard
// focus inside stays painted while the strip is away. Desktop, 1280 px:
// nothing hides on a scroll there, so the row stays painted too.
// Issues page (SPL-7111), phone: an open issue's card-size control beside
// its Discussion | History tabs goes and comes with the strip; the tabs stay;
// a focused control stays.
// Red control: without the main.css rule the row (and the Issues page's
// control) stays painted while the strip is away.
//
//   BASE_URL=<generated mock bundle> node tests/e2e/prio-cardsize-scroll-hide.test.mjs
import { createRequire } from 'node:module'
import { pathToFileURL } from 'node:url'
import { startServer } from './lib/server.mjs'
import { CHROME_LAUNCH_ARGS } from './lib/viewport.mjs'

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

const TOPIC = 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa'
/* the header row 2 of each pane: feed header (channel page), topic head (an open topic) */
const ROUTES = [['/channel/lobby', 'feed-header-row2'], [`/channel/lobby?topic=${TOPIC}`, 'topic-head-row2']]

/* the shell's flag, the row (painted, its y, focus inside) and the pane's message list */
const read = (p, row) => p.evaluate((row) => {
  const paints = (el) => {
    if (!el) return false
    const r = el.getBoundingClientRect()
    const cs = getComputedStyle(el)
    if (cs.display === 'none' || cs.visibility === 'hidden' || !(r.width > 0 && r.height > 0) || r.bottom <= 0) return false
    const hit = document.elementFromPoint(Math.min(r.left + r.width / 2, innerWidth - 1), r.top + r.height / 2)
    return Boolean(hit) && (el.contains(hit) || hit.contains(el))
  }
  const shell = document.querySelector('.spool-shell')
  const el = [...document.querySelectorAll(`[data-test=${row}]`)].find((e) => e.getClientRects().length) ?? document.querySelector(`[data-test=${row}]`)
  /* the pane's message list: the one .feed-body on screen (channel feed or topic) */
  const pane = [...document.querySelectorAll('.spool-shell .feed-body')].find((e) => e.getClientRects().length && e.clientHeight >= 150)
  pane?.setAttribute('data-e2e-scroller', '1')
  const pr = pane?.getBoundingClientRect()
  return {
    hidden: shell?.getAttribute('data-mobile-strip-hidden') ?? null,
    row: Boolean(el) && [...el.querySelectorAll('button, select, .card-clip-ctl__opt')].some(paints),
    /* SPL-9713: Back is in the title's bar, never on this row */
    back: paints(document.querySelector('[data-test=topic-section] .topic-head__bar > .mobile-back')),
    rowTop: el && el.getClientRects().length ? Math.round(el.getBoundingClientRect().top) : null,
    focusIn: Boolean(el?.contains(document.activeElement)),
    controls: el ? el.querySelectorAll('button, input').length : 0,
    pane: pane ? { x: Math.round(pr.left + pr.width / 2), y: Math.round(pr.top + pr.height / 2) } : null,
  }
}, row)

async function settle(p, row, max = 8000) {
  const end = Date.now() + max
  let prev = ''
  while (Date.now() < end) {
    const s = await read(p, row)
    const key = JSON.stringify(s)
    if (s.row && s.controls > 0 && s.pane && key === prev) return s
    prev = key
    await sleep(200)
  }
  return read(p, row)
}

/* the mock tenant's lists hardly scroll (49 px, 0): pad the list under its
   rows so a real wheel has room to scroll it down */
const pad = (p) => p.evaluate(() => {
  const list = document.querySelector('[data-e2e-scroller]')
  if (list && !list.querySelector('[data-e2e-pad]')) list.insertAdjacentHTML('beforeend', '<div data-e2e-pad style="height:2000px"></div>')
})

const wheel = async (p, at, dy) => {
  await p.mouse.move(at.x, at.y)
  for (let i = 0; i < 3; i++) { await p.mouse.wheel({ deltaY: dy / 3 }); await sleep(60) }
  await sleep(500)
}

async function page(browser, width, height, mobile) {
  const p = await browser.newPage()
  p.setDefaultNavigationTimeout(NAV_TIMEOUT)
  await p.evaluateOnNewDocument(() => localStorage.setItem('spool.mock.session', JSON.stringify({ hum: 'HUM-1', email: 'member@example.com', name: 'FirstName LastName', t: 't1' })))
  await p.setViewport({ width, height, isMobile: mobile, hasTouch: mobile })
  return p
}

/* phone: the row goes and comes with the strip; a focused row stays */
async function phone(browser) {
  const p = await page(browser, 390, 844, true)
  for (const [route, row] of ROUTES) {
    await p.goto(`${srv.base}${route}`, { waitUntil: 'networkidle2' }).catch(() => null)
    const s0 = await settle(p, row)
    await pad(p)
    if (s0.pane) await wheel(p, s0.pane, 600)
    const down = await read(p, row)
    if (s0.pane) await wheel(p, s0.pane, -200)
    const up = await read(p, row)
    ok(`390px ${route}: before the scroll the row (${row}, ${s0.controls} controls) is painted`, s0.row && s0.controls > 0 && Boolean(s0.pane), s0)
    ok(`390px ${route}: wheel down: the strip is away and the row's controls with it (not painted), Back stays`, down.hidden === '1' && !down.row && (row !== 'topic-head-row2' || down.back), down)
    ok(`390px ${route}: wheel up: the strip is back and the row painted again at the same y`, up.hidden === null && up.row && up.rowTop === s0.rowTop, { before: s0.rowTop, ...up })
  }
  /* a control with the keyboard focus never vanishes under the reader */
  const [route, row] = ROUTES[1]
  await p.goto(`${srv.base}${route}`, { waitUntil: 'networkidle2' }).catch(() => null)
  const f0 = await settle(p, row)
  await pad(p)
  await p.evaluate((row) => document.querySelector(`[data-test=${row}] input, [data-test=${row}] button`)?.focus(), row)
  if (f0.pane) await wheel(p, f0.pane, 600)
  const f1 = await read(p, row)
  ok(`390px ${route}: a row with the keyboard focus inside stays painted while the strip is away`, f1.hidden === '1' && f1.focusIn && f1.row, f1)
  await p.close()
}

/* SPL-7111 (reviewer note N2 on SPL-5380, owner HUM-10 t1 acea0676 msg
   4449fc9b): the Issues page's card-size control, beside an open issue's
   Discussion | History tabs, goes and comes with the strip on the same state;
   the tabs stay. The issue scrolls in its own frame (.issues-detail), so the
   control may leave the screen by the scroll alone: "shown" reads the CSS
   (not display:none, not visibility:hidden, a box), not the viewport. */
const ISSUE = '/issues (an open issue)'
/* the mock tenant starts with no issue: the phone way in makes one (the
   + button, a title, Create), Back to the list, then a tap on its card opens
   it full screen (level 3) with its discussion */
async function createIssue(p) {
  await p.goto(`${srv.base}/issues`, { waitUntil: 'networkidle2' }).catch(() => null)
  await p.waitForSelector('[data-test=issues-new]', { visible: true, timeout: NAV_TIMEOUT })
  await p.click('[data-test=issues-new]')
  await p.waitForSelector('[data-test=issues-detail-title]', { visible: true, timeout: 5000 })
  await p.type('[data-test=issues-new-attr_context]', 'why')
  await p.type('[data-test=issues-detail-title]', 'Card size on a phone')
  await p.click('[data-test=issues-create]')
  await p.waitForFunction(() => /^SPL-\d+$/.test(document.querySelector('[data-test=issues-detail-key]')?.textContent.trim() || ''), { timeout: 5000 })
  const key = await p.$eval('[data-test=issues-detail-key]', (e) => e.textContent.trim())
  await backToList(p)
  return key
}
async function backToList(p) {
  await p.click('[data-test=issues-detail-back]')
  await p.waitForFunction(() => !document.querySelector('[data-test=issues-detail]'), { timeout: 5000 })
}
async function openIssue(p, key) {
  const card = `[data-test=issues-card][data-key="${key}"]`
  await p.waitForSelector(card, { visible: true, timeout: 5000 })
  await p.click(card)
  await p.waitForSelector('[data-test=issues-talk-actions]', { visible: true, timeout: 5000 })
}
const readIssue = (p) => p.evaluate(() => {
  const shown = (el) => {
    if (!el || !el.getClientRects().length) return false
    const cs = getComputedStyle(el)
    const r = el.getBoundingClientRect()
    return cs.display !== 'none' && cs.visibility !== 'hidden' && r.width > 0 && r.height > 0
  }
  const shell = document.querySelector('.spool-shell')
  const ctl = document.querySelector('[data-test=issues-talk-actions] [data-testid=card-clip-control]')
  const tabs = document.querySelector('[data-test=issues-talk-tablist]')
  const frame = document.querySelector('.issues-detail')
  frame?.setAttribute('data-e2e-scroller', '1')
  const fr = frame?.getBoundingClientRect()
  return {
    hidden: shell?.getAttribute('data-mobile-strip-hidden') ?? null,
    ctl: shown(ctl),
    tabs: shown(tabs),
    /* the tab bar's height: the control going must not move the tabs */
    bar: Math.round(document.querySelector('.issues-talk__bar')?.getBoundingClientRect().height ?? 0),
    focusIn: Boolean(ctl?.contains(document.activeElement)),
    pane: frame && fr.height >= 150 ? { x: Math.round(fr.left + fr.width / 2), y: Math.round(fr.top + fr.height / 2) } : null,
  }
})

async function settleIssue(p, max = 10000) {
  const end = Date.now() + max
  let prev = ''
  while (Date.now() < end) {
    const s = await readIssue(p)
    const key = JSON.stringify(s)
    if (s.ctl && s.tabs && s.pane && key === prev) return s
    prev = key
    await sleep(200)
  }
  return readIssue(p)
}

async function phoneIssue(browser) {
  const p = await page(browser, 390, 844, true)
  const key = await createIssue(p)
  await openIssue(p, key)
  const s0 = await settleIssue(p)
  await pad(p)
  if (s0.pane) await wheel(p, s0.pane, 600)
  const down = await readIssue(p)
  if (s0.pane) await wheel(p, s0.pane, -200)
  const up = await readIssue(p)
  ok(`390px ${ISSUE}: before the scroll the card-size control and the tabs are shown`, s0.ctl && s0.tabs && Boolean(s0.pane), s0)
  ok(`390px ${ISSUE}: wheel down: the strip is away and the card-size control with it; the tabs stay, the bar the same height`, down.hidden === '1' && !down.ctl && down.tabs && down.bar === s0.bar, { before: s0.bar, ...down })
  ok(`390px ${ISSUE}: wheel up: the strip is back and the card-size control with it`, up.hidden === null && up.ctl && up.tabs, up)
  /* a control with the keyboard focus never vanishes under the reader;
     Back and the card again: a route change brings the strip back */
  await backToList(p)
  await openIssue(p, key)
  const f0 = await settleIssue(p)
  await pad(p)
  await p.evaluate(() => document.querySelector('[data-test=issues-talk-actions] [data-testid=card-clip-control] input, [data-test=issues-talk-actions] [data-testid=card-clip-control] button')?.focus({ preventScroll: true }))
  if (f0.pane) await wheel(p, f0.pane, 600)
  const f1 = await readIssue(p)
  ok(`390px ${ISSUE}: a focused card-size control stays shown while the strip is away`, f1.hidden === '1' && f1.focusIn && f1.ctl, f1)
  await p.close()
}

/* desktop: nothing hides on a scroll, the row neither */
async function desktop(browser) {
  const p = await page(browser, 1280, 900, false)
  for (const [route, row] of ROUTES) {
    await p.goto(`${srv.base}${route}`, { waitUntil: 'networkidle2' }).catch(() => null)
    const s0 = await settle(p, row)
    await pad(p)
    if (s0.pane) await wheel(p, s0.pane, 600)
    const down = await read(p, row)
    ok(`1280px ${route}: a wheel down hides nothing on a desktop, the row (${row}) stays painted`, s0.row && Boolean(s0.pane) && down.hidden === null && down.row, { before: s0, ...down })
  }
  await p.close()
}

const srv = await startServer()
const browsers = []
try {
  /* one browser per viewport: the wheel is real input, a background tab never gets it */
  await Promise.all([phone, phoneIssue, desktop].map(async (run) => {
    const browser = await launch()
    browsers.push(browser)
    await run(browser)
  }))
} finally {
  await Promise.all(browsers.map((b) => b.close()))
  await srv.stop()
}

const failed = results.filter((r) => !r.ok)
console.log(`\nprio-cardsize-scroll-hide: ${results.length - failed.length}/${results.length} passed`)
process.exit(failed.length || !results.length ? 1 : 0)
