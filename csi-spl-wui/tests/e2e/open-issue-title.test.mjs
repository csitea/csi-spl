// SPL-9793 (owner HUM-10, t1 4e487bde msg a46665ca: "apply the same style for
// the title of the issue, which is for the title of the topics. With the back
// button as well"): the open issue's title. Real browser, mock tenant:
//
//   S (360, 390 px) the header's first row is the open discussion's bar:
//     Back (44 px), the thin line, the title, 1 mm to 1 mm; the key and the
//     buttons under it; the title is there once. In each of the 7 themes (at
//     390) the bar, the title, Back at rest, pressed and focused, and the line
//     have the computed look of a discussion's, read in the same page
//   T (360 px) a title of one word, of 200 and of 300 characters: 2 lines at
//     most, cut with an ellipsis; tapped, the whole of it; dir=rtl mirrors; the
//     root font at 20 px; forced colours; no sideways scroll
//   D (1440, 1024 px) the title has a discussion's colours, 2 lines at most,
//     the X and no Back; collapsed (SPL-9230) the header's title has them too
//   E (390, 1440 px) editing: one tap, then type; leaving saves; Enter saves
//     and keeps the focus, one line; pasted lines become one; the press that
//     leaves a long title still reaches its control; Escape as before; the
//     keyboard ring; an archived issue
//   N (390 px) a new issue: Back and an empty title with its placeholder; the
//     browser's Back closes the issue
//   W (360, 390 px, SPL-9841) scroll, by wheel and by touch: down, the bars and
//     the row with the key and the buttons are not painted, Back and the title
//     are at the top with their 4 px, no text above or beside them; up, all are
//     back where they were; a short issue keeps everything; a focused button's
//     row; the title in editing; a new and an archived issue; a notch; dir=rtl;
//     Back; 1440 px: nothing changes
//
//   BASE_URL=<generated mock bundle> [OUT=<dir>] [ONLY=<groups, e.g. SE>] node tests/e2e/open-issue-title.test.mjs
import { createRequire } from 'node:module'
import { pathToFileURL } from 'node:url'
import { mkdirSync } from 'node:fs'
import { startServer } from './lib/server.mjs'
import { CHROME_LAUNCH_ARGS } from './lib/viewport.mjs'

const NAV = Number(process.env.NAV_TIMEOUT ?? 90000)
const OUT = process.env.OUT || ''
const MM = 96 / 25.4
const TOPIC = 'c7c7c7c7-c7c7-4c7c-8c7c-c7c7c7c7c7c7'
const LONG = 'Tests pin down what the program does today, before anybody changes it: every screen, every button and every message, on a phone and on a computer, in all of the languages and all of the themes we have now'
const THEMES = ['dark', 'light', 'light-violet', 'light-green', 'light-yellow', 'light-orange', 'light-red']
const FIELD = '[data-test=issues-detail-title]'
const BACK = '[data-test=issues-detail-back]'
const ISSUE = { bar: '.issues-detail .topic-head__bar', title: '.issues-detail .topic-heading__title' }
const TALK = { bar: '[data-test=topic-section] .topic-head__bar', title: '[data-test=topic-section] [data-test=topic-heading]' }
if (OUT) mkdirSync(OUT, { recursive: true })

const results = []
const ok = (name, pass, ev) => {
  results.push({ name, ok: Boolean(pass) })
  console.log(`  ${pass ? 'OK  ' : 'FAIL'} ${name}${pass || ev === undefined ? '' : ' ' + JSON.stringify(ev)}`)
}
const near = (a, b, tol = 1) => Number.isFinite(a) && Math.abs(a - b) <= tol
const same = (a, b) => Boolean(a && b) && JSON.stringify(a) === JSON.stringify(b)
const shot = (p, name) => (OUT ? p.screenshot({ path: `${OUT}/${name}.png` }) : null)
const until = (p, fn, ...args) => p.waitForFunction(fn, { timeout: 5000 }, ...args).then(() => true, () => false)
const frames = (p, n = 3) => p.evaluate((n) => new Promise((done) => {
  const step = (k) => (k ? requestAnimationFrame(() => step(k - 1)) : done())
  step(n)
}), n)
const setTheme = (p, t) => p.evaluate((t) => document.documentElement.setAttribute('data-theme', t), t)

async function launch() {
  const require = createRequire(import.meta.url)
  const mod = await import(pathToFileURL(require.resolve('puppeteer-core')).href)
  return (mod.default ?? mod).launch({
    executablePath: process.env.CHROME_PATH || '/usr/bin/google-chrome',
    headless: true, defaultViewport: null, args: CHROME_LAUNCH_ARGS,
  })
}

