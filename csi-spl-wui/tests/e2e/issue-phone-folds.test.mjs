// SPL-9794 (owner HUM-10, t1 4e487bde, msg 136a81ae): "on mobile, the
// description collapsible the same way it is on the desktop ... place the
// controls for collapsing in a different place, in a way which is the best
// practice for this type of UI on mobile. Have the same collapsible buttons
// for the attributes of the issue as well on mobile." On a phone (390 and
// 360 px, touch) an open issue has two heading rows, Description and
// Properties: each the whole row a 44 px button, aria-expanded and
// aria-controls; a tap folds the part to its row, a second opens it; the
// title never folds; nothing is added to the top bar. A reload keeps the
// choice; a refused value keeps its part open and focused; a text being
// typed survives; the keyboard works; right to left mirrors the row; a
// screen turned past 820 px shows the computer's layout, and back the
// phone's choice again. The computer's controls: issue-dialog-collapse.
//
//   BASE_URL=<generated bundle> pnpm run test:e2e issue-phone-folds
//   SHOT_DIR=<dir> ... keeps the screenshots there
import { mkdtempSync } from 'node:fs'
import { tmpdir } from 'node:os'
import { join } from 'node:path'
import puppeteer from 'puppeteer-core'
import { startServer } from './lib/server.mjs'
import { CHROME_LAUNCH_ARGS, setPageViewport, applyViewport } from './lib/viewport.mjs'

const NAV_TIMEOUT = Number(process.env.NAV_TIMEOUT ?? 60000)
const ROW = { desc: '[data-test=issues-foldrow-desc]', fields: '[data-test=issues-foldrow-fields]' }
const results = []
const ok = (name, pass, ev) => {
  results.push({ name, ok: pass })
  console.log(`  ${pass ? 'OK  ' : 'FAIL'} ${name}${ev === undefined ? '' : ' ' + JSON.stringify(ev)}`)
}
const wait = (p, fn, ...args) => p.waitForFunction(fn, { timeout: 5000 }, ...args).then(() => true, () => false)
const phoneVp = (width) => ({ width, height: 844, isMobile: true, hasTouch: true })

async function openIssue(browser, base, { width = 390, path = '/issues', title }) {
  const vp = phoneVp(width)
  const p = await (await browser.createBrowserContext()).newPage()
  await setPageViewport(p, vp)
  const errors = []
  p.on('pageerror', (e) => errors.push(String(e && e.message)))
  await p.evaluateOnNewDocument(() => {
    try {
      localStorage.setItem('spool.mock.session', JSON.stringify({ hum: 'HUM-1', email: 'dev@example.com', name: 'FirstName LastName', t: 't1' }))
      localStorage.setItem('spool-theme', 'light')
    } catch { /* private mode */ }
  })
  const unsaved = await createOn(p, base + path, vp, title)
  return { p, errors, vp, unsaved }
}
/* the mock hub keeps its issues in the page: a reload starts empty, so each visit creates one */
async function createOn(p, url, vp, title) {
  await p.goto(url, { waitUntil: 'networkidle2', timeout: NAV_TIMEOUT })
  await applyViewport(p, vp)
  await (await p.waitForSelector('[data-test=issues-new]', { visible: true, timeout: NAV_TIMEOUT })).tap()
  await p.waitForSelector('[data-test=issues-detail-title]', { visible: true, timeout: 5000 })
  await p.type('[data-test=issues-new-attr_context]', 'why')
  const unsaved = await p.evaluate((r) => Boolean(document.querySelector(r.desc) || document.querySelector(r.fields)), ROW)
  await p.type('[data-test=issues-detail-title]', title)
  await (await p.waitForSelector('[data-test=issues-create]')).tap()
  const shown = await wait(p, (name) => {
    const key = document.querySelector('[data-test=issues-detail-key]')?.textContent.trim()
    return Boolean(key && new URL(location.href).searchParams.get('issue') === key && document.querySelector('[data-test=issues-detail-title]')?.value === name)
  }, title)
  if (!shown) throw new Error(`openIssue: the created issue "${title}" was not shown`)
  return unsaved
}

