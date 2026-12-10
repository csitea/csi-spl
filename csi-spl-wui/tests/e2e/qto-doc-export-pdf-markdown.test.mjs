// SPL-7692 (owner HUM-10, csitea 55725d89, msg c6c5b46d: "The export to PDF
// is broken. It doesn't correctly export formatted text but exports wiki.";
// msg ebfb39d2: "ensure that the pictures are also exported"): the Qto doc
// view's Export to PDF prints a body as the doc view reads it, through the
// read view's own markdown renderer (MdRun -> MarkdownBlock), never the text
// as written, and with its pictures and Graphviz diagrams in.
//
// The test document's first section holds bold, italic, inline code, a link,
// a list, a heading, a table, a ```dot fence and a picture of the media route;
// the second section gets an images-route picture pasted into it in the UI.
// At the moment the stubbed window.print is called (what the browser prints),
// and again as printed (emulateMedia print), the print block must hold
// <strong>, <em>, <code>, <a>, <li>, <table> and the heading, NO literal **,
// _ or backtick, the diagram drawn as an SVG, and both pictures loaded. The
// rendered headings print black in the dark theme. page.pdf() is written to
// SHOT_DIR and its text (pdftotext, where the box has it) holds no **; its
// page 1 holds the first section (not the title alone, as a whole-section
// break-inside avoid left it) and the diagram is at most 12 cm tall.
// At 1440 px and 390 px (touch).
//
// Control: on origin/master c9a24e081e (the print renders a text run as a
// plain <span>) every markdown, diagram and "no literal" check FAILS.
//
//   BASE_URL=<generated bundle> SHOT_DIR=<dir> node tests/e2e/qto-doc-export-pdf-markdown.test.mjs
import { createRequire } from 'node:module'
import { pathToFileURL } from 'node:url'
import { writeFileSync } from 'node:fs'
import { execFileSync } from 'node:child_process'
import { startServer } from './lib/server.mjs'
import { CHROME_LAUNCH_ARGS, applyViewport } from './lib/viewport.mjs'

const NAV_TIMEOUT = Number(process.env.NAV_TIMEOUT ?? 60000)
const STEP = 15000
const TITLE = 'Formatted export probe'
/* a 1x1 PNG (the doctree e2e's) and a 2x2 one for the media-route picture, as a data: URL the sign hook issues */
const PNG1 = 'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8DwHwAFBQIAX8jx0gAAAABJRU5ErkJggg=='
const PNG2 = 'iVBORw0KGgoAAAANSUhEUgAAAAIAAAACCAIAAAD91JpzAAAAEElEQVR4nGM4oaEBRAwQCgAhLgRhHuBtwgAAAABJRU5ErkJggg=='
const PIC = `${'e'.repeat(64)}.png`
const BODY = [
  'Lead with **bold words** and _slanted words_ and `inline code` and [a link](https://example.com/spec).',
  '',
  '### Sub heading',
  '',
  '- first point',
  '- second point',
  '',
  '| Name | Value |',
  '|------|-------|',
  '| alpha | one |',
  '| beta | two |',
  '',
  '```dot',
  'digraph G { Start -> Finish }',
  '```',
  '',
  `![Site map](/v1/workspace/doctree/{doc}/media/${PIC})`,
  'Closing line.',
].join('\n')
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

/* the PDF's text, where poppler's pdftotext is on the box; null where it is not */
function pdfText(buf) {
  try {
    return execFileSync('pdftotext', ['-', '-'], { input: buf, stdio: ['pipe', 'pipe', 'ignore'] }).toString()
  } catch { return null }
}

/* what the print block holds (run in the page): at the stubbed print's call and as printed */
function snapshot() {
  const art = document.querySelector('[data-test=ws-doc-print]')
  if (!art) return null
  const n = (sel) => art.querySelectorAll(sel).length
  const imgs = [...art.querySelectorAll('img')]
  const head = art.querySelector('.md-block h3')
  return {
    strong: n('strong'), em: n('em'), code: n(':not(pre) > code'), a: n('a[href="https://example.com/spec"]'),
    li: n('li'), table: n('table'), td: n('td'), h3: head?.textContent.trim() ?? '',
    h3Color: head ? getComputedStyle(head).color : '',
    svg: n('[data-test=qto-dot] svg.qto-diagram'), dotSrc: n('[data-test=qto-dot-src]'),
    svgH: Math.round(art.querySelector('svg.qto-diagram')?.getBoundingClientRect().height ?? -1),
    imgs: imgs.map((i) => ({ test: i.closest('[data-test]')?.dataset.test, w: i.naturalWidth, done: i.complete })),
    stars: art.innerText.includes('**'), under: art.innerText.includes('_'), tick: art.innerText.includes('`'),
    text: art.innerText.slice(0, 400),
  }
}

