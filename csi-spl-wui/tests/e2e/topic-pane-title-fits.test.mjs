// Spec 078 AC6 (FR-006, US3, owner 73f13491): with no stored width, the right
// pane opens at 40 % of the space right of the left pane, wide enough that the
// topic title is not cut. Runs against the lde mock (no hub).
//
//   1  1440x900, no spool.pane-widths: each #lobby root topic opens at about
//      470 px (1440 - 260 - 6 = 1174, x 0.4), not the old fixed 380
//   2  each title is whole: nothing cut below its line, and a title cut
//      sideways has the full title as its hover. Spec 109 FR-011 (F7: "4
//      lines, cut mid-word") replaces 078 T004b's four-line wrap in this pane:
//      "the topic title on one line (ellipsis)"; the /t page keeps the wrap
//   3  1920x1080: the default follows the window, about 662 px, title whole
//   4  a dragged (stored) width still wins over the default
//   5  spec 109 T011 (FR-011), as SPL-5349 changed it (owner HUM-10, t1
//      2fafde5c, option A: "the full title of the topic will be visible"):
//      at 1440 the header is the whole title (never cut) on row 1 and one
//      18 px control row under it, no taller than that plus its 7 px
//      padding, and every control in it has an accessible name (aria-label
//      or text, read from the DOM, so any locale passes)
//   6  SPL-9150 (owner HUM-10, t1 dfe330c5 msg f1813fe0): at 1440 and at
//      390 x 844 the +T button is on the title's line, right after it (0..12
//      px), the title's 1 px end border the one line between them, no
//      sideways scroll and the close X on screen; and (t1 96cccb6b msg
//      e2ce2da4) in every theme the title's text on its band clears 4.5:1,
//      measured from the computed colours, one screenshot per theme
//
// Run:
//   pnpm test:e2e topic-pane-title-fits
//   BASE_URL=<generated bundle> pnpm test:e2e topic-pane-title-fits   # what CI does
//   OUT=<dir> ... also writes a screenshot per step
import { createRequire } from 'node:module'
import { pathToFileURL } from 'node:url'
import { mkdirSync } from 'node:fs'
import { startServer } from './lib/server.mjs'
import { CHROME_LAUNCH_ARGS } from './lib/viewport.mjs'
import { PANE_WIDTHS_KEY } from '../../src/utils/pane-widths.mjs'

const NAV_TIMEOUT = Number(process.env.NAV_TIMEOUT ?? 60000)
const OUT = process.env.OUT || ''
/* The #lobby root topics of the mock (src/utils/mock-data.mjs). */
const ROOTS = [
  'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb',
  'abababab-abab-4bab-8bab-abababababab',
]

if (OUT) mkdirSync(OUT, { recursive: true })

const results = []
const ok = (name, pass, ev) => {
  results.push({ name, ok: Boolean(pass) })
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
        defaultViewport: null,
        args: CHROME_LAUNCH_ARGS,
      })
    } catch { /* try the next spec */ }
  }
  throw new Error('puppeteer-core not resolvable: set PUPPETEER_CORE')
}

async function shot(p, name) {
  if (OUT) await p.screenshot({ path: `${OUT}/${name}.png` })
}

async function until(p, fn, arg, ms = 6000) {
  const t0 = Date.now()
  while (Date.now() - t0 < ms) {
    if (await p.evaluate(fn, arg)) return true
    await sleep(100)
  }
  return false
}

/** Open a channel topic through its store, as a row click does. */
async function openTopic(p, id) {
  await p.evaluate((id) => {
    const pinia = document.querySelector('#__nuxt').__vue_app__.config.globalProperties.$pinia
    pinia._s.get('topic').openTopic(id)
  }, id)
  await until(p, (id) => {
    const h = document.querySelector('aside.topic [data-test=topic-heading]')
    return Boolean(h && h.textContent.trim().length > 0 && document.querySelector('aside.topic'))
  }, id)
  await sleep(400)
}

/** The pane's width and its title's fit. */
const measure = (p) => p.evaluate(() => {
  const aside = document.querySelector('aside.topic')
  const h = aside && aside.querySelector('[data-test=topic-heading]')
  return {
    paneW: aside ? Math.round(aside.getBoundingClientRect().width) : 0,
    title: h ? h.textContent.trim() : '',
    scrollW: h ? h.scrollWidth : -1,
    clientW: h ? h.clientWidth : -1,
    scrollH: h ? h.scrollHeight : -1,
    clientH: h ? h.clientHeight : -1,
    hover: h ? h.title : '',
  }
})

/** The title is whole: nothing cut below, and cut sideways only with the
 *  full title on hover (FR-011's ellipsis). */
const fits = (m) => m.clientW > 0 && m.scrollH <= m.clientH &&
  (m.scrollW <= m.clientW || (m.title.length > 0 && m.hover.includes(m.title)))

