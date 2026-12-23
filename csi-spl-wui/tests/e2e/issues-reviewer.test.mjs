// SPL-7177 row 3 (owner HUM-10, owner topic 283e1d2c, poll 673e4400 = A: "add
// a reviewer field to every issue, set when the review is queued"). In a REAL
// browser, against the mock bundle: the mock tenant starts with three issues
// (spool.mock.issues-seed = 3: SPL-2..4) and SPL-2 reviewed by a-336@box-z
// (spool.mock.issues-reviewer).
//
// Desktop, 1280x800:
//   1  the sheet has a Reviewer column after Assignee, named, with no sort
//      button and no resize grip (the hub's issues_sort / issues_columns
//      name no reviewer column)
//   2  SPL-2's Reviewer cell names a-336; SPL-3's says No reviewer
//   3  the open issue shows the reviewer under the assignee; a pick in its
//      picker sets SPL-3's reviewer, and the row follows
//   4  No reviewer in the picker clears it again
//   5  ?reviewer=a-336@box-z keeps only SPL-2, and the filter shows it
//   6  ?reviewer=none keeps the rows with no reviewer
//   8  (SPL-9229) the picker offers the members too: picking HUM-1 sets it, the
//      row, the open issue and the History tab show the member's name the way
//      the assignee is shown, and ?reviewer=HUM-1 keeps the row
// Phone, 390x844:
//   7  SPL-2's card carries the reviewer chip; SPL-3's has none
//
// Run:
//   BASE_URL=<generated mock bundle> pnpm run test:e2e issues-reviewer
import { createRequire } from 'node:module'
import { pathToFileURL } from 'node:url'
import { startServer } from './lib/server.mjs'
import { CHROME_LAUNCH_ARGS, applyViewport, setPageViewport } from './lib/viewport.mjs'

const NAV_TIMEOUT = Number(process.env.NAV_TIMEOUT ?? 60000)
const REV = 'a-336@box-z'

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
        defaultViewport: null,
        args: CHROME_LAUNCH_ARGS,
      })
    } catch { /* try the next spec */ }
  }
  throw new Error('puppeteer-core not resolvable: set PUPPETEER_CORE')
}

const until = (p, fn, arg, ms) => p.waitForFunction(fn, { timeout: ms }, arg).then(() => true, () => false)

async function open(browser, vp, path, reviewer = REV) {
  const ctx = await browser.createBrowserContext()
  const p = await ctx.newPage()
  const errors = []
  p.on('pageerror', (e) => errors.push(String(e && e.message).slice(0, 200)))
  await p.evaluateOnNewDocument((rev) => {
    try {
      localStorage.setItem('spool.mock.session', JSON.stringify({ hum: 'HUM-1', name: 'Admin', email: 'admin@example.com', t: 'mock' }))
      localStorage.setItem('spool.mock.issues-seed', '3')
      localStorage.setItem('spool.mock.issues-reviewer', JSON.stringify({ 'SPL-2': rev }))
    } catch { /* about:blank */ }
  }, reviewer)
  await setPageViewport(p, vp)
  await p.goto(server.base + path, { waitUntil: 'networkidle2', timeout: NAV_TIMEOUT })
  await applyViewport(p, vp)
  await p.evaluate(() => document.getElementById('nuxt-devtools-container')?.remove())
  return { p, ctx, errors }
}

const ROW = '[data-test=issues-row]'
const rowKeys = (p) => p.$$eval(ROW, (els) => els.map((e) => e.getAttribute('data-key')).sort())
const rowRev = (p, key) => p.$eval(`${ROW}[data-key="${key}"] [data-test=issues-row-reviewer]`, (b) => ({ rev: b.getAttribute('data-reviewer'), text: b.textContent.trim() })).catch(() => null)
const pick = async (p, value) => {
  await p.waitForSelector('[data-test=issues-menu][data-kind=review] [data-test=issues-menu-option]', { visible: true, timeout: 5000 })
  const hit = await p.$$eval('[data-test=issues-menu][data-kind=review] [data-test=issues-menu-option]', (els, v) => {
    const el = els.find((e) => (e.getAttribute('data-value') ?? e.getAttribute('data-id') ?? '') === v)
    if (el) el.click()
    return els.map((e) => e.getAttribute('data-value') ?? e.getAttribute('data-id'))
  }, value)
  return hit
}

