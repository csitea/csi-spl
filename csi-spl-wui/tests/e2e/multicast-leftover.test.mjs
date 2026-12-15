// SPL-7796 (t1 14994187; owner msg 90feaa52): one post meant for one topic
// was stored in 9 topics at once. A selection left ticked in a topic list
// stays when a topic is opened, and the Omnibox's send multicasts to it
// (spec 186 4.9); on a phone nothing in the composer said so. Now, while 2+
// topics are ticked, the composer shows "Send to {n} topics" plainly, text or
// none, with one tap to clear. Against the lde mock, at 1280x800 and on a
// 390x844 touch phone:
//   V  x1 and x2 ticked, x3 open, the box empty: the composer shows the
//      multicast line, "Send to 2 topics", and its Clear (44x44 on the phone)
//   T  typed text: the line is still there when GO would fan the post out
//   C  one tap on Clear: the selection is empty, the line is gone, the text
//      stays, GO keeps its own words; the send is a reply in x3, not in x1
//      or x2
//
// Red control: on the base (fcdc9adb4, no multicast line in the composer)
// V fails at both widths: no [data-test=composer-multicast] is shown, and on
// the phone nothing but GO's hidden tooltip names the 2 topics.
//
// Run:
//   BASE_URL=<generated bundle> node tests/e2e/multicast-leftover.test.mjs   # what CI does
//   node tests/e2e/multicast-leftover.test.mjs                                 # nuxi dev
import { createRequire } from 'node:module'
import { pathToFileURL } from 'node:url'
import { startServer } from './lib/server.mjs'
import { CHROME_LAUNCH_ARGS } from './lib/viewport.mjs'

const NAV_TIMEOUT = Number(process.env.NAV_TIMEOUT ?? 60000)
const BOX = '[data-test=top-bar-omnibox]'
const LINE = '[data-test=composer-multicast]'
const CLEAR = '[data-test=composer-multicast-clear]'
const GO = `${BOX} [data-testid=send]`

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

const mounted = (p) => until(p, () => Boolean(document.querySelector('#__nuxt')?.__vue_app__?.config.globalProperties.$pinia?._s.get('channel')), null, NAV_TIMEOUT)
const signIn = (p) => p.evaluateOnNewDocument(() => {
  try { localStorage.setItem('spool.mock.session', JSON.stringify({ hum: 'HUM-1', email: 'owner@example.com', name: 'FirstName LastName', t: 't1' })) } catch { /* private mode */ }
})

/** A channel with one own topic per title, in order; their { msg_id, task_id, title }. */
const seed = (p, ch, titles) => p.evaluate(async ({ ch, titles }) => {
  const app = document.querySelector('#__nuxt').__vue_app__
  const store = app.config.globalProperties.$pinia._s.get('channel')
  await store.createChannel(ch).catch(() => {})
  await app.config.globalProperties.$router.push('/channel/' + ch)
  await new Promise((r) => setTimeout(r, 500))
  const out = []
  for (const t of titles) {
    const row = await store.send(t, undefined, undefined, undefined, 1)
    out.push({ msg_id: row.msg_id, task_id: row.task_id, title: t })
  }
  store.refresh = async () => {}
  return out
}, { ch, titles })

/** The selection becomes exactly `topics` (the select phase's store). */
const tick = (p, topics) => p.evaluate((topics) => {
  const s = document.querySelector('#__nuxt').__vue_app__.config.globalProperties.$pinia._s.get('topicSelect')
  s.clear()
  for (const t of topics) s.toggle({ task_id: t.task_id, channel: t.ch, title: t.title }, true)
  return s.count
}, topics)
const selCount = (p) => p.evaluate(() => document.querySelector('#__nuxt').__vue_app__.config.globalProperties.$pinia._s.get('topicSelect').count)
const openTopic = (p, id) => p.evaluate((id) => document.querySelector('#__nuxt').__vue_app__.config.globalProperties.$pinia._s.get('topic').openTopic(id), id)
const closeTopic = (p) => p.evaluate(() => document.querySelector('#__nuxt').__vue_app__.config.globalProperties.$pinia._s.get('topic').close?.())

/** The visible element `sel`: its box and words, or null. */
const shown = (p, sel) => p.evaluate((sel) => {
  const e = [...document.querySelectorAll(sel)].find((x) => x.getClientRects().length && getComputedStyle(x).visibility !== 'hidden')
  if (!e) return null
  const r = e.getBoundingClientRect()
  return { x: r.left + r.width / 2, y: r.top + r.height / 2, w: Math.round(r.width), h: Math.round(r.height), text: e.textContent.trim(), label: e.getAttribute('aria-label') || '' }
}, sel)
const goLabel = (p) => p.evaluate((sel) => [...document.querySelectorAll(sel)].find((x) => x.getClientRects().length)?.getAttribute('aria-label') || '', GO)
const field = (p) => p.evaluate((sel) => [...document.querySelectorAll(sel)].find((x) => x.getClientRects().length)?.value ?? null, `${BOX} textarea`)

