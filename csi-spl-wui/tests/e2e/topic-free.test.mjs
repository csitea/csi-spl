// Spec 186 section 7.1.9 (SPL-7064; owner HUM-10, t1 9eef3919, msgs
// 1dc95ac8 and 2f513dab): Free up resources and Close lanes, for one topic
// (its card menu) and in bulk (the selection bar's Free up button), against
// the lde mock (no hub), desktop 1440:
//
//   F1 menu      the lobby fixture card's menu reads Pause agents, Free up
//                resources, Close lanes, Close, Discard, Discussion loops,
//                in that order
//   F2 free      Free up resources: the snackbar reads "Resources freed"
//   F3 lanes     Close lanes: the snackbar reads "Lanes closing"
//   F4 refusal   the mock answers 403 not_allowed: the snackbar names it
//   F5 paused    a paused topic's menu offers neither Free up entry, but
//                Close and Discard (the archive lifts the pause)
//   F6 close     Close confirms once ("Close 1"); Cancel keeps the card;
//                confirmed, the snackbar reads "Topic closed" and the card
//                leaves the topic pane's list
//   F7 discard   Discard's confirm names the waiting agent requests;
//                confirmed, the snackbar reads "Topic discarded"
//   B1 bar       the bar's actions end with AI actions, Free up
//   B2 bulk      2 ticked topics, one paused from its card menu first: Free
//                up resources frees the other; the paused one stays ticked
//                ("1 selected") and the result line reads "Done: 1 of 2"
//   B3 close     the bar's Free up menu also lists Close and Discard; Close
//                on the paused one left confirms "Close 1" and the
//                snackbar reads "Closed: 1 of 1"
//
// Red control (SPL-7064), by construction, not run as a separate build:
// without withFreeItems (utils/topic-free.mjs) in MessageMenu.vue's topic
// items F1..F4 find no menu item, and
// without registerAction(useTopicBulkFree(...)) in useTopicBulkActions.ts B1
// and B2 find no Free up button.
//
//   BASE_URL=<generated bundle> node tests/e2e/topic-free.test.mjs
import { createRequire } from 'node:module'
import { pathToFileURL } from 'node:url'
import { startServer } from './lib/server.mjs'
import { CHROME_LAUNCH_ARGS } from './lib/viewport.mjs'

const LIVE = 'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb'
const CARD = '22222222-2222-4222-8222-222222222222'
const CLAIMS = { hum: 'HUM-1', email: 'member@example.com', name: 'FirstName LastName', t: 't1' }
const PANE = '[data-test=topic-section]'
const MID = `.spool-main article.msg[data-msg-id="${CARD}"]`
const CH = 's186-bulk-free'
const NAV = Number(process.env.NAV_TIMEOUT ?? 90000)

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
async function until(p, fn, ms = 8000, arg) {
  const t0 = Date.now()
  while (Date.now() - t0 < ms) {
    if (await p.evaluate(fn, arg).catch(() => false)) return true
    await sleep(150)
  }
  return false
}
const toast = (p) => p.evaluate(() => document.querySelector('[data-testid=topic-bulk-toast-text]')?.textContent?.trim() || '')
const toastIs = (p, re) => until(p, (src) => new RegExp(src).test(document.querySelector('[data-testid=topic-bulk-toast-text]')?.textContent || ''), 6000, re.source)