const server = await startServer()
const browser = await launch()
try {
  /* ---- desktop ---- */
  const d = await open(browser, { width: 1280, height: 800 }, '/issues')
  const p = d.p
  await p.waitForSelector(`${ROW}[data-key="SPL-4"]`, { visible: true, timeout: NAV_TIMEOUT }).catch(() => null)
  const head = await p.$$eval('.issues-names th[data-col]', (ths) => ths.map((th) => ({
    col: th.getAttribute('data-col'), name: th.textContent.trim(),
    sort: !!th.querySelector('[data-test^=issues-sort-]'), grip: !!th.querySelector('.issues-col-grip'),
  })))
  const cols = head.map((h) => h.col)
  const rv = head.find((h) => h.col === 'reviewer')
  ok('1 a Reviewer column after Assignee, no sort, no grip', cols.indexOf('reviewer') === cols.indexOf('assignee') + 1 && rv?.name === 'Reviewer' && !rv.sort && !rv.grip, { cols, rv })

  const r2 = await rowRev(p, 'SPL-2')
  const r3 = await rowRev(p, 'SPL-3')
  ok('2 SPL-2 names its reviewer, SPL-3 has none', r2?.rev === REV && r2.text.includes('a-336') && r3?.rev === '' && r3.text === 'No reviewer', { r2, r3 })

  await p.click(`${ROW}[data-key="SPL-3"] .issues-title`)
  await p.waitForSelector('[data-test=issues-detail] [data-test=issues-reviewer]', { visible: true, timeout: 8000 })
  const before = await p.$eval('[data-test=issues-detail] [data-test=issues-reviewer]', (b) => b.textContent.trim())
  await p.click('[data-test=issues-detail] [data-test=issues-reviewer]')
  const offered = await pick(p, REV)
  const set = await until(p, (rev) => document.querySelector('[data-test=issues-detail] [data-test=issues-reviewer]')?.getAttribute('data-reviewer') === rev, REV, 5000)
  const rowSet = await until(p, (rev) => document.querySelector('[data-test=issues-row][data-key="SPL-3"] [data-test=issues-row-reviewer]')?.getAttribute('data-reviewer') === rev, REV, 5000)
  ok('3 the open issue shows the reviewer; a pick sets it and the row follows', before === 'No reviewer' && set && rowSet, { before, offered, set, rowSet })

  await p.click('[data-test=issues-detail] [data-test=issues-reviewer]')
  await pick(p, '')
  const cleared = await until(p, () => document.querySelector('[data-test=issues-row][data-key="SPL-3"] [data-test=issues-row-reviewer]')?.getAttribute('data-reviewer') === '', null, 5000)
  ok('4 No reviewer clears it', cleared, { cleared })

  /* SPL-9229: a member as the reviewer */
  await p.click('[data-test=issues-detail] [data-test=issues-reviewer]')
  const people = await pick(p, 'HUM-1')
  const DET = '[data-test=issues-detail] [data-test=issues-reviewer]'
  const memberSet = await until(p, (s) => document.querySelector(s)?.getAttribute('data-reviewer') === 'HUM-1', DET, 5000)
  const memberRow = await until(p, () => document.querySelector('[data-test=issues-row][data-key="SPL-3"] [data-test=issues-row-reviewer]')?.getAttribute('data-reviewer') === 'HUM-1', null, 5000)
  const named = await p.evaluate((s) => {
    const name = (el) => (el?.querySelector('.human-name') || el)?.textContent.trim() || ''
    return { detail: name(document.querySelector(s)), row: name(document.querySelector('[data-test=issues-row][data-key="SPL-3"] [data-test=issues-row-reviewer]')) }
  }, DET)
  ok('8a the picker offers the members beside the agents; a pick sets HUM-1 and the row follows',
    people.includes('HUM-1') && people.some((v) => /^[acgmoqu]-/.test(v || '')) && memberSet && memberRow, { people, memberSet, memberRow })
  ok('8b the open issue and the row show the same member name', named.detail !== '' && named.detail !== 'No reviewer' && named.detail === named.row, named)
  await p.click('[data-test=issues-talk-tab][aria-controls=issues-talk-panel-history], #issues-talk-tab-history')
  const inHistory = await until(p, (n) => (document.querySelector('[data-test=issues-detail]')?.textContent || '').includes(n) && Boolean(document.querySelector('[data-test=issues-history]')?.textContent.includes(n)), named.detail, 8000)
  ok('8c the History tab names the member', inHistory, { inHistory })
  ok('desktop: no unexpected page errors', d.errors.length === 0, d.errors)
  await d.ctx.close()

  const h = await open(browser, { width: 1280, height: 800 }, '/issues?reviewer=HUM-1', 'HUM-1')
  const mineOnly = await until(h.p, () => [...document.querySelectorAll('[data-test=issues-row]')].map((e) => e.getAttribute('data-key')).join() === 'SPL-2', null, 8000)
  ok('8d ?reviewer=HUM-1 keeps only the row the member reviews', mineOnly, { keys: await rowKeys(h.p) })
  await h.ctx.close()

  const f = await open(browser, { width: 1280, height: 800 }, '/issues?reviewer=' + encodeURIComponent(REV))
  await f.p.waitForSelector(`${ROW}[data-key="SPL-2"]`, { visible: true, timeout: NAV_TIMEOUT }).catch(() => null)
  const only = await until(f.p, () => document.querySelectorAll('[data-test=issues-row]').length === 1, null, 5000)
  const keys = await rowKeys(f.p)
  const shown = await f.p.$eval('.issues-frow [data-col=reviewer] input', (i) => i.value).catch(() => '')
  ok('5 ?reviewer=<id> keeps only its rows, and the filter shows it', only && keys.join() === 'SPL-2' && shown.includes('a-336'), { keys, shown })
  await f.ctx.close()

  const n = await open(browser, { width: 1280, height: 800 }, '/issues?reviewer=none')
  await n.p.waitForSelector(`${ROW}[data-key="SPL-3"]`, { visible: true, timeout: NAV_TIMEOUT }).catch(() => null)
  const none = await rowKeys(n.p)
  ok('6 ?reviewer=none keeps the rows with no reviewer', !none.includes('SPL-2') && none.includes('SPL-3') && none.includes('SPL-4'), { none })
  await n.ctx.close()

  /* ---- phone ---- */
  const g = await open(browser, { width: 390, height: 844, isMobile: true, hasTouch: true }, '/issues')
  const CARD = '[data-test=issues-card]'
  await g.p.waitForSelector(`${CARD}[data-key="SPL-3"]`, { visible: true, timeout: NAV_TIMEOUT }).catch(() => null)
  const chips = await g.p.$$eval('[data-test=issues-card-reviewer]', (els) => els.map((e) => ({ key: e.closest('[data-test=issues-card]')?.getAttribute('data-key'), text: e.textContent.trim() })))
  ok('7 phone: SPL-2\'s card carries the reviewer chip, no other card does', chips.length === 1 && chips[0].key === 'SPL-2' && chips[0].text.includes('a-336'), chips)
  ok('phone: no unexpected page errors', g.errors.length === 0, g.errors)
  await g.ctx.close()
} finally {
  await browser.close()
  await server.stop()
}

const failed = results.filter((r) => !r.ok)
console.log(`\nissues-reviewer: ${results.length - failed.length}/${results.length} passed`)
if (failed.length) process.exit(1)
