// SPL-8687 (owner HUM-10, t1 a246789e, msgs 1a579934 and fabf093c): "on the
// other than the t1 workspace, the selection of the polls is lost", "I have
// selected the E option, but it does not show in the UI after I have selected
// it". Prd (a workspace other than t1, topic a6335bf8): two agent polls as
// replies in one topic, the first answered with a click (C), the second
// (5 options A..E) clicked on E: no answer was posted and E did not show.
//
// In Chrome, on the mock tenant, reader HUM-1 opens a topic whose replies are
// two agent polls, as the prd rows were (channel set, to HUM-1). With a REAL
// mouse (press and release, as a person clicks; element.click() skips that):
//   1. click C on the first poll: C shows picked, one answer is posted
//   2. click E on the second poll: E shows picked, one answer is posted
// twice: E 1.5 s and 3 s after C's answer shows sent (past the form's
// 1.2 s scroll hold, PollForm holdPlace; the owner clicked about 27 s later
// on prd). Red on master: the answered poll's card, off its size estimate
// while it held the focus, is drawn one frame at its old size when the
// press moves the focus away, the pane's scroll clamps under the pointer
// and the release lands on another element: no click, no change, no answer.
//
// Run:
//   pnpm run test:e2e poll-answer-kept-topic
//   BASE_URL=<generated bundle> pnpm run test:e2e poll-answer-kept-topic   # what CI does
import { createRequire } from 'node:module'
import { pathToFileURL } from 'node:url'
import { startServer } from './lib/server.mjs'
import { CHROME_LAUNCH_ARGS } from './lib/viewport.mjs'

const NAV_TIMEOUT = Number(process.env.NAV_TIMEOUT ?? 60000)
const PATH = '/channel/alerts'
const WAIT_MS = 15000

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

const POLL1 = 'What do you want?\n\n```poll\nWhat do you want?\n(A) The first way\n(B) The second way\n(C) Something else: I\'ll write it here\n```'
const POLL2 = 'What should come back here?\n\n```poll\nManual photos: what do you want from them?\n(A) The whole manual as clean text\n(B) The manual translated to English\n(C) The manual translated to Bulgarian\n(D) A short how-to\n(E) Something else: I\'ll write it here\n```'

/* a topic: the reader's opener, then two agent polls as its replies */
function seedRows(channel, p1, p2) {
  const at = (s) => new Date(Date.now() - s * 1000).toISOString()
  const task = crypto.randomUUID()
  const ids = { task, p1: crypto.randomUUID(), p2: crypto.randomUUID() }
  const row = (id, from, to, body, s, parent) => ({ v: 1, msg_id: id, task_id: task, ts: at(s), from, to, kind: 'note', body, files: [], channel, parent_task_id: parent ? null : task, is_parent: parent ? 1 : 0 })
  const rows = [
    row(task, 'HUM-1', '@channel', 'A topic with two polls', 120, true),
    row(ids.p1, 'CLE-07', 'HUM-1', p1, 60),
    row(ids.p2, 'CLE-07', 'HUM-1', p2, 30),
  ]
  return { ids, rows }
}

async function adopt(p) {
  await p.waitForSelector('.spool-main article.msg[data-msg-id]', { timeout: NAV_TIMEOUT })
  await p.evaluate(() => {
    const session = document.querySelector('#__nuxt').__vue_app__.config.globalProperties.$pinia._s.get('session')
    session.adopt({ hum: 'HUM-1', email: 'member@example.com', name: 'FirstName LastName', t: 't1' })
  })
}

/* the form of message `id` in the topic pane (not the feed) */
const formSel = (id) => `[data-testid=poll-form][data-poll-id="${id}"]`

/* the answers to form `id` any store holds: their bodies */
function answers(p, id) {
  return p.evaluate((id) => {
    const out = new Set()
    for (const [, st] of document.querySelector('#__nuxt').__vue_app__.config.globalProperties.$pinia._s) {
      for (const v of Object.values(st)) {
        if (!Array.isArray(v)) continue
        for (const m of v) if (m && String(m.body || '').includes(`Poll: ${id}`) && /^Answer:/m.test(String(m.body || ''))) out.add(String(m.msg_id || m.body))
      }
    }
    return out.size
  }, id)
}

/* the keys form `id` shows picked */
function picked(p, id) {
  return p.evaluate((sel) => [...document.querySelectorAll(`${sel} [data-testid=poll-option] input`)].filter((i) => i.checked).map((i) => i.value), formSel(id))
}

