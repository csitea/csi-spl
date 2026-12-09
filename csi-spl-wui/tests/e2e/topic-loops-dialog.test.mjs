// Spec 182 v0.11 (HUM-10, t1 6e8c1cdb; SPL-6580..6589, 6592, 6593): the
// Discussion loops dialog after the owner's changes, in Chrome on the mock.
//
//   1  1440 px: the dialog is 70% of the viewport wide and its top is 10%
//      down the screen (changes 5, msg ac0a7377)
//   2  Add loop: the triggers are ONE radio group, none picked; each pick is
//      the form's title at once, with its parameter, and only one stays
//      checked (changes 1 and 3, msgs 543a5bde, a04bba37, febf1db4)
//   2b "Every day at" is a 24-hour HH:MM text field (change 10, e4cb57a6)
//   2c the file trigger is two radios, an agent post and a human post with
//      files (change 9, msg d8e02722)
//   3  the prompt is left and Run it right (change 11, msg 534340d9); the
//      prompt box is about 17% of the screen high and still resizable; it
//      takes up to 8000 characters (SPL-7003, owner msg ea3013b3)
//      (change 7, msg ae3a2d5c)
//   4  saved: the row's first line is the title, the prompt's line under it
//      (change 2, msgs 7f3ebb17, 9e3161d9); its Edit, Pause and Delete are
//      icon buttons, the label on hover and on aria-label (change 6, 1822fb67)
//   5  the header drags the dialog, and a drag past the edge keeps it on
//      screen (change 4, msg e68509d5)
//   7  no text in the form or the list is smaller than the omnibox's
//      (change 12, --omnibox-fs)
//   8  three saved loops reorder: Arrow Down on a focused grip moves its
//      row one place and keeps the focus; a pointer drag of a grip moves a
//      row; a new open shows the stored order (change 8, SPL-6587)
//   9  spec 182 v0.12 (SPL-6744, msg 122b69a5): a time trigger shows "only
//      on working days" and "only between HH:MM and HH:MM"; an overnight
//      window is refused; a saved one is named on its row
//  10  spec 182 v0.13 (SPL-6764, msg b577ea7c): every trigger is a button
//      of one radio group, at least 1.8x the row's icon-btn high, its text
//      twice the icon's size; one pressed; the arrows, Home, End, Space and
//      Enter pick; a field is enabled only with its trigger; the pressed one
//      is marked in dark and light
//  11  spec 182 v0.14 (SPL-6909, msg 7375e955): the trigger text is the
//      dialog's own size, a button at most 3x the icon-btn high; at 1440x900
//      the form (work window on, or every day at) fits with Save in view,
//      two chips a row, dark and light; every day at hides the work window,
//      a time trigger shows it under the prompt; the owner's 2x screen
//      (R7 W1, a 2560x1600 display = a 1280 x 800 CSS window): the form fits
//      with no scroll, and at 1280 x 707 (the browser's own bars off) Save
//      and Cancel stay in view in the left column
//   6  a 390 px window: no break: full width, no page x-scroll, the
//      trigger buttons are there and wrap; the work window under the
//      triggers, Save after it in the form and docked in view (spec 182
//      "On a phone", SPL-7622: topic-loops-phone.test.mjs drives the rest)
//
// Run:
//   node tests/e2e/topic-loops-dialog.test.mjs
//   BASE_URL=<generated bundle> OUT=<dir> node tests/e2e/topic-loops-dialog.test.mjs
import { createRequire } from 'node:module'
import { pathToFileURL } from 'node:url'
import { mkdirSync } from 'node:fs'
import { startServer } from './lib/server.mjs'
import { CHROME_LAUNCH_ARGS } from './lib/viewport.mjs'

const NAV_TIMEOUT = Number(process.env.NAV_TIMEOUT ?? 60000)
const OUT = process.env.OUT || ''
const CH = 'spl-6580-loops'
if (OUT) mkdirSync(OUT, { recursive: true })

const results = []
const ok = (name, pass, ev) => {
  results.push({ name, ok: Boolean(pass) })
  console.log(`  ${pass ? 'OK  ' : 'FAIL'} ${name}${ev === undefined ? '' : ' ' + JSON.stringify(ev)}`)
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
  if (OUT) await p.screenshot({ path: `${OUT}/${name}.png` })
}

const midCard = (id) => `.spool-main article.msg[data-msg-id="${id}"]`
const DLG = '[data-testid=ui-dialog]'

