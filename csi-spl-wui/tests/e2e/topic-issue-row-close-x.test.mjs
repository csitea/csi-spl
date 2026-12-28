// SPL-9147 (owner HUM-10, t1 2bee88ce msgs 607c60bd, 22210afa; t1 0d1b3830
// msg 67a3f197): "the x button for closing the topic's msg card pane should be
// on the upper row of the open / close issues ... but the open close issues
// should start 1,5 x the size of this control to the right on the same line
// with it". SPL-9804 (t1 88cf7e74 msg f3bd3264) moved the X into the title's
// bar; with newest last, where that bar is at the pane's bottom, it still
// stands on the issues row, and the rule above holds there.
//
// In a real browser on the mock tenant (topic bbbbbbbb-..., which SPL-1 links):
//   1 (1440, newest last, mac) the X and the toggle share one row: their
//     vertical centres differ by <= 2 px, and the X lies inside the issues row
//   2 (same) the gap from the X's right edge to the toggle's left edge is
//     1.5 x the X's width (+/- 2 px), the X left of the toggle
//   3 (both orders, mac) the X is the top element at its centre, and a click
//     closes the pane
//   4 (1440, newest first, both sides) the X is under the issues row and the
//     toggle starts at the row's own padding (<= 16 px in)
//   5 (390) no X (Back instead, SPL-989), the toggle on screen, no
//     horizontal scroll: neither the page nor the pane scrolls sideways (the
//     pane is overflow-x: clip, so its scrollWidth alone is no scroll)
//   6 no page error
//   7 (1440, both orders, mac; SPL-9364) from the first painted title until
//     the late row is in, the title keeps one left edge and one width, and a
//     topic with no linked issue has its title at that same left edge
// CONTROL: on origin/master before SPL-9804 the X of newest first is on the
// issues row and the toggle 80 px in, so 4 fails for mac.
//
//   node tests/e2e/topic-issue-row-close-x.test.mjs
//   BASE_URL=<generated bundle> node tests/e2e/topic-issue-row-close-x.test.mjs
import { createRequire } from 'node:module'
import { pathToFileURL } from 'node:url'
import { startServer } from './lib/server.mjs'
import { CHROME_LAUNCH_ARGS, applyViewport, setPageViewport } from './lib/viewport.mjs'

const NAV_TIMEOUT = Number(process.env.NAV_TIMEOUT ?? 60000)
const TASK = 'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb'
const DESKTOP = { width: 1440, height: 900 }
const PHONE = { width: 390, height: 844 }
const TASK_NO_ISSUE = 'abababab-abab-4bab-8bab-abababababab'
const X = '[data-test=topic-pane-close]'
const ROW = '[data-test=topic-issue-chips]'
const FOLD = '[data-test=topic-issue-chips-toggle]'

const results = []
const ok = (name, pass, ev) => {
  results.push({ name, ok: Boolean(pass) })
  console.log(`  ${pass ? 'OK  ' : 'FAIL'} ${name}${ev === undefined ? '' : ' ' + JSON.stringify(ev)}`)
}

async function launch() {
  const require = createRequire(import.meta.url)
  for (const spec of [process.env.PUPPETEER_CORE, 'puppeteer-core'].filter(Boolean)) {
    try {
      const href = spec.startsWith('/') ? pathToFileURL(spec).href : pathToFileURL(require.resolve(spec)).href
      const mod = await import(href)
      const puppeteer = mod.default ?? mod
      return puppeteer.launch({
        executablePath: process.env.CHROME_PATH || '/usr/bin/google-chrome',
        headless: true, defaultViewport: null, args: CHROME_LAUNCH_ARGS,
      })
    } catch { /* try the next spec */ }
  }
  throw new Error('puppeteer-core not resolvable: set PUPPETEER_CORE')
}

const openInPane = (p, task) => p.evaluate((id) => document.querySelector('#__nuxt').__vue_app__.config.globalProperties.$pinia._s.get('topic').openTopic(id), task)

