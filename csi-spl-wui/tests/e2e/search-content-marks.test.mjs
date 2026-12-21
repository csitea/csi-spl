// SPL-8860 (owner HUM-10, t1 81589015 msg bde25cb7): "when searching the
// searched words should be not only hightlighted in the search results pane,
// but also on the right where the actual content is". In a real browser on
// the mock tenant: a click on a message hit previews it on the right, the
// search panel stays, and the query word is marked in the topic pane; closing
// the search takes the marks away. Phone (390 px): a tap opens the hit over
// the list and the word is marked there too.
//
// The marks are CSS Custom Highlight ranges (`::highlight(spl-search)`,
// composables/useSearchContentMarks.ts), not <mark> elements: the checks read
// CSS.highlights.get('spl-search') - each range's text, the pane it is in and
// whether it is inside the pane's scroll viewport.
//
//   BASE_URL=<generated bundle> node tests/e2e/search-content-marks.test.mjs
import { createRequire } from 'node:module'
import { pathToFileURL } from 'node:url'
import { mkdirSync, mkdtempSync } from 'node:fs'
import { tmpdir } from 'node:os'
import { join } from 'node:path'
import { startServer } from './lib/server.mjs'
import { CHROME_LAUNCH_ARGS } from './lib/viewport.mjs'

const NAV_TIMEOUT = Number(process.env.NAV_TIMEOUT ?? 60000)
const SHOTS = process.env.SEARCH_MARKS_SHOTS || mkdtempSync(join(tmpdir(), 'spool-search-marks-'))
/* the mock tenant (utils/mock-data.mjs): a #lobby reply "Applying patch" */
const REPLY = '33333333-3333-4333-8333-333333333333'
const Q = 'applying'
const HIT = '[data-test=search-results] [data-test=search-row][data-type=messages]'
const PANEL = '[data-testid=search-panel]'
const LINE = `aside.live-pane [data-msg-id="${REPLY}"]`
/* the mock doctree's seeded Handbook, section "In scope": "... the on-call rota." */
const DOC_Q = 'rota'
const DOC_HIT = '[data-test=search-results] [data-test=search-row][data-type=docs]'
const DOC_VIEW = '[data-test=ws-doc-view]'

const results = []
const ok = (name, pass, ev) => {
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
      return puppeteer.launch({
        executablePath: process.env.CHROME_PATH || '/usr/bin/google-chrome',
        headless: true,
        defaultViewport: { width: 1400, height: 900 },
        args: CHROME_LAUNCH_ARGS,
      })
    } catch { /* next */ }
  }
  throw new Error('puppeteer-core not resolvable: set PUPPETEER_CORE')
}

/** the painted search marks under `sel`: their text and whether each is inside its scroll viewport */
const marksIn = (pg, sel) => pg.evaluate((s) => {
  const h = globalThis.CSS && CSS.highlights && CSS.highlights.get('spl-search')
  const out = []
  for (const r of h ? h : []) {
    const node = r.startContainer
    const host = node && node.parentElement && node.parentElement.closest(s)
    if (!host) continue
    const box = r.getBoundingClientRect()
    const scroller = host.closest('.feed-body')
    const sb = scroller ? scroller.getBoundingClientRect() : { top: 0, bottom: innerHeight }
    out.push({ text: r.toString(), inView: box.height > 0 && box.top >= sb.top - 1 && box.bottom <= sb.bottom + 1 })
  }
  return out
}, sel)

/** the background the browser paints for the spl-search highlight on the first mark under `sel`:
 *  getComputedStyle(<the marked text's parent>, '::highlight(spl-search)') where this Chrome serves it
 *  (via 'pseudo'), else the `::highlight(spl-search)` rule of document.styleSheets, its background-color
 *  resolved on a probe inside that parent (via 'rule'); via 'none' when there is no mark */
