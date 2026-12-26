// Spec 209 row E2 (SPL-8772; owner HUM-10, t1 3d9033fa): a new member and the
// built-in view Unanswered polls, end to end, in a browser on the mock tenant.
// The member has saved nothing: the mock holds the hub's row alone
// (`builtin: true`). At 1440:
//
//   1. the rail's Views button opens Favorites, and Unanswered polls is its one
//      row, with nothing to rename, move or delete it, above "no views yet"
//   2. the first search the member saves goes below it
//   3. a click on it lists the three kinds of poll to the member (a DM, an
//      @mention, a channel's), and no poll to somebody else, none of the
//      member's own and no post without a poll
//   4. for each of the three: a click opens its topic, the member replies there
//      (words for the channel's and the @mention, an option for the DM), and Run
//      again leaves that poll off and the others on; with none left it says so
//
// views-unanswered-polls.test.mjs (row W5) has the rest: the order against
// drags and keys, the icons and the header, the phone and every locale.
//
// RED CONTROLS: leave the built-in row out of the list, or draw the ⋯ button on
// it: the first checks fail. Keep an answered poll in the search answer, or make
// Run again read nothing: the Run again checks fail.
//
//   BASE_URL=<generated mock bundle> node tests/e2e/views-default-unanswered-polls.test.mjs
import { startServer } from './lib/server.mjs'
import { CHROME_LAUNCH_ARGS } from './lib/viewport.mjs'
import { loadPuppeteer, sleep } from './lib/proof.mjs'

const NAV = Number(process.env.NAV_TIMEOUT ?? 60000)
const id = (x) => `[data-testid=${x}]`
const ROW = id('view-row')
const HIT = '[data-test=view-hit]'
const PANE = 'aside.live-pane'
const BOX = 'form.composer.omnibox--global textarea'
const SEND = `form.composer.omnibox--global ${id('send')}`
const REPLY_MARK = '[data-test=composer-mode-glyph][data-glyph=thread-tree]'
const PLACE = id('msg-menu-parent')
const NAME = 'Unanswered polls'
const SESSION = { hum: 'HUM-1', email: 'member@example.com', name: 'FirstName LastName', t: 't1' }
const BUILTIN = { view_id: '00000000-0000-4000-8000-000000000001', name: NAME, q: 'has:poll is:unanswered', sort: 'newest', types: null, builtin: true }

const poll = (q) => '```poll\n' + q + '\n(A) Yes\n(B) No\n```'
const post = (n, over) => ({
  v: 1, msg_id: `dddddddd-dddd-4ddd-8ddd-00000000000${n}`, task_id: `cccccccc-cccc-4ccc-8ccc-00000000000${n}`,
  ts: `2026-12-20T1${n}:00:00Z`, from: 'c-010', from_box: 'box-a', to: '', channel: 'alerts', kind: 'msg', files: [], ...over,
})
/* the polls to the member, newest first, as the view lists them */
const MINE = [
  { kind: 'channel', answer: writeReply, q: 'Ship the channel one?', msg: post(3, { body: poll('Ship the channel one?') }) },
  { kind: '@mention', answer: writeReply, q: 'Ship the mention one?', msg: post(2, { to: 'c-011', body: 'For @HUM-1 to say.\n\n' + poll('Ship the mention one?') }) },
  { kind: 'DM', answer: pressOption, q: 'Ship the direct one?', msg: post(1, { to: 'HUM-1', channel: '', body: poll('Ship the direct one?') }) },
]
const OTHERS = [
  post(4, { to: 'c-011', body: poll('For another agent?') }),
  post(5, { from: 'HUM-1', from_box: '', body: poll('Asked by the member?') }),
  post(6, { body: 'No question here.' }),
]
const keyOf = (m) => `messages:${m.msg.msg_id}`

const results = []
function check(name, pass, ev) {
  results.push({ name, ok: Boolean(pass) })
  console.log(`  ${pass ? 'OK  ' : 'FAIL'} ${name}${ev === undefined ? '' : ' ' + JSON.stringify(ev)}`)
  return Boolean(pass)
}
/* read until want(value) holds or ms pass; the last read is returned either way,
   and the check after it judges it */
async function until(read, want = Boolean, ms = 10000) {
  const end = Date.now() + ms
  let v = await read()
  while (!want(v) && Date.now() < end) {
    await sleep(60)
    v = await read()
  }
  return v
}
const textOf = (p, sel) => p.evaluate((s) => {
  const e = document.querySelector(s)
  return e && e.checkVisibility() ? e.textContent.trim() : ''
}, sel)
const rows = (p) => p.$$eval(ROW, (els) => els.map((e) => ({
  name: e.querySelector('.label').textContent.trim(),
  buttons: e.querySelectorAll('button').length,
  drag: e.hasAttribute('data-reorder-id'),
  keys: Boolean(e.querySelector('[aria-keyshortcuts]')),
})))
const hits = (p) => p.$$eval(HIT, (els) => els.filter((e) => e.checkVisibility()).map((e) => e.dataset.key))

async function openHome(browser, base) {
  const p = await browser.newPage()
  const errors = []
  p.on('pageerror', (e) => errors.push(String(e).slice(0, 200)))
  await p.setViewport({ width: 1440, height: 900 })
  await p.evaluateOnNewDocument((s) => {
    for (const [k, v] of Object.entries(s)) if (!localStorage.getItem(k)) localStorage.setItem(k, JSON.stringify(v))
  }, { 'spool.mock.session': SESSION, 'spool.mock.views': [BUILTIN], 'spool.mock.extra-messages': [...MINE.map((m) => m.msg), ...OTHERS] })
  const res = await p.goto(`${base}/channel/lobby`, { waitUntil: 'networkidle2', timeout: NAV })
  if (!res?.ok()) throw new Error(`/channel/lobby answered ${res?.status()}`)
  return { p, errors }
}

