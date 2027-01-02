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
// R7 round 1 (a-510, msg 498e4d8b), one check per finding, each seen RED on
// the reviewed head 3fbe70f3ad and GREEN on the fix:
//   W1 a     an issue comment with tags (/issues?issue=SPL-1, mock issue
//            SPL-1's topic) shows no tag chip: no filter can show it there
//   W1 b     a filter left on in the store, then a topic opened by the router:
//            the pane opens on its own cards, not on the stale filter
//   W3       Escape with a real menu open (a filter card's message menu, the
//            sheet on a phone) and, at 1440 px, with the Forward dialog open,
//            focus on the body each time: the filter stays
//   W4 a     with two issue tags active, the two "Open issue" links have
//            different accessible names, each naming its key
//   W4 b     the source pill of a card from a topic with a long title ends
//            inside its row (no sideways overflow, 390 px too)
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
const T3 = 'a2120003-0000-4000-8000-000000000003'
const L = 'a2123001-0000-4000-8000-000000000001'
/* mock issue SPL-1's own topic (utils/issues.mjs createMockIssues) and a comment in it */
const ISSUE_TASK = '00000000-0000-4000-8000-000000000001'
const C1 = 'a2124001-0000-4000-8000-000000000001'
const LONG = 'A very long topic title that keeps going well past the width of a phone screen so the pill must clip'
const row = (msgId, task, ch, ts, isParent, body, tags) => ({
  v: 1, msg_id: msgId, task_id: task, ts, received_at: ts, from: 'HUM-1', from_box: 'box-wui', to: '@channel', to_box: 'box-wui',
  kind: 'note', body, files: [], channel: ch, parent_task_id: null, is_parent: isParent, ...(tags ? { tags } : {}),
})
const S10439 = 'a2125001-0000-4000-8000-000000000001'
const FIVE = 'a2125002-0000-4000-8000-000000000002'
const LONG_TAG = 'a-very-long-tag-name-that-approaches-forty'
const EXTRA = [
  row(H1, T1, 'alerts', '2026-12-24T10:00:00Z', 1, 'Plan for SPL-1', ['spl-1']),
  row(P, T1, 'alerts', '2026-12-24T10:01:00Z', 0, 'an untagged reply'),
  row(H2, T2, 'lobby', '2026-12-24T10:02:00Z', 1, 'Other topic', null),
  row(Q, T1, 'alerts', '2026-12-24T10:03:00Z', 0, 'SPL-2 is done', ['spl-2', 'spl-3']),
  row(R, T2, 'lobby', '2026-12-24T10:04:00Z', 0, 'see SPL-1 and SPL-2', ['spl-1', 'spl-2']),
  row(L, T3, 'lobby', '2026-12-24T10:05:00Z', 1, LONG, ['spl-3']),
  row(C1, ISSUE_TASK, 'issues', '2026-12-24T10:06:00Z', 0, 'a comment on SPL-9', ['spl-9']),
  row(S10439, T1, 'alerts', '2026-12-24T10:07:00Z', 0, 'Issue SPL-10439 note', ['spl-10439']),
  row(FIVE, T1, 'alerts', '2026-12-24T10:08:00Z', 0, 'Many tags', ['alpha', 'beta', LONG_TAG]),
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

async function open(browser, width, height, path = `/channel/alerts?topic=${T1}`, theme = '') {
  const p = await browser.newPage()
  await p.setViewport(width < 821 ? { width, height, isMobile: true, hasTouch: true } : { width, height })
  await p.evaluateOnNewDocument((rows, member, th) => {
    try {
      localStorage.setItem('spool.mock.extra-messages', JSON.stringify(rows))
      localStorage.setItem('spool.mock.session', JSON.stringify(member))
      localStorage.setItem('spool.was-signed-in', '1')
      localStorage.setItem('spool.mock.issues-seed', '1') // W4: SPL-2 exists, so #spl-2 is an issue key too
      if (th) localStorage.setItem('spool-theme', th)
    } catch { /* no storage: the checks fail */ }
  }, EXTRA, MEMBER, theme)
  await p.goto(`${server.base}${path}`, { waitUntil: 'networkidle2', timeout: NAV })
  await p.waitForSelector('.spool-shell', { timeout: STEP }).catch(() => null)
  return p
}

async function readClearBtn(p, tag) {
  return p.evaluate((t) => {
    const bar = document.querySelector('[data-testid=msg-tag-filter-bar]')
    const chip = document.querySelector(`[data-testid=msg-tag-filter-chip][data-tag="${t}"]`)
    const btn = document.querySelector('[data-testid=msg-tag-filter-clear]')
    if (!bar || !chip || !btn) return null
    const br = bar.getBoundingClientRect()
    const cr = chip.getBoundingClientRect()
    const r = btn.getBoundingClientRect()
    const cs = getComputedStyle(btn)
    const after = getComputedStyle(btn, '::after')
    const hasAfter = after && after.content !== 'none' && after.content !== ''
    const tapW = Math.max(r.width, hasAfter ? parseFloat(after.width) || 0 : 0)
    const tapH = Math.max(r.height, hasAfter ? parseFloat(after.height) || 0 : 0)
    const icon = btn.querySelector('svg.ui-icon[data-icon="filter-x"]')
    const ir = icon ? icon.getBoundingClientRect() : null
    const rtl = getComputedStyle(bar).direction === 'rtl'
    return {
      hasIcon: Boolean(icon && ir && ir.width > 0 && ir.height > 0),
      text: btn.textContent.trim(),
      ariaLabel: btn.getAttribute('aria-label') || '',
      title: btn.getAttribute('title') || '',
      round: parseFloat(cs.borderRadius) >= Math.min(r.width, r.height) / 2 - 0.5,
      w: Math.round(r.width * 10) / 10,
      h: Math.round(r.height * 10) / 10,
      tapW: Math.round(tapW * 10) / 10,
      tapH: Math.round(tapH * 10) / 10,
      barH: Math.round(br.height * 10) / 10,
      sameLine: Math.abs((r.top + r.height / 2) - (cr.top + cr.height / 2)) <= 6 &&
        (rtl ? r.right <= cr.left + 1 : r.left >= cr.right - 1) &&
        r.left >= br.left - 0.5 && r.right <= br.right + 0.5,
      xScroll: document.documentElement.scrollWidth > window.innerWidth,
      rtl,
    }
  }, tag)
}

async function checkFocusVisible(p, label) {
  await p.evaluate(() => {
    const items = document.querySelectorAll('[data-testid=msg-tag-filter-bar] [data-testid=msg-tag-filter-chip] a, [data-testid=msg-tag-filter-bar] [data-testid=msg-tag-filter-chip] button')
    const prev = items[items.length - 1]
    if (prev instanceof HTMLElement) prev.focus()
  })
  await p.keyboard.press('Tab')
  const foc = await p.evaluate(() => {
    const el = document.activeElement
    if (!el || el.getAttribute('data-testid') !== 'msg-tag-filter-clear') return null
    const cs = getComputedStyle(el)
    return { outlineW: parseFloat(cs.outlineWidth) || 0, outlineStyle: cs.outlineStyle, focusVisible: el.matches(':focus-visible') }
  })
  check(`${label}: clear icon button shows keyboard focus ring`, Boolean(foc && foc.focusVisible && foc.outlineW >= 1 && foc.outlineStyle !== 'none'), foc)
}

async function run(browser, width, height) {
  const w = `${width}px`
  const p = await open(browser, width, height)
  const topic = await until(() => feed(p), (v) => [H1, P, Q].every((id) => v.includes(id)))
  check(`${w}: the open topic shows its cards`, [H1, P, Q].every((id) => topic.includes(id)), topic)
  check(`${w}: the opening card shows its own tag`, (await chipsOf(p, H1)).join() === 'spl-1', await chipsOf(p, H1))
  check(`${w}: a reply shows its own tags`, (await chipsOf(p, Q)).join() === 'spl-2,spl-3', await chipsOf(p, Q))
  check(`${w}: an untagged card shows none`, (await chipsOf(p, P)).length === 0)

  await tap(p, `[data-pane=topic] article.msg[data-msg-id="${H1}"] [data-testid=msg-tag-chip][data-tag="spl-1"]`)
  const one = await until(() => filtered(p), (v) => v.length >= 2)
  check(`${w}: #spl-1 shows only its cards, from both topics, oldest first`, one.join() === [H1, R].join(), one)
  check(`${w}: ... the topic's other cards are hidden`, (await feed(p)).length === 0, await feed(p))
  const pill = await p.$eval(`[data-testid=msg-tag-filter-row][data-msg-id="${R}"] [data-testid=msg-tag-source]`, (el) => el.textContent.trim()).catch(() => '')
  check(`${w}: the other topic's card names its source topic`, pill === '#lobby · Other topic', pill)
  const issue = await p.$eval('[data-testid=msg-tag-open-issue][data-tag="spl-1"]', (el) => decodeURIComponent(el.getAttribute('href') || '')).catch(() => '')
  check(`${w}: the bar links "Open issue" for the issue key`, issue.endsWith('/issues?issue=SPL-1'), issue)

  const clr = await readClearBtn(p, 'spl-1')
  check(`${w}: Clear filter is a round filter-x icon button with no visible text`, Boolean(clr && clr.hasIcon && clr.text === '' && clr.round), clr)
  check(`${w}: Clear filter keeps aria-label and title`, Boolean(clr && clr.ariaLabel === 'Clear filter' && clr.title.includes('(Esc)')), clr)
  if (width <= 820) {
    check(`${w}: Clear filter stands on the same line as #spl-1 with >= 44 px touch target`, Boolean(clr && clr.sameLine && clr.tapW >= 44 && clr.tapH >= 44 && !clr.xScroll), clr)
  }
  await checkFocusVisible(p, w)

  await tap(p, `[data-testid=msg-tag-filter-row][data-msg-id="${R}"] [data-testid=msg-tag-chip][data-tag="spl-2"]`)
  const or = await until(() => filtered(p), (v) => v.length >= 3)
  check(`${w}: two tags combine with OR (a card with only one shows)`, or.join() === [H1, Q, R].join(), or)
  const act = await p.$$eval('[data-testid=msg-tag-filter-chip]', (els) => els.map((el) => el.dataset.tag))
  check(`${w}: the bar shows both active tags`, act.join() === 'spl-1,spl-2', act)
  const names = await p.$$eval('[data-testid=msg-tag-open-issue]', (els) => els.map((el) => el.getAttribute('aria-label') || el.textContent.trim()))
  check(`${w}: W4 the two "Open issue" links name their own key`, names.length === 2 && names[0] !== names[1] && names[0].endsWith('SPL-1') && names[1].endsWith('SPL-2'), names)

  await tap(p, '[data-testid=msg-tag-filter-clear]')
  const back = await until(() => feed(p), (v) => v.includes(P))
  check(`${w}: Clear filter gives the topic back`, back.includes(P) && !(await p.$('[data-testid=msg-tag-filter]')), back)

  await tap(p, `[data-pane=topic] article.msg[data-msg-id="${Q}"] [data-testid=msg-tag-chip][data-tag="spl-2"]`)
  await until(() => filtered(p), (v) => v.length >= 2)
  await p.evaluate(() => document.body.focus())
  await p.keyboard.press('Escape')
  const esc = await until(() => feed(p), (v) => v.includes(P))
  check(`${w}: Escape leaves the filter`, esc.includes(P) && !(await p.$('[data-testid=msg-tag-filter]')), esc)

  await escapeOwners(p, w, width)

  await tap(p, `[data-pane=topic] article.msg[data-msg-id="${H1}"] [data-testid=msg-tag-chip][data-tag="spl-1"]`)
  await until(() => filtered(p), (v) => v.includes(R))
  await tap(p, `[data-testid=msg-tag-filter-row][data-msg-id="${R}"] [data-testid=msg-tag-source]`)
  const to = await until(() => full(p), (v) => v.includes(T2))
  check(`${w}: the source pill opens the card in its topic`, to.endsWith(`/channel/lobby?topic=${T2}#${R}`), to)
  await p.close()
}

const filterOn = (p) => p.$('[data-testid=msg-tag-filter]').then(Boolean)
/* the store's own state: Escape's clear() is synchronous, the DOM follows a tick later */
const activeTags = (p) => p.evaluate(() => {
  const s = document.querySelector('#__nuxt')?.__vue_app__?.config.globalProperties.$pinia?._s.get('message-tags')
  return s ? s.active.slice() : null
})
const escOnBody = async (p) => {
  await p.evaluate(() => { document.activeElement?.blur?.(); document.body.focus() })
  await p.keyboard.press('Escape')
}

/* W4 b, then W3: #spl-3 shows Q and L (a long-titled topic); a menu and a dialog own Escape */
async function escapeOwners(p, w, width) {
  await tap(p, `[data-pane=topic] article.msg[data-msg-id="${Q}"] [data-testid=msg-tag-chip][data-tag="spl-3"]`)
  const rows3 = await until(() => filtered(p), (v) => v.includes(L))
  check(`${w}: #spl-3 shows its two cards`, rows3.join() === [Q, L].join(), rows3)
  const fit = await p.$eval(`[data-testid=msg-tag-filter-row][data-msg-id="${L}"]`, (row) => {
    const pill = row.querySelector('[data-testid=msg-tag-source]').getBoundingClientRect()
    return { pill: Math.round(pill.right * 10) / 10, row: Math.round(row.getBoundingClientRect().right * 10) / 10 }
  }).catch(() => null)
  check(`${w}: W4 a long source pill ends inside its row`, Boolean(fit) && fit.pill <= fit.row + 0.5, fit)

  await tap(p, `[data-testid=msg-tag-filter-row][data-msg-id="${Q}"] [data-testid=msg-menu-btn]`)
  const menu = await until(() => p.$('.point-menu').then(Boolean), Boolean)
  await escOnBody(p)
  const kept = await activeTags(p)
  check(`${w}: W3 Escape with a menu open leaves the filter on`, menu && String(kept) === 'spl-3' && (await filterOn(p)), { menu, kept })
  await p.evaluate(() => document.body.dispatchEvent(new PointerEvent('pointerdown', { bubbles: true })))
  await until(() => p.$('.point-menu').then((x) => !x), Boolean)
  if (width >= 821) await escapeDialog(p, w)
  await tap(p, '[data-testid=msg-tag-filter-clear]')
  await until(() => filterOn(p), (v) => !v)
}

/* W3, 1440 px: the Forward dialog (UiDialog) owns Escape, focus on the body */
async function escapeDialog(p, w) {
  await tap(p, `[data-testid=msg-tag-filter-row][data-msg-id="${Q}"] [data-testid=msg-menu-btn]`)
  await until(() => p.$('[data-testid=msg-menu-forward]').then(Boolean), Boolean)
  await tap(p, '[data-testid=msg-menu-forward]')
  const dlg = await until(() => p.$('[data-testid=forward-picker]').then(Boolean), Boolean)
  await escOnBody(p)
  const kept2 = await activeTags(p)
  const shut = await until(() => p.$('[data-testid=forward-picker]').then((x) => !x), Boolean)
  check(`${w}: W3 Escape with a dialog open closes the dialog, not the filter`, dlg && shut && String(kept2) === 'spl-3' && (await filterOn(p)), { dlg, shut, kept: kept2 })
}

/* W1: no chip where no filter can show it; a filter left on never opens a topic */
async function runIssues(browser, width, height) {
  const w = `${width}px`
  const p = await open(browser, width, height, '/issues?issue=SPL-1')
  const card = `[data-test=issues-comment][data-msg-id="${C1}"]`
  const seen = await until(() => p.$(card).then(Boolean), Boolean)
  const chips = await p.$$eval(`${card} [data-testid=msg-tag-chip]`, (els) => els.length)
  check(`${w}: W1 an issue comment shows no tag chip`, seen && chips === 0, { seen, chips })

  await p.evaluate(() => {
    const pinia = document.querySelector('#__nuxt')?.__vue_app__?.config.globalProperties.$pinia
    const s = pinia?._s.get('message-tags')
    if (s) s.active = ['spl-1']
  })
  await p.evaluate((t) => document.querySelector('#__nuxt').__vue_app__.config.globalProperties.$router.push(`/channel/alerts?topic=${t}`), T1)
  const back = await until(() => feed(p), (v) => v.includes(P))
  check(`${w}: W1 a topic opened after a filter was left on shows its own cards`, back.includes(P) && !(await filterOn(p)), back)
  await p.close()
}

async function runEdgeCases(browser) {
  for (const theme of ['light', 'dark']) {
    const p = await open(browser, 390, 844, `/channel/alerts?topic=${T1}`, theme)
    await until(() => feed(p), (v) => v.includes(S10439))
    await tap(p, `[data-pane=topic] article.msg[data-msg-id="${S10439}"] [data-testid=msg-tag-chip][data-tag="spl-10439"]`)
    await until(() => filtered(p), (v) => v.includes(S10439))
    const clr = await readClearBtn(p, 'spl-10439')
    check(`390px ${theme} #spl-10439: icon on same line as tag, >= 44 px tap, no x-scroll`,
      Boolean(clr && clr.hasIcon && clr.text === '' && clr.sameLine && clr.tapW >= 44 && clr.tapH >= 44 && !clr.xScroll), clr)
    await checkFocusVisible(p, `390px ${theme}`)
    await p.close()
  }

  const p5 = await open(browser, 390, 844)
  await until(() => feed(p5), (v) => v.includes(FIVE))
  await p5.evaluate((tags) => {
    const s = document.querySelector('#__nuxt')?.__vue_app__?.config.globalProperties.$pinia?._s.get('message-tags')
    if (s) { s.active = tags; void s.load?.() }
  }, ['spl-1', 'spl-2', 'spl-3', 'spl-10439', LONG_TAG])
  await until(() => filterOn(p5), Boolean)
  const clr5 = await readClearBtn(p5, LONG_TAG)
  check('390px 5 tags + long tag: icon inside bar, no x-scroll',
    Boolean(clr5 && clr5.hasIcon && clr5.text === '' && !clr5.xScroll), clr5)
  await tap(p5, '[data-testid=msg-tag-filter-clear]')
  const back5 = await until(() => feed(p5), (v) => v.includes(P))
  check('390px 5 tags: Clear filter icon restores topic', back5.includes(P) && !(await filterOn(p5)), back5)
  await p5.close()

  for (const [loc, path] of [['he', `/he/channel/alerts?topic=${T1}`], ['fi', `/fi/channel/alerts?topic=${T1}`]]) {
    const pl = await open(browser, 390, 844, path)
    await until(() => feed(pl), (v) => v.includes(H1))
    await tap(pl, `[data-pane=topic] article.msg[data-msg-id="${H1}"] [data-testid=msg-tag-chip][data-tag="spl-1"]`)
    await until(() => filtered(pl), (v) => v.length >= 2)
    const cl = await readClearBtn(pl, 'spl-1')
    const lineOk = loc === 'he' ? Boolean(cl?.rtl && cl?.sameLine) : true
    check(`390px ${loc}: icon only, translated label+title, >= 44 px tap, no x-scroll`,
      Boolean(cl && cl.hasIcon && cl.text === '' && cl.ariaLabel && cl.title && lineOk && cl.tapW >= 44 && cl.tapH >= 44 && !cl.xScroll), cl)
    await tap(pl, '[data-testid=msg-tag-filter-clear]')
    const bl = await until(() => feed(pl), (v) => v.includes(P))
    check(`390px ${loc}: Clear filter icon restores topic`, bl.includes(P) && !(await filterOn(pl)), bl)
    await pl.close()
  }
}

const server = await startServer()
const browser = await launch()
try {
  await run(browser, 1440, 900)
  await run(browser, 390, 844)
  await runEdgeCases(browser)
  await runIssues(browser, 1440, 900)
  await runIssues(browser, 390, 844)
} finally {
  await browser.close()
  await server.stop()
}

const failed = results.filter((r) => !r.ok)
console.log(failed.length ? `FAIL: ${failed.length}/${results.length} checks failed` : `${results.length}/${results.length} checks passed`)
process.exit(failed.length ? 1 : 0)
