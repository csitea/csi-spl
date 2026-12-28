// SPL-7320 (owner HUM-10, t1 2c9c1224 "mobile view", msgs e2a819c3,
// bb5adf55, 24f7aff9): on a phone the open topic's header is compact. "The
// title should be on top. The pause agent should be just the pause button,
// no text there. The text needs to be below the title, and the title and
// the text should not take more than 25% of the screen." The tag adder is
// "just a simple plus and a T, and not an English word, and a little bit
// smaller", "the same color and format as the" new-topic (+) button. Real
// browser, mock tenant, a #lobby topic of HUM-1's with a long opening (the
// title is its first 100 characters: 3 or 4 lines when whole):
//
//   phone 390x844, 360x780  the header is at most 25% of the viewport height
//                   (its own height: the app's top bars above it are 119 px,
//                   so its bottom cannot be); the title is alone on its
//                   row (row 2 and the tags under it), at most 2 lines,
//                   prio under it, +T 3 mm right of prio (SPL-9683); cut,
//                   a tap shows it whole, a second cuts it;
//                   a keyboard focuses it (a button, aria-expanded), Enter
//                   shows it whole and Space cuts it (R7 W1);
//                   Pause and Archive are on the band above the title
//                   (SPL-9331), no text, named "Pause agents" and "Archive";
//                   the tag adder reads "T"
//                   and keeps "Add tag" as its name; no sideways scroll
//   desktop 1440    the title at most 2 lines, the same toggle (SPL-9331), Pause agents, then Archive with its text, on the issues row (SPL-9685);
//                   in a channel (/channel/lobby) the tag adder has the
//                   round + button's (the docs page's, SPL-9801) fill, text colour,
//                   shadow and round ends, and is less tall than it
//
//   BASE_URL=<generated bundle> node tests/e2e/phone-topic-head-compact.test.mjs
//   SHOT_DIR=<dir> also writes phone-topic-head-compact-<width>.png
import { createRequire } from 'node:module'
import { pathToFileURL } from 'node:url'
import { join } from 'node:path'
import { startServer } from './lib/server.mjs'
import { CHROME_LAUNCH_ARGS } from './lib/viewport.mjs'

const LONG = 'c7c7c7c7-c7c7-4c7c-8c7c-c7c7c7c7c7c7'
const LONG_CARD = 'd7d7d7d7-d7d7-4d7d-8d7d-d7d7d7d7d7d7'
const TITLE = 'Comprehensive mobile workspace arrangement: moving priority dropdowns, compacting pause controls and keeping headers under one quarter of the phone viewport height'
const CLAIMS = { hum: 'HUM-1', email: 'member@example.com', name: 'FirstName LastName', t: 't1' }
const PANE = '[data-test=topic-section]'
const NAV = Number(process.env.NAV_TIMEOUT ?? 90000)
const sleep = (ms) => new Promise((r) => setTimeout(r, ms))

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

async function until(p, fn, ms = 8000, arg) {
  const t0 = Date.now()
  while (Date.now() - t0 < ms) {
    if (await p.evaluate(fn, arg).catch(() => false)) return true
    await sleep(150)
  }
  return false
}

/* the long-titled topic, signed in as its starter (so Pause is offered), open in the topic pane */
async function openLong(browser, base, width, height, path = `/lobby?topic=${LONG}`) {
  const p = await browser.newPage()
  const phone = width < 821
  await p.setViewport({ width, height, isMobile: phone, hasTouch: phone, deviceScaleFactor: 1 })
  const row = { msg_id: LONG_CARD, task_id: LONG, ts: '2026-12-05T09:00:00Z', from: 'HUM-1', from_box: 'box-wui', to: '@channel', kind: 'note', body: TITLE, channel: 'lobby', is_parent: 1 }
  await p.evaluateOnNewDocument((claims, extra) => {
    window.__errs = []
    window.addEventListener('error', (e) => window.__errs.push(String(e.message || '')))
    try {
      localStorage.setItem('spool.mock.session', JSON.stringify(claims))
      for (const k of ['spool.mock.archive_policy', 'spool.mock.role', 'spool.mock.paused-topics', 'spool.mock.pause-fault']) localStorage.removeItem(k)
      localStorage.setItem('spool.mock.extra-messages', extra)
    } catch { /* about:blank */ }
  }, CLAIMS, JSON.stringify([row]))
  await p.goto(`${base}/`, { waitUntil: 'load', timeout: NAV })
  await p.waitForSelector('[data-testid=sidebar-rail]', { timeout: NAV })
  await p.evaluate(async (to) => {
    await document.querySelector('#__nuxt').__vue_app__.config.globalProperties.$router.push(to)
  }, path)
  await p.waitForSelector(`${PANE} [data-test=topic-head-row2]`, { timeout: 15000 })
  await until(p, (t) => (document.querySelector('[data-test=topic-section] [data-test=topic-heading] .topic-heading__text')?.textContent || '').startsWith(t), 15000, TITLE.slice(0, 60))
  await until(p, (pause) => Boolean((!pause || (document.querySelector('[data-test=topic-section] [data-testid=topic-archive-btn]') && (window.innerWidth > 820 || document.querySelector('[data-test=topic-section] [data-testid=topic-pause-btn]'))))
    && document.querySelector('[data-test=topic-section] [data-testid=topic-tag-add-btn]')?.getAttribute('aria-label') === 'Add tag'
    && document.querySelector('[data-test=topic-section] [data-testid=card-clip-control]')), 15000, !path.startsWith('/channel/'))
  await sleep(300)
  return p
}

