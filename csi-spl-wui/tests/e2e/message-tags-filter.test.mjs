// Spec 212 row M3 part (b), SPL-9440 (owner HUM-10, t1 6e0c6a0c msg e0410b8d:
// "when one clicks on that tag ONLY the msg cards having this tag will be
// shown in the discussion ... if there are multiple topics sharing the same
// issue id in their content all of them should be shown"; form e2e28060
// Answer 2: several picked tags combine with OR).
//
// Mock seed (spool.mock.extra-messages, each row with its own `tags`, as the
// hub's topic read carries them): topic T1 in #alerts, its opening H1 tagged
// spl-1, a reply P untagged, a reply Q tagged spl-2; topic T2 in #lobby, an
// untagged opening H2 and a reply R tagged spl-1 and spl-2.
//
// Checks, at 1440 px and 390 px (a phone), on /channel/alerts?topic=T1:
//   chips     each card of the open topic shows its own tags (the opening
//             card too: no is_parent gate), an untagged card none
//   one tag   a click on #spl-1 shows only H1 and R, oldest first, R from
//             T2 with its source pill "#lobby · <title>"; the topic's own
//             replies P and Q are hidden (red control: the store keeps only
//             the open topic's rows -> R is missing, FAILS)
//   OR        a click on R's #spl-2 adds it: H1, Q, R (Q carries only spl-2;
//             red control: only the last picked tag sent -> H1 missing, FAILS)
//   bar       the active chips, "Open issue" for an issue key, Clear filter
//   clear     Clear filter gives the topic back (P visible, no filter)
//   escape    Escape leaves the filter too
//   pill      the source pill opens the card in its topic (/channel/lobby?topic=T2#R)
//
//   BASE_URL=<generated mock bundle> node tests/e2e/message-tags-filter.test.mjs
import { createRequire } from 'node:module'
import { pathToFileURL } from 'node:url'
import { startServer } from './lib/server.mjs'
import { CHROME_LAUNCH_ARGS } from './lib/viewport.mjs'

const NAV = Number(process.env.NAV_TIMEOUT ?? 90000)
const STEP = 15000
const T1 = 'a2120001-0000-4000-8000-000000000001'
const T2 = 'a2120002-0000-4000-8000-000000000002'
const H1 = 'a2121001-0000-4000-8000-000000000001'
const P = 'a2121002-0000-4000-8000-000000000002'
const Q = 'a2121003-0000-4000-8000-000000000003'
const H2 = 'a2122001-0000-4000-8000-000000000001'
const R = 'a2122002-0000-4000-8000-000000000002'
const row = (msgId, task, ch, ts, isParent, body, tags) => ({
  v: 1, msg_id: msgId, task_id: task, ts, received_at: ts, from: 'HUM-1', from_box: 'box-wui', to: '@channel', to_box: 'box-wui',
  kind: 'note', body, files: [], channel: ch, parent_task_id: null, is_parent: isParent, ...(tags ? { tags } : {}),
})
const EXTRA = [
  row(H1, T1, 'alerts', '2026-12-24T10:00:00Z', 1, 'Plan for SPL-1', ['spl-1']),
  row(P, T1, 'alerts', '2026-12-24T10:01:00Z', 0, 'an untagged reply'),
  row(H2, T2, 'lobby', '2026-12-24T10:02:00Z', 1, 'Other topic', null),
  row(Q, T1, 'alerts', '2026-12-24T10:03:00Z', 0, 'SPL-2 is done', ['spl-2']),
  row(R, T2, 'lobby', '2026-12-24T10:04:00Z', 0, 'see SPL-1 and SPL-2', ['spl-1', 'spl-2']),
]
const MEMBER = { hum: 'HUM-1', email: 'member@example.com', name: 'FirstName LastName', t: 't1' }
const results = []
function check(name, pass, ev) {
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
      return puppeteer.launch({ executablePath: process.env.CHROME_PATH || '/usr/bin/google-chrome', headless: true, defaultViewport: null, args: CHROME_LAUNCH_ARGS })
    } catch { /* try the next spec */ }
  }
  throw new Error('puppeteer-core not resolvable: set PUPPETEER_CORE')
}

const pause = (ms) => new Promise((r) => setTimeout(r, ms))
/* read until want(value) holds or ms pass; the last read is returned either way */
async function until(read, want, ms = STEP) {
  const t0 = Date.now()
  let v = await read()
  while (!want(v) && Date.now() - t0 < ms) {
    await pause(100)
    v = await read()
  }
  return v
}

/* the shown cards of the topic pane's own feed, and of the filter */
const shown = (p, sel) => p.$$eval(sel, (els) => els.filter((el) => el.getBoundingClientRect().height > 0).map((el) => el.getAttribute('data-msg-id')))
const feed = (p) => shown(p, '[data-pane=topic] .live-feed article.msg[data-msg-id]')
const filtered = (p) => shown(p, '[data-testid=msg-tag-filter-row]')
const chipsOf = (p, id) => p.$$eval(`[data-pane=topic] .live-feed article.msg[data-msg-id="${id}"] [data-testid=msg-tag-chip]`, (els) => els.map((el) => el.dataset.tag))
const tap = (p, sel) => p.evaluate((q) => {
  const el = [...document.querySelectorAll(q)].find((x) => x.getBoundingClientRect().width > 0)
  if (!el) return false
  el.click()
  return true
}, sel)
const full = (p) => p.evaluate(() => decodeURIComponent(location.pathname + location.search + location.hash))

