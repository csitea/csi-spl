// SPL-5349 (owner HUM-10, t1 2fafde5c, option A of the mocks; was SPL-5288's
// 70%-smaller centred phone bar): "The prio should not be with a capital P
// but with a small p, and there should be a semicolon after it." "Show it,
// but for a quick, small, less-than-1-second on the right of the priority,
// and then it should fade." The bar sits on the topic header's second row,
// left, the same size as the card-size control (itself 30% lower, a little
// wider); the full title is row 1. Real browser, mock tenant:
//
//   phone 360, 390  the 1..5 bar is drawn 177 x 32 px (+-3%) - at least 1.5x
//                   the SPL-5288 height and 1.8x its width - as tall as the
//                   card-size control, left-aligned on row 2 under the title,
//                   the control at the row's right; the label "prio:" left
//                   of the bar; each value is tapped and saves, also 15 px
//                   above its drawn cell (the 44 px tall target the radio
//                   keeps); after a pick "✓ N" shows, never on the card-size
//                   control (R7 c-235 W1: at 360 it is drawn in the label's
//                   place), adds no height, and is gone by 1000 ms (also with
//                   reduced motion)
//   phone 320..390  the topic's dropdown (SPL-7386) is a 44 px tall tap target
//                   (SPL-7412) and drawn as tall as the card-size control
//   phone 320       the same, the cells narrower: row 2 stays one 44 px line
//   el, he 320/360  the longest labels ("προτερ:", RTL "עדיפות:"): row 2 one
//                   line, the bar never under the control, no sideways scroll
//   phone 390       the open note's bar has the same drawn size and saves
//   desktop 1440    bar 132 x 18 px, card-size control 80 x 18, both on row 2
//                   (bar left, control right), the full title on row 1
//
//   BASE_URL=<generated bundle> node tests/e2e/topic-priority-phone.test.mjs
//   SHOT_DIR=<dir> also writes topic-priority-phone-<width>.png
import { createRequire } from 'node:module'
import { pathToFileURL } from 'node:url'
import { startServer } from './lib/server.mjs'
import { CHROME_LAUNCH_ARGS } from './lib/viewport.mjs'

const LIVE = 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa'
const CLAIMS = { hum: 'HUM-1', email: 'member@example.com', name: 'FirstName LastName', t: 't1' }
const CHOOSER = '[data-test=topic-section] [data-testid=topic-priority]'
const SELECT = `${CHOOSER} select[data-testid=topic-priority-select]`
/* NotePriorityChooser stays a 1..5 radio bar (SPL-5349); TopicPriorityChooser is a dropdown (SPL-7386) */
const PHONE_NOTE = { w: 177, h: 32 }
const DESKTOP_CLIP = { w: 80, h: 18 }
const TOL = 0.03

const results = []
function check(name, pass, ev) {
  results.push({ name, ok: Boolean(pass) })
  console.log(`  ${pass ? 'OK  ' : 'FAIL'} ${name}${pass || ev === undefined ? '' : ' ' + JSON.stringify(ev)}`)
}

async function launch() {
  const require = createRequire(import.meta.url)
  const href = pathToFileURL(require.resolve('puppeteer-core')).href
  const mod = await import(href)
  const puppeteer = mod.default ?? mod
  return puppeteer.launch({
    executablePath: process.env.CHROME_PATH || '/usr/bin/google-chrome',
    headless: true,
    defaultViewport: null,
    args: CHROME_LAUNCH_ARGS,
  })
}

const sleep = (ms) => new Promise((r) => setTimeout(r, ms))
const NAV = Number(process.env.NAV_TIMEOUT ?? 90000)

async function openPage(browser, base, width, lang = '') {
  const p = await browser.newPage()
  const phone = width < 600
  await p.setViewport({ width, height: phone ? 844 : 900, isMobile: phone, hasTouch: phone })
  await p.evaluateOnNewDocument((claims) => {
    window.__errs = []
    window.addEventListener('error', (e) => window.__errs.push(String(e.message || '')))
    try { localStorage.setItem('spool.mock.session', JSON.stringify(claims)) } catch { /* about:blank */ }
  }, CLAIMS)
  await p.goto(`${base}/${lang ? lang + '/' : ''}`, { waitUntil: 'load', timeout: NAV })
  await p.waitForSelector('[data-testid=sidebar-rail]', { timeout: NAV })
  return p
}

