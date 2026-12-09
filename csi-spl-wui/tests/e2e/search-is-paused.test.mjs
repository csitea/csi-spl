// SPL-7627 (owner HUM-10, msg 2b82d02a): "add the following search
// `/s is:paused` to find the on-hold issues or paused topics". In a real
// browser on the mock tenant, desktop 1440; the feed is lengthened through
// localStorage `spool.mock.extra-messages`, a topic is paused through
// `spool.mock.paused-topics`, and the issues through `spool.mock.issues-due`.
//  1 /s is:paused opens the search panel with the paused topic and the on-hold
//    issue, each marked "paused", and neither the live topic nor the wip
//    issue; no refusal;
//  2 /s is:paused dingo finds the same; /s is:paused type:issue only the issue;
//  3 /s dingo without it lists no paused topic or issue section.
// RED CONTROL: on the base (the mock without is:paused) step 1 finds nothing.
//
//   BASE_URL=<generated mock bundle> node tests/e2e/search-is-paused.test.mjs
import { startServer } from './lib/server.mjs'
import { CHROME_LAUNCH_ARGS } from './lib/viewport.mjs'
import { loadPuppeteer } from './lib/proof.mjs'

const NAV_TIMEOUT = Number(process.env.NAV_TIMEOUT ?? 60000)
const BOX = '[data-test=top-bar-omnibox] textarea'
const PANEL = '[data-testid=search-panel]'
const ENTRY = `${PANEL} [data-testid=left-list][data-mode=search] [data-testid=left-entry]`
const EMPTY = `${PANEL} [data-test=side-search-empty]`
const HELD = 'f7627000-0000-4000-8000-000000000001'
const LIVE = 'f7627000-0000-4000-8000-000000000002'

const base = { v: 1, files: [], channel: 'lobby', from: 'HUM-1', from_box: 'box-wui', to: '@channel', to_box: 'box-wui', kind: 'note', is_parent: 1 }
const ROWS = [
  { ...base, msg_id: 'f7627100-0000-4000-8000-000000000001', task_id: HELD, body: 'dingo release waits', ts: '2026-11-03T09:00:00Z' },
  { ...base, msg_id: 'f7627100-0000-4000-8000-000000000002', task_id: LIVE, body: 'dingo release runs', ts: '2026-11-03T09:10:00Z' },
]
const PAUSES = { [HELD]: { paused_by: 'HUM-1', paused_at: '2026-11-03T09:20:00Z', pause_reason: 'waits' } }
const ISSUES = [{ title: 'dingo on hold', status: 'onhold', deadline: '2026-12-31' }, { title: 'dingo in flight', status: 'wip', deadline: '2026-12-31' }]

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
  await p.evaluateOnNewDocument((rows, pauses, issues) => {
    try {
      localStorage.setItem('spool.mock.session', JSON.stringify({ hum: 'HUM-1', email: 'member@example.com', name: 'FirstName LastName', t: 't1' }))
      localStorage.setItem('spool.mock.extra-messages', JSON.stringify(rows))
      localStorage.setItem('spool.mock.paused-topics', JSON.stringify(pauses))
      localStorage.setItem('spool.mock.issues-due', JSON.stringify(issues))
    } catch { /* opaque origin on the very first document */ }
  }, ROWS, PAUSES, ISSUES)
  const shown = (sel) => p.$eval(sel, (el) => el.getClientRects().length > 0 && getComputedStyle(el).display !== 'none').catch(() => false)
  /* every hit: its section, its key, its text and where it lives */
  const hits = () => p.$$eval(ENTRY, (els) => els.map((e) => ({
    type: e.getAttribute('data-type'), key: e.getAttribute('data-key'), title: e.getAttribute('title') || '',
    where: (e.querySelector('.side-hit__where')?.textContent || '').trim(),
  })))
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
  const of = (hs, type) => hs.filter((h) => h.type === type)

  /* 1 the owner's query */
  await search('/s is:paused')
  let hs = await hits()
  const topics = of(hs, 'topics')
  const issues = of(hs, 'issues')
  ok('1 /s is:paused lists the paused topic, not the live one', await shown(PANEL) && topics.length === 1 && topics[0].key.includes(HELD), { topics })
  ok('1b /s is:paused lists the on-hold issue, not the wip one', issues.length === 1 && /dingo on hold/.test(issues[0].title), { issues })
  ok('1c each hit says "paused" where it lives', hs.length === 2 && hs.every((h) => /paused/.test(h.where)), { hs })
  ok('1d no message hit and no "could not be read" refusal', of(hs, 'messages').length === 0 && !/could not be read/i.test(await pageText()))

  /* 2 with free text, and with type: */
  await search('/s is:paused dingo')
  hs = await hits()
  ok('2 /s is:paused dingo finds the same two', hs.length === 2 && of(hs, 'topics')[0]?.key.includes(HELD) && /dingo on hold/.test(of(hs, 'issues')[0]?.title || ''), { hs })
  await search('/s is:paused type:issue')
  hs = await hits()
  ok('2b /s is:paused type:issue finds only the issue', hs.length === 1 && hs[0].type === 'issues', { hs })

  /* 3 without it: no paused section, the live topic's words still found */
  await search('/s dingo')
  hs = await hits()
  ok('3 /s dingo without the filter: no hit marked paused, the live topic is found', hs.every((h) => !/paused/.test(h.where)) && hs.some((h) => h.type === 'messages'), { hs })

  ok('4 no page errors', errors.length === 0, errors)
} finally {
  await browser.close()
  await server.stop()
}
const failed = results.filter((x) => !x.ok).length
console.log(`search-is-paused: ${results.length - failed}/${results.length} passed`)
process.exit(failed ? 1 : 0)
