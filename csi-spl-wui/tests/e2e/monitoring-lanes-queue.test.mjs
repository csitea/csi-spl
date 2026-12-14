// Spec 153 3.31 (SPL-6817; owner HUM-10, t1 e3ea5f2a, msgs 8d7bc6e7,
// be086799, 0e6807c8, 3d965dcf "Lanes is the only view"): the queue in the
// Lanes table, in a REAL browser, mock bundle, at 1440 and 390. The mock's
// queue mode adds three queued asks after the three lanes: one on the mock
// topic (the admin may set its discussion's priority; 3/3 at the default 3),
// one on another workspace's topic (2, read only), one with no discussion
// (its own 1, read only).
//
//   C165  each queued row shows its place n/total; a lane a dash (a phone: empty)
//   C166  the settable row's prio is a 1..5 control; set to 1, the table is
//         read again and the row is 1/3 at prio 1, the note says so
//   C167  a read-only queued prio has no control and names its reason
//   C168  sorting by Position puts the queue first in its order, the URL keeps it
//   C169  no page error
//   C211  (spec 153 3.8, SPL-8006) a queued row's id cell names its brief, its
//         topic is a link and its issue a link, as a live row's; no brief: a dash
//
//   BASE_URL=<generated mock bundle> pnpm run test:e2e monitoring-lanes-queue
import { createRequire } from 'node:module'
import { pathToFileURL } from 'node:url'
import { startServer } from './lib/server.mjs'
import { CHROME_LAUNCH_ARGS, applyViewport, setPageViewport } from './lib/viewport.mjs'
import { TOKENS_MOCK_OPERATOR_KEY } from '../../src/utils/monitoring-tokens.mjs'
import { LANES_MOCK_KEY } from '../../src/utils/monitoring-lanes.mjs'

