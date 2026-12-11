// Spec 179 row B6 (SPL-6969; owner HUM-10: "Pause all agents on this
// discussion. No need to stand by"). Real browser, mock tenant, a #lobby
// topic (task bbbb..., its card is HUM-1's, the signed-in member's; not the
// lobby task itself, which the hub refuses) open in the topic pane, phone 390
// then desktop 1440:
//
//   P1 header     (phone; SPL-7707: on row 2, Archive took its place after
//                 the title) the topic header offers "Pause agents"; one tap
//                 pauses: the header shows "Agents paused" with "by <who>",
//                 the pane shows the inline notice, the button is gone
//   P2 live       a second tab on the same topic follows from the
//                 `topic_paused` frame alone (the mock's BroadcastChannel)
//   P3 resume     the header badge is a button named "Resume agents"; one
//                 tap resumes, both tabs drop the mark and the notice
//   P4 tap        on a phone the button's and the badge's tap area is 44 px
//   P5 refusal    the mock answers 403 not_allowed: the line names it
//   P1 desktop    SPL-7707 (owner, t1 1ac0a6c0 msg 02af97e3): the header
//                 offers Archive, no Pause agents (it is in the card menu, P6)
//   P6 card menu  (desktop) the lobby card's menu: Pause agents, then the
//                 card's own badge and Resume agents
//   P7 locked     policy "admins", a plain member, the topic already paused:
//                 the badge is a label (no button), no Pause control, and the
//                 card menu's entry is disabled with its reason
//   P8 lobby      the lobby task itself (the welcome card, aaaa...): no Pause
//                 in its header, no entry in its card's menu (409 lobby_task)
//   P9 archived   an archived topic opened by its id: the Archived badge, no
//                 Pause (409 topic_archived)
//
//   BASE_URL=<generated bundle> node tests/e2e/topic-pause.test.mjs
import { createRequire } from 'node:module'
import { pathToFileURL } from 'node:url'
import { startServer } from './lib/server.mjs'
import { CHROME_LAUNCH_ARGS } from './lib/viewport.mjs'

const LIVE = 'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb'
const CARD = '22222222-2222-4222-8222-222222222222'
/* the mock's lobby task and its welcome card (mock-ids.ts MOCK_LOBBY_TASK_ID) */
const LOBBY = 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa'
const LOBBY_CARD = '11111111-1111-4111-8111-111111111111'
/* an archived topic of HUM-1's, added through spool.mock.extra-messages */
const ARCH = 'a1a1a1a1-a1a1-4a1a-8a1a-a1a1a1a1a1a1'
const ARCH_CARD = 'b1b1b1b1-b1b1-4b1b-8b1b-b1b1b1b1b1b1'
const CLAIMS = { hum: 'HUM-1', email: 'member@example.com', name: 'FirstName LastName', t: 't1' }
const PANE = '[data-test=topic-section]'
const BTN = `${PANE} [data-testid=topic-pause-btn]`
const BADGE = `${PANE} header [data-testid=paused-badge]`
const NOTICE = `${PANE} [data-testid=topic-pause-notice]`
const MID = `.spool-main article.msg[data-msg-id="${CARD}"]`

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

async function until(p, fn, ms = 8000, arg) {
  const t0 = Date.now()
  while (Date.now() - t0 < ms) {
    if (await p.evaluate(fn, arg)) return true
    await sleep(150)
  }
  return false
}
/* page-side: every `on` selector present and every `off` one absent (self-contained: it runs in the page) */
const state = ({ on = [], off = [] }) => on.every((s) => document.querySelector(s)) && off.every((s) => !document.querySelector(s))
const has = (sel) => Boolean(document.querySelector(sel))
const gone = (sel) => !document.querySelector(sel)

