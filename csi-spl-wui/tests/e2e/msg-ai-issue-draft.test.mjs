// SPL-8212 (spec 135 section 12, owner HUM-10 t1 457d4cd2 msg 83fedc09:
// the required attributes at the creation of every new issue): "Turn into
// an issue" in a message's AI actions opens the Issues page's new-issue
// draft prefilled from the message, and creates nothing until the member
// presses Create.
//
// Against the lde mock (no hub), a 1280x800 desktop:
//   - the pick lands on /issues with the new-issue row open, titled with
//     the message's first line, the address naming no ?issue=
//   - the draft links the message's topic as its discussion
//   - no issue row carries that title before Create (nothing was created)
//   - Create makes the one issue; its description is the message and its
//     source, with no attribute line, and the message's link is its
//     Traceability anchor field (SPL-9355)
//
// Red control: restore the direct create in utils/msg-ai-run.ts doAiAction
// (api.createIssue(...) then the ?issue=<key> route): the pick opens the
// created issue, no draft row, so "opens the draft" and "nothing is created
// before Create" FAIL.
//
// Run:
//   BASE_URL=<generated bundle> node tests/e2e/msg-ai-issue-draft.test.mjs
import { createRequire } from 'node:module'
import { pathToFileURL } from 'node:url'
import { startServer } from './lib/server.mjs'
import { CHROME_LAUNCH_ARGS } from './lib/viewport.mjs'

const NAV_TIMEOUT = Number(process.env.NAV_TIMEOUT ?? 60000)
/* a topic the mock tenant knows (utils/issue-discussions.mjs MOCK_TOPICS):
   the mock refuses an issue that links any other */
const TASK = 'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb'
const HUMAN = '82120000-e1cc-4080-89ed-8eb30d76a301'
const TITLE = 'Export the monthly ledger as CSV'
const EXTRA = [{
  v: 1, msg_id: HUMAN, task_id: TASK, ts: '2026-10-06T10:01:00Z', from: 'HUM-2', from_box: 'box-wui',
  to: '@channel', to_box: 'box-wui', kind: 'note', body: `${TITLE}\nfor the auditors, every first Monday`,
  channel: 'lobby', parent_task_id: TASK, is_parent: 0, files: [],
}]

const results = []
const ok = (name, pass, ev) => {
  results.push({ name, ok: Boolean(pass) })
  console.log(`  ${pass ? 'OK  ' : 'FAIL'} ${name}${ev === undefined ? '' : ' ' + JSON.stringify(ev)}`)
}
const sleep = (ms) => new Promise((r) => setTimeout(r, ms))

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
        defaultViewport: null,
        args: CHROME_LAUNCH_ARGS,
      })
    } catch { /* try the next spec */ }
  }
  throw new Error('puppeteer-core not resolvable: set PUPPETEER_CORE')
}

async function until(p, fn, arg, ms = 6000) {
  const t0 = Date.now()
  while (Date.now() - t0 < ms) {
    if (await p.evaluate(fn, arg).catch(() => false)) return true
    await sleep(100)
  }
  return false
}

const card = `.topic article.msg[data-msg-id="${HUMAN}"]`
const menu = '[data-testid=msg-menu]'

async function rightClick(p, sel) {
  return p.evaluate((sel) => {
    const all = [...document.querySelectorAll(sel)]
    const el = all.find((e) => e.getClientRects().length) || all[0]
    if (!el) return false
    el.scrollIntoView({ block: 'center' })
    const r = el.getBoundingClientRect()
    el.dispatchEvent(new MouseEvent('contextmenu', {
      bubbles: true, cancelable: true, view: window,
      clientX: Math.round(r.left + r.width / 2),
      clientY: Math.round(r.top + Math.min(20, r.height / 2)),
      button: 2, buttons: 2,
    }))
    return true
  }, sel)
}

/* the sheet's issue rows titled `title` (the new-issue row is not one) */
const rowsTitled = (title) => [...document.querySelectorAll('[data-test=issues-row]')]
  .filter((r) => r.querySelector('.issues-title')?.textContent.trim() === title).map((r) => r.getAttribute('data-key'))