const markPaint = (pg, sel) => pg.evaluate((s) => {
  const h = globalThis.CSS && CSS.highlights && CSS.highlights.get('spl-search')
  const r = [...(h || [])].find((x) => x.startContainer && x.startContainer.parentElement && x.startContainer.parentElement.closest(s))
  if (!r) return { via: 'none', colour: '' }
  const host = r.startContainer.parentElement
  const pseudo = getComputedStyle(host, '::highlight(spl-search)').backgroundColor
  if (pseudo) return { via: 'pseudo', colour: pseudo }
  let rule = ''
  for (const sheet of document.styleSheets) {
    let list = []
    try { list = [...sheet.cssRules] } catch { continue }
    for (const x of list) {
      if (x.selectorText && x.selectorText.includes('::highlight(spl-search)')) rule = x.style.getPropertyValue('background-color') || rule
    }
  }
  const probe = document.createElement('span')
  probe.style.backgroundColor = rule
  host.append(probe)
  const colour = getComputedStyle(probe).backgroundColor
  probe.remove()
  return { via: 'rule', rule, colour }
}, sel)

/** wait until marksIn(sel) satisfies `want`, at most `ms`; the last value either way */
async function marksUntil(pg, sel, want, ms = 10000) {
  const t0 = Date.now()
  let last = await marksIn(pg, sel)
  while (!want(last) && Date.now() - t0 < ms) {
    await pg.waitForFunction(() => new Promise((r) => requestAnimationFrame(() => r(true))))
    last = await marksIn(pg, sel)
  }
  return last
}

/* every mark reads `word`: a text node Vue replaces collapses its range to "" until the
   composable's MutationObserver re-scans on the next frame, so wait that out, not just for a mark */
const allRead = (word) => (m) => m.length > 0 && m.every((k) => k.text.toLowerCase() === word)

