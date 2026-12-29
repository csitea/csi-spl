// Spec 196 row T5a (SPL-6936; owner HUM-10, t1 ec5e6237): the Channels
// section of the left panel is two tabs, Channels | Tags (owner msg
// 96b28f4b: the label is "Tags", not "Topic tags"). The Tags list is the
// workspace's used tags, ordered by use and by the reader's
// Message order (D5: most used at the top for newest-first, at the bottom
// for newest-last, DOM order = reading order). A row opens /tag/<slug>; its
// + / ✓ (and Ctrl / Cmd + click, and Space on a focused row) adds or removes
// the tag in the AND filter /tag/<a>,<b> (form 115fd5b2 #4B).
//
// Checks, at 1440 px and 390 px (a phone, 44 px targets):
//   tabs       the tab list, Channels selected on /, the Channels list and
//              its + unchanged; Tags shows the tags and hides both
//   order      newest-first: billing 3, q4-plan 2, zeta 1 top to bottom
//              (topic counts; each row reads its message total, SPL-8193);
//              newest-last: the same reversed (red control: drop the
//              displayOrder reversal in SidebarTopicTags.vue -> FAILS)
//   AND        a row click opens /tag/billing, marked active; + adds
//              q4-plan (/tag/billing,q4-plan); Ctrl+click adds / removes;
//              the last tag off leaves /tag/ for a channel or the lobby
//   keys       ArrowLeft / Right / Home / End on the tabs; ArrowDown / Up /
//              Home / End on the rows; Space toggles; Enter opens
//   route      a /tag/ page selects Tags, a channel selects Channels
//   empty      no tagged topic: the empty line
//   box        (SPL-9840, owner t1 88cf7e74 msgs 6debf6af, 870c3145) the row of
//              the tabs is the box of an open discussion's title: its colours,
//              Back and line in all 7 themes, read in the same page; the chosen
//              tab has Back's fill and sign; 1 mm to 1 mm, 4 px above and under;
//              44 px targets, no sideways scroll at 360 px with long words, rtl;
//              a computer: the same colours, no Back, no taller than it was (50 px)
//   tips       (SPL-9913, owner t1 88cf7e74 msg c2e5e45a) a phone: a tap on a
//              tab, on the chosen one too, and a scroll after it open no help
//              though the browser keeps :hover on the tab; a computer: the
//              pointer opens a tab's help, leaving closes it, also after a click
//   scroll     a phone, a swipe and a wheel over both lists: down, the logo bar
//              and the strip go and the box stays, 4 px from the top, live; up,
//              all are back where they were; a scroll by code and a short list
//              move nothing; a tab tapped while they are away brings them back
//   turn       (W1) the bars away in landscape, the phone turned to portrait
//              where the list fits: they are back; a resize that leaves the
//              list scrolling (the browser bar, the keyboard) keeps them away
//              and a window widened past 820 px and back shows them again
//   messages   (SPL-9899, owner t1 88cf7e74 msg cd4230ba) the title of Messages
//              is on the box of the Channels tabs: same place, height, colours,
//              Back and line in all 7 themes; a channel's title in weight, and in
//              size on a phone (on a computer the tabs' size); long words in every language, rtl, a narrow sidebar,
//              forced colours; its help opens by pointer, keyboard and tap,
//              whole, and a tap elsewhere or a swipe over the list closes it;
//              the bars go and come back over its list as over Channels
//
// The /tag/[slug] page is row T5b; until it lands this test adds a blank
// route for /tag/:slug in the page's own router, so the shell (and this
// sidebar) stays up on /tag/<a>,<b>. Once T5b's page is there, it is used.
//
//   BASE_URL=<generated mock bundle> [ONLY=list,box,keys,tips,scroll,turn,messages] [SHOT_DIR=<dir>] node tests/e2e/topic-tags-sidebar.test.mjs
import { createRequire } from 'node:module'
import { pathToFileURL } from 'node:url'
import { startServer } from './lib/server.mjs'
import { CHROME_LAUNCH_ARGS } from './lib/viewport.mjs'

const NAV = Number(process.env.NAV_TIMEOUT ?? 90000)
const STEP = 15000
const TAGS = {
  'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa': ['billing', 'q4-plan', 'zeta'],
  'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb': ['billing', 'q4-plan'],
  'ffffffff-ffff-4fff-8fff-ffffffffffff': ['billing'],
}
const results = []
function check(name, pass, ev) {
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
      return puppeteer.launch({ executablePath: process.env.CHROME_PATH || '/usr/bin/google-chrome', headless: true, defaultViewport: null, args: CHROME_LAUNCH_ARGS })
    } catch { /* try the next spec */ }
  }
  throw new Error('puppeteer-core not resolvable: set PUPPETEER_CORE')
}

const sleep = (ms) => new Promise((r) => setTimeout(r, ms))
/* read until want(value) holds or ms pass; the last read is returned either way */
async function until(read, want, ms = STEP) {
  const t0 = Date.now()
  let v = await read()
  while (!want(v) && Date.now() - t0 < ms) {
    await sleep(100)
    v = await read()
  }
  return v
}

const ROW = '#channels-subpanel-tags a.nav-item[data-tag]'
const tagOrder = (p) => p.$$eval(ROW, (els) => els.filter((el) => el.getClientRects().length).map((el) => el.dataset.tag))
const counts = (p) => p.$$eval('[data-testid=topic-tag-count] [aria-hidden=true]', (els) => els.map((el) => el.textContent.trim()))
const path = (p) => p.evaluate(() => decodeURIComponent(location.pathname))
const shown = (p, sel) => p.evaluate((sel) => {
  const el = document.querySelector(sel)
  return Boolean(el && el.getClientRects().length && getComputedStyle(el).visibility !== 'hidden')
}, sel)
const selected = (p) => p.$$eval('[data-testid=channels-subtabs] [role=tab]', (els) => els.filter((el) => el.getAttribute('aria-selected') === 'true').map((el) => el.dataset.testid))
const pressed = (p) => p.$$eval('[data-testid=topic-tag-row]', (els) => els.filter((el) => el.querySelector('[data-testid=topic-tag-toggle]')?.getAttribute('aria-pressed') === 'true').map((el) => el.dataset.tag))
const current = (p) => p.$$eval(`${ROW}[aria-current=page]`, (els) => els.map((el) => el.dataset.tag))
const focused = (p) => p.evaluate(() => document.activeElement?.dataset?.tag || document.activeElement?.id || '')
const toggleOf = (slug) => `[data-testid=topic-tag-row][data-tag="${slug}"] [data-testid=topic-tag-toggle]`
const rowOf = (slug) => `${ROW}[data-tag="${slug}"]`

