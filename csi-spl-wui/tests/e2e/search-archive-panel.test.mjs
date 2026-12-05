// SPL-7280 (owner HUM-10, t1 #spool-hub-bugs 9d2f6fc0, msg 9efdf190): an
// in:archive search behaves as every other search: its hits sit in the SAME
// slide-in search panel (spec 197 / SPL-6675) and the SAME key walk cycles
// them (utils/side-hit-list.ts cycleIndex, wrapping). In a real browser on the
// mock tenant, desktop 1440. The feed is lengthened through localStorage
// `spool.mock.extra-messages`; a row with archived_at is an archived card.
//  1 without in:archive a word that is only in the archived topic finds
//    nothing (the panel says so), as the hub (spec 041 FR-TA-003);
//  2 /s in:archive <word> opens the panel beside the rail, the page stays,
//    and lists the 3 archived messages, each marked "archived";
//  3 a click previews the hit in its channel at the archived topic, the list
//    stays;
//  4 ArrowDown walks to the next hit and from the last wraps to the first;
//    ArrowUp from the first wraps to the last; each rest previews it;
//  5 Enter opens it for real: the panel closes, the archived topic is open
//    with that reply in the pane.
// RED CONTROL: on the base (32a52d515, the mock search without in:archive)
// step 2 fails - no hits, the panel shows the empty notice; with cycleIndex's
// wrap removed step 4 fails.
//
//   BASE_URL=<generated mock bundle> node tests/e2e/search-archive-panel.test.mjs
import { startServer } from './lib/server.mjs'
import { CHROME_LAUNCH_ARGS } from './lib/viewport.mjs'
import { loadPuppeteer } from './lib/proof.mjs'

const NAV_TIMEOUT = Number(process.env.NAV_TIMEOUT ?? 60000)
const BOX = '[data-test=top-bar-omnibox] textarea'
const PANEL = '[data-testid=search-panel]'
const LIST = `${PANEL} [data-testid=left-list][data-mode=search]`
const MSG_HIT = `${LIST} [data-testid=left-entry][data-type=messages]`
const EMPTY = `${PANEL} [data-test=side-search-empty]`
const WORD = 'quokkarchive'
const TASK = 'f7280000-0000-4000-8000-000000000001'
const CARD = 'f7281000-0000-4000-8000-000000000001'
const REPLY1 = 'f7282000-0000-4000-8000-000000000001'
const REPLY2 = 'f7282000-0000-4000-8000-000000000002'
/* newest first, as every message search */
const ORDER = [REPLY2, REPLY1, CARD]

const base = { v: 1, files: [], channel: 'lobby', from: 'HUM-1', from_box: 'box-wui', to: '@channel', to_box: 'box-wui', kind: 'note', task_id: TASK }
const ROWS = [
  { ...base, msg_id: CARD, is_parent: 1, body: `the ${WORD} card`, ts: '2026-11-03T09:00:00Z', archived_at: '2026-12-01T09:00:00Z', archived_by: 'HUM-1' },
  { ...base, msg_id: REPLY1, is_parent: 0, parent_task_id: TASK, body: `first ${WORD} reply`, ts: '2026-11-03T09:05:00Z' },
  { ...base, msg_id: REPLY2, is_parent: 0, parent_task_id: TASK, body: `second ${WORD} reply`, ts: '2026-11-03T09:10:00Z' },
]

const results = []
const ok = (name, pass, ev) => {
  results.push({ name, ok: pass })
  console.log(`  ${pass ? 'OK  ' : 'FAIL'} ${name}${ev === undefined ? '' : ' ' + JSON.stringify(ev)}`)
}
const sleep = (ms) => new Promise((r) => setTimeout(r, ms))

const server = await startServer()
const puppeteer = await loadPuppeteer()
const browser = await puppeteer.launch({
  executablePath: process.env.CHROME_PATH || '/usr/bin/google-chrome',
  headless: true,
  defaultViewport: { width: 1440, height: 900 },
  args: CHROME_LAUNCH_ARGS,
})

/** wait until fn() is truthy (or the cap), return its last value */
async function until(fn, ms = 6000) {
  const end = Date.now() + ms
  let v
  while (Date.now() < end) {
    v = await fn()
    if (v) return v
    await sleep(100)
  }
  return v
}

