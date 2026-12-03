// SPL-7140 (owner HUM-10, t1 488a93a6, msgs ba5a6c3f and a6ca828a): on a
// channel's topic list, Space on the focused topic card only selects it
// (ticks / unticks its select box) and opens nothing; Enter still opens the
// topic. Against the lde mock (no hub), 1280x800 desktop.
//   1  ArrowDown cycles the focus card to card
//   2  Space on two cards ticks both ("2 selected"), their boxes are checked,
//      no topic opened and the focus stays on the card
//   3  ArrowDown still moves on after a Space
//   4  Space again unticks a card
//   5  Enter on a card opens its topic
//
// Red control (SPL-7140): on the base (useCardTopicSelect.onKey without the
// Space branch) checks 2 and 4 fail: Space opens the topic and ticks nothing.
//
// Run:
//   BASE_URL=<generated bundle> node tests/e2e/topic-card-space-select.test.mjs   # what CI does
//   node tests/e2e/topic-card-space-select.test.mjs                                 # nuxi dev
import { createRequire } from 'node:module'
import { pathToFileURL } from 'node:url'
import { startServer } from './lib/server.mjs'
import { CHROME_LAUNCH_ARGS } from './lib/viewport.mjs'

const NAV_TIMEOUT = Number(process.env.NAV_TIMEOUT ?? 60000)
const CH = 'spl7140-space-select'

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
      const href = spec.startsWith('/') ? pathToFileURL(spec).href : pathToFileURL(require.resolve(spec)).href
      const mod = await import(href)
      const puppeteer = mod.default ?? mod
      return puppeteer.launch({ executablePath: process.env.CHROME_PATH || '/usr/bin/google-chrome', headless: true, defaultViewport: null, args: CHROME_LAUNCH_ARGS })
    } catch { /* try the next spec */ }
  }
  throw new Error('puppeteer-core not resolvable: set PUPPETEER_CORE')
}

/** fn(arg) in the page until it is truthy, or `ms` runs out. */
async function until(p, fn, arg, ms = 6000) {
  const t0 = Date.now()
  while (Date.now() - t0 < ms) {
    if (await p.evaluate(fn, arg).catch(() => false)) return true
    await sleep(100)
  }
  return false
}

const card = (id) => `.spool-main article.msg[data-msg-id="${id}"]`
const mounted = (p) => until(p, () => Boolean(document.querySelector('#__nuxt')?.__vue_app__?.config.globalProperties.$pinia?._s.get('channel')), null, NAV_TIMEOUT)

/** A channel with one own topic per title, in order; their { msg_id, task_id }. */
const seed = (p, ch, titles) => p.evaluate(async ({ ch, titles }) => {
  const app = document.querySelector('#__nuxt').__vue_app__
  const store = app.config.globalProperties.$pinia._s.get('channel')
  await store.createChannel(ch).catch(() => {})
  await app.config.globalProperties.$router.push('/channel/' + ch)
  await new Promise((r) => setTimeout(r, 500))
  const out = []
  for (const t of titles) {
    const row = await store.send(t, undefined, undefined, undefined, 1)
    out.push({ msg_id: row.msg_id, task_id: row.task_id })
  }
  store.refresh = async () => {}
  return out
}, { ch, titles })

const signIn = (p) => p.evaluateOnNewDocument(() => {
  try { localStorage.setItem('spool.mock.session', JSON.stringify({ hum: 'HUM-1', email: 'owner@example.com', name: 'FirstName LastName', t: 't1' })) } catch { /* private mode */ }
})

/** What the page shows: the focused card, the ticked tasks, the open topic (store or URL). */
const state = (p) => p.evaluate(() => {
  const pinia = document.querySelector('#__nuxt').__vue_app__.config.globalProperties.$pinia
  const topic = pinia._s.get('topic')
  const active = document.activeElement
  return {
    focus: active?.matches?.('article.msg') ? active.getAttribute('data-msg-id') : null,
    ticked: [...(pinia._s.get('topicSelect')?.keys || [])],
    checked: [...document.querySelectorAll('.spool-main article.msg [data-test=topic-select-box]')].filter((b) => b.checked).length,
    open: Boolean(topic?.open) || /\/t\/|[?&](topic|t)=/.test(location.pathname + location.search),
    target: topic?.target?.taskId || topic?.parentTaskId || '',
  }
})

async function run(d) {
  const ts = await seed(d, CH, ['space one', 'space two', 'space three'])
  await d.waitForSelector(card(ts[2].msg_id), { visible: true, timeout: 10000 })
  const s0 = await state(d)
  ok('the list starts with nothing ticked and no topic open', s0.ticked.length === 0 && !s0.open, s0)
  /* the newest card is on top: focus it, then cycle with ArrowDown */
  const order = await d.evaluate(() => [...document.querySelectorAll('.spool-main article.msg')].filter((e) => e.getClientRects().length).map((e) => e.getAttribute('data-msg-id')))
  const mine = order.filter((id) => ts.some((t) => t.msg_id === id))
  await d.evaluate((sel) => document.querySelector(sel)?.focus(), card(mine[0]))
  await d.keyboard.press('ArrowDown')
  const s1 = await state(d)
  ok('1: ArrowDown moves the focus to the next card', s1.focus === mine[1], { s1, mine })
  await d.keyboard.press('Space')
  await d.keyboard.press('ArrowUp')
  await d.keyboard.press('Space')
  await sleep(300)
  const s2 = await state(d)
  ok('2: Space on two cards ticks both', s2.ticked.length === 2 && s2.checked === 2, s2)
  ok('2: no topic opened', !s2.open, s2)
  ok('2: the focus stays on the card', s2.focus === mine[0], s2)
  await d.keyboard.press('ArrowDown')
  await d.keyboard.press('ArrowDown')
  const s3 = await state(d)
  ok('3: ArrowDown still moves on after a Space', s3.focus === mine[2], s3)
  await d.keyboard.press('ArrowUp')
  await d.keyboard.press('Space')
  await sleep(300)
  const s4 = await state(d)
  ok('4: Space again unticks that card ("1 selected")', s4.ticked.length === 1 && s4.checked === 1 && !s4.open, s4)
  const want = ts.find((t) => t.msg_id === s4.focus)?.task_id || '?'
  await d.keyboard.press('Enter')
  const opened = await until(d, (want) => {
    const topic = document.querySelector('#__nuxt').__vue_app__.config.globalProperties.$pinia._s.get('topic')
    return Boolean(topic?.open) && (topic?.target?.taskId || topic?.parentTaskId) === want
  }, want, 6000)
  ok('5: Enter opens the focused card\'s topic', opened, { want, ...(await state(d)) })
}

async function desktop(browser, base) {
  const d = await browser.newPage()
  const errors = []
  d.on('pageerror', (e) => errors.push(String(e).slice(0, 200)))
  d.setDefaultNavigationTimeout(NAV_TIMEOUT)
  await signIn(d)
  await d.setViewport({ width: 1280, height: 800 })
  await d.goto(`${base}/channel/alerts`, { waitUntil: 'networkidle2' })
  await d.waitForSelector('.spool-shell', { timeout: NAV_TIMEOUT })
  await mounted(d)
  await run(d)
  ok('no page errors', errors.length === 0, errors)
  await d.close()
}

const srv = await startServer()
const browser = await launch()
try {
  await desktop(browser, srv.base)
} finally {
  await browser.close()
  await srv.stop()
}

const failed = results.filter((r) => !r.ok)
console.log(`\ntopic-card-space-select: ${results.length - failed.length}/${results.length} passed`)
process.exit(failed.length ? 1 : 0)
