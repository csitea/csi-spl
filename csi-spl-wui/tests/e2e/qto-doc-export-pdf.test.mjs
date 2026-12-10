// SPL-7119 (owner HUM-10, t1 60bf4e56, msg 06a6925f: "add the export to pdf
// option in the right click menu , which will NOT export the folder structure
// on the left , but only the current document"): the Qto doc view's Document
// actions menu holds Export to PDF. It runs the browser's print (the PDF
// engine of the feed's Export to PDF, spec 005 FR-020) of the open document
// alone: as printed, the explorer tree, the doc view and the header are not
// shown, the print block holds the document's title and every section but no
// contents list, and the page is titled with the file name Save as PDF offers
// (printFileName of the document's title). Grid has no entry. At 1440 px and
// 390 px.
//
// The explorer tree is given a folder and a second document first, so it
// holds names that must not reach the PDF: the printed text of each run is
// checked for them, and page.pdf() of the print is a real, non-empty PDF.
// Control: on origin/master before SPL-7119 the menu has no Export to PDF,
// so every check after "the menu holds Export to PDF" FAILS; before the print
// title's colour fix the title printed in the dark app theme's heading colour
// (rgb(244, 248, 255), near white), so "the title prints black" FAILS.
//
// R7 send-back (a-219, W1-W3), each seen RED on 08ec5993ad's Vue files:
//   W1  a 35-section document exports to more than one PDF page and its last
//       section reaches the PDF (base.css keeps html and body at the
//       viewport's height with overflow hidden: the print was clipped to
//       page 1, as the feed's was before SPL-6023)
//   W2  in the dark app theme the print's html is color-scheme light and its
//       body white (the dark canvas framed the page and filled below the doc)
//   W3  on a phone (coarse pointer) the stubbed print fires afterprint inside
//       the call, as a phone's may: the print block and the file-name title
//       outlive it, and the next touch ends the print (as the feed's SPL-6110);
//       leaving the page mid-print gives the title back
//
//   BASE_URL=<generated bundle> SHOT_DIR=<dir> node tests/e2e/qto-doc-export-pdf.test.mjs
import { createRequire } from 'node:module'
import { pathToFileURL } from 'node:url'
import { writeFileSync } from 'node:fs'
import { execFileSync } from 'node:child_process'
import { startServer } from './lib/server.mjs'
import { CHROME_LAUNCH_ARGS, applyViewport } from './lib/viewport.mjs'
import { setDocView } from './lib/ws-docs-head.mjs'

const NAV_TIMEOUT = Number(process.env.NAV_TIMEOUT ?? 60000)
const STEP = 15000
const FOLDER = 'Zebra archive folder'
const OTHER = 'Quarterly marker notes'
const LONG = 'Long export probe'
const LONG_N = 35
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
        defaultViewport: { width: 1280, height: 800 },
        args: CHROME_LAUNCH_ARGS,
      })
    } catch { /* next */ }
  }
  throw new Error('puppeteer-core not resolvable: set PUPPETEER_CORE')
}

const shot = (p, name) => (process.env.SHOT_DIR ? p.screenshot({ path: `${process.env.SHOT_DIR}/qto-doc-export-pdf-${name}.png` }) : null)

/** a fresh page: a folder and a second document made, the first document (Handbook) open in the doc view */
async function openDoc(vp) {
  const p = await browser.newPage()
  await p.setViewport(vp)
  await p.goto(server.base + '/workspace/docs', { waitUntil: 'networkidle2', timeout: NAV_TIMEOUT })
  await applyViewport(p, vp)
  const made = await p.waitForFunction(async (folder, other) => {
    const call = window.__wsDocTreeCall
    if (!call) return null
    const list = await call('GET', '')
    const first = list.docs?.[0]
    if (!first) return null
    await call('POST', 'folders', { name: folder })
    await call('POST', '', { title: other })
    return { id: first.id, title: first.title }
  }, { timeout: STEP }, FOLDER, OTHER).then((h) => h.jsonValue(), () => ({ id: '', title: '' }))
  await p.goto(`${server.base}/workspace/docs?doc=${made.id}&view=doc`, { waitUntil: 'networkidle2', timeout: NAV_TIMEOUT })
  await applyViewport(p, vp)
  await p.waitForSelector('[data-test=ws-doc-row]', { visible: true, timeout: STEP }).catch(() => null)
  await stubPrint(p, vp)
  return { p, ...made }
}

