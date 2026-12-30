// SPL-9233 (owner HUM-10, t1 c7702f57, msg 6a2e8d6c): "we need to add a
// collapsable section for new section for issues the attachments". The issue
// dialog lists every file of the issue, from its description and its comments,
// newest first, each once, with who and when; a file of a comment links to
// that comment; the section's own button attaches one; the X removes one. The
// list follows without a reload. It collapses with SPL-9230's control, and a
// reload keeps that; on a phone it is collapsed at first, and a file attached with
// its button opens it (SPL-9505).
//
//   BASE_URL=<generated bundle> pnpm run test:e2e issue-attachments
//   SHOT_DIR=<dir> ... keeps the screenshots there
import { mkdtempSync, writeFileSync } from 'node:fs'
import { tmpdir } from 'node:os'
import { join } from 'node:path'
import puppeteer from 'puppeteer-core'
import { startServer } from './lib/server.mjs'
import { CHROME_LAUNCH_ARGS, setPageViewport, applyViewport } from './lib/viewport.mjs'

const NAV_TIMEOUT = Number(process.env.NAV_TIMEOUT ?? 60000)
const DESKTOP = { width: 1440, height: 900 }
const TOGGLE = '[data-test=issues-fold-files]'
const LIST = '#issues-part-files'
const results = []
const ok = (name, pass, ev) => {
  results.push({ name, ok: pass })
  console.log(`  ${pass ? 'OK  ' : 'FAIL'} ${name}${ev === undefined ? '' : ' ' + JSON.stringify(ev)}`)
}
const tmp = mkdtempSync(join(tmpdir(), 'spl-e2e-'))
const shot = process.env.SHOT_DIR || tmp
const file = (name, text = name) => { const path = join(tmp, name); writeFileSync(path, text); return path }
const wait = (p, fn, ...args) => p.waitForFunction(fn, { timeout: 8000 }, ...args).then(() => true, () => false)