/** T5b's page may not exist yet: give /tag/:slug a blank page so the shell stays */
const stubTagRoute = (p) => p.evaluate(() => {
  const router = document.querySelector('#__nuxt').__vue_app__.config.globalProperties.$router
  if (router.resolve('/tag/x').matched.length) return 'kept'
  router.addRoute({ path: '/tag/:slug', component: { render: () => null } })
  return 'added'
})
const push = (p, to) => p.evaluate((to) => document.querySelector('#__nuxt').__vue_app__.config.globalProperties.$router.push(to), to)
/** A signed-in member: the Message order rides the session's claims (as message-order.test.mjs) */
const signIn = (p) => p.evaluate(() => {
  const session = document.querySelector('#__nuxt')?.__vue_app__?.config?.globalProperties?.$pinia?._s.get('session')
  if (!session) return false
  session.adopt({ hum: 'HUM-1', email: 'member@example.com', name: 'FirstName LastName', t: 't1' })
  return true
})
const setOrder = (p, order) => p.evaluate((order) => {
  document.querySelector('#__nuxt').__vue_app__.config.globalProperties.$pinia._s.get('session').setViewPref('message_order', order)
}, order)

async function open(browser, width, height, seed) {
  const p = await browser.newPage()
  await p.setViewport(width < 821 ? { width, height, isMobile: true, hasTouch: true } : { width, height })
  await p.evaluateOnNewDocument((tags) => { try { localStorage.setItem('spool.mock.topic-tags', JSON.stringify(tags)) } catch { /* no storage: the checks fail */ } }, seed)
  await p.goto(server.base + '/', { waitUntil: 'networkidle2', timeout: NAV })
  await p.waitForSelector('[data-testid=channels-subtabs]', { visible: true, timeout: STEP }).catch(() => null)
  check(`${width}: signed in`, await signIn(p))
  return p
}

async function tabsAndOrder(p) {
  const tabs = await p.$$eval('[data-testid=channels-subtabs] [role=tab]', (els) => els.map((el) => el.dataset.testid)).catch(() => [])
  check('the Channels section carries two tabs, Channels | Tags', tabs.join(',') === 'channels-subtab-channels,channels-subtab-tags', tabs)
  const tabName = await p.$eval('[data-testid=channels-subtab-tags]', (el) => el.textContent.trim()).catch(() => '')
  check('the tags tab reads "Tags" (owner msg 96b28f4b)', tabName === 'Tags', tabName)
  const listName = await p.$eval('[data-testid=channels-subtabs]', (el) => el.getAttribute('aria-label')).catch(() => '')
  check('the tab list is named "Channels or tags"', listName === 'Channels or tags', listName)
  check('/ opens on Channels', (await selected(p)).join() === 'channels-subtab-channels')
  const channelRows = await p.$$eval('#channels-subpanel-channels a.nav-item[data-key]', (els) => els.filter((el) => el.getClientRects().length).length)
  check('Channels tab unchanged: the channel rows are listed', channelRows > 0, channelRows)
  check('Channels tab unchanged: the + new channel is there', await shown(p, '[data-testid=create-channel]'))
  check('no tag code built before the tab opens (lazy)', !(await p.$('#channels-subpanel-tags')))
  await p.click('[data-testid=channels-subtab-tags]')
  check('Tags selected after a click', (await until(() => selected(p), (s) => s.join() === 'channels-subtab-tags')).join() === 'channels-subtab-tags')
  const first = await until(() => tagOrder(p), (o) => o.length === 3)
  check('newest-first: most used at the top (billing, q4-plan, zeta)', first.join() === 'billing,q4-plan,zeta', first)
  // SPL-8193: a row reads the messages summed over its topics (no read mark
  // seeded, so no new part): billing 6, q4-plan 5, zeta 1; the topic count
  // (3, 2, 1) still orders the rows and is named for a screen reader.
  check('each row shows its topics\' message total', (await counts(p)).join() === '6,5,1', await counts(p))
  check('the channel list is hidden', !(await shown(p, '#channels-subpanel-channels')))
  check('no + new channel on Tags (tags are made on a topic)', !(await shown(p, '[data-testid=create-channel]')))
  await setOrder(p, 'newest-last')
  const last = await until(() => tagOrder(p), (o) => o[0] === 'zeta')
  check('newest-last: most used at the bottom (zeta, q4-plan, billing)', last.join() === 'zeta,q4-plan,billing', last)
  await setOrder(p, 'newest-first')
  await until(() => tagOrder(p), (o) => o[0] === 'billing')
}

async function andFilter(p, browser) {
  check('the /tag/ page route is there (T5b) or stubbed for this test', ['kept', 'added'].includes(await stubTagRoute(p)))
  await p.click(rowOf('billing'))
  check('a row click opens /tag/billing', (await until(() => path(p), (v) => v === '/tag/billing')) === '/tag/billing', await path(p))
  check('the open tag is the active row (aria-current, ✓ pressed)', (await until(() => current(p), (c) => c.join() === 'billing')).join() === 'billing' && (await pressed(p)).join() === 'billing')
  check('its toggle is named for removal', (await p.$eval(toggleOf('billing'), (el) => el.getAttribute('aria-label'))).includes('Remove'))
  await p.click(toggleOf('q4-plan'))
  check('+ adds q4-plan to the AND filter', (await until(() => path(p), (v) => v === '/tag/billing,q4-plan')) === '/tag/billing,q4-plan', await path(p))
  check('both active tags pressed', (await until(() => pressed(p), (s) => s.length === 2)).sort().join() === 'billing,q4-plan')
  const tabsBefore = (await browser.pages()).length
  await p.keyboard.down('Control')
  await p.click(rowOf('zeta'))
  await p.keyboard.up('Control')
  check('Ctrl+click adds zeta', (await until(() => path(p), (v) => v === '/tag/billing,q4-plan,zeta')) === '/tag/billing,q4-plan,zeta', await path(p))
  check('... and opens no new tab', (await browser.pages()).length === tabsBefore)
  await p.keyboard.down('Meta')
  await p.click(rowOf('billing'))
  await p.keyboard.up('Meta')
  check('Cmd+click removes billing', (await until(() => path(p), (v) => v === '/tag/q4-plan,zeta')) === '/tag/q4-plan,zeta', await path(p))
  await p.click(toggleOf('q4-plan'))
  await until(() => path(p), (v) => v === '/tag/zeta')
  await p.click(toggleOf('zeta'))
  const left = await until(() => path(p), (v) => !v.startsWith('/tag'))
  check('the last tag off leaves the filter for a channel or the lobby', /^\/(channel\/[^/]+|lobby)$/.test(left), left)
  check('that channel page selects the Channels tab', (await until(() => selected(p), (s) => s.join() === 'channels-subtab-channels')).join() === 'channels-subtab-channels')
  await push(p, '/tag/q4-plan')
  check('a /tag/ page selects the Tags tab', (await until(() => selected(p), (s) => s.join() === 'channels-subtab-tags')).join() === 'channels-subtab-tags')
}