async function open(browser, width, height) {
  const p = await browser.newPage()
  await p.setViewport(width < 821 ? { width, height, isMobile: true, hasTouch: true } : { width, height })
  await p.evaluateOnNewDocument((rows, member) => {
    try {
      localStorage.setItem('spool.mock.extra-messages', JSON.stringify(rows))
      localStorage.setItem('spool.mock.session', JSON.stringify(member))
      localStorage.setItem('spool.was-signed-in', '1')
    } catch { /* no storage: the checks fail */ }
  }, EXTRA, MEMBER)
  await p.goto(`${server.base}/channel/alerts?topic=${T1}`, { waitUntil: 'networkidle2', timeout: NAV })
  await p.waitForSelector('.spool-shell', { timeout: STEP }).catch(() => null)
  return p
}

async function run(browser, width, height) {
  const w = `${width}px`
  const p = await open(browser, width, height)
  const topic = await until(() => feed(p), (v) => [H1, P, Q].every((id) => v.includes(id)))
  check(`${w}: the open topic shows its cards`, [H1, P, Q].every((id) => topic.includes(id)), topic)
  check(`${w}: the opening card shows its own tag`, (await chipsOf(p, H1)).join() === 'spl-1', await chipsOf(p, H1))
  check(`${w}: a reply shows its own tag`, (await chipsOf(p, Q)).join() === 'spl-2', await chipsOf(p, Q))
  check(`${w}: an untagged card shows none`, (await chipsOf(p, P)).length === 0)

  await tap(p, `[data-pane=topic] article.msg[data-msg-id="${H1}"] [data-testid=msg-tag-chip][data-tag="spl-1"]`)
  const one = await until(() => filtered(p), (v) => v.length >= 2)
  check(`${w}: #spl-1 shows only its cards, from both topics, oldest first`, one.join() === [H1, R].join(), one)
  check(`${w}: ... the topic's other cards are hidden`, (await feed(p)).length === 0, await feed(p))
  const pill = await p.$eval(`[data-testid=msg-tag-filter-row][data-msg-id="${R}"] [data-testid=msg-tag-source]`, (el) => el.textContent.trim()).catch(() => '')
  check(`${w}: the other topic's card names its source topic`, pill === '#lobby · Other topic', pill)
  const issue = await p.$eval('[data-testid=msg-tag-open-issue][data-tag="spl-1"]', (el) => decodeURIComponent(el.getAttribute('href') || '')).catch(() => '')
  check(`${w}: the bar links "Open issue" for the issue key`, issue.endsWith('/issues?issue=SPL-1'), issue)

  await tap(p, `[data-testid=msg-tag-filter-row][data-msg-id="${R}"] [data-testid=msg-tag-chip][data-tag="spl-2"]`)
  const or = await until(() => filtered(p), (v) => v.length >= 3)
  check(`${w}: two tags combine with OR (a card with only one shows)`, or.join() === [H1, Q, R].join(), or)
  const act = await p.$$eval('[data-testid=msg-tag-filter-chip]', (els) => els.map((el) => el.dataset.tag))
  check(`${w}: the bar shows both active tags`, act.join() === 'spl-1,spl-2', act)

  await tap(p, '[data-testid=msg-tag-filter-clear]')
  const back = await until(() => feed(p), (v) => v.includes(P))
  check(`${w}: Clear filter gives the topic back`, back.includes(P) && !(await p.$('[data-testid=msg-tag-filter]')), back)

  await tap(p, `[data-pane=topic] article.msg[data-msg-id="${Q}"] [data-testid=msg-tag-chip][data-tag="spl-2"]`)
  await until(() => filtered(p), (v) => v.length >= 2)
  await p.evaluate(() => document.body.focus())
  await p.keyboard.press('Escape')
  const esc = await until(() => feed(p), (v) => v.includes(P))
  check(`${w}: Escape leaves the filter`, esc.includes(P) && !(await p.$('[data-testid=msg-tag-filter]')), esc)

  await tap(p, `[data-pane=topic] article.msg[data-msg-id="${H1}"] [data-testid=msg-tag-chip][data-tag="spl-1"]`)
  await until(() => filtered(p), (v) => v.includes(R))
  await tap(p, `[data-testid=msg-tag-filter-row][data-msg-id="${R}"] [data-testid=msg-tag-source]`)
  const to = await until(() => full(p), (v) => v.includes(T2))
  check(`${w}: the source pill opens the card in its topic`, to.endsWith(`/channel/lobby?topic=${T2}#${R}`), to)
  await p.close()
}

const server = await startServer()
const browser = await launch()
try {
  await run(browser, 1440, 900)
  await run(browser, 390, 844)
} finally {
  await browser.close()
  await server.stop()
}

const failed = results.filter((r) => !r.ok)
console.log(failed.length ? `FAIL: ${failed.length}/${results.length} checks failed` : `${results.length}/${results.length} checks passed`)
process.exit(failed.length ? 1 : 0)
