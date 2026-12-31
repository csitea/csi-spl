// SPL-10280 (owner HUM-10, t1 ca30bb92 msgs 2857f27c, c90c63b9): every title in
// the accent's colours, and the round Back / X on it, has one light depth
// (main.css): the same shadow at rest, a stronger one under the mouse, pressed
// in where a click does something. Real browser, mock tenant, 360 and 1440 px:
// each place has the shared shadow in each state, its fill (the contrast) and
// the boxes of bar, title and button do not change; a touch screen has no hover;
// "reduce motion" moves nothing.
//   BASE_URL=<generated mock bundle> node tests/e2e/title-bar-depth.test.mjs
import puppeteer from 'puppeteer-core'
import { startServer } from './lib/server.mjs'
import { CHROME_LAUNCH_ARGS } from './lib/viewport.mjs'

const TOPIC = 'c8c8c8c8-c8c8-4c8c-8c8c-c8c8c8c8c8c8'
const TALK = '[data-test=topic-section] .topic-head__bar'
const FEED = '[data-test=feed-header-bar]'
/* name, path, the bar, what a click on it presses ('' = nothing), a sidebar tab or a calendar view to open */
const BOTH = [
  ['discussion', `/lobby?topic=${TOPIC}`, TALK, '[data-test=topic-heading]'],
  ['channel', '/channel/alerts', FEED, ''],
  ['conversation', '/dm/CLE-11%40box-desk', FEED, ''],
  ['channel-list', '/', '#sidebar-panel-channels .list-head', '[data-testid=channels-subtab-tags]', 'channels'],
  ['messages-list', '/', '#sidebar-panel-dm .list-head', '[data-testid=sidebar-help-dm]', 'dm'],
]
const PLACES = {
  1440: [...BOTH,
    ['issue', '/issues', '.issues-detail__title > .topic-heading__title', '.issue-title__text'],
    ['calendar-day', '/calendar', '.cal-tabs__range--day', '', 'day']],
  360: [...BOTH,
    ['issue', '/issues', '.issues-detail .topic-head__bar', '.issue-title'],
    ['calendar-day', '/calendar', '[data-test=calphone-title-bar]', '[data-test=calphone-title]', 'day'],
    ['calendar-month', '/calendar', '[data-test=calphone-month-agenda-title]', '', 'month']],
}
let failed = 0
const ok = (name, pass, ev) => { if (!pass) failed++; console.log(`  ${pass ? 'OK  ' : 'FAIL'} ${name}${pass ? '' : ' ' + JSON.stringify(ev)}`) }
const frames = (p) => p.evaluate(() => new Promise((r) => requestAnimationFrame(() => requestAnimationFrame(r))))