async function setup(vp) {
  const p = await browser.newPage()
  await p.setViewport(vp)
  await p.evaluateOnNewDocument((png) => {
    /* the media route's issue answered here: a data: URL stands in for the signed one */
    window.__wsDocMediaSign = () => ({ status: 200, body: { url: `data:image/png;base64,${png}`, expires_at: new Date(Date.now() + 300000).toISOString() } })
  }, PNG2)
  await p.goto(server.base + '/workspace/docs', { waitUntil: 'networkidle2', timeout: NAV_TIMEOUT })
  await applyViewport(p, vp)
  const made = await p.waitForFunction(async (title, body) => {
    const call = window.__wsDocTreeCall
    if (!call) return null
    const d = await call('POST', '', { title })
    const a = await call('POST', `/${d.id}/items`, { rev: d.rev, anchor: d.root, where: 'child', ord: 1, title: 'Rich section', body: body.replaceAll('{doc}', d.id) })
    const b = await call('POST', `/${d.id}/items`, { rev: a.rev, anchor: d.root, where: 'child', ord: 2, title: 'Pasted picture', body: 'Picture below' })
    return { doc: d.id, pasted: b.item }
  }, { timeout: STEP }, TITLE, BODY).then((h) => h.jsonValue(), () => ({ doc: '', pasted: '' }))
  await p.goto(`${server.base}/workspace/docs?doc=${made.doc}&view=doc`, { waitUntil: 'networkidle2', timeout: NAV_TIMEOUT })
  await applyViewport(p, vp)
  await p.waitForSelector('[data-test=ws-doc-row]', { visible: true, timeout: STEP }).catch(() => null)
  return { p, ...made }
}

/** an images-route picture pasted into the second section's paragraph, as a reader adds one */
async function pastePicture(p, doc, item) {
  const row = '[data-test=ws-doc-row][data-outline="2"]'
  const box = `${row} [data-test=ws-doc-text]`
  await p.click(`${row} [data-test=ws-doc-para]`).catch(() => null)
  await p.waitForFunction((sel) => document.activeElement === document.querySelector(sel), { timeout: STEP }, box).catch(() => null)
  await p.keyboard.down('Control')
  await p.keyboard.press('End')
  await p.keyboard.up('Control')
  await p.evaluate((sel, b64) => {
    const el = document.querySelector(sel)
    const bytes = Uint8Array.from(atob(b64), (c) => c.charCodeAt(0))
    const dt = new DataTransfer()
    dt.items.add(new File([bytes], 'image.png', { type: 'image/png' }))
    el.dispatchEvent(new ClipboardEvent('paste', { clipboardData: dt, bubbles: true, cancelable: true }))
  }, box, PNG1)
  const saved = await p.waitForFunction(async (d, id) => {
    const r = await window.__wsDocTreeCall('GET', `/${d}/subtree`)
    return /!\[[^\]\n]*\]\(\/v1\/workspace\/doctree\/[^/\s()]+\/images\/[0-9a-f]{64}\.png\)/.test(r.items.find((x) => x.id === id)?.body || '')
  }, { timeout: STEP, polling: 200 }, doc, item).then(() => true, () => false)
  await p.evaluate(() => document.activeElement?.blur())
  await p.waitForSelector(`${row} [data-test=ws-doc-pic-img]`, { timeout: STEP }).catch(() => null)
  return saved
}

/* the browser's print, stubbed: what the print block holds at the call (what a real print would lay out) */
async function stubPrint(p, early) {
  await p.evaluate((snap, early) => {
    const take = new Function(`return (${snap})()`)
    window.__printed = []
    window.print = () => {
      window.__printed.push(take())
      if (early) window.dispatchEvent(new Event('afterprint'))
    }
  }, snapshot.toString(), early)
}