/* what the person sees: each row, the parts, the title, the top bar */
const look = (p) => p.evaluate((row) => {
  const seen = (el) => Boolean(el && el.getClientRects().length && el.getBoundingClientRect().height > 0)
  const side = document.querySelector('[data-test=issues-detail-side]')
  const rows = Object.fromEntries(Object.entries(row).map(([k, sel]) => {
    const b = document.querySelector(sel)
    if (!b) return [k, null]
    const r = b.getBoundingClientRect()
    const box = b.closest('.issues-detail-in').getBoundingClientRect()
    const target = document.getElementById(b.getAttribute('aria-controls') || '')
    const tri = b.querySelector('.issue-fold-row__tri').getBoundingClientRect()
    return [k, {
      h: Math.round(r.height), w: Math.round(r.width), boxW: Math.round(box.width - 24),
      expanded: b.getAttribute('aria-expanded'), target: Boolean(target), targetSeen: seen(target),
      name: b.textContent.trim(), triAtEnd: getComputedStyle(b).direction === 'rtl' ? tri.left - r.left < 20 : r.right - tri.right < 20,
    }]
  }))
  return {
    rows,
    title: seen(document.querySelector('[data-test=issues-detail-title]')),
    desc: seen(document.querySelector('[data-test=issues-detail-rendered], [data-test=issues-detail-body]')),
    side: seen(side),
    barRows: document.querySelectorAll('.issues-detail__h [data-test^=issues-foldrow], .issues-detail__h [data-test^=issues-fold-]').length,
    xScroll: document.documentElement.scrollWidth > window.innerWidth,
    dir: document.documentElement.dir || 'ltr',
  }
}, ROW)
async function tap(p, sel) {
  const el = await p.waitForSelector(sel, { visible: true, timeout: 5000 })
  await el.evaluate((e) => e.scrollIntoView({ block: 'center' }))
  await el.tap()
}
const both = (m, fn) => Boolean(m.rows.desc && m.rows.fields && fn(m.rows.desc) && fn(m.rows.fields))

async function mainCase(browser, base, width, shot) {
  const tag = `${width}`
  console.log(`-- ${tag}x844`)
  const { p, errors, vp, unsaved } = await openIssue(browser, base, { width, title: `Fold on a phone ${width}` })
  ok(`1 ${tag}: a new issue not yet saved has no fold row`, !unsaved)
  const m0 = await look(p)
  await p.screenshot({ path: `${shot}/spl-9794-phone-open-${width}.png`, fullPage: true })
  ok(`2 ${tag}: both rows, open at first visit; each the whole row, >= 44 px, aria-controls a real part; nothing in the top bar`,
    both(m0, (r) => r.h >= 44 && Math.abs(r.w - r.boxW) <= 1 && r.expanded === 'true' && r.target && r.targetSeen && r.triAtEnd) && m0.desc && m0.side && m0.title && m0.barRows === 0 && !m0.xScroll, m0)
  ok(`3 ${tag}: the rows read Description and Properties`, m0.rows.desc?.name === 'Description' && m0.rows.fields?.name === 'Properties', { desc: m0.rows.desc?.name, fields: m0.rows.fields?.name })
  if (!m0.rows.desc || !m0.rows.fields) { await p.close(); return }

  await tap(p, ROW.desc)
  await tap(p, ROW.fields)
  const m1 = await look(p)
  await p.screenshot({ path: `${shot}/spl-9794-phone-collapsed-${width}.png`, fullPage: true })
  ok(`4 ${tag}: a tap folds each part to its row (aria-expanded=false); the title stays`,
    both(m1, (r) => r.expanded === 'false' && !r.targetSeen && r.h >= 44) && !m1.desc && !m1.side && m1.title && !m1.xScroll, m1)

  await createOn(p, base + '/issues', vp, `After the reload ${width}`)
  await p.waitForSelector(ROW.desc, { visible: true, timeout: 5000 })
  const m2 = await look(p)
  ok(`5 ${tag}: a reload keeps both folded (the next issue opens folded)`, both(m2, (r) => r.expanded === 'false') && !m2.desc && !m2.side, m2)

  await tap(p, ROW.desc)
  await tap(p, ROW.fields)
  const m3 = await look(p)
  ok(`6 ${tag}: a second tap opens each again`, both(m3, (r) => r.expanded === 'true' && r.targetSeen) && m3.desc && m3.side, m3)
  ok(`7 ${tag}: no page errors`, errors.length === 0, errors)
  await p.close()
}

