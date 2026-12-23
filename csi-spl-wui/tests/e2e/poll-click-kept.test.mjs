// SPL-9247 (owner HUM-10, t1 66e16d99, msg 12a165ed: "clicking on a radio
// button does not keep the state of this radio button that it has been
// clicked and it MUST"): a click on a poll form stays selected until it is
// sent, "Chat about this" included.
//
// In Chrome, on the mock tenant, at 1440 and 390 px, a form is seeded into
// the feed (and into what the mock hub stores, so a reload finds it):
//   1. "Chat about this": picked at once, the options are not, in every card
//      of the form on screen; it posts nothing; it stays over a new message
//      in the topic, the closed reply box, a remount and a reload; a click on
//      it opens the reply box again (red on master: undone at once)
//   2. A, then chat, then B: the selection follows, A and B are each posted
//   3. two questions: chat on one, a pick on the other; the answer names only
//      the pick; the chat waits on. An unsent pick stays over a reload (red
//      on master: gone) and its Send posts it
//   4. a failed send keeps the pick and says so, after a reload too
//   5. once the chat reply exists the shared state rules: another reader's
//      newer answer shows
//   6. checkboxes: "Chat about this" and a box are each on, each can go off
//
// Run:
//   BASE_URL=<generated bundle> pnpm run test:e2e poll-click-kept   # what CI does
//   VIEW=1440 | VIEW=390 ... one width only
//   SHOTS=<dir> ... also writes the form after the click, light and dark
import { createRequire } from 'node:module'
import { pathToFileURL } from 'node:url'
import { join } from 'node:path'
import { startServer } from './lib/server.mjs'
import { CHROME_LAUNCH_ARGS } from './lib/viewport.mjs'

const NAV_TIMEOUT = Number(process.env.NAV_TIMEOUT ?? 60000)
const SHOTS = process.env.SHOTS || ''
const PATH = '/channel/alerts'
const WAIT_MS = 10000
/* a click master undid was undone in the same task; a late undo (a topic
   read, a card drawn again) needs the page to go on for a while */
const HOLD_FRAMES = 60
const VIEWS = [
  { name: '1440', vp: { width: 1440, height: 900 } },
  { name: '390', vp: { width: 390, height: 844, isMobile: true, hasTouch: true } },
].filter((v) => !process.env.VIEW || v.name === process.env.VIEW)

const results = []
const ok = (name, pass, ev) => {
  results.push({ name, ok: pass })
  console.log(`  ${pass ? 'OK  ' : 'FAIL'} ${name}${pass || ev === undefined ? '' : ' ' + JSON.stringify(ev)}`)
}

async function launch() {
  const require = createRequire(import.meta.url)
  const spec = process.env.PUPPETEER_CORE || 'puppeteer-core'
  const mod = await import(pathToFileURL(spec.startsWith('/') ? spec : require.resolve(spec)).href)
  return (mod.default ?? mod).launch({
    executablePath: process.env.CHROME_PATH || '/usr/bin/google-chrome',
    headless: true,
    args: CHROME_LAUNCH_ARGS,
  })
}

const ONE = 'Which way?\n\n```poll\nWhich way?\n(A) The first way\n(B) The second way\n```'
const TWO = 'Two things\n\n```poll\nWhich way?\n(A) The first way\n(B) The second way\nWhich day?\n(A) Today\n(B) Tomorrow\n```'
const BOXES = 'Which parts?\n\n```poll\nWhich parts?\n[A] The first part\n[B] The second part\n```'

const store = (p, fn, ...args) => p.evaluate(`(${fn})((id) => document.querySelector('#__nuxt').__vue_app__.config.globalProperties.$pinia._s.get(id), ...${JSON.stringify(args)})`)

async function signIn(p) {
  await p.waitForSelector('.spool-main article.msg[data-msg-id]', { timeout: NAV_TIMEOUT })
  await store(p, (get) => get('session').adopt({ hum: 'HUM-1', email: 'member@example.com', name: 'FirstName LastName', t: 't1' }))
}

