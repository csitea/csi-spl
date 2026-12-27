// SPL-7534 (HUM-24, csitea msg b879959c, WUI v6.7.8: "the X for closing
// discussions is gone"). With "newest last" the topic header is pinned at the
// pane's bottom (SPL-7335) and it took the close X with it: the pane's top
// had no X, and the one left at the bottom, beside the composer, read as the
// composer's. The X is drawn in the pane's top corner again, on the Win/Mac
// side, in both orders; a click and Enter close the pane.
//
// At 390 px the X stays hidden by design (SPL-989): the Back chevron is the way
// out, and it must leave the topic. It stands first in the buttons row, the row
// under the title (SPL-9331, HUM-10: "the back button should be in front of the
// prio controls on the next row").
//
// Runs against the lde mock (no hub).
//
//   node tests/e2e/topic-pane-close-x.test.mjs
//   BASE_URL=<generated bundle> node tests/e2e/topic-pane-close-x.test.mjs
import { createRequire } from 'node:module'
import { pathToFileURL } from 'node:url'
import { startServer } from './lib/server.mjs'
import { CHROME_LAUNCH_ARGS, applyViewport, setPageViewport } from './lib/viewport.mjs'

const NAV_TIMEOUT = Number(process.env.NAV_TIMEOUT ?? 60000)
const TASK = 'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb'
const DESKTOP = { name: '1440', width: 1440, height: 900 }
const PHONE = { name: '390', width: 390, height: 844 }
// The X sits in the pane's top band: the header's 12 px padding plus a 32 px
// button, with room for a 44 px tap target.
const TOP_BAND = 60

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
        headless: true,
        defaultViewport: null,
        args: CHROME_LAUNCH_ARGS,
      })
    } catch { /* try the next spec */ }
  }
  throw new Error('puppeteer-core not resolvable: set PUPPETEER_CORE')
}

/** A page signed in to the mock with this order and close side, the topic open. */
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
  await p.waitForSelector('[data-test=top-bar]', { timeout: NAV_TIMEOUT })
  await p.waitForFunction(() => Boolean(document.querySelector('#__nuxt')?.__vue_app__?.config?.globalProperties?.$pinia?._s.get('topic')), { timeout: NAV_TIMEOUT })
  await p.evaluate((id) => document.querySelector('#__nuxt').__vue_app__.config.globalProperties.$pinia._s.get('topic').openTopic(id), TASK)
  await p.waitForSelector('[data-test=topic-section] header [data-test=topic-heading]', { visible: true, timeout: 15000 })
  await p.waitForFunction((order) => document.querySelector('[data-test=topic-section]')?.getAttribute('data-order') === order, { timeout: 15000 }, order).catch(() => {})
  return { p, errors }
}

/** The pane's close control (X, or the phone's Back) as drawn: its box against
 * the pane's, whether it is the top element at its centre, its labels. */
const control = (p, sel) => p.evaluate((sel) => {
  const pane = document.querySelector('[data-test=topic-section]')
  const vis = (e) => {
    const r = e.getBoundingClientRect()
    const cs = getComputedStyle(e)
    return cs.display !== 'none' && cs.visibility !== 'hidden' && Number(cs.opacity) > 0 && r.width > 0 && r.height > 0
  }
  const el = pane && [...pane.querySelectorAll(sel)].find(vis)
  if (!pane || !el) return { found: false, order: pane?.getAttribute('data-order') || '' }
  const r = el.getBoundingClientRect()
  const pr = pane.getBoundingClientRect()
  const at = document.elementFromPoint(r.left + r.width / 2, r.top + r.height / 2)
  return {
    found: true,
    order: pane.getAttribute('data-order') || '',
    fromTop: Math.round(r.top - pr.top),
    left: r.left + r.width / 2 < pr.left + pr.width / 2,
    onTop: Boolean(at && el.contains(at)),
    w: Math.round(r.width),
    h: Math.round(r.height),
    aria: el.getAttribute('aria-label') || '',
    title: el.getAttribute('title') || '',
    side: el.getAttribute('data-close-side') || '',
  }
}, sel)

/** The phone's Back against the title's stripe and the buttons row, as drawn. */
const backRow = (p) => p.evaluate(() => {
  const head = document.querySelector('[data-test=topic-section] > header')
  const row = head?.querySelector('[data-test=topic-head-row2]')
  const box = (e) => {
    const r = e?.getBoundingClientRect()
    return r && r.width > 0 && r.height > 0 ? { l: Math.round(r.left), t: Math.round(r.top), b: Math.round(r.bottom) } : null
  }
  return {
    stripe: box(head?.querySelector('.topic-head__stripe')),
    title: box(head?.querySelector('[data-test=topic-heading]')),
    row: box(row),
    back: box(head?.querySelector('[data-testid=mobile-back]')),
    prio: box(row?.querySelector('[data-testid=topic-priority-select]')),
  }
})