/* nothing typed is lost, nothing refused is hidden, the keyboard works */
async function editsCase(browser, base) {
  console.log('-- edits, errors and keys 390x844')
  const { p, errors } = await openIssue(browser, base, { title: 'Phone folds keep edits' })
  if (!(await p.$(ROW.desc))) { ok('8 the rows are there', false); await p.close(); return }
  await tap(p, '[data-test=issues-detail-rendered]')
  await p.waitForSelector('[data-test=issues-detail-body]', { visible: true, timeout: 5000 })
  await p.type('[data-test=issues-detail-body]', 'typed on a phone')
  await tap(p, ROW.desc)
  const hidden = await wait(p, () => !document.querySelector('[data-test=issues-detail-body], [data-test=issues-detail-rendered]')?.getClientRects().length)
  await tap(p, ROW.desc)
  const text = await p.evaluate(() => document.querySelector('[data-test=issues-detail-body]')?.value || document.querySelector('[data-test=issues-detail-rendered]')?.textContent || '')
  ok('8 a description being typed is kept through a fold', hidden && text.includes('typed on a phone'), { hidden, text: text.trim() })

  const dl = '[data-test=issues-detail] [data-test=issues-deadline]'
  await tap(p, dl)
  await p.type(dl, 'not a date')
  await tap(p, ROW.fields)
  const refused = await p.evaluate((sel) => ({
    invalid: document.querySelector(sel)?.getAttribute('aria-invalid'),
    shown: Boolean(document.querySelector('#issues-part-fields').getClientRects().length),
    expanded: document.querySelector('[data-test=issues-foldrow-fields]').getAttribute('aria-expanded'),
    focus: document.activeElement?.getAttribute('data-test'),
  }), dl)
  ok('9 the fields stay open while one holds a refused value, and it has the focus', refused.invalid === 'true' && refused.shown && refused.expanded === 'true' && refused.focus === 'issues-deadline', refused)
  await p.evaluate((sel) => { const el = document.querySelector(sel); el.value = ''; el.dispatchEvent(new Event('input', { bubbles: true })); el.dispatchEvent(new Event('change', { bubbles: true })) }, dl)

  await p.focus(ROW.desc)
  await p.keyboard.press('Enter')
  const byEnter = await p.$eval(ROW.desc, (b) => b.getAttribute('aria-expanded'))
  await p.keyboard.press('Space')
  const bySpace = await p.$eval(ROW.desc, (b) => b.getAttribute('aria-expanded'))
  const ring = await p.$eval(ROW.desc, (b) => b.matches(':focus-visible') && getComputedStyle(b).outlineStyle !== 'none')
  ok('10 the keyboard folds and opens a row (Enter, Space); the focus keeps its ring', byEnter === 'false' && bySpace === 'true' && ring, { byEnter, bySpace, ring })
  ok('11 no page errors', errors.length === 0, errors)
  await p.close()
}

/* right to left, and a screen turned past 820 px while a part is folded */
async function rtlTurnCase(browser, base, shot) {
  console.log('-- he 390x844, turned to 1024x768')
  const { p, errors, vp } = await openIssue(browser, base, { path: '/he/issues', title: 'RTL fold' })
  const m0 = await look(p)
  ok('12 he: <html dir=rtl>, the rows mirror (the triangle at the row\'s end, the left)', m0.dir === 'rtl' && both(m0, (r) => r.triAtEnd && r.h >= 44) && !m0.xScroll, m0)
  if (!m0.rows.desc) { await p.close(); return }
  await tap(p, ROW.desc)
  await p.screenshot({ path: `${shot}/spl-9794-phone-rtl-collapsed-390.png`, fullPage: true })
  /* the same touch screen turned: a change of isMobile would reload the page */
  await p.setViewport({ ...vp, width: 1024, height: 768 })
  const wide = await wait(p, () => !document.querySelector('[data-test=issues-foldrow-desc]') && document.querySelector('#issues-part-desc [data-test=issues-detail-rendered]')?.getClientRects().length > 0)
  await p.setViewport(vp)
  const back = await wait(p, () => document.querySelector('[data-test=issues-foldrow-desc]')?.getAttribute('aria-expanded') === 'false'
    && !document.querySelector('[data-test=issues-detail-rendered]')?.getClientRects().length)
  ok('13 turned past 820 px the description shows, no phone row; turned back it is folded again', wide && back, { wide, back })
  ok('14 no page errors', errors.length === 0, errors)
  await p.close()
}