async function keys(p) {
  await push(p, '/')
  await p.click('[data-testid=channels-subtab-tags]')
  await p.focus('[data-testid=channels-subtab-tags]')
  await p.keyboard.press('ArrowLeft')
  check('tabs: ArrowLeft moves to Channels, focus follows', (await selected(p)).join() === 'channels-subtab-channels' && (await until(() => focused(p), (f) => f === 'channels-subtab-channels')) === 'channels-subtab-channels')
  await p.keyboard.press('End')
  check('tabs: End selects Tags', (await selected(p)).join() === 'channels-subtab-tags' && (await until(() => focused(p), (f) => f === 'channels-subtab-tags')) === 'channels-subtab-tags')
  await p.keyboard.press('Home')
  check('tabs: Home selects Channels', (await selected(p)).join() === 'channels-subtab-channels')
  await p.keyboard.press('ArrowRight')
  check('tabs: only the selected tab is in the Tab order', await p.$$eval('[data-testid=channels-subtabs] [role=tab]', (els) => els.map((el) => el.tabIndex).join()) === '-1,0')
  await until(() => tagOrder(p), (o) => o.length === 3)
  await p.focus(rowOf('billing'))
  const from = await path(p)
  await p.keyboard.press('ArrowDown')
  check('rows: ArrowDown moves to the next tag (no navigation)', await focused(p) === 'q4-plan' && await path(p) === from, [await focused(p), from, await path(p)])
  await p.keyboard.press('End')
  check('rows: End to the last', await focused(p) === 'zeta')
  await p.keyboard.press('ArrowUp')
  check('rows: ArrowUp to the previous', await focused(p) === 'q4-plan')
  await p.keyboard.press('Home')
  check('rows: Home to the first', await focused(p) === 'billing')
  await p.keyboard.press('Space')
  check('rows: Space toggles the tag into the filter', (await until(() => path(p), (v) => v === '/tag/billing')) === '/tag/billing', await path(p))
  await p.focus(rowOf('zeta'))
  await p.keyboard.press('Enter')
  check('rows: Enter opens that tag', (await until(() => path(p), (v) => v === '/tag/zeta')) === '/tag/zeta', await path(p))
}

async function phone(browser) {
  const p = await open(browser, 390, 740, TAGS)
  const tabBox = await p.$$eval('[data-testid=channels-subtabs] [role=tab]', (els) => els.map((el) => Math.round(el.getBoundingClientRect().height)))
  check('390: both tabs are 44 px targets', tabBox.length === 2 && tabBox.every((h) => h >= 44), tabBox)
  await p.tap('[data-testid=channels-subtab-tags]')
  const order = await until(() => tagOrder(p), (o) => o.length === 3)
  check('390: the tag list shows, most used first', order.join() === 'billing,q4-plan,zeta', order)
  const rows = await p.$$eval(ROW, (els) => els.map((el) => Math.round(el.getBoundingClientRect().height)))
  check('390: tag rows are 44 px targets', rows.length === 3 && rows.every((h) => h >= 44), rows)
  const toggles = await p.$$eval('[data-testid=topic-tag-toggle]', (els) => els.map((el) => { const r = el.getBoundingClientRect(); return [Math.round(r.width), Math.round(r.height)] }))
  check('390: every + / ✓ is always shown and a 44 px target', toggles.length === 3 && toggles.every(([w, h]) => w >= 44 && h >= 44), toggles)
  check('390: the /tag/ page route is there (T5b) or stubbed', ['kept', 'added'].includes(await stubTagRoute(p)))
  await p.tap(toggleOf('q4-plan'))
  check('390: a + tap opens /tag/q4-plan', (await until(() => path(p), (v) => v === '/tag/q4-plan')) === '/tag/q4-plan', await path(p))
  if (process.env.SHOT_DIR) await p.screenshot({ path: `${process.env.SHOT_DIR}/topic-tags-sidebar-390.png` })
  await p.close()
}

const MM = 96 / 25.4
const THEMES = ['dark', 'light', 'light-violet', 'light-green', 'light-yellow', 'light-orange', 'light-red']
const TOPIC = 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa'
const MANY = { [TOPIC]: Array.from({ length: 40 }, (_, i) => `tag-${String(i).padStart(2, '0')}`) }
const HEAD = '#sidebar-panel-channels .sidebar-head'
const TALK = '[data-test=topic-section] .topic-head__bar'
const TITLE = '[data-test=topic-section] [data-test=topic-heading]'
const near = (a, b, tol = 1) => Number.isFinite(a) && Math.abs(a - b) <= tol
const frames = (p) => p.evaluate(() => new Promise((r) => requestAnimationFrame(() => requestAnimationFrame(() => r()))))
const shot = (p, name) => (process.env.SHOT_DIR ? p.screenshot({ path: `${process.env.SHOT_DIR}/channels-head-${name}.png` }) : null)

/** the computed look of a title box: its fill, Back's button, the line */
const look = (p, sel) => p.evaluate((sel) => {
  const pick = (e, props, pseudo) => { const c = e && getComputedStyle(e, pseudo); return c ? props.map((k) => c[k]) : null }
  const bar = document.querySelector(sel)
  const back = bar?.querySelector('.mobile-back')
  return {
    bar: pick(bar, ['display', 'alignItems', 'backgroundColor', 'borderRadius']),
    back: pick(back, ['width', 'height', 'backgroundColor', 'borderColor', 'order']),
    glyph: pick(back?.querySelector('svg'), ['width', 'height', 'border', 'borderRadius', 'backgroundColor', 'color']),
    line: pick(bar, ['content', 'height', 'marginInline', 'borderInlineStart'], '::before'),
  }
}, sel)

/** boxes, colours and WCAG contrasts of the tabs' row, painted by the browser */
const headFacts = (p) => p.evaluate((HEAD) => {
  const ctx = Object.assign(document.createElement('canvas'), { width: 1, height: 1 }).getContext('2d', { willReadFrequently: true })
  const lum = (c) => {
    ctx.clearRect(0, 0, 1, 1); ctx.fillStyle = '#000'; ctx.fillStyle = c; ctx.fillRect(0, 0, 1, 1)
    const [r, g, b] = [...ctx.getImageData(0, 0, 1, 1).data].map((v) => { const s = v / 255; return s <= 0.04045 ? s / 12.92 : ((s + 0.055) / 1.055) ** 2.4 })
    return 0.2126 * r + 0.7152 * g + 0.0722 * b
  }
  const cr = (a, b) => { const [x, y] = [lum(a), lum(b)].sort((m, n) => n - m); return Math.round((x + 0.05) / (y + 0.05) * 100) / 100 }
  const box = (e) => { const r = e?.getBoundingClientRect(); return r && r.width ? { l: r.left, r: r.right, t: r.top, b: r.bottom, w: r.width, h: r.height } : null }
  const head = document.querySelector(HEAD)
  const plus = head.querySelector('[data-testid=create-channel]')
  const tap = plus && getComputedStyle(plus, '::before')
  const tabs = [...head.querySelectorAll('[role=tab]')].map((e) => {
    const c = getComputedStyle(e)
    return { on: e.ariaSelected === 'true', box: box(e), color: c.color, fill: c.backgroundColor, weight: c.fontWeight, cut: e.scrollWidth > e.clientWidth }
  })
  const fill = getComputedStyle(head).backgroundColor
  const on = tabs.find((t) => t.on)
  const off = tabs.find((t) => !t.on)
  const list = [...document.querySelectorAll('#sidebar-panel-channels .sidebar-scroll')].find((e) => e.getClientRects().length)
  return {
    vw: innerWidth, head: box(head), back: box(head.querySelector('.mobile-back')), plus: box(plus), list: box(list), fill, on, off,
    tap: tap && tap.content !== 'none' ? Math.min(parseFloat(tap.width), parseFloat(tap.height)) : 0,
    text: { on: cr(on.color, on.fill), off: cr(off.color, fill) },
    sign: plus && box(plus) ? { edge: cr(getComputedStyle(plus).borderTopColor, fill), glyph: cr(getComputedStyle(plus).color, getComputedStyle(plus).backgroundColor) } : null,
    noScroll: document.documentElement.scrollWidth <= innerWidth && head.scrollWidth <= head.clientWidth,
  }
}, HEAD)