/* the browser's print, stubbed: records the page title; a phone's (touch) fires afterprint inside the call, as a real one may (SPL-6110) */
async function stubPrint(p, vp) {
  await p.evaluate((early) => {
    window.__printed = []
    window.print = () => {
      window.__printed.push(document.title)
      if (early) window.dispatchEvent(new Event('afterprint'))
    }
  }, Boolean(vp.hasTouch))
}

const pdfPages = (buf) => (buf.toString('latin1').match(/\/Type\s*\/Page(?![s\w])/g) || []).length

/* the PDF's text, where poppler's pdftotext is on the box; null where it is not */
function pdfText(buf) {
  try {
    return execFileSync('pdftotext', ['-', '-'], { input: buf, stdio: ['pipe', 'pipe', 'ignore'] }).toString()
  } catch { return null }
}

/** the file menu's entry ids, each with its disabled state */
async function menuEntries(p) {
  await p.waitForFunction(() => !document.querySelector('[data-test=ws-doc-file-menu]'), { timeout: STEP }).catch(() => null)
  await p.click('[data-test=ws-doc-file-btn]').catch(() => null)
  await p.waitForSelector('[data-test=ws-doc-file-menu]', { visible: true, timeout: STEP }).catch(() => null)
  return p.evaluate(() => [...document.querySelectorAll('[data-test=ws-doc-file-menu] [data-test^=ws-doc-file-menu-]')]
    .map((e) => ({ id: e.dataset.test.replace('ws-doc-file-menu-', ''), disabled: e.getAttribute('aria-disabled') === 'true' || e.hasAttribute('disabled'), text: e.textContent.trim() })))
}

