// SPL-7586 (owner HUM-10, t1 19f781b0, msg fada09c3): "the permanent label
// for 'moved from another topic' is not needed to be shown on the 'show
// titles' only listing for the topics listing in the channels".
//
// A channel's topic list holds three moved cards, one per form of the note:
// "moved from #channel", "moved from “<topic>”" and "moved from another
// topic". In the titles mode none of them shows the note; in 5 rows and in
// full every one still does.
//
// Run:
//   pnpm run test:e2e titles-no-moved-note
//   BASE_URL=<generated bundle> pnpm run test:e2e titles-no-moved-note   # what CI does

import { createRequire } from 'node:module'
import { pathToFileURL } from 'node:url'
import { startServer } from './lib/server.mjs'
import { CHROME_LAUNCH_ARGS } from './lib/viewport.mjs'

const NAV_TIMEOUT = Number(process.env.NAV_TIMEOUT ?? 60000)
const PATH = '/channel/alerts'

const results = []
const ok = (name, pass, ev) => {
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
      return puppeteer.launch({
        executablePath: process.env.CHROME_PATH || '/usr/bin/google-chrome',
        headless: true,
        args: CHROME_LAUNCH_ARGS,
      })
    } catch { /* try the next spec */ }
  }
  throw new Error('puppeteer-core not resolvable: set PUPPETEER_CORE')
}

/* Wait for `fn(arg)` in the page to be truthy; its last value either way. */
async function until(p, fn, arg, ms) {
  try {
    await p.waitForFunction(fn, { timeout: ms, polling: 'raf' }, arg)
  } catch { /* the caller asserts */ }
  return p.evaluate(fn, arg)
}

async function open(browser, vp) {
  const p = await browser.newPage()
  const errors = []
  p.on('pageerror', (e) => errors.push(String(e).slice(0, 200)))
  await p.setViewport(vp)
  await p.goto(server.base + PATH, { waitUntil: 'networkidle2', timeout: NAV_TIMEOUT })
  await p.waitForSelector('.spool-main article.msg[data-msg-id]', { timeout: NAV_TIMEOUT })
  await p.evaluate(() => {
    const session = document.querySelector('#__nuxt').__vue_app__.config.globalProperties.$pinia._s.get('session')
    session.adopt({ hum: 'HUM-1', email: 'member@example.com', name: 'FirstName LastName', t: 't1' })
  })
  return { p, errors }
}

/* The home topic and the three moved cards, one per form of the note. */
function seedCards(p) {
  return p.evaluate(() => {
    const pinia = document.querySelector('#__nuxt').__vue_app__.config.globalProperties.$pinia
    const channel = pinia._s.get('channel')
    const ch = channel.active || 'alerts'
    const now = new Date().toISOString()
    const row = (body, extra) => ({
      v: 1,
      msg_id: crypto.randomUUID(),
      task_id: crypto.randomUUID(),
      ts: now,
      from: 'CLE-07',
      to: '@channel',
      kind: 'note',
      body,
      files: [],
      channel: ch,
      parent_task_id: null,
      is_parent: 1,
      ...extra,
    })
    const home = row('SPL-7586 home topic', {})
    const fromChannel = row('SPL-7586 moved from a channel', { moved_at: now, moved_from_channel: 'elsewhere-7586' })
    const fromTopic = row('SPL-7586 moved from a known topic', { moved_at: now, moved_from_task: home.task_id })
    const fromUnknown = row('SPL-7586 moved from an unknown topic', { moved_at: now, moved_from_task: crypto.randomUUID() })
    const rows = [home, fromChannel, fromTopic, fromUnknown]
    try {
      const extra = JSON.parse(localStorage.getItem('spool.mock.extra-messages') || '[]')
      localStorage.setItem('spool.mock.extra-messages', JSON.stringify([...extra, ...rows]))
    } catch { /* private mode */ }
    channel.messages = [...channel.messages, ...rows]
    return [fromChannel.msg_id, fromTopic.msg_id, fromUnknown.msg_id]
  })
}

/* The clip mode, through the middle pane's header control. */
async function setMode(p, m) {
  await p.evaluate((m) => document.querySelector(`.spool-main [data-testid=card-clip-${m}], [data-testid=card-clip-${m}]`)?.click(), m)
  return until(p, (m) => document.querySelector('[data-testid=card-clip-control]')?.getAttribute('data-mode') === m, m, 5000)
}

/* Per moved card: is it rendered, and the text of its note ('' when none). */
const notes = (p, ids) => p.evaluate((ids) => ids.map((id) => {
  const card = document.querySelector(`.spool-main article.msg[data-msg-id="${id}"]`)
  return { card: Boolean(card), note: card?.querySelector('[data-testid=msg-moved]')?.textContent.trim() || '' }
}), ids)

async function modeCase(browser, vp, tag) {
  const { p, errors } = await open(browser, vp)
  const ids = await seedCards(p)
  const cardsIn = (ids) => ids.every((id) => document.querySelector(`.spool-main article.msg[data-msg-id="${id}"]`))
  for (const m of ['rows', 'titles', 'full', 'titles', 'rows']) {
    const set = await setMode(p, m)
    await until(p, cardsIn, ids, 15000)
    if (m === 'titles') {
      const got = await until(p, (ids) => ids.every((id) => !document.querySelector(`.spool-main article.msg[data-msg-id="${id}"] [data-testid=msg-moved]`)), ids, 5000)
      const seen = await notes(p, ids)
      ok(`${tag}: titles, the three moved cards show no "moved from" line`, set && got && seen.every((s) => s.card && !s.note), seen)
    } else {
      const got = await until(p, (ids) => ids.every((id) => document.querySelector(`.spool-main article.msg[data-msg-id="${id}"] [data-testid=msg-moved]`)), ids, 5000)
      const seen = await notes(p, ids)
      const forms = seen.map((s) => s.note)
      const three = forms[0].includes('#elsewhere-7586') && forms[1].includes('SPL-7586 home topic') && forms[2].length > 0
      ok(`${tag}: ${m}, each moved card shows its "moved from" line, all three forms`, set && got && three, seen)
    }
  }
  ok(`${tag}: no page error`, errors.length === 0, errors)
  await p.close()
}

const PHONE = { width: 390, height: 844, isMobile: true, hasTouch: true }
const DESKTOP = { width: 1440, height: 900 }
const server = await startServer()
const browser = await launch()
try {
  await modeCase(browser, DESKTOP, '1440px')
  await modeCase(browser, PHONE, '390px')
} finally {
  await browser.close()
  await server.stop()
}

const failed = results.filter((r) => !r.ok)
console.log(failed.length ? `FAIL: ${failed.length}/${results.length} checks failed` : `${results.length}/${results.length} checks passed`)
process.exit(failed.length ? 1 : 0)