const srv = await startServer()
const browser = await launch()
try {
  const p = await browser.newPage()
  const errors = []
  p.on('pageerror', (e) => errors.push(String(e).slice(0, 200)))
  p.setDefaultNavigationTimeout(NAV_TIMEOUT)
  await p.evaluateOnNewDocument((extra) => {
    try {
      localStorage.setItem('spool.mock.session', JSON.stringify({ hum: 'HUM-1', email: 'owner@example.com', name: 'FirstName LastName', t: 't1' }))
      localStorage.setItem('spool.mock.extra-messages', JSON.stringify(extra))
    } catch { /* private mode */ }
  }, EXTRA)
  await p.setViewport({ width: 1280, height: 800, isMobile: false, hasTouch: false, deviceScaleFactor: 1 })
  const resp = await p.goto(`${srv.base}/channel/lobby?topic=${TASK}`, { waitUntil: 'domcontentloaded' })
  if (!resp?.ok()) throw new Error(`goto /channel/lobby: HTTP ${resp?.status() ?? 'no response'}`)
  await p.waitForSelector('.spool-shell', { timeout: NAV_TIMEOUT })
  ok('the topic opens with the message', await p.waitForSelector(card, { visible: true, timeout: 15000 }).then(() => true, () => false))
  await sleep(400)

  const opened = (await rightClick(p, `${card} .msg-body`)) && await p.waitForSelector(`${menu} [data-testid=msg-menu-ai-issue]`, { visible: true, timeout: 5000 }).then(() => true, () => false)
  ok('the message menu offers Turn into an issue', opened)
  /* no menu, no pick: a click on a missing item throws and stops the run */
  await p.click('[data-testid=msg-menu-ai-issue]')

  const onIssues = await until(p, () => location.pathname.endsWith('/issues'), null, 10000)
  const draftTitle = await until(p, (t) => document.querySelector('[data-test=issues-newrow-title]')?.value === t, TITLE, 10000)
  ok('the pick opens the new-issue draft on /issues, titled from the message', onIssues && draftTitle,
    { path: await p.evaluate(() => location.pathname + location.search), title: await p.evaluate(() => document.querySelector('[data-test=issues-newrow-title]')?.value ?? '') })
  const addr = await until(p, () => !/[?&]issue=/.test(location.search), null, 4000)
  ok('the address names no issue', addr, await p.evaluate(() => location.search))
  const disc = await until(p, (task) => Boolean(document.querySelector(`[data-test=issues-newrow-discussions] [data-test=issue-discussion][data-task="${task}"]`)), TASK, 8000)
  ok('the draft links the message\'s topic as its discussion', disc)
  /* the sheet has loaded its rows; none is this message's issue */
  await until(p, () => document.querySelectorAll('[data-test=issues-row]').length > 0, null, 8000)
  const before = await p.evaluate(rowsTitled, TITLE).catch(() => ['?'])
  ok('nothing is created before Create', before.length === 0, before)

  await p.type('[data-test=issues-new-attr_context]', 'why')
  await p.click('[data-test=issues-newrow] [data-test=issues-create]')
  const created = await until(p, (t) => [...document.querySelectorAll('[data-test=issues-row]')].some((r) => r.querySelector('.issues-title')?.textContent.trim() === t), TITLE, 10000)
  const keys = await p.evaluate(rowsTitled, TITLE).catch(() => [])
  const refused = await p.$eval('[data-test=issues-save-error], [data-test=issues-list-error]', (e) => e.textContent.trim()).catch(() => '')
  const state = await p.evaluate(() => ({
    newrow: Boolean(document.querySelector('[data-test=issues-newrow]')),
    create: document.querySelectorAll('[data-test=issues-create]').length,
    rows: [...document.querySelectorAll('[data-test=issues-row]')].slice(0, 40).map((r) => r.querySelector('.issues-title')?.textContent.trim()),
    path: location.pathname + location.search,
  }))
  ok('Create makes the one issue', created && keys.length === 1, { keys, refused, state })
  if (keys[0]) await p.click(`[data-test=issues-row][data-key="${keys[0]}"] .issues-c-key`)
  const desc = await p.waitForSelector('[data-test=issues-detail-rendered]', { visible: true, timeout: 8000 })
    .then(() => p.$eval('[data-test=issues-detail-rendered]', (e) => e.textContent.replace(/\s+/g, ' ').trim()), () => '')
  ok('its description is the message and its source, with no attribute line',
    desc.startsWith(TITLE) && !desc.includes('Context / Why') && desc.includes('for the auditors, every first Monday') && desc.includes(`msg ${HUMAN}`), desc.slice(0, 400))
  const anchor = await p.waitForSelector('[data-test=issues-fields] [data-field=attr_anchor] a', { timeout: 8000 }).then((e) => e.evaluate((d) => d.href), () => '')
  ok('its Traceability anchor is the message\'s link', anchor.includes(TASK) && anchor.includes(HUMAN), anchor)

  const benign = (e) => /Failed to fetch dynamically imported module/.test(e)
  ok('no unexpected page errors', errors.filter((e) => !benign(e)).length === 0, errors)
} finally {
  await browser.close()
  await srv.stop()
}

const failed = results.filter((r) => !r.ok)
console.log(`\nmsg-ai-issue-draft: ${results.length - failed.length}/${results.length} passed`)
process.exit(failed.length ? 1 : 0)