/* a person's click: the mouse pressed and released on option `key` */
async function mouseClick(p, id, key) {
  const sel = `${formSel(id)} [data-testid=poll-option][data-poll-key=${key}] input`
  await p.waitForSelector(sel, { timeout: WAIT_MS })
  await p.evaluate((sel) => document.querySelector(sel).scrollIntoView({ block: 'center' }), sel)
  const box = await (await p.$(sel)).boundingBox()
  await p.mouse.move(box.x + box.width / 2, box.y + box.height / 2)
  await p.mouse.down()
  await p.mouse.up()
}

/* until option `key` shows picked and the form shows its answer sent; a
   timeout is a failed check of its own, never swallowed */
async function waitAnswered(p, id, key) {
  try {
    await p.waitForFunction((sel, key) => {
      const i = document.querySelector(`${sel} [data-testid=poll-option][data-poll-key=${key}] input`)
      return i && i.checked && document.querySelector(`${sel} [data-testid=poll-state]`)?.getAttribute('data-state') === 'sent'
    }, { timeout: WAIT_MS }, formSel(id), key)
    return ''
  } catch (e) {
    return String(e && e.message || e).slice(0, 120)
  }
}

async function twoPolls(browser, pauseMs) {
  const tag = `E ${pauseMs} ms after C`
  const p = await browser.newPage()
  const errors = []
  p.on('pageerror', (e) => errors.push(String(e).slice(0, 200)))
  await p.setViewport({ width: 1440, height: 900 })
  await p.goto(server.base + PATH, { waitUntil: 'networkidle2', timeout: NAV_TIMEOUT })
  await adopt(p)
  const channel = await p.evaluate(() => document.querySelector('#__nuxt').__vue_app__.config.globalProperties.$pinia._s.get('channel').active || 'alerts')
  const { ids, rows } = await p.evaluate(`(${seedRows.toString()})(${[channel, POLL1, POLL2].map((x) => JSON.stringify(x)).join(', ')})`)
  await p.evaluate((rows) => localStorage.setItem('spool.mock.extra-messages', JSON.stringify(rows)), rows)
  await p.goto(`${server.base}/channel/${channel}?topic=${ids.task}`, { waitUntil: 'networkidle2', timeout: NAV_TIMEOUT })
  await adopt(p)
  await p.waitForSelector(formSel(ids.p2), { timeout: WAIT_MS })

  await mouseClick(p, ids.p1, 'C')
  const wait1 = await waitAnswered(p, ids.p1, 'C')
  ok(`${tag}: poll 1: the form shows C picked and its answer sent within ${WAIT_MS} ms`, !wait1, wait1 || undefined)
  ok(`${tag}: poll 1: the clicked option C shows picked`, (await picked(p, ids.p1)).join() === 'C', await picked(p, ids.p1))
  ok(`${tag}: poll 1: one answer is posted`, (await answers(p, ids.p1)) === 1, await answers(p, ids.p1))

  /* a wait for the clock, not for an event: the case IS "a person clicks
     later" (a fixture, wait-event rule 2.12.6) */
  await new Promise((r) => setTimeout(r, pauseMs))
  await mouseClick(p, ids.p2, 'E')
  const wait2 = await waitAnswered(p, ids.p2, 'E')
  ok(`${tag}: poll 2: the form shows E picked and its answer sent within ${WAIT_MS} ms`, !wait2, wait2 || undefined)
  ok(`${tag}: poll 2: the clicked option E shows picked`, (await picked(p, ids.p2)).join() === 'E', await picked(p, ids.p2))
  ok(`${tag}: poll 2: one answer is posted`, (await answers(p, ids.p2)) === 1, await answers(p, ids.p2))
  ok(`${tag}: no page error`, errors.length === 0, errors)
  await p.evaluate(() => localStorage.removeItem('spool.mock.extra-messages'))
  await p.close()
}

const server = await startServer()
const browser = await launch()
try {
  await twoPolls(browser, 1500)
  await twoPolls(browser, 3000)
} finally {
  await browser.close()
  await server.stop()
}

const failed = results.filter((r) => !r.ok)
console.log(failed.length ? `FAIL: ${failed.length}/${results.length} checks failed` : `${results.length}/${results.length} checks passed`)
process.exit(failed.length ? 1 : 0)