/* one page with `body` as a topic of its own in the feed */
async function open(browser, vp, body) {
  const context = await browser.createBrowserContext()
  const p = await context.newPage()
  p.errors = []
  p.on('pageerror', (e) => p.errors.push(String(e).slice(0, 200)))
  await p.setViewport(vp)
  await p.goto(server.base + PATH, { waitUntil: 'networkidle2', timeout: NAV_TIMEOUT })
  await signIn(p)
  const row = await store(p, (get, body) => {
    const channel = get('channel')
    const row = { v: 1, msg_id: crypto.randomUUID(), task_id: crypto.randomUUID(), ts: new Date().toISOString(), from: 'CLE-07', to: '@channel', kind: 'note', body, files: [], channel: channel.active || 'alerts', parent_task_id: null, is_parent: 1 }
    localStorage.setItem('spool.mock.extra-messages', JSON.stringify([row]))
    channel.messages = [...channel.messages, row]
    return row
  }, body)
  await feedForm(p, row.msg_id)
  return { p, row, id: row.msg_id, close: () => context.close() }
}

const feedForm = (p, id) => p.waitForSelector(`.spool-main article.msg[data-msg-id="${id}"] [data-testid=poll-form]`, { timeout: WAIT_MS })

async function reload(p, id) {
  await p.reload({ waitUntil: 'networkidle2', timeout: NAV_TIMEOUT })
  await signIn(p)
  await feedForm(p, id)
}

/* click option `key` ('chat': "Chat about this") of question `qi` on the feed's card */
function click(p, id, qi, key) {
  return p.evaluate((id, qi, key) => {
    const q = document.querySelectorAll(`.spool-main article.msg[data-msg-id="${id}"] [data-testid=poll-question]`)[qi]
    q.querySelector(key === 'chat' ? '[data-testid=poll-chat] input' : `[data-poll-key=${key}] input`).click()
  }, id, qi, key)
}

/* what every card of the form on screen shows selected, one string a card:
   'chat', 'A chat', 'A|B' (two questions), '' */
function cards(p, id) {
  return p.evaluate((id) => [...document.querySelectorAll(`article.msg[data-msg-id="${id}"] [data-testid=poll-form]`)]
    .map((f) => [...f.querySelectorAll('[data-testid=poll-question]')]
      .map((q) => [...q.querySelectorAll('input:checked')].map((i) => i.value || 'chat').join(' ')).join('|')), id)
}

/* every card shows `want`, now and for HOLD_FRAMES frames on */
async function shows(p, id, want, name) {
  let seen = await cards(p, id)
  const t0 = Date.now()
  const good = () => seen.length > 0 && seen.every((c) => c === want)
  while (!good() && Date.now() - t0 < 2000) {
    await p.evaluate(() => new Promise((r) => requestAnimationFrame(() => r())))
    seen = await cards(p, id)
  }
  for (let i = 0; good() && i < HOLD_FRAMES; i++) {
    await p.evaluate(() => new Promise((r) => requestAnimationFrame(() => r())))
    seen = await cards(p, id)
  }
  ok(name, good(), { want, seen })
}

/* the marker replies posted to the form, oldest first */
const posted = (p, id) => store(p, (get, id) => get('channel').messages.map((m) => String(m.body || '')).filter((b) => b.includes(`Poll: ${id}`)), id)
const waitPosted = (p, id, n) => p.waitForFunction((id, n) => document.querySelector('#__nuxt').__vue_app__.config.globalProperties.$pinia._s.get('channel').messages.filter((m) => String(m.body || '').includes(`Poll: ${id}`)).length === n, { timeout: WAIT_MS }, id, n)
const stateIs = (p, id, want) => p.waitForFunction((id, want) => document.querySelector(`.spool-main article.msg[data-msg-id="${id}"] [data-testid=poll-state]`)?.dataset.state === want, { timeout: WAIT_MS }, id, want)