async function openTopic(p, lang = '') {
  await p.evaluate(async (to) => {
    await document.querySelector('#__nuxt').__vue_app__.config.globalProperties.$router.push(to)
  }, `${lang ? '/' + lang : ''}/lobby?topic=${LIVE}`)
  await p.waitForSelector(SELECT, { timeout: 15000 })
  await sleep(400)
}

/* the priority control (dropdown on topic, radio bar on note), its row, label, +T and clip */
const shape = (sel) => {
  const c = document.querySelector(sel)
  if (!c) return null
  const R = (e) => { const r = e.getBoundingClientRect(); return { l: r.left, t: r.top, r: r.right, b: r.bottom, w: r.width, h: r.height } }
  const ctl = c.querySelector('select[data-testid=topic-priority-select]') || c.querySelector('[role=radiogroup]')
  const g = R(ctl)
  /* drawn box: a transparent border is a tap target, not drawn (SPL-7412) */
  const cs = getComputedStyle(ctl)
  const clear = (side) => cs[`border${side}Color`] === 'rgba(0, 0, 0, 0)' ? parseFloat(cs[`border${side}Width`]) : 0
  const drawn = { ...g, t: g.t + clear('Top'), b: g.b - clear('Bottom'), h: g.h - clear('Top') - clear('Bottom') }
  const row = R(c.closest('.topic-head__row2') || c.parentElement)
  const label = c.querySelector('[id$=-label]')
  const add = document.querySelector('[data-test=topic-section] [data-testid=topic-tag-add-btn]')
  const back = c.closest('.topic-head__row2')?.querySelector('[data-testid=mobile-back]')
  const clip = document.querySelector('[data-test=topic-section] [data-testid=card-clip-control]')
  const title = document.querySelector('[data-test=topic-section] [data-test=topic-heading]')
  const isSelect = ctl.tagName === 'SELECT'
  return {
    bar: g,
    drawn,
    isSelect,
    options: isSelect ? [...ctl.options].map((o) => o.value) : [],
    row,
    add: add ? R(add) : null,
    back: back ? R(back) : null,
    clip: clip ? R(clip) : null,
    title: title ? { ...R(title), cut: title.scrollWidth > title.clientWidth + 1 || title.scrollHeight > title.clientHeight + 1 } : null,
    head: (() => { const h = document.querySelector('[data-test=topic-section] > header'); return h ? R(h) : null })(),
    labelBox: label ? R(label) : null,
    label: label ? label.textContent.trim() : '',
    labelLeftOfBar: label ? R(label).r <= g.l + 1 : false,
    cells: isSelect ? [] : [...c.querySelectorAll('label')].map((e) => R(e)),
    radios: isSelect ? [] : [...c.querySelectorAll('input[type=radio]')].map((e) => R(e)),
    checkedValue: isSelect ? ctl.value : (c.querySelector('input[type=radio]:checked')?.value || ''),
  }
}

const near = (v, want) => Math.abs(v - want) <= want * TOL
/* two boxes share pixels (either text direction) */
const meets = (a, b) => Boolean(a && b) && a.l < b.r && b.l < a.r && a.t < b.b && b.t < a.b
const checked = (p, sel) => p.$eval(sel, (c) => {
  const s = c.querySelector('select[data-testid=topic-priority-select]')
  return s ? s.value : (c.querySelector('input[type=radio]:checked')?.value || '')
})

/* every point of the grid dx -4/0/+4, dy -21/-15/0/+15/+21 around each value's
   drawn centre that does NOT hit that value's radio: a round radio is
   hit-tested as an ellipse (R7 c-611, W1) */
function missedHits(sel) {
  const miss = []
  document.querySelectorAll(`${sel} label`).forEach((cell, i) => {
    const r = cell.getBoundingClientRect()
    for (const dx of [-4, 0, 4]) for (const dy of [-21, -15, 0, 15, 21]) {
      const hit = document.elementFromPoint(r.left + r.width / 2 + dx, r.top + r.height / 2 + dy)
      if (hit !== cell.querySelector('input[type=radio]')) miss.push(`${i + 1}@${dx},${dy}:${hit ? hit.tagName : 'none'}`)
    }
  })
  return miss
}

