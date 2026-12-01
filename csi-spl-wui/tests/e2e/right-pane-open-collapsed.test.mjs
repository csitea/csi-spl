// SPL-6889 (owner HUM-10, csitea #spool-hub 486aae0a, msgs 5cb7c5e5, 0e8c5343):
// "the rightmost message card pane doesn't work from this view". A topic the
// reader opens from a channel's topic list is shown in the right pane at
// desktop width. The owner's screen: the composer read "Reply", the cards
// stopped short of a thin strip on the right edge: the thread pane was
// collapsed by its spec 050 triangle (localStorage spool.pane-collapsed), and
// every later open drew the topic as that 24 px strip.
//
//   mock tenant, signed in as HUM-1, 1440x900, /channel/lobby
//     P1 nothing stored: a card click opens its topic, the pane is >= 280 px
//     P2 a stored left width from another section (Flow 340, SPL-6821) and the
//        Channels set: a card click still shows the pane
//     C1 the thread pane stored collapsed: a card click shows the pane
//        (not the strip), data-collapse-threads is gone, the store keeps it open
//     C2 the triangle still collapses an open pane to its strip (spec 050)
//     C3 ... and the next card click shows the pane again
//     C4 a deep link /channel/lobby?topic=<task> with the pane stored
//        collapsed shows the pane
//     L1 the lobby's right pane (the live pane store), stored collapsed:
//        a card click shows it
//     R1 (R7 W1) a card opened, the triangle collapses it, a reload with
//        ?topic= still in the address keeps the strip (stored collapsed)
//     R2 ... and the next click on ANOTHER card shows the pane again
//     R3 the same reload case on the lobby's right pane (/lobby)
//     X1 (R7 re-review W1) a card opened, the triangle, a click on the SAME
//        card shows the pane again (an explicit open, not a re-read)
//     X2 ... and after leaving the topic (no ?topic=) a click on that card
//        shows it: the owner's 486aae0a picture. X3, X4: both on /lobby
//     W1 (R7 W2) a re-read of the open topic with the pane collapsed (the
//        live pane's open(id): archive Undo, retry, view-token) keeps the strip
//     W2 the same on /channel/lobby (the topic store's openTarget of the
//        open target)
//     Y1 (SPL-6930, R7 N1 on SPL-6889) a card, the triangle, leave the topic,
//        a reload with no ?topic=, then an in-app link to that topic
//        (router.push({query:{topic}}), what MarkdownBlock's go() does) shows
//        the pane: only a reload WITH ?topic= keeps the strip. Y2: on /lobby.
//     Y3 the same on /lobby with the search panel's "Show here" (its
//        showHere(): topic.setTarget, then live-pane.open)
//
// Run:
//   BASE_URL=<generated bundle> pnpm run test:e2e right-pane-open-collapsed
import { createRequire } from 'node:module'
import { pathToFileURL } from 'node:url'
import { startServer } from './lib/server.mjs'
import { CHROME_LAUNCH_ARGS } from './lib/viewport.mjs'

const NAV_TIMEOUT = Number(process.env.NAV_TIMEOUT ?? 60000)
const PATH = '/channel/lobby'
const CARD = '.spool-main article.msg[data-task-id]'
const PANE = '.spool-shell > aside.topic'
/* TOPIC_MIN in utils/pane-widths.mjs: an open pane is never narrower */
const TOPIC_MIN = 280
const COLLAPSED = JSON.stringify({ channels: false, topic: false, threads: true })

const results = []
const ok = (name, pass, ev) => {
  results.push({ name, ok: Boolean(pass) })
  console.log(`  ${pass ? 'OK  ' : 'FAIL'} ${name}${ev === undefined ? '' : ' ' + JSON.stringify(ev)}`)
}
const sleep = (ms) => new Promise((r) => setTimeout(r, ms))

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
        args: CHROME_LAUNCH_ARGS,
      })
    } catch { /* try the next spec */ }
  }
  throw new Error('puppeteer-core not resolvable: set PUPPETEER_CORE')
}