async function favorites(p) {
  await p.waitForSelector(id('sidebar-tab-views'), { visible: true, timeout: NAV })
  await p.click(id('sidebar-tab-views'))
  const list = await until(() => rows(p), (v) => v.length > 0)
  const first = list.length === 1 && list[0].name === NAME
  check('a new member: Views opens Favorites with Unanswered polls, its one row', first && Boolean(await textOf(p, id('views-favorites'))), list)
  check('it has no menu button, no drag and no move keys', first && !list[0].buttons && !list[0].drag && !list[0].keys, list)
  check('"no views yet" is below it', Boolean(await until(() => textOf(p, id('views-empty')))))
  return first
}

async function saveOne(p) {
  await p.click(BOX)
  await p.type(BOX, '/s deploy')
  await p.waitForSelector('[data-test=omnibox-search]', { visible: true, timeout: 10000 })
  await p.click('[data-test=omnibox-search]')
  await p.waitForSelector(id('search-save-view'), { visible: true, timeout: 10000 })
  await p.click(id('search-save-view'))
  await p.waitForSelector(id('view-dialog-save'), { visible: true, timeout: 10000 })
  await until(() => p.$eval(id('view-dialog-name'), (e) => e.value))
  await p.click(id('view-dialog-save'))
  const list = await until(() => rows(p), (v) => v.length === 2)
  check('the first search the member saves goes below it, with a menu of its own', list.map((r) => `${r.name}:${r.buttons}`).join() === `${NAME}:0,deploy:1`, list)
  await p.click(id('side-search-close'))
}

/* words in the topic: its card's menu opens it in Channels, where the composer
   writes into it (on the Views page the composer has no topic to post to) */
async function writeReply(p, m) {
  await p.click(`${PANE} ${id('msg-menu-btn')}`)
  await p.waitForSelector(PLACE, { visible: true, timeout: 10000 })
  await p.click(PLACE)
  /* the jump ends by giving the topic's card the focus (parent-section-open.mjs
     revealCard): words typed before that lose their end */
  await p.waitForFunction((x) => document.activeElement?.dataset?.msgId === x, { timeout: 10000 }, m.msg.msg_id)
  await p.waitForSelector(REPLY_MARK, { visible: true, timeout: 10000 })
  const words = `Yes, go on (${m.q})`
  await p.click(BOX)
  await p.type(BOX, words)
  await p.click(SEND)
  const sent = await until(() => textOf(p, PANE), (v) => v.includes(words))
  check(`${m.kind}: the reply in words is in the poll's topic`, sent.includes(words) && sent.includes(m.q), { path: new URL(p.url()).pathname })
  await p.click(id('sidebar-tab-views'))
  await until(() => rows(p), (v) => v.length === 2)
  await p.click(`${ROW} a`)
  await p.waitForSelector(id('view-refresh'), { visible: true, timeout: 10000 })
}
/* an option pressed in column 3, the list beside it */
async function pressOption(p, m) {
  await p.click(`${PANE} ${id('poll-option')}`)
  const state = await until(() => p.$eval(`${PANE} ${id('poll-state')}`, (e) => e.dataset.state), (v) => v === 'sent')
  check(`${m.kind}: an option pressed in the topic is sent, the poll listed until Run again`, state === 'sent' && (await hits(p)).includes(keyOf(m)), { state })
}

async function reply(p, m, left) {
  await p.click(`${HIT}[data-key="${keyOf(m)}"]`)
  const pane = await until(() => textOf(p, PANE), (v) => v.includes(m.q))
  if (!check(`${m.kind}: a click opens the poll's topic, the list kept`, pane.includes(m.q) && (await hits(p)).includes(keyOf(m)))) return
  await m.answer(p, m)
  await p.click(id('view-refresh'))
  const want = left.map(keyOf).join()
  const now = await until(() => hits(p), (v) => v.join() === want)
  check(`${m.kind}: Run again leaves it off, ${left.length} left`, now.join() === want, now)
}

async function newMember(browser, base) {
  const { p, errors } = await openHome(browser, base)
  if (await favorites(p)) {
    await saveOne(p)
    await p.click(`${ROW} a`)
    const want = MINE.map(keyOf).join()
    const list = await until(() => hits(p), (v) => v.join() === want)
    if (check('a click lists the DM, the @mention and the channel poll, and no other post', list.join() === want, list)) {
      for (const [i, m] of MINE.entries()) await reply(p, m, MINE.slice(i + 1))
      const zero = await until(() => textOf(p, id('view-zero-hits')))
      check('with none left it says that no poll waits', zero.includes('No poll is waiting for your answer.'), { zero })
    }
  }
  check('no page error', !errors.length, errors)
}

const puppeteer = await loadPuppeteer()
const { base, stop } = await startServer()
const browser = await puppeteer.launch({ headless: true, executablePath: process.env.CHROME_PATH || undefined, args: CHROME_LAUNCH_ARGS })
try {
  await newMember(browser, base)
} finally {
  await browser.close()
  await stop()
}
const failed = results.filter((r) => !r.ok)
console.log(`views-default-unanswered-polls: ${results.length - failed.length}/${results.length} passed`)
process.exit(failed.length ? 1 : 0)