/** Signed in as HUM-1 on a workspace whose archive setting lets everyone set loops. */
async function signIn(p, path) {
  await p.evaluate(() => {
    localStorage.setItem('spool.mock.session', JSON.stringify({ hum: 'HUM-1', email: 'dev@example.com', name: 'FirstName LastName', t: 't1' }))
    localStorage.setItem('spool.mock.archive_policy', 'everyone')
    localStorage.setItem('spool.mock.role', 'developer')
  })
  await p.goto(`${srv.base}${path}`, { waitUntil: 'networkidle2' })
  await p.waitForSelector('.spool-shell', { timeout: NAV_TIMEOUT })
  await sleep(800)
}

/** A channel with one own topic card; its msg id. */
const seed = (p) => p.evaluate(async ({ CH }) => {
  const app = document.querySelector('#__nuxt').__vue_app__
  const ch = app.config.globalProperties.$pinia._s.get('channel')
  await ch.createChannel(CH)
  await app.config.globalProperties.$router.push('/channel/' + CH)
  await new Promise((r) => setTimeout(r, 500))
  const one = await ch.send('SPL-6580 a topic with loops', undefined, undefined, undefined, 1)
  return one.msg_id
}, { CH })

/** The card's ⋯ menu, then Discussion loops…; true once the dialog is up. */
async function openLoops(p, msgId) {
  for (let i = 0; i < 3; i++) {
    await p.evaluate((sel) => document.querySelector(`${sel} [data-testid=msg-menu-btn]`)?.click(), midCard(msgId))
    await sleep(300)
    await p.evaluate(() => document.querySelector('[data-testid=msg-menu-topic-loops]')?.click())
    try {
      await p.waitForSelector('[data-testid=topic-loops-add]:not([disabled])', { timeout: 5000 })
      return true
    } catch { /* the menu was not up yet */ }
  }
  return false
}

const rect = (p, sel) => p.evaluate((sel) => {
  const r = document.querySelector(sel)?.getBoundingClientRect()
  return r ? { left: r.left, top: r.top, right: r.right, bottom: r.bottom, width: r.width, height: r.height } : null
}, sel)
const text = (p, sel) => p.evaluate((sel) => document.querySelector(sel)?.textContent?.trim() ?? null, sel)
/* the smallest font of the dialog's own text (every element with a text
   node, the list rows, labels, radios, fields and notes) against the
   omnibox's (change 12): each composer textarea on the page */
const fonts = (p) => p.evaluate((sel) => {
  const px = (e) => parseFloat(getComputedStyle(e).fontSize)
  const body = document.querySelector(sel)
  const own = [...body.querySelectorAll('*')].filter((e) => e.offsetParent && ([...e.childNodes].some((n) => n.nodeType === 3 && n.textContent.trim()) || /^(INPUT|TEXTAREA)$/.test(e.tagName)))
  const min = own.reduce((m, e) => (px(e) < m.px ? { px: px(e), el: e.className || e.tagName } : m), { px: 99, el: '' })
  const omni = [...document.querySelectorAll('.composer textarea')].map(px)
  return { min, omni }
}, '[data-testid=topic-loops-form], [data-testid=topic-loops-list]')
const clickTrigger = (p, k) => p.evaluate((k) => document.querySelector(`[data-testid=topic-loops-trigger-${k}]`)?.click(), k)

