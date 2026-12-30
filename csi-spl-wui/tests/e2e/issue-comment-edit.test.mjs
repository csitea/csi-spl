// CLE-77786 (owner, prd t1 topic 110d842c): an issue comment is a message card
// like any other, so its author should reach the same affordances a channel
// message has, and the box should save like the issue description does.
//
// In a real browser on the mock tenant, 1440 px:
//   - typing a comment and clicking ELSEWHERE (blur) posts it - not only Enter,
//     mirroring the issue description autosave
//   - right-click on a comment opens the shared card menu WITH Edit (and Delete)
//   - double-click on a comment opens its editor in place
//
// HUM-10 (t1 43ebdf0b): files in the comment box and the description, as in
// the message composer:
//   - B1 a file pasted (Ctrl+V: a clipboard holding a File) into the comment
//     box attaches it; Enter posts the comment with it, and its picture opens
//   - B2 the comment box's attach button picks a file the same way
//   - D1 a file pasted into the description editor is stored and named in the
//     description; the saved description shows it, and it opens
//   - D2 the description's attach button does the same
//   CONTROL: with the fix reverted the boxes have no attach button and a paste
//   attaches nothing, so B1, B2, D1 and D2 fail.
//
// SPL-6480 (HUM-24, csitea 5c9dcfe7: "the menu is inactive"): the issue is a
// modal above 820 px and the card menu is teleported to <body> under it, so
// its entries were in the DOM (A3 passed) but nothing could be clicked:
//   - A5 the menu's Edit is the topmost element at its own centre, and a
//     click there opens the comment's editor
//   - A6 the edit saves on Enter and the comment shows the "edited" mark
//   CONTROL: without useInModal in MessageMenu.vue the dialog covers the menu,
//   elementFromPoint hits the dialog, and A5 and A6 fail.
//
// CONTROL: on the build before this change the comment MessageCard got no
// :editable, so the menu had no Edit item and double-click did nothing; and the
// box saved only on Enter, so the blur check posted nothing. All three fail.
//
// Run:
//   node tests/e2e/issue-comment-edit.test.mjs
//   BASE_URL=<generated bundle> node tests/e2e/issue-comment-edit.test.mjs   # what CI does
import { createRequire } from 'node:module'
import { mkdtempSync, writeFileSync } from 'node:fs'
import { tmpdir } from 'node:os'
import { join } from 'node:path'
import { pathToFileURL } from 'node:url'
import { startServer } from './lib/server.mjs'
import { CHROME_LAUNCH_ARGS } from './lib/viewport.mjs'

const NAV_TIMEOUT = Number(process.env.NAV_TIMEOUT ?? 60000)
const COMMENT = '[data-test=issues-comment]'
const INPUT = '[data-test=issues-comment-input]'

/* a real 1x1 PNG: the card previews it only when the magic bytes say picture */
const PNG_B64 = 'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg=='
const DESC = '[data-test=issues-detail-body]'
const DESC_VIEW = '[data-test=issues-detail-rendered]'

const results = []
const ok = (name, pass, ev) => {
  results.push({ name, ok: pass })
  console.log(`  ${pass ? 'OK  ' : 'FAIL'} ${name}${ev === undefined ? '' : ' ' + JSON.stringify(ev)}`)
}
const sleep = (ms) => new Promise((r) => setTimeout(r, ms))

async function launch() {
  const require = createRequire(import.meta.url)
  for (const spec of [process.env.PUPPETEER_CORE, 'puppeteer-core'].filter(Boolean)) {
    try {
      const href = spec.startsWith('/') ? pathToFileURL(spec).href : pathToFileURL(require.resolve(spec)).href
      const mod = await import(href)
      const puppeteer = mod.default ?? mod
      return puppeteer.launch({
        executablePath: process.env.CHROME_PATH || '/usr/bin/google-chrome',
        headless: true, defaultViewport: null, args: CHROME_LAUNCH_ARGS,
      })
    } catch { /* try the next spec */ }
  }
  throw new Error('puppeteer-core not resolvable: set PUPPETEER_CORE')
}

