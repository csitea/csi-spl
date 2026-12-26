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
//   6  SPL-9331 (owner HUM-10, t1 96cccb6b msgs 0850da09, 6ba395e8,
//      f7279fac): at 1440 and at 390 x 844 the prio label is under the title
//      and +T 0.5 cm (18.9 px) right of the dropdown (3 mm, 11.34 px, on the
//      phone: SPL-9683, owner msg 6d307d4f), no sideways scroll and
//      the close X on screen; the open tag editor takes a full-width line of
//      row 2; and in every theme the title has the unread badge's background
//      and text (contrast: tests/unit/theme-contrast.test.mjs)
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

const CM_HALF = 0.5 * 96 / 2.54

/** SPL-9331: where +T and the prio label sit against the open topic's title. */
const plusT = (p) => p.evaluate(() => {
  const head = document.querySelector('aside.topic header')
  const t = head && head.querySelector('[data-test=topic-heading]')
  const row = head && head.querySelector('[data-test=topic-head-row2]')
  const b = head && head.querySelector('[data-testid=topic-tag-add-btn]')
  const l = head && head.querySelector('[data-testid=topic-priority] label')
  const sel = head && head.querySelector('[data-testid=topic-priority-select]')
  if (!t || !row || !l || !sel) return { found: false }
  const tr = t.getBoundingClientRect()
  const rr = row.getBoundingClientRect()
  const br = b ? b.getBoundingClientRect() : null
  const lr = l.getBoundingClientRect()
  const bar = head.querySelector('[data-testid=topic-tags-bar]')?.getBoundingClientRect()
  const pad = parseFloat(getComputedStyle(row).paddingInlineStart)
  const close = [...document.querySelectorAll('aside.topic [data-test=topic-pane-close], aside.topic [data-testid=mobile-back]')].find((el) => el.getClientRects().length > 0)
  const cr = close ? close.getBoundingClientRect() : null
  const r1 = (v) => Math.round(v * 10) / 10
  return {
    found: true,
    plus: Boolean(br),
    below: br ? r1(br.top - tr.bottom) : null,
    gap: br ? r1(br.left - sel.getBoundingClientRect().right) : null,
    sameRow: br ? Math.abs((br.top + br.bottom) / 2 - (lr.top + lr.bottom) / 2) <= 4 : null,
    prioFromRow: r1(lr.left - rr.left - pad),
    bar: bar ? { under: bar.top >= Math.max(br.bottom, lr.bottom) - 1, w: r1(bar.width), rowW: r1(rr.width - 2 * pad), onScreen: bar.left >= 0 && bar.right <= window.innerWidth } : null,
    noHScroll: document.documentElement.scrollWidth <= window.innerWidth,
    closeOn: Boolean(cr && cr.left >= 0 && cr.right <= window.innerWidth && cr.width > 0),
  }
})

/** SPL-9331: the title's and a real unread badge's computed colours in one theme. */
const titleColours = (p, theme) => p.evaluate((theme) => {
  document.documentElement.setAttribute('data-theme', theme)
  const badge = document.createElement('span')
  badge.className = 'badge-unread'
  document.querySelector('.spool-shell').append(badge)
  const of = (e) => { const s = getComputedStyle(e); return { bg: s.backgroundColor, fg: s.color, shadow: s.boxShadow } }
  const out = { theme, title: of(document.querySelector('aside.topic [data-test=topic-heading]')), badge: of(badge) }
  badge.remove()
  return out
}, theme)

/** SPL-9331: one width: prio and +T under the title, the gap, the open editor, the colours. */
async function titleAndPlusT(p, base, w, h) {
  await load(p, base, w, h, null)
  await openTopic(p, ROOTS[0])
  await until(p, () => Boolean(document.querySelector('aside.topic [data-testid=topic-tag-add-btn]') && document.querySelector('aside.topic [data-testid=topic-priority]')))
  const g = await plusT(p)
  ok(`6 ${w}: +T is below the title${w > 820 ? ', the prio label first in row 2' : ''}`, g.found && g.plus && g.below >= 0 && (w <= 820 || Math.abs(g.prioFromRow) <= 1), g)
  const gap = w > 820 ? CM_HALF : 3 * 96 / 25.4
  ok(`6 ${w}: +T starts ${w > 820 ? '0.5 cm' : '3 mm'} (${gap.toFixed(2)} px, +-1) right of the priority, on its line`, g.sameRow && near(g.gap, gap, 1), g)
  ok(`6 ${w}: no sideways scroll, the close X (Back on a phone) on screen`, g.noHScroll && g.closeOn, g)
  for (const theme of THEMES) {
    const c = await titleColours(p, theme)
    ok(`6 ${w} ${theme}: the title has the unread badge's background and text colour, no shadow`, c.title.bg === c.badge.bg && c.title.fg === c.badge.fg && c.title.shadow === 'none', c)
    await shot(p, `6-${w}-${theme}`)
  }
  await p.click('aside.topic [data-testid=topic-tag-add-btn]')
  await until(p, () => Boolean(document.querySelector('aside.topic [data-testid=topic-tags-bar]')))
  const o = await plusT(p)
  ok(`6 ${w}: the open tag editor is a full-width line under +T and prio, nothing off the screen`,
    o.bar && o.bar.under && near(o.bar.w, o.bar.rowW, 1) && o.bar.onScreen && o.noHScroll && near(o.gap, gap, 1), o)
  await shot(p, `6-${w}-tags-open`)
}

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

  /* ---- 6. SPL-9331: the unread badge's colours; prio and +T under the title */
  for (const [w, h] of [[1440, 900], [390, 844]]) await titleAndPlusT(p, srv.base, w, h)

  const benign = (e) => /Failed to fetch dynamically imported module/.test(e)
  ok('no unexpected page errors', errors.filter((e) => !benign(e)).length === 0, errors)
} finally {
  await browser.close()
  await srv.stop()
}

const failed = results.filter((r) => !r.ok)
console.log(`\ntopic-pane-title-fits: ${results.length - failed.length}/${results.length} passed`)
process.exit(failed.length ? 1 : 0)