/* A tab signed in to the mock (local `extra` hooks first), the fixture topic open in the topic pane. */
async function openTab(browser, base, width, extra = {}, topic = LIVE) {
  const p = await browser.newPage()
  const phone = width < 600
  await p.setViewport({ width, height: phone ? 844 : 900, isMobile: phone, hasTouch: phone })
  await p.evaluateOnNewDocument((claims, extra) => {
    window.__errs = []
    window.addEventListener('error', (e) => window.__errs.push(String(e.message || '')))
    try {
      localStorage.setItem('spool.mock.session', JSON.stringify(claims))
      for (const k of ['spool.mock.archive_policy', 'spool.mock.role', 'spool.mock.paused-topics', 'spool.mock.pause-fault', 'spool.mock.extra-messages']) localStorage.removeItem(k)
      for (const [k, v] of Object.entries(extra)) localStorage.setItem(k, v)
    } catch { /* about:blank */ }
  }, CLAIMS, extra)
  await p.goto(`${base}/`, { waitUntil: 'load', timeout: NAV })
  await p.waitForSelector('[data-testid=sidebar-rail]', { timeout: NAV })
  await p.evaluate(async (to) => {
    await document.querySelector('#__nuxt').__vue_app__.config.globalProperties.$router.push(to)
  }, `/lobby?topic=${topic}`)
  await p.waitForSelector(`${PANE} [data-test=topic-head-row2]`, { timeout: 15000 })
  return p
}

const tap = async (p, sel) => {
  await p.bringToFront()
  await p.evaluate((sel) => document.querySelector(sel)?.click(), sel)
}

/* the ::after tap area of a button, in CSS px */
const tapBox = (sel) => {
  const el = document.querySelector(sel)
  if (!el) return null
  const s = getComputedStyle(el, '::after')
  return { w: parseFloat(s.width), h: parseFloat(s.height), tag: el.tagName }
}

/** Open the middle card's menu; its items as `<testid>[:off]`. */
async function menuItems(p, mid = MID) {
  for (let i = 0; i < 2; i++) {
    await p.evaluate((sel) => document.querySelector(`${sel} [data-testid=msg-menu-btn]`)?.click(), mid)
    for (let t = 0; t < 20; t++) {
      await sleep(150)
      const got = await p.evaluate(() => [...document.querySelectorAll('[data-testid=msg-menu] [role=menuitem]')]
        .map((e) => e.getAttribute('data-testid') + (e.getAttribute('aria-disabled') === 'true' ? ':off' : '')))
      if (got.length) return got
    }
  }
  return []
}
const closeMenu = (p) => p.keyboard.press('Escape')

