// Spec 164 11.7 row D6 (SPL-10183): pin a discussion to boxes from its menu,
// proved in Chrome on the mock tenant. Owner HUM-10, t1 5457039c: msg 7fa8874d
// ("add the right click and pin to box for a discussion") and msg 829c5b33
// ("As far as I can see, this is not visible on mobile"): the phone first.
//
//   1  phone, a Flow line: a tap on its menu button and a long press each open
//      the menu with Pin to box…
//   2  phone: the dialog fits (no sideways scroll, 44 px rows, Save in view);
//      Save stores box_pins, the menu then has Unpin, and Unpin stores []
//   3  phone, a topic card: its menu button and a long press; then the open
//      topic's header card
//   4  the channel is pinned: a box outside its list is greyed out, a pin that
//      shares none says so, each refusal shows its own line
//   5  no tenant.settings, or a demo visitor: no item
//   6  a pinned card's sheet, the owner's and one with locked entries: whole on
//      every phone size with no scroll, 44 px of page above it, full-size rows
//      (44 px; 36 px on a screen of at most 700 px, as before)
//   7  desktop: right-click on a Flow line and on a card
//
// Red controls (planted, seen red): the item taken out of the phone sheet
// (1, 3), the tenant.settings gate dropped (5, both), Save without box_pins (2).
//
// Run:
//   node tests/e2e/topic-box-pins.test.mjs
//   BASE_URL=<generated bundle> OUT=<dir> node tests/e2e/topic-box-pins.test.mjs
import { createRequire } from 'node:module'
import { pathToFileURL } from 'node:url'
import { mkdirSync, readFileSync } from 'node:fs'
import { startServer } from './lib/server.mjs'
import { CHROME_LAUNCH_ARGS } from './lib/viewport.mjs'

const NAV = Number(process.env.NAV_TIMEOUT ?? 90000)
const OUT = process.env.OUT || ''
if (OUT) mkdirSync(OUT, { recursive: true })
const en = JSON.parse(readFileSync(new URL('../../i18n/locales/en.json', import.meta.url), 'utf8'))
const B = en.topic.box_pins
const CARD_TASK = 'ffffffff-ffff-4fff-8fff-ffffffffffff' // #alerts card (mock-data)
const PINS = 'spool.mock.topic-box-pins'
const CHANNEL_PINS = 'spool.mock.channel-box-pins'
const LONG = 'box-' + 'with-a-very-long-name-'.repeat(4) + 'end'
const PHONE = { width: 390, height: 844, isMobile: true, hasTouch: true }
const DESK = { width: 1440, height: 900 }
const CARD = '.spool-main article.msg[data-opener=true]'
const DLG = '[data-testid=ui-dialog]'
const PIN = '[data-testid$=-menu-topic-box-pins]'
const UNPIN = '[data-testid$=-menu-topic-box-unpin]'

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
      const mod = await import(spec.startsWith('/') ? pathToFileURL(spec).href : pathToFileURL(require.resolve(spec)).href)
      return await (mod.default ?? mod).launch({ executablePath: process.env.CHROME_PATH || '/usr/bin/google-chrome', headless: true, defaultViewport: null, args: CHROME_LAUNCH_ARGS })
    } catch { /* try the next spec */ }
  }
  throw new Error('puppeteer-core not resolvable: set PUPPETEER_CORE')
}

/** A signed-in page of its own browser context at `path`; `store` seeds localStorage. */
async function open(browser, view, path, store = {}) {
  const ctx = await browser.createBrowserContext()
  const p = await ctx.newPage()
  p.errors = []
  p.on('pageerror', (e) => p.errors.push(String(e).slice(0, 200)))
  await p.setViewport(view)
  await p.evaluateOnNewDocument((store) => {
    try { for (const [k, v] of Object.entries(store)) if (localStorage.getItem(k) === null) localStorage.setItem(k, v) } catch { /* about:blank */ }
  }, { 'spool.mock.session': JSON.stringify({ hum: 'HUM-1', email: 'dev@example.com', name: 'FirstName LastName', t: 't1' }), ...store })
  await p.goto(srv.base + path, { waitUntil: 'networkidle2', timeout: NAV })
  await p.waitForSelector('.spool-shell', { timeout: NAV })
  await sleep(600)
  return p
}
const done = (p) => p.browserContext().close()
const shot = async (p, name) => { if (OUT) await p.screenshot({ path: `${OUT}/topic-box-pins-${name}.png` }) }
const text = (p, sel) => p.$eval(sel, (e) => e.textContent.trim()).catch(() => '')
const shown = (p, sel, ms = 8000) => p.waitForSelector(sel, { visible: true, timeout: ms }).then(() => true, () => false)
const gone = (p, sel) => p.waitForSelector(sel, { hidden: true, timeout: 8000 }).then(() => true, () => false)
const stored = (p) => p.evaluate((k) => JSON.parse(localStorage.getItem(k) || 'null'), PINS)

