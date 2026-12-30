// SPL-9423 (owner HUM-10, t1 c9da6a6a, msgs 00a436cb + 86d2312b: "it should
// be possible to multipe-set not only assigned but also the reviewer in this
// view" / "as well as deadline as well as all of the single settable
// attribute values which can be set per issue") in a real browser on the
// mock tenant.
//
// 1440: three rows checked, the bulk bar sets the reviewer, the priority and
// the deadline on all three, read back from the rows; No deadline clears it
// on all; a bulk Level that one row cannot take names that row as not
// changed and changes the others only as the single-row editor would.
// 390: the bar with its More stays one 44 px row, More opens inside the
// screen. Light and dark captures under SHOT_DIR.
// 10 (1440 and 390), takeover r1 W1: More by keyboard alone; the list keys do
// nothing behind it. 11 (1440 and 390), W2: a typed deadline, then one click on Set.
//
//   pnpm run test:e2e issues-bulk-fields
//   BASE_URL=<generated bundle> pnpm run test:e2e issues-bulk-fields
//   SHOT_DIR=<dir> ...   keep the captures
import { mkdirSync } from 'node:fs'
import { join } from 'node:path'
import { createRequire } from 'node:module'
import { pathToFileURL } from 'node:url'
import { startServer } from './lib/server.mjs'
import { CHROME_LAUNCH_ARGS, applyViewport, setPageViewport } from './lib/viewport.mjs'
import { printPageLog, retryOnNetworkChanged, watchPage } from './lib/page-log.mjs'

const NAV_TIMEOUT = Number(process.env.NAV_TIMEOUT ?? 60000)

const results = []
const ok = (name, pass, ev) => {
  results.push({ name, ok: pass })
  console.log(`  ${pass ? 'OK  ' : 'FAIL'} ${name}${ev === undefined ? '' : ' ' + JSON.stringify(ev)}`)
  if (!pass) printPageLog(name)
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
    } catch { /* next */ }
  }
  throw new Error('puppeteer-core not resolvable: set PUPPETEER_CORE')
}

async function openIssues(p, vp) {
  await retryOnNetworkChanged(`/issues at ${vp.width} px`, async () => {
    await setPageViewport(p, vp)
    await p.goto(server.base + '/issues?view=list', { waitUntil: 'networkidle2', timeout: NAV_TIMEOUT })
    await applyViewport(p, vp)
    await p.waitForSelector('[data-test=issues-page]', { visible: true, timeout: NAV_TIMEOUT })
  })
  await p.evaluate(() => document.getElementById('nuxt-devtools-container')?.remove())
}

async function shot(p, name) {
  if (!process.env.SHOT_DIR) return
  mkdirSync(process.env.SHOT_DIR, { recursive: true })
  await p.screenshot({ path: join(process.env.SHOT_DIR, `issues-bulk-fields-${name}.png`) })
}

const settle = () => new Promise((r) => setTimeout(r, 300))
const row = (k) => `[data-test=issues-row][data-key="${k}"]`

async function createRow(p, title) {
  await p.click('[data-test=issues-new]')
  await p.waitForSelector('[data-test=issues-newrow-title]', { visible: true, timeout: 5000 })
  await p.type('[data-test=issues-new-attr_context]', 'why')
  await p.type('[data-test=issues-newrow-title]', title)
  await p.keyboard.press('Enter')
  return p.waitForFunction((want) => {
    const r = [...document.querySelectorAll('[data-test=issues-row]')].find((x) => x.querySelector('.issues-title')?.textContent.trim() === want)
    return !document.querySelector('[data-test=issues-newrow]') && r ? r.getAttribute('data-key') : false
  }, { timeout: 5000 }, title).then((h) => h.jsonValue())
}

async function check(p, keys) {
  for (const k of keys) {
    await p.hover(row(k))
    await p.click(`${row(k)} [data-test=issues-row-check]`)
  }
  await p.waitForSelector('[data-test=issues-bulk-bar]', { visible: true, timeout: 10000 })
}