async function headerFlow(browser, base, width, tag) {
  if (width >= 600) {
    const d = await openTab(browser, base, width)
    const arch = await until(d, has, 8000, `${PANE} header [data-testid=topic-archive-btn]`)
    check(`${tag}: P1 the header offers Archive and no Pause agents (SPL-7707)`, arch && await d.evaluate(gone, BTN), { arch })
    await d.close()
    return
  }
  const a = await openTab(browser, base, width)
  const b = await openTab(browser, base, width)
  const ready = await until(a, has, 8000, BTN)
  check(`${tag}: P1 the header offers Pause agents, no badge, no notice`, ready && await a.evaluate(gone, BADGE) && await a.evaluate(gone, NOTICE),
    { btn: ready })
  if (width < 600) {
    const box = await a.evaluate(tapBox, BTN)
    check(`${tag}: P4 the Pause button's tap area is at least 44 x 44`, box && box.w >= 44 && box.h >= 44, box)
  }
  await tap(a, BTN)
  const pausedA = await until(a, state, 8000, { on: [BADGE, NOTICE], off: [BTN] })
  const who = await a.evaluate((sel) => document.querySelector(`${sel} [data-testid=paused-badge-who]`)?.textContent.trim() || '', BADGE)
  const title = await a.evaluate((sel) => document.querySelector(sel)?.getAttribute('title') || '', BADGE)
  check(`${tag}: P1 paused: "Agents paused" + "by <who>", the notice, no Pause button`,
    pausedA && /^by \S/.test(who) && /Agents paused by .+, \d{4}-\d\d-\d\d/.test(title), { pausedA, who, title })
  const notice = await a.evaluate((sel) => document.querySelector(sel)?.textContent.trim() || '', NOTICE)
  check(`${tag}: P1 the inline notice reads the paused sentence`, /^Agents are paused on this discussion\./.test(notice), notice)
  await b.evaluate((sel) => { window.__root = document.querySelector(sel) }, `${PANE} [data-test=topic-root]`)
  const seenB = await until(b, state, 8000, { on: [BADGE, NOTICE] })
  check(`${tag}: P2 tab B shows the pause from the frame alone`, seenB, { seenB })
  const badge = await a.evaluate(tapBox, BADGE)
  const label = await a.evaluate((sel) => document.querySelector(sel)?.getAttribute('aria-label') || '', BADGE)
  check(`${tag}: P3 the header badge is the Resume agents button`, badge?.tag === 'BUTTON' && label === 'Resume agents', { badge, label })
  if (width < 600) check(`${tag}: P4 the badge's tap area is at least 44 x 44`, badge && badge.w >= 44 && badge.h >= 44, badge)
  await tap(a, BADGE)
  const resumedA = await until(a, state, 8000, { on: [BTN], off: [BADGE, NOTICE] })
  const resumedB = await until(b, state, 8000, { off: [BADGE, NOTICE] })
  const sameRoot = await b.evaluate((sel) => window.__root === document.querySelector(sel), `${PANE} [data-test=topic-root]`)
  check(`${tag}: P3 resumed in tab A (Pause agents back) and in tab B, no reload`, resumedA && resumedB && sameRoot, { resumedA, resumedB, sameRoot })
  /* P5: the mock refuses as the hub does under the archive setting */
  await a.evaluate(() => localStorage.setItem('spool.mock.pause-fault', JSON.stringify('not_allowed')))
  await tap(a, BTN)
  const refused = await until(a, (sel) => /You may not pause or resume the agents of this topic\./.test(document.querySelector(sel)?.textContent || ''), 8000, `${PANE} [data-testid=topic-pause-note]`)
  check(`${tag}: P5 a refused pause names it and stays live`, refused && await a.evaluate(gone, BADGE), { refused })
  await a.evaluate(() => localStorage.removeItem('spool.mock.pause-fault'))
  const errs = [...await a.evaluate(() => window.__errs || []), ...await b.evaluate(() => window.__errs || [])]
    .filter((e) => !/dynamically imported module/.test(e))
  check(`${tag}: no window error`, errs.length === 0, { errs })
  await a.close()
  await b.close()
}

async function menuFlow(browser, base) {
  const tag = 'desktop 1440'
  const p = await openTab(browser, base, 1440)
  await p.waitForSelector(MID, { timeout: 15000 })
  let items = await menuItems(p)
  /* spec 186 7.1.9 (SPL-7064): Free up resources and Close lanes sit between the two */
  check(`${tag}: P6 the card menu offers Pause agents before Discussion loops`,
    items.includes('msg-menu-topic-pause') && items.indexOf('msg-menu-topic-pause') < items.indexOf('msg-menu-topic-loops'), items)
  await p.evaluate(() => document.querySelector('[data-testid=msg-menu-topic-pause]')?.click())
  const cardMark = await until(p, state, 8000, { on: [`${MID} [data-testid=paused-badge]`] })
  const pane = await until(p, has, 8000, BADGE)
  check(`${tag}: P6 the card shows its badge and the pane its header mark`, cardMark && pane, { cardMark, pane })
  await closeMenu(p)
  items = await menuItems(p)
  check(`${tag}: P6 the paused card's menu offers Resume agents`, items.includes('msg-menu-topic-resume') && !items.includes('msg-menu-topic-pause'), items)
  await p.evaluate(() => document.querySelector('[data-testid=msg-menu-topic-resume]')?.click())
  const cleared = await until(p, state, 8000, { off: [`${MID} [data-testid=paused-badge]`] })
  check(`${tag}: P6 Resume agents clears the card's badge`, cleared && await p.evaluate(gone, BADGE), { cleared })
  await p.close()
}

