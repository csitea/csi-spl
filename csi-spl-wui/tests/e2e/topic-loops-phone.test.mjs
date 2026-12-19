// Spec 182 "On a phone" (SPL-7622, SPL-7643; owner HUM-10, t1 6b17215e msgs
// 6b65f239 and 73e2b4d0: "it should be on the menu, as it is not that often
// used"). A topic's Discussion loops, set up from a phone, in Chrome on the
// mock tenant at 390 x 844 with touch (isMobile, hasTouch) and every action a
// real touch gesture (long-press / touchscreen tap):
//
//   1  long-pressing a topic card opens its sheet with Discussion loops…
//      (a >= 44 px target), and the open topic header shows NO loops button
//      (in both the channel's topic pane and /t/<id>)
//   2  tapping Discussion loops… opens the dialog as a full-screen sheet (390 x 844)
//   3  Add loop: the form fits 390 px (no x-scroll), one column of
//      triggers each >= 44 px high, the prompt takes 8000 characters;
//      Save is docked in view, and stays above the on-screen keyboard
//      (iOS: --kb-inset; Android: the page itself shrinks)
//   4  a loop is added, a second one too; the first's prompt is edited
//   5  the two are reordered by a touch drag of a grip
//   6  a loop is paused (and its button then says Resume)
//   7  Delete asks first: Cancel keeps the loop, Delete removes it
//   8  every row button and grip is a 44 px target
//   9  the desktop is unchanged: no header button at 1440 px, the card menu
//      still opens the dialog, and its Delete removes at once (no confirm)
//  10  a viewer who may not change loops (policy admins, a developer) sees
//      Discussion loops… disabled with its reason in the sheet (same gate as
//      desktop), tapping it opens nothing, and no header button exists
// R7 a-341: 3 also scrolls the sheet's last fields (daily_at, the work
// window) above the iOS keyboard and Save at 390 x 844 and 360 x 780; 7 also
// shows a refused delete's error in the confirm, cleared on the next ask.
//
// Run:
//   node tests/e2e/topic-loops-phone.test.mjs
//   BASE_URL=<generated bundle> OUT=<dir> node tests/e2e/topic-loops-phone.test.mjs
import { createRequire } from 'node:module'
import { pathToFileURL } from 'node:url'
import { mkdirSync } from 'node:fs'
import { startServer } from './lib/server.mjs'
import { CHROME_LAUNCH_ARGS } from './lib/viewport.mjs'

const NAV = Number(process.env.NAV_TIMEOUT ?? 90000)
const OUT = process.env.OUT || ''
const LIVE = 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa'
const LIVE_MSG = '11111111-1111-4111-8111-111111111111'
const CLAIMS = { hum: 'HUM-1', email: 'dev@example.com', name: 'FirstName LastName', t: 't1' }
const W = 390
const H = 844
const TAP = 44
const HEADER_BTN = '[data-test=topic-section] [data-testid=topic-loops-entry-btn]'
const MENU_LOOPS = '[data-testid=msg-menu] [data-testid=msg-menu-topic-loops]'
const DLG = '[data-testid=ui-dialog]'
if (OUT) mkdirSync(OUT, { recursive: true })

const results = []
const ok = (name, pass, ev) => {
  results.push({ name, ok: Boolean(pass) })
  console.log(`  ${pass ? 'OK  ' : 'FAIL'} ${name}${pass || ev === undefined ? '' : ' ' + JSON.stringify(ev)}`)
}
const sleep = (ms) => new Promise((r) => setTimeout(r, ms))
const near = (a, b, tol = 2) => Math.abs(a - b) <= tol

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
  if (OUT) await p.screenshot({ path: `${OUT}/topic-loops-phone-${name}.png` })
}

const rect = (p, sel) => p.evaluate((sel) => {
  const r = document.querySelector(sel)?.getBoundingClientRect()
  return r ? { left: r.left, top: r.top, right: r.right, bottom: r.bottom, width: r.width, height: r.height } : null
}, sel)
const text = (p, sel) => p.evaluate((sel) => document.querySelector(sel)?.textContent?.trim() ?? null, sel)
const xScroll = (p) => p.evaluate(() => document.documentElement.scrollWidth > window.innerWidth
  || [...document.querySelectorAll('[data-testid=ui-dialog-body]')].some((b) => b.scrollWidth > b.clientWidth + 1))