/** A page signed in to the mock with this order and close side, the topic open and its issues row drawn. */
async function openTopic(browser, server, vp, order, closeButtons) {
  const p = await browser.newPage()
  const errors = []
  p.on('pageerror', (e) => errors.push(String(e && e.message).slice(0, 200)))
  await p.evaluateOnNewDocument((order, closeButtons) => {
    try {
      localStorage.setItem('spool.mock.session', JSON.stringify({
        hum: 'HUM-1', email: 'member@example.com', name: 'FirstName LastName', t: 't1',
        message_order: order, close_buttons: closeButtons,
      }))
    } catch { /* opaque origin on the very first document */ }
  }, order, closeButtons)
  await setPageViewport(p, vp)
  await p.goto(server.base + '/channel/lobby', { waitUntil: 'networkidle2', timeout: NAV_TIMEOUT })
  await applyViewport(p, vp)
  await p.waitForFunction(() => Boolean(document.querySelector('#__nuxt')?.__vue_app__?.config?.globalProperties?.$pinia?._s.get('topic')), { timeout: NAV_TIMEOUT })
  await p.evaluate(() => {
    window.__titleFrames = []
    const tick = () => {
      const pane = document.querySelector('[data-test=topic-section]')
      const t = pane?.querySelector('[data-test=topic-heading]')
      if (t && t.textContent.trim()) {
        const r = t.getBoundingClientRect()
        const f = `${pane.querySelector('[data-test=topic-issue-chips]') ? 'row' : 'none'} ${Math.round(r.left - pane.getBoundingClientRect().left)},${Math.round(r.width)}`
        if (window.__titleFrames.at(-1) !== f) window.__titleFrames.push(f)
      }
      requestAnimationFrame(tick)
    }
    requestAnimationFrame(tick)
  })
  await openInPane(p, TASK)
  await p.waitForSelector(`[data-test=topic-section] ${FOLD}`, { visible: true, timeout: 15000 })
  await p.waitForFunction((order) => document.querySelector('[data-test=topic-section]')?.getAttribute('data-order') === order, { timeout: 15000 }, order).catch(() => {})
  return { p, errors }
}

/** The drawn X, the toggle and the issues row, as boxes; whether the X is the top element at its centre. */
const geometry = (p) => p.evaluate((x, row, fold) => {
  const pane = document.querySelector('[data-test=topic-section]')
  const vis = (e) => { const r = e.getBoundingClientRect(); return getComputedStyle(e).display !== 'none' && r.width > 0 && r.height > 0 }
  const box = (e) => { if (!e) return null; const r = e.getBoundingClientRect(); return { l: Math.round(r.left), r: Math.round(r.right), t: Math.round(r.top), b: Math.round(r.bottom), cy: Math.round(r.top + r.height / 2), w: Math.round(r.width) } }
  const xe = pane && [...pane.querySelectorAll(x)].find(vis)
  const xb = box(xe)
  const at = xb && document.elementFromPoint(xb.l + xb.w / 2, xb.cy)
  return {
    x: xb, side: xe?.getAttribute('data-close-side') || '',
    inHeader: Boolean(xe?.closest('header')),
    onTop: Boolean(at && xe.contains(at)),
    row: box(pane?.querySelector(row)), fold: box(pane?.querySelector(fold)),
    pane: box(pane), hScroll: pane ? (/^(auto|scroll)$/.test(getComputedStyle(pane).overflowX) && pane.scrollWidth > pane.clientWidth + 1) || document.documentElement.scrollWidth > innerWidth + 1 : true,
  }
}, X, ROW, FOLD)

const paneGone = (p) => p.waitForFunction(() => {
  const pane = document.querySelector('[data-test=topic-section]')
  return !pane || pane.getBoundingClientRect().width === 0 || getComputedStyle(pane).display === 'none'
}, { timeout: 5000 }).then(() => true, () => false)