/** the page with a discussion open, then the channel list with a way back (Back is drawn) */
async function talkThenList(p, seen) {
  await push(p, `/lobby?topic=${TOPIC}`)
  await p.waitForSelector(TITLE, { visible: true, timeout: STEP })
  const talk = {}
  for (const t of THEMES) { await seen(t); talk[t] = { look: await look(p, TALK), text: await p.$eval(TITLE, (e) => [getComputedStyle(e).color, getComputedStyle(e).backgroundColor]) } }
  await push(p, '/')
  await p.waitForSelector(HEAD, { visible: true, timeout: STEP })
  await frames(p)
  return talk
}

async function boxLook(browser, width) {
  const phone = width < 821
  const p = await open(browser, width, phone ? 844 : 900, TAGS)
  await p.addStyleTag({ content: '*, *::before { transition: none !important; animation: none !important; }' })
  const theme = async (t) => { await p.evaluate((t) => document.documentElement.setAttribute('data-theme', t), t); await frames(p) }
  const talk = await talkThenList(p, theme)
  for (const t of THEMES) {
    await theme(t)
    const f = await headFacts(p)
    const mine = await look(p, HEAD)
    const want = talk[t]
    check(`${width} ${t}: the box and the unchosen tab have an open discussion's title colours`, f.fill === want.text[1] && f.off.color === want.text[0] && f.off.fill === 'rgba(0, 0, 0, 0)', { f: [f.fill, f.off.color, f.off.fill], want: want.text })
    if (phone) {
      check(`${width} ${t}: the box, Back and the line look as an open discussion's`, Boolean(mine.back) && JSON.stringify(mine) === JSON.stringify(want.look), { mine, want: want.look })
      check(`${width} ${t}: the chosen tab has the fill and the sign colour of Back's button`, f.on.fill === want.look.glyph[4] && f.on.color === want.look.glyph[5], { on: f.on, glyph: want.look.glyph })
    }
    /* light: the title's own 3.16 (spec 150 3.3), the same colours by the owner's word */
    const floor = t === 'light' ? 3 : 4.5
    check(`${width} ${t}: the words of both tabs read (>= ${floor}:1), the + 's edge and sign >= 3:1`, f.text.on >= floor && f.text.off >= floor && f.sign?.edge >= 3 && f.sign?.glyph >= 3, { ...f.text, ...f.sign })
    if (['light', 'dark'].includes(t)) await shot(p, `${width}-${t}`)
  }
  const f = await headFacts(p)
  check(`${width}: the chosen tab is bolder too`, Number(f.on.weight) >= 600 && Number(f.off.weight) < 600, [f.on.weight, f.off.weight])
  if (phone) await phoneBox(p, width, f)
  else check(`${width}: no Back, no line, the row no taller than it was (50 px with its margins)`, !f.back && (await look(p, HEAD)).line[0] === 'none' && f.head.h <= 38.5 && f.noScroll, f)
  await p.close()
}

async function phoneBox(p, width, f) {
  const strip = await p.$eval('[data-testid=sidebar-rail]', (e) => e.getBoundingClientRect().bottom)
  const targets = (f) => f.back.h >= 43.5 && f.back.w >= 43.5 && [f.on, f.off].every((t) => t.box.w >= 43.5 && t.box.h >= 43.5) && (!f.plus || f.tap >= 43.5)
  check(`${width}: 1 mm from each edge, 4 px above and under`, near(f.head.l, MM, 0.6) && near(f.vw - f.head.r, MM, 0.6) && near(f.head.t - strip, 4) && near(f.list.t - f.head.b, 4), { strip, ...f })
  check(`${width}: Back, both tabs and the + are 44 px targets, no sideways scroll`, targets(f) && f.noScroll && f.plus.l - f.off.box.r >= 11.5, f)
  await p.tap('[data-testid=channels-subtab-tags]')
  await until(() => tagOrder(p), (o) => o.length === 3)
  const g = await headFacts(p)
  check(`${width}: on Tags no +, the tabs take its room`, !g.plus && near(g.on.box.r, g.head.r) && g.on.box.r > f.off.box.r + 30, g)
  await shot(p, `${width}-tags`)
  for (const [lang, a, b] of [['de', 'Kanäle', 'Schlagwörter'], ['bg', 'Канали', 'Етикети'], ['fi', 'Kanavat', 'Tunnisteet'], ['long', 'Kommunikationskanäle', 'Themenschlagwörter']]) {
    await p.tap('[data-testid=channels-subtab-channels]')
    await p.evaluate((a, b) => { const t = document.querySelectorAll('[data-testid=channels-subtabs] [role=tab]'); t[0].textContent = a; t[1].textContent = b }, a, b)
    await frames(p)
    const w = await headFacts(p)
    check(`${width} ${lang}: long words: 44 px targets, no sideways scroll${lang === 'long' ? '' : ', no word cut'}`, targets(w) && w.noScroll && (lang === 'long' || (!w.on.cut && !w.off.cut)), w)
  }
  await p.evaluate(() => { document.documentElement.dir = 'rtl' })
  await frames(p)
  const r = await headFacts(p)
  check(`${width} rtl: Back at the right end, then the tabs, the + at the left end`, near(r.back.r, r.head.r) && r.on.box.r <= r.back.l && r.off.box.r <= r.on.box.l + 1 && r.plus.r <= r.off.box.l && r.noScroll, r)
  await shot(p, `${width}-rtl`)
}

