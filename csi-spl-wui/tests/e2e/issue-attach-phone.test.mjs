// SPL-9505 (owner HUM-10, t1 3217abc3, msgs 8a59abde, f049e90e, 38eeb874):
// "Attaching files on mobile does not work ... for issues only ... I used the
// attachment button". On a phone (390 px, touch) an open issue has four
// paperclips; a file from each is on the issue, and the person sees it:
//   dock         the bar's own: the file goes up as a comment (it was refused)
//   comment      the pick focuses the box, so Enter or a tap elsewhere sends it
//   description  a pick delivered seconds after the picker closed, the editor
//                left meanwhile: its link is in the saved text all the same
//   attachments  the collapsed section opens and lists the file
//
//   BASE_URL=<generated bundle> pnpm run test:e2e issue-attach-phone
//   SHOT_DIR=<dir> ... keeps the screenshots there
import { mkdtempSync, writeFileSync } from 'node:fs'
import { tmpdir } from 'node:os'
import { join } from 'node:path'
import puppeteer from 'puppeteer-core'
import { startServer } from './lib/server.mjs'
import { CHROME_LAUNCH_ARGS, setPageViewport, applyViewport } from './lib/viewport.mjs'

const NAV_TIMEOUT = Number(process.env.NAV_TIMEOUT ?? 60000)
const VP = { width: 390, height: 844, isMobile: true, hasTouch: true }
const DOCK = 'form.composer.omnibox--global'
const results = []
const ok = (name, pass, ev) => {
  results.push({ name, ok: pass })
  console.log(`  ${pass ? 'OK  ' : 'FAIL'} ${name}${ev === undefined ? '' : ' ' + JSON.stringify(ev)}`)
}
const tmp = mkdtempSync(join(tmpdir(), 'spl-e2e-'))
const shot = process.env.SHOT_DIR || tmp
/* about the size of a phone's photo */
const FILE = join(tmp, 'made-up-photo.bin')
writeFileSync(FILE, Buffer.alloc(5 * 1024 * 1024, 7))
const NAME = 'made-up-photo.bin'
/* true or false: only for a wait whose answer is part of a check */
const wait = (p, fn, ...args) => p.waitForFunction(fn, { timeout: 8000 }, ...args).then(() => true, () => false)
/* a step the case cannot go on without: a timeout throws and names it */
const must = (p, what, fn, ...args) => p.waitForFunction(fn, { timeout: 8000 }, ...args)
  .catch((e) => { throw new Error(`openIssue: waited for ${what}: ${e && e.message}`) })

async function openIssue(browser, base, theme, title) {
  const p = await (await browser.createBrowserContext()).newPage()
  await setPageViewport(p, VP)
  const errors = []
  p.on('pageerror', (e) => errors.push(String(e && e.message)))
  await p.evaluateOnNewDocument((t) => {
    try {
      localStorage.setItem('spool.mock.session', JSON.stringify({ hum: 'HUM-1', email: 'dev@example.com', name: 'FirstName LastName', t: 't1' }))
      localStorage.setItem('spool-theme', t)
    } catch { /* private mode */ }
  }, theme)
  const res = await p.goto(base + '/issues', { waitUntil: 'networkidle2', timeout: NAV_TIMEOUT })
  if (!res?.ok()) throw new Error(`openIssue: GET /issues answered ${res ? res.status() : 'nothing'}`)
  await applyViewport(p, VP)
  await (await p.waitForSelector('[data-test=issues-new]', { visible: true, timeout: NAV_TIMEOUT })).tap()
  await p.waitForSelector('[data-test=issues-detail-title]', { visible: true, timeout: 5000 })
  await p.type('[data-test=issues-detail-title]', title)
  /* the lazy Discussions block (pages/issues.vue:805) sits above Create (:807)
     and pushes it down 155 px when it arrives: a tap in that moment lands on
     the block's heading and no issue is created */
  await must(p, 'the Discussions block above Create to be in place', () => document.querySelector('[data-test=issues-detail] [data-test=issue-discussions]')?.getBoundingClientRect().height > 0)
  await (await p.waitForSelector('[data-test=issues-create]')).tap()
  await must(p, `the created issue "${title}" to be shown`, (name) => {
    const key = document.querySelector('[data-test=issues-detail-key]')?.textContent.trim()
    return Boolean(key && new URL(location.href).searchParams.get('issue') === key
      && document.querySelector('[data-test=issues-detail-title]')?.value === name
      && document.querySelector('[data-test=issues-detail-rendered]')?.getBoundingClientRect().height > 0)
  }, title)
  await must(p, 'its Attachments section to count 0 files', () => document.querySelector('[data-test=issues-files-count]')?.textContent.trim() === '0')
  return { p, errors }
}
async function tap(p, sel) {
  const el = await p.waitForSelector(sel, { visible: true, timeout: 5000 })
  await el.evaluate((e) => e.scrollIntoView({ block: 'center' }))
  await el.tap()
}
async function chooser(p, sel) {
  const [c] = await Promise.all([p.waitForFileChooser({ timeout: 5000 }), tap(p, sel)])
  return c
}
/* the file's card, in the part of the page the person looks at */
const cardSeen = (p, within) => wait(p, (sel, name) => {
  const el = [...document.querySelectorAll(sel)].find((x) => x.innerText.includes(name))
  const r = el?.getBoundingClientRect()
  return Boolean(r && r.height > 0 && r.top < innerHeight && r.bottom > 0)
}, within, NAME)
const snap = (p, name) => p.screenshot({ path: `${shot}/spl-9505-${name}.png` })