/** The centre of an element, scrolled into view; `top` = near its top edge (a card's header). */
async function at(p, sel, top = false) {
  await p.waitForSelector(sel, { visible: true, timeout: 15000 })
  await p.$eval(sel, (e) => e.scrollIntoView({ block: 'center' }))
  await sleep(200)
  return p.$eval(sel, (e, top) => {
    const r = ((top && e.querySelector('.msg-meta')) || e).getBoundingClientRect()
    return { x: r.left + r.width / 2, y: r.top + r.height / 2 }
  }, top)
}
async function tap(p, sel) {
  const c = await at(p, sel)
  await p.touchscreen.tap(c.x, c.y)
  await sleep(350)
}
async function longPress(p, sel) {
  const c = await at(p, sel, true)
  await p.touchscreen.touchStart(c.x, c.y)
  await sleep(800)
  await p.touchscreen.touchEnd()
  await sleep(400)
}
/** As a person does: a tap on the dimmed page above a phone's sheet, Escape on a desktop. */
async function closeMenu(p) {
  if (await p.$('[data-testid=sheet-backdrop]')) await p.touchscreen.tap(PHONE.width / 2, 20)
  else await p.keyboard.press('Escape')
  await gone(p, '[role=menu]')
  await sleep(300)
}

/** Flow, its first line of a topic other than the lobby task: its row and its task. */
async function flowLine(p) {
  await p.click('[data-testid=sidebar-tab-flow]')
  await p.waitForSelector('[data-testid=left-entry]', { visible: true, timeout: 15000 })
  await sleep(400)
  const line = await p.evaluate(() => {
    const flow = document.querySelector('#__nuxt').__vue_app__.config.globalProperties.$pinia._s.get('flow')
    const l = flow.visible.find((r) => r.kind !== 'release' && r.task_id && !r.task_id.startsWith('aaaaaaaa'))
    return l && { key: l.key, task: l.task_id }
  })
  return { task: line.task, row: `[data-testid=left-entry][data-key="${line.key}"]` }
}

/** What a finger can reach in the open dialog. */
const dialogFit = (p) => p.evaluate((sel) => {
  const box = (e) => { const r = e.getBoundingClientRect(); return { l: r.left, r: r.right, t: r.top, b: r.bottom, h: r.height } }
  const dlg = document.querySelector(sel)
  const over = [dlg, ...dlg.querySelectorAll('*')].filter((e) => e.clientWidth && getComputedStyle(e).overflowX !== 'visible' && e.scrollWidth > e.clientWidth + 1).length
  const out = [...dlg.querySelectorAll('label, button, p')].map(box).filter((r) => r.h && (r.l < -0.5 || r.r > innerWidth + 0.5)).length
  const save = box(dlg.querySelector('[data-testid=topic-boxes-save]'))
  return { page: document.documentElement.scrollWidth > innerWidth, over, out, saveIn: save.b <= innerHeight + 0.5, low: [...dlg.querySelectorAll('label')].filter((e) => box(e).h < 43.5).length }
}, DLG)
const fits = (f) => !f.page && !f.over && !f.out && f.saveIn && !f.low