const NAV_TIMEOUT = Number(process.env.NAV_TIMEOUT ?? 60000)
const results = []
const ok = (name, pass, ev) => {
  results.push({ name, ok: pass })
  console.log(`  ${pass ? 'OK  ' : 'FAIL'} ${name}${ev === undefined || pass ? '' : ' ' + JSON.stringify(ev)}`)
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

const VIEWPORTS = [
  { tag: '1440', vp: { width: 1440, height: 900 } },
  { tag: '390', vp: { width: 390, height: 844, isMobile: true, hasTouch: true } },
]
const PATH = '/monitoring/lanes'
const SESSION = JSON.stringify({ hum: 'HUM-1', name: 'FirstName LastName', email: 'member@example.com', t: 'mock' })
const SEED = { 'spool.mock.session': SESSION, [TOKENS_MOCK_OPERATOR_KEY]: '1', [LANES_MOCK_KEY]: 'queue' }
const MINE = '6a1e0c55-0000-4000-8000-000000000001'
const FAR = '6a1e0c55-0000-4000-8000-000000000002'
const NONE = '6a1e0c55-0000-4000-8000-000000000003'

async function open(browser, vp, path) {
  const ctx = await browser.createBrowserContext()
  const p = await ctx.newPage()
  const errors = []
  p.on('pageerror', (e) => errors.push(String(e && e.message).slice(0, 200)))
  await p.evaluateOnNewDocument((s) => {
    try { for (const [k, v] of Object.entries(s)) localStorage.setItem(k, v) } catch { /* about:blank */ }
  }, SEED)
  await setPageViewport(p, vp)
  await p.goto(server.base + path, { waitUntil: 'networkidle2', timeout: NAV_TIMEOUT })
  await applyViewport(p, vp)
  await p.waitForSelector('[data-test=lanes-row][data-ask]', { timeout: 15000 }).catch(() => null)
  return { p, ctx, errors }
}

/* every row as "<ask8 or agent> <position cell> <prio>" in the order shown */
const rows = (p) => p.$$eval('[data-test=lanes-row]', (els) => els.map((e) => {
  const who = (e.getAttribute('data-ask') || '').slice(-1) || e.getAttribute('data-agent')
  const prio = e.querySelector('[data-test=lanes-priority]')?.getAttribute('data-priority') || '-'
  return who + ' ' + (e.querySelector('[data-test=lanes-position]')?.textContent || '').trim() + ' ' + prio
})).catch(() => [])
const rowOf = (ask) => `[data-test=lanes-row][data-ask="${ask}"]`

const server = await startServer()
const browser = await launch()
try {
  for (const { tag, vp } of VIEWPORTS) {
    const s = await open(browser, vp, PATH + '?state=all&workspace=all')
    const before = await rows(s.p)
    /* a phone's card leaves a lane's Position cell empty (3.25: no extra line) */
    const dash = vp.width > 820 ? '—' : ''
    /* 3.34 (owner msg 72f12378): no sort in the URL is Prio ascending, the hub's order within a prio, no prio last */
    ok(`C165 ${tag}: the three lanes show no place, the queue its places`, JSON.stringify(before) === JSON.stringify(
      ['3 1/3 1', `c-085 ${dash} 2`, '2 2/3 2', '1 3/3 3', `a-277 ${dash} -`, `m-039 ${dash} -`]), before)

    const control = await s.p.$(rowOf(MINE) + ' [data-test=lanes-prio-set]')
    ok(`C166 ${tag}: the settable row's prio is a control at its value`, !!control && (await s.p.$eval(rowOf(MINE) + ' [data-test=lanes-prio-set]', (e) => e.value)) === '3')
    if (control) {
      await s.p.select(rowOf(MINE) + ' [data-test=lanes-prio-set]', '1')
      const moved = await s.p.waitForFunction((sel) => document.querySelector(sel + ' [data-test=lanes-position]')?.textContent.trim() === '1/3',
        { timeout: 15000 }, rowOf(MINE)).then(() => true, () => false)
      const after = await rows(s.p)
      ok(`C166b ${tag}: set to 1, the table is read again: the row is 1/3 at prio 1, the others moved down`, moved
        && JSON.stringify(after.filter((r) => /\d\/3/.test(r))) === JSON.stringify(['1 1/3 1', '3 2/3 1', '2 3/3 2']), after)
      const note = await s.p.$eval('[data-test=lanes-prio-note]', (e) => e.textContent.trim()).catch(() => '')
      ok(`C166c ${tag}: the note says the priority was saved`, /1/.test(note) && note.length > 5, note)
    }

    const ro = await s.p.$$eval(`${rowOf(FAR)}, ${rowOf(NONE)}`, (els) => els.map((e) => {
      const cell = e.querySelector('[data-test=lanes-priority]')
      return { control: !!cell.querySelector('select'), lock: cell.getAttribute('data-prio-lock'), title: cell.getAttribute('title') || '' }
    })).catch(() => [])
    ok(`C167 ${tag}: a read-only queued prio: no control, its reason in words`, ro.length === 2 && ro.every((r) => !r.control && r.title.length > 10)
      && ro.map((r) => r.lock).sort().join() === 'no_discussion,other_workspace', ro)
    const linked = await s.p.$$eval(`${rowOf(MINE)}, ${rowOf(NONE)}`, (els) => els.map((e) => ({
      brief: e.querySelector('[data-test=lanes-brief]')?.textContent.trim() || '',
      id: (e.querySelector('[data-test=lanes-agent]')?.textContent || '').trim(),
      topic: !!e.querySelector('[data-test=lanes-topic-link]'),
      issue: !!e.querySelector('[data-test=lanes-issue-link]'),
    }))).catch(() => [])
    ok(`C211 ${tag}: a queued row names its brief and links its topic and issue; no brief, no topic: dashes`, linked.length === 2
      && linked[0].brief === 'c003-lanes-queue-position' && linked[0].topic && linked[0].issue
      && linked[1].brief === '' && linked[1].id === '—' && !linked[1].topic, linked)
    ok(`C169 ${tag}: no page error`, s.errors.length === 0, s.errors)
    await s.ctx.close()

    const sorted = await open(browser, vp, PATH + '?sort=position&dir=asc&state=all&workspace=all')
    const got = await rows(sorted.p)
    const url = await sorted.p.evaluate(() => Object.fromEntries(new URL(window.location.href).searchParams))
    ok(`C168 ${tag}: sorted by Position: the queue first in its order, the URL keeps it`,
      got.slice(0, 3).map((r) => r.split(' ')[1]).join() === '1/3,2/3,3/3' && url.sort === 'position' && url.dir === 'asc', { got, url })
    if (process.env.SHOT_DIR) await sorted.p.screenshot({ path: `${process.env.SHOT_DIR}/monitoring-lanes-queue-${tag}.png`, fullPage: true })
    ok(`C169b ${tag}: no page error`, sorted.errors.length === 0, sorted.errors)
    await sorted.ctx.close()
  }
} finally {
  await browser.close()
  await server.stop()
}

const failed = results.filter((r) => !r.ok)
console.log(`\n${results.length - failed.length}/${results.length} passed`)
process.exit(failed.length ? 1 : 0)