async function dockCase(browser, base, theme) {
  const { p, errors } = await openIssue(browser, base, theme, `Dock ${theme}`)
  await (await chooser(p, `${DOCK} [data-testid=attach]`)).accept([FILE])
  await p.waitForSelector(`${DOCK} [data-test=composer-remove-file]`, { visible: true, timeout: 5000 })
  await p.tap(`${DOCK} [data-testid=send]`)
  const seen = await cardSeen(p, '[data-test=issues-comment]')
  const s = await p.evaluate((dock) => ({
    left: document.querySelectorAll(`${dock} [data-test=composer-remove-file]`).length,
    count: document.querySelector('[data-test=issues-files-count]')?.textContent.trim(),
  }), DOCK)
  await snap(p, `dock-390-${theme}`)
  ok(`1 dock ${theme}: a file with no text goes up as a comment, on screen, and the dock is empty`, seen && s.left === 0, { seen, ...s })
  ok(`2 dock ${theme}: no page errors`, errors.length === 0, errors)
  await p.close()
}

async function commentCase(browser, base, theme) {
  const { p, errors } = await openIssue(browser, base, theme, `Comment ${theme}`)
  /* the paperclip first: a finger on it leaves the box without the focus */
  await (await chooser(p, '[data-test=issues-comment-attach]')).accept([FILE])
  await p.waitForSelector('[data-test=issues-comment-file]', { visible: true, timeout: 5000 })
  const focused = await wait(p, () => document.activeElement?.getAttribute('data-test') === 'issues-comment-input')
  await p.evaluate(() => document.activeElement?.blur()) /* a tap elsewhere */
  const sent = await cardSeen(p, '[data-test=issues-comment]')
  const chips = await p.$$eval('[data-test=issues-comment-file]', (x) => x.length)
  await snap(p, `comment-390-${theme}`)
  ok(`3 comment ${theme}: the pick focuses the box, leaving it sends the file`, focused && sent && chips === 0, { focused, sent, chips })
  ok(`4 comment ${theme}: no page errors`, errors.length === 0, errors)
  await p.close()
}

async function descCase(browser, base, theme) {
  const { p, errors } = await openIssue(browser, base, theme, `Description ${theme}`)
  await tap(p, '[data-test=issues-detail-rendered]')
  const c = await chooser(p, '[data-test=issues-desc-attach]')
  /* the picker is gone and the page has the focus, but no `change` yet: once
     the page stops waiting for it, a tap elsewhere closes the editor */
  await p.evaluate(() => window.dispatchEvent(new Event('focus')))
  await p.waitForSelector('[data-test=issues-description] [data-testid=attach-nothing]', { visible: true, timeout: 5000 })
  await p.evaluate(() => document.activeElement?.blur())
  const closed = await wait(p, () => !document.querySelector('[data-test=issues-detail-body]'))
  await c.accept([FILE])
  const linked = await cardSeen(p, '[data-test=issues-desc-file]')
  await p.$eval('[data-test=issues-description]', (el) => el.scrollIntoView({ block: 'center' }))
  await snap(p, `description-390-${theme}`)
  ok(`5 description ${theme}: a pick that comes after the editor closed is in the description`, closed && linked, { closed, linked })
  ok(`6 description ${theme}: no page errors`, errors.length === 0, errors)
  await p.close()
}

async function sectionCase(browser, base, theme) {
  const { p, errors } = await openIssue(browser, base, theme, `Attachments ${theme}`)
  const expanded = () => p.$eval('[data-test=issues-fold-files]', (el) => el.getAttribute('aria-expanded'))
  const before = await expanded()
  await (await chooser(p, '[data-test=issues-files-attach]')).accept([FILE])
  const listed = await cardSeen(p, '#issues-part-files [data-test=issues-files-row]')
  const after = await expanded()
  await snap(p, `attachments-390-${theme}`)
  ok(`7 attachments ${theme}: collapsed at first, a file attached there opens it and is listed`, before === 'false' && after === 'true' && listed, { before, after, listed })
  ok(`8 attachments ${theme}: no page errors`, errors.length === 0, errors)
  await p.close()
}

const server = await startServer()
const browser = await puppeteer.launch({ executablePath: process.env.CHROME_PATH || '/usr/bin/google-chrome', headless: true, args: CHROME_LAUNCH_ARGS })
try {
  /* each case has its own storage and page: a theme's four run side by side */
  for (const theme of ['light', 'dark']) {
    await Promise.all([dockCase, commentCase, descCase, sectionCase].map((run) => run(browser, server.base, theme)
      .catch((e) => ok(`${run.name} ${theme} ran to its end`, false, String(e && e.message).slice(0, 200)))))
  }
} finally {
  await browser.close()
  await server.stop()
}
const failed = results.filter((r) => !r.ok)
console.log(`\n${results.length - failed.length}/${results.length} passed (shots: ${shot})`)
process.exit(failed.length ? 1 : 0)