/** Signed in, no transitions, one discussion with a long title. */
async function start(width) {
  const phone = width < 821
  const ctx = await browser.createBrowserContext()
  const p = await ctx.newPage()
  p.setDefaultNavigationTimeout(NAV)
  await p.setViewport({ width, height: phone ? 844 : 900, isMobile: phone, hasTouch: phone, deviceScaleFactor: 1 })
  const row = { msg_id: 'd7d7d7d7-d7d7-4d7d-8d7d-d7d7d7d7d7d7', task_id: TOPIC, ts: '2026-12-05T09:00:00Z', from: 'HUM-1', from_box: 'box-wui', to: '@channel', kind: 'note', body: LONG, channel: 'lobby', is_parent: 1 }
  await p.evaluateOnNewDocument((extra) => {
    try {
      localStorage.setItem('spool.mock.session', JSON.stringify({ hum: 'HUM-1', email: 'member@example.com', name: 'FirstName LastName', t: 't1' }))
      localStorage.setItem('spool.mock.extra-messages', extra)
    } catch { /* about:blank */ }
  }, JSON.stringify([row]))
  await p.goto(`${srv.base}/issues`, { waitUntil: 'load' })
  await p.waitForSelector('[data-test=issues-page]', { visible: true, timeout: NAV })
  await p.addStyleTag({ content: '*, *::before { transition: none !important; animation: none !important; }' })
  p.push = (to) => p.evaluate((to) => document.querySelector('#__nuxt').__vue_app__.config.globalProperties.$router.push(to).then(() => {}), to)
  p.done = () => ctx.close()
  p.phone = phone
  return p
}
const keyShown = (p) => p.waitForFunction(() => (document.querySelector('[data-test=issues-detail-key]')?.textContent.match(/^\s*(SPL-\d+)/) || [])[1] || false, { timeout: 5000 }).then((h) => h.jsonValue())
/** A new issue with this title, open; its key. */
async function openNew(p, title) {
  await p.click('[data-test=issues-new]')
  const box = p.phone ? FIELD : '[data-test=issues-newrow-title]'
  await p.waitForSelector(box, { visible: true, timeout: 5000 })
  await p.type('[data-test=issues-new-attr_context]', 'why')
  await p.type(box, title)
  let key
  if (p.phone) {
    await p.click('[data-test=issues-create]')
    key = await keyShown(p)
  } else {
    await p.keyboard.press('Enter')
    key = await p.waitForFunction((want) => [...document.querySelectorAll('[data-test=issues-row]')].find((r) => r.querySelector('.issues-title')?.textContent.trim() === want)?.getAttribute('data-key') || false, { timeout: 5000 }, title).then((h) => h.jsonValue())
    await p.click(`[data-test=issues-row][data-key="${key}"] .issues-c-key`)
  }
  await p.waitForSelector('[data-test=issues-detail] .issues-detail-meta', { visible: true, timeout: 5000 })
  await cutAgain(p)
  return key
}
/** The title is drawn cut (nothing to wait for before SPL-9793). */
const cutAgain = async (p) => {
  await p.evaluate(() => document.activeElement?.blur())
  await until(p, () => !document.querySelector('.issues-detail-in .topic-heading__title.is-whole'))
  await frames(p)
}