/* A tab signed in to the mock (local `extra` hooks first), the fixture topic open in the topic pane. */
async function openTab(browser, base, extra = {}) {
  const p = await browser.newPage()
  await p.setViewport({ width: 1440, height: 900 })
  await p.evaluateOnNewDocument((claims, extra) => {
    window.__errs = []
    window.addEventListener('error', (e) => window.__errs.push(String(e.message || '')))
    try {
      localStorage.setItem('spool.mock.session', JSON.stringify(claims))
      for (const k of ['spool.mock.archive_policy', 'spool.mock.role', 'spool.mock.paused-topics', 'spool.mock.free-fault', 'spool.mock.topic-asks', 'spool.mock.extra-messages']) localStorage.removeItem(k)
      for (const [k, v] of Object.entries(extra)) localStorage.setItem(k, v)
    } catch { /* about:blank */ }
  }, CLAIMS, extra)
  await p.goto(`${base}/`, { waitUntil: 'load', timeout: NAV })
  await p.waitForSelector('[data-testid=sidebar-rail]', { timeout: NAV })
  await p.evaluate(async (to) => {
    await document.querySelector('#__nuxt').__vue_app__.config.globalProperties.$router.push(to)
  }, `/lobby?topic=${LIVE}`)
  await p.waitForSelector(`${PANE} [data-test=topic-head-row2]`, { timeout: 15000 })
  await p.waitForSelector(MID, { timeout: 15000 })
  /* the entries' strings are in the second catalogue (merged when idle): the card menu offers them once merged */
  await p.waitForFunction(() => document.querySelector('#__nuxt').__vue_app__.config.globalProperties.$te('topic.free.free_up'), { timeout: 15000 })
  return p
}

/** Open a card's menu (by a contextmenu on its own element); its items as `<testid>[:off]`. */
async function menuItems(p, sel) {
  for (let i = 0; i < 2; i++) {
    await p.evaluate((sel) => {
      const el = document.querySelector(sel)
      if (!el) return
      el.scrollIntoView({ block: 'center' })
      const r = el.getBoundingClientRect()
      el.dispatchEvent(new MouseEvent('contextmenu', { bubbles: true, cancelable: true, button: 2, clientX: r.left + 40, clientY: r.top + 12 }))
    }, sel)
    for (let t = 0; t < 20; t++) {
      await sleep(150)
      const got = await p.evaluate(() => [...document.querySelectorAll('[data-testid=msg-menu] [role=menuitem]')]
        .map((e) => e.getAttribute('data-testid') + (e.getAttribute('aria-disabled') === 'true' ? ':off' : '')))
      if (got.length) return got
    }
  }
  return []
}
const pick = (p, id) => p.evaluate((id) => document.querySelector(`[data-testid=${id}]`)?.click(), id)