async function typeInBox(p, text) {
  const sel = `${BOX} textarea`
  await p.waitForSelector(sel, { visible: true, timeout: 5000 })
  await p.focus(sel)
  await p.keyboard.type(text)
  await until(p, ({ f, t }) => [...document.querySelectorAll(f)].some((x) => x.value === t), { f: sel, t: text }, 3000)
}

/** For each topic: does its open pane hold a card with `text`? */
async function inTopics(p, topics, text) {
  const seen = []
  for (const t of topics) {
    await openTopic(p, t.task_id)
    seen.push(await until(p, (text) => [...document.querySelectorAll('.topic article.msg')].some((e) => e.getClientRects().length && e.textContent.includes(text)), text, t.expect === false ? 2500 : 8000))
    await closeTopic(p)
    await sleep(200)
  }
  return seen
}

async function run(browser, base, vp, tag) {
  const p = await browser.newPage()
  const errors = []
  p.on('pageerror', (e) => errors.push(String(e).slice(0, 200)))
  p.setDefaultNavigationTimeout(NAV_TIMEOUT)
  await signIn(p)
  await p.setViewport(vp)
  await p.goto(`${base}/channel/alerts`, { waitUntil: 'networkidle2' })
  await p.waitForSelector('.spool-shell', { timeout: NAV_TIMEOUT })
  await mounted(p)
  const ch = `spl7796-${tag}`
  const [x1, x2, x3] = (await seed(p, ch, [`left one ${tag}`, `left two ${tag}`, `left three ${tag}`])).map((t) => ({ ...t, ch }))
  const phone = vp.width <= 820

  /* V: x1 and x2 ticked in the list, then x3 opened, the box empty */
  ok(`V ${tag}: x1 and x2 ticked`, (await tick(p, [x1, x2])) === 2)
  await openTopic(p, x3.task_id)
  await until(p, () => [...document.querySelectorAll('.topic article.msg')].some((e) => e.getClientRects().length), null, 8000)
  ok(`V ${tag}: x3 open, the box empty`, (await field(p)) === '', await field(p))
  const lineOk = await until(p, (sel) => [...document.querySelectorAll(sel)].some((e) => e.getClientRects().length && /Send to 2 topics/.test(e.textContent)), LINE, 4000)
  ok(`V ${tag}: the composer shows "Send to 2 topics" with nothing typed`, lineOk, await shown(p, LINE))
  const clear = await shown(p, CLEAR)
  ok(`V ${tag}: ... with its Clear, named "Clear selection"`, Boolean(clear && clear.label === 'Clear selection'), clear)
  if (phone) ok(`V ${tag}: Clear is a 44x44 tap target`, Boolean(clear && clear.w >= 44 && clear.h >= 44), clear)

  /* T: typed text: GO would fan out, and the line still says so */
  const text = `left-${tag} ${Date.now().toString(36)}`
  await typeInBox(p, text)
  ok(`T ${tag}: GO reads "Send to 2 topics"`, (await goLabel(p)) === 'Send to 2 topics', await goLabel(p))
  ok(`T ${tag}: the line is still shown`, Boolean(await shown(p, LINE)), await shown(p, LINE))

  /* C: one tap on Clear: an ordinary reply in x3 */
  const c = await shown(p, CLEAR)
  if (c && phone) await p.touchscreen.tap(Math.round(c.x), Math.round(c.y))
  else if (c) await p.mouse.click(Math.round(c.x), Math.round(c.y))
  ok(`C ${tag}: one tap on Clear: the selection is empty`, await until(p, () => document.querySelector('#__nuxt').__vue_app__.config.globalProperties.$pinia._s.get('topicSelect').count === 0, null, 3000), await selCount(p))
  ok(`C ${tag}: the line is gone`, await until(p, (sel) => ![...document.querySelectorAll(sel)].some((e) => e.getClientRects().length), LINE, 3000))
  ok(`C ${tag}: the typed text stays`, (await field(p)) === text, await field(p))
  const label = await goLabel(p)
  ok(`C ${tag}: GO keeps its own words`, label !== '' && !/Send to/.test(label), label)
  const go = await shown(p, GO)
  if (go) await p.mouse.click(Math.round(go.x), Math.round(go.y))
  ok(`C ${tag}: the reply lands in the open x3`, await until(p, (text) => [...document.querySelectorAll('.topic article.msg')].some((e) => e.getClientRects().length && e.textContent.includes(text)), text, 8000))
  await closeTopic(p)
  await sleep(200)
  const seen = await inTopics(p, [{ ...x1, expect: false }, { ...x2, expect: false }], text)
  ok(`C ${tag}: the text is not in x1 or x2`, !seen[0] && !seen[1], seen)
  ok(`V+T+C ${tag}: no page errors`, errors.length === 0, errors)
  await p.close()
}

const srv = await startServer()
const browser = await launch()
try {
  await run(browser, srv.base, { width: 1280, height: 800 }, 'desk')
  await run(browser, srv.base, { width: 390, height: 844, isMobile: true, hasTouch: true, deviceScaleFactor: 2 }, 'phone')
} finally {
  await browser.close()
  await srv.stop()
}

const failed = results.filter((r) => !r.ok)
console.log(`\nmulticast-leftover: ${results.length - failed.length}/${results.length} passed`)
process.exit(failed.length ? 1 : 0)