/** What makes the look: computed styles of the bar, the title, Back's glyph and the line. */
const look = (p, sel) => p.evaluate((sel) => {
  const pick = (e, props, pseudo) => { const c = e && getComputedStyle(e, pseudo); return c ? Object.fromEntries(props.map((k) => [k, c[k]])) : null }
  const bar = document.querySelector(sel.bar)
  const back = bar?.querySelector('.mobile-back')
  return {
    bar: pick(bar, ['display', 'alignItems', 'backgroundColor', 'borderRadius']),
    title: pick(document.querySelector(sel.title), ['color', 'backgroundColor', 'fontSize', 'fontWeight', 'lineHeight', 'padding', 'borderWidth', 'borderRadius', 'webkitLineClamp', 'overflowWrap', 'textAlign']),
    back: pick(back, ['width', 'height', 'backgroundColor', 'borderColor', 'order']),
    glyph: pick(back?.querySelector('svg'), ['width', 'height', 'padding', 'border', 'borderRadius', 'backgroundColor', 'color', 'scale']),
    line: pick(bar, ['content', 'height', 'marginInline', 'borderInlineStart'], '::before'),
  }
}, sel)
/** The glyph with Back held down (left before the button is up, so no click), and Back's keyboard ring. */
async function states(p, sel) {
  const back = `${sel.bar} .mobile-back`
  const b = await p.$eval(back, (e) => { const r = e.getBoundingClientRect(); return { x: r.left + r.width / 2, y: r.top + r.height / 2 } }).catch(() => null)
  if (!b) return null
  await p.mouse.move(b.x, b.y)
  await p.mouse.down()
  await frames(p)
  const pressed = (await look(p, sel)).glyph
  const on = await p.$eval(back, (e) => e.matches(':active'))
  await p.mouse.move(b.x + 100, b.y + 300)
  await p.mouse.up()
  await p.keyboard.press('Shift')
  await p.focus(back)
  await frames(p)
  const ring = await p.$eval(back, (e) => { const c = getComputedStyle(e); return [c.outlineStyle, c.outlineWidth, c.outlineColor, c.outlineOffset, c.borderRadius] })
  await p.evaluate(() => document.activeElement?.blur())
  return { on, pressed, ring }
}
const allLooks = async (p, sel, themes) => {
  const out = {}
  for (const t of themes) { await setTheme(p, t); await frames(p); out[t] = { rest: await look(p, sel), ...(await states(p, sel)) } }
  return out
}
/** Boxes of the open issue's header, the title's lines and whether it is cut. */
const facts = (p) => p.evaluate((field) => {
  const root = document.querySelector('.issues-detail-in')
  const box = (e) => { const r = e?.getBoundingClientRect(); return r && r.width ? { l: r.left, r: r.right, t: r.top, b: r.bottom, w: r.width, h: r.height } : null }
  const title = root?.querySelector('.topic-heading__title')
  const f = document.querySelector(field)
  const c = title && getComputedStyle(title)
  const lines = c && Math.round((title.clientHeight - parseFloat(c.paddingTop) - parseFloat(c.paddingBottom)) / parseFloat(c.lineHeight))
  return {
    bar: box(root?.querySelector('.topic-head__bar')), back: box(root?.querySelector('.mobile-back')), title: box(title), tap: box(f?.closest('label')),
    key: box(document.querySelector('[data-test=issues-detail-key]')), acts: box(document.querySelector('[data-test=issues-detail-actions]')),
    lines, cut: Boolean(title) && title.scrollHeight > title.clientHeight + 1, value: f?.value, fields: document.querySelectorAll(field).length,
    drawn: title?.querySelector('.issue-title__text')?.textContent, vw: innerWidth, focus: document.activeElement === f,
    /* dir=rtl: the open issue's pane is 1 px narrower and scrolls sideways without SPL-9793 too, so there the page alone counts */
    noScroll: document.documentElement.scrollWidth <= innerWidth && (document.documentElement.dir === 'rtl' || !root || root.scrollWidth <= root.clientWidth),
  }
}, FIELD)
/** The title as typed, not saved. */
const typeOver = (p, text) => p.$eval(FIELD, (e, text) => { e.value = text; e.dispatchEvent(new Event('input', { bubbles: true })) }, text)

function headHolds(tag, s, rtl = false) {
  const { bar: b, back: k, title: h } = s
  ok(`${tag}: Back, 44 px, starts the bar and the title has the rest of it, 1 mm to 1 mm`,
    b && k && h && near(b.l, MM, rtl ? 1.5 : 1) && near(s.vw - b.r, MM) && k.w >= 43.5 && k.h >= 43.5 && (rtl ? near(k.r, b.r) && near(h.l, b.l) && h.r < k.l : near(k.l, b.l) && near(h.r, b.r) && h.l > k.r) && b.w - k.w - h.w <= 5.5, { b, k, h, vw: s.vw })
  ok(`${tag}: the bar is as high as Back or the title, the title's tap box 44 px, at most 2 lines, no sideways scroll`,
    b && h && near(b.h, Math.max(44, h.h)) && s.tap?.h >= 43.5 && s.lines <= 2 && s.noScroll, s)
}

async function bar(width) {
  const themes = width === 390 ? THEMES : ['light', 'dark']
  const p = await start(width)
  await openNew(p, LONG)
  const s = await facts(p)
  headHolds(`S ${width}`, s)
  ok(`S ${width}: the title is there once, 2 lines, cut; the key and the buttons are under the bar`, s.fields === 1 && s.lines === 2 && s.cut && s.key && s.acts && s.bar && s.key.t >= s.bar.b - 1 && s.acts.t >= s.bar.b - 1, s)
  for (const t of ['light', 'dark']) { await setTheme(p, t); await frames(p); await shot(p, `issue-${width}-${t}`) }
  const mine = await allLooks(p, ISSUE, themes)
  await p.push(`/lobby?topic=${TOPIC}`)
  await p.waitForSelector(TALK.title, { visible: true, timeout: 15000 })
  const talk = await allLooks(p, TALK, themes)
  await shot(p, `discussion-${width}-dark`)
  for (const t of themes) {
    ok(`S ${width} ${t}: the bar, the title, Back and the line look as in an open discussion`, talk[t].rest.bar && same(mine[t].rest, talk[t].rest), { mine: mine[t].rest, talk: talk[t].rest })
    ok(`S ${width} ${t}: so does Back pressed and focused from the keyboard`, mine[t].on && talk[t].on && !same(mine[t].pressed, mine[t].rest.glyph) && same(mine[t].pressed, talk[t].pressed) && same(mine[t].ring, talk[t].ring), { mine: mine[t], talk: talk[t] })
  }
  await p.done()
}

