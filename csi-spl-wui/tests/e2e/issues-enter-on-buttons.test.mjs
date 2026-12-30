// SPL-9437: on the Issues page Enter on a focused button presses that button.
// The page's list keys took the key first: Enter on a toolbar or bulk bar
// button (desktop), or on a button of an open issue (phone), opened an issue
// and the button was not pressed. Enter on a row, on a cell of the cursor and
// on a row's check box stays the list's. Enter goes to what the user moved to
// last: J / K after a button gives it back to the list, Tab gives it to the
// button. J / K and the arrows never take the focus out of an open date picker,
// Status list or phone sheet, and with no cell on they focus the row they reach.
//
//   BASE_URL=<generated bundle> pnpm run test:e2e issues-enter-on-buttons
import puppeteer from 'puppeteer-core'
import { startServer } from './lib/server.mjs'
import { CHROME_LAUNCH_ARGS, applyViewport, setPageViewport } from './lib/viewport.mjs'
import { printPageLog, retryOnNetworkChanged, watchPage } from './lib/page-log.mjs'

const NAV_TIMEOUT = Number(process.env.NAV_TIMEOUT ?? 60000)
const DETAIL = '[data-test=issues-detail]'
const MENU = '[data-test=issues-menu]'
const BAR = '[data-test=issues-bulk-bar]'

const results = []
const ok = (name, pass, ev) => {
  results.push({ name, ok: pass })
  console.log(`  ${pass ? 'OK  ' : 'FAIL'} ${name}${ev === undefined ? '' : ' ' + JSON.stringify(ev)}`)
  if (!pass) printPageLog(name)
}
const t = (name) => `[data-test=${name}]`
const row = (key) => `[data-test=issues-row][data-key="${key}"]`

const server = await startServer()