/* a finger on value n: the drawn cell's centre, moved dy px */
async function tapValue(p, sel, n, dy = 0) {
  const s = await p.evaluate(shape, sel)
  const c = s.cells[n - 1]
  await p.touchscreen.tap(c.l + c.w / 2, c.t + c.h / 2 + dy)
}

/* row 1 = title; row 2 = +T (when shown), prio label + dropdown, card-size control at the right */
function rowChecks(tag, s) {
  check(`${tag}: the title is shown whole (not cut)`, s.title && !s.title.cut, s.title)
  check(`${tag}: row 2 is under the title`, s.title && s.row.t >= s.title.b - 1, { row: s.row.t, titleBottom: s.title?.b })
  if (s.add) {
    check(`${tag}: +T sits right of the dropdown on row 2 (SPL-9331)`, s.add.l >= s.bar.r - 1 && Math.abs((s.add.t + s.add.b) / 2 - (s.bar.t + s.bar.b) / 2) <= 4, { add: s.add, label: s.labelBox, bar: s.bar })
  }
  /* SPL-9331 (owner HUM-10, t1 96cccb6b msg 12250a1a): on a phone Back stands in front of it;
     SPL-9683 (msg 6d307d4f): "The space between the prio label and the back button should be 4 mm" */
  const from = s.back ? s.back.r : s.row.l
  check(`${tag}: the prio label starts row 2, on a phone 4 mm after Back (+-1 px)`, s.labelBox && (s.back ? Math.abs(s.labelBox.l - from - 4 * 96 / 25.4) <= 1 : s.labelBox.l >= from - 1 && s.labelBox.l - from <= 12), { from, label: s.labelBox?.l })
  check(`${tag}: the card-size control ends row 2, right of the dropdown`, s.clip && s.clip.l > s.bar.r && s.row.r - s.clip.r <= 12, { clip: s.clip, row: s.row })
  check(`${tag}: the dropdown is drawn as tall as the card-size control (+-1 px), on one line`,
    s.clip && Math.abs(s.clip.h - s.drawn.h) <= 1 && Math.abs((s.clip.t + s.clip.b) / 2 - (s.drawn.t + s.drawn.b) / 2) <= 2, { drawn: s.drawn.h, clip: s.clip?.h })
}

/* "✓ N" right of the bar after a pick: no added height, gone by 1000 ms */
async function okChecks(p, tag, pick) {
  const OK = `${CHOOSER} [data-testid=topic-priority-ok]`
  for (const motion of ['no-preference', 'reduce']) {
    const t2 = `${tag} (${motion} motion)`
    await p.emulateMediaFeatures([{ name: 'prefers-reduced-motion', value: motion }])
    const before = await p.evaluate(shape, CHOOSER)
    const target = [1, 2, 3, 4, 5].find((n) => n !== Number(before.checkedValue))
    const t0 = Date.now()
    await pick(target)
    const seen = await p.waitForSelector(OK, { timeout: 900 }).then(() => true, () => false)
    const ok = seen ? await p.evaluate((sel, chooser) => {
      const o = document.querySelector(sel).getBoundingClientRect()
      const g = document.querySelector(`${chooser} select[data-testid=topic-priority-select]`).getBoundingClientRect()
      const h = document.querySelector('[data-test=topic-section] > header').getBoundingClientRect().height
      const c = document.querySelector('[data-test=topic-section] [data-testid=card-clip-control]')?.getBoundingClientRect()
      const B = (r) => r && { l: r.left, t: r.top, r: r.right, b: r.bottom }
      return { okBox: B(o), bar: B(g), clip: B(c), okMid: (o.top + o.bottom) / 2, barT: g.top, barB: g.bottom, headH: h, text: document.querySelector(sel).textContent }
    }, OK, CHOOSER) : null
    const at = Date.now() - t0
    check(`${t2}: after a pick a check shows on the bar's line (seen at ${at} ms)`, ok && ok.okMid >= ok.barT && ok.okMid <= ok.barB, ok)
    check(`${t2}: the check is drawn on neither the bar nor the card-size control`, ok && !meets(ok.okBox, ok.bar) && !meets(ok.okBox, ok.clip), ok)
    check(`${t2}: the check adds no height to the header`, ok && Math.abs(ok.headH - before.head.h) <= 0.5, { before: before.head.h, after: ok?.headH })
    const wait = 1000 - (Date.now() - t0)
    if (wait > 0) await sleep(wait)
    const gone = await p.evaluate((sel) => {
      const o = document.querySelector(sel)
      return !o || Number(getComputedStyle(o).opacity) === 0 || o.getBoundingClientRect().width === 0
    }, OK)
    check(`${t2}: the check is gone by 1000 ms after the pick`, gone, { elapsed: Date.now() - t0 })
    const sr = await p.$eval(`${CHOOSER} [role=status]`, (e) => e.textContent.trim())
    check(`${t2}: screen readers still hear the whole sentence`, /^Priority set to \d\.$/.test(sr), sr)
  }
  await p.emulateMediaFeatures([{ name: 'prefers-reduced-motion', value: 'no-preference' }])
}