async function lengths() {
  const p = await start(360)
  await openNew(p, 'Short')
  const one = await facts(p)
  headHolds('T one word', one)
  ok('T one word: one line, not cut', one.lines === 1 && !one.cut, one)
  await shot(p, 'issue-360-short')
  await typeOver(p, 'word '.repeat(60).trim() + '!')
  await frames(p)
  const cut = await facts(p)
  headHolds('T 300 characters', cut)
  ok('T 300 characters: 2 lines, cut', cut.value.length === 300 && cut.lines === 2 && cut.cut, cut)
  await p.focus(FIELD)
  await until(p, () => document.querySelector('.issue-title__box.is-whole'))
  await frames(p)
  const whole = await facts(p)
  const fits = await p.$eval(FIELD, (e) => e.scrollHeight <= e.clientHeight + 1)
  ok('T 300 characters: with the focus the whole title shows, the field as high as its text', whole.lines > 2 && !whole.cut && fits && whole.noScroll, { whole, fits })
  await shot(p, 'issue-360-300-focused')
  await typeOver(p, 'x'.repeat(300))
  await cutAgain(p)
  const solid = await facts(p)
  ok('T 300 characters without a space: 2 lines, no sideways scroll', solid.lines === 2 && solid.noScroll, solid)
  await typeOver(p, LONG)
  await p.evaluate(() => { document.documentElement.dir = 'rtl' })
  await frames(p)
  headHolds('T dir=rtl', await facts(p), true)
  await shot(p, 'issue-360-rtl')
  await p.evaluate(() => { document.documentElement.dir = 'ltr'; document.documentElement.style.fontSize = '20px' })
  await frames(p)
  headHolds('T root font 20 px', await facts(p))
  await p.evaluate(() => { document.documentElement.style.fontSize = '' })
  const cdp = await p.createCDPSession()
  await cdp.send('Emulation.setEmulatedMedia', { features: [{ name: 'forced-colors', value: 'active' }] })
  await frames(p)
  const f = await p.evaluate((field) => {
    const c = (s) => { const e = document.querySelector(s); return e ? getComputedStyle(e) : {} }
    return { on: matchMedia('(forced-colors: active)').matches, fg: c('.issue-title__text').color, bg: c('.issue-title__box').backgroundColor, line: getComputedStyle(document.querySelector('.issues-detail .topic-head__bar') || document.body, '::before').borderInlineStartWidth, field: c(field).opacity }
  }, FIELD)
  ok('T forced colours: the title and the line are drawn, the title once', f.on && f.fg && f.fg !== f.bg && f.line === '1px' && f.field === '0', f)
  await shot(p, 'issue-360-forced')
  await p.done()
}

const COLOURS = ['color', 'backgroundColor']
const colours = (p, sel) => p.$eval(sel, (e, ks) => ks.map((k) => getComputedStyle(e)[k]), COLOURS).catch(() => null)
async function computer(width) {
  const p = await start(width)
  await openNew(p, LONG)
  const s = await facts(p)
  const x = await p.$('[data-testid=ui-dialog-close]').then(Boolean)
  ok(`D ${width}: the title is 2 lines, cut, there once; the X, no Back`, s.fields === 1 && s.lines === 2 && s.cut && x && !s.back && !s.bar && s.noScroll, { ...s, x })
  const mine = {}
  for (const t of THEMES) { await setTheme(p, t); await frames(p); mine[t] = { title: await colours(p, `.issues-detail-in .topic-heading__title`) }; if (['light', 'dark'].includes(t)) await shot(p, `issue-${width}-${t}`) }
  await p.click('[data-test=issues-fold-desc]')
  await p.waitForSelector('[data-test=issues-fold-title]', { visible: true, timeout: 5000 })
  for (const t of THEMES) { await setTheme(p, t); await frames(p); mine[t].fold = await colours(p, '[data-test=issues-fold-title]') }
  const fold = await p.$eval('[data-test=issues-fold-title]', (e) => { const r = e.getBoundingClientRect(); const h = e.closest('header').getBoundingClientRect(); return { inHead: r.top >= h.top && r.bottom <= h.bottom, h: r.height, w: r.width, cut: e.scrollWidth > e.clientWidth, max: innerWidth * 0.3 } })
  ok(`D ${width}: collapsed, the header's title is one line inside the header, at most 30% wide`, fold.inHead && fold.h < 30 && fold.w <= fold.max + 1 && fold.cut, fold)
  await shot(p, `issue-${width}-collapsed`)
  await p.click('[data-test=issues-fold-desc]')
  await p.keyboard.press('Escape')
  await p.push(`/lobby?topic=${TOPIC}`)
  await p.waitForSelector(TALK.title, { visible: true, timeout: 15000 })
  for (const t of THEMES) {
    await setTheme(p, t)
    await frames(p)
    const talk = await colours(p, TALK.title)
    ok(`D ${width} ${t}: the title, and the collapsed dialog's, have an open discussion's colours`, same(mine[t].title, talk) && same(mine[t].fold, talk), { mine: mine[t], talk })
  }
  await p.done()
}