/* the bulk result line, once the run is over */
const result = (p) => p.waitForFunction(() => {
  const r = document.querySelector('[data-test=issues-bulk-bar] [data-test=issues-bulk-result]')
  return !document.querySelector('[data-test=issues-bulk-progress]') && r ? { text: r.textContent.replace(/\s+/g, ' ').trim(), failed: r.getAttribute('data-failed') } : false
}, { timeout: 10000 }).then((h) => h.jsonValue()).catch(() => null)

const attrOf = (p, keys, sel, attr) => p.evaluate((ks, s, a) => ks.map((k) => {
  const el = document.querySelector(`[data-test=issues-row][data-key="${k}"] ${s}`)
  return el ? el.getAttribute(a) : null
}), keys, sel, attr)

async function more(p, id) {
  await p.click('[data-test=issues-bulk-more]')
  await p.waitForSelector(`[data-test=issues-bulk-more-menu] [data-test=issues-bulk-${id}]`, { visible: true, timeout: 5000 })
  await p.click(`[data-test=issues-bulk-more-menu] [data-test=issues-bulk-${id}]`)
}

const focusIn = (p) => p.evaluate(() => {
  const el = document.activeElement
  return { id: el?.getAttribute('data-test') || el?.tagName || '', inMenu: Boolean(el?.closest('[role=menu][data-test=issues-bulk-more-menu]')) }
})
/* the focus reaches `id` (true), or never does (false) */
const focused = (p, id) => p.waitForFunction((want) => document.activeElement?.getAttribute('data-test') === want, { timeout: 3000 }, id).then(() => true, () => false)
const gone = (p, sel) => p.waitForFunction((q) => !document.querySelector(q), { timeout: 3000 }, sel).then(() => true, () => false)

/* W1: More by keyboard only. `want` is the number of rows checked. */
async function moreByKeys(p, label, want) {
  const MENU = '[data-test=issues-bulk-more-menu]'
  for (const opener of ['Enter', 'Space']) {
    await p.focus('[data-test=issues-bulk-more]')
    await p.keyboard.press(opener)
    const seen = { open: await p.waitForSelector(MENU, { visible: true, timeout: 3000 }).then(() => true, () => false) }
    seen.first = await focused(p, 'issues-bulk-priority')
    seen.inMenu = (await focusIn(p)).inMenu
    for (const [key, id] of [['ArrowDown', 'deadline'], ['End', 'delete'], ['ArrowDown', 'priority'], ['ArrowUp', 'delete'], ['Home', 'priority']]) {
      await p.keyboard.press(key)
      seen[`${key}>${id}`] = await focused(p, 'issues-bulk-' + id)
    }
    /* the list keys: no picker, no draft, no tick, no issue opened behind the menu */
    for (const key of ['j', 'k', 's', 'p', 'a', 'l', 'x', 'c']) await p.keyboard.press(key)
    seen.behind = await p.evaluate(() => ({
      menu: Boolean(document.querySelector('[data-test=issues-menu]')),
      draft: Boolean(document.querySelector('[data-test=issues-newrow]')),
      dialog: Boolean(document.querySelector('[data-test=issues-detail]')),
      count: document.querySelector('[data-test=issues-bulk-bar]')?.getAttribute('data-count'),
      more: Boolean(document.querySelector('[data-test=issues-bulk-more-menu]')),
    }))
    seen.still = await focused(p, 'issues-bulk-priority')
    await p.keyboard.press('Escape')
    seen.closed = await gone(p, MENU)
    seen.back = await focused(p, 'issues-bulk-more')
    seen.kept = await p.evaluate(() => document.querySelector('[data-test=issues-bulk-bar]')?.getAttribute('data-count'))
    const b = seen.behind
    ok(`10 ${label} ${opener}: More opens with the focus in the menu, the arrows, Home and End move it, the list keys do nothing behind it, Escape gives the focus back`,
      Object.entries(seen).every(([, v]) => v !== false) && !b.menu && !b.draft && !b.dialog && b.more && b.count === String(want) && seen.kept === String(want), seen)
    if (!seen.back) return
  }
  /* a key chooses too: Enter on Priority opens its picker, Esc closes only that */
  await p.keyboard.press('Enter')
  await focused(p, 'issues-bulk-priority')
  await p.keyboard.press('Enter')
  const PICK = '[data-test=issues-menu][data-kind=priority]'
  const chose = { picker: await p.waitForSelector(PICK, { visible: true, timeout: 3000 }).then(() => true, () => false) }
  await p.keyboard.press('Escape')
  chose.closed = await gone(p, PICK)
  chose.kept = await p.evaluate(() => document.querySelector('[data-test=issues-bulk-bar]')?.getAttribute('data-count'))
  ok(`10 ${label} Enter on an entry opens its picker, Escape keeps the selection`, chose.picker && chose.closed && chose.kept === String(want), chose)
  await p.focus('[data-test=issues-bulk-more]')
  /* Tab closes it as every point menu does, the focus on More, and a second
     press on More closes what the first one opened */
  await p.keyboard.press('Enter')
  await focused(p, 'issues-bulk-priority')
  await p.keyboard.press('Tab')
  const tab = { closed: await gone(p, MENU), back: await focused(p, 'issues-bulk-more') }
  await p.click('[data-test=issues-bulk-more]')
  await p.waitForSelector(MENU, { visible: true, timeout: 3000 })
  await p.click('[data-test=issues-bulk-more]')
  tab.toggled = await gone(p, MENU)
  ok(`10 ${label} Tab closes More with the focus on its button; a second click on More closes it`, tab.closed && tab.back && tab.toggled, tab)
}