const prompts = (p) => p.evaluate(() => [...document.querySelectorAll('[data-testid=topic-loops-row-prompt]')].map((e) => e.textContent.trim()))

/** A finger on the element's centre (scrolled into view first). */
async function tap(p, sel, nth = 0) {
  const at = await p.evaluate((sel, nth) => {
    const e = document.querySelectorAll(sel)[nth]
    if (!e) return null
    e.scrollIntoView({ block: 'center' })
    const r = e.getBoundingClientRect()
    return { x: r.left + r.width / 2, y: r.top + r.height / 2 }
  }, sel, nth)
  if (!at) throw new Error(`tap: no ${sel}[${nth}]`)
  await sleep(120)
  const r = await p.evaluate((sel, nth) => {
    const b = document.querySelectorAll(sel)[nth].getBoundingClientRect()
    return { x: b.left + b.width / 2, y: b.top + b.height / 2 }
  }, sel, nth)
  await p.touchscreen.tap(r.x, r.y)
  await sleep(250)
}

/** Long-press a card's header (.msg-meta) to open its phone menu sheet. */
async function longPressCard(p, sel) {
  await p.waitForSelector(sel, { timeout: 15000 })
  await sleep(300)
  const pt = await p.evaluate((sel) => {
    const row = document.querySelector(sel)
    if (!row) return null
    row.scrollIntoView({ block: 'center' })
    const r = row.getBoundingClientRect()
    const meta = row.querySelector('.msg-meta')?.getBoundingClientRect()
    return { x: Math.round(r.left + r.width / 2), y: Math.round(meta ? meta.top + meta.height / 2 : r.top + Math.min(r.height / 2, 40)) }
  }, sel)
  if (!pt) throw new Error(`longPressCard: no ${sel}`)
  await p.touchscreen.touchStart(pt.x, pt.y)
  await sleep(750)
  await p.touchscreen.touchEnd()
  try {
    await p.waitForSelector('[data-testid=msg-menu] [role=menuitem]', { timeout: 6000 })
    await sleep(400) /* the sheet's slide-up animation */
    return true
  } catch {
    return false
  }
}

/** A touch drag from one point to another (CDP touch events, as a finger does). */
async function touchDrag(p, from, to, steps = 10) {
  const cdp = await p.createCDPSession()
  const pt = (x, y) => [{ x: Math.round(x), y: Math.round(y), id: 1 }]
  await cdp.send('Input.dispatchTouchEvent', { type: 'touchStart', touchPoints: pt(from.x, from.y) })
  for (let i = 1; i <= steps; i++) {
    await cdp.send('Input.dispatchTouchEvent', { type: 'touchMove', touchPoints: pt(from.x + ((to.x - from.x) * i) / steps, from.y + ((to.y - from.y) * i) / steps) })
    await sleep(30)
  }
  await cdp.send('Input.dispatchTouchEvent', { type: 'touchEnd', touchPoints: [] })
  await cdp.detach()
}

async function openPage(browser, width, height, phone, policy = 'everyone') {
  const p = await browser.newPage()
  const errors = []
  p.on('pageerror', (e) => errors.push(String(e).slice(0, 200)))
  await p.setViewport({ width, height, isMobile: phone, hasTouch: phone })
  await p.evaluateOnNewDocument((claims, policy) => {
    try {
      localStorage.setItem('spool.mock.session', JSON.stringify(claims))
      localStorage.setItem('spool.mock.archive_policy', policy)
      localStorage.setItem('spool.mock.role', 'developer')
    } catch { /* about:blank */ }
  }, CLAIMS, policy)
  await p.goto(`${srv.base}/`, { waitUntil: 'load', timeout: NAV })
  await p.waitForSelector('[data-testid=sidebar-rail]', { timeout: NAV })
  return { p, errors }
}

/** iOS keyboard (--kb-inset 320 px), the sheet scrolled to its end: the last fields and Save */
async function bottomFields(p) {
  await p.evaluate(() => document.documentElement.style.setProperty('--kb-inset', '320px'))
  await sleep(150)
  const r = await p.evaluate(() => {
    for (const b of document.querySelectorAll('[data-testid=ui-dialog-body]')) b.scrollTop = b.scrollHeight
    const at = (id) => {
      const e = document.querySelector(`[data-testid=${id}]`)?.getBoundingClientRect()
      return e ? { top: Math.round(e.top), bottom: Math.round(e.bottom) } : null
    }
    return { daily: at('topic-loops-daily-at'), from: at('topic-loops-window-from'), tz: at('topic-loops-window-tz'), save: at('topic-loops-save') }
  })
  await p.evaluate(() => document.documentElement.style.setProperty('--kb-inset', '0px'))
  return r
}

