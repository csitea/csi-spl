// SPL-8734 (owner HUM-10, t1 a2e64d82 msg 8b531f7e): "The users should be
// able to create a personalized view here ... by being able to drag the ordre
// of the columns and each time after the dragging when the user accesses it
// the last order whould be the current one". In a real browser, mock tenant:
//   O0  control: the sheet's own order, Key first; no "Reset column order"
//   O1  dragging the Status header onto Reviewer puts Status before it, in
//       the names row, the filter row and every issue row; the drag never sorts
//   O2  By status keeps the same order
//   O3  a reload keeps the order (signed out: per browser)
//   O4  keyboard: Alt+Shift+ArrowLeft on the focused header moves it one
//       place left, keeps the focus and leaves its width alone (both
//       arrows); on Key, which never moves, it does nothing at all;
//       Alt+ArrowLeft alone still resizes
//   O5  Key never moves: a drag of a column before Key lands after it
//   O6  "Reset column order" brings the sheet's order back and goes away
//   O7  signed in, the order is the person's: the issues_col_order claim
//       orders the sheet, one drag sends ONE PUT {"issues_col_order": [...]},
//       the per-browser store is left alone
//
//   pnpm run test:e2e issues-col-order
//   BASE_URL=<generated bundle> pnpm run test:e2e issues-col-order
import { createRequire } from 'node:module'
import { pathToFileURL } from 'node:url'
import { startServer } from './lib/server.mjs'
import { CHROME_LAUNCH_ARGS } from './lib/viewport.mjs'

const NAV_TIMEOUT = Number(process.env.NAV_TIMEOUT ?? 60000)
const DEFAULT = ['key', 'title', 'status', 'priority', 'level', 'assignee', 'reviewer', 'label', 'deadline', 'updated']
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
        defaultViewport: { width: 1600, height: 900 },
        args: CHROME_LAUNCH_ARGS,
      })
    } catch { /* next */ }
  }
  throw new Error('puppeteer-core not resolvable: set PUPPETEER_CORE')
}

const sleep = (ms) => new Promise((r) => setTimeout(r, ms))
/* the drawn order of the names row, the filter row and the first issue row */
const orders = (p) => p.evaluate(() => {
  const cols = (sel) => [...document.querySelectorAll(sel)].map((el) => el.getAttribute('data-col')).filter(Boolean)
  const row = document.querySelector('[data-test=issues-row]')
  return {
    names: cols('[data-test=issues-table] .issues-names > th'),
    filters: cols('[data-test=issues-table] .issues-frow > th'),
    row: row ? [...row.children].map((el) => el.getAttribute('data-col')).filter((c) => c && c !== 'actions') : [],
    rows: [...document.querySelectorAll('[data-test=issues-row]')].map((r) => [...r.children].map((el) => el.getAttribute('data-col')).filter((c) => c && c !== 'actions').join()),
    sorted: [...document.querySelectorAll('.issues-names th[aria-sort]')].map((th) => th.getAttribute('aria-sort')).filter((s) => s !== 'none'),
    reset: Boolean(document.querySelector('[data-test=issues-col-order-reset]')),
  }
})
const same = (o, want) => [o.names, o.filters, o.row].every((x) => x.join() === want.join()) && o.rows.every((r) => r === want.join())

/* press a header on its own padding (not the sort button, not the grip) and drop it at the middle of `onto`'s leading edge */
async function dragHeader(p, col, onto) {
  const pt = await p.evaluate((col, onto) => {
    const th = document.querySelector(`.issues-names th[data-col="${col}"]`).getBoundingClientRect()
    const to = document.querySelector(`.issues-names th[data-col="${onto}"]`).getBoundingClientRect()
    return { x: th.left + 3, y: th.top + th.height / 2, tx: to.left + 4, ty: to.top + to.height / 2 }
  }, col, onto)
  await p.mouse.move(pt.x, pt.y)
  await p.mouse.down()
  for (let i = 1; i <= 8; i++) await p.mouse.move(pt.x + ((pt.tx - pt.x) * i) / 8, pt.y)
  const mid = await p.evaluate(() => ({
    moving: document.querySelector('.issues-names th[data-col-moving="true"]')?.getAttribute('data-col') || '',
    drop: document.querySelector('.issues-names th[data-col-drop]')?.getAttribute('data-col') || '',
  }))
  await p.mouse.up()
  await sleep(200)
  return mid
}