try {
  const errors = []
  const p = await browser.newPage()
  p.on('pageerror', (e) => errors.push(String(e && e.message)))
  await p.evaluateOnNewDocument((rows) => {
    try {
      localStorage.setItem('spool.mock.session', JSON.stringify({ hum: 'HUM-1', email: 'member@example.com', name: 'FirstName LastName', t: 't1' }))
      localStorage.setItem('spool.mock.extra-messages', JSON.stringify(rows))
    } catch { /* opaque origin on the very first document */ }
  }, ROWS)
  const path = () => new URL(p.url()).pathname
  const param = (k) => new URL(p.url()).searchParams.get(k)
  const shown = (sel) => p.$eval(sel, (el) => el.getClientRects().length > 0 && getComputedStyle(el).display !== 'none').catch(() => false)
  const hits = () => p.$$eval(MSG_HIT, (els) => els.map((e) => e.getAttribute('data-msg-id')))
  const wheres = () => p.$$eval(`${MSG_HIT} .side-hit__where`, (els) => els.map((e) => e.textContent.trim()))
  const active = () => p.$eval(`${MSG_HIT}[aria-selected=true]`, (e) => e.getAttribute('data-msg-id')).catch(() => '')
  const search = async (line) => {
    await p.goto(server.base + '/channel/lobby', { waitUntil: 'networkidle2', timeout: NAV_TIMEOUT })
    await p.waitForSelector(BOX, { visible: true, timeout: NAV_TIMEOUT })
    await sleep(300)
    await p.click(BOX)
    await p.type(BOX, line)
    await p.$eval('[data-test=omnibox-search]', (el) => el.click())
    await until(() => p.$(`${PANEL} [data-testid=left-entry], ${EMPTY}`))
  }
  const hash = () => decodeURIComponent(new URL(p.url()).hash.slice(1))
  /* the list keeps the keyboard: no re-focus between presses, as a reader walks */
  const focusInList = () => p.$eval(LIST, (el) => el.contains(document.activeElement)).catch(() => false)
  /* a key, then the walk rests until that hit is previewed (topic + #msg) */
  const press = async (key, want) => {
    await p.keyboard.press(key)
    await until(async () => (await active()) === want && param('topic') === TASK && hash() === want, 8000)
    await sleep(400)
    return { active: await active(), topic: param('topic'), hash: hash(), focus: await focusInList() }
  }

  /* 1 without in:archive the archived topic stays out */
  await search(`/s ${WORD}`)
  ok('1 without in:archive a word only in an archived topic finds nothing', await shown(PANEL) && (await hits()).length === 0 && Boolean(await p.$(EMPTY)), { hits: await hits() })

  /* 2 in:archive: the same panel, the archived hits, each marked */
  await search(`/s in:archive ${WORD}`)
  const got = await hits()
  const w = await wheres()
  ok('2 /s in:archive opens the same search panel, the page stays, the 3 archived hits newest first', await shown(PANEL) && path().endsWith('/channel/lobby') && JSON.stringify(got) === JSON.stringify(ORDER), { got, want: ORDER, url: p.url() })
  ok('2b each archived hit says "archived" where it lives', w.length === 3 && w.every((x) => /archived/.test(x)), { w })

  /* 3 a click previews, the list stays */
  await p.click(`${MSG_HIT}[data-msg-id="${ORDER[0]}"]`)
  await until(() => param('topic') === TASK)
  ok('3 a click previews the hit in its channel at the archived topic; the list stays', param('topic') === TASK && /\/channel\/lobby$/.test(path()) && await shown(PANEL) && (await hits()).length === 3 && (await active()) === ORDER[0], { url: p.url(), active: await active() })

  /* 4 the key walk: down, down, then wrap to the first; up wraps to the last.
     The list is focused once, as the reader's click left it */
  await until(() => hash() === ORDER[0], 8000)
  await p.$eval(LIST, (el) => el.focus())
  const d1 = await press('ArrowDown', ORDER[1])
  ok('4 ArrowDown moves to the next archived hit and previews it; the list keeps the keys', d1.active === ORDER[1] && d1.hash === ORDER[1] && d1.focus && await shown(PANEL), d1)
  const d2 = await press('ArrowDown', ORDER[2])
  ok('4b ArrowDown again: the last hit', d2.active === ORDER[2] && d2.hash === ORDER[2] && d2.focus, d2)
  const d3 = await press('ArrowDown', ORDER[0])
  ok('4c ArrowDown on the last wraps to the first', d3.active === ORDER[0] && d3.hash === ORDER[0] && d3.focus && await shown(PANEL), d3)
  const u1 = await press('ArrowUp', ORDER[2])
  ok('4d ArrowUp on the first wraps to the last', u1.active === ORDER[2] && u1.hash === ORDER[2] && u1.focus && await shown(PANEL), u1)
  const h1 = await press('Home', ORDER[0])
  ok('4e Home goes to the first', h1.active === ORDER[0] && h1.hash === ORDER[0] && h1.focus, h1)

  /* 4f a reader's quick walk: keys while a preview is still loading are
     not lost (300 ms apart, over the 180 ms rest: each one previews) */
  const walk = []
  for (const k of ['ArrowDown', 'ArrowDown', 'ArrowDown', 'ArrowDown']) {
    await p.keyboard.press(k)
    await sleep(300)
    walk.push(await active())
  }
  await until(() => hash() === ORDER[1], 8000)
  await sleep(400)
  const wantWalk = [ORDER[1], ORDER[2], ORDER[0], ORDER[1]]
  ok('4f a quick walk (a key every 300 ms) loses no key and wraps; the last hit previews', JSON.stringify(walk) === JSON.stringify(wantWalk) && (await active()) === ORDER[1] && hash() === ORDER[1] && await focusInList(), { walk, wantWalk, hash: hash() })

  /* 5 Enter opens it for real */
  await p.keyboard.press('Enter')
  await until(async () => !(await p.$(PANEL)))
  const replyShown = await until(() => p.$(`aside.live-pane [data-msg-id="${ORDER[1]}"]`), 8000)
  ok('5 Enter opens the archived hit for real: the panel closes, its topic open at that reply', !(await p.$(PANEL)) && param('topic') === TASK && Boolean(replyShown), { url: p.url() })

  ok('6 no page errors', errors.length === 0, errors)
} finally {
  await browser.close()
  await server.stop()
}
const failed = results.filter((x) => !x.ok).length
console.log(`search-archive-panel: ${results.length - failed}/${results.length} passed`)
process.exit(failed ? 1 : 0)