async function phoneTopic(browser, base, width) {
  const tag = `phone ${width}`
  const p = await openPage(browser, base, width)
  await openTopic(p)
  const s = await p.evaluate(shape, CHOOSER)
  check(`${tag}: prio is a <select> dropdown with options 1..5 (SPL-7386)`, s.isSelect && s.options.join() === '1,2,3,4,5', s)
  check(`${tag}: row 2 is one 44 px line`, s.row.h <= 44.5, s.row)
  console.log(`  INFO ${tag}: dropdown box ${s.bar.w.toFixed(1)} x ${s.bar.h.toFixed(1)} px (drawn ${s.drawn.h.toFixed(1)}), card-size control ${s.clip?.h.toFixed(1)} px tall`)
  check(`${tag}: the dropdown is a 44 px tall tap target (SPL-7412)`, s.bar.h >= 44, s.bar)
  const hits = await p.$eval(SELECT, (el) => {
    const r = el.getBoundingClientRect()
    return [-20, 0, 20].map((dy) => document.elementFromPoint(r.left + r.width / 2, (r.top + r.bottom) / 2 + dy) === el)
  })
  check(`${tag}: a tap 20 px above or below the dropdown's centre hits it`, hits.every(Boolean), hits)
  rowChecks(tag, s)
  check(`${tag}: the label reads "prio:", left of the dropdown`, s.label === 'prio:' && s.labelLeftOfBar, { label: s.label, left: s.labelLeftOfBar })
  const font = await p.$eval(SELECT, (el) => [getComputedStyle(el).fontSize, getComputedStyle(document.documentElement).fontSize])
  check(`${tag}: the dropdown font is 1rem and >= 16 px (no iOS zoom)`, font[0] === font[1] && parseFloat(font[0]) >= 16, font)
  if (process.env.SHOT_DIR) await p.screenshot({ path: `${process.env.SHOT_DIR}/topic-priority-phone-${width}-before.png`, clip: { x: 0, y: 0, width, height: 360 } })
  await okChecks(p, tag, (n) => p.select(SELECT, String(n)))
  for (const n of [1, 4, 5, 3]) {
    await p.select(SELECT, String(n))
    const ok = await p.waitForFunction((sel, n) => {
      const el = document.querySelector(sel)
      return el?.getAttribute('data-priority') === String(n) && new RegExp(`Priority set to ${n}\\.`).test(el.textContent || '')
    }, { timeout: 8000 }, CHOOSER, n).then(() => true, () => false)
    check(`${tag}: picking ${n} selects it and saves`, ok && (await checked(p, CHOOSER)) === String(n), await checked(p, CHOOSER))
  }
  check(`${tag}: no sideways scroll`, await p.evaluate(() => document.documentElement.scrollWidth <= window.innerWidth + 1))
  if (process.env.SHOT_DIR) await p.screenshot({ path: `${process.env.SHOT_DIR}/topic-priority-phone-${width}.png` })
  const errs = (await p.evaluate(() => window.__errs || [])).filter((e) => !/dynamically imported module/.test(e))
  check(`${tag}: no window error`, errs.length === 0, { errs })
  await p.close()
}