const srv = await startServer()
const browser = await launch()
try {
  /* ---- 1, 2: phone, a Flow line ---- */
  {
    const p = await open(browser, PHONE, '/')
    const { row, task } = await flowLine(p)
    await tap(p, `${row} [data-testid=left-entry-menu]`)
    ok('1 phone: a tap on a Flow line\'s menu button shows Pin to box…', (await shown(p, PIN)) && (await text(p, PIN)) === B.menu)
    ok('1 an unpinned discussion has no Unpin', !(await p.$(UNPIN)))
    await shot(p, 'phone-flow-menu')
    await closeMenu(p)
    await longPress(p, row)
    ok('1 phone: a long press on the line shows it too', await shown(p, PIN))

    await tap(p, PIN)
    ok('2 the dialog opens on "Same as the channel"', (await shown(p, '[data-testid=topic-boxes-same]')) && (await p.$eval('[data-testid=topic-boxes-same]', (e) => e.checked)))
    await tap(p, '[data-testid=topic-boxes-some]')
    await shown(p, '[data-testid=topic-box-box-a]')
    ok('2 Save waits for a ticked box', await p.$eval('[data-testid=topic-boxes-save]', (e) => e.disabled))
    await tap(p, '[data-testid=topic-box-box-a]')
    const fit = await dialogFit(p)
    ok('2 it fits 390 px: no sideways scroll, 44 px rows, Save in view', fits(fit), fit)
    await shot(p, 'phone-dialog')
    await tap(p, '[data-testid=topic-boxes-save]')
    ok('2 Save closes the dialog and says so', (await gone(p, DLG)) && (await shown(p, '[data-testid=topic-bulk-toast]')) && (await text(p, '[data-testid=topic-bulk-toast]')).includes(en.channels.properties.boxes_saved))
    ok('2 Save sent box_pins [box-a] for this discussion', JSON.stringify(await stored(p)) === JSON.stringify({ [task]: ['box-a'] }), await stored(p))

    await tap(p, `${row} [data-testid=left-entry-menu]`)
    ok('2 the pinned discussion now has Unpin', await shown(p, UNPIN))
    await shot(p, 'phone-flow-menu-pinned')
    await tap(p, UNPIN)
    const cleared = await p.waitForFunction((k) => localStorage.getItem(k) === '{}', { timeout: 5000 }, PINS).then(() => true, () => false)
    ok('2 Unpin sends [] and opens no dialog', cleared && !(await p.$(DLG)), await stored(p))
    ok('2 no page errors', p.errors.length === 0, p.errors)
    await done(p)
  }

  /* ---- 3: phone, a topic card and the open topic's header card ---- */
  {
    const p = await open(browser, PHONE, '/channel/alerts')
    const card = `${CARD}[data-task-id="${CARD_TASK}"]`
    await tap(p, `${card} [data-testid=msg-menu-btn]`)
    ok('3 phone: a tap on a card\'s menu button shows Pin to box…', await shown(p, PIN))
    await shot(p, 'phone-card-menu')
    await closeMenu(p)
    await longPress(p, card)
    ok('3 phone: a long press on the card shows it too', await shown(p, PIN))
    await closeMenu(p)
    await p.goto(`${srv.base}/t/${CARD_TASK}`, { waitUntil: 'networkidle2', timeout: NAV })
    await sleep(600)
    await tap(p, `[data-test=topic-root] article.msg[data-task-id="${CARD_TASK}"] [data-testid=msg-menu-btn]`)
    ok('3 phone: the open topic\'s header card has it', await shown(p, PIN))
    ok('3 no page errors', p.errors.length === 0, p.errors)
    await done(p)
  }

  /* ---- 4: a pinned channel, a box that left, no shared box, dark, long names ---- */
  {
    const p = await open(browser, PHONE, '/channel/alerts', {
      [PINS]: JSON.stringify({ [CARD_TASK]: ['box-a', LONG] }), [CHANNEL_PINS]: JSON.stringify({ alerts: ['box-b', 'box-desk'] }), 'spool-theme': 'dark',
    })
    await tap(p, `${CARD}[data-task-id="${CARD_TASK}"] [data-testid=msg-menu-btn]`)
    await shown(p, UNPIN)
    await tap(p, PIN)
    await shown(p, '[data-testid=topic-boxes-list]')
    const off = await p.evaluate(() => [...document.querySelectorAll('[data-testid=topic-boxes-list] label')].map((l) => ({ box: l.querySelector('input').value, off: l.classList.contains('topic-boxes__check--off'), why: l.querySelector('small')?.textContent || '' })))
    ok('4 the boxes outside the channel\'s list are greyed out, with the reason', JSON.stringify(off.map((o) => [o.box, o.off, o.why])) === JSON.stringify([['box-a', true, B.outside], ['box-b', false, ''], ['box-desk', false, ''], [LONG, true, B.gone]]), off)
    ok('4 the channel\'s own list is shown', (await text(p, '[data-testid=topic-boxes-channel]')).endsWith('box-b, box-desk'))
    ok('4 no shared box: the dialog says it runs on no box', (await text(p, '[data-testid=topic-boxes-no-box]')) === B.no_box)
    const fit = await dialogFit(p)
    ok('4 dark, with a long box name, it still fits', fits(fit) && (await p.evaluate(() => document.documentElement.dataset.theme)) === 'dark', fit)
    await shot(p, 'phone-dialog-dark')
    await tap(p, '[data-testid=topic-box-box-b]')
    await tap(p, '[data-testid=topic-boxes-save]')
    ok('4 a box that left the workspace: the hub\'s refusal, in words', (await shown(p, '[data-testid=topic-boxes-error]')) && (await text(p, '[data-testid=topic-boxes-error]')) === en.channels.properties.boxes_error.unknown_box)
    await tap(p, `[data-testid="topic-box-${LONG}"]`)
    await tap(p, '[data-testid=topic-boxes-save]')
    const outside = await p.waitForFunction((want) => document.querySelector('[data-testid=topic-boxes-error]')?.textContent.trim() === want, { timeout: 5000 }, B.err.outside).then(() => true, () => false)
    ok('4 a box outside the channel\'s list: its own line', outside, await text(p, '[data-testid=topic-boxes-error]'))
    await tap(p, '[data-testid=topic-box-box-a]')
    ok('4 taken off, that box cannot be ticked again', await p.$eval('[data-testid=topic-box-box-a]', (e) => e.disabled))
    await tap(p, '[data-testid=topic-boxes-save]')
    ok('4 the box in both lists is saved', (await gone(p, DLG)) && JSON.stringify(await stored(p)) === JSON.stringify({ [CARD_TASK]: ['box-b'] }), await stored(p))
    await done(p)
  }

  /* ---- 5: who may not ---- */
  for (const [who, me] of [['a member without tenant.settings', { role: 'developer', permissions: ['topics.read', 'notes.send', 'channels.edit'] }], ['a demo visitor', { role: 'demo_user', permissions: ['topics.read'] }]]) {
    const p = await open(browser, PHONE, '/channel/alerts', { 'spool.mock.me': JSON.stringify(me), [PINS]: JSON.stringify({ [CARD_TASK]: ['box-a'] }) })
    await tap(p, `${CARD}[data-task-id="${CARD_TASK}"] [data-testid=msg-menu-btn]`)
    const menu = await shown(p, '[data-testid=msg-menu-copy]')
    await sleep(800)
    ok(`5 ${who}: the menu opens with neither item`, menu && !(await p.$(PIN)) && !(await p.$(UNPIN)))
    await done(p)
  }

  /* ---- 6: the sheet of a pinned card, whole on every phone size ---- */
  const OWNER = { 'spool.mock.me': JSON.stringify({ role: 'biz_owner', tenant_owner: true, permissions: ['topics.read', 'notes.send', 'channels.edit', 'channels.manage', 'tenant.settings'] }) }
  for (const [who, width, height, as] of [['the owner', 390, 844, OWNER], ['the owner', 390, 664, OWNER], ['the owner', 360, 740, OWNER], ['the owner', 360, 640, OWNER], ['locked entries', 390, 844, {}], ['locked entries', 390, 664, {}], ['locked entries', 360, 740, {}], ['locked entries', 360, 640, {}]]) {
    const p = await open(browser, { ...PHONE, width, height }, '/channel/alerts', { ...as, [PINS]: JSON.stringify({ [CARD_TASK]: ['box-a'] }) })
    await tap(p, `${CARD}[data-task-id="${CARD_TASK}"] [data-testid=msg-menu-btn]`)
    await shown(p, UNPIN)
    await sleep(400)
    await shot(p, `phone-sheet-${width}x${height}${as === OWNER ? '' : '-locked'}`)
    const m = await p.evaluate(() => {
      const s = document.querySelector('[data-testid=msg-menu]')
      const items = [...s.querySelectorAll('[role=menuitem]')]
      const rects = items.map((e) => e.getBoundingClientRect())
      return { top: Math.round(s.getBoundingClientRect().top), scrolls: s.scrollHeight - s.clientHeight > 1, items: items.length, minRow: Math.round(Math.min(...rects.map((r) => r.height))), out: rects.filter((r) => r.top < 0 || r.bottom > innerHeight + 0.5).length, wide: items.filter((e) => e.scrollWidth > e.clientWidth + 1).length }
    })
    console.log('       sheet', who, `${width}x${height}`, JSON.stringify(m))
    ok(`6 ${who}, ${width}x${height}: whole, no scroll, full-size rows, 44 px of page above`,
      m.top >= 44 && !m.scrolls && !m.out && !m.wide && m.minRow >= (height > 700 ? 44 : 36), m)
    await done(p)
  }

  /* ---- 7: desktop, right-click ---- */
  {
    const p = await open(browser, DESK, '/channel/alerts')
    const card = await at(p, `${CARD}[data-task-id="${CARD_TASK}"]`, true)
    await p.mouse.click(card.x, card.y, { button: 'right' })
    ok('7 desktop: right-click on a card shows Pin to box…', await shown(p, PIN))
    await shot(p, 'desktop-card-menu')
    await closeMenu(p)
    const { row } = await flowLine(p)
    const line = await at(p, row)
    await p.mouse.click(line.x, line.y, { button: 'right' })
    ok('7 desktop: right-click on a Flow line shows it too', await shown(p, PIN))
    await p.click(PIN)
    ok('7 and it opens the dialog', await shown(p, '[data-testid=topic-boxes-same]'))
    await shot(p, 'desktop-dialog')
    await p.keyboard.press('Escape')
    ok('7 Escape closes it, nothing saved', (await gone(p, DLG)) && (await stored(p)) === null)
    ok('7 no page errors', p.errors.length === 0, p.errors)
    await done(p)
  }
} finally {
  await browser.close()
  await srv.stop()
}

const failed = results.filter((r) => !r.ok)
console.log(`\ntopic-box-pins: ${results.length - failed.length}/${results.length} passed`)
process.exit(failed.length ? 1 : 0)