async function focusAndTips(browser, width) {
  const p = await open(browser, width, 844, TAGS)
  await p.keyboard.press('Shift')
  for (const [tab, tip] of [['channels', 'channels'], ['tags', 'tags']]) {
    await p.click(`[data-testid=channels-subtab-${tab}]`)
    await p.keyboard.press(tab === 'tags' ? 'End' : 'Home')
    await until(() => focused(p), (f) => f === `channels-subtab-${tab}`)
    await sleep(200)
    const s = await p.evaluate((tab, tip, HEAD) => {
      const e = document.getElementById(`channels-subtab-${tab}`)
      const c = getComputedStyle(e)
      const t = document.getElementById(`sidebar-help-${tip}-tip`)
      const r = t.getBoundingClientRect()
      const at = (x, y) => { t.style.pointerEvents = 'auto'; const h = document.elementFromPoint(x, y); t.style.pointerEvents = ''; return h === t }
      return { ring: [c.outlineStyle, c.outlineColor, c.outlineOffset], text: getComputedStyle(document.querySelector(HEAD)).color, seen: getComputedStyle(t).visibility, whole: at(r.left + 4, r.top + 4) && at(r.right - 4, r.bottom - 4), color: getComputedStyle(t).color, bg: getComputedStyle(t).backgroundColor }
    }, tab, tip, HEAD)
    check(`${width} ${tab}: the keyboard ring is drawn on the box in its text colour`, s.ring[0] === 'solid' && s.ring[1] === s.text && s.ring[2] === '-3px', s)
    check(`${width} ${tab}: its help is on screen, whole`, s.seen === 'visible' && s.whole && s.color !== s.bg, s)
  }
  const cdp = await p.createCDPSession()
  await cdp.send('Emulation.setEmulatedMedia', { features: [{ name: 'forced-colors', value: 'active' }] })
  await frames(p)
  const c = await headFacts(p)
  check(`${width} forced colours: the chosen tab stands out, both read`, c.on.fill !== c.fill && c.text.on >= 4.5 && c.text.off >= 4.5, { on: c.on, off: c.off, fill: c.fill })
  await p.close()
}

/** which of the two help texts show, and which tab the browser holds as hovered */
const tips = (p) => p.evaluate(() => ({
  open: ['channels', 'tags'].filter((t) => getComputedStyle(document.getElementById(`sidebar-help-${t}-tip`)).visibility !== 'hidden'),
  hover: ['channels', 'tags'].filter((t) => document.getElementById(`channels-subtab-${t}`).matches(':hover')),
  described: ['channels', 'tags'].every((t) => document.getElementById(document.getElementById(`channels-subtab-${t}`).getAttribute('aria-describedby'))?.textContent.trim()),
  touch: matchMedia('(hover: none) and (pointer: coarse)').matches,
}))
const tipsAre = (p, ...want) => until(() => tips(p), (s) => s.open.join() === want.join(), 3000)

/* SPL-9913: a touch browser keeps :hover on the tab last tapped, so the tap
   that switches the list must not open the help over it. The kept :hover is
   checked too: without it "no help" would prove nothing. */
async function tipsOnTap(browser, width) {
  const p = await open(browser, width, 740, MANY)
  for (const dir of ['ltr', 'rtl']) {
    await p.evaluate((dir) => { document.documentElement.dir = dir }, dir)
    for (const tab of ['tags', 'channels', 'channels']) {
      await p.tap(`[data-testid=channels-subtab-${tab}]`)
      const kept = await until(() => tips(p), (s) => s.hover.join() === tab, 3000)
      await sleep(300)
      const s = await tips(p)
      check(`${width} ${dir}: a tap on ${tab} selects it, keeps :hover on it and opens no help`, (await selected(p)).join() === `channels-subtab-${tab}` && kept.hover.join() === tab && s.touch && s.open.length === 0 && s.described, { kept, s })
      if (dir === 'ltr') await shot(p, `${width}-${tab}-tapped`)
    }
  }
  await p.tap('[data-testid=channels-subtab-tags]')
  await until(() => tagOrder(p), (o) => o.length === 40)
  const list = '#channels-subpanel-tags'
  await swipe(p, (await bars(p, list)).at, -300)
  const y = await until(() => p.$eval(list, (e) => e.scrollTop), (v) => v > 0, 4000)
  await sleep(300)
  const s = await tips(p)
  check(`${width}: a tap on Tags, then a scroll of its list: no help`, y > 0 && s.open.length === 0, { y, s })
  await p.keyboard.press('Home')
  const k = await tipsAre(p, 'channels')
  check(`${width}: a keyboard on the phone still opens the help of its tab`, k.open.join() === 'channels', k)
  await p.close()
}

async function tipsOnHover(browser, width) {
  const p = await open(browser, width, 900, TAGS)
  const leave = () => p.mouse.move(width - 40, 860)
  for (const tab of ['channels', 'tags']) {
    await p.hover(`[data-testid=channels-subtab-${tab}]`)
    const on = await tipsAre(p, tab)
    check(`${width}: the pointer on ${tab} opens its help, and only it`, on.open.join() === tab && !on.touch, on)
    await leave()
    const off = await tipsAre(p)
    check(`${width}: it goes when the pointer leaves ${tab}`, off.open.length === 0, off)
    await p.click(`[data-testid=channels-subtab-${tab}]`)
    await leave()
    const clicked = await tipsAre(p)
    check(`${width}: after a click on ${tab} nothing stays open once the pointer is away`, clicked.open.length === 0 && (await selected(p)).join() === `channels-subtab-${tab}`, clicked)
  }
  await p.close()
}

/** what is painted at the top of a phone's level 1 */
const bars = (p, list, head = HEAD) => p.evaluate((list, HEAD) => {
  const painted = (e) => {
    if (!e) return false
    const r = e.getBoundingClientRect()
    if (getComputedStyle(e).visibility === 'hidden' || r.bottom <= 0 || !r.width) return false
    const hit = document.elementFromPoint(r.left + r.width / 2, r.top + r.height / 2)
    return Boolean(hit) && (e.contains(hit) || hit.contains(e))
  }
  const q = (s) => document.querySelector(s)
  const top = (e) => Math.round(e.getBoundingClientRect().top)
  const sc = q(list)
  const r = sc.getBoundingClientRect()
  return {
    level: q('.spool-shell').dataset.mobileLevel, logo: painted(q('[data-test=top-bar-logo]')), logoTop: top(q('[data-test=top-bar-logo]')),
    strip: painted(q('[data-testid=sidebar-rail]')), stripTop: top(q('[data-testid=sidebar-rail]')),
    head: painted(q(HEAD)), headTop: top(q(HEAD)), listTop: Math.round(r.top), listH: Math.round(r.height), y: Math.round(sc.scrollTop),
    inert: Boolean(q(HEAD).closest('[inert]')), at: { x: Math.round(r.left + r.width / 2), y: Math.round(r.top + r.height / 2) },
  }
}, list, head)
const wheel = async (p, at, dy) => {
  await p.mouse.move(at.x, at.y)
  for (let i = 0; i < 3; i++) { await p.mouse.wheel({ deltaY: dy / 3 }); await sleep(60) }
}
async function swipe(p, at, dy) {
  const cdp = await p.createCDPSession()
  const pt = (y) => [{ x: at.x, y: Math.round(y), id: 1 }]
  await cdp.send('Input.dispatchTouchEvent', { type: 'touchStart', touchPoints: pt(at.y) })
  for (let i = 1; i <= 6; i++) { await cdp.send('Input.dispatchTouchEvent', { type: 'touchMove', touchPoints: pt(at.y + (dy * i) / 6) }); await sleep(16) }
  await cdp.send('Input.dispatchTouchEvent', { type: 'touchEnd', touchPoints: [] })
  await cdp.detach().catch(() => {})
}
const away = (s) => !s.logo && !s.strip && s.head && s.headTop === 4 && !s.inert
const back = (s, s0) => s.logo && s.strip && s.head && s.logoTop === s0.logoTop && s.stripTop === s0.stripTop && s.headTop === s0.headTop

