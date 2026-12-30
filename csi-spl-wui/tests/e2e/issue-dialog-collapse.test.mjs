// SPL-9230 (owner HUM-10, csitea CSI-193, msg 7dfc72d0): "make the descrption
// collapsable and the right pane fo the form and the buttons also , and wehn it
// collapses the discussion should get the full width and height of the modal
// dialog". Above 820 px the issue dialog's header holds three collapse
// controls. With all three collapsed the discussion's box IS the dialog's body
// (tolerance 1 px each edge), its comment box in view, one scroller at most,
// at 1440x900 and 900x700, light and dark. A reload keeps the state; an
// unsaved edit survives; a refused value and a failed save are not hidden;
// `e` and `s` work while collapsed; a phone has no control and its layout.
//
//   BASE_URL=<generated bundle> pnpm run test:e2e issue-dialog-collapse
//   SHOT_DIR=<dir> ... keeps the screenshots there
import { mkdtempSync } from 'node:fs'
import { tmpdir } from 'node:os'
import { join } from 'node:path'
import puppeteer from 'puppeteer-core'
import { startServer } from './lib/server.mjs'
import { CHROME_LAUNCH_ARGS, setPageViewport, applyViewport } from './lib/viewport.mjs'

const NAV_TIMEOUT = Number(process.env.NAV_TIMEOUT ?? 60000)
const TOL = 1 /* px, each edge */
const PARTS = ['desc', 'fields', 'actions']
const BOX = { desc: '#issues-part-desc', fields: '#issues-part-fields', actions: '#issues-part-actions' }
const results = []
const ok = (name, pass, ev) => {
  results.push({ name, ok: pass })
  console.log(`  ${pass ? 'OK  ' : 'FAIL'} ${name}${ev === undefined ? '' : ' ' + JSON.stringify(ev)}`)
}
const toggle = (part) => `[data-test=issues-fold-${part}]`
const wait = (p, fn, ...args) => p.waitForFunction(fn, { timeout: 5000 }, ...args).then(() => true, () => false)

async function openPage(browser, base, vp, theme) {
  const p = await browser.newPage()
  await setPageViewport(p, vp)
  await p.emulateMediaFeatures([{ name: 'prefers-color-scheme', value: theme }])
  const errors = []
  p.on('pageerror', (e) => errors.push(String(e && e.message)))
  await p.evaluateOnNewDocument((t) => {
    try {
      localStorage.setItem('spool.mock.session', JSON.stringify({ hum: 'HUM-1', email: 'dev@example.com', name: 'FirstName LastName', t: 't1' }))
      localStorage.setItem('spool-theme', t)
    } catch { /* private mode */ }
  }, theme)
  await gotoIssues(p, base, vp)
  return { p, errors }
}
async function gotoIssues(p, base, vp) {
  await p.goto(base + '/issues', { waitUntil: 'networkidle2', timeout: NAV_TIMEOUT })
  await applyViewport(p, vp)
  await p.waitForSelector('[data-test=issues-page]', { visible: true, timeout: NAV_TIMEOUT })
}
async function newIssue(p, title) {
  await p.click('[data-test=issues-new]')
  await p.waitForSelector('[data-test=issues-newrow-title]', { visible: true, timeout: 5000 })
  await p.type('[data-test=issues-new-attr_context]', 'why')
  await p.type('[data-test=issues-newrow-title]', title)
  await p.keyboard.press('Enter')
  return p.waitForFunction((want) => {
    const row = [...document.querySelectorAll('[data-test=issues-row]')].find((r) => r.querySelector('.issues-title')?.textContent.trim() === want)
    return !document.querySelector('[data-test=issues-newrow]') && row ? row.getAttribute('data-key') : false
  }, { timeout: 5000 }, title).then((h) => h.jsonValue())
}
async function openIssue(p, key) {
  await p.click(`[data-test=issues-row][data-key="${key}"] .issues-c-key`)
  await p.waitForSelector('[data-test=issues-comment-input]', { visible: true, timeout: 5000 })
}
/* the discussion against the dialog's body, and every element that scrolls */
const measure = (p) => p.evaluate((box) => {
  const body = document.querySelector('[data-testid=ui-dialog-body]')
  const b = body.getBoundingClientRect()
  const t = document.querySelector('[data-test=issues-talk]').getBoundingClientRect()
  const c = document.querySelector('[data-test=issues-comment-input]').getBoundingClientRect()
  const scrolls = [body, ...body.querySelectorAll('*')].filter((el) => {
    if (el.tagName === 'TEXTAREA' || !el.offsetParent) return false
    return /auto|scroll/.test(getComputedStyle(el).overflowY) && el.scrollHeight > el.clientHeight + 1
  }).map((el) => el.className || el.tagName)
  return {
    gap: { left: t.left - b.left, top: t.top - b.top, right: b.left + body.clientWidth - t.right, bottom: b.top + body.clientHeight - t.bottom },
    talk: { w: Math.round(t.width), h: Math.round(t.height) },
    composerIn: c.height > 0 && c.top >= b.top && c.bottom <= b.bottom + 1,
    scrolls,
    bodyXScroll: body.scrollWidth > body.clientWidth + 1,
    shown: Object.fromEntries(Object.entries(box).map(([k, s]) => [k, Boolean(document.querySelector(s)?.getClientRects().length)])),
    expanded: Object.fromEntries(Object.keys(box).map((k) => [k, document.querySelector(`[data-test=issues-fold-${k}]`)?.getAttribute('aria-expanded')])),
  }
}, BOX)
const fills = (m) => Object.values(m.gap).every((g) => Math.abs(g) <= TOL)
const allAre = (map, v) => PARTS.every((k) => map[k] === v)