async function cardFlow(browser, base) {
  let p = await openTab(browser, base)
  const items = await menuItems(p, MID)
  const at = (id) => items.indexOf(id)
  check('F1: the card menu reads Pause agents, Free up resources, Close lanes, Close, Discard, Discussion loops',
    at('msg-menu-topic-pause') >= 0 && at('msg-menu-topic-free') === at('msg-menu-topic-pause') + 1
      && at('msg-menu-topic-close-lanes') === at('msg-menu-topic-free') + 1 && at('msg-menu-topic-close') === at('msg-menu-topic-close-lanes') + 1
      && at('msg-menu-topic-discard') === at('msg-menu-topic-close') + 1 && at('msg-menu-topic-loops') === at('msg-menu-topic-discard') + 1, items)
  await pick(p, 'msg-menu-topic-free')
  check('F2: Free up resources: the snackbar reads "Resources freed"', await toastIs(p, /^Resources freed/), await toast(p))
  await p.keyboard.press('Escape')
  await menuItems(p, MID)
  await pick(p, 'msg-menu-topic-close-lanes')
  check('F3: Close lanes: the snackbar reads "Lanes closing"', await toastIs(p, /^Lanes closing/), await toast(p))
  await p.evaluate(() => localStorage.setItem('spool.mock.free-fault', JSON.stringify('not_allowed')))
  await p.keyboard.press('Escape')
  await menuItems(p, MID)
  await pick(p, 'msg-menu-topic-free')
  check('F4: a refused request names it in the snackbar', await toastIs(p, /You may not free the agents of this topic\./), await toast(p))
  const errs = (await p.evaluate(() => window.__errs || [])).filter((e) => !/dynamically imported module/.test(e))
  check('F: no window error', errs.length === 0, { errs })
  await p.close()

  p = await openTab(browser, base, {
    'spool.mock.paused-topics': JSON.stringify({ [LIVE]: { paused_by: 'HUM-1', paused_at: '2026-11-16T08:55:32Z', pause_reason: 'test' } }),
  })
  const paused = await menuItems(p, MID)
  check('F5: a paused topic\'s menu offers Resume agents, neither Free up entry, but Close and Discard',
    paused.includes('msg-menu-topic-resume') && !paused.some((i) => /^msg-menu-topic-(free|close-lanes)/.test(i))
      && paused.includes('msg-menu-topic-close') && paused.includes('msg-menu-topic-discard'), paused)
  await p.close()

  p = await openTab(browser, base)
  await menuItems(p, MID)
  await pick(p, 'msg-menu-topic-close')
  const asked = await until(p, () => /^Close 1$/.test(document.querySelector('[data-testid=topic-close-confirm-confirm]')?.textContent?.trim() || ''), 6000)
  await pick(p, 'topic-close-confirm-cancel')
  await sleep(400)
  check('F6: Close confirms once ("Close 1"); Cancel keeps the card', asked && await p.evaluate((sel) => Boolean(document.querySelector(sel)), MID),
    await p.evaluate(() => document.querySelector('[data-testid=topic-close-confirm-confirm]')?.textContent?.trim() || 'no dialog'))
  await p.keyboard.press('Escape')
  await menuItems(p, MID)
  await pick(p, 'msg-menu-topic-close')
  await until(p, () => Boolean(document.querySelector('[data-testid=topic-close-confirm-confirm]')), 6000)
  await pick(p, 'topic-close-confirm-confirm')
  check('F6: confirmed, the snackbar reads "Topic closed"', await toastIs(p, /^Topic closed/), await toast(p))
  check('F6: the closed card leaves the list', await until(p, (sel) => !document.querySelector(sel), 6000, MID))
  await p.close()

  p = await openTab(browser, base, { 'spool.mock.topic-asks': JSON.stringify({ [LIVE]: 2 }) })
  await menuItems(p, MID)
  await pick(p, 'msg-menu-topic-discard')
  const body = await until(p, () => /waiting agent requests/.test(document.querySelector('[data-testid=topic-close-confirm-body]')?.textContent || ''), 6000)
  await pick(p, 'topic-close-confirm-confirm')
  check('F7: Discard names the waiting agent requests; confirmed, the snackbar reads "Topic discarded"', body && await toastIs(p, /^Topic discarded/), await toast(p))
  await p.close()
}

const card = (id) => `.spool-main article.msg[data-msg-id="${id}"]`
const bar = (p) => p.evaluate(() => {
  const b = [...document.querySelectorAll('[data-test=topic-select-bar]')].find((e) => e.getClientRects().length)
  if (!b) return null
  return {
    count: Number(b.getAttribute('data-count')),
    acts: [...b.querySelectorAll('[data-test^=topic-select-act-]')].map((e) => e.getAttribute('data-test').replace('topic-select-act-', '')),
    result: b.querySelector('[data-test=topic-select-result]')?.textContent?.replace(/\s+/g, ' ').trim() || '',
  }
})