function checks(tag, when, s) {
  ok(`${tag} ${when}: bold, italic, inline code and the link are <strong>, <em>, <code>, <a>`, s && s.strong >= 1 && s.em >= 1 && s.code >= 1 && s.a === 1, s)
  ok(`${tag} ${when}: the list, the heading and the table are <li>, <h3>, <table>`, s && s.li >= 2 && s.h3 === 'Sub heading' && s.table === 1 && s.td >= 4, s && { li: s.li, h3: s.h3, table: s.table, td: s.td })
  ok(`${tag} ${when}: no literal **, _ or backtick is printed`, s && !s.stars && !s.under && !s.tick, s && { stars: s.stars, under: s.under, tick: s.tick, text: s.text })
  ok(`${tag} ${when}: the dot fence prints as the drawn diagram (SVG), not its source`, s && s.svg === 1 && s.dotSrc === 0, s && { svg: s.svg, dotSrc: s.dotSrc })
  const pics = (s?.imgs ?? []).filter((i) => i.done && i.w > 0)
  ok(`${tag} ${when}: both pictures are in and loaded: the pasted figure and the media-route picture`,
    pics.some((i) => i.test === 'ws-doc-print-pic' && i.w === 1) && pics.some((i) => i.test === 'ws-doc-print-media-pic' && i.w === 2), s?.imgs)
}

async function run(vp, tag) {
  console.log(`-- ${tag}: ${vp.width} x ${vp.height}`)
  const { p, doc, pasted } = await setup(vp)
  ok(`${tag}: the test document is open`, Boolean(doc && pasted))
  const view = await p.evaluate(() => ({ strong: document.querySelectorAll('[data-test=ws-doc-view] [data-test=ws-doc-para] strong').length }))
  ok(`${tag}: the doc view reads the body as markdown (the look the print must match)`, view.strong >= 1, view)
  ok(`${tag}: a picture pasted in the UI is kept as an images-route token`, await pastePicture(p, doc, pasted))
  await stubPrint(p, Boolean(vp.hasTouch))
  await p.click('[data-test=ws-doc-file-btn]').catch(() => null)
  await p.waitForSelector('[data-test=ws-doc-file-menu-export_pdf]', { visible: true, timeout: STEP }).catch(() => null)
  await p.click('[data-test=ws-doc-file-menu-export_pdf]').catch(() => null)
  const called = await p.waitForFunction(() => window.__printed.length === 1, { timeout: STEP * 2 }).then(() => true, () => false)
  ok(`${tag}: Export to PDF calls the browser's print once`, called)
  checks(tag, 'at the print call', await p.evaluate(() => window.__printed[0] ?? null))
  await p.emulateMediaType('print')
  const printed = await p.evaluate(new Function(`return (${snapshot})()`))
  checks(tag, 'as printed', printed)
  /* 12 cm in CSS px (96 per inch) */
  ok(`${tag} as printed: the diagram is at most 12 cm tall, never a page of its own`, printed && printed.svgH > 0 && printed.svgH <= Math.ceil(12 / 2.54 * 96), { svgH: printed?.svgH })
  ok(`${tag} as printed: a markdown heading prints black in the dark theme, not the theme's heading colour`, printed?.h3Color === 'rgb(0, 0, 0)', { color: printed?.h3Color })
  const bytes = Buffer.from(await p.pdf({ format: 'A4', printBackground: false }))
  if (process.env.SHOT_DIR) writeFileSync(`${process.env.SHOT_DIR}/qto-doc-export-pdf-markdown-${tag}.pdf`, bytes)
  const text = pdfText(bytes)
  ok(`${tag}: the PDF's text holds the formatted words and no **`, text === null || (text.includes('bold words') && text.includes('Sub heading') && !text.includes('**')),
    { by: text === null ? 'skipped (no pdftotext)' : 'pdftotext', head: text?.slice(0, 200) })
  /* a section taller than a page may split: page 1 is never the title alone */
  const page1 = text === null ? null : text.split('\f')[0]
  ok(`${tag}: page 1 of the PDF holds the first section, not the title alone`, page1 === null || (page1.includes('Rich section') && page1.includes('bold words')), { page1: page1?.slice(0, 200) })
  await p.emulateMediaType(null)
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
console.log(failed ? `qto-doc-export-pdf-markdown: ${failed} FAILED` : `qto-doc-export-pdf-markdown: all ${results.length} passed`)
process.exit(failed ? 1 : 0)