/* what the shell draws on the right, and what the stores and the composer say */
const paneState = () => {
  const a = document.querySelector('.spool-shell > aside.topic')
  const sh = document.querySelector('.spool-shell')
  const ta = document.querySelector('[data-test=top-bar] textarea')
  let stored = null
  try { stored = JSON.parse(localStorage.getItem('spool.pane-collapsed') || 'null') } catch { /* none */ }
  return {
    url: location.pathname + location.search,
    width: a ? Math.round(a.getBoundingClientRect().width) : 0,
    collapsed: sh ? sh.getAttribute('data-collapse-threads') === '1' : null,
    storedThreads: stored ? Boolean(stored.threads) : false,
    reply: Boolean(ta && /^Reply/.test(ta.placeholder || '')),
  }
}

async function waitState(p, pred, ms = 8000) {
  const t0 = Date.now()
  let s = await p.evaluate(paneState)
  while (Date.now() - t0 < ms) {
    if (pred(s)) return s
    await sleep(150)
    s = await p.evaluate(paneState)
  }
  return s
}

const shown = (s) => s.width >= TOPIC_MIN && !s.collapsed

/* a click on the body of the i-th topic card, clear of its buttons, as a reader clicks */
async function clickCard(p, i) {
  await p.waitForSelector(CARD, { visible: true, timeout: NAV_TIMEOUT })
  const cards = await p.$$(CARD)
  const card = cards[Math.min(i, cards.length - 1)]
  const id = await card.evaluate((a) => a.getAttribute('data-task-id'))
  await card.evaluate((a) => a.scrollIntoView({ block: 'center' }))
  await sleep(300)
  const at = await card.evaluate((a) => {
    const body = a.querySelector('.card-body') || a
    const r = body.getBoundingClientRect()
    return { x: r.left + Math.min(40, r.width / 4), y: r.top + r.height / 2 }
  })
  await p.mouse.click(at.x, at.y)
  return id
}

async function page(browser, storage, path = PATH) {
  const ctx = await browser.createBrowserContext()
  const p = await ctx.newPage()
  const errors = []
  p.on('pageerror', (e) => errors.push(String(e).slice(0, 200)))
  p.setDefaultNavigationTimeout(NAV_TIMEOUT)
  await p.evaluateOnNewDocument((kv) => {
    try {
      localStorage.setItem('spool.mock.session', JSON.stringify({ hum: 'HUM-1', email: 'owner@example.com', name: 'FirstName LastName', t: 't1' }))
      for (const k of Object.keys(kv)) if (sessionStorage.getItem('e2e-seeded-' + k) !== '1') { localStorage.setItem(k, kv[k]); sessionStorage.setItem('e2e-seeded-' + k, '1') }
    } catch { /* private mode */ }
  }, storage)
  await p.setViewport({ width: 1440, height: 900, isMobile: false, hasTouch: false, deviceScaleFactor: 1 })
  await p.goto(`${await base()}${path}`, { waitUntil: 'networkidle2' })
  await p.waitForSelector(CARD, { visible: true, timeout: NAV_TIMEOUT })
  await sleep(500)
  return { p, ctx, errors }
}

let srv = null
const base = async () => srv.base