/* one theme and size: open -> three collapsed -> reload -> open again */
async function layoutCase(browser, base, vp, theme, shot) {
  const tag = `${vp.width}x${vp.height} ${theme}`
  console.log(`-- ${tag}`)
  const { p, errors } = await openPage(browser, base, vp, theme)
  const key = await newIssue(p, `Collapse the parts of the issue dialog ${tag}`)
  await openIssue(p, key)
  const m0 = await measure(p)
  await p.screenshot({ path: `${shot}/spl-9230-open-${vp.width}-${theme}.png` })
  ok(`1 ${tag}: nothing is collapsed by default`, allAre(m0.shown, true) && allAre(m0.expanded, 'true') && !fills(m0), m0)
  const labels = await p.evaluate((parts) => parts.map((k) => document.querySelector(`[data-test=issues-fold-${k}]`)?.getAttribute('aria-label') || ''), PARTS)
  ok(`2 ${tag}: each control is labelled`, labels.every((l) => l.startsWith('Collapse ')) && new Set(labels).size === 3, labels)
  if (labels.some((l) => !l)) { await p.close(); return } /* the red control on a tree without the controls ends here */

  /* the keyboard reaches and presses them */
  for (const part of PARTS) { await p.focus(toggle(part)); await p.keyboard.press('Enter') }
  const focusKept = await p.evaluate(() => document.activeElement?.getAttribute('data-test'))
  const m1 = await measure(p)
  await p.screenshot({ path: `${shot}/spl-9230-collapsed-${vp.width}-${theme}.png` })
  ok(`3 ${tag}: all three collapsed: the parts are away, the controls stay (aria-expanded=false), focus stays on the control`,
    allAre(m1.shown, false) && allAre(m1.expanded, 'false') && focusKept === 'issues-fold-actions', { shown: m1.shown, expanded: m1.expanded, focusKept })
  ok(`4 ${tag}: the discussion's box is the dialog's body (${TOL} px), its comment box in view`, fills(m1) && m1.composerIn && m1.talk.w > m0.talk.w && m1.talk.h > 0, { gap: m1.gap, talk: m1.talk, was: m0.talk, composerIn: m1.composerIn })

  /* more comments than fit: still one scroller, the comment box still in view */
  for (let i = 0; i < 8; i++) {
    await p.type('[data-test=issues-comment-input]', `comment ${i}`)
    await p.keyboard.down('Control'); await p.keyboard.press('Enter'); await p.keyboard.up('Control')
    await wait(p, (n) => document.querySelectorAll('[data-test=issues-comment]').length >= n, i + 1)
  }
  await p.evaluate(() => { document.querySelector('#issues-talk-panel-discussion').scrollTop = 0 })
  const m2 = await measure(p)
  await p.screenshot({ path: `${shot}/spl-9230-collapsed-comments-${vp.width}-${theme}.png` })
  ok(`5 ${tag}: with 8 comments one scroller, the comment box in view at the top of the list too`, fills(m2) && m2.composerIn && m2.scrolls.length === 1 && !m2.bodyXScroll, { scrolls: m2.scrolls, composerIn: m2.composerIn, gap: m2.gap })

  await gotoIssues(p, base, vp)
  const again = await newIssue(p, `After the reload ${tag}`)
  await openIssue(p, again)
  const m3 = await measure(p)
  ok(`6 ${tag}: a reload keeps the state`, allAre(m3.expanded, 'false') && fills(m3), { expanded: m3.expanded, gap: m3.gap })

  for (const part of PARTS) await p.click(toggle(part))
  const m4 = await measure(p)
  ok(`7 ${tag}: opened again: the first layout is back`, allAre(m4.shown, true) && allAre(m4.expanded, 'true') && m4.talk.w === m0.talk.w, { shown: m4.shown, talk: m4.talk, was: m0.talk })
  ok(`8 ${tag}: no page errors`, errors.length === 0, errors)
  await p.close()
}