/* page-side: the header's parts, their boxes and the facts the checks read */
const read = () => {
  const R = (el) => {
    if (!el) return null
    const r = el.getBoundingClientRect()
    return { l: r.left, t: r.top, r: r.right, b: r.bottom, w: r.width, h: r.height }
  }
  const pane = document.querySelector('[data-test=topic-section]')
  const head = pane.querySelector(':scope > header')
  const title = head.querySelector('[data-test=topic-heading]')
  /* SPL-9331: on a phone Archive and Pause are on the band above the title */
  const btn = head.querySelector('[data-testid=topic-archive-btn]')
  const pauseBtn = head.querySelector('[data-testid=topic-pause-btn]')
  const add = head.querySelector('[data-testid=topic-tag-add-btn]')
  const prioLabel = head.querySelector('[data-testid=topic-priority] [id$=-label]')
  const prioSelect = head.querySelector('[data-testid=topic-priority-select]')
  const clip = head.querySelector('[data-testid=card-clip-control]')
  const ts = getComputedStyle(title)
  const visibleText = (el) => (el ? el.innerText.replace(/\s+/g, ' ').trim() : '')
  const cs = (el) => {
    const s = getComputedStyle(el)
    return { bg: s.backgroundColor, color: s.color, shadow: s.boxShadow, radius: s.borderRadius, border: s.borderTopStyle }
  }
  return {
    vh: window.innerHeight,
    head: R(head),
    title: R(title),
    bar: R(head.querySelector('.topic-head__bar')),
    titleCut: title.scrollHeight > title.clientHeight + 1,
    titleLines: Math.round((title.clientHeight - parseFloat(ts.paddingTop) - parseFloat(ts.paddingBottom)) / parseFloat(ts.lineHeight)),
    row2: R(head.querySelector('[data-test=topic-head-row2]')),
    tags: R(head.querySelector('[data-testid=topic-tags-bar]')),
    prioLabel: R(prioLabel),
    prioSelect: R(prioSelect),
    clip: R(clip),
    pause: R(btn),
    pauseText: visibleText(btn),
    pauseName: btn ? btn.getAttribute('aria-label') || '' : '',
    pause2: R(pauseBtn),
    pause2Text: visibleText(pauseBtn),
    pause2Name: pauseBtn ? pauseBtn.getAttribute('aria-label') || '' : '',
    add: R(add),
    addText: visibleText(add),
    addName: add ? add.getAttribute('aria-label') || '' : '',
    addStyle: add ? cs(add) : null,
    scroll: document.documentElement.scrollWidth <= window.innerWidth + 1,
  }
}

async function shot(p, width) {
  if (!process.env.SHOT_DIR) return
  const path = join(process.env.SHOT_DIR, `phone-topic-head-compact-${width}.png`)
  await p.screenshot({ path })
  console.log(`SHOT ${path}`)
}

/* SPL-9331 (owner HUM-10, t1 96cccb6b msgs 6ba395e8, f7279fac): +T is under the title, on prio's line, 3 mm (11.34 px, +-1) right of it on a desktop too (SPL-9685);
   SPL-9683 (msg 6d307d4f): 3 mm (11.34 px) on a phone */
const plusUnderTitle = (s, gap) => Boolean(s.add && s.title && s.prioSelect) && s.add.t >= s.title.b - 1 && s.add.t >= s.row2.t - 1 && s.add.b <= s.row2.b + 1 && Math.abs(s.add.l - s.prioSelect.r - gap) <= 1