async function openIssues(p, vp) {
  await retryOnNetworkChanged(`/issues at ${vp.width} px`, async () => {
    await setPageViewport(p, vp)
    await p.goto(server.base + '/issues', { waitUntil: 'networkidle2', timeout: NAV_TIMEOUT })
    await applyViewport(p, vp)
    await p.waitForSelector(t('issues-page'), { visible: true, timeout: NAV_TIMEOUT })
  })
}
async function newRow(p, title) {
  await p.click(t('issues-new'))
  await p.waitForSelector(t('issues-newrow-title'), { visible: true, timeout: 5000 })
  await p.type('[data-test=issues-new-attr_context]', 'why')
  await p.type(t('issues-newrow-title'), title)
  await p.keyboard.press('Enter')
  const h = await p.waitForFunction((want) => {
    const r = [...document.querySelectorAll('[data-test=issues-row]')].find((x) => x.querySelector('.issues-title')?.textContent.trim() === want)
    return !document.querySelector('[data-test=issues-newrow]') && r ? r.getAttribute('data-key') : false
  }, { timeout: 5000 }, title)
  return h.jsonValue()
}
const shown = (p, sel) => p.evaluate((s) => Boolean(document.querySelector(s)?.getClientRects().length), sel)
/** focus `sel`, press Enter, then wait for `fn`; the evidence names what opened */
async function enterOn(p, sel, fn, ...args) {
  if (!(await p.waitForSelector(sel, { visible: true, timeout: 5000 }).catch(() => null))) return { missing: sel }
  await p.focus(sel)
  const focused = await p.evaluate((s) => document.activeElement === document.querySelector(s), sel)
  await p.keyboard.press('Enter')
  const done = await p.waitForFunction(fn, { timeout: 3000 }, ...args).then(() => true, () => false)
  const menu = await p.evaluate((s) => document.querySelector(s)?.getAttribute('data-kind') || '', MENU)
  return { focused, done, menu, issueOpen: await shown(p, DETAIL) }
}
const cursor = (p) => p.evaluate(() => document.querySelector('[data-test=issues-row][data-selected=true]')?.getAttribute('data-key') || '')
const focusedTest = (p) => p.evaluate(() => document.activeElement?.getAttribute('data-test') || document.activeElement?.tagName)
const isShown = (s) => Boolean(document.querySelector(s)?.getClientRects().length)
const isGone = (s) => !document.querySelector(s)?.getClientRects().length
const menuIs = (s, kind) => document.querySelector(s)?.getAttribute('data-kind') === kind
/** a new row leaves the cell cursor on it: Esc drops it, so a list Enter would open the issue */
async function clearCell(p) {
  await p.evaluate(() => document.activeElement?.blur())
  if (await p.$('[data-cell-on]')) await p.keyboard.press('Escape')
  await p.waitForFunction(() => !document.querySelector('[data-cell-on]'), { timeout: 3000 })
}
/** what has the focus, and which row the list's cursor is on, once the page is drawn */
const place = (p) => p.evaluate(async () => {
  for (let i = 0; i < 3; i++) await new Promise((r) => requestAnimationFrame(r))
  const el = document.activeElement
  const at = document.querySelector(':is([data-test=issues-row], [data-test=issues-card])[data-selected=true]')
  return {
    on: el?.getAttribute('data-test') || el?.tagName, value: el?.getAttribute('data-value'), date: el?.getAttribute('data-date'), key: el?.getAttribute('data-key'),
    cursor: at?.getAttribute('data-key') || '', issue: document.querySelector('[data-test=issues-detail-key]')?.textContent.trim() || '',
  }
})
/** press each key inside an open pop-up: the focus and the list's cursor must stay */
async function staysIn(p, sel, keys) {
  await p.focus(sel)
  const from = await place(p)
  for (const key of keys) {
    await p.keyboard.press(key)
    const to = await place(p)
    if (JSON.stringify(to) !== JSON.stringify(from)) return { stays: false, key, from, to }
  }
  return { stays: from.on !== 'BODY', from }
}
const WALK = ['ArrowDown', 'j', 'ArrowUp', 'k', 'ArrowRight', 'ArrowLeft']
const pressed = (r) => r.focused && r.done && !r.issueOpen
/** back to the plain list, whatever the last step left open */
async function reset(p) {
  for (let i = 0; i < 6; i++) {
    if (!(await shown(p, DETAIL)) && !(await shown(p, MENU)) && !(await shown(p, t('issues-newrow')))) return
    await p.keyboard.press('Escape')
    await p.waitForFunction((a, b, c) => [a, b, c].every((s) => !document.querySelector(s)), { timeout: 1000 }, DETAIL, MENU, t('issues-newrow')).catch(() => {})
  }
}