/** T011: the header row, the title's line count, every control's name. */
const header = (p) => p.evaluate(() => {
  const head = document.querySelector('aside.topic header')
  const h = head && head.querySelector('[data-test=topic-heading]')
  const shown = (el) => el.getClientRects().length > 0
  const name = (el) => (el.getAttribute('aria-label') || el.textContent || '').trim()
  const controls = head ? [...head.querySelectorAll('button, [role=radiogroup]')].filter(shown) : []
  const radios = head ? [...head.querySelectorAll('input[type=radio]')] : []
  const lineH = h ? parseFloat(getComputedStyle(h).lineHeight) : 0
  return {
    headerH: head ? Math.round(head.getBoundingClientRect().height) : 0,
    titleH: h ? Math.round(h.getBoundingClientRect().height) : 0,
    titleCut: h ? h.scrollHeight > h.clientHeight + 1 || h.scrollWidth > h.clientWidth + 1 : true,
    tagsH: (() => {
      const t = head && head.querySelector('[data-test=topic-head-tags]')
      return t && shown(t) ? Math.round(t.getBoundingClientRect().height) : 0
    })(),
    row2: (() => {
      const r = head && head.querySelector('.topic-head__row2')
      return r && h ? { h: Math.round(r.getBoundingClientRect().height), under: r.getBoundingClientRect().top >= h.getBoundingClientRect().bottom - 1 } : null
    })(),
    kids: head ? [...head.children].filter(shown).map((el) => `${el.className || el.tagName}:${Math.round(el.getBoundingClientRect().height)}`) : [],
    lines: h && lineH ? Math.round(h.querySelector('.topic-heading__text').getBoundingClientRect().height / lineH) : 0,
    controls: controls.length,
    unnamed: controls.filter((el) => !name(el)).map((el) => el.outerHTML.slice(0, 80)),
    radios: radios.length,
    unnamedRadios: radios.filter((r) => !(r.closest('label')?.textContent || '').trim()).length,
  }
})

/** Fresh shell at this viewport, with the given stored widths (null = none). */
async function load(p, base, w, h, stored) {
  await p.setViewport({ width: w, height: h })
  await p.goto(`${base}/channel/lobby`, { waitUntil: 'networkidle2' })
  await p.evaluate(({ key, stored }) => {
    if (stored) localStorage.setItem(key, JSON.stringify(stored))
    else localStorage.removeItem(key)
  }, { key: PANE_WIDTHS_KEY, stored })
  await p.reload({ waitUntil: 'networkidle2' })
  await p.waitForSelector('.spool-shell', { timeout: NAV_TIMEOUT })
  await sleep(1000)
}

const near = (a, b, tol = 3) => Math.abs(a - b) <= tol

/* the picker's themes (src/utils/theme.mjs THEMES) */
const THEMES = ['dark', 'light', 'light-violet', 'light-green', 'light-yellow', 'light-orange', 'light-red']

/** SPL-9150: where +T sits against the open topic's title. */
const plusT = (p) => p.evaluate(() => {
  const head = document.querySelector('aside.topic header')
  const t = head && head.querySelector('[data-test=topic-heading]')
  const b = head && head.querySelector('[data-testid=topic-tag-add-btn]')
  if (!t || !b) return { found: false }
  const tr = t.getBoundingClientRect()
  const br = b.getBoundingClientRect()
  const close = [...document.querySelectorAll('aside.topic [data-test=topic-pane-close], aside.topic [data-testid=mobile-back]')].find((el) => el.getClientRects().length > 0)
  const cr = close ? close.getBoundingClientRect() : null
  return {
    found: true,
    sameLine: br.top < tr.bottom && br.bottom > tr.top,
    after: Math.round(br.left - tr.right),
    border: getComputedStyle(t).borderInlineEndWidth,
    inGroup: Boolean(t.closest('.topic-head__title-group')?.contains(b)),
    noHScroll: document.documentElement.scrollWidth <= window.innerWidth,
    closeOn: Boolean(cr && cr.left >= 0 && cr.right <= window.innerWidth && cr.width > 0),
  }
})

/** SPL-9150: the title's computed text and band colours in one theme, and their WCAG ratio. */
const titleContrast = (p, theme) => p.evaluate((theme) => {
  document.documentElement.setAttribute('data-theme', theme)
  const t = document.querySelector('aside.topic [data-test=topic-heading]')
  const cs = getComputedStyle(t)
  const rgb = (v) => (v.match(/[\d.]+/g) || []).slice(0, 3).map(Number)
  const lum = ([r, g, b]) => [r, g, b].map((c) => c / 255).map((c) => (c <= 0.03928 ? c / 12.92 : ((c + 0.055) / 1.055) ** 2.4)).reduce((a, c, i) => a + c * [0.2126, 0.7152, 0.0722][i], 0)
  const [hi, lo] = [lum(rgb(cs.color)), lum(rgb(cs.backgroundColor))].sort((a, b) => b - a)
  return { theme, color: cs.color, background: cs.backgroundColor, ratio: Math.round(((hi + 0.05) / (lo + 0.05)) * 100) / 100 }
}, theme)