/* the reply box whose text starts the chat */
const replyText = () => [...document.querySelectorAll('textarea')].some((t) => t.value.startsWith('Chat: wants to discuss'))
const waitReplyBox = (p) => p.waitForFunction(replyText, { timeout: WAIT_MS })
function emptyReplyBox(p) {
  return p.evaluate(() => {
    for (const t of document.querySelectorAll('textarea')) {
      if (!t.value.startsWith('Chat: wants to discuss')) continue
      t.value = ''
      t.dispatchEvent(new Event('input', { bubbles: true }))
      t.blur()
    }
  })
}

const push = (p, path) => p.evaluate((path) => document.querySelector('#__nuxt').__vue_app__.config.globalProperties.$router.push(path), path)

/* a reply row of `from` arrives in the form's topic */
const arrive = (p, row, from, body) => store(p, (get, row, from, body) => {
  const channel = get('channel')
  const r = { ...row, msg_id: crypto.randomUUID(), ts: new Date().toISOString(), from, body, parent_task_id: row.task_id, is_parent: 0 }
  localStorage.setItem('spool.mock.extra-messages', JSON.stringify([...JSON.parse(localStorage.getItem('spool.mock.extra-messages')), r]))
  channel.messages = [...channel.messages, r]
}, row, from, body)

async function shots(p, id, view) {
  if (!SHOTS) return
  for (const theme of ['light', 'dark']) {
    await p.evaluate((theme) => document.documentElement.setAttribute('data-theme', theme), theme)
    await p.evaluate((id) => document.querySelector(`.spool-main article.msg[data-msg-id="${id}"] [data-testid=poll-form]`).scrollIntoView({ block: 'center' }), id)
    await p.screenshot({ path: join(SHOTS, `poll-chat-click-${view}-${theme}.png`) })
  }
}

async function chatStays(browser, { name, vp }) {
  const { p, row, id, close } = await open(browser, vp, ONE)
  await click(p, id, 0, 'chat')
  await shows(p, id, 'chat', `${name}: a click on "Chat about this" stays selected, A and B are not`)
  await waitReplyBox(p)
  await shots(p, id, name)
  ok(`${name}: the click posts nothing`, (await posted(p, id)).length === 0)
  await arrive(p, row, 'CLE-07', 'a new line in the topic')
  await shows(p, id, 'chat', `${name}: still selected after a new message in the topic`)
  await emptyReplyBox(p)
  await shows(p, id, 'chat', `${name}: still selected after the reply box is emptied and left`)
  await click(p, id, 0, 'chat')
  await waitReplyBox(p)
  ok(`${name}: a second click opens the reply box again`, true)
  await emptyReplyBox(p)
  await push(p, '/archive')
  await p.waitForFunction((id) => !document.querySelector(`.spool-main article.msg[data-msg-id="${id}"]`), { timeout: WAIT_MS }, id)
  await push(p, PATH)
  await feedForm(p, id)
  await shows(p, id, 'chat', `${name}: still selected after the card left the page and came back`)
  await reload(p, id)
  await shows(p, id, 'chat', `${name}: still selected after a reload`)
  ok(`${name}: no page error`, p.errors.length === 0, p.errors)
  await close()
}

async function moves(browser, { name, vp }) {
  const { p, id, close } = await open(browser, vp, ONE)
  await click(p, id, 0, 'A')
  await click(p, id, 0, 'chat')
  await waitPosted(p, id, 1)
  await shows(p, id, 'chat', `${name}: A then chat: chat is selected, also once A's answer is in`)
  await click(p, id, 0, 'B')
  await waitPosted(p, id, 2)
  await shows(p, id, 'B', `${name}: then B: B is selected`)
  const list = await posted(p, id)
  ok(`${name}: A and B are posted as today, the chat click is not`, /^Answer: A /m.test(list[0]) && /^Answer: B /m.test(list[1]), list)
  await close()
}