/** The title in the list, as saved. */
const listed = (p, key, want) => until(p, (key, want) => [...document.querySelectorAll(`[data-test=issues-row][data-key="${key}"] .issues-title, [data-test=issues-card][data-key="${key}"] .issues-card__title`)].some((e) => e.textContent.trim() === want), key, want)
const tapTitle = async (p) => {
  const r = await p.$eval(FIELD, (e) => { const b = e.getBoundingClientRect(); return { x: b.left + b.width / 2, y: b.top + b.height / 2 } })
  if (p.phone) await p.touchscreen.tap(r.x, r.y)
  else await p.mouse.click(r.x, r.y)
}
async function edit(width) {
  const p = await start(width)
  const key = await openNew(p, 'First words')
  await tapTitle(p)
  await p.keyboard.press('End')
  await p.keyboard.type(' and more')
  const typing = await facts(p)
  ok(`E ${width}: one tap or click, then type`, typing.focus && typing.value === 'First words and more', typing)
  const ring = await p.$eval(FIELD, (e) => { const c = getComputedStyle(e); return { style: c.outlineStyle, w: c.outlineWidth, color: c.outlineColor, fg: c.color, off: c.outlineOffset } })
  ok(`E ${width}: focused, the title has the focus ring, inside its edge in its text's colour`, ring.style === 'solid' && ring.w === '2px' && ring.off === '-2px' && ring.color === ring.fg, ring)
  await shot(p, `issue-${width}-editing`)
  await p.evaluate(() => document.activeElement.blur())
  ok(`E ${width}: leaving the title saves it`, await listed(p, key, 'First words and more'))
  await p.focus(FIELD)
  await p.keyboard.press('End')
  await p.keyboard.type('!')
  await p.keyboard.press('Enter')
  const entered = await listed(p, key, 'First words and more!')
  const e = await facts(p)
  ok(`E ${width}: Enter saves it and keeps the focus, no second line`, entered && e.focus && e.value === 'First words and more!', { entered, e })
  await p.evaluate(() => { document.activeElement.select(); document.execCommand('insertText', false, 'one\ntwo') })
  const pasted = await facts(p)
  ok(`E ${width}: pasted lines become one`, pasted.value === 'one two', pasted.value)
  await longLeave(p, width, key)
  await escape(p, width, key)
  await p.done()
}
/** The title is cut again when it is left: not under the press that leaves it. */
async function longLeave(p, width, key) {
  await p.evaluate((text) => { document.activeElement.select(); document.execCommand('insertText', false, text) }, LONG)
  await frames(p)
  const at = await p.$eval('[data-test=issues-detail-rendered]', (e) => { const r = e.getBoundingClientRect(); return { x: r.left + 30, y: r.top + 10 } })
  if (p.phone) await p.touchscreen.tap(at.x, at.y)
  else await p.mouse.click(at.x, at.y, { delay: 80 })
  const opened = await p.waitForSelector('[data-test=issues-detail-body]', { visible: true, timeout: 5000 }).then(() => true, () => false)
  ok(`E ${width}: the press that leaves a long title reaches what it pressed; the title is saved`, opened && await listed(p, key, LONG), { opened })
  await cutAgain(p)
  ok(`E ${width}: left, the long title is 2 lines again`, (await facts(p)).lines === 2, await facts(p))
}
/** As before SPL-9793: Escape closes the dialog on a computer, the typed title not saved; on a phone it leaves the title, which saves it. */
async function escape(p, width, key) {
  await p.focus(FIELD)
  await p.evaluate(() => { document.activeElement.select() })
  await p.keyboard.type('Left with Escape')
  await p.keyboard.press('Escape')
  await until(p, (f, phone) => phone ? document.activeElement !== document.querySelector(f) : !document.querySelector(f), FIELD, p.phone)
  const saved = p.phone ? await listed(p, key, 'Left with Escape') : !(await listed(p, key, LONG))
  const there = await p.$(FIELD).then(Boolean)
  const focus = there && (await facts(p)).focus
  ok(`E ${width}: Escape ${p.phone ? 'leaves the title, the issue stays' : 'closes the dialog'}; the typed title is ${p.phone ? 'saved' : 'not saved'}`, saved === p.phone && there === p.phone && !focus, { saved, there, focus })
}
async function archived(width) {
  const p = await start(width)
  const key = await openNew(p, LONG)
  const before = await colours(p, '.issues-detail-in .topic-heading__title')
  await p.click('[data-test=issues-detail-archive]')
  if (!p.phone) { await p.waitForSelector('[data-testid=issues-cascade-confirm]', { visible: true, timeout: 5000 }).then((b) => b.click(), () => {}) }
  await until(p, () => !document.querySelector('[data-test=issues-detail]'))
  await p.push('/issues')
  await p.push(`/issues?issue=${key}`)
  const shown = await p.waitForSelector('[data-test=issues-detail-archived]', { visible: true, timeout: 5000 }).then(() => true, () => false)
  const s = await facts(p)
  ok(`E ${width}: an archived issue's title looks the same`, shown && before && same(await colours(p, '.issues-detail-in .topic-heading__title'), before) && s.lines === 2, { shown, before, s })
  await p.done()
}