const srv = await startServer()
const browser = await launch()
try {
  const p = await browser.newPage()
  const errors = []
  p.on('pageerror', (e) => errors.push(String(e).slice(0, 200)))
  p.setDefaultNavigationTimeout(NAV_TIMEOUT)
  await p.setViewport({ width: 1440, height: 900 })
  /* warm a throwaway page: a cold nuxi dev drops the first dynamic import */
  await p.goto(`${srv.base}/channel/alerts`, { waitUntil: 'networkidle2' })
  await p.waitForSelector('.spool-shell', { timeout: NAV_TIMEOUT })
  await sleep(600)

  await signIn(p, '/channel/alerts')
  const card = await seed(p)
  await p.waitForSelector(midCard(card), { timeout: 10000 })
  await sleep(400)

  /* ---- 1. 70% wide, 10% from the top ------------------------------------ */
  ok('1 the dialog opens from the topic menu', await openLoops(p, card))
  await sleep(300)
  const box = await rect(p, DLG)
  ok('1 its width is 70% of the viewport', box && near(box.width, 1440 * 0.7), box)
  ok('1 its top is 10% down the viewport', box && near(box.top, 900 * 0.1), box)

  /* ---- 2. one radio group; the pick is the title ------------------------- */
  await p.click('[data-testid=topic-loops-add]')
  await p.waitForSelector('[data-testid=topic-loops-form]')
  const radios = await p.evaluate(() => [...document.querySelectorAll('[data-testid^=topic-loops-trigger-]:not([data-testid=topic-loops-trigger-group])')].map((e) => ({
    id: e.dataset.testid, tag: e.tagName, type: e.type, role: e.getAttribute('role'), on: e.getAttribute('aria-checked'), group: e.closest('[role=radiogroup]')?.dataset.testid,
  })))
  ok('2 twelve triggers, each a button (role radio) of one group, none picked',
    radios.length === 12 && radios.every((r) => r.tag === 'BUTTON' && r.type === 'button' && r.role === 'radio' && r.on === 'false' && r.group === 'topic-loops-trigger-group'), radios)
  const fileIds = radios.map((r) => r.id).filter((id) => id.includes('post_has_file'))
  ok('2c the file trigger is two: an agent post and a human post with files (change 9)',
    fileIds.join() === 'topic-loops-trigger-post_has_file_agent,topic-loops-trigger-post_has_file_human', fileIds)
  ok('2 no title before a pick', (await text(p, '[data-testid=topic-loops-form-title]')) === null)
  await clickTrigger(p, 'before_agent_reply')
  await sleep(100)
  ok('2 a click on "Before each agent reply" is the title at once', (await text(p, '[data-testid=topic-loops-form-title]')) === 'Before each agent reply')
  await clickTrigger(p, 'every_n_minutes')
  await sleep(100)
  ok('2 every n minutes names its n', (await text(p, '[data-testid=topic-loops-form-title]')) === 'Every 30 minutes')
  await clickTrigger(p, 'post_has_keyword')
  await p.type('[data-testid=topic-loops-keyword]', 'deploy')
  await sleep(100)
  ok('2 a post that contains names its word', (await text(p, '[data-testid=topic-loops-form-title]')) === 'A post that contains “deploy”')
  const checked = await p.evaluate(() => [...document.querySelectorAll('[role=radio][data-testid^=topic-loops-trigger-]')].filter((e) => e.getAttribute('aria-checked') === 'true').map((e) => e.value))
  ok('2 only the last pick stays checked', checked.length === 1 && checked[0] === 'post_has_keyword', checked)

  /* ---- 2b. "Every day at" is a 24-hour HH:MM field (SPL-6589) ------------ */
  await clickTrigger(p, 'daily_at')
  await sleep(100)
  const at = await p.evaluate(() => { const e = document.querySelector('[data-testid=topic-loops-daily-at]'); return e && { type: e.type, value: e.value, ph: e.placeholder } })
  ok('2b the time is a text field, 09:00 by default, HH:MM hint', at && at.type === 'text' && at.value === '09:00' && at.ph === 'HH:MM', at)
  await p.evaluate(() => { const e = document.querySelector('[data-testid=topic-loops-daily-at]'); e.focus(); e.select() })
  await p.type('[data-testid=topic-loops-daily-at]', '21:30')
  await sleep(100)
  const dt = await text(p, '[data-testid=topic-loops-form-title]')
  ok('2b 21:30 stays 21:30 in the title, no AM/PM', /^every day at 21:30\b/i.test(dt ?? '') && !/[AP]M/.test(dt ?? ''), dt)

  /* ---- 3. two columns; the prompt box size --------------------------------- */
  const prompt = await rect(p, '[data-testid=topic-loops-prompt]')
  const run = await rect(p, '.topic-loops__triggers')
  ok('3 the prompt is the left column, Run it the right', prompt && run && prompt.right <= run.left && near(prompt.top, run.top, 40), { prompt, run })
  ok('3 the prompt box is about 17% of the screen high', prompt && near(prompt.height, 900 * 0.17, 4), prompt?.height)
  const resize = await p.evaluate(() => getComputedStyle(document.querySelector('[data-testid=topic-loops-prompt]')).resize)
  ok('3 the prompt box is still resizable', resize === 'vertical', resize)
  const maxLen = await p.evaluate(() => document.querySelector('[data-testid=topic-loops-prompt]')?.maxLength)
  ok('3 the prompt box takes up to 8000 characters (SPL-7003, msg ea3013b3)', maxLen === 8000, maxLen)
  const ff = await fonts(p)
  ok('7 the smallest form text is at least the omnibox size', ff.omni.length > 0 && ff.min.px >= Math.max(...ff.omni) - 0.01, ff)
  await shot(p, '1440-form')

  /* ---- 4. saved: the title on the row ----------------------------------- */
  await clickTrigger(p, 'before_agent_reply')
  await p.type('[data-testid=topic-loops-prompt]', 'say hello')
  await p.click('[data-testid=topic-loops-save]')
  await p.waitForSelector('[data-testid=topic-loops-row]', { timeout: 5000 })
  ok('4 the row is titled by its trigger', (await text(p, '[data-testid=topic-loops-row-title]')) === 'Before each agent reply')
  ok('4 the prompt line is under it', (await text(p, '[data-testid=topic-loops-row-prompt]')) === 'say hello')
  await shot(p, '1440-list')

  /* ---- 4b. the row's Edit / Pause / Delete are icon buttons (SPL-6585) --- */
  const btns = await p.evaluate(() => ['edit', 'pause', 'delete'].map((k) => {
    const b = document.querySelector(`[data-testid=topic-loops-${k}]`)
    return { k, icon: b?.classList.contains('icon-btn'), svg: !!b?.querySelector('svg'), text: b?.textContent.trim(), aria: b?.getAttribute('aria-label'), title: b?.title }
  }))
  ok('4b edit, pause, delete: an icon, no text, the label on aria-label and title',
    btns.every((b) => b.icon && b.svg && b.text === '' && b.aria && b.aria === b.title)
      && btns.map((b) => b.aria).join('|') === 'Edit|Pause|Delete', btns)
  const lf = await fonts(p)
  ok('7 the smallest list text is at least the omnibox size', lf.omni.length > 0 && lf.min.px >= Math.max(...lf.omni) - 0.01, lf)

  /* ---- 8. reorder the saved loops (SPL-6587) ----------------------------- */
  for (const [k, words] of [['after_human_reply', 'second'], ['blocker_posted', 'third']]) {
    await p.click('[data-testid=topic-loops-add]')
    await p.waitForSelector('[data-testid=topic-loops-form]')
    await clickTrigger(p, k)
    await p.type('[data-testid=topic-loops-prompt]', words)
    await p.click('[data-testid=topic-loops-save]')
    await p.waitForSelector('[data-testid=topic-loops-list]', { timeout: 5000 })
    await sleep(200)
  }
  const order = () => p.evaluate(() => [...document.querySelectorAll('[data-testid=topic-loops-row-prompt]')].map((e) => e.textContent.trim()))
  ok('8 three loops, in the order they were added', (await order()).join('|') === 'say hello|second|third', await order())
  const grips = await p.evaluate(() => [...document.querySelectorAll('[data-testid=topic-loops-grip]')].map((b) => ({ dis: b.disabled, svg: !!b.querySelector('svg'), aria: b.getAttribute('aria-label') })))
  ok('8 each row has an enabled grip with an icon and a label', grips.length === 3 && grips.every((g) => !g.dis && g.svg && g.aria), grips)
  await p.focus('[data-testid=topic-loops-grip]')
  await p.keyboard.press('ArrowDown')
  await sleep(400)
  ok('8 Arrow Down on the first grip moves it one place down', (await order()).join('|') === 'second|say hello|third', await order())
  const focused = await p.evaluate(() => document.activeElement?.closest('[data-testid=topic-loops-row]')?.querySelector('[data-testid=topic-loops-row-prompt]')?.textContent.trim())
  ok('8 the keyboard stays on the moved row\'s grip', focused === 'say hello', focused)
  const rows = await p.evaluate(() => [...document.querySelectorAll('[data-testid=topic-loops-grip]')].map((b) => { const r = b.getBoundingClientRect(); return { x: r.left + r.width / 2, y: r.top + r.height / 2 } }))
  await p.mouse.move(rows[2].x, rows[2].y)
  await p.mouse.down()
  await p.mouse.move(rows[2].x, rows[0].y - 20, { steps: 8 })
  await p.mouse.up()
  await sleep(400)
  ok('8 dragging the last grip above the first moves that row to the top', (await order()).join('|') === 'third|second|say hello', await order())
  await p.keyboard.press('Escape')
  await sleep(300)
  await openLoops(p, card)
  await p.waitForSelector('[data-testid=topic-loops-row]', { timeout: 5000 })
  ok('8 a new open shows the stored order', (await order()).join('|') === 'third|second|say hello', await order())
  await shot(p, '1440-reordered')

  /* ---- 5. drag by the header; it stays on screen ------------------------ */
  const head = await rect(p, '[data-testid=ui-dialog-head]')
  const before = await rect(p, DLG)
  const grab = { x: head.left + head.width / 2, y: head.top + head.height / 2 }
  await p.mouse.move(grab.x, grab.y)
  await p.mouse.down()
  await p.mouse.move(grab.x - 150, grab.y + 80, { steps: 5 })
  await p.mouse.up()
  const moved = await rect(p, DLG)
  ok('5 the header drags the dialog', moved && near(moved.left, before.left - 150) && near(moved.top, before.top + 80), { before, moved })
  const head2 = await rect(p, '[data-testid=ui-dialog-head]')
  await p.mouse.move(head2.left + 40, head2.top + head2.height / 2)
  await p.mouse.down()
  await p.mouse.move(-2000, -2000, { steps: 5 })
  await p.mouse.up()
  const edge = await rect(p, DLG)
  ok('5 a drag past the corner stops at the screen edge', edge && near(edge.left, 0) && near(edge.top, 0), edge)
  await p.keyboard.press('Escape')
  await sleep(300)
  ok('5 a new open starts at its place again', (await openLoops(p, card)) && near((await rect(p, DLG)).top, 90))
  await shot(p, '1440-dialog')

  /* ---- 9. the work window of a time trigger (v0.12, SPL-6744) ---------- */
  const setField = async (sel, v) => {
    await p.evaluate((sel) => { const e = document.querySelector(sel); e.focus(); e.select() }, sel)
    await p.type(sel, v)
  }
  const shown = (sel) => p.evaluate((sel) => !!document.querySelector(sel), sel)
  await p.click('[data-testid=topic-loops-add]')
  await p.waitForSelector('[data-testid=topic-loops-form]')
  await clickTrigger(p, 'blocker_posted')
  await sleep(100)
  ok('9 a trigger that is not a timer has no work window', !(await shown('[data-testid=topic-loops-window]')))
  await clickTrigger(p, 'every_hour')
  await sleep(100)
  const w0 = await p.evaluate(() => ({
    days: document.querySelector('[data-testid=topic-loops-workdays]')?.checked,
    on: document.querySelector('[data-testid=topic-loops-window-on]')?.checked,
    from: document.querySelector('[data-testid=topic-loops-window-from]')?.value,
    to: document.querySelector('[data-testid=topic-loops-window-to]')?.disabled,
    tz: !!document.querySelector('[data-testid=topic-loops-window-tz]'),
  }))
  ok('9 every hour shows the limits, both off, 08:00 to start, the times locked, no zone yet',
    w0.days === false && w0.on === false && w0.from === '08:00' && w0.to === true && !w0.tz, w0)
  await p.click('[data-testid=topic-loops-workdays]')
  await p.click('[data-testid=topic-loops-window-on]')
  await sleep(100)
  const zone = await p.evaluate(() => document.querySelector('[data-testid=topic-loops-window-tz]')?.value ?? null)
  ok('9 a limit shows its zone, the browser\'s to start', Boolean(zone), zone)
  await setField('[data-testid=topic-loops-window-from]', '22:00')
  await setField('[data-testid=topic-loops-window-to]', '06:00')
  await p.type('[data-testid=topic-loops-prompt]', 'hourly at work')
  await p.click('[data-testid=topic-loops-save]')
  await sleep(300)
  ok('9 a window over midnight is refused in the form', (await text(p, '[data-testid=topic-loops-error]')) === 'Enter From and To as HH:MM, with From before To on the same day.',
    await text(p, '[data-testid=topic-loops-error]'))
  await setField('[data-testid=topic-loops-window-from]', '08:00')
  await setField('[data-testid=topic-loops-window-to]', '17:00')
  await shot(p, '1440-window-form')
  await p.click('[data-testid=topic-loops-save]')
  await p.waitForSelector('[data-testid=topic-loops-row-window]', { timeout: 5000 })
  const rowWin = await text(p, '[data-testid=topic-loops-row-window]')
  ok('9 the saved row names its window', rowWin === `working days, 08:00–17:00 (${zone})`, rowWin)
  await shot(p, '1440-window-list')

  /* ---- 10. the triggers are buttons, twice the row's icon-btn (SPL-6764) - */
  const iconBtn = await p.evaluate(() => {
    const b = document.querySelector('[data-testid=topic-loops-edit]')
    const r = b.getBoundingClientRect()
    return { h: r.height, w: r.width, fs: parseFloat(getComputedStyle(b).fontSize), icon: b.querySelector('svg').getBoundingClientRect().height }
  })
  await p.click('[data-testid=topic-loops-add]')
  await p.waitForSelector('[data-testid=topic-loops-form]')
  const tbs = () => p.evaluate(() => [...document.querySelectorAll('[role=radio][data-testid^=topic-loops-trigger-]')].map((b) => {
    const r = b.getBoundingClientRect()
    const cs = getComputedStyle(b)
    return { k: b.value, h: r.height, top: r.top, left: r.left, right: r.right, fs: parseFloat(cs.fontSize), bg: cs.backgroundColor, bc: cs.borderTopColor, on: b.getAttribute('aria-checked'), tab: b.tabIndex }
  }))
  const t0 = await tbs()
  console.log('  measured 1440 px', JSON.stringify({ iconBtn, trigger: { minH: Math.min(...t0.map((b) => b.h)), fs: t0[0]?.fs } }))
  ok('10 every trigger button is at least 1.8x the row icon-btn high', t0.length === 12 && t0.every((b) => b.h >= 1.8 * iconBtn.h), { icon: iconBtn.h, min: Math.min(...t0.map((b) => b.h)) })
  /* v0.14 (SPL-6909, msg 7375e955 "the loop ui is broken"): twice the icon-btn in HEIGHT only,
     never a full-width card of 1.75rem text: at most 3x the icon-btn high, the dialog's own text size */
  ok('10 no trigger button is over 3x the row icon-btn high (SPL-6909)', t0.every((b) => b.h <= 3 * iconBtn.h), { icon: iconBtn.h, max: Math.max(...t0.map((b) => b.h)) })
  const dlgFs = await p.evaluate(() => parseFloat(getComputedStyle(document.querySelector('[data-testid=topic-loops]')).fontSize))
  const omniFs = Math.max(...(await fonts(p)).omni)
  ok('10 the trigger text is the dialog\'s own size, never under the omnibox\'s (SPL-6909)', t0.every((b) => near(b.fs, dlgFs, 0.5) && b.fs >= omniFs), { fs: t0[0]?.fs, dlgFs, omniFs })
  ok('10 one Tab stop before a pick, the first button', t0.filter((b) => b.tab === 0).map((b) => b.k).join() === t0[0].k, t0.map((b) => b.tab))
  const fieldOff = () => p.evaluate(() => Object.fromEntries(['interval', 'idle', 'keyword', 'daily-at', 'daily-tz'].map((k) => [k, document.querySelector(`[data-testid=topic-loops-${k}]`)?.disabled])))
  const off0 = await fieldOff()
  ok('10 no field is enabled before a pick', Object.values(off0).every((v) => v === true), off0)
  await clickTrigger(p, 'post_has_keyword')
  await sleep(100)
  const off1 = await fieldOff()
  ok('10 a pick enables its own field only', off1.keyword === false && off1.interval && off1.idle && off1['daily-at'] && off1['daily-tz'], off1)
  const pressed = async () => (await tbs()).filter((b) => b.on === 'true').map((b) => b.k)
  const focusedK = () => p.evaluate(() => document.activeElement?.value)
  await p.focus('[data-testid=topic-loops-trigger-post_has_keyword]')
  await p.keyboard.press('ArrowRight')
  await sleep(150)
  const nextK = (await pressed())[0]
  const tOrder = t0.map((b) => b.k)
  ok('10 Arrow Right picks and focuses the next trigger', nextK === tOrder[tOrder.indexOf('post_has_keyword') + 1] && (await focusedK()) === nextK, { nextK, f: await focusedK() })
  await p.keyboard.press('ArrowLeft')
  await sleep(150)
  ok('10 Arrow Left goes back', (await pressed()).join() === 'post_has_keyword' && (await focusedK()) === 'post_has_keyword')
  await p.keyboard.press('End')
  await sleep(150)
  ok('10 End picks the last trigger', (await pressed()).join() === tOrder[11] && (await text(p, '[data-testid=topic-loops-form-title]')) !== null, await pressed())
  await p.keyboard.press('ArrowRight')
  await sleep(150)
  ok('10 Arrow Right on the last wraps to the first', (await pressed()).join() === tOrder[0], await pressed())
  await p.focus('[data-testid=topic-loops-trigger-blocker_posted]')
  await p.keyboard.press('Space')
  await sleep(150)
  ok('10 Space picks the focused button and sets the title', (await pressed()).join() === 'blocker_posted' && (await text(p, '[data-testid=topic-loops-form-title]')) === 'A blocker posted in the topic',
    await text(p, '[data-testid=topic-loops-form-title]'))
  await p.focus('[data-testid=topic-loops-trigger-every_hour]')
  await p.keyboard.press('Enter')
  await sleep(200)
  ok('10 Enter picks it and does not submit the form', (await pressed()).join() === 'every_hour' && (await shown('[data-testid=topic-loops-form]')), await pressed())
  ok('10 the Tab stop follows the pick', (await tbs()).filter((b) => b.tab === 0).map((b) => b.k).join() === 'every_hour')
  /* the pressed button is marked in the WUI's style, in dark and in light */
  const mark = async () => {
    const all = await tbs()
    const on = all.find((b) => b.on === 'true')
    const off = all.find((b) => b.on === 'false')
    const accent = await p.evaluate(() => {
      const e = document.createElement('i')
      e.style.color = 'var(--color-accent)'
      document.body.append(e)
      const c = getComputedStyle(e).color
      e.remove()
      return c
    })
    return { on: on.bg, off: off.bg, onBorder: on.bc, accent }
  }
  const dark = await mark()
  ok('10 dark: the pressed button has its own fill and the accent border', dark.on !== dark.off && dark.onBorder === dark.accent, dark)
  await shot(p, '1440-trigger-buttons-dark')
  await p.evaluate(() => document.documentElement.setAttribute('data-theme', 'light'))
  await sleep(200)
  const light = await mark()
  ok('10 light: the pressed button has its own fill and the accent border', light.on !== light.off && light.onBorder === light.accent && light.on !== dark.on, light)
  await shot(p, '1440-trigger-buttons-light')
  await p.evaluate(() => document.documentElement.removeAttribute('data-theme'))
  await sleep(100)

  /* ---- 11. the whole form fits 1440x900: Save in view, no scroll (SPL-6909) */
  /* the tallest forms: "every n minutes" with its work window on (days, hours, zone shown),
     and "every day at" with its time and zone */
  await clickTrigger(p, 'every_n_minutes')
  await sleep(150)
  await p.click('[data-testid=topic-loops-workdays]')
  await p.click('[data-testid=topic-loops-window-on]')
  await sleep(150)
  const fit = () => p.evaluate(() => {
    const body = document.querySelector('[data-testid=topic-loops]').closest('[data-testid=ui-dialog-body]')
    const save = document.querySelector('[data-testid=topic-loops-save]').getBoundingClientRect()
    const b = body.getBoundingClientRect()
    const tops = [...document.querySelectorAll('[data-testid=topic-loops-trigger-group] > .topic-loops__trigger')].map((e) => Math.round(e.getBoundingClientRect().top))
    return { scrolls: body.scrollHeight > body.clientHeight + 1, saveBottom: save.bottom, bodyBottom: b.bottom, vh: window.innerHeight, rows: new Set(tops).size }
  })
  for (const pick of ['every_n_minutes', 'daily_at']) {
    await clickTrigger(p, pick)
    for (const theme of ['dark', 'light']) {
      await p.evaluate((th) => (th === 'light' ? document.documentElement.setAttribute('data-theme', 'light') : document.documentElement.removeAttribute('data-theme')), theme)
      await sleep(150)
      const f = await fit()
      ok(`11 ${pick} ${theme} 1440x900: the dialog body does not scroll, Save is in view`, !f.scrolls && f.saveBottom <= f.bodyBottom && f.saveBottom <= f.vh, f)
      ok(`11 ${pick} ${theme} 1440x900: the triggers are chips, two a row (every day at alone)`, f.rows <= 7, f)
      await shot(p, `1440-fit-${pick}-${theme}`)
    }
  }
  const wf = await p.evaluate(() => {
    const w = document.querySelector('[data-testid=topic-loops-window]')
    return w ? null : 'hidden'
  })
  await clickTrigger(p, 'every_n_minutes')
  await sleep(150)
  const place = await p.evaluate(() => {
    const r = (s) => document.querySelector(s).getBoundingClientRect()
    const w = r('[data-testid=topic-loops-window]'), pr = r('[data-testid=topic-loops-prompt]'), g = r('[data-testid=topic-loops-trigger-group]')
    return { underPrompt: w.top >= pr.bottom && w.left < g.left && w.right <= g.left }
  })
  ok('11 1440: every day at hides the work window; every n minutes shows it under the prompt, left of Run it', wf === 'hidden' && place.underPrompt, { wf, place })
  /* R7 W1: the owner's screen (msg 7375e955) is a 2560x1600 PNG of a 2x display, a
     1280 x 800 CSS screen; at device pixel ratio 1 a 2560 px viewport passes on the broken base */
  for (const pick of ['every_n_minutes', 'daily_at']) {
    await clickTrigger(p, pick)
    await p.setViewport({ width: 1280, height: 800 })
    await sleep(500)
    const f = await fit()
    ok(`11 ${pick} 1280x800 (the owner's 2x screen): the dialog body does not scroll, Save is in view, two chips a row`, !f.scrolls && f.saveBottom <= f.bodyBottom && f.rows <= 7, f)
    await shot(p, `1280x800-fit-${pick}`)
    /* the window under the browser's tabs and address bar (the screenshot: about 707 CSS px) */
    await p.setViewport({ width: 1280, height: 707 })
    await sleep(500)
    const s = await p.evaluate(() => {
      const body = document.querySelector('[data-testid=topic-loops]').closest('[data-testid=ui-dialog-body]').getBoundingClientRect()
      const save = document.querySelector('[data-testid=topic-loops-save]').getBoundingClientRect()
      const cancel = document.querySelector('[data-testid=topic-loops-cancel]').getBoundingClientRect()
      return { saveTop: save.top, saveBottom: save.bottom, cancelBottom: cancel.bottom, bodyTop: body.top, bodyBottom: body.bottom }
    })
    ok(`11 ${pick} 1280x707: Save and Cancel are in view without a scroll`, s.saveTop >= s.bodyTop && s.saveBottom <= s.bodyBottom && s.cancelBottom <= s.bodyBottom, s)
    await shot(p, `1280x707-fit-${pick}`)
  }
  await clickTrigger(p, 'every_n_minutes')
  await sleep(150)
  await p.evaluate(() => document.documentElement.removeAttribute('data-theme'))
  await sleep(100)

  /* ---- 6. 390 px: no break ----------------------------------------------- */
  /* the open dialog in a window narrowed to 390 px; a phone reaches it from
     the topic header (SPL-7622, topic-loops-phone.test.mjs) */
  await p.setViewport({ width: 390, height: 844 })
  await sleep(500)
  const pbox = await rect(p, DLG)
  const xs = await p.evaluate(() => document.documentElement.scrollWidth > window.innerWidth)
  ok('6 390 px: the dialog is the full width, no page x-scroll', pbox && near(pbox.width, 390) && near(pbox.left, 0) && !xs, { pbox, xs })
  const n = await p.evaluate(() => document.querySelectorAll('button[role=radio][data-testid^=topic-loops-trigger-]').length)
  const cols = await p.evaluate(() => getComputedStyle(document.querySelector('[data-testid=topic-loops-cols]')).gridTemplateColumns.split(' ').length)
  ok('6 390 px: the trigger buttons are there, in one column under the prompt', n === 12 && cols === 1, { n, cols })
  const g = await rect(p, '[data-testid=topic-loops-trigger-group]')
  const pb = await tbs()
  const xs2 = await p.evaluate(() => document.documentElement.scrollWidth > window.innerWidth)
  ok('6 390 px: the buttons wrap inside the group, no page x-scroll',
    new Set(pb.map((b) => Math.round(b.top))).size > 1 && pb.every((b) => b.left >= g.left - 1 && b.right <= g.right + 1 && b.right <= 390) && !xs2, { g, xs2, rows: new Set(pb.map((b) => Math.round(b.top))).size })
  /* R7 N2: one column keeps the work window under the triggers, and Save under it */
  const col = await p.evaluate(() => {
    const r = (s) => document.querySelector(s)?.getBoundingClientRect()
    const w = r('[data-testid=topic-loops-window]'), g = r('[data-testid=topic-loops-trigger-group]'), sv = r('[data-testid=topic-loops-save]')
    const after = document.querySelector('[data-testid=topic-loops-window]').compareDocumentPosition(document.querySelector('[data-testid=topic-loops-save]')) & Node.DOCUMENT_POSITION_FOLLOWING
    return w && g && sv ? { winTop: w.top, groupBottom: g.bottom, saveTop: sv.top, saveBottom: sv.bottom, after: Boolean(after) } : null
  })
  /* SPL-7622: Save is docked at the sheet's bottom, so it stays in view however long the form */
  ok('6 390 px: the work window sits under the triggers, Save after it and in view', col && col.winTop >= col.groupBottom && col.after && col.saveBottom <= 844 && col.saveTop >= 0, col)
  await clickTrigger(p, 'daily_at')
  await sleep(100)
  ok('6 390 px: a button still picks', (await pressed()).join() === 'daily_at' && /^every day at/i.test((await text(p, '[data-testid=topic-loops-form-title]')) ?? ''))
  await shot(p, '390-form')
  const benign = (e) => /Failed to fetch dynamically imported module/.test(e)
  ok('no unexpected page errors', errors.filter((e) => !benign(e)).length === 0, errors)
} finally {
  await browser.close()
  await srv.stop()
}

const failed = results.filter((r) => !r.ok)
console.log(`\n${results.length - failed.length}/${results.length} checks passed`)
process.exit(failed.length ? 1 : 0)