/* the mock has few channels and few people: rows' worth of room under them,
   so the list is px longer than its box */
const roomUnder = (p, px, sel = '#channels-subpanel-channels') => p.evaluate((px, sel) => {
  const list = document.querySelector(sel)
  const d = list.querySelector('[data-e2e-room]') || list.appendChild(document.createElement('div'))
  d.dataset.e2eRoom = ''
  /* the reduced-motion rule leaves every element a 1e-05s transition: the height would count a frame late */
  d.style.setProperty('transition', 'none', 'important')
  d.style.height = '0px'
  list.scrollTop = 0
  const rows = [...list.children].reduce((h, e) => h + e.getBoundingClientRect().height, 0)
  d.style.height = `${Math.max(0, list.clientHeight - rows + px)}px`
}, px, sel)

async function scrollHides(browser, width, motion) {
  const p = await open(browser, width, 740, MANY)
  await p.emulateMediaFeatures([{ name: 'prefers-reduced-motion', value: motion }])
  const room = (px) => roomUnder(p, px)
  for (const tab of ['channels', 'tags']) {
    const list = `#channels-subpanel-${tab}`
    await p.tap(`[data-testid=channels-subtab-${tab}]`)
    if (tab === 'channels') await room(1500)
    else await until(() => tagOrder(p), (o) => o.length === 40)
    const s0 = await bars(p, list)
    await p.$eval(list, (e) => { e.scrollTop = 150 })
    await sleep(500)
    const code = await bars(p, list)
    check(`${width} ${tab}: a scroll by code moves nothing`, code.y === 150 && back(code, s0), { s0, code })
    await p.$eval(list, (e) => { e.scrollTop = 0 })
    await sleep(700)
    for (const [how, move] of [['wheel', (dy) => wheel(p, s0.at, -dy)], ['swipe', (dy) => swipe(p, s0.at, dy)]]) {
      await move(-300)
      const down = await until(() => bars(p, list), away, 4000)
      check(`${width} ${tab}, ${how} down: the logo bar and the strip go, the box stays 4 px from the top, live, the list takes the room`, s0.level === '1' && away(down) && down.listTop === 4 + 44 + 4 && down.listH > s0.listH + 80, { s0, down })
      if (how === 'wheel') await shot(p, `${width}-${tab}-scrolled`)
      await sleep(600)
      await move(120)
      const up = await until(() => bars(p, list), (s) => back(s, s0), 4000)
      check(`${width} ${tab}, ${how} up: both bars are back at the same place`, back(up, s0) && up.y > 0, { s0, up })
      await sleep(600)
      await p.$eval(list, (e) => { e.scrollTop = 0 })
      await sleep(700)
    }
  }
  await p.tap('[data-testid=channels-subtab-channels]')
  const s0 = await bars(p, '#channels-subpanel-channels')
  await wheel(p, s0.at, 300)
  await until(() => bars(p, '#channels-subpanel-channels'), away, 4000)
  await p.tap('[data-testid=channels-subtab-tags]')
  const other = await until(() => bars(p, '#channels-subpanel-tags'), (s) => back(s, s0), 4000)
  check(`${width}: the other tab tapped while the bars are away brings them back (its list may be too short to)`, back(other, s0), { s0, other })
  await p.tap('[data-testid=channels-subtab-channels]')
  for (const px of [0, 60, 120]) {
    await room(px)
    await sleep(700)
    await wheel(p, s0.at, 300)
    await sleep(700)
    const s = await bars(p, '#channels-subpanel-channels')
    check(`${width}: a list ${px} px longer than its box, too short to bring the bars back, hides nothing`, back(s, s0) && near(s.y, px, 2), { s0, s })
  }
  await p.close()
}

/* SPL-9840 W1: the bars away over a list in landscape (740x390), the phone
   turned to portrait (390x740) where that list fits: it cannot scroll, so no
   scroll could bring them back, and the turn does. A resize while the list
   still scrolls (the browser's own bar sliding away, the keyboard) leaves
   them away. */
async function turned(browser) {
  const p = await open(browser, 740, 390, MANY)
  const list = '#channels-subpanel-channels'
  const viewport = (width, height) => p.setViewport({ width, height, isMobile: true, hasTouch: true })
  await p.tap('[data-testid=channels-subtab-channels]')
  await roomUnder(p, 1500)
  await sleep(700)
  const s0 = await bars(p, list)
  await wheel(p, s0.at, 300)
  const away0 = await until(() => bars(p, list), away, 4000)
  /* a person turns the phone well after the last wheel or swipe: past STRIP_INPUT_MS */
  await sleep(1000)
  await viewport(740, 330)
  await sleep(700)
  const tall = await bars(p, list)
  check('740x390: a long list scrolled down, then a resize that leaves it scrolling (the browser bar, the keyboard): the bars stay away', away(away0) && !tall.logo && !tall.strip, { away0, tall })
  await viewport(740, 390)
  await roomUnder(p, 200)
  await sleep(700)
  const s1 = await bars(p, list)
  await wheel(p, s1.at, 300)
  const away1 = await until(() => bars(p, list), away, 4000)
  await sleep(1000)
  await viewport(390, 740)
  const turn = await until(() => bars(p, list), (s) => s.logo && s.strip, 4000)
  const fits = await p.$eval(list, (e) => e.scrollHeight - e.clientHeight)
  check('740x390 turned to 390x740: the list that hid the bars fits and cannot scroll, the bars are back', away(away1) && fits <= 1 && turn.logo && turn.strip && turn.head && !turn.inert, { away1, fits, turn })
  /* a phone stays a phone; a window widened past 820 px is a computer, and
     narrowed again the bars it had are on screen, though the list still scrolls */
  await roomUnder(p, 1500)
  await sleep(700)
  const s2 = await bars(p, list)
  await wheel(p, s2.at, 300)
  const away2 = await until(() => bars(p, list), away, 4000)
  await sleep(1000)
  await viewport(1024, 740)
  await sleep(700)
  await viewport(390, 740)
  const wide = await until(() => bars(p, list), (s) => s.logo && s.strip, 4000)
  check('390x740, the bars away, widened to 1024 and back to 390: the bars are on screen', away(away2) && wide.logo && wide.strip && wide.head && !wide.inert, { away2, wide })
  await p.close()
}

const DM_HEAD = '#sidebar-panel-dm .sidebar-head'
const DM_LIST = '#sidebar-panel-dm .sidebar-scroll'
const DM_TITLE = '[data-testid=sidebar-help-dm]'
const section = async (p, id) => {
  await p.click(`[data-testid=sidebar-tab-${id}]`)
  await p.waitForSelector(id === 'dm' ? DM_HEAD : HEAD, { visible: true, timeout: STEP })
  await frames(p)
}