/* the longest labels, both text directions: row 2 stays one line */
async function phoneLocale(browser, base, width, lang) {
  const tag = `phone ${width} ${lang}`
  const p = await openPage(browser, base, width, lang)
  await openTopic(p, lang)
  const s = await p.evaluate(shape, CHOOSER)
  check(`${tag}: row 2 is one 44 px line`, s.row.h <= 44.5, { row: s.row, label: s.label })
  check(`${tag}: the bar is beside the card-size control, not on it`, s.clip && !meets(s.bar, s.clip) && Math.abs((s.clip.t + s.clip.b) / 2 - (s.bar.t + s.bar.b) / 2) <= 2, { bar: s.bar, clip: s.clip })
  check(`${tag}: no sideways scroll`, await p.evaluate(() => document.documentElement.scrollWidth <= window.innerWidth + 1))
  await p.close()
}

async function phoneNote(browser, base, width) {
  const tag = `phone ${width} note`
  const sel = '[data-test=note-priority]'
  const p = await openPage(browser, base, width)
  await p.goto(`${base}/notes?note=mock-note-1`, { waitUntil: 'networkidle2', timeout: NAV })
  await p.waitForSelector(`${sel} input[type=radio]`, { timeout: 15000 })
  await sleep(400)
  const s = await p.evaluate(shape, sel)
  const ev = { w: s.bar.w, h: s.bar.h, want: PHONE_NOTE }
  check(`${tag}: the note bar is drawn ${PHONE_NOTE.w} x ${PHONE_NOTE.h} px (+-3%)`, near(s.bar.w, PHONE_NOTE.w) && near(s.bar.h, PHONE_NOTE.h), ev)
  check(`${tag}: each value's radio is a 44 px tall target`, s.radios.every((r) => r.h >= 44), s.radios.map((r) => r.h))
  const missN = await p.evaluate(missedHits, sel)
  check(`${tag}: each value is hit at dx +-4, dy +-21 around its centre`, missN.length === 0, missN)
  const before = await checked(p, sel)
  const n = before === '2' ? 4 : 2
  await tapValue(p, sel, n)
  const ok = await p.waitForFunction((sel, n) => document.querySelector(sel)?.getAttribute('data-priority') === String(n), { timeout: 8000 }, sel, n).then(() => true, () => false)
  check(`${tag}: a tap on ${n} checks it and saves`, ok, await checked(p, sel))
  if (process.env.SHOT_DIR) await p.screenshot({ path: `${process.env.SHOT_DIR}/note-priority-phone-${width}.png` })
  await p.close()
}

async function desktop(browser, base, width) {
  const tag = `desktop ${width}`
  const p = await openPage(browser, base, width)
  await openTopic(p)
  const s = await p.evaluate(shape, CHOOSER)
  check(`${tag}: prio is a <select> dropdown (18 px tall, options 1..5)`, s.isSelect && s.options.join() === '1,2,3,4,5' && near(s.bar.h, DESKTOP_CLIP.h), { isSelect: s.isSelect, options: s.options, h: s.bar.h })
  check(`${tag}: the card-size control is ${DESKTOP_CLIP.w} x ${DESKTOP_CLIP.h} px (+-3%)`, s.clip && near(s.clip.w, DESKTOP_CLIP.w) && near(s.clip.h, DESKTOP_CLIP.h), s.clip)
  rowChecks(tag, s)
  check(`${tag}: the label reads "prio:"`, s.label === 'prio:', s.label)
  await okChecks(p, tag, (n) => p.select(SELECT, String(n)))
  await p.close()
}

const server = await startServer()
const browser = await launch()
let code = 0
try {
  for (const w of [320, 360, 390]) await phoneTopic(browser, server.base, w)
  for (const lang of ['el', 'he']) for (const w of [320, 360]) await phoneLocale(browser, server.base, w, lang)
  await phoneNote(browser, server.base, 390)
  await desktop(browser, server.base, 1440)
} catch (e) {
  console.error(e)
  code = 1
} finally {
  await browser.close()
  await server.stop()
}
const failed = results.filter((r) => !r.ok)
console.log(`\ntopic-priority-phone: ${results.length - failed.length}/${results.length} passed`)
if (failed.length || code) process.exit(1)