/* the mock keeps no issue across a reload: two rows to look at */
async function addRows(p) {
  for (const title of ['Column order one', 'Column order two']) {
    await p.click('[data-test=issues-new]')
    await p.waitForSelector('[data-test=issues-newrow-title]', { visible: true, timeout: 5000 })
    await p.type('[data-test=issues-new-attr_context]', 'why')
    await p.type('[data-test=issues-newrow-title]', title)
    await p.keyboard.press('Enter')
    await p.waitForFunction((want) => [...document.querySelectorAll('[data-test=issues-row] .issues-title')].some((x) => x.textContent.trim() === want), { timeout: 5000 }, title)
  }
}

const server = await startServer()
const browser = await launch()
try {
  const p = await browser.newPage()
  const errors = []
  p.on('pageerror', (e) => errors.push(String(e && e.message)))
  await p.goto(server.base + '/issues', { waitUntil: 'networkidle2', timeout: NAV_TIMEOUT })
  await p.waitForSelector('[data-test=issues-table]', { visible: true, timeout: NAV_TIMEOUT })
  await p.evaluate(() => { try { localStorage.removeItem('spool.issues.colorder') } catch { /* none */ } })
  await p.reload({ waitUntil: 'networkidle2', timeout: NAV_TIMEOUT })
  await p.waitForSelector('[data-test=issues-table]', { visible: true, timeout: NAV_TIMEOUT })
  await addRows(p)

  /* O0 */
  const o0 = await orders(p)
  ok('O0 control: the sheet\'s own order in every row, Key first, no reset button', same(o0, DEFAULT) && !o0.reset && o0.rows.length >= 2, o0)

  /* O1 */
  const mid = await dragHeader(p, 'status', 'reviewer')
  const want1 = ['key', 'title', 'priority', 'level', 'assignee', 'status', 'reviewer', 'label', 'deadline', 'updated']
  const o1 = await orders(p)
  ok('O1 while dragging, Status is marked moving and Reviewer marks the drop', mid.moving === 'status' && mid.drop === 'reviewer', mid)
  ok('O1 dropped on Reviewer, Status sits before it in the names, filter and every issue row; nothing sorted',
    same(o1, want1) && o1.sorted.join() === o0.sorted.join() && o1.reset, o1)

  /* O2 */
  await p.click('[data-test=issues-view][data-value="status"]')
  await p.waitForSelector('[data-test=issues-group-h]', { visible: true, timeout: 5000 })
  const o2 = await orders(p)
  ok('O2 By status keeps the order', same(o2, want1), o2)
  await p.click('[data-test=issues-view][data-value="list"]')
  await sleep(200)

  /* O3 */
  await p.reload({ waitUntil: 'networkidle2', timeout: NAV_TIMEOUT })
  await p.waitForSelector('[data-test=issues-table]', { visible: true, timeout: NAV_TIMEOUT })
  await addRows(p)
  const o3 = await orders(p)
  ok('O3 a reload keeps the order', same(o3, want1), { o3, stored: await p.evaluate(() => localStorage.getItem('spool.issues.colorder')) })

  /* O4 */
  const width4 = (col = 'status') => p.evaluate((c) => ({
    px: Math.round(document.querySelector(`.issues-names th[data-col="${c}"]`).getBoundingClientRect().width),
    resized: document.querySelector(`[data-test="issues-col-grip-${c}"]`).getAttribute('data-resized') === 'true',
  }), col)
  const wBefore = await width4()
  await p.focus('[data-test="issues-sort-status"]')
  await p.keyboard.down('Alt')
  await p.keyboard.down('Shift')
  await p.keyboard.press('ArrowLeft')
  await p.keyboard.up('Shift')
  await p.keyboard.up('Alt')
  await sleep(150)
  const want4 = ['key', 'title', 'priority', 'level', 'status', 'assignee', 'reviewer', 'label', 'deadline', 'updated']
  const o4 = await orders(p)
  const focus4 = await p.evaluate(() => document.activeElement?.getAttribute('data-test'))
  ok('O4 Alt+Shift+ArrowLeft moves Status one place left; the focus stays on it', same(o4, want4) && focus4 === 'issues-sort-status', { o4: o4.names, focus4 })
  const wLeft = await width4()
  await p.keyboard.down('Alt')
  await p.keyboard.down('Shift')
  await p.keyboard.press('ArrowRight')
  const wRight = await width4()
  const o4r = await orders(p)
  await p.keyboard.press('ArrowLeft')
  await p.keyboard.up('Shift')
  await p.keyboard.up('Alt')
  await sleep(150)
  ok('O4 Alt+Shift+ArrowLeft and ArrowRight only move: Status keeps its width, no width is set',
    same(o4r, want1) && same(await orders(p), want4) && [wBefore, wLeft, wRight].every((w) => w.px === wBefore.px && !w.resized), { wBefore, wLeft, wRight })
  const k0 = await width4('key')
  await p.focus('[data-test="issues-sort-key"]')
  await p.keyboard.down('Alt')
  await p.keyboard.down('Shift')
  await p.keyboard.press('ArrowRight')
  await p.keyboard.up('Shift')
  await p.keyboard.up('Alt')
  await sleep(150)
  const k1 = await width4('key')
  ok('O4 Alt+Shift+ArrowRight on Key neither moves nor resizes it', same(await orders(p), want4) && k1.px === k0.px && !k1.resized, { k0, k1 })
  await p.focus('[data-test="issues-sort-status"]')
  const w0 = await p.$eval('.issues-names th[data-col="status"]', (th) => Math.round(th.getBoundingClientRect().width))
  await p.keyboard.down('Alt')
  await p.keyboard.press('ArrowLeft')
  await p.keyboard.up('Alt')
  await sleep(150)
  const w1 = await p.$eval('.issues-names th[data-col="status"]', (th) => Math.round(th.getBoundingClientRect().width))
  const o4b = await orders(p)
  ok('O4 Alt+ArrowLeft alone still resizes (-16 px) and moves nothing', same(o4b, want4) && w1 === w0 - 16, { w0, w1 })
  await p.focus('[data-test="issues-col-grip-status"]')
  await p.keyboard.press('Delete')

  /* O5 */
  await dragHeader(p, 'updated', 'key')
  const o5 = await orders(p)
  ok('O5 Key never moves: Updated dropped on Key lands right after it', o5.names[0] === 'key' && o5.names[1] === 'updated' && same(o5, o5.names), o5.names)

  /* O6 */
  await p.click('[data-test=issues-col-order-reset]')
  await sleep(200)
  const o6 = await orders(p)
  ok('O6 Reset column order brings the sheet\'s order back and goes away', same(o6, DEFAULT) && !o6.reset,
    { o6: o6.names, reset: o6.reset, stored: await p.evaluate(() => localStorage.getItem('spool.issues.colorder')) })

  /* O7: signed in, the claim is the source and a drag is one PUT */
  const puts = []
  await p.setRequestInterception(true)
  p.on('request', (req) => {
    if (req.method() === 'PUT' && req.url().includes('/preferences')) {
      puts.push(JSON.parse(req.postData() || '{}'))
      return req.respond({ status: 200, contentType: 'application/json', headers: { 'access-control-allow-origin': new URL(server.base).origin, 'access-control-allow-credentials': 'true' }, body: req.postData() || '{}' })
    }
    return req.continue()
  })
  const stored0 = await p.evaluate(() => localStorage.getItem('spool.issues.colorder'))
  await p.evaluate(() => {
    const s = document.querySelector('#__nuxt').__vue_app__.config.globalProperties.$pinia._s.get('session')
    s.adopt({ hum: 'HUM-1', email: 'member@example.com', name: 'FirstName LastName', t: 't1', issues_col_order: ['updated', 'title'] })
  })
  await sleep(300)
  const c0 = await orders(p)
  await dragHeader(p, 'title', 'updated')
  await sleep(300)
  const c1 = await orders(p)
  const claim = await p.evaluate(() => {
    const s = document.querySelector('#__nuxt').__vue_app__.config.globalProperties.$pinia._s.get('session')
    return { state: s.state, order: JSON.parse(JSON.stringify(s.claims?.issues_col_order ?? null)) }
  })
  const want7 = ['key', 'title', 'updated', 'status', 'priority', 'level', 'assignee', 'reviewer', 'label', 'deadline']
  ok('O7 signed in, the issues_col_order claim orders the sheet; a drag is ONE PUT of issues_col_order, the claim follows, localStorage untouched',
    c0.names.join() === ['key', 'updated', 'title', 'status', 'priority', 'level', 'assignee', 'reviewer', 'label', 'deadline'].join() &&
    same(c1, want7) && puts.length === 1 && Object.keys(puts[0]).join() === 'issues_col_order' && ['key', ...puts[0].issues_col_order].join() === want7.join() &&
    claim.state === 'in' && ['key', ...(claim.order || [])].join() === want7.join() &&
    (await p.evaluate(() => localStorage.getItem('spool.issues.colorder'))) === stored0,
  { c0: c0.names, c1: c1.names, puts, claim })

  ok('no page errors', errors.length === 0, errors)
} catch (e) {
  ok('harness', false, String(e && e.stack || e))
} finally {
  await browser.close()
  await server.stop?.()
}
const failed = results.filter((r) => !r.ok).length
console.log(`\nissues-col-order: ${results.length - failed}/${results.length} passed`)
process.exit(failed ? 1 : 0)
