// SPL-9453 (owner HUM-10, t1 9ae1bc6e): "the issues discussions must not
// present every new msg as unread, but only those which are tagging directly
// the person to answer something". Spec 039 (delivery), spec 079 FR-014.
//
// The reader takes part in issue SPL-2's discussion and read it up to their
// own line. After it, at 1440 and at 390 px:
//   untagged  5 comments that do not tag them: no number on the #issues row,
//             the Channels rail, the tab title or the card; no "new" line
//   control   the same 5 in #alerts: 5 on the row, the rail, the title, the card
//   tagged    one more that tags them: 1 in each place, also after a reload
//   opened    the "new" line sits before that one comment, and every number
//             goes; gone after a reload too
//
// RED CONTROL: a bundle with the #issues rule dropped (inIssues false, the
// mockFlowKeys line removed) reads 5 for "untagged" and 6 for "tagged" on the
// row, rail, title and card: 10 of the 18 checks fail.
//
// Mock bundle: its Flow keys follow the hub's rule (mockFlowKeys; the hub's
// own is TestFlowKeysIssuesCountOnlyDirectTags).
//   BASE_URL=<generated bundle> node src/node/test/run-e2e-tests.mjs issues-unread-tags
import { createRequire } from 'node:module'
import { pathToFileURL } from 'node:url'
import { startServer } from './lib/server.mjs'
import { CHROME_LAUNCH_ARGS } from './lib/viewport.mjs'

const NAV = Number(process.env.NAV_TIMEOUT ?? 60000)
const ME = 'HUM-1'
/* the one seeded mock issue, SPL-2 (issues-channel.test.mjs) */
const ISSUE = '00000000-0000-4000-8000-000000000002'
const PLAIN = 'e9453001-0000-4000-8000-000000000001'
const UNTAGGED = ['status: tests are green', '@HUM-2 this one is yours', '@HUM-10 and @channel', 'pushed the branch', 'done']
const TAG = `@${ME} which of the two do you want?`

const line = (task, channel, n, from, body, isParent = 0) => ({
  v: 1, msg_id: `${channel === 'issues' ? 'e9453aaa' : 'e9453bbb'}-0000-4000-8000-00000000000${n}`, task_id: task, from, from_box: 'box-wui',
  ts: `2026-10-18T01:0${n}:00Z`, received_at: `2026-10-18T01:0${n}:00Z`, to: '@channel', to_box: 'box-wui',
  kind: 'note', body, files: [], channel, parent_task_id: null, is_parent: isParent,
})
const talk = (task, channel, bodies) => [line(task, channel, 1, ME, 'my own line', channel === 'issues' ? 0 : 1), ...bodies.map((b, i) => line(task, channel, i + 2, 'HUM-2', b))]

const results = []
const ok = (name, pass, ev) => {
  results.push({ name, ok: pass })
  console.log(`  ${pass ? 'OK  ' : 'FAIL'} ${name}${ev === undefined ? '' : ' ' + JSON.stringify(ev)}`)
}

async function launch() {
  const require = createRequire(import.meta.url)
  const spec = process.env.PUPPETEER_CORE || 'puppeteer-core'
  const mod = await import(pathToFileURL(spec.startsWith('/') ? spec : require.resolve(spec)).href)
  return (mod.default ?? mod).launch({ executablePath: process.env.CHROME_PATH || '/usr/bin/google-chrome', headless: true, defaultViewport: null, args: CHROME_LAUNCH_ARGS })
}

/** A fresh browser profile holding `rows`, both discussions read up to the reader's own line. */
async function open(browser, base, { width, rows, channel }) {
  const ctx = await browser.createBrowserContext()
  const p = await ctx.newPage()
  const phone = width <= 600
  await p.setViewport({ width, height: phone ? 844 : 900, isMobile: phone, hasTouch: phone })
  const errors = []
  p.on('pageerror', (e) => errors.push(String(e).slice(0, 200)))
  await p.evaluateOnNewDocument((s) => {
    try {
      if (localStorage.getItem('e2e.seeded')) return // a reload keeps what the page stored
      localStorage.setItem('e2e.seeded', '1')
      localStorage.setItem('spool.mock.issues-seed', '1')
      localStorage.setItem('spool.mock.session', JSON.stringify({ hum: s.me, email: 'hum-1@example.com', name: 'FirstName LastName', t: 't1' }))
      localStorage.setItem('spool.mock.extra-messages', JSON.stringify(s.rows))
      const mark = { ts: '2026-10-18T01:01:30.000Z', id: '' }
      const now = { ts: new Date().toISOString(), id: '' }
      localStorage.setItem('spool.read-cursors', JSON.stringify({
        'ch:issues': mark, 'ch:alerts': mark, 'ch:lobby': now, 'ch:feedback': now, 'ch:public': now,
        [`t:${s.issue}`]: { ...mark, count: 1 }, [`t:${s.plain}`]: { ...mark, count: 0 },
      }))
    } catch { /* about:blank */ }
  }, { me: ME, rows, issue: ISSUE, plain: PLAIN })
  await p.goto(`${base}/channel/${channel}`, { waitUntil: 'load', timeout: NAV })
  return { p, errors, close: () => ctx.close() }
}

