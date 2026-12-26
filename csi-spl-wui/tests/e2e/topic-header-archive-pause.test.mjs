// SPL-7707 (owner HUM-10, t1 1ac0a6c0 msg 66be9522: "The archive action
// button should be where the current pause button is, the pause button should
// be where the current discussion loops button is"; msg 02af97e3, poll
// 54997be3: on a desktop too, Archive where Pause agents is, Pause agents in
// the card menu). Real browser, mock
// tenant, a #lobby topic (task bbbb..., not the lobby task, which offers no
// Pause), opened in the channel's topic pane and at /t/<id>:
//
//   H1 phone 390 x 844 (isMobile, hasTouch), in each pane: Pause, then
//      Archive, on the band above the title (SPL-9331, owner HUM-10, t1
//      96cccb6b msg 587cbf7b: they "should go next to the open/close issues");
//      no loops button in the header (SPL-7643)
//   H2 both are 44 px targets, row 2 stays one line (<= 52 px), no sideways
//      scroll
//   H3 one tap on Archive archives the topic as the card menu does: the pane
//      closes and the "Archived · Undo" note shows; Undo brings it back
//   H4 desktop 1440 x 900 (SPL-9685, msgs 44f9496c, 7b87d32b): Pause agents,
//      then Archive, with their text, on the issues row above the title; the
//      topic card's menu (⋯) still offers Pause agents
//
// Run:
//   node tests/e2e/topic-header-archive-pause.test.mjs
//   BASE_URL=<generated bundle> OUT=<dir> node tests/e2e/topic-header-archive-pause.test.mjs
import { createRequire } from 'node:module'
import { pathToFileURL } from 'node:url'
import { mkdirSync } from 'node:fs'
import { startServer } from './lib/server.mjs'
import { CHROME_LAUNCH_ARGS } from './lib/viewport.mjs'

const NAV = Number(process.env.NAV_TIMEOUT ?? 90000)
const OUT = process.env.OUT || ''
const LIVE = 'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb'
const CARD = '22222222-2222-4222-8222-222222222222'
const CLAIMS = { hum: 'HUM-1', email: 'dev@example.com', name: 'FirstName LastName', t: 't1' }
const TAP = 44
const SEC = '[data-test=topic-section]'
const PANES = [['lobby', `/lobby?topic=${LIVE}`], ['t', `/t/${LIVE}`]]
if (OUT) mkdirSync(OUT, { recursive: true })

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
        defaultViewport: null,
        args: CHROME_LAUNCH_ARGS,
      })
    } catch { /* try the next spec */ }
  }
  throw new Error('puppeteer-core not resolvable: set PUPPETEER_CORE')
}

async function openPage(browser, width, height, phone) {
  const p = await browser.newPage()
  await p.setViewport({ width, height, isMobile: phone, hasTouch: phone })
  await p.evaluateOnNewDocument((claims) => {
    try {
      localStorage.setItem('spool.mock.session', JSON.stringify(claims))
      localStorage.setItem('spool.mock.archive_policy', 'everyone')
      localStorage.setItem('spool.mock.role', 'developer')
    } catch { /* about:blank */ }
  }, CLAIMS)
  await p.goto(`${srv.base}/`, { waitUntil: 'load', timeout: NAV })
  await p.waitForSelector('[data-testid=sidebar-rail]', { timeout: NAV })
  return p
}

const push = (p, to) => p.evaluate(async (to) => {
  await document.querySelector('#__nuxt').__vue_app__.config.globalProperties.$router.push(to)
}, to)

/** Where the header's controls are: row 1 = the header's own children, row 2 = .topic-head__row2. */
const layout = (p) => p.evaluate((sec) => {
  const head = document.querySelector(`${sec} header`)
  if (!head) return null
  const row2 = head.querySelector('[data-test=topic-head-row2]')
  const box = (e) => {
    if (!e) return null
    const r = e.getBoundingClientRect()
    return { left: r.left, top: r.top, right: r.right, bottom: r.bottom, width: r.width, height: r.height }
  }
  const at = (sel) => {
    const e = head.querySelector(sel)
    return e && e.getBoundingClientRect().width > 0 ? { ...box(e), row2: Boolean(row2 && row2.contains(e)), label: e.getAttribute('aria-label') } : null
  }
  /* a pill's tap area is its ::after (44 px, the row does not grow) */
  const tapOf = (sel) => {
    const e = head.querySelector(sel)
    const a = e && getComputedStyle(e, '::after')
    return a ? { w: parseFloat(a.width), h: parseFloat(a.height) } : null
  }
  return {
    title: at('[data-test=topic-heading]'),
    archive: at('[data-testid=topic-archive-btn]'),
    pause: at('[data-testid=topic-pause-btn]'),
    archiveTap: tapOf('[data-testid=topic-archive-btn]'),
    pauseTap: tapOf('[data-testid=topic-pause-btn]'),
    prio: at('.prio-slot'),
    loops: at('[data-testid=topic-loops-entry-btn]'),
    row2H: row2 ? row2.getBoundingClientRect().height : null,
    xScroll: document.documentElement.scrollWidth > window.innerWidth,
  }
}, SEC)

async function waitHeader(p, sel) {
  try { await p.waitForSelector(`${SEC} ${sel}`, { timeout: 15000 }) } catch { /* the checks say so */ }
  await sleep(300)
}