const srv = await startServer()
const browser = await launch()
try {
  const p = await browser.newPage()
  const errors = []
  p.on('pageerror', (e) => errors.push(String(e).slice(0, 200)))
  p.setDefaultNavigationTimeout(NAV_TIMEOUT)

  /* ---- 1 + 2. 1440, nothing stored ------------------------------------- */
  await load(p, srv.base, 1440, 900, null)
  for (const id of ROOTS) {
    await openTopic(p, id)
    const m = await measure(p)
    ok(`1 1440: ${id.slice(0, 8)} opens at the proportional default (~470, not 380)`, near(m.paneW, 470), m)
    ok(`2 1440: ${id.slice(0, 8)} title is whole (one line, full title on hover)`, fits(m), m)
    await shot(p, `1-1440-${id.slice(0, 8)}`)
  }

  /* ---- 3. 1920 follows the window --------------------------------------- */
  await load(p, srv.base, 1920, 1080, null)
  await openTopic(p, ROOTS[0])
  const wide = await measure(p)
  ok('3 1920: the default is ~662', near(wide.paneW, 662), wide)
  ok('3 1920: the title is whole (one line, full title on hover)', fits(wide), wide)
  await shot(p, '3-1920')

  /* ---- 4. a stored (dragged) width wins --------------------------------- */
  await load(p, srv.base, 1440, 900, { sidebar: 260, topic: 400 })
  await openTopic(p, ROOTS[0])
  const kept = await measure(p)
  ok('4 1440: a stored topic width of 400 wins over the default', near(kept.paneW, 400), kept)
  await shot(p, '4-stored')

  /* ---- 5. T011 (SPL-5349): the whole title, one control row under it ----- */
  await load(p, srv.base, 1440, 900, null)
  for (const id of ROOTS) {
    await openTopic(p, id)
    const hd = await header(p)
    /* row 1 (the 32 px X or the title) + 4 px row gap + row 2 (18 px) + 2 x 7 px padding + 1 px border,
       and spec 196 row T6's tag row (row 3, 26 px) with its 4 px gap when the topic shows it */
    const most = Math.max(32, hd.titleH) + 4 + 18 + 14 + 1 + (hd.tagsH ? 4 + 26 : 0)
    ok(`5 1440: ${id.slice(0, 8)} the title is whole and row 2 (18 px) is under it; header <= ${most} px (T011, SPL-5349)`,
      hd.headerH > 0 && hd.headerH <= most + 1 && !hd.titleCut && hd.row2?.h === 18 && hd.row2?.under, hd)
    ok(`5 1440: ${id.slice(0, 8)} every header control has an accessible name (T011)`, hd.controls >= 2 && hd.unnamed.length === 0 && hd.radios > 0 && hd.unnamedRadios === 0, hd)
  }
  await shot(p, '5-header')

  /* ---- 6. SPL-9150: +T right after the title; the title band per theme -- */
  for (const [w, h] of [[1440, 900], [390, 844]]) {
    await load(p, srv.base, w, h, null)
    await openTopic(p, ROOTS[0])
    await until(p, () => Boolean(document.querySelector('aside.topic [data-testid=topic-tag-add-btn]')))
    const g = await plusT(p)
    ok(`6 ${w}: +T is on the title's line, right after it, the title's 1 px end border between them`,
      g.found && g.sameLine && g.after >= 0 && g.after <= 12 && g.border === '1px' && g.inGroup, g)
    ok(`6 ${w}: no sideways scroll, the close X (Back on a phone) on screen`, g.noHScroll && g.closeOn, g)
    if (w === 1440) {
      for (const theme of THEMES) {
        const c = await titleContrast(p, theme)
        ok(`6 1440 ${theme}: the title's text on its band >= 4.5:1`, c.ratio >= 4.5, c)
        await shot(p, `6-title-${theme}`)
      }
    } else await shot(p, '6-phone')
  }

  const benign = (e) => /Failed to fetch dynamically imported module/.test(e)
  ok('no unexpected page errors', errors.filter((e) => !benign(e)).length === 0, errors)
} finally {
  await browser.close()
  await srv.stop()
}

const failed = results.filter((r) => !r.ok)
console.log(`\ntopic-pane-title-fits: ${results.length - failed.length}/${results.length} passed`)
process.exit(failed.length ? 1 : 0)