/** The four numbers, 0 = none shown, and whether the card and the Flow counts are in. */
const numbers = (p, channel, task) => p.evaluate((ch, id) => {
  const int = (el) => (el ? parseInt(el.textContent.trim(), 10) || 0 : 0)
  const row = document.querySelector(`a.nav-item[data-key="${ch}"]`)
  const counter = [...document.querySelectorAll(`article.msg[data-task-id="${id}"] [data-test=topic-replies]`)].find((b) => !b.closest('[data-test=topic-section]'))
  return {
    ready: Boolean(row && counter),
    row: int(row && row.querySelector('[data-testid=channel-unread]')),
    rail: int(document.querySelector('[data-testid=sidebar-tab-channels-count]')),
    /* the title adds the DMs' number (the mock tenant has one unread DM): the channels' part of it */
    title: Number((/^\((\d+)\)/.exec(document.title) || [])[1] || 0) - int(document.querySelector('[data-testid=sidebar-tab-dm-count]')),
    dms: int(document.querySelector('[data-testid=sidebar-tab-dm-count]')),
    card: int(counter && counter.querySelector('[data-test=topic-unread]')),
    counter: counter ? counter.textContent.replace(/\s+/g, ' ').trim() : '',
  }
}, channel, task)

/** Waits until all four numbers read `n`; answers the last reading. */
async function settled(p, channel, task, n) {
  const end = Date.now() + 10000
  for (;;) {
    const s = await numbers(p, channel, task)
    if ((s.ready && [s.row, s.rail, s.title, s.card].every((x) => x === n)) || Date.now() > end) return s
    await p.evaluate(() => new Promise((r) => requestAnimationFrame(() => r())))
  }
}
const all = (s, n) => s.ready && s.row === n && s.rail === n && s.title === n && s.card === n

/** The page's Flow counts are in (the numbers read the hub's keys, not a first paint). */
const countsIn = (p) => p.waitForFunction(() => {
  const app = document.querySelector('#__nuxt')?.__vue_app__
  return Boolean(app?.config.globalProperties.$pinia?.state.value.flow?.counts)
}, { timeout: NAV })

async function run(browser, base, width) {
  const tag = `${width}px`
  const issue5 = talk(ISSUE, 'issues', UNTAGGED)
  const seen = []

  let t = await open(browser, base, { width, rows: issue5, channel: 'issues' })
  await countsIn(t.p)
  let s = await settled(t.p, 'issues', ISSUE, 0)
  ok(`${tag} untagged: 5 comments show no number on the row, the rail, the title or the card`, all(s, 0) && /^\d+ >>$/.test(s.counter), s)
  await t.p.goto(`${base}/channel/issues?topic=${ISSUE}`, { waitUntil: 'load', timeout: NAV })
  await t.p.waitForFunction((b) => document.querySelector('[data-test=topic-section]')?.textContent.includes(b), { timeout: NAV }, UNTAGGED[0])
  const lines = await t.p.evaluate(() => document.querySelectorAll('[data-testid=new-divider], [data-testid=unread-jump]').length)
  ok(`${tag} untagged: the open discussion has no "new" line and no jump`, lines === 0, { lines })
  seen.push(...t.errors); await t.close()

  t = await open(browser, base, { width, rows: talk(PLAIN, 'alerts', UNTAGGED), channel: 'alerts' })
  s = await settled(t.p, 'alerts', PLAIN, 5)
  ok(`${tag} control: the same 5 in #alerts count 5 in each place`, all(s, 5), s)
  seen.push(...t.errors); await t.close()

  t = await open(browser, base, { width, rows: talk(ISSUE, 'issues', [...UNTAGGED, TAG]), channel: 'issues' })
  s = await settled(t.p, 'issues', ISSUE, 1)
  ok(`${tag} tagged: one comment that tags the reader is 1 in each place`, all(s, 1), s)
  await t.p.reload({ waitUntil: 'load', timeout: NAV })
  s = await settled(t.p, 'issues', ISSUE, 1)
  ok(`${tag} tagged: the same 1 after a reload`, all(s, 1), s)

  await t.p.evaluate((id) => document.querySelector(`article.msg[data-task-id="${id}"] [data-test=topic-replies]`).click(), ISSUE)
  await t.p.waitForFunction((b) => document.querySelector('[data-test=topic-section]')?.textContent.includes(b), { timeout: NAV }, TAG)
  const { divider, fresh } = await t.p.evaluate(() => {
    const pane = document.querySelector('[data-test=topic-section]')
    return { divider: pane.querySelectorAll('[data-testid=new-divider]').length, fresh: [...pane.querySelectorAll('article.msg[data-unread=true]')].map((e) => e.dataset.msgId) }
  })
  ok(`${tag} opened: one "new" line, on the tagged comment alone`, divider === 1 && fresh.length === 1 && fresh[0].endsWith('7'), { divider, fresh })
  s = await settled(t.p, 'issues', ISSUE, 0)
  ok(`${tag} opened: every number is gone`, all(s, 0), s)
  await t.p.goto(`${base}/channel/issues`, { waitUntil: 'load', timeout: NAV })
  await countsIn(t.p)
  s = await settled(t.p, 'issues', ISSUE, 0)
  ok(`${tag} opened: still gone after a reload`, all(s, 0), s)
  seen.push(...t.errors); await t.close()
  ok(`${tag} no page error`, seen.length === 0, seen)
}

const server = await startServer()
const browser = await launch()
try {
  /* two widths, each with its own profiles, side by side */
  await Promise.all([1440, 390].map((w) => run(browser, server.base, w)))
} finally {
  await browser.close()
  await server.stop()
}
const failed = results.filter((r) => !r.ok)
console.log(failed.length ? `FAIL: ${failed.length}/${results.length} checks failed` : `${results.length}/${results.length} checks passed`)
process.exit(failed.length ? 1 : 0)
