// Spec 196 3.3 (SPL-8105, SPL-8100; owner HUM-10, t1 86e4ef5b, msg 58f18889:
// a tag listing works the way a channel's topic list does): ONE card's own
// menu on /tag/<slug>, against the lde mock (no hub). Each case lists 2
// topics of 2 channels that carry one tag and acts on the first.
//
//   A  the card menu's Archive: that card leaves the list at once, the
//      other stays
//   D  the card menu's Delete asks first; Cancel keeps the card; confirmed,
//      it leaves the list at once, the other stays
//   L  the Delete dialog's Archive link: the card leaves at once
//
// The card must leave with no hub frame: the mock sends none, and live the
// list must not wait for one (it did: the page had no `deleted` listener,
// the card stayed until topic-tags.ts handled the hub's frame). A refused
// archive keeps the card: the card emits only after the hub said yes
// (tests/unit/card-topic-actions.test.mjs, case E).
//
// Run:
//   BASE_URL=<generated mock bundle> node tests/e2e/topic-tag-card-drop.test.mjs
import { createRequire } from 'node:module'
import { pathToFileURL } from 'node:url'
import { startServer } from './lib/server.mjs'
import { CHROME_LAUNCH_ARGS } from './lib/viewport.mjs'

const NAV_TIMEOUT = Number(process.env.NAV_TIMEOUT ?? 60000)
const CH_A = 's196-drop-a'
const CH_B = 's196-drop-b'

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

/** fn(arg) in the page until it is truthy, or `ms` runs out: false, which the check then reports. */
async function until(p, fn, arg, ms = 6000) {
  const t0 = Date.now()
  while (Date.now() - t0 < ms) {
    if (await p.evaluate(fn, arg)) return true
    await sleep(100)
  }
  return false
}

const card = (t) => `.spool-main article.msg[data-msg-id="${t.msg_id}"]`
/** A click on the visible `sel`; false (not a throw) when there is none, so the red run reports every case. */
async function click(p, sel, ms = 4000) {
  const there = await until(p, (sel) => [...document.querySelectorAll(sel)].some((e) => e.getClientRects().length && !e.disabled), sel, ms)
  if (there) await p.click(sel)
  return there
}
const push = (p, to) => p.evaluate((to) => document.querySelector('#__nuxt').__vue_app__.config.globalProperties.$router.push(to), to)
const onScreen = (p, t) => p.evaluate((sel) => [...document.querySelectorAll(sel)].some((e) => e.getClientRects().length), card(t))
/** The card is not in the list any more (2 s: "at once", the mock answers in a tick). */
const left = (p, t) => until(p, (sel) => ![...document.querySelectorAll(sel)].some((e) => e.getClientRects().length), card(t), 2000)

/** One topic in each of the 2 channels, both carrying `tag`; then /tag/<tag> with both cards listed. */
async function seedTag(p, tag) {
  const ts = await p.evaluate(async ({ tag, chs }) => {
    const g = document.querySelector('#__nuxt').__vue_app__.config.globalProperties
    const store = g.$pinia._s.get('channel')
    const out = []
    for (const ch of chs) {
      if (!store.channels.some((c) => (c.id || c.name || c) === ch)) await store.createChannel(ch).catch(() => {})
      await g.$router.push('/channel/' + ch)
      await new Promise((r) => setTimeout(r, 400))
      const row = await store.send(`${tag} in ${ch}`, undefined, undefined, undefined, 1)
      await g.$pinia._s.get('topic-tags').addTag(row.task_id, tag)
      out.push({ ch, msg_id: row.msg_id, task_id: row.task_id })
    }
    return out
  }, { tag, chs: [CH_A, CH_B] })
  await push(p, '/tag/' + tag)
  for (const t of ts) await p.waitForSelector(card(t), { visible: true, timeout: 10000 })
  return ts
}

/** Open `t`'s card menu and pick `item` (msg-menu-<item>). */
async function pick(p, t, item) {
  await p.hover(card(t))
  await click(p, `${card(t)} [data-testid=msg-menu-btn]`)
  return click(p, `[data-testid=msg-menu-${item}]`)
}

async function archive(p) {
  const ts = await seedTag(p, 'td-archive')
  ok('A: the card menu offers Archive', await pick(p, ts[0], 'archive'))
  ok('A: the archived card leaves the tag listing at once', await left(p, ts[0]))
  ok('A: the other card stays', await onScreen(p, ts[1]))
}

async function remove(p) {
  const ts = await seedTag(p, 'td-delete')
  ok('D: the card menu offers Delete', await pick(p, ts[0], 'delete-topic'))
  ok('D: Delete asks first', await click(p, '[data-testid=topic-delete-cancel]'))
  await until(p, () => !document.querySelector('[data-testid=topic-delete-confirm]'), null, 3000)
  ok('D: Cancel keeps the card', await onScreen(p, ts[0]))
  await pick(p, ts[0], 'delete-topic')
  ok('D: confirmed', await click(p, '[data-testid=topic-delete-confirm]'))
  ok('D: the deleted card leaves the tag listing at once', await left(p, ts[0]))
  ok('D: the other card stays', await onScreen(p, ts[1]))
}

async function archiveLink(p) {
  const ts = await seedTag(p, 'td-link')
  await pick(p, ts[0], 'delete-topic')
  ok('L: the Delete dialog offers Archive', await click(p, '[data-testid=topic-delete-archive]'))
  ok('L: the archived card leaves the tag listing at once', await left(p, ts[0]))
  ok('L: the other card stays', await onScreen(p, ts[1]))
}

const srv = await startServer()
const browser = await launch()
try {
  const p = await browser.newPage()
  const errors = []
  p.on('pageerror', (e) => errors.push(String(e).slice(0, 200)))
  await p.evaluateOnNewDocument(() => {
    try {
      localStorage.setItem('spool.mock.session', JSON.stringify({ hum: 'HUM-1', email: 'owner@example.com', name: 'FirstName LastName', t: 't1' }))
    } catch { /* no storage: the checks fail */ }
  })
  await p.setViewport({ width: 1280, height: 800 })
  await p.goto(`${srv.base}/channel/alerts`, { waitUntil: 'networkidle2', timeout: NAV_TIMEOUT })
  const up = await until(p, () => {
    const s = document.querySelector('#__nuxt')?.__vue_app__?.config.globalProperties.$pinia?._s
    return Boolean(s?.get('channel') && s.get('topic-tags'))
  }, null, NAV_TIMEOUT)
  if (!up) throw new Error('the app did not start')
  await archive(p)
  await remove(p)
  await archiveLink(p)
  ok('no page errors', errors.length === 0, errors)
  await p.close()
} finally {
  await browser.close()
  await srv.stop()
}

const failed = results.filter((r) => !r.ok)
console.log(`\ntopic-tag-card-drop: ${results.length - failed.length}/${results.length} passed`)
process.exit(failed.length ? 1 : 0)