async function twoQuestions(browser, { name, vp }) {
  const { p, id, close } = await open(browser, vp, TWO)
  await click(p, id, 0, 'A')
  await click(p, id, 1, 'chat')
  await shows(p, id, 'A|chat', `${name}: two questions: A on the first, chat on the second`)
  await reload(p, id)
  await shows(p, id, 'A|chat', `${name}: two questions: both unsent clicks are there after a reload`)
  ok(`${name}: two questions: nothing is posted yet`, (await posted(p, id)).length === 0)
  await p.evaluate((id) => document.querySelector(`.spool-main article.msg[data-msg-id="${id}"] [data-testid=poll-send]`).click(), id)
  await waitPosted(p, id, 1)
  await shows(p, id, 'A|chat', `${name}: two questions: after Send the chat still waits`)
  const [body] = await posted(p, id)
  ok(`${name}: two questions: the answer names the first question only`, /^Answer 1: A /m.test(body) && !/Answer 2/.test(body), body)
  await click(p, id, 0, 'B')
  await click(p, id, 0, 'chat')
  await shows(p, id, 'chat|chat', `${name}: two questions: chat takes the place of a waiting pick`)
  const left = await p.evaluate((id) => document.querySelector(`.spool-main article.msg[data-msg-id="${id}"] [data-testid=poll-send]`).disabled, id)
  ok(`${name}: two questions: with no pick left there is nothing to send`, left === true)
  await close()
}

async function failedSend(browser, { name, vp }) {
  const { p, id, close } = await open(browser, vp, ONE)
  await store(p, (get) => { get('channel').send = () => Promise.reject(new Error('planted: the send fails')) })
  await click(p, id, 0, 'B')
  await stateIs(p, id, 'failed')
  await shows(p, id, 'B', `${name}: a failed send keeps the pick and says so`)
  await reload(p, id)
  await stateIs(p, id, 'failed')
  await shows(p, id, 'B', `${name}: and after a reload`)
  await close()
}

async function replyRules(browser, { name, vp }) {
  const { p, row, id, close } = await open(browser, vp, ONE)
  await click(p, id, 0, 'chat')
  await arrive(p, row, 'HUM-2', `Poll: ${id}\nAnswer: A — The first way`)
  await shows(p, id, 'chat', `${name}: another reader's answer does not undo a waiting click`)
  await arrive(p, row, 'HUM-1', `Chat: wants to discuss\nPoll: ${id}\n> Which way?\n\nlet us talk`)
  await shows(p, id, 'chat', `${name}: the chat reply is in: chat shows selected`)
  await arrive(p, row, 'HUM-2', `Poll: ${id}\nAnswer: B — The second way`)
  await shows(p, id, 'B', `${name}: from then on the shared state rules: a newer answer shows`)
  await close()
}

async function checkboxes(browser, { name, vp }) {
  const { p, id, close } = await open(browser, vp, BOXES)
  await click(p, id, 0, 'chat')
  await click(p, id, 0, 'A')
  await shows(p, id, 'A chat', `${name}: checkboxes: chat and A are both on`)
  await reload(p, id)
  await shows(p, id, 'A chat', `${name}: checkboxes: both are on after a reload`)
  await click(p, id, 0, 'chat')
  await shows(p, id, 'A', `${name}: checkboxes: a second click takes chat off`)
  await close()
}

/* each width in a Chrome of its own, side by side: a page behind another one
   in the same Chrome draws no frames */
async function runView(view) {
  const browser = await launch()
  try {
    for (const run of [chatStays, moves, twoQuestions, failedSend, replyRules, checkboxes]) {
      /* one case that throws (a wait that ran out) is a FAIL, the others still run */
      await run(browser, view).catch((e) => ok(`${view.name}: ${run.name} runs to its end`, false, String(e).slice(0, 300)))
    }
  } finally {
    await browser.close()
  }
}

const server = await startServer()
try {
  await Promise.all(VIEWS.map(runView))
} finally {
  await server.stop()
}

const failed = results.filter((r) => !r.ok)
if (!results.length) failed.push('nothing ran')
console.log(failed.length ? `FAIL: ${failed.length}/${results.length} checks failed` : `${results.length}/${results.length} checks passed`)
process.exit(failed.length ? 1 : 0)