async function open(width, [, path, bar, , part], media = []) {
  const touch = width < 821
  const p = await (await browser.createBrowserContext()).newPage()
  await p.setViewport({ width, height: 844, isMobile: touch, hasTouch: touch })
  await p.emulateMediaFeatures(media)
  await p.evaluateOnNewDocument((id, view) => {
    try {
      localStorage.setItem('spool.mock.session', JSON.stringify({ hum: 'HUM-1', email: 'member@example.com', name: 'FirstName LastName', t: 't1' }))
      localStorage.setItem('spool.mock.extra-messages', JSON.stringify([{ msg_id: 'd1d8d8d8-d8d8-4d8d-8d8d-d8d8d8d8d8d8', task_id: id, ts: '2026-12-05T09:00:00Z', from: 'HUM-1', from_box: 'box-wui', to: '@channel', channel: 'lobby', kind: 'note', is_parent: 1, body: 'An open discussion with a title that takes two lines on the screen of a phone' }]))
      localStorage.setItem('spool-calendar-phone-view', view)
    } catch { /* about:blank */ }
  }, TOPIC, part || '')
  await p.goto(srv.base + (path.includes('topic=') ? '/lobby' : path), { waitUntil: 'networkidle2', timeout: 90000 })
  await p.addStyleTag({ content: '*, *::before { transition: none !important; animation: none !important; }' })
  const push = (to) => p.evaluate((to) => { document.querySelector('#__nuxt').__vue_app__.config.globalProperties.$router.push(to) }, to)
  if (path.includes('topic=')) await push(path)
  if (path === '/') await p.click(`[data-testid=sidebar-tab-${part}]`)
  if (path === '/issues') { /* the mock has none: a new one; a phone's form has the bar */
    await (await p.waitForSelector('[data-test=issues-new]', { visible: true, timeout: 20000 })).click()
    if (!touch) {
      await (await p.waitForSelector('[data-test=issues-new-attr_context]', { visible: true })).type('why')
      await p.type('[data-test=issues-newrow-title]', 'An open issue')
      await p.keyboard.press('Enter')
      await (await p.waitForSelector('[data-test=issues-row] .issues-c-key', { visible: true, timeout: 20000 })).click()
    }
  }
  if (part === 'day' && !touch) await (await p.waitForSelector('[data-test=calendar-view-day]', { visible: true, timeout: 20000 })).click()
  await p.waitForSelector(bar, { visible: true, timeout: 20000 })
  await frames(p)
  return p
}
const read = (p, bar) => p.evaluate((bar) => {
  const e = [...document.querySelectorAll(bar)].find((x) => x.getClientRects().length)
  const btn = [...e.querySelectorAll('.mobile-back, .topic-close')].find((x) => x.getClientRects().length)
  const css = (x) => x && getComputedStyle(x)
  const box = (x) => { const r = x.getBoundingClientRect(); return [r.left, r.top, r.width, r.height].map((n) => Math.round(n * 100) / 100).join() }
  const g = btn?.querySelector('.ui-icon')
  return { bar: css(e).boxShadow, fill: css(e).backgroundColor, btn: g ? css(g).boxShadow : null, scale: css(g)?.scale, boxes: [e, btn, ...e.querySelectorAll('.topic-heading__title, h2, button:not(.mobile-back, .topic-close)')].filter(Boolean).map(box).join(' ') }
}, bar)
/** the state with the mouse at `sel`: over it, and held down (left before it is up: no click) */
async function under(p, bar, sel) {
  const h = (await p.evaluateHandle((bar, sel) => { const e = [...document.querySelectorAll(bar)].find((x) => x.getClientRects().length); return sel ? [...e.querySelectorAll(sel), e.closest(sel)].find((x) => x?.getClientRects().length) : e }, bar, sel)).asElement()
  const b = await h.boundingBox()
  await p.mouse.move(b.x + b.width / 2, b.y + b.height / 2)
  await frames(p)
  const hover = await read(p, bar)
  await p.mouse.down()
  await frames(p)
  const pressed = await read(p, bar)
  await p.mouse.move(2, 840)
  await p.mouse.up()
  await p.evaluate(() => { document.activeElement?.blur(); getSelection().removeAllRanges() })
  await frames(p)
  return { hover, pressed }
}

const srv = await startServer()
const browser = await puppeteer.launch({ executablePath: process.env.CHROME_PATH || '/usr/bin/google-chrome', headless: true, args: CHROME_LAUNCH_ARGS })
try {
  let one /* the first place's shadows: every other one has the same */
  for (const width of [1440, 360]) for (const place of PLACES[width]) {
    const [name, , bar, press] = place
    const tag = `${width} ${name}`
    const p = await open(width, place)
    const rest = await read(p, bar)
    const on = await under(p, bar, press)
    const btn = rest.btn === null ? null : await under(p, bar, '.mobile-back, .topic-close')
    one ??= { rest, on, btn }
    const hover = width > 820 ? one.on.hover.bar : one.rest.bar
    ok(`${tag}: at rest the shared shadow`, rest.bar !== 'none' && rest.bar === one.rest.bar, rest)
    ok(`${tag}: ${width > 820 ? 'under the mouse another one' : 'a touch screen has no hover look'}`, on.hover.bar === hover && (width < 821 || hover !== rest.bar), on.hover)
    ok(`${tag}: ${press ? 'pressed in' : 'a click does nothing, so nothing is pressed in'}`, press ? on.pressed.bar === one.on.pressed.bar && ![rest.bar, one.on.hover.bar].includes(on.pressed.bar) : on.pressed.bar === hover, on.pressed)
    if (width < 821 && !name.endsWith('month') && !name.endsWith('list')) ok(`${tag}: Back is there`, btn)
    if (btn) ok(`${tag}: the round button has the shared shadow, pressed in under the finger`, rest.btn !== 'none' && rest.btn === one.rest.btn && btn.pressed.btn === one.btn.pressed.btn && btn.pressed.btn !== rest.btn && (width < 821) === (btn.hover.btn === rest.btn), { rest, btn })
    const all = [on.hover, on.pressed, ...(btn ? [btn.hover, btn.pressed] : [])]
    ok(`${tag}: no box moves and the fill stays`, all.every((s) => s.boxes === rest.boxes && s.fill === rest.fill), { rest, all })
    await p.browserContext().close()
  }
  const calm = await open(360, PLACES[360][0], [{ name: 'prefers-reduced-motion', value: 'reduce' }])
  const held = (await under(calm, TALK, '.mobile-back')).pressed
  ok('360 reduce motion: Back is pressed in and does not move', held.btn === one.btn.pressed.btn && held.scale === '1', held)
} finally {
  await browser.close()
  await srv.stop?.()
}
console.log(failed ? `title-bar-depth: ${failed} FAILED` : 'title-bar-depth: all passed')
process.exit(failed ? 1 : 0)