/* a tap or click, then the keyboard: whole, cut, whole, cut */
async function toggles(p, tag, hit) {
  const H = `${PANE} [data-test=topic-heading]`
  await hit()
  await sleep(300)
  const open = await p.evaluate(read)
  check(`${tag}: a tap or click on the title shows it whole`, !open.titleCut && open.titleLines > 2, { cut: open.titleCut, lines: open.titleLines })
  await hit()
  await sleep(300)
  const again = await p.evaluate(read)
  check(`${tag}: a second cuts it at 2 lines again`, again.titleCut && again.titleLines === 2, { cut: again.titleCut, lines: again.titleLines })
  /* R7 W1: a keyboard reaches the toggle: focusable, a button, Enter shows it whole, Space cuts it */
  await p.focus(H)
  const kb0 = await p.evaluate((sel) => { const e = document.querySelector(sel); return { focused: document.activeElement === e, role: e.getAttribute('role'), expanded: e.getAttribute('aria-expanded') } }, H)
  check(`${tag}: the cut title takes keyboard focus as a button, aria-expanded false`, kb0.focused && kb0.role === 'button' && kb0.expanded === 'false', kb0)
  await p.keyboard.press('Enter')
  await sleep(300)
  const kb1 = await p.evaluate(read)
  const ex1 = await p.$eval(H, (e) => e.getAttribute('aria-expanded'))
  check(`${tag}: Enter on the focused title shows it whole`, !kb1.titleCut && kb1.titleLines > 2 && ex1 === 'true', { cut: kb1.titleCut, lines: kb1.titleLines, expanded: ex1 })
  await p.keyboard.press('Space')
  await sleep(300)
  const kb2 = await p.evaluate(read)
  check(`${tag}: Space cuts it at 2 lines again`, kb2.titleCut && kb2.titleLines === 2, { cut: kb2.titleCut, lines: kb2.titleLines })
}

async function phone(browser, base, width, height) {
  const tag = `phone ${width}x${height}`
  const p = await openLong(browser, base, width, height)
  const s = await p.evaluate(read)
  console.log(`MEASURE ${tag} head=${JSON.stringify(s.head)} title=${JSON.stringify(s.title)} lines=${s.titleLines} pause=${JSON.stringify(s.pause)} add=${JSON.stringify(s.add)}`)
  await shot(p, width)
  check(`${tag}: the header is at most 25% of the screen height`, s.head && s.head.h <= 0.25 * s.vh + 0.5, { head: s.head, limit: 0.25 * s.vh })
  check(`${tag}: the title is on top, one control row under it, tags hidden by default (SPL-7386)`, s.row2.t >= s.title.b - 1 && !s.tags, { title: s.title, row2: s.row2, tags: s.tags })
  const sameRow = (a, b) => Boolean(a && b) && Math.abs((a.t + a.b) / 2 - (b.t + b.b) / 2) <= 4
  check(`${tag}: row 2 is ONE row left to right: prio label, prio dropdown, rows-per-view (SPL-7386)`,
    sameRow(s.prioSelect, s.clip) && s.prioLabel.r <= s.prioSelect.l + 1 && s.prioSelect.r <= s.clip.l + 1 && s.row2.r - s.clip.r <= 12,
    { prioLabel: s.prioLabel, prioSelect: s.prioSelect, clip: s.clip, row2: s.row2 })
  check(`${tag}: +T is under the title in row 2, 3 mm right of prio (SPL-9683)`, plusUnderTitle(s, 3 * 96 / 25.4), { add: s.add, prioSelect: s.prioSelect, title: s.title, row2: s.row2 })
  check(`${tag}: the title's bar takes the whole width, 1 mm from each edge (SPL-9331, SPL-9713)`, s.bar && Math.abs(s.bar.l - 96 / 25.4) <= 1 && Math.abs(width - s.bar.r - 96 / 25.4) <= 1, { bar: s.bar })
  check(`${tag}: the title is 2 lines, cut (SPL-9331)`, s.titleLines === 2 && s.titleCut, { cut: s.titleCut, lines: s.titleLines })
  check(`${tag}: Archive shows no text, its name stays "Archive" (SPL-7707)`, s.pause && s.pauseText === '' && s.pauseName === 'Archive', { text: s.pauseText, name: s.pauseName })
  check(`${tag}: Pause and Archive sit on the band above the title, Pause with no text, its name "Pause agents" (SPL-9331)`,
    s.pause && s.pause2 && sameRow(s.pause, s.pause2) && s.pause2.r <= s.pause.l && s.pause.b <= s.title.t + 1 && s.pause2Text === '' && s.pause2Name === 'Pause agents', { pause: s.pause, pause2: s.pause2, title: s.title, text: s.pause2Text, name: s.pause2Name })
  check(`${tag}: the tag adder reads "T", its name stays "Add tag"`, s.addText === 'T' && s.addName === 'Add tag', { text: s.addText, name: s.addName })
  check(`${tag}: no sideways scroll`, s.scroll)
  await toggles(p, tag, () => p.tap(`${PANE} [data-test=topic-heading] .topic-heading__text`))
  const errs = await p.evaluate(() => window.__errs || [])
  check(`${tag}: no window error`, errs.length === 0, errs)
  await p.close()
}