async function lockedFlow(browser, base, width, tag) {
  const pausedAt = '2026-11-16T08:55:32Z'
  const p = await openTab(browser, base, width, {
    'spool.mock.archive_policy': 'admins',
    'spool.mock.role': 'developer',
    'spool.mock.paused-topics': JSON.stringify({ [LIVE]: { paused_by: 'HUM-1', paused_at: pausedAt, pause_reason: 'No need to stand by' } }),
  })
  const shown = await until(p, state, 8000, { on: [BADGE, NOTICE] })
  const box = await p.evaluate(tapBox, BADGE)
  const title = await p.evaluate((sel) => document.querySelector(sel)?.getAttribute('title') || '', BADGE)
  check(`${tag}: P7 a viewer the setting does not allow: a label, not a button; who, when and why on hover`,
    shown && box?.tag === 'SPAN' && /Agents paused by .+, 2026-11-16/.test(title) && /Reason: No need to stand by/.test(title) && !/Resume agents/.test(title), { box, title })
  check(`${tag}: P7 no Pause control in the header`, await p.evaluate(gone, `${PANE} [data-testid=topic-pause-control]`))
  if (width >= 600) {
    await p.waitForSelector(MID, { timeout: 15000 })
    const items = await menuItems(p)
    const why = await p.evaluate(() => [...document.querySelectorAll('[data-testid=msg-menu] *')].map((e) => e.textContent || '').some((t) => /Only those who may archive this topic can pause or resume its agents/.test(t)))
    check(`${tag}: P7 the card menu's Resume agents is disabled with its reason`, items.includes('msg-menu-topic-resume:off') && why, { items, why })
    await closeMenu(p)
  }
  await p.close()
}

/* P8 + P9: where the hub refuses whoever asks, nothing offers Pause (R7 W1, W2) */
async function refusedFlow(browser, base) {
  const tag = 'desktop 1440'
  const lobby = await openTab(browser, base, 1440, {}, LOBBY)
  await sleep(1500)
  check(`${tag}: P8 the lobby task's header offers no Pause`, await lobby.evaluate(gone, `${PANE} [data-testid=topic-pause-control]`) && await lobby.evaluate(gone, BADGE))
  const mid = `.spool-main article.msg[data-msg-id="${LOBBY_CARD}"]`
  await lobby.waitForSelector(mid, { timeout: 15000 })
  const items = await menuItems(lobby, mid)
  check(`${tag}: P8 the welcome card's menu has no Pause / Resume agents`, items.length > 0 && !items.some((i) => /^msg-menu-topic-(pause|resume)/.test(i)), items)
  await closeMenu(lobby)
  await lobby.close()
  const row = { msg_id: ARCH_CARD, task_id: ARCH, ts: '2026-09-18T10:05:00Z', from: 'HUM-1', from_box: 'box-wui', to: '@channel', kind: 'note', body: 'An archived topic', channel: 'lobby', is_parent: 1, archived_at: '2026-11-30T10:00:00Z', archived_by: 'HUM-1' }
  const arch = await openTab(browser, base, 1440, { 'spool.mock.extra-messages': JSON.stringify([row]) }, ARCH)
  const archived = await until(arch, has, 8000, `${PANE} header [data-testid=archived-badge], ${PANE} header .archived-badge`)
  await sleep(500)
  check(`${tag}: P9 an archived topic: the Archived badge, no Pause`, archived && await arch.evaluate(gone, `${PANE} [data-testid=topic-pause-control]`), { archived })
  await arch.close()
}

const server = await startServer()
const browser = await launch()
let code = 0
try {
  for (const w of [390, 1440]) {
    const tag = w < 600 ? `phone ${w}` : `desktop ${w}`
    await headerFlow(browser, server.base, w, tag)
    await lockedFlow(browser, server.base, w, tag)
  }
  await menuFlow(browser, server.base)
  await refusedFlow(browser, server.base)
} catch (e) {
  console.error(e)
  code = 1
} finally {
  await browser.close()
  await server.stop()
}
const failed = results.filter((r) => !r.ok)
console.log(`\ntopic-pause: ${results.length - failed.length}/${results.length} passed`)
if (failed.length || code) process.exit(1)