async function run(vp, tag) {
  console.log(`-- ${tag}: ${vp.width} x ${vp.height}`)
  const { p, id, title } = await openDoc(vp)
  ok(`${tag}: a document is open`, Boolean(id) && title === 'Handbook', { id, title })

  /* a section title is a textarea: its value */
  const sections = await p.evaluate(() => [...document.querySelectorAll('[data-test=ws-doc-row] [data-test=ws-doc-title]')].map((e) => (e.value ?? e.textContent).trim()).filter(Boolean))
  const tree = await p.evaluate(() => document.querySelector('#qto-file-tree')?.textContent ?? '')
  ok(`${tag}: the explorer tree holds the folder and the other document`, vp.width < 700 || (tree.includes(FOLDER) && tree.includes(OTHER)), { tree: tree.slice(0, 200) })

  const entries = await menuEntries(p)
  const pdf = entries.find((e) => e.id === 'export_pdf')
  ok(`${tag}: the menu holds Export to PDF, enabled, right after Print`, Boolean(pdf) && !pdf.disabled && pdf.text === 'Export to PDF'
    && entries.findIndex((e) => e.id === 'export_pdf') === entries.findIndex((e) => e.id === 'print') + 1, entries)
  await shot(p, `${tag}-menu`)
  await p.click('[data-test=ws-doc-file-menu-export_pdf]').catch(() => null)
  const called = await p.waitForFunction(() => window.__printed.length === 1, { timeout: STEP }).then(() => true, () => false)
  const fileTitle = await p.evaluate(() => window.__printed[0] ?? '')
  ok(`${tag}: Export to PDF opens the browser's print once, the page titled with the file name`, called && fileTitle === 'handbook', { called, fileTitle })

  await p.emulateMediaType('print')
  const out = await p.evaluate(() => {
    const shownEl = (sel) => [...document.querySelectorAll(sel)].some((e) => e.getClientRects().length > 0)
    return {
      art: shownEl('[data-test=ws-doc-print]'),
      tree: shownEl('#qto-file-tree'),
      view: shownEl('[data-test=ws-doc-view]'),
      header: shownEl('header'),
      toc: Boolean(document.querySelector('[data-test=ws-doc-print-toc]')),
      brk: Boolean(document.querySelector('[data-test=ws-doc-print-break]')),
      heading: document.querySelector('[data-test=ws-doc-print] h1')?.textContent.trim() ?? '',
      headingColor: (() => { const h = document.querySelector('[data-test=ws-doc-print] h1'); return h ? getComputedStyle(h).color : '' })(),
      theme: document.documentElement.dataset.theme ?? '',
      scheme: getComputedStyle(document.documentElement).colorScheme,
      htmlBg: getComputedStyle(document.documentElement).backgroundColor,
      bodyBg: getComputedStyle(document.body).backgroundColor,
      items: [...document.querySelectorAll('[data-test=ws-doc-print-item]')].length,
      text: document.body.innerText,
    }
  })
  ok(`${tag}: as printed, only the document is shown: no explorer tree, doc view or header`, out.art && !out.tree && !out.view && !out.header, { art: out.art, tree: out.tree, view: out.view, header: out.header })
  ok(`${tag}: the print holds the title and every section, and no contents list`, out.heading === title && sections.length > 0 && out.items >= sections.length && sections.every((s) => out.text.includes(s)) && !out.toc && !out.brk,
    { heading: out.heading, items: out.items, sections: sections.length, toc: out.toc, brk: out.brk })
  ok(`${tag}: the title prints black, not in the app theme's heading colour`, out.headingColor === 'rgb(0, 0, 0)', { color: out.headingColor })
  ok(`${tag}: W2 in the dark theme the print is light: html color-scheme light, html and body white`, out.theme === 'dark' && out.scheme === 'light'
    && out.htmlBg === 'rgb(255, 255, 255)' && out.bodyBg === 'rgb(255, 255, 255)', { theme: out.theme, scheme: out.scheme, htmlBg: out.htmlBg, bodyBg: out.bodyBg })
  ok(`${tag}: the printed text holds no folder-tree name`, !out.text.includes(FOLDER) && !out.text.includes(OTHER), { text: out.text.slice(0, 300) })
  await shot(p, `${tag}-pdf`)
  const bytes = Buffer.from(await p.pdf({ format: 'A4', printBackground: false }))
  if (process.env.SHOT_DIR) writeFileSync(`${process.env.SHOT_DIR}/qto-doc-export-pdf-${tag}.pdf`, bytes)
  const latin = bytes.toString('latin1')
  ok(`${tag}: page.pdf() of the print is a non-empty PDF`, bytes.length > 1500 && latin.startsWith('%PDF-') && /\/Type\s*\/Page\b/.test(latin), { bytes: bytes.length })
  await p.emulateMediaType(null)
  const printState = () => p.evaluate(() => ({ title: document.title, cls: document.documentElement.classList.contains('ws-doc-printing'), block: Boolean(document.querySelector('[data-test=ws-doc-print]')) }))
  if (vp.hasTouch) {
    /* W3: the phone's print fired afterprint inside the call, before the PDF above was taken */
    const early = await printState()
    /* the title is not asserted here: app.vue's head (titleTemplate, the unread count) rewrites
       document.title whenever it re-renders; the print was called under the file name (above) */
    ok(`${tag}: W3 the print block and print mode outlive a phone's early afterprint`, early.cls && early.block, early)
    await p.evaluate(() => window.dispatchEvent(new PointerEvent('pointerdown', { bubbles: true })))
  } else {
    await p.evaluate(() => window.dispatchEvent(new Event('afterprint')))
  }
  const back = await printState()
  ok(`${tag}: after the print${vp.hasTouch ? ' (the next touch)' : ''} the page title is back and the print block is gone`, back.title !== 'handbook' && !back.cls && !back.block, back)

  /* Print keeps its contents list: the PDF's drop is the export's alone */
  await menuEntries(p)
  await p.click('[data-test=ws-doc-file-menu-print]').catch(() => null)
  await p.waitForFunction(() => window.__printed.length === 2, { timeout: STEP }).catch(() => null)
  const print = await p.evaluate(() => ({ toc: Boolean(document.querySelector('[data-test=ws-doc-print-toc]')), title: window.__printed[1] ?? '' }))
  ok(`${tag}: Print still prints the contents list and leaves the page title`, print.toc && print.title !== 'handbook', print)
  await p.evaluate(() => window.dispatchEvent(new Event('afterprint')))
  await p.evaluate(() => window.dispatchEvent(new PointerEvent('pointerdown', { bubbles: true })))

  /* Grid: no Export to PDF */
  await p.keyboard.press('Escape')
  await setDocView(p, 'grid').catch(() => null)
  const grid = await menuEntries(p)
  ok(`${tag}: Grid's menu has no Export to PDF`, grid.length > 0 && !grid.some((e) => e.id === 'export_pdf'), grid.map((e) => e.id))
  await p.keyboard.press('Escape')
  await p.close()
}