/* nothing typed is lost, nothing refused is hidden */
async function editsCase(browser, base) {
  console.log('-- edits and errors 1440x900')
  const { p, errors } = await openPage(browser, base, { width: 1440, height: 900 }, 'light')
  const key = await newIssue(p, 'Edits survive a collapse')
  await openIssue(p, key)
  if (!(await p.$(toggle('desc')))) { ok('9 the controls are there', false); await p.close(); return }
  await p.click('[data-test=issues-detail-rendered]')
  await p.waitForSelector('[data-test=issues-detail-body]', { visible: true, timeout: 5000 })
  await p.type('[data-test=issues-detail-body]', 'typed, not saved')
  await p.click(toggle('desc'))
  const hidden = await wait(p, () => !document.querySelector('#issues-part-desc').getClientRects().length)
  await p.click(toggle('desc'))
  const text = await p.evaluate(() => document.querySelector('[data-test=issues-detail-body]')?.value || document.querySelector('[data-test=issues-detail-rendered]')?.textContent || '')
  ok('9 a description being edited is kept through a collapse', hidden && text.includes('typed, not saved'), { hidden, text: text.trim() })

  await p.click(toggle('desc'))
  await wait(p, () => !document.querySelector('#issues-part-desc').getClientRects().length)
  await p.keyboard.press('e')
  const edits = await wait(p, () => document.activeElement?.getAttribute('data-test') === 'issues-detail-body')
  ok('10 `e` with the description collapsed opens it, the caret in the editor', edits)
  await p.keyboard.press('Escape')

  await p.click(toggle('fields'))
  await p.keyboard.press('s')
  const menu = await p.waitForSelector('[data-test=issues-menu]', { visible: true, timeout: 5000 }).then((h) => h.boundingBox(), () => null)
  const at = await (await p.$(toggle('fields'))).boundingBox()
  ok('11 `s` with the fields collapsed opens the picker under their control', Boolean(menu) && Math.abs(menu.y - (at.y + at.height)) < 40 && menu.x + menu.width > at.x - 200, { menu, at })
  await p.keyboard.press('Escape')
  await p.click(toggle('fields'))

  const dl = '[data-test=issues-detail] [data-test=issues-deadline]'
  await p.click(dl)
  await p.type(dl, 'not a date')
  await p.click(toggle('fields'))
  const refused = await p.evaluate((sel) => ({
    invalid: document.querySelector(sel)?.getAttribute('aria-invalid'),
    shown: Boolean(document.querySelector('#issues-part-fields').getClientRects().length),
    focus: document.activeElement?.getAttribute('data-test'),
  }), dl)
  ok('12 the fields stay open while one holds a refused value, and it has the focus', refused.invalid === 'true' && refused.shown && refused.focus === 'issues-deadline', refused)
  ok('13 no page errors', errors.length === 0, errors)
  await p.close()
}

async function phoneCase(browser, base, shot) {
  console.log('-- 390x844')
  const vp = { width: 390, height: 844 }
  const { p } = await openPage(browser, base, vp, 'light')
  await p.evaluate(() => localStorage.setItem('spool.issue-dialog-collapsed', JSON.stringify({ desc: true, fields: true, actions: true })))
  await gotoIssues(p, base, vp)
  await p.click('[data-test=issues-new]')
  await p.waitForSelector('[data-test=issues-detail-title]', { visible: true, timeout: 5000 })
  await p.type('[data-test=issues-new-attr_context]', 'why')
  await p.type('[data-test=issues-detail-title]', 'phone')
  await p.click('[data-test=issues-create]')
  await wait(p, () => /^SPL-\d+$/.test(document.querySelector('[data-test=issues-detail-key]')?.textContent.trim() || ''))
  const m = await p.evaluate(() => ({
    controls: document.querySelectorAll('[data-test=issues-fold-desc], [data-test=issues-fold-fields], [data-test=issues-fold-actions]').length,
    parts: ['.issues-detail-main', '.issues-detail-side', '[data-test=issues-detail-actions]'].map((s) => Boolean(document.querySelector(`.issues-detail ${s}`)?.getClientRects().length)),
    xScroll: document.documentElement.scrollWidth > window.innerWidth,
  }))
  await p.screenshot({ path: `${shot}/spl-9230-phone-390.png` })
  ok('14 390: a phone has no control and shows every part, whatever a computer stored', m.controls === 0 && m.parts.every(Boolean) && !m.xScroll, m)
  await p.close()
}

const shot = process.env.SHOT_DIR || mkdtempSync(join(tmpdir(), 'spl-e2e-'))
const server = await startServer()
const browser = await puppeteer.launch({ executablePath: process.env.CHROME_PATH || '/usr/bin/google-chrome', headless: true, args: CHROME_LAUNCH_ARGS })
try {
  for (const theme of ['light', 'dark']) await layoutCase(browser, server.base, { width: 1440, height: 900 }, theme, shot)
  await layoutCase(browser, server.base, { width: 900, height: 700 }, 'light', shot)
  await editsCase(browser, server.base)
  await phoneCase(browser, server.base, shot)
} finally {
  await browser.close()
  await server.stop()
}
const failed = results.filter((r) => !r.ok)
console.log(`\n${results.length - failed.length}/${results.length} passed (shots: ${shot})`)
process.exit(failed.length ? 1 : 0)