const push = (p, to) => p.evaluate(async (to) => {
  await document.querySelector('#__nuxt').__vue_app__.config.globalProperties.$router.push(to)
}, to)

/** The add / edit form: pick a trigger, write the prompt (replacing what is there), Save. */
async function fillAndSave(p, trigger, words) {
  await p.waitForSelector('[data-testid=topic-loops-form]', { timeout: 5000 })
  if (trigger) await tap(p, `[data-testid=topic-loops-trigger-${trigger}]`)
  await tap(p, '[data-testid=topic-loops-prompt]')
  await p.evaluate(() => { const e = document.querySelector('[data-testid=topic-loops-prompt]'); e.select() })
  await p.keyboard.press('Backspace')
  await p.type('[data-testid=topic-loops-prompt]', words)
  await tap(p, '[data-testid=topic-loops-save]')
  await p.waitForSelector('[data-testid=topic-loops-list]', { timeout: 5000 })
  await sleep(250)
}

const srv = await startServer()
const browser = await launch()
try {
  const { p, errors } = await openPage(browser, W, H, true)

  /* ---- 1. long-press a topic card -> Discussion loops… in the sheet ---- */
  await push(p, '/lobby')
  const cardSel = `.spool-main article.msg[data-msg-id="${LIVE_MSG}"]`
  const menuOpened = await longPressCard(p, cardSel)
  const entry = menuOpened ? await rect(p, MENU_LOOPS) : null
  const entryMeta = await p.evaluate((sel) => {
    const btn = document.querySelector(sel)
    return btn ? { text: btn.textContent?.trim() || '', disabled: btn.getAttribute('aria-disabled') } : null
  }, MENU_LOOPS)
  ok('1 long-pressing a topic card opens its sheet with Discussion loops…', Boolean(entry) && entryMeta?.text === 'Discussion loops…' && entryMeta.disabled !== 'true', { menuOpened, entry, entryMeta })
  ok('1 its target is at least 44 px high', entry && entry.height >= TAP - 0.5, entry)
  ok('1 no sideways scroll', !(await xScroll(p)))
  await shot(p, 'menu')

  /* ---- 2. a tap opens the full-screen sheet ---------------------------- */
  if (entry) await tap(p, MENU_LOOPS)
  let sheet = null
  try {
    await p.waitForSelector('[data-testid=topic-loops-add]:not([disabled])', { timeout: 8000 })
    sheet = await rect(p, DLG)
  } catch { /* not opened */ }
  ok('2 a tap opens Discussion loops as a full-screen sheet', sheet && near(sheet.width, W) && near(sheet.height, H) && near(sheet.left, 0) && near(sheet.top, 0), sheet)

  /* ---- 3. the add form at 390 px --------------------------------------- */
  if (sheet) {
    await tap(p, '[data-testid=topic-loops-add]')
    await p.waitForSelector('[data-testid=topic-loops-form]', { timeout: 5000 })
    await tap(p, '[data-testid=topic-loops-trigger-after_human_reply]')
    ok('3 the form has no sideways scroll at 390 px', !(await xScroll(p)))
    const trig = await p.evaluate(() => {
      const bs = [...document.querySelectorAll('button[role=radio][data-testid^=topic-loops-trigger-]')].map((b) => b.getBoundingClientRect())
      return { n: bs.length, minH: Math.min(...bs.map((r) => r.height)), lefts: new Set(bs.map((r) => Math.round(r.left))).size, maxR: Math.max(...bs.map((r) => r.right)) }
    })
    ok('3 twelve triggers in one column, each >= 44 px high, inside 390 px', trig.n === 12 && trig.lefts === 1 && trig.minH >= TAP - 0.5 && trig.maxR <= W, trig)
    const maxLen = await p.evaluate(() => document.querySelector('[data-testid=topic-loops-prompt]')?.maxLength)
    ok('3 the prompt takes up to 8000 characters', maxLen === 8000, maxLen)
    await tap(p, '[data-testid=topic-loops-prompt]')
    const save = await rect(p, '[data-testid=topic-loops-save]')
    ok('3 Save is in view with the prompt focused, a 44 px target', save && save.bottom <= H && save.top >= 0 && save.height >= TAP - 0.5, save)
    /* iOS: the keyboard covers the page's bottom and --kb-inset is its height */
    await p.evaluate(() => document.documentElement.style.setProperty('--kb-inset', '320px'))
    await sleep(150)
    const kb = await rect(p, '[data-testid=topic-loops-save]')
    ok('3 iOS keyboard (--kb-inset 320 px): Save sits above it', kb && kb.bottom <= H - 320 + 1 && kb.top >= 0, kb)
    /* R7 a-341 W1: the last fields (daily_at, the work window) scroll above
       the keyboard and the docked Save, at 390 x 844 and at 360 x 780 */
    await tap(p, '[data-testid=topic-loops-trigger-every_n_minutes]')
    await tap(p, '[data-testid=topic-loops-window-on]')
    for (const [w, h] of [[W, H], [360, 780]]) {
      await p.setViewport({ width: w, height: h, isMobile: true, hasTouch: true })
      await sleep(400)
      const low = await bottomFields(p)
      ok(`3 iOS keyboard at ${w} x ${h}: scrolled down, daily_at and the work window sit above Save`,
        low && low.save && ['daily', 'from', 'tz'].every((k) => low[k] && low[k].bottom <= low.save.top + 1 && low[k].bottom <= h - 320 + 1), low)
    }
    await p.setViewport({ width: W, height: H, isMobile: true, hasTouch: true })
    await sleep(400)
    await tap(p, '[data-testid=topic-loops-window-on]')
    await tap(p, '[data-testid=topic-loops-trigger-after_human_reply]')
    await p.evaluate(() => document.documentElement.style.setProperty('--kb-inset', '0px'))
    /* Android: the page itself ends at the keyboard (resizes-content) */
    await p.setViewport({ width: W, height: 480, isMobile: true, hasTouch: true })
    await sleep(400)
    const an = await rect(p, '[data-testid=topic-loops-save]')
    ok('3 Android keyboard (page 480 px high): Save stays in view', an && an.bottom <= 480 + 1 && an.top >= 0, an)
    await shot(p, 'form-keyboard')
    await p.setViewport({ width: W, height: H, isMobile: true, hasTouch: true })
    await sleep(400)
    await shot(p, 'form')

    /* ---- 4. add two, edit the first's prompt ---------------------------- */
    await fillAndSave(p, '', 'first loop')
    ok('4 the first loop is added', (await prompts(p)).join('|') === 'first loop', await prompts(p))
    await tap(p, '[data-testid=topic-loops-add]')
    await fillAndSave(p, 'blocker_posted', 'second loop')
    ok('4 a second loop is added under it', (await prompts(p)).join('|') === 'first loop|second loop', await prompts(p))
    await tap(p, '[data-testid=topic-loops-edit]', 0)
    await fillAndSave(p, '', 'first loop, edited')
    ok('4 the first loop\'s prompt is edited', (await prompts(p)).join('|') === 'first loop, edited|second loop', await prompts(p))
    ok('4 the list has no sideways scroll', !(await xScroll(p)))
    await shot(p, 'list')

    /* ---- 8. 44 px targets on the rows ----------------------------------- */
    const targets = await p.evaluate(() => [...document.querySelectorAll('[data-testid=topic-loops-row] :is([data-testid=topic-loops-grip], .icon-btn)')]
      .map((b) => { const r = b.getBoundingClientRect(); return { id: b.dataset.testid, w: Math.round(r.width), h: Math.round(r.height) } }))
    /* spec 182 v0.19 (SPL-8580): each row also has its prompt's maximize button, 5 targets a row */
    ok('8 every grip, Maximize, Edit, Pause and Delete is >= 44 x 44 px', targets.length === 10 && targets.every((t) => t.w >= TAP && t.h >= TAP), targets)

    /* ---- 5. reorder by a touch drag of the second grip ------------------ */
    const grips = await p.evaluate(() => [...document.querySelectorAll('[data-testid=topic-loops-grip]')].map((b) => { const r = b.getBoundingClientRect(); return { x: r.left + r.width / 2, y: r.top + r.height / 2 } }))
    await touchDrag(p, grips[1], { x: grips[1].x, y: grips[0].y - 20 })
    await sleep(500)
    ok('5 a touch drag of the second grip above the first swaps them', (await prompts(p)).join('|') === 'second loop|first loop, edited', await prompts(p))

    /* ---- 6. pause ------------------------------------------------------- */
    await tap(p, '[data-testid=topic-loops-pause]', 0)
    await sleep(300)
    const st = await p.evaluate(() => {
      const row = document.querySelector('[data-testid=topic-loops-row]')
      return { state: row?.dataset.state, label: row?.querySelector('[data-testid=topic-loops-pause]')?.getAttribute('aria-label') }
    })
    ok('6 a tap on Pause pauses the loop; its button says Resume', st.state === 'paused' && st.label === 'Resume', st)

    /* ---- 7. delete asks first ------------------------------------------- */
    await tap(p, '[data-testid=topic-loops-delete]', 0)
    let asked = false
    try {
      await p.waitForSelector('[data-testid=topic-loops-delete-confirm-confirm]', { timeout: 4000 })
      asked = true
    } catch { /* deleted at once */ }
    ok('7 Delete asks first on a phone', asked && (await prompts(p)).length === 2, { asked, rows: await prompts(p) })
    if (asked) {
      await shot(p, 'confirm')
      /* R7 a-341 W2: a refused delete says why in the confirm; Cancel clears it */
      await p.evaluate(() => localStorage.setItem('spool.mock.loops-fault', JSON.stringify('not_allowed')))
      await tap(p, '[data-testid=topic-loops-delete-confirm-confirm]')
      await sleep(400)
      const refused = await text(p, '[data-testid=topic-loops-delete-confirm-error]')
      await p.evaluate(() => localStorage.removeItem('spool.mock.loops-fault'))
      ok('7 a refused delete shows its error in the confirm and keeps the loop',
        Boolean(refused) && !refused.includes('feed.') && (await prompts(p)).length === 2, { refused, rows: await prompts(p) })
      await tap(p, '[data-testid=topic-loops-delete-confirm-cancel]')
      await sleep(300)
      ok('7 Cancel keeps the loop and the sheet', (await prompts(p)).length === 2 && Boolean(await rect(p, '[data-testid=topic-loops-list]')), await prompts(p))
      await tap(p, '[data-testid=topic-loops-delete]', 0)
      await p.waitForSelector('[data-testid=topic-loops-delete-confirm-confirm]', { timeout: 4000 })
      ok('7 asked again, the confirm carries no stale error', (await p.$('[data-testid=topic-loops-delete-confirm-error]')) === null
        && (await p.$('[data-testid=topic-loops-error]')) === null)
      await tap(p, '[data-testid=topic-loops-delete-confirm-confirm]')
      await sleep(600)
      ok('7 Delete removes that loop', (await prompts(p)).join('|') === 'first loop, edited', await prompts(p))
    }
    await tap(p, '[data-testid=ui-dialog-back]')
    await sleep(300)
  }

  /* ---- 1b. open topic headers show NO loops button; /t/<id> card sheet opens it ---- */
  await push(p, `/lobby?topic=${LIVE}`)
  await p.waitForSelector('[data-test=topic-section] [data-test=topic-head-row2]', { timeout: 15000 })
  await sleep(600)
  ok('1b open topic header (LiveTopicPane) shows no loops button', (await p.$(HEADER_BTN)) === null)

  await push(p, `/t/${LIVE}`)
  await p.waitForSelector('[data-test=topic-section] [data-test=topic-head-row2]', { timeout: 15000 })
  await sleep(600)
  ok('1b open topic header (/t/<id> TopicPane) shows no loops button', (await p.$(HEADER_BTN)) === null)

  const paneCard = `[data-test=topic-root] article.msg[data-msg-id="${LIVE_MSG}"]`
  const t2Menu = await longPressCard(p, paneCard)
  const t2 = t2Menu ? await rect(p, MENU_LOOPS) : null
  ok('1b /t/<id> opening card long-press sheet offers Discussion loops…', Boolean(t2) && t2.height >= TAP - 0.5, t2)
  if (t2) {
    await tap(p, MENU_LOOPS)
    let rows = null
    try {
      await p.waitForSelector('[data-testid=topic-loops-row]', { timeout: 8000 })
      rows = await prompts(p)
    } catch { /* none */ }
    ok('1b it opens the same topic\'s loops', rows && rows.join('|') === 'first loop, edited', rows)
    await tap(p, '[data-testid=ui-dialog-back]')
    await sleep(300)
  }
  const benign = (e) => /Failed to fetch dynamically imported module/.test(e)
  ok('phone: no unexpected page errors', errors.filter((e) => !benign(e)).length === 0, errors)
  await p.close()

  /* ---- 10. permission gate parity: archive policy admins, developer ->
     Discussion loops… is disabled with its reason in the sheet, opens nothing ---- */
  const no = await openPage(browser, W, H, true, 'admins')
  await push(no.p, '/lobby')
  const noMenu = await longPressCard(no.p, `.spool-main article.msg[data-msg-id="${LIVE_MSG}"]`)
  const locked = noMenu ? await no.p.evaluate((sel) => {
    const btn = document.querySelector(sel)
    return btn ? { disabled: btn.getAttribute('aria-disabled'), why: btn.querySelector('[data-testid=msg-menu-why]')?.textContent?.trim() || '' } : null
  }, MENU_LOOPS) : null
  ok('10 a phone viewer without the right sees Discussion loops… disabled with its reason',
    Boolean(locked) && locked.disabled === 'true' && Boolean(locked.why), { noMenu, locked })
  if (locked) {
    await tap(no.p, MENU_LOOPS)
    await sleep(400)
    ok('10 tapping the disabled item does not open the loops sheet', (await no.p.$(DLG)) === null)
  }
  await no.p.close()

  /* ---- 9. the desktop is unchanged ------------------------------------ */
  const d = await openPage(browser, 1440, 900, false)
  await push(d.p, `/lobby?topic=${LIVE}`)
  await d.p.waitForSelector('[data-test=topic-section] [data-test=topic-head-row2]', { timeout: 15000 })
  await sleep(800)
  ok('9 1440 px: no header loops button', (await d.p.$(HEADER_BTN)) === null)
  let opened = false
  for (let i = 0; i < 3 && !opened; i++) {
    await d.p.evaluate(() => document.querySelector('[data-test=topic-section] article.msg [data-testid=msg-menu-btn]')?.click())
    await sleep(300)
    await d.p.evaluate(() => document.querySelector('[data-testid=msg-menu-topic-loops]')?.click())
    try {
      await d.p.waitForSelector('[data-testid=topic-loops-add]:not([disabled])', { timeout: 5000 })
      opened = true
    } catch { /* the menu was not up yet */ }
  }
  ok('9 1440 px: the card menu still opens Discussion loops', opened)
  if (opened) {
    /* the mock keeps its loops per page: add one here, then delete it */
    for (const words of ['desk one', 'desk two']) {
      await d.p.click('[data-testid=topic-loops-add]')
      await d.p.waitForSelector('[data-testid=topic-loops-form]', { timeout: 5000 })
      await d.p.click('[data-testid=topic-loops-trigger-after_human_reply]')
      await d.p.type('[data-testid=topic-loops-prompt]', words)
      await d.p.click('[data-testid=topic-loops-save]')
      await d.p.waitForSelector('[data-testid=topic-loops-list]', { timeout: 5000 })
      await sleep(250)
    }
    const n0 = (await prompts(d.p)).length
    await d.p.click('[data-testid=topic-loops-delete]')
    await sleep(600)
    const confirm = await d.p.$('[data-testid=topic-loops-delete-confirm-confirm]')
    const after = await prompts(d.p)
    ok('9 1440 px: Delete removes at once, no confirm', n0 >= 2 && confirm === null && after.length === n0 - 1, { n0, confirm: Boolean(confirm), after })
    const wide = await rect(d.p, DLG)
    ok('9 1440 px: the dialog is still 70% wide', wide && near(wide.width, 1440 * 0.7), wide)
  }
  ok('desktop: no unexpected page errors', d.errors.filter((e) => !benign(e)).length === 0, d.errors)
} finally {
  await browser.close()
  await srv.stop()
}

const failed = results.filter((r) => !r.ok)
console.log(`\n${results.length - failed.length}/${results.length} checks passed`)
process.exit(failed.length ? 1 : 0)