/* SPL-9794 W2: a text being typed survives a turned screen, and a stored
   description that changes under the open editor (another person's edit,
   read back by this page's next save) never replaces what is typed */
const BODY = '[data-test=issues-detail-body]'
const typedText = (p) => p.evaluate((sel) => document.querySelector(sel)?.value ?? document.querySelector('[data-test=issues-detail-rendered]')?.textContent ?? '', BODY)
async function typedCase(browser, base) {
  console.log('-- typed text through a turn and a change from elsewhere 390x844')
  const title = 'Phone folds keep typing'
  const { p, errors, vp } = await openIssue(browser, base, { title })
  if (!(await p.$(ROW.desc))) { ok('15 the rows are there', false); await p.close(); return }
  await tap(p, '[data-test=issues-detail-rendered]')
  await p.waitForSelector(BODY, { visible: true, timeout: 5000 })
  await p.type(BODY, 'typed before a turn')
  await p.setViewport({ ...vp, width: 1024, height: 768 })
  const wide = await wait(p, () => !document.querySelector('[data-test=issues-foldrow-desc]'))
  const wideText = await typedText(p)
  await p.setViewport(vp)
  const back = await wait(p, () => Boolean(document.querySelector('[data-test=issues-foldrow-desc]')))
  const backText = await typedText(p)
  ok('15 a description being typed is kept through a turn past 820 px and back', wide && back && wideText.includes('typed before a turn') && backText.includes('typed before a turn'), { wide, back, wideText: wideText.trim(), backText: backText.trim() })

  if (!(await p.$(BODY))) await tap(p, '[data-test=issues-detail-rendered]')
  await p.waitForSelector(BODY, { visible: true, timeout: 5000 })
  await p.focus(BODY)
  await p.type(BODY, ' and still typing')
  const key = await p.$eval('[data-test=issues-detail-key]', (e) => e.textContent.trim())
  /* another tab stores a new description (the mock's fanout, spool-client-mock.mjs mockOnLive) */
  await p.evaluate((k, t) => {
    const now = new Date().toISOString()
    const bc = new BroadcastChannel('spool.mock.live')
    bc.postMessage({ type: 'issue', op: 'updated', tab: 'e2e', issue: { key: k, number: Number(k.split('-')[1]), title: t, description: 'changed elsewhere', kind: 'issue', status: 'todo', priority: 3, created_by: 'HUM-1', updated_by: 'HUM-1', created_at: now, updated_at: now } })
    bc.close()
  }, key, `${title}, elsewhere`)
  const adopted = await wait(p, (k) => [...document.querySelectorAll(`[data-key="${k}"]`)].some((e) => e.textContent.includes('elsewhere')), key)
  /* this page saves its title without leaving the editor: the answer carries the new description */
  await p.evaluate(() => {
    const el = document.querySelector('[data-test=issues-detail-title]')
    el.value = 'Phone folds keep typing, renamed'
    el.dispatchEvent(new Event('change', { bubbles: true }))
  })
  const saved = await wait(p, (k) => [...document.querySelectorAll(`[data-key="${k}"]`)].some((e) => e.textContent.includes('renamed')), key)
  const kept = await p.evaluate((sel) => ({ value: document.querySelector(sel)?.value ?? null, focused: document.activeElement?.matches(sel) ?? false }), BODY)
  ok('16 the stored description changes while it is edited: the editor stays, with the typed text', adopted && saved && kept.focused
    && Boolean(kept.value?.endsWith('typed before a turn and still typing')) && !kept.value.includes('changed elsewhere'), { adopted, saved, ...kept })
  ok('17 no page errors', errors.length === 0, errors)
  await p.close()
}

const shot = process.env.SHOT_DIR || mkdtempSync(join(tmpdir(), 'spl-e2e-'))
const server = await startServer()
const browser = await puppeteer.launch({ executablePath: process.env.CHROME_PATH || '/usr/bin/google-chrome', headless: true, args: CHROME_LAUNCH_ARGS })
try {
  for (const w of [390, 360]) await mainCase(browser, server.base, w, shot)
  await editsCase(browser, server.base)
  await rtlTurnCase(browser, server.base, shot)
  await typedCase(browser, server.base)
} finally {
  await browser.close()
  await server.stop()
}
const failed = results.filter((r) => !r.ok)
console.log(`\n${results.length - failed.length}/${results.length} passed (shots: ${shot})`)
process.exit(failed.length ? 1 : 0)