const srv = await startServer()
const browser = await launch()
try {
  /* ---- H1 + H2: the phone header, in each pane ------------------------- */
  for (const [name, path] of PANES) {
    const p = await openPage(browser, 390, 844, true)
    await push(p, path)
    await waitHeader(p, name === 'lobby' ? '[data-testid=topic-pause-btn]' : '[data-testid=topic-archive-btn]')
    const l = await layout(p)
    if (OUT) await p.screenshot({ path: `${OUT}/phone-${name}-header.png` })
    ok(`H1 ${name}: Archive is on the band above the title`, l?.archive && !l.archive.row2 && l.title && l.archive.bottom <= l.title.top + 1, l && { archive: l.archive, title: l.title })
    ok(`H1 ${name}: it is named Archive`, l?.archive?.label === 'Archive', l?.archive)
    /* /t/<id> showed no Pause on master either (its opening card is not read there): only "not on row 2" */
    if (name === 'lobby') ok(`H1 ${name}: Pause is on the band, left of Archive`, l?.pause && l.archive && !l.pause.row2 && l.pause.right <= l.archive.left && Math.abs(l.pause.top - l.archive.top) <= 1, l && { pause: l.pause, archive: l.archive })
    ok(`H1 ${name}: Pause is not on row 2`, l && !l.pause?.row2, l?.pause)
    ok(`H1 ${name}: no Discussion loops button in the header`, l && !l.loops, l?.loops)
    ok(`H2 ${name}: Archive is a 44 px target`, l?.archiveTap && l.archiveTap.w >= TAP - 0.5 && l.archiveTap.h >= TAP - 0.5, l?.archiveTap)
    if (name === 'lobby') ok(`H2 ${name}: Pause is a 44 px target`, l?.pauseTap && l.pauseTap.w >= TAP - 0.5 && l.pauseTap.h >= TAP - 0.5, l?.pauseTap)
    ok(`H2 ${name}: row 2 stays one line (<= 52 px)`, l && l.row2H !== null && l.row2H <= 52, l?.row2H)
    ok(`H2 ${name}: no sideways scroll`, l && !l.xScroll)

    /* ---- H3: one tap archives, as the menu entry does ------------------ */
    if (name === 'lobby') {
      if (l?.archive) {
        const r = l.archive
        await p.touchscreen.tap(r.left + r.width / 2, r.top + r.height / 2)
      }
      let toast = false
      try { await p.waitForSelector('[data-testid=archive-toast]', { timeout: 6000 }); toast = true } catch { /* none */ }
      const paneGone = await p.evaluate((sec) => !document.querySelector(`${sec} [data-testid=topic-archive-btn]`), SEC)
      const cardGone = await p.evaluate((id) => !document.querySelector(`article.msg[data-msg-id="${id}"]`), CARD)
      if (OUT) await p.screenshot({ path: `${OUT}/phone-${name}-archived.png` })
      ok('H3 a tap on Archive shows "Archived · Undo"', toast)
      ok('H3 the archived topic\'s pane closes and its card leaves the feed', toast && paneGone && cardGone)
      if (toast) {
        await p.click('[data-testid=archive-toast-undo]')
        const back = await p.waitForFunction((id) => Boolean(document.querySelector(`article.msg[data-msg-id="${id}"]`)), { timeout: 6000 }, CARD).then(() => true, () => false)
        ok('H3 Undo brings the topic back', back)
      }
    }
    await p.close()
  }

  /* ---- H4: the desktop --------------------------------------------------- */
  const d = await openPage(browser, 1440, 900, false)
  await push(d, PANES[0][1])
  await waitHeader(d, '[data-testid=topic-pause-btn]')
  const dl = await layout(d)
  if (OUT) await d.screenshot({ path: `${OUT}/desktop-lobby-header.png` })
  const dText = await d.evaluate((sec) => document.querySelector(`${sec} [data-testid=topic-archive-btn]`)?.innerText.trim() || '', SEC)
  ok('H4 desktop: Archive is on the issues row, above the title, with its text', dl?.archive && !dl.archive.row2 && dl.title && dl.archive.bottom <= dl.title.top && dText === 'Archive', dl && { archive: dl.archive, title: dl.title, dText })
  ok('H4 desktop: Pause agents is on the same row, left of Archive', dl?.pause && dl.archive && dl.pause.right <= dl.archive.left && Math.abs(dl.pause.top - dl.archive.top) <= 1, dl?.pause)
  await d.evaluate((id) => document.querySelector(`.spool-main article.msg[data-msg-id="${id}"] [data-testid=msg-menu-btn]`)?.click(), CARD)
  const menu = await d.waitForFunction(() => {
    const l = [...document.querySelectorAll('[data-testid=msg-menu] [role=menuitem]')].map((e) => e.getAttribute('data-testid'))
    return l.length ? l : null
  }, { timeout: 6000 })
    .then((h) => h.jsonValue(), () => [])
  ok('H4 desktop: the card menu (⋯) offers Pause agents', Array.isArray(menu) && menu.includes('msg-menu-topic-pause'), menu)
  if (OUT) await d.screenshot({ path: `${OUT}/desktop-lobby-menu.png` })
  await d.close()
} finally {
  await browser.close()
  await srv.stop?.()
}

const failed = results.filter((r) => !r.ok).length
console.log(`\n${results.length - failed}/${results.length} passed`)
process.exit(failed ? 1 : 0)