async function desktop(browser, base) {
  const tag = 'desktop 1440'
  const p = await openLong(browser, base, 1440, 900)
  const s = await p.evaluate(read)
  await shot(p, 1440)
  check(`${tag}: the title is at most 2 lines (SPL-9331)`, s.titleLines <= 2, { lines: s.titleLines })
  check(`${tag}: Archive keeps its text, Pause agents stands left of it, both above the title (SPL-9685)`, s.pauseText === 'Archive' && s.pause2 && s.pause2.r <= s.pause.l && s.pause.b <= s.title.t, { text: s.pauseText, pause2: s.pause2 })
  if (s.titleCut) await toggles(p, tag, () => p.click(`${PANE} [data-test=topic-heading] .topic-heading__text`))
  check(`${tag}: the tag adder reads "T", its name stays "Add tag"`, s.addText === 'T' && s.addName === 'Add tag', { text: s.addText, name: s.addName })
  const sameRowD = (a, b) => Boolean(a && b) && Math.abs((a.t + a.b) / 2 - (b.t + b.b) / 2) <= 4
  check(`${tag}: row 2 is ONE row left to right (prio label, prio dropdown, rows-per-view) and tags hidden by default (SPL-7386)`,
    !s.tags && sameRowD(s.prioSelect, s.clip) && s.prioLabel.r <= s.prioSelect.l + 1 && s.prioSelect.r <= s.clip.l + 1 && s.row2.r - s.clip.r <= 12,
    { tags: s.tags, prioLabel: s.prioLabel, prioSelect: s.prioSelect, clip: s.clip, row2: s.row2 })
  check(`${tag}: +T is under the title in row 2, 3 mm right of prio (SPL-9685)`, plusUnderTitle(s, 3 * 96 / 25.4), { add: s.add, title: s.title, prioLabel: s.prioLabel, row2: s.row2 })
  await p.close()
  const c = await openLong(browser, base, 1440, 900, `/channel/lobby?topic=${LONG}`)
  const cs = await c.evaluate(read)
  /* the docs page's +, the same component: a channel's has its title box's colours (SPL-9801) */
  await c.goto(`${base}/workspace/docs`, { waitUntil: 'load' })
  await c.waitForSelector('[data-test=ws-docs-new]', { visible: true, timeout: 15000 }).catch(() => null)
  const plus = await c.evaluate(() => {
    const e = document.querySelector('[data-test=ws-docs-new]')
    if (!e) return null
    const s = getComputedStyle(e)
    return { bg: s.backgroundColor, color: s.color, shadow: s.boxShadow, radius: s.borderRadius, border: s.borderTopStyle, h: e.getBoundingClientRect().height }
  })
  const a = cs.addStyle
  check(`${tag}: the tag adder has the round + button's fill, text colour and shadow`, plus && a && a.bg === plus.bg && a.color === plus.color && a.shadow === plus.shadow, { add: a, plus })
  check(`${tag}: the tag adder has round ends and no border, as the new-topic button`, a && parseFloat(a.radius) >= cs.add.h / 2 && a.border === 'none', { add: a, h: cs.add?.h })
  check(`${tag}: the tag adder is less tall than the new-topic button`, plus && cs.add && cs.add.h < plus.h, { add: cs.add?.h, plus: plus?.h })
  await c.close()
}

const server = await startServer()
const browser = await launch()
let code = 0
try {
  await phone(browser, server.base, 390, 844)
  await phone(browser, server.base, 360, 780)
  await desktop(browser, server.base)
} catch (e) {
  console.error(e)
  code = 1
} finally {
  await browser.close()
  await server.stop()
}
const failed = results.filter((r) => !r.ok)
console.log(`\nphone-topic-head-compact: ${results.length - failed.length}/${results.length} passed`)
if (failed.length || code) process.exit(1)
