// SPL-7592 (owner HUM-10, msg 13965d7e): "/search wf-14 is:archived
// type:message" answered "The query could not be read: is: must be one of
// ...". is:archived now means in:archive, in the hub grammar and in the mock
// tenant's search. In a real browser on the mock tenant, desktop 1440; the
// feed is lengthened through localStorage `spool.mock.extra-messages`, a row
// with archived_at is an archived card.
//  1 /s wf-14 is:archived type:message opens the search panel with the 2
//    archived messages, newest first, each marked "archived", no error;
//  2 /s is:archive wf-14 finds the same;
//  3 /s wf-14 without it finds nothing (archived topics stay out).
// RED CONTROL: on the base (the mock without the alias) step 1 finds nothing.
//
//   BASE_URL=<generated mock bundle> node tests/e2e/search-is-archived.test.mjs
import { startServer } from './lib/server.mjs'
import { CHROME_LAUNCH_ARGS } from './lib/viewport.mjs'
import { loadPuppeteer } from './lib/proof.mjs'

const NAV_TIMEOUT = Number(process.env.NAV_TIMEOUT ?? 60000)
const BOX = '[data-test=top-bar-omnibox] textarea'
const PANEL = '[data-testid=search-panel]'
const LIST = `${PANEL} [data-testid=left-list][data-mode=search]`
const MSG_HIT = `${LIST} [data-testid=left-entry][data-type=messages]`
const EMPTY = `${PANEL} [data-test=side-search-empty]`
const TASK = 'f7592000-0000-4000-8000-000000000001'
const CARD = 'f7592100-0000-4000-8000-000000000001'
const REPLY = 'f7592200-0000-4000-8000-000000000001'
const ORDER = [REPLY, CARD]

const base = { v: 1, files: [], channel: 'lobby', from: 'HUM-1', from_box: 'box-wui', to: '@channel', to_box: 'box-wui', kind: 'note', task_id: TASK }
const ROWS = [
  { ...base, msg_id: CARD, is_parent: 1, body: 'the wf-14 run card', ts: '2026-11-03T09:00:00Z', archived_at: '2026-12-01T09:00:00Z', archived_by: 'HUM-1' },
  { ...base, msg_id: REPLY, is_parent: 0, parent_task_id: TASK, body: 'wf-14 went green', ts: '2026-11-03T09:05:00Z' },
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
  const shown = (sel) => p.$eval(sel, (el) => el.getClientRects().length > 0 && getComputedStyle(el).display !== 'none').catch(() => false)
  const hits = () => p.$$eval(MSG_HIT, (els) => els.map((e) => e.getAttribute('data-msg-id')))
  const wheres = () => p.$$eval(`${MSG_HIT} .side-hit__where`, (els) => els.map((e) => e.textContent.trim()))
  const pageText = () => p.$eval('body', (b) => b.innerText)
  const search = async (line) => {
    await p.goto(server.base + '/channel/lobby', { waitUntil: 'networkidle2', timeout: NAV_TIMEOUT })
    await p.waitForSelector(BOX, { visible: true, timeout: NAV_TIMEOUT })
    await sleep(300)
    await p.click(BOX)
    await p.type(BOX, line)
    await p.$eval('[data-test=omnibox-search]', (el) => el.click())
    await until(() => p.$(`${PANEL} [data-testid=left-entry], ${EMPTY}`))
  }

  /* 1 the owner's query */
  await search('/search wf-14 is:archived type:message')
  const got = await hits()
  const w = await wheres()
  const txt = await pageText()
  ok('1 /search wf-14 is:archived type:message lists the 2 archived messages, newest first', await shown(PANEL) && JSON.stringify(got) === JSON.stringify(ORDER), { got, want: ORDER })
  ok('1b each hit says "archived" where it lives', w.length === 2 && w.every((x) => /archived/.test(x)), { w })
  ok('1c no "could not be read" refusal', !/could not be read/i.test(txt))

  /* 2 is:archive, the other spelling */
  await search('/s is:archive wf-14')
  ok('2 /s is:archive wf-14 finds the same archived hits', JSON.stringify(await hits()) === JSON.stringify(ORDER), { got: await hits() })

  /* 3 without it the archived topic stays out */
  await search('/s wf-14')
  ok('3 /s wf-14 without the archive filter finds no archived hit', (await hits()).every((id) => !ORDER.includes(id)), { got: await hits() })

  ok('4 no page errors', errors.length === 0, errors)
} finally {
  await browser.close()
  await server.stop()
}
const failed = results.filter((x) => !x.ok).length
console.log(`search-is-archived: ${results.length - failed}/${results.length} passed`)
process.exit(failed ? 1 : 0)
