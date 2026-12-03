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
//   BASE_URL=<generated bundle> SHOT_DIR=<dir> node tests/e2e/qto-doc-export-pdf.test.mjs
import { createRequire } from 'node:module'
import { pathToFileURL } from 'node:url'
import { writeFileSync } from 'node:fs'
import { startServer } from './lib/server.mjs'
import { CHROME_LAUNCH_ARGS, applyViewport } from './lib/viewport.mjs'
import { setDocView } from './lib/ws-docs-head.mjs'

const NAV_TIMEOUT = Number(process.env.NAV_TIMEOUT ?? 60000)
const STEP = 15000
const FOLDER = 'Zebra archive folder'
const OTHER = 'Quarterly marker notes'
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
  await p.evaluate(() => {
    window.__printed = []
    window.print = () => { window.__printed.push(document.title) }
  })
  return { p, ...made }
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
      items: [...document.querySelectorAll('[data-test=ws-doc-print-item]')].length,
      text: document.body.innerText,
    }
  })
  ok(`${tag}: as printed, only the document is shown: no explorer tree, doc view or header`, out.art && !out.tree && !out.view && !out.header, { art: out.art, tree: out.tree, view: out.view, header: out.header })
  ok(`${tag}: the print holds the title and every section, and no contents list`, out.heading === title && sections.length > 0 && out.items >= sections.length && sections.every((s) => out.text.includes(s)) && !out.toc && !out.brk,
    { heading: out.heading, items: out.items, sections: sections.length, toc: out.toc, brk: out.brk })
  ok(`${tag}: the title prints black, not in the app theme's heading colour`, out.headingColor === 'rgb(0, 0, 0)', { color: out.headingColor })
  ok(`${tag}: the printed text holds no folder-tree name`, !out.text.includes(FOLDER) && !out.text.includes(OTHER), { text: out.text.slice(0, 300) })
  await shot(p, `${tag}-pdf`)
  const bytes = Buffer.from(await p.pdf({ format: 'A4', printBackground: false }))
  if (process.env.SHOT_DIR) writeFileSync(`${process.env.SHOT_DIR}/qto-doc-export-pdf-${tag}.pdf`, bytes)
  const latin = bytes.toString('latin1')
  ok(`${tag}: page.pdf() of the print is a non-empty PDF`, bytes.length > 1500 && latin.startsWith('%PDF-') && /\/Type\s*\/Page\b/.test(latin), { bytes: bytes.length })
  await p.emulateMediaType(null)
  await p.evaluate(() => window.dispatchEvent(new Event('afterprint')))
  const back = await p.evaluate(() => ({ title: document.title, cls: document.documentElement.classList.contains('ws-doc-printing'), block: Boolean(document.querySelector('[data-test=ws-doc-print]')) }))
  ok(`${tag}: after the print the page title is back and the print block is gone`, back.title !== 'handbook' && !back.cls && !back.block, back)

  /* Print keeps its contents list: the PDF's drop is the export's alone */
  await menuEntries(p)
  await p.click('[data-test=ws-doc-file-menu-print]').catch(() => null)
  await p.waitForFunction(() => window.__printed.length === 2, { timeout: STEP }).catch(() => null)
  const print = await p.evaluate(() => ({ toc: Boolean(document.querySelector('[data-test=ws-doc-print-toc]')), title: window.__printed[1] ?? '' }))
  ok(`${tag}: Print still prints the contents list and leaves the page title`, print.toc && print.title !== 'handbook', print)
  await p.evaluate(() => window.dispatchEvent(new Event('afterprint')))

  /* Grid: no Export to PDF */
  await p.keyboard.press('Escape')
  await setDocView(p, 'grid').catch(() => null)
  const grid = await menuEntries(p)
  ok(`${tag}: Grid's menu has no Export to PDF`, grid.length > 0 && !grid.some((e) => e.id === 'export_pdf'), grid.map((e) => e.id))
  await p.keyboard.press('Escape')
  await p.close()
}

const server = await startServer()
const browser = await launch()
try {
  await run({ width: 1440, height: 900 }, 'desktop')
  await run({ width: 390, height: 844, isMobile: true, hasTouch: true }, 'phone')
} finally {
  await browser.close()
  await server.stop()
}

const failed = results.filter((r) => !r.ok).length
console.log(failed ? `qto-doc-export-pdf: ${failed} FAILED` : `qto-doc-export-pdf: all ${results.length} passed`)
process.exit(failed ? 1 : 0)