const commentShown = (p, text) => p.waitForFunction(
  (sel, t) => [...document.querySelectorAll(sel)].some((c) => c.innerText.includes(t)),
  { timeout: 8000 }, COMMENT, text,
).then(() => true).catch(() => false)

/* the desktop create flow (issue-dock-comment.test.mjs), then the issue is open
   with its discussion box on screen */
async function createIssue(p, title) {
  await p.click('[data-test=issues-new]')
  await p.waitForSelector('[data-test=issues-newrow-title]', { visible: true, timeout: 8000 })
  await p.type('[data-test=issues-new-attr_context]', 'why')
  await p.type('[data-test=issues-newrow-title]', title)
  await p.keyboard.press('Enter')
  const key = await p.waitForFunction((want) => {
    const r = [...document.querySelectorAll('[data-test=issues-row]')].find((x) => x.querySelector('.issues-title')?.textContent.trim() === want)
    return r ? r.getAttribute('data-key') : false
  }, { timeout: 8000 }, title).then((h) => h.jsonValue())
  await p.click(`[data-test=issues-row][data-key="${key}"] .issues-c-key`)
  await p.waitForSelector(INPUT, { timeout: 8000 })
  await sleep(400)
  return key
}

/** Ctrl+V of a clipboard that holds one file, on the element `sel`. */
const pasteFile = (p, sel, name, b64, type) => p.evaluate((sel, name, b64, type) => {
  const el = document.querySelector(sel)
  if (!el) return false
  el.focus()
  const bytes = Uint8Array.from(atob(b64), (c) => c.charCodeAt(0))
  const dt = new DataTransfer()
  dt.items.add(new File([bytes], name, { type }))
  return !el.dispatchEvent(new ClipboardEvent('paste', { clipboardData: dt, bubbles: true, cancelable: true }))
}, sel, name, b64, type)

/** click `button` and answer its file dialog with `path` */
async function pickWith(p, button, path) {
  const btn = await p.$(button)
  if (!btn) return false
  const [chooser] = await Promise.all([p.waitForFileChooser({ timeout: 5000 }), btn.click()])
  await chooser.accept([path])
  return true
}

/** the nth-from-last comment card shows a file named `name` */
const commentHasFile = (p, name) => p.waitForFunction((sel, name) => {
  const cards = [...document.querySelectorAll(sel)]
  return cards.some((c) => c.querySelector('.file-card') && c.innerText.includes(name))
}, { timeout: 8000 }, COMMENT, name).then(() => true).catch(() => false)

/** a picture card under `scope` opens the viewer on a click, then closes */
async function pictureOpens(p, scope) {
  const sel = `${scope} [data-test=file-preview]`
  await p.waitForSelector(sel, { visible: true, timeout: 8000 }).catch(() => null)
  const all = await p.$$(sel)
  const btn = all[all.length - 1]
  if (!btn) return false
  await btn.click()
  const open = await p.waitForSelector('[data-test=file-viewer] img', { visible: true, timeout: 5000 }).then(() => true).catch(() => false)
  if (open) await p.click('[data-testid=ui-dialog-close]').catch(() => {})
  await p.waitForSelector('[data-test=file-viewer]', { hidden: true, timeout: 3000 }).catch(() => {})
  return open
}

/** dispatch a real bubbling mouse event on the nth comment card. */
const fireOnComment = (p, type, idx = 0) => p.evaluate((sel, type, idx) => {
  const c = document.querySelectorAll(sel)[idx]
  if (!c) return false
  const r = c.getBoundingClientRect()
  c.dispatchEvent(new MouseEvent(type, { bubbles: true, cancelable: true, button: 0, clientX: Math.round(r.left + 20), clientY: Math.round(r.top + 10) }))
  return true
}, COMMENT, type, idx)