async function desktop(browser) {
  const p = watchPage(await browser.newPage(), 'issues-enter-on-buttons 1440')
  await openIssues(p, { width: 1440, height: 900 })
  await newRow(p, 'Enter case one')
  const key = await newRow(p, 'Enter case two')
  await clearCell(p)

  /* ---- the toolbar ---- */
  const unread = await enterOn(p, t('issues-filter-unread'), (s) => document.querySelector(s)?.getAttribute('aria-pressed') === 'true', t('issues-filter-unread'))
  ok('1 1440: Enter on the Unread filter presses it, no issue opens', pressed(unread), unread)
  await reset(p)
  if (unread.done) await p.click(t('issues-filter-unread'))
  await clearCell(p)
  const add = await enterOn(p, t('issues-new'), isShown, t('issues-newrow'))
  ok('2 1440: Enter on New issue starts a new row, no issue opens', pressed(add), add)
  await reset(p)

  /* ---- a button inside a row ---- */
  await clearCell(p)
  const st = await enterOn(p, `${row(key)} ${t('issues-row-status')}`, menuIs, MENU, 'status')
  ok("3 1440: Enter on a row's status button opens its menu, no issue opens", pressed(st), st)
  await reset(p)

  /* ---- the bulk bar ---- */
  await clearCell(p)
  await p.click(`${row(key)} input.issues-check`)
  await p.waitForSelector(BAR, { visible: true, timeout: 10000 })
  for (const id of ['status', 'assign', 'review']) {
    const r = await enterOn(p, t(`issues-bulk-${id}`), menuIs, MENU, id)
    ok(`4 1440: Enter on the bulk bar's ${id} button opens its menu, no issue opens`, pressed(r), r)
    await reset(p)
  }
  /* the row's own box keeps the list's Enter */
  const box = await enterOn(p, `${row(key)} input.issues-check`, isShown, DETAIL)
  ok("5 1440: Enter on a row's check box opens the issue, as before", box.focused && box.done, box)
  await reset(p)
  const clear = await enterOn(p, t('issues-bulk-clear'), isGone, BAR)
  ok("6 1440: Enter on the bulk bar's Clear clears the selection, no issue opens", pressed(clear), clear)
  await reset(p)
  /* a cell of the cursor is on: Enter on a button must not edit that cell */
  await p.evaluate(() => document.activeElement?.blur())
  await p.keyboard.press('ArrowRight')
  await p.waitForSelector('[data-cell-on]', { timeout: 3000 })
  const cell = await enterOn(p, `${row(key)} ${t('issues-row-assignee')}`, menuIs, MENU, 'assign')
  ok("6b 1440: with the cell cursor on the key, Enter on the assignee button opens the assignee menu", pressed(cell), cell)
  await reset(p)

  /* ---- the list's own Enter, unchanged ---- */
  await openIssues(p, { width: 1440, height: 900 })
  await newRow(p, 'Enter case three')
  const k2 = await newRow(p, 'Enter case four')
  await clearCell(p)
  await p.keyboard.press('j')
  await p.keyboard.press('Enter')
  ok('7 1440: J, then Enter on the list opens the issue, as before', await p.waitForFunction(isShown, { timeout: 3000 }, DETAIL).then(() => true, () => false))
  await reset(p)
  /* a pressed button keeps the focus; J, J moves on to the rows (Unread on and
     off again, so the list is whole) */
  await clearCell(p)
  await p.click(t('issues-filter-unread'))
  await p.click(t('issues-filter-unread'))
  await p.waitForFunction(() => document.querySelectorAll('[data-test=issues-row]').length >= 2, { timeout: 3000 })
  const onButton = await focusedTest(p)
  const walk = []
  for (let i = 0; i < 2; i++) {
    const from = await cursor(p)
    await p.keyboard.press('j')
    await p.waitForFunction((k) => { const on = document.querySelector('[data-test=issues-row][data-selected=true]')?.getAttribute('data-key'); return on && on !== k }, { timeout: 3000 }, from)
    walk.push(await cursor(p))
  }
  const at = walk[1]
  await p.keyboard.press('Enter')
  const opened = await p.waitForFunction((k) => document.querySelector('[data-test=issues-detail]')?.closest('[aria-modal=true]')?.querySelector('h1, h2, h3')?.textContent.trim() === k, { timeout: 3000 }, at).then(() => true, () => false)
  ok('7b 1440: a click on Unread, J, J, then Enter opens the row J moved to, as before', onButton === 'issues-filter-unread' && opened, { onButton, walk, opened })
  await reset(p)
  /* J, then Tab on to a button: the button has it. Tab goes on from the row J
     moved to, so the first buttons are that row's own */
  await p.focus(`${t('issues-views')} button:last-of-type`)
  await p.keyboard.press('j')
  await place(p)
  for (let i = 0; i < 10 && (await focusedTest(p)) !== 'issues-row-status'; i++) await p.keyboard.press('Tab')
  const tabbed = await p.evaluate(() => [document.activeElement?.getAttribute('data-test'), document.activeElement?.closest('[data-test=issues-row]')?.getAttribute('data-key')])
  const atRow = await cursor(p)
  await p.keyboard.press('Enter')
  const took = await p.waitForFunction(menuIs, { timeout: 3000 }, MENU, 'status').then(() => true, () => false)
  const issueOpen = await shown(p, DETAIL)
  ok("7c 1440: J, Tab to the row's status button, then Enter opens its menu, no issue opens", tabbed[0] === 'issues-row-status' && tabbed[1] === atRow && took && !issueOpen, { tabbed, atRow, took, issueOpen })
  await reset(p)
  const onRow = await enterOn(p, row(k2), isShown, DETAIL)
  ok('8 1440: Enter on a row opens the issue, as before', onRow.focused && onRow.done, onRow)
  await reset(p)
  await p.evaluate(() => document.activeElement?.blur())
  for (let i = 0; i < 2; i++) {
    await p.keyboard.press('ArrowRight')
    await p.waitForFunction((want) => document.activeElement?.getAttribute('data-col') === want, { timeout: 3000 }, ['key', 'title'][i])
  }
  await p.keyboard.press('Enter')
  const edit = await p.waitForFunction(isShown, { timeout: 3000 }, t('issues-row-title-input')).then(() => true, () => false)
  ok('9 1440: Enter on the title cell edits it, as before', edit && !(await shown(p, DETAIL)))
  await p.close()
}