/** W1: a document longer than one A4 page exports whole; W3: leaving the page mid-print gives the title back */
async function runLong(vp, tag) {
  console.log(`-- ${tag} long: ${vp.width} x ${vp.height}`)
  const p = await browser.newPage()
  await p.setViewport(vp)
  await p.goto(server.base + '/workspace/docs', { waitUntil: 'networkidle2', timeout: NAV_TIMEOUT })
  await applyViewport(p, vp)
  const filler = 'This paragraph fills the page so that the document runs well past one printed A4 page. '.repeat(4).trim()
  const id = await p.waitForFunction(async (title, n, body) => {
    const call = window.__wsDocTreeCall
    if (!call) return null
    const d = await call('POST', '', { title })
    let rev = d.rev
    for (let i = 1; i <= n; i++) {
      const r = await call('POST', `/${d.id}/items`, { rev, anchor: d.root, where: 'child', ord: i, title: `Section ${i} heading`, body: `${body} (${i})` })
      rev = r.rev
    }
    return d.id
  }, { timeout: STEP * 4 }, LONG, LONG_N, filler).then((h) => h.jsonValue(), () => '')
  await p.goto(`${server.base}/workspace/docs?doc=${id}&view=doc`, { waitUntil: 'networkidle2', timeout: NAV_TIMEOUT })
  await applyViewport(p, vp)
  await p.waitForSelector('[data-test=ws-doc-row]', { visible: true, timeout: STEP }).catch(() => null)
  await stubPrint(p, vp)
  await menuEntries(p)
  await p.click('[data-test=ws-doc-file-menu-export_pdf]').catch(() => null)
  await p.waitForFunction(() => window.__printed.length === 1, { timeout: STEP }).catch(() => null)
  await p.emulateMediaType('print')
  const lay = await p.evaluate(() => {
    const art = document.querySelector('[data-test=ws-doc-print]')
    const st = (e) => { const c = getComputedStyle(e); return `${c.height}/${c.maxHeight}/${c.overflow}` }
    /* SPL-7692: the block's height at the PDF's own line width (A4 less the 1.6 cm margins, 96 px per
       inch), not at the phone's 390 px, which wraps more and over-counts the pages the PDF needs */
    const artPx = (() => {
      if (!art) return 0
      art.style.width = `${(21 - 3.2) / 2.54 * 96}px`
      const px = art.getBoundingClientRect().height
      art.style.width = ''
      return px
    })()
    return { items: document.querySelectorAll('[data-test=ws-doc-print-item]').length, artPx, html: st(document.documentElement), body: st(document.body) }
  })
  const bytes = Buffer.from(await p.pdf({ format: 'A4', printBackground: true }))
  if (process.env.SHOT_DIR) writeFileSync(`${process.env.SHOT_DIR}/qto-doc-export-pdf-${tag}-long.pdf`, bytes)
  await p.emulateMediaType(null)
  const pages = pdfPages(bytes)
  /* A4 less the 1.6 cm margins, in CSS px (96 per inch): the pages the laid-out document needs at least */
  const need = Math.floor(lay.artPx / ((29.7 - 3.2) / 2.54 * 96))
  const text = pdfText(bytes)
  const last = `Section ${LONG_N} heading`
  ok(`${tag}: W1 the ${LONG_N}-section document prints every section, html and body not held to the viewport`, lay.items === LONG_N && !lay.html.includes('hidden') && !lay.body.includes('hidden'), lay)
  ok(`${tag}: W1 the PDF has more than one page, as many as the document's height needs`, pages > 1 && pages >= need, { pages, need, artPx: lay.artPx })
  ok(`${tag}: W1 the last section reaches the PDF`, text === null ? pages >= need && need > 1 : text.includes(last) && text.includes(`(${LONG_N})`),
    { by: text === null ? 'page count (no pdftotext)' : 'pdftotext', pages, need })

  /* W3: the page unmounts mid-print (a phone's print stays until the next touch): the title comes back */
  await p.evaluate(() => document.querySelector('#__nuxt').__vue_app__.config.globalProperties.$router.push('/'))
  await p.waitForFunction(() => !document.querySelector('[data-test=ws-doc-view]'), { timeout: STEP }).catch(() => null)
  await new Promise((r) => setTimeout(r, 300))
  const left = await p.evaluate(() => ({ title: document.title, cls: document.documentElement.classList.contains('ws-doc-printing') }))
  ok(`${tag}: W3 leaving the page mid-print gives the page title back and ends print mode`, left.title !== 'long-export-probe' && !left.cls, left)
  await p.close()
}

const server = await startServer()
const browser = await launch()
try {
  await run({ width: 1440, height: 900 }, 'desktop')
  await run({ width: 390, height: 844, isMobile: true, hasTouch: true }, 'phone')
  await runLong({ width: 1440, height: 900 }, 'desktop')
  await runLong({ width: 390, height: 844, isMobile: true, hasTouch: true }, 'phone')
} finally {
  await browser.close()
  await server.stop()
}

const failed = results.filter((r) => !r.ok).length
console.log(failed ? `qto-doc-export-pdf: ${failed} FAILED` : `qto-doc-export-pdf: all ${results.length} passed`)
process.exit(failed ? 1 : 0)
