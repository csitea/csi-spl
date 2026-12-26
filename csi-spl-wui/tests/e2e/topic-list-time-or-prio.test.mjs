// Spec 150 row B8a (SPL-9665; owner HUM-10, t1 8359ccff, msg 5cbde351: "If
// the discussions are sorted by their priority, then the time of the update of
// the discussions must not be shown. If they are sorted by last updated, then
// the time should be shown. But the priority label must be shown if the issues
// are sorted by priority."). Real browser, mock tenant, phone 390 then desktop
// 1440, a channel (#alerts) holding a priority 1 and a priority 3 discussion:
//
//   last      both cards show their update time; the P1 card its label, the
//             P3 card none (spec 150 B8, unchanged)
//   priority  both cards show their label, P3 too, and no update time; the
//             switch from Last update needs no reload (the same card node)
//   back      Last update again: the times are back, the P3 label gone
//   open      the P3 discussion open under the priority sort: the messages of
//             the open discussion keep their times (only the list changes)
//
// Red control: run it on a tree without B8a (MessageFeed's list-sort, the
// card's prioSorted): red on every "priority" line.
//
//   BASE_URL=<generated bundle> pnpm run test:e2e topic-list-time-or-prio
import { createRequire } from 'node:module'
import { pathToFileURL } from 'node:url'
import { startServer } from './lib/server.mjs'
import { CHROME_LAUNCH_ARGS } from './lib/viewport.mjs'

const NAV = Number(process.env.NAV_TIMEOUT ?? 60000)
const CHANNEL = '/channel/alerts'
const NOW = Date.now()
const iso = (minAgo) => new Date(NOW - minAgo * 60000).toISOString()
const id = (n) => `96659665-9665-4966-8966-9665966596${String(n).padStart(2, '0')}`
const row = (task, n, minAgo, body, parent = 1) => ({ v: 1, msg_id: n ? id(n) : task, task_id: task, ts: iso(minAgo), from: 'CLE-07', from_box: 'box-a', to: '@channel', kind: 'note', body, channel: 'alerts', parent_task_id: null, is_parent: parent, files: [] })
const P1 = id(1)
const P3 = id(2)
const EXTRA = [
  row(P1, 0, 40, 'priority 1 discussion'),
  row(P3, 0, 30, 'priority 3 discussion'),
  row(P3, 11, 29, 'a reply in the priority 3 discussion', 0),
]
const PRIORITIES = { [P1]: 1 }

const results = []
const ok = (name, pass, ev) => {
  results.push({ name, ok: pass })
  console.log(`  ${pass ? 'OK  ' : 'FAIL'} ${name}${pass || ev === undefined ? '' : ' ' + JSON.stringify(ev)}`)
}
const sleep = (ms) => new Promise((r) => setTimeout(r, ms))

async function launch() {
  const require = createRequire(import.meta.url)
  const href = pathToFileURL(require.resolve('puppeteer-core')).href
  const mod = await import(href)
  const puppeteer = mod.default ?? mod
  return puppeteer.launch({ executablePath: process.env.CHROME_PATH || '/usr/bin/google-chrome', headless: true, defaultViewport: null, args: CHROME_LAUNCH_ARGS })
}

/* a list card (pane 2, never a card of the open discussion) as the reader sees
   it: its priority label and its update time ('' = none drawn); null = no card */
function card(task) {
  const el = [...document.querySelectorAll(`.feed-body article.msg[data-msg-id="${task}"]`)].find((e) => !e.closest('[data-test=topic-section]'))
  if (!el) return null
  const b = el.querySelector('[data-testid=topic-priority-badge]')
  const tm = el.querySelector('.msg-time:not(.msg-time--sending)')
  return { prio: b ? b.getAttribute('data-priority') || '?' : '', time: tm ? tm.textContent.trim() || '(empty)' : '' }
}

async function choose(p, value) {
  const now = await p.$eval('[data-testid=topic-list-control]', (el) => el.getAttribute('data-sort'))
  if (now === value) return
  const open = await p.$('[data-testid=topic-list-sort-group]')
  if (!open) await p.click('[data-testid=topic-list-sort]')
  await p.waitForSelector(`[data-testid=topic-list-sort-${value}]`, { timeout: 5000 })
  await p.click(`[data-testid=topic-list-sort-${value}]`)
  await p.keyboard.press('Escape')
  await p.waitForFunction((v) => document.querySelector('[data-testid=topic-list-control]')?.getAttribute('data-sort') === v, { timeout: 5000 }, value)
  await sleep(300)
}