async function bulkFlow(browser, base) {
  const d = await browser.newPage()
  const errors = []
  d.on('pageerror', (e) => errors.push(String(e).slice(0, 200)))
  await d.evaluateOnNewDocument((claims) => {
    try { localStorage.setItem('spool.mock.session', JSON.stringify({ ...claims, email: 'owner@example.com' })) } catch { /* private mode */ }
  }, CLAIMS)
  await d.setViewport({ width: 1440, height: 900 })
  await d.goto(`${base}/channel/alerts`, { waitUntil: 'networkidle2', timeout: NAV })
  await d.waitForSelector('.spool-shell', { timeout: NAV })
  await until(d, () => Boolean(document.querySelector('#__nuxt')?.__vue_app__?.config.globalProperties.$pinia?._s.get('channel')), NAV)
  const ts = await d.evaluate(async (ch) => {
    const app = document.querySelector('#__nuxt').__vue_app__
    const store = app.config.globalProperties.$pinia._s.get('channel')
    await store.createChannel(ch).catch(() => {})
    await app.config.globalProperties.$router.push('/channel/' + ch)
    await new Promise((r) => setTimeout(r, 500))
    const out = []
    for (const t of ['bulk free one', 'bulk free paused']) {
      const row = await store.send(t, undefined, undefined, undefined, 1)
      out.push({ msg_id: row.msg_id, task_id: row.task_id })
    }
    store.refresh = async () => {}
    return out
  }, CH)
  await d.waitForSelector(card(ts[1].msg_id), { visible: true, timeout: 10000 })
  /* "bulk free paused" is paused from its own card menu: the hub refuses Free up for it (409 topic_paused) */
  const items = await menuItems(d, card(ts[1].msg_id))
  await pick(d, 'msg-menu-topic-pause')
  const pausedMark = await until(d, (sel) => Boolean(document.querySelector(`${sel} [data-testid=paused-badge]`)), 8000, card(ts[1].msg_id))
  check('B2: "bulk free paused" is paused from its card menu', items.includes('msg-menu-topic-pause') && pausedMark, items)
  await d.keyboard.press('Escape')
  await d.click('[data-test=feed-header] [data-test=topic-select-listed]')
  const ticked = await until(d, () => document.querySelector('[data-test=topic-select-bar]')?.getAttribute('data-count') === '2', 4000)
  const b = await bar(d)
  check('B1: the bar\'s actions end with AI actions, Free up', ticked && JSON.stringify(b?.acts.slice(-2)) === JSON.stringify(['ai', 'free']), b)
  await d.click('[data-test=topic-select-bar] [data-test=topic-select-act-free]').catch(() => {})
  const menu = await until(d, () => Boolean(document.querySelector('[data-testid=topic-bulk-free-topic-free]')), 4000)
  check('B2: Free up opens its menu: Free up resources, Close lanes', menu && await d.evaluate(() => Boolean(document.querySelector('[data-testid=topic-bulk-free-topic-close-lanes]'))),
    await d.evaluate(() => [...document.querySelectorAll('[data-testid^=topic-bulk-free-]')].map((e) => e.getAttribute('data-testid'))))
  await d.click('[data-testid=topic-bulk-free-topic-free]').catch(() => {})
  const settled = await until(d, () => Boolean(document.querySelector('[data-test=topic-select-result]')), 6000)
  const after = await bar(d)
  check('B2: the paused topic stays ticked: "1 selected"', settled && after?.count === 1, after)
  check('B2: the result line reads "Done: 1 of 2" and names "bulk free paused"', /Done: 1 of 2/.test(after?.result || '') && /bulk free paused/.test(after?.result || ''), after)
  await d.click('[data-test=topic-select-bar] [data-test=topic-select-act-free]').catch(() => {})
  const four = await until(d, () => Boolean(document.querySelector('[data-testid=topic-bulk-free-topic-close]') && document.querySelector('[data-testid=topic-bulk-free-topic-discard]')), 4000)
  await d.click('[data-testid=topic-bulk-free-topic-close]').catch(() => {})
  const one = await until(d, () => /^Close 1$/.test(document.querySelector('[data-testid=topic-close-confirm-confirm]')?.textContent?.trim() || ''), 6000)
  await d.click('[data-testid=topic-close-confirm-confirm]').catch(() => {})
  check('B3: the Free up menu lists Close and Discard; Close on the one left confirms "Close 1", then "Closed: 1 of 1"', four && one && await toastIs(d, /^Closed: 1 of 1/), { four, one, toast: await toast(d) })
  check('B: no page errors', errors.length === 0, errors)
  await d.close()
}

const server = await startServer()
const browser = await launch()
let code = 0
try {
  await cardFlow(browser, server.base)
  await bulkFlow(browser, server.base)
} catch (e) {
  console.error(e)
  code = 1
} finally {
  await browser.close()
  await server.stop()
}
const failed = results.filter((r) => !r.ok)
console.log(`\ntopic-free: ${results.length - failed.length}/${results.length} passed`)
if (failed.length || code) process.exit(1)