/** 7: the title's frames with the row late, then a topic without the row. */
async function titleStays(p, label) {
  // SPL-9460: the toggle can be visible before the rAF recorder has run since the
  // row came; wait for its first `row` frame (the timeout is a cap, not a sleep).
  await p.waitForFunction(() => window.__titleFrames.some((f) => f.startsWith('row')), { timeout: 5000 }).catch(() => {})
  const frames = await p.evaluate(() => window.__titleFrames)
  const geo = new Set(frames.map((f) => f.split(' ')[1]))
  ok(`7a ${label}: the title keeps one left edge and width when the row comes late`,
    frames[0]?.startsWith('none') && frames.at(-1).startsWith('row') && geo.size === 1, frames)
  await openInPane(p, TASK_NO_ISSUE)
  await p.waitForFunction((row) => !document.querySelector(row), { timeout: 5000 }, ROW)
  await p.evaluate(() => new Promise((r) => requestAnimationFrame(() => requestAnimationFrame(r))))
  const last = await p.evaluate(() => window.__titleFrames.at(-1))
  ok(`7b ${label}: no linked issue, the title at the same left edge`,
    last.startsWith('none') && last.split(/[ ,]/)[1] === frames[0].split(/[ ,]/)[1], { last, first: frames[0] })
  await openInPane(p, TASK)
  await p.waitForSelector(`[data-test=topic-section] ${FOLD}`, { visible: true, timeout: 15000 })
}

async function macCase(browser, server, order) {
  const label = `1440 ${order} mac`
  const { p, errors } = await openTopic(browser, server, DESKTOP, order, 'mac')
  try {
    const g = await geometry(p)
    if (order === 'newest-last') {
      const same = Boolean(g.x && g.fold && g.row) && Math.abs(g.x.cy - g.fold.cy) <= 2 && g.x.t >= g.row.t - 1 && g.x.b <= g.row.b + 1
      ok(`1 ${label}: the X and the issues toggle share one row, the X inside the issues row`, same, g)
      const gap = g.x && g.fold ? g.fold.l - g.x.r : -1
      const want = g.x ? 1.5 * g.x.w : -1
      ok(`2 ${label}: the toggle starts 1.5 x the X's width (${want} px) right of the X`, g.x && Math.abs(gap - want) <= 2, { gap, want })
    } else {
      ok(`4 ${label}: the X is under the issues row, the toggle at the row's own start`, g.fold && g.pane && g.fold.l - g.pane.l <= 16 && g.x && g.x.t >= g.row.b - 1, g)
    }
    ok(`3a ${label}: the X stays in the header's DOM, start side, and is the top element at its centre`, g.inHeader && g.side === 'start' && g.onTop, g)
    await titleStays(p, label)
    await p.click(`[data-test=topic-section] ${X}[data-close-side=start]`).catch(() => {})
    ok(`3b ${label}: a click on the X closes the pane`, await paneGone(p))
    ok(`6 ${label}: no page error`, errors.length === 0, errors)
  } finally {
    await p.close()
  }
}

async function windowsCase(browser, server) {
  const { p, errors } = await openTopic(browser, server, DESKTOP, 'newest-first', 'windows')
  try {
    const g = await geometry(p)
    ok('4 1440 windows: the X stays at the header end, the toggle at the row\'s own start',
      g.side === 'end' && g.inHeader && g.fold && g.pane && g.fold.l - g.pane.l <= 16 && g.x && g.x.t >= g.row.b - 1, g)
    ok('6 1440 windows: no page error', errors.length === 0, errors)
  } finally {
    await p.close()
  }
}

async function phoneCase(browser, server) {
  const { p, errors } = await openTopic(browser, server, PHONE, 'newest-first', 'mac')
  try {
    const g = await geometry(p)
    ok('5 390: no X (Back instead), the toggle on screen, no horizontal scroll',
      !g.x && g.fold && g.fold.l >= 0 && g.fold.r <= PHONE.width && !g.hScroll, g)
    ok('6 390: no page error', errors.length === 0, errors)
  } finally {
    await p.close()
  }
}

const server = await startServer()
const browser = await launch()
try {
  await macCase(browser, server, 'newest-first')
  await macCase(browser, server, 'newest-last')
  await windowsCase(browser, server)
  await phoneCase(browser, server)
} catch (e) {
  ok('harness', false, String(e && e.stack || e).slice(0, 400))
} finally {
  await browser.close().catch(() => {})
  await server.stop?.()
}

const failed = results.filter((r) => !r.ok)
console.log(`\ntopic-issue-row-close-x: ${results.length - failed.length}/${results.length} passed`)
process.exit(failed.length ? 1 : 0)