async function fresh() {
  const p = await start(390)
  await p.click('[data-test=issues-new]')
  await p.waitForSelector(FIELD, { visible: true, timeout: 5000 })
  await p.waitForSelector(BACK, { visible: true, timeout: 5000 })
  const focused = await p.evaluate((f) => document.activeElement === document.querySelector(f), FIELD)
  await shot(p, 'issue-390-new')
  await cutAgain(p)
  const s = await facts(p)
  headHolds('N new issue', s)
  const ph = await p.$eval(FIELD, (e) => e.placeholder)
  ok('N a new issue: the title has the focus, is empty and shows its placeholder', focused && s.value === '' && ph && s.drawn === ph, { focused, value: s.value, ph, drawn: s.drawn })
  await p.click(BACK)
  await until(p, (b) => !document.querySelector(b), BACK)
  await openNew(p, 'Closed by the browser')
  await p.evaluate(() => history.back())
  ok("N the browser's Back closes the issue", await until(p, (b) => !document.querySelector(b), BACK))
  await p.done()
}

/** Text enough to scroll, to both edges of the screen, at the end of the open issue. */
const pad = (p) => p.evaluate(() => {
  const d = document.createElement('div')
  d.setAttribute('data-e2e-pad', '')
  d.style.cssText = 'flex: none; margin-inline: -12px; overflow-wrap: anywhere'
  d.textContent = 'text '.repeat(3000)
  document.querySelector('.issues-detail-in').append(d)
})
/** What is painted, where: a box is there only when its middle is hit. */
const scene = (p) => p.evaluate((field) => {
  const q = (s) => document.querySelector(s)
  const pane = q('.issues-detail')
  const head = q('.issues-detail__h')
  const bar = q('.issues-detail .topic-head__bar')
  const box = (e) => {
    const r = e?.getBoundingClientRect()
    if (!r?.width || getComputedStyle(e).visibility === 'hidden') return null
    const hit = document.elementFromPoint(r.left + r.width / 2, r.top + r.height / 2)
    return hit && (e.contains(hit) || hit.contains(e)) ? { t: Math.round(r.top * 10) / 10, l: Math.round(r.left * 10) / 10, h: Math.round(r.height * 10) / 10 } : null
  }
  const b = bar?.getBoundingClientRect()
  /* every 9 px along the 4 px above and under the bar and down its two sides: the header, never the text */
  const edge = []
  if (b) {
    for (let x = 1; x < innerWidth; x += 9) edge.push([x, b.top - 2], [x, b.bottom + 2])
    for (let y = b.top; y < b.bottom; y += 9) edge.push([1, y], [innerWidth - 1.5, y])
  }
  return {
    pane: Math.round(pane.getBoundingClientRect().top), y: Math.round(pane.scrollTop), scrolls: pane.scrollHeight > pane.clientHeight + 1,
    logo: box(q('[data-test=top-bar-logo]')), strip: box(q('[data-testid=sidebar-rail]')), bar: box(bar), back: box(bar?.querySelector('.mobile-back')),
    title: box(q(field)?.closest('label')), key: box(q('[data-test=issues-detail-key]')), acts: box(q('[data-test=issues-detail-actions]')),
    leaks: edge.filter(([x, y]) => !head.contains(document.elementFromPoint(x, y))).length, edges: edge.length,
    /* the text goes on right under the 4 px, and takes the tap there */
    under: b ? !head.contains(document.elementFromPoint(innerWidth / 2, b.bottom + 12)) : null,
    noScroll: document.documentElement.scrollWidth <= innerWidth,
  }
}, FIELD)
/** The reader's own scroll in the middle of the issue; the wait is past the bars' quiet window (400 ms). */
async function scroll(p, how, dy) {
  const at = await p.$eval('.issues-detail', (e) => { const r = e.getBoundingClientRect(); return { x: r.left + r.width / 2, y: r.top + r.height * 0.6 } })
  if (how === 'wheel') {
    await p.mouse.move(at.x, at.y)
    /* in steps, as a reader's: the state takes the first one as its start */
    for (let i = 0; i < 4; i++) { await p.mouse.wheel({ deltaY: dy / 4 }); await frames(p, 2) }
  } else {
    const cdp = await p.createCDPSession()
    const send = (type, y) => cdp.send('Input.dispatchTouchEvent', { type, touchPoints: y === undefined ? [] : [{ x: at.x, y: Math.round(y), id: 1 }] })
    await send('touchStart', at.y)
    for (let i = 1; i <= 6; i++) { await send('touchMove', at.y - (dy * i) / 6); await frames(p, 1) }
    /* the finger stops before it leaves: no fling, the scroll is as long as the swipe */
    await p.evaluate(() => new Promise((r) => setTimeout(r, 150)))
    await send('touchEnd')
    await cdp.detach()
  }
  await p.evaluate(() => new Promise((r) => setTimeout(r, 700)))
}
const KEEPS = ['logo', 'strip', 'bar', 'back', 'title', 'key', 'acts']
const sameScene = (a, b, keys = KEEPS) => keys.every((k) => !a[k] === !b[k] && (!a[k] || (near(a[k].t, b[k].t) && near(a[k].l, b[k].l) && near(a[k].h, b[k].h))))
/** Scrolled down: only Back and the title, 4 px from the screen's top (and a notch). */
const stuck = (tag, s, notch = 0) => ok(`${tag}: scrolled down, Back and the title are at the top, 4 px above and below, no text above or beside; the bars, the key and the buttons are not painted`,
  s.y > 20 && s.pane === 0 && s.bar && near(s.bar.t, 4 + notch, 0.5) && s.back && s.title && !s.logo && !s.strip && !s.key && !s.acts && s.leaks === 0 && s.edges > 80 && s.under && s.noScroll, s)