const addDays = (date, n) => new Date(Date.parse(date + 'T00:00:00Z') + n * 86400000).toISOString().slice(0, 10)
/** the pop-ups over the list keep the walk keys; with none open J focuses the row */
async function walkKeys(browser) {
  const p = watchPage(await browser.newPage(), 'issues-enter-on-buttons walk 1440')
  await openIssues(p, { width: 1440, height: 900 })
  await newRow(p, 'Walk case one')
  await newRow(p, 'Walk case two')
  await clearCell(p)
  for (const key of ['j', 'ArrowDown', 'k', 'ArrowUp']) {
    await p.focus(t('issues-filter-unread'))
    await p.keyboard.press(key)
    const at = await place(p)
    ok(`13 1440: ${key} from a button with no cell on puts the focus on the row it moves to`, at.on === 'issues-row' && Boolean(at.key) && at.key === at.cursor, at)
  }
  const walked = await cursor(p)
  await p.keyboard.press('Enter')
  const opened = await p.waitForFunction(isShown, { timeout: 3000 }, DETAIL).then(() => true, () => false)
  const openedKey = await p.evaluate(() => document.querySelector('[data-test=issues-detail]')?.closest('[aria-modal=true]')?.querySelector('h1, h2, h3')?.textContent.trim())
  ok('13b 1440: Enter then opens that row', opened && openedKey === walked, { walked, openedKey })
  await reset(p)

  /* the Status filter's list */
  await clearCell(p)
  await p.click(t('issues-filter-status-btn'))
  await p.waitForSelector(t('issues-filter-status-opt'), { visible: true, timeout: 3000 })
  const st = await staysIn(p, t('issues-filter-status-opt'), WALK)
  ok('14 1440: J / K and the arrows in the open Status filter keep the focus in it', st.stays && (await shown(p, t('issues-filter-status-opt'))), st)
  await p.keyboard.press('Escape')
  await p.waitForFunction(isGone, { timeout: 3000 }, t('issues-filter-status-opt'))

  /* the date picker of a row's deadline cell, where the cell cursor is on */
  const first = await p.$eval(t('issues-row'), (el) => el.getAttribute('data-key'))
  await p.click(`${row(first)} ${t('issues-row-deadline')}`)
  await p.waitForSelector(t('issues-row-deadline-input-open'), { visible: true, timeout: 3000 })
  await p.click(t('issues-row-deadline-input-open'))
  await p.waitForFunction(() => document.activeElement?.matches('[data-test=deadline-picker-day]'), { timeout: 3000 })
  const from = await place(p)
  const steps = []
  let want = from.date
  for (const [key, n] of [['ArrowDown', 7], ['ArrowRight', 1], ['ArrowUp', -7], ['ArrowLeft', -1], ['j', 0], ['k', 0]]) {
    want = addDays(want, n)
    await p.keyboard.press(key)
    const to = await place(p)
    steps.push({ key, want, on: to.on, date: to.date, ok: to.date === want && to.cursor === from.cursor })
  }
  ok("15 1440: the arrows in a row's open date picker move its day, J / K and they never leave it", steps.every((s) => s.ok), { from, steps })
  await p.close()
}