/* W2: a typed deadline and one click on Set, no Enter and no click elsewhere */
async function typedDeadline(p, label, text) {
  const SET = '[data-test=issues-bulk-deadline-set]'
  const enabled = () => p.$eval(SET, (b) => !b.disabled)
  await more(p, 'deadline')
  await p.waitForSelector('[data-test=issues-bulk-deadline-input]', { visible: true, timeout: 5000 })
  const seen = { empty: await enabled() }
  await p.type('[data-test=issues-bulk-deadline-input]', text)
  seen.typed = await p.waitForFunction((q) => !document.querySelector(q).disabled, { timeout: 3000 }, SET).then(() => true, () => false)
  await p.keyboard.press('Backspace')
  seen.broken = await p.waitForFunction((q) => document.querySelector(q).disabled, { timeout: 3000 }, SET).then(() => false, () => true)
  await p.keyboard.type(text.slice(-1))
  seen.again = await p.waitForFunction((q) => !document.querySelector(q).disabled, { timeout: 3000 }, SET).then(() => true, () => false)
  await p.click(SET)
  seen.result = await result(p)
  ok(`11 ${label}: a typed deadline enables Set at once, an unfinished one does not, and one click on Set sends it`,
    !seen.empty && seen.typed && !seen.broken && seen.again && /^Done: (\d+) of \1\.$/.test(seen.result?.text || ''), seen)
  return seen
}

const localText = (p, vals) => p.evaluate((vs) => vs.map((v) => {
  if (!v) return v
  const d = new Date(v)
  const z = (n) => String(n).padStart(2, '0')
  return `${d.getFullYear()}-${z(d.getMonth() + 1)}-${z(d.getDate())} ${z(d.getHours())}:${z(d.getMinutes())}`
}), vals)