async function openPage(browser, base, vp, theme) {
  /* its own storage: what one case collapses is not stored for the next */
  const p = await (await browser.createBrowserContext()).newPage()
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
async function openNewIssue(p, title) {
  await p.click('[data-test=issues-new]')
  await p.waitForSelector('[data-test=issues-newrow-title]', { visible: true, timeout: 5000 })
  await p.type('[data-test=issues-new-attr_context]', 'why')
  await p.type('[data-test=issues-newrow-title]', title)
  await p.keyboard.press('Enter')
  const key = await p.waitForFunction((want) => {
    const row = [...document.querySelectorAll('[data-test=issues-row]')].find((r) => r.querySelector('.issues-title')?.textContent.trim() === want)
    return !document.querySelector('[data-test=issues-newrow]') && row ? row.getAttribute('data-key') : false
  }, { timeout: 5000 }, title).then((h) => h.jsonValue())
  await p.click(`[data-test=issues-row][data-key="${key}"] .issues-c-key`)
  await p.waitForSelector('[data-test=issues-comment-input]', { visible: true, timeout: 5000 })
}
async function pick(p, button, path) {
  const btn = await p.waitForSelector(button, { visible: true, timeout: 5000 })
  const [chooser] = await Promise.all([p.waitForFileChooser({ timeout: 5000 }), btn.click()])
  await chooser.accept([path])
}
async function attachToDescription(p, path) {
  await p.focus('[data-test=issues-detail-rendered]')
  await p.keyboard.press('Enter')
  await pick(p, '[data-test=issues-desc-attach]', path)
  await wait(p, () => (document.querySelector('[data-test=issues-detail-body]')?.value || '').includes('/v1/files/'))
  await p.$eval('[data-test=issues-detail-body]', (el) => el.blur())
}
async function attachToComment(p, path, text) {
  await pick(p, '[data-test=issues-comment-attach]', path)
  await p.waitForSelector('[data-test=issues-comment-file]', { visible: true, timeout: 5000 })
  await p.type('[data-test=issues-comment-input]', text)
  await p.keyboard.press('Enter')
}
const section = (p) => p.evaluate(() => ({
  count: document.querySelector('[data-test=issues-files-count]')?.textContent.trim() ?? null,
  attach: Boolean(document.querySelector('[data-test=issues-files-attach]')?.getClientRects().length),
  expanded: document.querySelector('[data-test=issues-fold-files]')?.getAttribute('aria-expanded') ?? null,
  listH: Math.round(document.querySelector('#issues-part-files')?.getBoundingClientRect().height ?? -1),
  rows: [...document.querySelectorAll('[data-test=issues-files-row]')].map((r) => ({
    name: r.querySelector('.file-card__meta div')?.textContent.trim(),
    size: r.querySelector('.file-card__meta small')?.textContent.trim(),
    who: r.querySelector('[data-test=issues-files-who]')?.textContent.trim(),
    when: r.querySelector('[data-test=issues-files-when]')?.textContent.trim(),
    desc: Boolean(r.querySelector('[data-test=issues-files-in-desc]')),
    link: r.querySelector('[data-test=issues-files-comment]')?.getAttribute('href') ?? '',
    download: Boolean(r.querySelector('a[download]')),
  })),
}))
const counts = (p, n) => wait(p, (want) => document.querySelector('[data-test=issues-files-count]')?.textContent.trim() === want, String(n))
const names = (s) => s.rows.map((r) => r.name)

async function listCase(browser, base) {
  console.log('-- 1440x900: the list follows the issue')
  const { p, errors } = await openPage(browser, base, DESKTOP, 'light')
  await openNewIssue(p, 'Every file of an issue')
  const there = await counts(p, 0)
  const s0 = await section(p)
  ok('1 no file: the heading with 0 and the attach button, no empty box', there && s0.attach && s0.expanded === 'true' && s0.listH === 0, s0)
  if (!there) { await p.close(); return } /* the red control on a tree without the section ends here */

  await attachToDescription(p, file('in-description.txt'))
  const d = await counts(p, 1)
  const s1 = await section(p)
  ok('2 a file attached to the description shows at once, marked so', d && names(s1)[0] === 'in-description.txt' && s1.rows[0].desc && !s1.rows[0].link, s1.rows)

  await attachToComment(p, file('in-comment.txt'), 'see the file')
  const c = await counts(p, 2)
  const s2 = await section(p)
  ok('3 one in a comment too: both are listed, the newest first', c && names(s2).join() === 'in-comment.txt,in-description.txt', names(s2))
  ok('4 each says its size, who and when, and downloads', s2.rows.every((r) => r.size && r.who && /^\d{4}-\d\d-\d\d \d\d:\d\d/.test(r.when) && r.download), s2.rows)

  await p.evaluate(() => document.querySelector('[data-test=issues-detail]').scrollIntoView())
  await p.click('[data-test=issues-files-comment]')
  const marked = await wait(p, () => {
    const el = document.querySelector('[data-test=issues-comment].search-focus')
    const r = el?.getBoundingClientRect()
    return Boolean(el && el.innerText.includes('see the file') && r.top >= 0 && r.bottom <= innerHeight)
  })
  ok('5 its link goes to that comment, in the dialog', marked && /\/m\/[0-9a-f-]{36}$/.test(s2.rows[0].link) && new URL(p.url()).pathname.endsWith('/issues'), { link: s2.rows[0].link, url: p.url() })

  await pick(p, '[data-test=issues-files-attach]', file('from-section.txt'))
  const a = await counts(p, 3)
  const s3 = await section(p)
  ok('6 the section\'s own button attaches a file, first in the list', a && names(s3)[0] === 'from-section.txt', names(s3))

  await attachToComment(p, file('in-comment.txt'), 'the same file again')
  await wait(p, () => [...document.querySelectorAll('[data-test=issues-comment]')].some((x) => x.innerText.includes('the same file again')))
  const s4 = await section(p)
  ok('7 the same file in a second comment is listed once', s4.count === '3' && names(s4).filter((n) => n === 'in-comment.txt').length === 1, names(s4))

  const removeOf = (name) => p.evaluate((want) => {
    const r = [...document.querySelectorAll('[data-test=issues-files-row]')].find((x) => x.innerText.includes(want))
    const x = [...(r?.querySelectorAll('[data-testid=file-remove]') || [])].find((b) => b.getClientRects().length)
    x?.click()
    return Boolean(x)
  }, name)
  const x1 = await removeOf('in-description.txt')
  await p.waitForSelector('[data-testid=file-remove-confirm]', { visible: true, timeout: 5000 }).then((b) => b.click(), () => null)
  const gone = await counts(p, 2)
  const s5 = await section(p)
  const text = await p.$eval('[data-test=issues-description]', (el) => el.innerText)
  ok('8 the X takes a file off the issue, and its link out of the description', x1 && gone && !names(s5).includes('in-description.txt') && !text.includes('in-description.txt'), { x1, names: names(s5), text })
  ok('9 no page errors', errors.length === 0, errors)
  await p.close()
}

/* review W2: what the section says of one issue is not said of the next one
   opened. A subtask's row opens it in place of its parent, the dialog stays. */
async function switchCase(browser, base) {
  console.log('-- 1440x900: from one open issue to another')
  const { p, errors } = await openPage(browser, base, DESKTOP, 'light')
  await openNewIssue(p, 'The parent')
  if (!(await counts(p, 0))) { ok('16 the section is there', false); await p.close(); return }
  await p.click('[data-test=issues-subtask-open]')
  await p.waitForSelector('[data-test=issues-subtask-input]', { visible: true, timeout: 5000 })
  await p.type('[data-test=issues-subtask-input]', 'The child')
  await p.click('[data-test=issues-subtask-add]')
  const row = await p.waitForSelector('[data-test=issues-subtask]', { visible: true, timeout: 5000 })
  await wait(p, () => !document.querySelector('[data-test=issues-subtask-form]')?.getClientRects().length)
  /* the file dialog closed with nothing: the section says so */
  await p.$eval('[data-test=issues-files-attach-input]', (el) => el.dispatchEvent(new Event('cancel')))
  const NOTICE = '[data-test=issues-files] [data-testid=attach-nothing]'
  const said = await wait(p, (sel) => Boolean(document.querySelector(sel)), NOTICE)
  await row.click()
  const moved = await wait(p, () => document.querySelector('[data-test=issues-detail-title]')?.value === 'The child')
  await counts(p, 0)
  const still = await p.evaluate((sel) => Boolean(document.querySelector(sel)), NOTICE)
  ok('16 a notice of one issue is gone when its subtask is opened from it', said && moved && !still, { said, moved, still })
  ok('17 no page errors', errors.length === 0, errors)
  await p.close()
}

async function foldCase(browser, base, theme) {
  console.log(`-- 1440x900 ${theme}: collapse`)
  const { p, errors } = await openPage(browser, base, DESKTOP, theme)
  await openNewIssue(p, `Collapse the attachments ${theme}`)
  if (!(await p.waitForSelector(TOGGLE, { visible: true, timeout: 5000 }).catch(() => null))) { ok(`10 ${theme}: the control is there`, false); await p.close(); return }
  await attachToDescription(p, file(`desc-${theme}.txt`))
  await attachToComment(p, file(`comment-${theme}.txt`), 'a file')
  await counts(p, 2)
  await p.screenshot({ path: `${shot}/spl-9233-open-1440-${theme}.png` })
  await p.focus(TOGGLE)
  await p.keyboard.press('Enter')
  await wait(p, () => !document.querySelector('[data-test=issues-files-row]'))
  const s = await section(p)
  await p.screenshot({ path: `${shot}/spl-9233-collapsed-1440-${theme}.png` })
  ok(`10 ${theme}: collapsed: the heading, its count and the button stay, the list goes`, s.expanded === 'false' && s.count === '2' && s.attach && s.listH === 0 && !s.rows.length, s)
  await gotoIssues(p, base, DESKTOP)
  await openNewIssue(p, `After the reload ${theme}`)
  await p.waitForSelector(TOGGLE, { visible: true, timeout: 5000 })
  ok(`11 ${theme}: a reload keeps it collapsed`, (await section(p)).expanded === 'false')
  for (const part of ['desc', 'fields']) await p.click(`[data-test=issues-fold-${part}]`)
  const away = await wait(p, () => !document.querySelector('[data-test=issues-files]').getClientRects().length)
  await p.click('[data-test=issues-fold-fields]')
  const back = await wait(p, () => document.querySelector('[data-test=issues-files]').getClientRects().length > 0)
  ok(`12 ${theme}: away while the discussion fills the dialog, back with either part`, away && back, { away, back })
  ok(`13 ${theme}: no page errors`, errors.length === 0, errors)
  await p.close()
}

async function phoneCase(browser, base) {
  console.log('-- 390x844')
  const vp = { width: 390, height: 844 }
  const { p } = await openPage(browser, base, vp, 'light')
  await p.click('[data-test=issues-new]')
  await p.waitForSelector('[data-test=issues-detail-title]', { visible: true, timeout: 5000 })
  await p.type('[data-test=issues-new-attr_context]', 'why')
  await p.type('[data-test=issues-detail-title]', 'phone')
  await p.click('[data-test=issues-create]')
  if (!(await counts(p, 0))) { ok('14 390: the section is there', false); await p.close(); return }
  const s0 = await section(p)
  await pick(p, '[data-test=issues-files-attach]', file('phone.txt'))
  await counts(p, 1)
  const s1 = await section(p)
  await p.$eval('[data-test=issues-files]', (el) => el.scrollIntoView({ block: 'center' }))
  await p.screenshot({ path: `${shot}/spl-9233-attached-390.png` })
  ok('14 390: collapsed at first, a file added there opens it (SPL-9505)', s0.expanded === 'false' && s1.expanded === 'true' && s1.count === '1' && names(s1).join() === 'phone.txt', { s0, s1 })
  await p.waitForSelector(`${LIST} [data-test=issues-files-row]`, { visible: true, timeout: 5000 }).catch(() => null)
  const s2 = await section(p)
  const box = await p.evaluate((t) => {
    const size = (sel) => { const r = document.querySelector(sel).getBoundingClientRect(); return [Math.round(r.width), Math.round(r.height)] }
    return { toggle: size(t), attach: size('[data-test=issues-files-attach]'), xScroll: document.documentElement.scrollWidth > innerWidth }
  }, TOGGLE)
  await p.$eval('[data-test=issues-files]', (el) => el.scrollIntoView({ block: 'center' }))
  await p.screenshot({ path: `${shot}/spl-9233-open-390.png` })
  ok('15 390: opened it lists the file; 44 px targets; no sideways scroll', names(s2).join() === 'phone.txt' && [...box.toggle, ...box.attach].every((n) => n >= 44) && !box.xScroll, { names: names(s2), box })
  await p.close()
}

const server = await startServer()
const browser = await puppeteer.launch({ executablePath: process.env.CHROME_PATH || '/usr/bin/google-chrome', headless: true, args: CHROME_LAUNCH_ARGS })
try {
  await listCase(browser, server.base)
  await switchCase(browser, server.base)
  for (const theme of ['light', 'dark']) await foldCase(browser, server.base, theme)
  await phoneCase(browser, server.base)
} finally {
  await browser.close()
  await server.stop()
}
const failed = results.filter((r) => !r.ok)
console.log(`\n${results.length - failed.length}/${results.length} passed (shots: ${shot})`)
process.exit(failed.length ? 1 : 0)