/** the head's box, the list under it, its title's words and their contrast */
const titleFacts = (p, sel) => p.evaluate((sel, DM_TITLE) => {
  const ctx = Object.assign(document.createElement('canvas'), { width: 1, height: 1 }).getContext('2d', { willReadFrequently: true })
  const lum = (c) => {
    ctx.clearRect(0, 0, 1, 1); ctx.fillStyle = c; ctx.fillRect(0, 0, 1, 1)
    const [r, g, b] = [...ctx.getImageData(0, 0, 1, 1).data].map((v) => { const s = v / 255; return s <= 0.04045 ? s / 12.92 : ((s + 0.055) / 1.055) ** 2.4 })
    return 0.2126 * r + 0.7152 * g + 0.0722 * b
  }
  const box = (r) => ({ l: r.left, r: r.right, t: r.top, b: r.bottom, w: r.width, h: r.height })
  const head = document.querySelector(sel)
  const c = getComputedStyle(head)
  const list = [...head.parentElement.querySelectorAll('.sidebar-scroll')].find((e) => e.getClientRects().length)
  const h = head.querySelector(DM_TITLE)
  const back = head.querySelector('.mobile-back')
  const words = h && document.createRange()
  if (words) words.selectNode([...h.childNodes].find((n) => n.nodeType === 3 && n.textContent.trim()))
  const t = h && getComputedStyle(h)
  const [x, y] = [lum(t ? t.color : c.color), lum(c.backgroundColor)].sort((m, n) => n - m)
  return {
    vw: innerWidth, head: box(head.getBoundingClientRect()), listTop: list.getBoundingClientRect().top, back: back && box(back.getBoundingClientRect()),
    fill: c.backgroundColor, color: c.color, contrast: Math.round((x + 0.05) / (y + 0.05) * 100) / 100,
    title: t && { ...box(h.getBoundingClientRect()), color: t.color, size: t.fontSize, weight: t.fontWeight, caps: t.textTransform, spacing: t.letterSpacing },
    words: words && box(words.getBoundingClientRect()),
    noScroll: document.documentElement.scrollWidth <= innerWidth && head.scrollWidth <= head.clientWidth,
  }
}, sel, DM_TITLE)
/* the font's own box is up to 1 px taller than the tight line it stands in */
const inside = (f) => f.words.l >= f.title.l && f.words.r <= f.title.r && f.words.t >= f.head.t - 1.5 && f.words.b <= f.head.b + 1.5

async function messagesBox(browser, width) {
  const phone = width < 821
  const p = await open(browser, width, phone ? 844 : 900, TAGS)
  await p.addStyleTag({ content: '*, *::before { transition: none !important; animation: none !important; }' })
  const theme = async (t) => { await p.evaluate((t) => document.documentElement.setAttribute('data-theme', t), t); await frames(p) }
  await push(p, '/channel/general')
  const NAME = '[data-test=feed-header] h2'
  await p.waitForSelector(NAME, { visible: true, timeout: STEP })
  const name = await p.$eval(NAME, (e) => { const c = getComputedStyle(e); return [c.fontSize, c.fontWeight] })
  await push(p, '/')
  await p.waitForSelector(HEAD, { visible: true, timeout: STEP })
  /* a phone keeps only the open section in the page: read the tabs while they are there */
  const tab = await p.$eval('[data-testid=channels-subtab-channels]', (e) => getComputedStyle(e).fontSize)
  for (const t of THEMES) {
    await theme(t)
    await section(p, 'channels')
    const want = { look: await look(p, HEAD), f: await titleFacts(p, HEAD) }
    await section(p, 'dm')
    const mine = { look: await look(p, DM_HEAD), f: await titleFacts(p, DM_HEAD) }
    const f = mine.f
    check(`${width} ${t}: the box of Messages is the box of Channels: colours, Back, line`, JSON.stringify(mine.look) === JSON.stringify(want.look) && Boolean(mine.look.back) === phone && f.fill === want.f.fill && f.title.color === want.f.color, { mine, want })
    check(`${width} ${t}: from one section to the other nothing moves`, ['l', 'r', 't', 'b'].every((k) => near(f.head[k], want.f.head[k], 0.1)) && near(f.listTop, want.f.listTop, 0.1), { mine: [f.head, f.listTop], want: [want.f.head, want.f.listTop] })
    /* light: the title's own 3.16 (spec 150 3.3) */
    check(`${width} ${t}: the title reads (>= ${t === 'light' ? 3 : 4.5}:1)`, f.contrast >= (t === 'light' ? 3 : 4.5), f.contrast)
    if (['light', 'dark'].includes(t)) await shot(p, `messages-${width}-${t}`)
  }
  const f = await titleFacts(p, DM_HEAD)
  check(`${width}: the size of ${phone ? "a channel's title" : 'the tabs'}, a channel's title in weight, no capitals`, f.title.size === (phone ? name[0] : tab) && f.title.weight === name[1] && f.title.caps === 'none' && f.title.spacing === 'normal', { f: f.title, name, tab })
  if (phone) check(`${width}: 1 mm from each edge, Back and the title 44 px`, near(f.head.l, MM, 0.6) && near(f.vw - f.head.r, MM, 0.6) && f.back?.w >= 43.5 && f.back?.h >= 43.5 && f.title.h >= 43.5 && f.noScroll, f)
  const say = (w) => p.$eval(DM_TITLE, (h, w) => { [...h.childNodes].find((n) => n.nodeType === 3 && n.textContent.trim()).textContent = w }, w)
  const words = phone ? ['Съобщения', 'Berichten', 'Повідомлення', 'Meddelanden', 'Nachrichtenübersicht'] : ['Лични съобщения', 'Yksityisviestit', 'Wiadomości bezpośrednie', 'Особисті повідомлення', 'Direktmeddelanden']
  /* 180 px, the narrowest a sidebar is dragged to: a word wider than the box (pl, uk) breaks, and the box takes a third line */
  const widths = phone ? [0] : [0, 200, 180]
  for (const w of widths) {
    if (w) await p.evaluate((w) => document.querySelector('.spool-shell').style.setProperty('--sidebar-w', `${w}px`), w)
    for (const word of words) {
      await say(word)
      await frames(p)
      const g = await titleFacts(p, DM_HEAD)
      check(`${width}${w ? `, the sidebar ${w} px wide` : ''}: "${word}" whole in the box, ${w === 180 ? 'at most a line' : 'no'} taller`, inside(g) && g.head.h - f.head.h <= (w === 180 ? 18.5 : 0.1) && g.noScroll, g)
    }
    if (w) await shot(p, `messages-${width}-narrow`)
  }
  if (phone) {
    await p.evaluate(() => { document.documentElement.dir = 'rtl' })
    await say('הודעות')
    await frames(p)
    const g = await titleFacts(p, DM_HEAD)
    check(`${width} rtl: Back at the right end, then the title`, near(g.back.r, g.head.r) && g.words.r <= g.back.l && g.back.l - g.words.r < 20 && g.noScroll, g)
    await shot(p, `messages-${width}-rtl`)
  }
  await p.close()
}