async function run(browser, width) {
  const tag = width < 600 ? `phone ${width}` : `desktop ${width}`
  const phone = width < 600
  const ctx = await browser.createBrowserContext()
  const p = await ctx.newPage()
  const errors = []
  p.on('pageerror', (e) => errors.push(String(e).slice(0, 200)))
  await p.evaluateOnNewDocument((extra, prio) => {
    try {
      localStorage.setItem('spool.mock.session', JSON.stringify({ hum: 'HUM-1', email: 'hum-1@example.com', name: 'FirstName LastName', t: 't1' }))
      localStorage.setItem('spool.mock.extra-messages', JSON.stringify(extra))
      localStorage.setItem('spool.mock.priorities', JSON.stringify(prio))
    } catch { /* about:blank */ }
  }, EXTRA, PRIORITIES)
  await p.setViewport({ width, height: phone ? 844 : 900, isMobile: phone, hasTouch: phone })
  try {
    await p.goto(server.base + CHANNEL, { waitUntil: 'networkidle2', timeout: NAV })
    await p.waitForSelector(`.feed-body article.msg[data-msg-id="${P3}"]`, { timeout: NAV })
    await p.waitForSelector('[data-testid=topic-list-control]', { timeout: 10000 })
    await choose(p, 'last')
    const last1 = await p.evaluate(card, P1)
    const last3 = await p.evaluate(card, P3)
    ok(`${tag}: last: both cards show their update time`, Boolean(last1?.time) && Boolean(last3?.time), { last1, last3 })
    ok(`${tag}: last: the P1 card shows its label, the P3 card none`, last1?.prio === '1' && last3?.prio === '', { last1, last3 })

    await p.evaluate((t) => { window.__card = [...document.querySelectorAll(`.feed-body article.msg[data-msg-id="${t}"]`)].find((e) => !e.closest('[data-test=topic-section]')) }, P3)
    await choose(p, 'priority')
    const pr1 = await p.evaluate(card, P1)
    const pr3 = await p.evaluate(card, P3)
    ok(`${tag}: priority: both cards show their label, the default 3 too`, pr1?.prio === '1' && pr3?.prio === '3', { pr1, pr3 })
    ok(`${tag}: priority: no card shows an update time`, pr1?.time === '' && pr3?.time === '', { pr1, pr3 })
    const same = await p.evaluate((t) => window.__card === [...document.querySelectorAll(`.feed-body article.msg[data-msg-id="${t}"]`)].find((e) => !e.closest('[data-test=topic-section]')) && Boolean(window.__card?.isConnected), P3)
    ok(`${tag}: priority: the switch needed no reload (the same card node)`, same)

    await choose(p, 'last')
    const back1 = await p.evaluate(card, P1)
    const back3 = await p.evaluate(card, P3)
    ok(`${tag}: back to last: the times are back, the P3 label gone`, Boolean(back1?.time) && Boolean(back3?.time) && back1?.prio === '1' && back3?.prio === '', { back1, back3 })

    /* the open discussion keeps its times under the priority sort */
    await choose(p, 'priority')
    await p.evaluate(async (to) => {
      await document.querySelector('#__nuxt').__vue_app__.config.globalProperties.$router.push(to)
    }, `${CHANNEL}?topic=${P3}`)
    await p.waitForSelector(`[data-test=topic-section] article.msg[data-msg-id="${id(11)}"]`, { timeout: 15000 })
    await sleep(300)
    const pane = await p.evaluate(() => [...document.querySelectorAll('[data-test=topic-section] article.msg')].map((el) => ({ id: el.getAttribute('data-msg-id'), time: el.querySelector('.msg-time:not(.msg-time--sending)')?.textContent?.trim() || '' })))
    ok(`${tag}: open: every message of the open discussion keeps its time`, pane.length >= 2 && pane.every((m) => m.time), pane)
    if (!phone) {
      const list3 = await p.evaluate(card, P3)
      ok(`${tag}: open: the list card beside it still shows the label and no time`, list3?.prio === '3' && list3?.time === '', list3)
    }
    await p.evaluate(() => localStorage.removeItem('spool-topic-list-sort'))
    ok(`${tag}: no page error`, errors.length === 0, errors)
  } finally {
    await ctx.close()
  }
}

const server = await startServer()
const browser = await launch()
let code = 0
try {
  for (const w of [390, 1440]) await run(browser, w)
} catch (e) {
  console.error(e)
  code = 1
} finally {
  await browser.close()
  await server.stop()
}
const failed = results.filter((r) => !r.ok)
console.log(`\ntopic-list-time-or-prio: ${results.length - failed.length}/${results.length} passed`)
if (failed.length || code) process.exit(1)