async function phone(browser) {
  const p = watchPage(await browser.newPage(), 'issues-enter-on-buttons 390')
  await openIssues(p, { width: 390, height: 844 })
  await p.click(t('issues-new'))
  await p.waitForSelector(t('issues-detail-title'), { visible: true, timeout: 5000 })
  await p.type('[data-test=issues-new-attr_context]', 'why')
  await p.type(t('issues-detail-title'), 'Enter case phone')
  await p.click(t('issues-create'))
  await p.waitForFunction(() => /^SPL-\d+$/.test(document.querySelector('[data-test=issues-detail-key]')?.textContent.trim() || ''), { timeout: 5000 })
  const st = await enterOn(p, t('issues-status'), menuIs, MENU, 'status')
  ok('10 390: Enter on the Status button of an open issue opens its menu', st.focused && st.done, st)
  if (st.done) {
    await p.keyboard.press('Escape')
    await p.waitForFunction(isGone, { timeout: 3000 }, MENU)
  }
  const back = await enterOn(p, t('issues-detail-back'), isGone, DETAIL)
  ok('11 390: Enter on Back of an open issue goes back to the list', pressed(back), back)
  if (!back.done) await p.click(t('issues-detail-back'))
  const filters = await enterOn(p, t('issues-filters-open'), isShown, t('issues-filter-sheet'))
  ok('12 390: Enter on Filters opens the filters, no issue opens', pressed(filters), filters)
  const fs = await staysIn(p, t('issues-filter-status-m-opt'), WALK)
  ok('16 390: J / K and the arrows in the filter sheet keep the focus in it', fs.stays, fs)
  await p.click(t('issues-filter-sheet-done'))
  await p.waitForFunction(isGone, { timeout: 3000 }, t('issues-filter-sheet'))
  /* by key: ArrowDown scrolled the sheet, so the top bar may still be sliding
     back over the button a click would aim at */
  await enterOn(p, t('issues-sort-open'), isShown, t('issues-sort-opt'))
  const ss = await staysIn(p, t('issues-sort-opt'), WALK)
  ok('17 390: J / K and the arrows in the sort sheet keep the focus in it', ss.stays, ss)
  await p.keyboard.press('Escape')
  await p.waitForFunction(isGone, { timeout: 3000 }, t('issues-sort-sheet'))
  await p.focus(t('issues-filters-open'))
  await p.keyboard.press('j')
  const card = await place(p)
  ok('18 390: J from a button puts the focus on the card it moves to', card.on === 'issues-card' && card.key === card.cursor, card)
  await p.keyboard.press('Enter')
  const open = await p.waitForFunction((k) => document.querySelector('[data-test=issues-detail-key]')?.textContent.trim() === k, { timeout: 3000 }, card.cursor).then(() => true, () => false)
  ok('18b 390: Enter then opens that card', open)
  if (open) {
    const ds = await staysIn(p, t('issues-status'), WALK)
    ok('19 390: J / K and the arrows in an open issue keep the focus and the issue', ds.stays, ds)
  }
  await p.close()
}

const browser = await puppeteer.launch({
  executablePath: process.env.CHROME_PATH || '/usr/bin/google-chrome',
  headless: true,
  defaultViewport: null,
  args: CHROME_LAUNCH_ARGS,
})
try {
  await desktop(browser)
  await walkKeys(browser)
  await phone(browser)
} finally {
  await browser.close()
  await server.stop()
}
const failed = results.filter((r) => !r.ok)
console.log(`\nissues-enter-on-buttons: ${results.length - failed.length}/${results.length} passed`)
process.exit(failed.length ? 1 : 0)