const paneGone = (p) => p.waitForFunction(() => {
  const pane = document.querySelector('[data-test=topic-section]')
  return !pane || pane.getBoundingClientRect().width === 0 || getComputedStyle(pane).display === 'none'
}, { timeout: 5000 }).then(() => true, () => false)

const X = '[data-test=topic-pane-close]'

async function desktopCase(browser, server, order, closeButtons, how) {
  const label = `1440 ${order} ${closeButtons}`
  const { p, errors } = await openTopic(browser, server, DESKTOP, order, closeButtons)
  try {
    const c = await control(p, X)
    const side = closeButtons === 'windows' ? 'end' : 'start'
    ok(`${label}: the close X is drawn at the pane's top (<= ${TOP_BAND} px), hittable`,
      c.found && c.order === order && c.fromTop >= 0 && c.fromTop <= TOP_BAND && c.onTop, c)
    ok(`${label}: on the ${side} side, labelled Close (aria-label and title)`,
      c.found && c.side === side && c.left === (side === 'start') && c.aria === 'Close' && c.title === 'Close', c)
    /* the X covers no reply: with the replies' list at its top, its first reply starts below the X */
    const clear = await p.evaluate((sel) => {
      const x = document.querySelector(`[data-test=topic-section] ${sel}`)?.getBoundingClientRect()
      const sc = document.querySelector('[data-test=topic-section] .feed-body')
      if (sc) sc.scrollTop = 0
      const first = sc?.querySelector('article.msg')?.getBoundingClientRect()
      return { xBottom: Math.round(x?.bottom ?? -1), firstTop: Math.round(first?.top ?? -1) }
    }, X)
    ok(`${label}: with the list at its top, the first reply starts below the X`,
      clear.xBottom > 0 && clear.firstTop >= clear.xBottom, clear)
    if (how === 'enter') {
      await p.focus(X)
      await p.keyboard.press('Enter')
    } else {
      await p.click(X)
    }
    ok(`${label}: ${how === 'enter' ? 'Enter on' : 'a click on'} the X closes the pane`, await paneGone(p))
    ok(`${label}: no page error`, errors.length === 0, errors)
  } finally {
    await p.close()
  }
}

async function phoneCase(browser, server, order) {
  const label = `390 ${order}`
  const { p, errors } = await openTopic(browser, server, PHONE, order, 'mac')
  try {
    const x = await control(p, X)
    ok(`${label}: the X stays hidden on a phone (SPL-989, Back is the way out)`, !x.found, x)
    const b = await control(p, '[data-testid=mobile-back]')
    ok(`${label}: the Back chevron is drawn at the left, hittable, labelled, at least 44 x 44`,
      b.found && b.left && b.onTop && b.aria === 'Back' && b.w >= 44 && b.h >= 44, b)
    await p.waitForSelector('[data-test=topic-section] [data-testid=topic-priority-select]', { visible: true, timeout: 15000 }).catch(() => {})
    const s = await backRow(p)
    /* SPL-9713 (owner HUM-10, t1 96cccb6b msg f7fde9cb) */
    ok(`${label}: Back stands in the title's stripe at its left edge, the buttons row under it`,
      s.stripe && s.title && s.row && s.back && s.prio && s.row.t >= s.stripe.b - 1
        && s.back.t >= s.stripe.t - 1 && s.back.b <= s.stripe.b + 1 && Math.abs(s.back.l - s.stripe.l) <= 1 && s.back.l < s.title.l, s)
    await p.click('[data-test=topic-section] [data-testid=mobile-back]')
    ok(`${label}: a tap on Back leaves the topic pane`, await paneGone(p))
    ok(`${label}: no page error`, errors.length === 0, errors)
  } finally {
    await p.close()
  }
}

const server = await startServer()
const browser = await launch()
try {
  await desktopCase(browser, server, 'newest-first', 'mac', 'click')
  await desktopCase(browser, server, 'newest-last', 'mac', 'click')
  await desktopCase(browser, server, 'newest-last', 'mac', 'enter')
  await desktopCase(browser, server, 'newest-last', 'windows', 'click')
  await phoneCase(browser, server, 'newest-first')
  await phoneCase(browser, server, 'newest-last')
} catch (e) {
  ok('harness', false, String(e && e.stack || e).slice(0, 400))
} finally {
  await browser.close().catch(() => {})
  await server.stop?.()
}

const failed = results.filter((r) => !r.ok)
console.log(`\ntopic-pane-close-x: ${results.length - failed.length}/${results.length} passed`)
process.exit(failed.length || !results.length ? 1 : 0)