/* Double-click the nth comment's BODY. The event's target is the rendered text
   element (a body child), exactly as a real double-click lands - puppeteer's
   clickCount:2 does not emit a `dblclick` in headless Chrome, so this fires the
   real DOM event the card listens for. */
const dblClickCommentBody = (p, idx = 0) => p.evaluate((sel, idx) => {
  const c = document.querySelectorAll(sel)[idx]
  const body = c?.querySelector('[data-testid=card-body]')
  if (!body) return false
  const target = body.querySelector('*') || body
  target.dispatchEvent(new MouseEvent('dblclick', { bubbles: true, cancelable: true, button: 0 }))
  return true
}, COMMENT, idx)

const server = await startServer()
const browser = await launch()
try {
  /* warm the dev server's chunks: a cold nuxi dev can fail the first dynamic
     import (issue-dock-comment.test.mjs does the same) */
  {
    const w = await browser.newPage()
    await w.goto(`${server.base}/issues`, { waitUntil: 'networkidle2', timeout: NAV_TIMEOUT }).catch(() => {})
    await w.waitForSelector('[data-test=issues-page]', { timeout: NAV_TIMEOUT }).catch(() => {})
    await sleep(300)
    await w.close()
  }
  const p = await browser.newPage()
  const errors = []
  p.on('pageerror', (e) => errors.push(String(e).slice(0, 200)))
  p.setDefaultNavigationTimeout(NAV_TIMEOUT)
  await p.setViewport({ width: 1440, height: 900 })
  await p.goto(`${server.base}/issues`, { waitUntil: 'networkidle2', timeout: NAV_TIMEOUT })
  await p.waitForSelector('[data-test=issues-page]', { visible: true, timeout: NAV_TIMEOUT })
  await sleep(400)
  await createIssue(p, 'Comment affordances')

  /* seed one comment (the Enter path, which always worked) to act on later */
  const seed = `seed comment ${Date.now()}`
  await p.focus(INPUT)
  await p.type(INPUT, seed)
  await p.keyboard.press('Enter')
  ok('seed comment posts on Enter', await commentShown(p, seed))

  /* ---- A1: a comment saves when the box loses focus (a click elsewhere) ---- */
  const blurNote = `blur comment ${Date.now()}`
  await p.focus(INPUT)
  await p.type(INPUT, blurNote)
  await p.$eval(INPUT, (el) => el.blur())
  const blurShown = await commentShown(p, blurNote)
  const emptied = await p.$eval(INPUT, (el) => el.value === '')
  ok('A1 comment posts on blur (click elsewhere), not only Enter', blurShown, { blurShown })
  ok('A1 the box empties after the blur post', emptied, { emptied })

  /* two comments now (seed + blur). A3 and A4 act on SEPARATE cards, and A4
     runs first: opening one card's editor must not decide the other card's
     menu, and the right-click menu is only asked once no editor is open. */
  await p.waitForFunction((sel) => document.querySelectorAll(sel).length >= 2, { timeout: 5000 }, COMMENT).catch(() => {})
  const nComments = await p.$$eval(COMMENT, (els) => els.length)
  ok('two comments are on screen', nComments >= 2, { nComments })

  /* ---- A4: double-click the first comment opens its editor in place ---- */
  await dblClickCommentBody(p, 0)
  const editBox = await p.waitForFunction(
    (sel) => document.querySelectorAll(`${sel}`)[0]?.querySelector('[data-test=msg-edit-box]'),
    { timeout: 5000 }, COMMENT,
  ).then(() => true).catch(() => false)
  ok('A4 double-click opens the comment editor', editBox)

  /* ---- A3: right-click the SECOND comment -> the shared card menu, with Edit ---- */
  await fireOnComment(p, 'contextmenu', 1)
  const menuUp = await p.waitForSelector('[data-testid=msg-menu]', { timeout: 5000 }).then(() => true).catch(() => false)
  const hasEdit = await p.evaluate(() => !!document.querySelector('[data-testid=msg-menu-edit]'))
  const hasDelete = await p.evaluate(() => !!document.querySelector('[data-testid=msg-menu-delete]'))
  ok('A3 right-click opens the shared card menu', menuUp)
  ok('A3 the menu offers Edit on the author\'s own comment', hasEdit, { hasEdit })
  ok('A2/A3 the menu offers Delete too', hasDelete, { hasDelete })

  /* ---- A5: the menu sits OVER the issue modal: Edit is clickable ---- */
  const editAt = await p.evaluate(() => {
    const item = document.querySelector('[data-testid=msg-menu-edit]')
    if (!item) return null
    const r = item.getBoundingClientRect()
    const x = r.left + r.width / 2, y = r.top + r.height / 2
    const top = document.elementFromPoint(x, y)
    return { x, y, onTop: Boolean(top && (item.contains(top) || top === item)), hit: top ? top.className || top.tagName : '' }
  })
  ok('A5 the menu\'s Edit is on top of the issue dialog', Boolean(editAt && editAt.onTop), editAt)
  if (editAt) await p.mouse.click(editAt.x, editAt.y)
  const editor1 = await p.waitForFunction(
    (sel) => document.querySelectorAll(sel)[1]?.querySelector('[data-test=msg-edit-box]'),
    { timeout: 5000 }, COMMENT,
  ).then(() => true).catch(() => false)
  ok('A5 a click on Edit opens the comment editor', editor1)

  /* ---- A6: Enter saves the edit, the comment shows the edited mark ---- */
  const edited = `edited comment ${Date.now()}`
  if (editor1) {
    await p.evaluate((sel, text) => {
      const el = document.querySelectorAll(sel)[1].querySelector('[data-test=msg-edit-box]')
      el.focus()
      el.value = text
      el.dispatchEvent(new Event('input', { bubbles: true }))
    }, COMMENT, edited)
    await p.keyboard.press('Enter')
  }
  const marked = await p.waitForFunction((sel, text) => {
    const c = document.querySelectorAll(sel)[1]
    return Boolean(c && c.innerText.includes(text) && c.querySelector('[data-test=msg-edited]') && !c.querySelector('[data-test=msg-edit-box]'))
  }, { timeout: 8000 }, COMMENT, edited).then(() => true).catch(() => false)
  ok('A6 the saved comment shows its new text and the edited mark', marked)

  /* ---- B/D: files, on a fresh issue (A3's Escape may have closed the pane) ---- */
  await p.goto(`${server.base}/issues`, { waitUntil: 'networkidle2', timeout: NAV_TIMEOUT })
  await p.waitForSelector('[data-test=issues-page]', { visible: true, timeout: NAV_TIMEOUT })
  await sleep(400)
  await createIssue(p, 'Files in an issue')

  /* ---- B1: Ctrl+V of a file in the comment box attaches it ---- */
  const tmp = mkdtempSync(join(tmpdir(), 'issue-files-'))
  const shot = `paste-shot-${Date.now()}.png`
  const pasted = await pasteFile(p, INPUT, shot, PNG_B64, 'image/png')
  const chip = await p.waitForFunction((n) => [...document.querySelectorAll('[data-test=issues-comment-file]')].some((c) => c.textContent.includes(n)),
    { timeout: 5000 }, shot).then(() => true).catch(() => false)
  ok('B1 a pasted file is attached to the comment box (not pasted as text)', pasted && chip, { pasted, chip })
  await p.focus(INPUT).catch(() => {})
  await p.keyboard.press('Enter')
  const b1Posted = await commentHasFile(p, shot)
  ok('B1 the posted comment carries the pasted file', b1Posted)
  const b1Opens = b1Posted && await pictureOpens(p, COMMENT)
  ok('B1 the comment\'s picture opens', b1Opens)

  /* ---- B2: the comment box's attach button ---- */
  const docName = `attach-note-${Date.now()}.txt`
  const docPath = join(tmp, docName)
  writeFileSync(docPath, 'an attached note\n')
  const picked = await pickWith(p, '[data-test=issues-comment-attach]', docPath).catch(() => false)
  const chip2 = await p.waitForFunction((n) => [...document.querySelectorAll('[data-test=issues-comment-file]')].some((c) => c.textContent.includes(n)),
    { timeout: 5000 }, docName).then(() => true).catch(() => false)
  ok('B2 the comment box has an attach button that picks a file', picked && chip2, { picked, chip2 })
  await p.type(INPUT, 'with a note').catch(() => {})
  await p.keyboard.press('Enter')
  ok('B2 the posted comment carries the picked file', await commentHasFile(p, docName))

  /* ---- D1: Ctrl+V of a file in the description editor ---- */
  await p.click(DESC_VIEW).catch(() => {})
  await p.waitForSelector(DESC, { visible: true, timeout: 5000 }).catch(() => {})
  const dshot = `desc-shot-${Date.now()}.png`
  const dpasted = await pasteFile(p, DESC, dshot, PNG_B64, 'image/png')
  const named = await p.waitForFunction((sel, n) => (document.querySelector(sel)?.value || '').includes(`[${n}](`),
    { timeout: 8000 }, DESC, dshot).then(() => true).catch(() => false)
  ok('D1 a pasted file is stored and named in the description', dpasted && named, { dpasted, named })
  await p.$eval(DESC, (el) => el.blur()).catch(() => {})
  const dShown = await p.waitForFunction((n) => [...document.querySelectorAll('[data-test=issues-desc-file]')].some((c) => c.innerText.includes(n)),
    { timeout: 8000 }, dshot).then(() => true).catch(() => false)
  ok('D1 the saved description shows the file', dShown)
  ok('D1 the description\'s picture opens', dShown && await pictureOpens(p, '[data-test=issues-desc-file]'))

  /* ---- D2: the description's attach button ---- */
  /* Enter on the view edits it (a click on its centre now lands on the file
     card, which opens the file, not the editor) */
  await p.focus(DESC_VIEW).catch(() => {})
  await p.keyboard.press('Enter')
  await p.waitForSelector(DESC, { visible: true, timeout: 5000 }).catch(() => {})
  const d2Name = `desc-note-${Date.now()}.txt`
  const d2Path = join(tmp, d2Name)
  writeFileSync(d2Path, 'a description attachment\n')
  const d2Picked = await pickWith(p, '[data-test=issues-desc-attach]', d2Path).catch(() => false)
  const d2Named = await p.waitForFunction((sel, n) => (document.querySelector(sel)?.value || '').includes(`[${n}](`),
    { timeout: 8000 }, DESC, d2Name).then(() => true).catch(() => false)
  ok('D2 the description has an attach button that stores and names a file', d2Picked && d2Named, { d2Picked, d2Named })
  await p.$eval(DESC, (el) => el.blur()).catch(() => {})
  const d2Shown = await p.waitForFunction((n) => [...document.querySelectorAll('[data-test=issues-desc-file]')].some((c) => c.innerText.includes(n)),
    { timeout: 8000 }, d2Name).then(() => true).catch(() => false)
  ok('D2 the saved description shows the picked file', d2Shown)

  /* the generated bundle CI runs against never hits this; `nuxi dev` under a
     loaded box can drop a chunk's first dynamic import, which is not our bug */
  const realErrors = errors.filter((e) => !/dynamically imported module|Importing a module script failed/.test(e))
  ok('no page error', realErrors.length === 0, realErrors)
} finally {
  await browser.close()
  await server.stop()
}

const failed = results.filter((r) => !r.ok)
console.log(failed.length ? `FAIL: ${failed.length}/${results.length}` : `issue-comment-edit: ${results.length}/${results.length} passed`)
process.exit(failed.length ? 1 : 0)