/** the help of Messages: on screen, painted whole over the list */
const helpFacts = (p) => p.evaluate((DM_TITLE, DM_HEAD) => {
  const h = document.querySelector(DM_TITLE)
  const t = document.getElementById('sidebar-help-dm-tip')
  const [c, o] = [getComputedStyle(t), getComputedStyle(h)]
  const r = t.getBoundingClientRect()
  const at = (x, y) => { t.style.pointerEvents = 'auto'; const e = document.elementFromPoint(x, y); t.style.pointerEvents = ''; return e === t }
  const open = c.visibility === 'visible' && c.opacity === '1'
  return { open, whole: open && r.left >= 0 && r.right <= innerWidth && at(r.left + 4, r.top + 4) && at(r.right - 4, r.bottom - 4), size: c.fontSize, caps: c.textTransform, color: c.color, bg: c.backgroundColor, under: r.top >= document.querySelector(DM_HEAD).getBoundingClientRect().bottom, focus: document.activeElement === h, ring: [o.outlineStyle, o.outlineColor, o.outlineOffset], text: getComputedStyle(document.querySelector(DM_HEAD)).color }
}, DM_TITLE, DM_HEAD)

async function messagesHelp(browser, width) {
  const p = await open(browser, width, 844, TAGS)
  await section(p, 'dm')
  const opens = async (how) => {
    const s = await until(() => helpFacts(p), (s) => s.whole, 3000)
    check(`${width}: the help opens by ${how}, whole and readable`, s.whole && s.under && s.color !== s.bg && s.caps === 'none', s)
  }
  const closes = async (how) => {
    const s = await until(() => helpFacts(p), (s) => !s.open, 3000)
    check(`${width}: ${how} closes the help`, !s.open, s)
  }
  check(`${width}: the help is closed at first`, !(await helpFacts(p)).open)
  if (width < 821) {
    const at = (await bars(p, DM_LIST, DM_HEAD)).at
    await p.tap(DM_TITLE)
    await opens('a tap')
    await shot(p, `messages-${width}-help`)
    /* the room under the last row: a tap there opens no conversation */
    await roomUnder(p, 0, DM_LIST)
    const low = await p.$eval(DM_LIST, (e) => e.getBoundingClientRect().bottom - 20)
    await p.touchscreen.tap(at.x, low)
    await closes('a tap elsewhere')
    await p.tap(DM_TITLE)
    await opens('a second tap')
    await swipe(p, at, -60)
    await closes('a swipe over a list too short to scroll')
    await roomUnder(p, 1500, DM_LIST)
    await p.tap(DM_TITLE)
    await opens('a third tap')
    await swipe(p, at, -300)
    await closes('a scroll of the list')
  } else {
    await p.hover(DM_TITLE)
    await opens('the pointer')
    await p.mouse.move(width - 40, 500)
    await closes('the pointer gone')
  }
  await p.keyboard.press('Shift')
  await p.focus(DM_TITLE)
  await opens('the keyboard')
  await sleep(200)
  const s = await helpFacts(p)
  check(`${width}: the keyboard ring is drawn on the box in its text colour`, s.focus && s.ring[0] === 'solid' && s.ring[1] === s.text && s.ring[2] === '-3px', s)
  const cdp = await p.createCDPSession()
  await cdp.send('Emulation.setEmulatedMedia', { features: [{ name: 'forced-colors', value: 'active' }] })
  await frames(p)
  const c = await titleFacts(p, DM_HEAD)
  check(`${width} forced colours: the title reads`, c.contrast >= 4.5, [c.contrast, c.title.color, c.fill])
  await p.close()
}

async function messagesScroll(browser, width, motion) {
  const p = await open(browser, width, 740, TAGS)
  await p.emulateMediaFeatures([{ name: 'prefers-reduced-motion', value: motion }])
  await section(p, 'dm')
  await roomUnder(p, 1500, DM_LIST)
  await sleep(700)
  const read = () => bars(p, DM_LIST, DM_HEAD)
  const s0 = await read()
  for (const [how, move] of [['wheel', (dy) => wheel(p, s0.at, -dy)], ['swipe', (dy) => swipe(p, s0.at, dy)]]) {
    await move(-300)
    const down = await until(read, away, 4000)
    check(`${width} messages, ${how} down: the logo bar and the strip go, the box stays 4 px from the top, live, the list takes the room`, s0.level === '1' && away(down) && down.listTop === 4 + 44 + 4 && down.listH > s0.listH + 80, { s0, down })
    if (how === 'wheel') await shot(p, `messages-${width}-scrolled`)
    await sleep(600)
    await move(120)
    const up = await until(read, (s) => back(s, s0), 4000)
    check(`${width} messages, ${how} up: both bars are back at the same place`, back(up, s0) && up.y > 0, { s0, up })
    await sleep(600)
    await p.$eval(DM_LIST, (e) => { e.scrollTop = 0 })
    await sleep(700)
  }
  for (const px of [0, 60]) {
    await roomUnder(p, px, DM_LIST)
    await sleep(700)
    await wheel(p, s0.at, 300)
    await sleep(700)
    const s = await read()
    check(`${width} messages: a list ${px} px longer than its box hides nothing`, back(s, s0) && near(s.y, px, 2), { s0, s })
  }
  await p.close()
}

const runs = (group) => !process.env.ONLY || process.env.ONLY.split(',').includes(group)
const server = await startServer()
const browser = await launch()
try {
  if (runs('list')) {
    console.log('-- 1440x900')
    const d = await open(browser, 1440, 900, TAGS)
    await tabsAndOrder(d)
    if (process.env.SHOT_DIR) await d.screenshot({ path: `${process.env.SHOT_DIR}/topic-tags-sidebar-1440.png` })
    await andFilter(d, browser)
    await keys(d)
    await d.close()

    console.log('-- 1440x900, no tagged topic')
    const e = await open(browser, 1440, 900, {})
    await e.click('[data-testid=channels-subtab-tags]')
    check('empty: the empty line, no rows', Boolean(await e.waitForSelector('[data-testid=topic-tags-empty]', { visible: true, timeout: STEP }).catch(() => null)) && (await tagOrder(e)).length === 0)
    await e.close()

    console.log('-- 390x740 phone')
    await phone(browser)
  }
  console.log('-- SPL-9840: the box and the scroll')
  if (runs('box')) for (const width of [390, 360, 1440, 1024]) await boxLook(browser, width)
  if (runs('keys')) for (const width of [390, 1440]) await focusAndTips(browser, width)
  if (runs('tips')) {
    for (const width of [390, 360]) await tipsOnTap(browser, width)
    for (const width of [1440, 1024]) await tipsOnHover(browser, width)
  }
  if (runs('scroll')) for (const [width, motion] of [[390, 'no-preference'], [360, 'reduce']]) await scrollHides(browser, width, motion)
  if (runs('turn')) await turned(browser)
  if (runs('messages')) {
    console.log('-- SPL-9899: the title of Messages')
    for (const width of [390, 360, 1440]) await messagesBox(browser, width)
    for (const width of [390, 1440]) await messagesHelp(browser, width)
    for (const [width, motion] of [[390, 'no-preference'], [360, 'reduce']]) await messagesScroll(browser, width, motion)
  }
} finally {
  await browser.close()
  await server.stop()
}

const failed = results.filter((r) => !r.ok).length
console.log(failed ? `topic-tags-sidebar: ${failed} FAILED` : `topic-tags-sidebar: all ${results.length} passed`)
process.exit(failed ? 1 : 0)