const server = await startServer()
const browser = await launch()
mkdirSync(SHOTS, { recursive: true })
try {
  const p = await browser.newPage()
  const errors = []
  p.on('pageerror', (e) => errors.push(String(e && e.message)))
  await p.goto(server.base + '/search?q=' + Q, { waitUntil: 'networkidle2', timeout: NAV_TIMEOUT })
  await p.waitForSelector(HIT, { visible: true, timeout: NAV_TIMEOUT })
  const api = await p.evaluate(() => Boolean(globalThis.CSS && CSS.highlights && typeof Highlight === 'function'))
  ok('0 the browser has the CSS Custom Highlight API', api)

  /* 1: a click previews the hit on the right, the panel stays, the word is marked there */
  await p.click(HIT)
  await p.waitForSelector(LINE, { visible: true, timeout: NAV_TIMEOUT })
  const open = Boolean(await p.$(PANEL))
  const marks = await marksUntil(p, LINE, allRead(Q))
  const words = marks.map((m) => m.text)
  ok('1 a previewed hit: the panel stays and the query word is marked in the topic pane',
    open && words.length > 0 && words.every((w) => w.toLowerCase() === Q), { open, words })
  ok('2 the hit\'s first mark is inside the pane\'s scroll viewport', Boolean(marks[0] && marks[0].inView), marks[0])
  /* the theme's --color-glow, as a colour the browser computed */
  const glow = () => p.evaluate(() => {
    const probe = document.createElement('span')
    probe.style.background = 'var(--color-glow)'
    document.body.append(probe)
    const c = getComputedStyle(probe).backgroundColor
    probe.remove()
    return c
  })
  const dark = await glow()
  const paintDark = await markPaint(p, LINE)
  ok('3 the mark colour is the theme\'s --color-glow (the results pane\'s mark)',
    /rgba?\(/.test(dark) && paintDark.colour === dark, { glow: dark, paint: paintDark })
  await p.screenshot({ path: `${SHOTS}/1-marked-desktop.png` })
  const theme0 = await p.evaluate(() => document.documentElement.getAttribute('data-theme'))
  await p.evaluate(() => document.documentElement.setAttribute('data-theme', 'light'))
  const light = await glow()
  const still = await marksIn(p, LINE)
  const paintLight = await markPaint(p, LINE)
  ok('3b light theme: the marks stay, in the light theme\'s glow',
    still.length > 0 && /rgba?\(/.test(light) && light !== dark && paintLight.colour === light, { theme0, dark, light, paint: paintLight })
  await p.screenshot({ path: `${SHOTS}/1b-marked-desktop-light.png` })
  await p.evaluate((t) => (t === null ? document.documentElement.removeAttribute('data-theme') : document.documentElement.setAttribute('data-theme', t)), theme0)

  /* 4: the X closes the search - no mark is left anywhere */
  await p.click(`${PANEL} [data-testid=side-search-close]`)
  await p.waitForSelector(PANEL, { hidden: true, timeout: 10000 })
  const after = await marksUntil(p, 'body', (m) => m.length === 0)
  ok('4 closing the search takes every mark away', after.length === 0, after)
  await p.screenshot({ path: `${SHOTS}/2-closed-desktop.png` })

  /* 5: phone - a tap opens the hit over the list, still marked */
  const m = await browser.newPage()
  m.on('pageerror', (e) => errors.push(String(e && e.message)))
  await m.setViewport({ width: 390, height: 844, isMobile: true, hasTouch: true })
  await m.goto(server.base + '/search?q=' + Q, { waitUntil: 'networkidle2', timeout: NAV_TIMEOUT })
  await m.waitForSelector(HIT, { visible: true, timeout: NAV_TIMEOUT })
  await m.tap(`${HIT} .side-hit__text`)
  /* the phone keeps a hidden copy of the row too: wait for the hit's address, then for a mark in a shown copy */
  await m.waitForFunction((id) => location.hash === '#' + id, { timeout: NAV_TIMEOUT }, REPLY)
  const phone = (await marksUntil(m, `[data-msg-id="${REPLY}"]`, (x) => x.some((k) => k.inView))).filter((k) => k.inView)
  const scrollX = await m.evaluate(() => document.documentElement.scrollWidth - document.documentElement.clientWidth)
  ok('5 phone: the tapped hit shows the word marked, no horizontal scroll', phone.length > 0 && scrollX <= 0, { phone, scrollX })
  await m.screenshot({ path: `${SHOTS}/3-marked-phone.png` })

  /* 5b, 5c: a workspace document opened from a docs hit is marked; closing the search unmarks it */
  const d = await browser.newPage()
  d.on('pageerror', (e) => errors.push(String(e && e.message)))
  await d.goto(server.base + '/search?q=' + DOC_Q, { waitUntil: 'networkidle2', timeout: NAV_TIMEOUT })
  await d.waitForSelector(DOC_HIT, { visible: true, timeout: NAV_TIMEOUT })
  await d.click(DOC_HIT)
  await d.waitForSelector(DOC_VIEW, { visible: true, timeout: NAV_TIMEOUT })
  const docOpen = Boolean(await d.$(PANEL))
  const docWords = (await marksUntil(d, DOC_VIEW, allRead(DOC_Q))).map((k) => k.text)
  ok('5b a workspace document opened from a docs hit: the panel stays and the word is marked in the document',
    docOpen && docWords.length > 0 && docWords.every((w) => w.toLowerCase() === DOC_Q), { docOpen, docWords })
  await d.screenshot({ path: `${SHOTS}/4-marked-doc.png` })
  await d.click(`${PANEL} [data-testid=side-search-close]`)
  await d.waitForSelector(PANEL, { hidden: true, timeout: 10000 })
  const docAfter = await marksUntil(d, 'body', (x) => x.length === 0)
  const docStill = Boolean(await d.$(DOC_VIEW))
  ok('5c closing the search unmarks the document, which stays open',
    docWords.length > 0 && docAfter.length === 0 && docStill, { before: docWords.length, docAfter, docStill })

  console.log(`  screenshots ${SHOTS}`)
  const mine = errors.filter((e) => !/Failed to fetch dynamically imported module/.test(e))
  ok('6 no page errors', mine.length === 0, mine)
} finally {
  await browser.close()
  await server.stop()
}
const failed = results.filter((r) => !r.ok)
console.log(`search-content-marks: ${results.length - failed.length}/${results.length} passed`)
process.exit(failed.length ? 1 : 0)