srv = await startServer()
const browser = await launch()
try {
  /* ---- P1: nothing stored ---- */
  {
    const { p, ctx, errors } = await page(browser, {})
    await clickCard(p, 0)
    const s = await waitState(p, shown)
    ok('P1 nothing stored: a card click shows its topic in the right pane', shown(s) && s.reply, s)
    ok('P1 ... no page error', errors.length === 0, errors)
    await ctx.close()
  }

  /* ---- P2: a stored width from another section (SPL-6821) ---- */
  {
    const widths = JSON.stringify({ views: { flow: { sidebar: 340 }, channel: { sidebar: 244 } } })
    const { p, ctx } = await page(browser, { 'spool.pane-widths': widths })
    await clickCard(p, 0)
    const s = await waitState(p, shown)
    ok('P2 after a stored Flow width: a card click shows the pane', shown(s), s)
    await ctx.close()
  }

  /* ---- C1..C3: the thread pane stored collapsed (the owner's screen) ---- */
  {
    const { p, ctx, errors } = await page(browser, { 'spool.pane-collapsed': COLLAPSED })
    const before = await p.evaluate(paneState)
    ok('C1 start: the thread pane is stored collapsed', before.storedThreads, before)
    await clickCard(p, 0)
    const s = await waitState(p, shown)
    ok('C1 a card click shows the topic in the pane, not a strip', shown(s) && s.reply, s)
    ok('C1 ... and the pane is kept open (stored)', !s.storedThreads, s)

    await p.click('[data-test=pane-collapse-threads]')
    const strip = await waitState(p, (x) => x.collapsed)
    ok('C2 the triangle still collapses the open pane to its strip', strip.collapsed && strip.width < TOPIC_MIN && strip.storedThreads, strip)

    await clickCard(p, 1)
    const again = await waitState(p, shown)
    ok('C3 the next card click shows the pane again', shown(again), again)
    ok('C1-C3 ... no page error', errors.length === 0, errors)
    await ctx.close()
  }

  /* ---- C4: a deep link with the pane stored collapsed ---- */
  {
    const probe = await page(browser, {})
    const id = await probe.p.$eval(CARD, (a) => a.getAttribute('data-task-id'))
    await probe.ctx.close()
    const { p, ctx } = await page(browser, { 'spool.pane-collapsed': COLLAPSED }, `${PATH}?topic=${id}`)
    const s = await waitState(p, shown)
    ok('C4 a ?topic= link with the pane stored collapsed shows the pane', shown(s), { id, ...s })
    await ctx.close()
  }

  /* ---- L1: the lobby's right pane (live pane store) ---- */
  {
    const { p, ctx } = await page(browser, { 'spool.pane-collapsed': COLLAPSED }, '/lobby')
    await clickCard(p, 0)
    const s = await waitState(p, shown)
    ok('L1 the lobby, stored collapsed: a card click shows the pane', shown(s), s)
    await ctx.close()
  }

  /* ---- R1..R3: a reload keeps the collapse the reader made (R7 W1) ---- */
  for (const path of [PATH, '/lobby']) {
    const tag = path === PATH ? 'R1' : 'R3'
    const { p, ctx, errors } = await page(browser, {}, path)
    await clickCard(p, 0)
    await waitState(p, shown)
    await p.click('[data-test=pane-collapse-threads]')
    const strip = await waitState(p, (x) => x.collapsed)
    await p.reload({ waitUntil: 'networkidle2' })
    await p.waitForSelector(CARD, { visible: true, timeout: NAV_TIMEOUT })
    await sleep(1500)
    const after = await p.evaluate(paneState)
    ok(`${tag} ${path}: a reload after the triangle keeps the strip`, strip.collapsed && after.collapsed && after.storedThreads && /topic=/.test(after.url), { strip, after })
    if (tag === 'R1') {
      await clickCard(p, 1)
      const again = await waitState(p, shown)
      ok('R2 ... the next click on another card shows the pane', shown(again) && !again.storedThreads, again)
    }
    ok(`${tag} ... no page error`, errors.length === 0, errors)
    await ctx.close()
  }

  /* ---- X1..X4: a click on the topic collapsed on is explicit (R7 re-review W1) ---- */
  for (const path of [PATH, '/lobby']) {
    for (const leave of [false, true]) {
      const tag = (path === PATH ? ['X1', 'X2'] : ['X3', 'X4'])[leave ? 1 : 0]
      const { p, ctx, errors } = await page(browser, {}, path)
      await clickCard(p, 0)
      await waitState(p, shown)
      await p.click('[data-test=pane-collapse-threads]')
      const strip = await waitState(p, (x) => x.collapsed)
      let left = null
      if (leave) {
        await p.evaluate(() => document.querySelector('#__nuxt').__vue_app__.config.globalProperties.$router.replace({ query: {} }))
        left = await waitState(p, (x) => !/topic=/.test(x.url))
      }
      await clickCard(p, 0)
      const again = await waitState(p, shown)
      const what = leave ? 'left the topic (no ?topic=), a click on that card' : 'the same card again'
      ok(`${tag} ${path}: card, triangle, ${what} shows the pane`, strip.collapsed && (!left || !/topic=/.test(left.url)) && shown(again) && !again.storedThreads, { strip, left, again })
      ok(`${tag} ... no page error`, errors.length === 0, errors)
      await ctx.close()
    }
  }

  /* ---- W1, W2: a re-read of the open topic keeps the reader's collapse (R7 W2) ---- */
  for (const path of ['/lobby', PATH]) {
    const tag = path === PATH ? 'W2' : 'W1'
    const { p, ctx, errors } = await page(browser, {}, path)
    const id = await clickCard(p, 0)
    await waitState(p, shown)
    await p.click('[data-test=pane-collapse-threads]')
    const strip = await waitState(p, (x) => x.collapsed)
    const how = await p.evaluate((tid, lobby) => {
      const pinia = document.querySelector('#__nuxt').__vue_app__.config.globalProperties.$pinia
      if (lobby) {
        const pane = pinia._s.get('live-pane')
        if (!pane || pane.taskId !== tid) return 'no live-pane on ' + tid
        void pane.open(tid)
        return 'live-pane.open'
      }
      const topic = pinia._s.get('topic')
      if (!topic || !topic.target || topic.target.taskId !== tid) return 'no topic target on ' + tid
      topic.openTarget({ ...topic.target }, topic.rootMsg)
      return 'topic.openTarget'
    }, id, path === '/lobby')
    await sleep(1500)
    const after = await p.evaluate(paneState)
    ok(`${tag} ${path}: a re-read of the open topic (${how}) keeps the strip`, /open/.test(how) && strip.collapsed && after.collapsed && after.storedThreads, { how, strip, after })
    ok(`${tag} ... no page error`, errors.length === 0, errors)
    await ctx.close()
  }

  /* ---- Y1..Y3: the first open after a reload with no ?topic= is not the boot re-open (SPL-6930) ---- */
  for (const [tag, path, how] of [['Y1', PATH, 'link'], ['Y2', '/lobby', 'link'], ['Y3', '/lobby', 'show-here']]) {
    const { p, ctx, errors } = await page(browser, {}, path)
    const id = await clickCard(p, 0)
    await waitState(p, shown)
    await p.click('[data-test=pane-collapse-threads]')
    const strip = await waitState(p, (x) => x.collapsed)
    await p.evaluate(() => document.querySelector('#__nuxt').__vue_app__.config.globalProperties.$router.replace({ query: {} }))
    await waitState(p, (x) => !/topic=/.test(x.url))
    await p.reload({ waitUntil: 'networkidle2' })
    await p.waitForSelector(CARD, { visible: true, timeout: NAV_TIMEOUT })
    await sleep(1000)
    const reloaded = await p.evaluate(paneState)
    const did = await p.evaluate((tid, kind) => {
      const app = document.querySelector('#__nuxt').__vue_app__
      if (kind === 'link') {
        void app.config.globalProperties.$router.push({ query: { topic: tid } })
        return 'router.push'
      }
      const pinia = app.config.globalProperties.$pinia
      const topic = pinia._s.get('topic')
      const pane = pinia._s.get('live-pane')
      if (!topic || !pane) return 'no topic / live-pane store'
      topic.setTarget({ taskId: tid, mode: 'task', rootMsgId: '', parentTaskId: '' }, null)
      void pane.open(tid)
      return 'showHere'
    }, id, how)
    const after = await waitState(p, shown)
    ok(`${tag} ${path}: triangle, reload with no ?topic=, then ${did} to that topic shows the pane`,
      strip.collapsed && !/topic=/.test(reloaded.url) && shown(after) && !after.storedThreads, { strip, reloaded, after })
    ok(`${tag} ... no page error`, errors.length === 0, errors)
    await ctx.close()
  }
} catch (e) {
  ok('the suite ran to its end', false, String(e).slice(0, 300))
} finally {
  await browser.close()
  await srv.stop?.()
}

const failed = results.filter((r) => !r.ok)
console.log(`right-pane-open-collapsed: ${results.length - failed.length}/${results.length} passed`)
process.exit(failed.length ? 1 : 0)