const server = await startServer()
const browser = await launch()
try {
  const p = watchPage(await browser.newPage(), 'issues-bulk-fields')
  const desk = { width: 1440, height: 900 }
  await openIssues(p, desk)
  const keys = []
  for (const t of ['Bulk field one', 'Bulk field two', 'Bulk field three']) keys.push(await createRow(p, t))
  const control = await createRow(p, 'Bulk field control')
  await check(p, keys)

  /* the bar: Status, Assignee and Reviewer shown, the rest behind More */
  const bar = await p.evaluate(() => [...document.querySelectorAll('[data-test=issues-bulk-bar] .issues-bulk__acts > button')].map((b) => b.getAttribute('data-test')))
  ok('1 1440: the bar shows Status, Assignee, Reviewer and More',
    JSON.stringify(bar) === JSON.stringify(['issues-bulk-status', 'issues-bulk-assign', 'issues-bulk-review']) && Boolean(await p.$('[data-test=issues-bulk-more]')), bar)

  /* Reviewer on all three, the control row untouched */
  await p.click('[data-test=issues-bulk-review]')
  await p.waitForSelector('[data-test=issues-menu][data-kind=review] [data-test=issues-menu-option]', { visible: true, timeout: 5000 })
  const reviewer = await p.$$eval('[data-test=issues-menu][data-kind=review] [data-test=issues-menu-option]', (els) => els.map((e) => e.getAttribute('data-value')).find((v) => v))
  await p.click(`[data-test=issues-menu][data-kind=review] [data-value="${reviewer}"]`)
  const r1 = await result(p)
  const rev = await attrOf(p, [...keys, control], '[data-test=issues-row-reviewer]', 'data-reviewer')
  ok('2 1440: Reviewer sets the reviewer on all 3 checked rows, not on the control row',
    Boolean(reviewer) && rev.slice(0, 3).every((v) => v === reviewer) && rev[3] !== reviewer && r1?.text === 'Done: 3 of 3.', { reviewer, rev, r1 })
  await shot(p, '1440-dark-review')

  /* Priority on all three */
  const prio0 = (await attrOf(p, keys, '[data-test=issues-row-priority]', 'data-priority'))[0]
  const want = prio0 === '1' ? '4' : '1'
  await more(p, 'priority')
  await p.waitForSelector(`[data-test=issues-menu][data-kind=priority] [data-value="${want}"]`, { visible: true, timeout: 5000 })
  await p.click(`[data-test=issues-menu][data-kind=priority] [data-value="${want}"]`)
  const r2 = await result(p)
  const pr = await attrOf(p, [...keys, control], '[data-test=issues-row-priority]', 'data-priority')
  ok('3 1440: Priority (behind More) sets the priority on all 3, not on the control row',
    pr.slice(0, 3).every((v) => v === want) && pr[3] !== want && r2?.text === 'Done: 3 of 3.', { want, pr, r2 })

  /* Deadline on all three */
  await more(p, 'deadline')
  await p.waitForSelector('[data-test=issues-menu][data-kind=deadline] [data-test=issues-bulk-deadline-input]', { visible: true, timeout: 5000 })
  await p.type('[data-test=issues-bulk-deadline-input]', '2031-03-04 09:30')
  await p.keyboard.press('Enter')
  await shot(p, '1440-dark-deadline-menu')
  await p.click('[data-test=issues-bulk-deadline-set]')
  const r3 = await result(p)
  const dl = await attrOf(p, [...keys, control], '[data-test=issues-row-deadline] time', 'datetime')
  const local = await localText(p, dl)
  ok('4 1440: Deadline sets the same deadline on all 3, not on the control row',
    local.slice(0, 3).every((v) => v === '2031-03-04 09:30') && local[3] !== '2031-03-04 09:30' && r3?.text === 'Done: 3 of 3.', { dl, local, r3 })

  /* No deadline clears it on all three */
  await more(p, 'deadline')
  await p.waitForSelector('[data-test=issues-bulk-deadline-clear]', { visible: true, timeout: 5000 })
  await p.click('[data-test=issues-bulk-deadline-clear]')
  const r4 = await result(p)
  const dl2 = await attrOf(p, keys, '[data-test=issues-row-deadline] time', 'datetime')
  ok('5 1440: No deadline clears the deadline on all 3', dl2.every((v) => v === null) && r4?.text === 'Done: 3 of 3.', { dl2, r4 })

  /* takeover r1: W1 by keyboard only, W2 typed then Set */
  await moreByKeys(p, '1440', 3)
  await typedDeadline(p, '1440', '2032-05-06 07:45')
  const dl3 = await localText(p, await attrOf(p, [...keys, control], '[data-test=issues-row-deadline] time', 'datetime'))
  ok('11 1440: the rows hold the typed deadline, not the control row', dl3.slice(0, 3).every((v) => v === '2032-05-06 07:45') && dl3[3] !== '2032-05-06 07:45', dl3)

  /* Level offers what needs no parent picked per row (3 needs a level-2
     parent for each); the menu closes with Escape, nothing changed */
  await more(p, 'level')
  await p.waitForSelector('[data-test=issues-menu][data-kind=level] [data-test=issues-menu-option]', { visible: true, timeout: 5000 })
  const lvlOpts = await p.$$eval('[data-test=issues-menu][data-kind=level] [data-test=issues-menu-option]', (els) => els.map((e) => e.getAttribute('data-value')))
  ok('6 1440: a bulk Level offers 1 and 2 only', JSON.stringify(lvlOpts) === '["1","2"]', lvlOpts)
  await p.keyboard.press('Escape')
  await p.waitForFunction(() => !document.querySelector('[data-test=issues-menu]'), { timeout: 5000 }).catch(() => null)

  /* a row that refuses is named: an archived row (the epic's view lists it
     in its Archived group) takes no priority; the live row does */
  await p.click('[data-test=issues-bulk-clear]')
  await check(p, [keys[2]])
  await more(p, 'archive')
  await p.waitForSelector('[data-testid=issues-bulk-confirm-confirm]', { visible: true, timeout: 5000 })
  await p.click('[data-testid=issues-bulk-confirm-confirm]')
  await p.waitForFunction((k) => !document.querySelector(`[data-test=issues-row][data-key="${k}"]`), { timeout: 10000 }, keys[2]).catch(() => null)
  await p.click('[data-testid=sidebar-epic]')
  await p.waitForSelector(`${row(keys[2])} [data-test=issues-row-status][data-status=archived]`, { visible: true, timeout: 10000 }).catch(() => null)
  await check(p, [keys[0], keys[2]])
  await more(p, 'priority')
  await p.waitForSelector('[data-test=issues-menu][data-kind=priority] [data-value="3"]', { visible: true, timeout: 5000 })
  await p.click('[data-test=issues-menu][data-kind=priority] [data-value="3"]')
  const r6 = await result(p)
  const pr2 = await attrOf(p, [keys[0], keys[2]], '[data-test=issues-row-priority]', 'data-priority')
  ok('7 1440: the archived row is named as not changed and keeps its priority; the live row takes it',
    r6?.failed === keys[2] && r6.text === `Done: 1 of 2. Not changed (1): ${keys[2]}` && pr2[0] === '3' && pr2[1] === want, { r6, pr2, want })
  await shot(p, '1440-dark-refused')
  await p.evaluate(() => document.documentElement.setAttribute('data-theme', 'light'))
  await settle()
  await shot(p, '1440-light-bar')
  await p.click('[data-test=issues-bulk-more]')
  await settle()
  await shot(p, '1440-light-more')
  await p.keyboard.press('Escape')
  await p.waitForFunction(() => !document.querySelector('[data-test=issues-bulk-more-menu]'), { timeout: 5000 })

  /* ---- 390: the phone bar with More, one 44 px row ---- */
  /* a phone layout reads a fresh mock tenant */
  await p.click('[data-test=issues-bulk-clear]')
  const phone = { width: 390, height: 844 }
  await setPageViewport(p, phone)
  await applyViewport(p, phone)
  await p.waitForSelector('[data-test=issues-cards]', { visible: true, timeout: 10000 })
  /* the phone list reads the mock tenant afresh: two cards the phone way */
  for (const title of ['Bulk phone card one', 'Bulk phone card two']) {
    await p.click('[data-test=issues-new]')
    await p.waitForSelector('[data-test=issues-detail-title]', { visible: true, timeout: 5000 })
    await p.type('[data-test=issues-new-attr_context]', 'why')
    await p.type('[data-test=issues-detail-title]', title)
    await p.click('[data-test=issues-create]')
    await p.waitForFunction(() => /^SPL-\d+$/.test(document.querySelector('[data-test=issues-detail-key]')?.textContent.trim() || ''), { timeout: 5000 })
    await p.click('[data-test=issues-detail-back]')
    await p.waitForSelector('[data-test=issues-card]', { visible: true, timeout: 10000 })
  }
  for (const theme of ['dark', 'light']) {
    await p.evaluate((t) => document.documentElement.setAttribute('data-theme', t), theme)
    /* the card menu's Select starts the select phase (SPL-6646) */
    await p.click('[data-test=issues-card]', { button: 'right' })
    await p.waitForSelector('[data-test=issues-ctxmenu-select]', { visible: true, timeout: 5000 })
    await p.click('[data-test=issues-ctxmenu-select]')
    await p.waitForSelector('[data-test=issues-bulk-bar]', { visible: true, timeout: 10000 })
    await settle()
    const geo = await p.evaluate(() => {
      const barEl = document.querySelector('[data-test=issues-bulk-bar]')
      const r = barEl.getBoundingClientRect()
      const btns = [...barEl.querySelectorAll(':scope > button, :scope > input, .issues-bulk__acts > button, .issues-bulk__more > button')]
      const tops = new Set(btns.map((b) => { const x = b.getBoundingClientRect(); return Math.round(x.top + x.height / 2) }))
      const vw = document.documentElement.clientWidth
      return { h: Math.round(r.height), rows: tops.size, n: btns.length, inside: btns.every((b) => { const x = b.getBoundingClientRect(); return x.left >= 0 && x.right <= vw + 1 && x.width >= 43 && x.height >= 43 }), xscroll: document.documentElement.scrollWidth - vw }
    })
    ok(`8 390 ${theme}: the bar with More is one 44 px row, every control a 44 px target inside the screen`,
      geo.h === 44 && geo.rows === 1 && geo.inside && geo.xscroll <= 0, geo)
    await shot(p, `390-${theme}-bar`)
    await p.click('[data-test=issues-bulk-more]')
    await p.waitForSelector('[data-test=issues-bulk-more-menu]', { visible: true, timeout: 5000 })
    const menu = await p.evaluate(() => {
      const m = document.querySelector('[data-test=issues-bulk-more-menu]').getBoundingClientRect()
      const ids = [...document.querySelectorAll('[data-test=issues-bulk-more-menu] button')].map((b) => b.getAttribute('data-test'))
      return { inside: m.left >= 0 && m.right <= document.documentElement.clientWidth + 1, ids }
    })
    ok(`9 390 ${theme}: More opens inside the screen with Priority, Deadline, Level, Move to, Archive and Delete`,
      menu.inside && JSON.stringify(menu.ids) === JSON.stringify(['issues-bulk-priority', 'issues-bulk-deadline', 'issues-bulk-level', 'issues-bulk-move', 'issues-bulk-archive', 'issues-bulk-delete']), menu)
    await shot(p, `390-${theme}-more`)
    await p.click('[data-test=issues-bulk-more]')
    await gone(p, '[data-test=issues-bulk-more-menu]')
    await moreByKeys(p, `390 ${theme}`, 1)
    await typedDeadline(p, `390 ${theme}`, '2032-05-06 07:45')
    await p.click('[data-test=issues-bulk-clear]')
    await p.waitForFunction(() => !document.querySelector('[data-test=issues-bulk-bar]'), { timeout: 5000 })
  }
} finally {
  await browser.close()
  await server.stop()
}

const failed = results.filter((r) => !r.ok)
console.log(`\nissues-bulk-fields: ${results.length - failed.length}/${results.length} passed`)
process.exit(failed.length ? 1 : 0)
