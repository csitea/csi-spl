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
//
// The /tag/[slug] page is row T5b; until it lands this test adds a blank
// route for /tag/:slug in the page's own router, so the shell (and this
// sidebar) stays up on /tag/<a>,<b>. Once T5b's page is there, it is used.
//
//   BASE_URL=<generated mock bundle> node tests/e2e/topic-tags-sidebar.test.mjs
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

const server = await startServer()
const browser = await launch()
try {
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
} finally {
  await browser.close()
  await server.stop()
}

const failed = results.filter((r) => !r.ok).length
console.log(failed ? `topic-tags-sidebar: ${failed} FAILED` : `topic-tags-sidebar: all ${results.length} passed`)
process.exit(failed ? 1 : 0)