/** The whole issue passed under the header by code, 20 px a step: how often anything of it is painted over the header's box. */
const covered = (p) => p.evaluate(() => {
  const pane = document.querySelector('.issues-detail')
  const head = document.querySelector('.issues-detail__h')
  const from = pane.scrollTop
  const b = head.querySelector('.topic-head__bar').getBoundingClientRect()
  const over = new Set()
  let steps = 0
  for (let y = 0; y < 1400; y += 20, steps++) {
    pane.scrollTop = y
    for (let x = 2; x < innerWidth; x += 12) for (let v = b.top - 3; v < b.bottom + 4; v += 6) {
      const hit = document.elementFromPoint(x, v)
      if (!head.contains(hit)) over.add(`${hit?.tagName}.${hit?.className?.baseVal ?? hit?.className}`)
    }
  }
  pane.scrollTop = from
  return { steps, over: [...over] }
})
/** Down, then up a little: the whole of it is back at the same place. */
async function downUp(p, tag, how, acts = true) {
  const a = await scene(p)
  ok(`${tag}: at rest all of it is painted, 4 px above the bar`, KEEPS.every((k) => a[k] || (k === 'acts' && !acts)) && near(a.bar.t - a.pane, 4, 0.5) && a.leaks === 0, a)
  await scroll(p, how, 320)
  const b = await scene(p)
  stuck(tag, b)
  await shot(p, `${tag.replace(/\W+/g, '-')}-down`)
  await scroll(p, how, -120)
  const c = await scene(p)
  ok(`${tag}: scrolled up, all of it is painted where it was`, c.y > 20 && sameScene(a, c) && c.leaks === 0, { a, c })
  await scroll(p, how, -2000)
  const d = await scene(p)
  ok(`${tag}: at the top again, the same`, d.y === 0 && sameScene(a, d), { a, d })
}
async function sticks(width) {
  const p = await start(width)
  await openNew(p, LONG)
  await scroll(p, 'touch', 0)
  await pad(p)
  await shot(p, `W-${width}-rest`)
  for (const how of ['wheel', 'touch']) await downUp(p, `W ${width} ${how}`, how)
  const under = await covered(p)
  ok(`W ${width}: nothing of the issue is painted over the bar, wherever it is scrolled to`, under.steps === 70 && !under.over.length, under)
  /* the reader's focus in the row keeps it */
  await p.focus('[data-test=issues-detail-actions] button')
  await scroll(p, 'touch', 320)
  const f = await scene(p)
  ok(`W ${width}: a focused button's row stays under the title`, f.pane === 0 && f.bar && f.key && f.acts && !f.logo && f.leaks === 0, f)
  await p.evaluate(() => document.activeElement.blur())
  stuck(`W ${width} left`, await scene(p))
  /* editing, the whole title, with the keyboard up (a page as high as what it leaves) */
  await tapTitle(p)
  await until(p, () => document.querySelector('.issue-title__box.is-whole'))
  await p.setViewport({ width, height: 480, isMobile: true, hasTouch: true, deviceScaleFactor: 1 })
  await frames(p)
  await scroll(p, 'touch', 120)
  const e = { ...await scene(p), ...(({ focus, cut, lines }) => ({ focus, cut, lines }))(await facts(p)) }
  ok(`W ${width}: the title in editing, the keyboard up: the whole title stays at the top`, e.focus && !e.cut && e.lines > 2 && near(e.bar?.t - e.pane, 4, 0.5) && e.title && e.leaks === 0, e)
  await shot(p, `W-${width}-editing`)
  await p.setViewport({ width, height: 844, isMobile: true, hasTouch: true, deviceScaleFactor: 1 })
  await cutAgain(p)
  await scroll(p, 'touch', -3000)
  await scroll(p, 'touch', 320)
  stuck(`W ${width} again`, await scene(p))
  await p.tap(BACK)
  ok(`W ${width}: Back, scrolled down, goes to the list with its bars`, await until(p, (b) => !document.querySelector(b) && !document.querySelector('.spool-shell[data-mobile-strip-hidden]'), BACK))
  await p.done()
}
async function sticksToo() {
  const p = await start(390)
  const key = await openNew(p, 'Short')
  await p.setViewport({ width: 390, height: 3000, isMobile: true, hasTouch: true, deviceScaleFactor: 1 })
  const a = await scene(p)
  await scroll(p, 'touch', 300)
  await scroll(p, 'wheel', 300)
  const b = await scene(p)
  ok('W short: an issue with nothing to scroll keeps everything', !a.scrolls && KEEPS.every((k) => a[k]) && sameScene(a, b), { a, b })
  await p.setViewport({ width: 390, height: 844, isMobile: true, hasTouch: true, deviceScaleFactor: 1 })
  await pad(p)
  await p.evaluate(() => { document.documentElement.dir = 'rtl' })
  await frames(p)
  await downUp(p, 'W rtl', 'touch')
  await p.evaluate(() => { document.documentElement.dir = 'ltr' })
  const cdp = await p.createCDPSession()
  const notch = await cdp.send('Emulation.setSafeAreaInsetsOverride', { insets: { top: 47 } }).then(() => true, () => false)
  if (notch) {
    await scroll(p, 'touch', 320)
    stuck('W notch', await scene(p), 47)
    await shot(p, 'W-notch')
    await scroll(p, 'touch', -2000)
    await cdp.send('Emulation.setSafeAreaInsetsOverride', { insets: {} })
  } else console.log('  SKIP W notch: this Chrome has no setSafeAreaInsetsOverride')
  await p.click('[data-test=issues-detail-archive]')
  await until(p, () => !document.querySelector('[data-test=issues-detail]'))
  await p.push('/issues')
  await p.push(`/issues?issue=${key}`)
  await p.waitForSelector('[data-test=issues-detail-archived]', { visible: true, timeout: 5000 })
  await pad(p)
  await downUp(p, 'W archived', 'touch')
  await p.click(BACK)
  await until(p, (b) => !document.querySelector(b), BACK)
  await p.click('[data-test=issues-new]')
  await p.waitForSelector(BACK, { visible: true, timeout: 5000 })
  await cutAgain(p)
  await pad(p)
  await downUp(p, 'W new', 'touch', false)
  await p.done()
}
async function sticksNot() {
  const p = await start(1440)
  await openNew(p, LONG)
  await pad(p)
  const read = () => p.evaluate(() => ({ head: Boolean(document.querySelector('.issues-detail__h')), logo: document.querySelector('[data-test=top-bar-logo]')?.getBoundingClientRect().top, acts: document.querySelector('[data-test=issues-detail-actions]')?.getBoundingClientRect().top, title: document.querySelector('.issues-detail-in .topic-heading__title').getBoundingClientRect().top }))
  const a = await read()
  const at = await p.$eval('.issues-detail-in', (e) => { const r = e.getBoundingClientRect(); return { x: r.left + r.width / 2, y: innerHeight / 2 } })
  await p.mouse.move(at.x, at.y)
  await p.mouse.wheel({ deltaY: 320 })
  const moved = await until(p, (t) => document.querySelector('.issues-detail-in .topic-heading__title').getBoundingClientRect().top < t - 100, a.title)
  const b = await read()
  ok('W 1440: on a computer the title scrolls with the text and the header of the dialog stays, as before', !a.head && moved && a.logo === b.logo && a.acts === b.acts, { a, b })
  await p.done()
}

const srv = await startServer()
const browser = await launch()
try {
  const groups = {
    S: [() => bar(360), () => bar(390)],
    T: [lengths],
    D: [() => computer(1440), () => computer(1024)],
    E: [() => edit(390), () => edit(1440), () => archived(390), () => archived(1440)],
    N: [fresh],
    W: [() => sticks(360), () => sticks(390), sticksToo, sticksNot],
  }
  for (const [k, runs] of Object.entries(groups)) {
    if (process.env.ONLY && !process.env.ONLY.includes(k)) continue
    for (const run of runs) await run().catch((e) => ok(`${k} ends without an error`, false, String(e?.stack || e).slice(0, 400)))
  }
} finally {
  await browser.close()
  await srv.stop()
}
const failed = results.filter((r) => !r.ok)
console.log(`\nopen-issue-title: ${results.length - failed.length}/${results.length} passed`)
process.exit(failed.length || !results.length ? 1 : 0)
