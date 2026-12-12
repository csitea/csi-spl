// SPL-7594 (owner HUM-10, topic a07661cf, msg 36181bd7: "create a
// enlarge pic on click feature for any multimedia / picture, dot diagram or
// even code block in the qto docs so that whenever one clicks on it it covers
// as much as possible the screen area without distorting the relations in the
// picture"; msg c844d92c: "we have the same feature in the blog with the
// carousel, clone it"). One doc holds a wide picture (600x200 PNG, a section
// image), a diagram (an inline svg.qto-diagram, viewBox 400x100), a 30-line
// fenced code block in a paragraph and a section code block, a picture of an
// imported wiki page written as ![..](<page>.assets/<file>) (300x400), a
// video (a media token), and an empty fence before a second one.
// - a click on a picture or a video opens the blog's viewer
//   ([data-test=blog-lightbox], a modal dialog) with the doc's pictures and
//   videos as its set: its count, Next steps to the next one, its ratio kept;
// - a click on a video's frame opens it there; a click on its control bar
//   stays the player's (no viewer, no editor) (review W1);
// - a click on a diagram or a code block opens DocZoom ([data-test=doc-zoom]):
//   as large as fits, ratio kept; a code block shows its WHOLE source,
//   wrapped, at a larger font; an empty fence before it does not shift which
//   block opens (review W2);
// - Esc, a click outside and Back close either viewer, focus goes back to
//   what was clicked, the paragraph stays read; DocZoom's Edit edits;
// - on a phone (390x844, touch) one tap on a picture opens the viewer and
//   edits nothing (SPL-7706: one tap reads, a double tap edits).
// Control: on master (no viewer) every viewer check FAILS.
//
//   BASE_URL=<generated bundle> node tests/e2e/qto-doc-zoom.test.mjs
import { createRequire } from 'node:module'
import { pathToFileURL } from 'node:url'
import { mkdtempSync, rmSync, writeFileSync } from 'node:fs'
import { tmpdir } from 'node:os'
import { join } from 'node:path'
import { startServer } from './lib/server.mjs'
import { CLIP } from './lib/media-clip.mjs'
import { CHROME_LAUNCH_ARGS, applyViewport } from './lib/viewport.mjs'

const NAV_TIMEOUT = Number(process.env.NAV_TIMEOUT ?? 60000)
const STEP = 15000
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

const FENCE_LINES = Array.from({ length: 30 }, (_, i) => `echo line-${i + 1}`)
const SECTION_SRC = 'for f in *.log; do\n  gzip "$f"\ndone'
const ASSET = '03.02.05-erd.assets/01-erd.png'
const CLIP_NAME = `${'e'.repeat(64)}.webm`

/* the page's test hooks: the imported page's asset picture (300x400) and the video's "signed" URL (a data: URL) */
const HOOKS = (clip, asset) => {
  let png = ''
  window.__wsDocImageUrl = (path) => {
    if (!path.endsWith(asset)) return ''
    if (!png) {
      const c = document.createElement('canvas')
      c.width = 300
      c.height = 400
      const g = c.getContext('2d')
      g.fillStyle = '#26a'
      g.fillRect(0, 0, 300, 400)
      png = c.toDataURL('image/png')
    }
    return png
  }
  window.__wsDocMediaSign = () => ({ status: 200, body: { url: `data:video/webm;base64,${clip}`, expires_at: '2099-01-01T00:00:00Z' } })
}

/** the doc: picture, diagram, code (with a section code block), asset picture, video, empty fence */
async function seed(p) {
  return p.evaluate(async (fence, src, asset, clip) => {
    const call = window.__wsDocTreeCall
    const d = await call('POST', '', { title: 'E2E zoom' })
    let rev = d.rev
    const add = async (ord, title, body) => {
      const r = await call('POST', `/${d.id}/items`, { rev, anchor: d.root, where: 'child', ord, title, body })
      rev = r.rev
      return r.item
    }
    const pic = await add(1, 'Picture', 'A wide picture.')
    const dia = await add(2, 'Diagram', 'The flow:')
    const code = await add(3, 'Code', 'Run it:\n\n```bash\n' + fence.join('\n') + '\n```\n\nDone.')
    await call('PATCH', `/${d.id}/items/${code}`, { field: 'attrs', value: JSON.stringify({ kind: 'code', src, lang: 'bash' }), rev: 1 })
    const erd = await add(4, 'ERD', `The model:\n\n![ERD](${asset})\n\nas imported.`)
    const vid = await add(5, 'Clip', `A clip:\n\n![Clip](/v1/workspace/doctree/${d.id}/media/${clip})`)
    const empty = await add(6, 'Empty', 'Empty first:\n\n```\n```\n\nthen:\n\n```sh\nls -la\n```')
    return { doc: d.id, pic, dia, code, erd, vid, empty }
  }, FENCE_LINES, SECTION_SRC, ASSET, CLIP_NAME)
}

/** a 600x200 PNG drawn by the page's canvas, written to a temp file for the file picker */
async function widePng(p, dir) {
  const url = await p.evaluate(() => {
    const c = document.createElement('canvas')
    c.width = 600
    c.height = 200
    const g = c.getContext('2d')
    g.fillStyle = '#2a6'
    g.fillRect(0, 0, 600, 200)
    g.fillStyle = '#a26'
    g.fillRect(0, 0, 200, 200)
    return c.toDataURL('image/png')
  })
  const file = join(dir, 'wide.png')
  writeFileSync(file, Buffer.from(url.split(',')[1], 'base64'))
  return file
}

/** the section image of `id`: its menu's Add image, the file picker */
async function addImage(p, id, file) {
  const title = `[data-id="${id}"] [data-test=ws-doc-title]`
  await p.$eval(title, (el) => el.scrollIntoView({ block: 'center' })).catch(() => null)
  await p.click(title, { button: 'right' })
  const item = await p.waitForSelector('[data-testid="ws-doc-menu-add_image"]', { visible: true, timeout: STEP })
  const [fc] = await Promise.all([p.waitForFileChooser({ timeout: STEP }), item.click()])
  await fc.accept([file])
  await p.waitForFunction((sel) => document.querySelector(sel)?.naturalWidth === 600, { timeout: STEP }, `[data-id="${id}"] [data-test=ws-doc-img]`).catch(() => null)
}

/** the diagram SPL-7596 draws: an inline svg.qto-diagram in the read paragraph (viewBox 400x100, drawn 200x150 on the page) */
const injectDiagram = (p, id) => p.evaluate((id) => {
  const para = document.querySelector(`[data-id="${id}"] [data-test=ws-doc-para]`)
  const ns = 'http://www.w3.org/2000/svg'
  const svg = document.createElementNS(ns, 'svg')
  svg.setAttribute('class', 'qto-diagram')
  svg.setAttribute('viewBox', '0 0 400 100')
  svg.setAttribute('width', '200')
  svg.setAttribute('height', '150')
  svg.setAttribute('data-test', 'e2e-diagram')
  svg.innerHTML = '<rect x="10" y="10" width="100" height="80" fill="none" stroke="currentColor"/><path d="M110 50 H290" stroke="currentColor"/><rect x="290" y="10" width="100" height="80" fill="none" stroke="currentColor"/>'
  para?.appendChild(svg)
  return Boolean(para)
}, id)

/** the open DocZoom: its box against the viewport, its kind, what holds focus */
const viewer = (p) => p.evaluate(() => {
  const v = document.querySelector('[data-test=doc-zoom]')
  const b = v?.querySelector('[data-test=doc-zoom-box]')
  if (!v || !b) return { open: false }
  const r = b.getBoundingClientRect()
  const pre = b.querySelector('pre')
  return {
    open: true, kind: v.dataset.kind, modal: v.getAttribute('aria-modal') === 'true' && v.getAttribute('role') === 'dialog',
    x: r.left, y: r.top, w: r.width, h: r.height, vw: innerWidth, vh: innerHeight,
    text: pre ? pre.innerText.replace(/\n+$/, '') : '', font: pre ? parseFloat(getComputedStyle(pre).fontSize) : 0,
    sideways: pre ? b.scrollWidth > b.clientWidth + 1 : false, focusIn: v.contains(document.activeElement),
  }
})

/** the open blog viewer: what it shows (a picture or a video), its count, the shown box against the viewport */
const lightbox = (p) => p.evaluate(() => {
  const d = document.querySelector('dialog[data-test=blog-lightbox]')
  if (!d?.open) return { open: false }
  const m = d.querySelector('[data-test=blog-lightbox-img], [data-test=blog-lightbox-video]')
  const r = m?.getBoundingClientRect() ?? { left: 0, top: 0, width: 0, height: 0 }
  return {
    open: true, modal: d.matches(':modal'), kind: m?.tagName === 'VIDEO' ? 'video' : 'img', src: (m?.getAttribute('src') || '').slice(0, 30),
    count: d.querySelector('[data-test=blog-lightbox-count]')?.textContent?.trim() || '',
    x: r.left, y: r.top, w: r.width, h: r.height, vw: innerWidth, vh: innerHeight,
  }
})
const waitLightbox = (p) => p.waitForFunction(() => {
  const m = document.querySelector('dialog[data-test=blog-lightbox][open] :is([data-test=blog-lightbox-img], [data-test=blog-lightbox-video])')
  return m && m.getBoundingClientRect().width > 0 && (m.tagName === 'VIDEO' || m.complete)
}, { timeout: STEP }).then(() => true, () => false)
const waitGone = (p, sel) => p.waitForFunction((s) => !document.querySelector(s), { timeout: STEP }, sel).then(() => true, () => false)

const inside = (s) => s.x >= 0 && s.y >= 0 && s.x + s.w <= s.vw + 0.5 && s.y + s.h <= s.vh + 0.5
/* as large as fits: it reaches the 16px gutter on the sides or the top bar + bottom pad */
const fills = (s) => Math.abs(s.w - (s.vw - 32)) < 1.5 || Math.abs(s.h - (s.vh - 72)) < 1.5
const ratioOk = (s, want) => s.h > 0 && Math.abs(s.w / s.h - want) / want < 0.01

/** focus is on `sel` (or in it), and the clicked section's text and code stay read (no editor) */
const afterClose = (p, sel) => p.evaluate((sel) => ({
  back: document.activeElement === document.querySelector(sel) || Boolean(document.querySelector(sel)?.contains(document.activeElement)),
  editing: Boolean(document.querySelector(sel)?.closest('[data-id]')?.querySelector('[data-test=ws-doc-text], [data-test=ws-doc-src]')),
}), sel)

/** click `sel`, read DocZoom, Tab round it, Esc, read where focus went */
async function clickZoomEsc(p, sel) {
  await p.$eval(sel, (el) => el.scrollIntoView({ block: 'center' })).catch(() => null)
  await p.click(sel).catch(() => null)
  await p.waitForFunction(() => {
    const b = document.querySelector('[data-test=doc-zoom-box]')
    return b && b.getBoundingClientRect().width > 0
  }, { timeout: STEP }).catch(() => null)
  const s = await viewer(p)
  for (let i = 0; i < 4; i++) await p.keyboard.press('Tab')
  const trapped = (await viewer(p)).focusIn
  await p.keyboard.press('Escape')
  const closed = await waitGone(p, '[data-test=doc-zoom]')
  return { ...s, trapped, closed, ...(await afterClose(p, sel)) }
}

/** click (or `tap`) `sel` at its centre, read the blog viewer */
async function openLightbox(p, sel, tap = false) {
  await p.$eval(sel, (el) => el.scrollIntoView({ block: 'center' })).catch(() => null)
  /* a missing element (a RED run) is a failed check, not a crash */
  if (tap) await p.tap(sel).catch(() => null)
  else await p.click(sel).catch(() => null)
  await waitLightbox(p)
  return lightbox(p)
}

/** Esc on the blog viewer, then where focus went */
async function escLightbox(p, sel) {
  await p.keyboard.press('Escape')
  const closed = await waitGone(p, 'dialog[data-test=blog-lightbox]')
  await p.waitForFunction((s) => document.activeElement === document.querySelector(s), { timeout: 3000 }, sel).catch(() => null)
  return { closed, ...(await afterClose(p, sel)) }
}

/** a page at `vp` holding the seeded doc with its picture uploaded */
async function docPage(vp) {
  const p = await browser.newPage()
  await p.setViewport(vp)
  await p.evaluateOnNewDocument(HOOKS, CLIP.toString('base64'), ASSET)
  await p.goto(server.base + '/workspace/docs', { waitUntil: 'networkidle2', timeout: NAV_TIMEOUT })
  await p.waitForFunction(() => typeof window.__wsDocTreeCall === 'function', { timeout: NAV_TIMEOUT })
  const D = await seed(p)
  await p.goto(`${server.base}/workspace/docs?doc=${D.doc}&view=doc`, { waitUntil: 'networkidle2', timeout: NAV_TIMEOUT })
  await applyViewport(p, vp)
  await p.waitForSelector('[data-test=ws-doc-para]', { visible: true, timeout: STEP }).catch(() => null)
  await addImage(p, D.pic, await widePng(p, dir))
  /* the asset picture loads lazily: bring it into view once */
  await p.$eval(`[data-id="${D.erd}"] [data-test=ws-doc-asset]`, (el) => el.scrollIntoView({ block: 'center' })).catch(() => null)
  await p.waitForFunction((d) => document.querySelector(`[data-id="${d.erd}"] [data-test=ws-doc-asset-img]`)?.naturalWidth === 300
    && document.querySelector(`[data-id="${d.vid}"] video[data-test=ws-doc-media-video]`)?.readyState >= 1, { timeout: STEP }, D).catch(() => null)
  return { p, D }
}

const server = await startServer()
const browser = await launch()
const dir = mkdtempSync(join(tmpdir(), 'qto-doc-zoom-'))
try {
  const { p, D } = await docPage({ width: 1280, height: 800 })
  const PIC = `[data-id="${D.pic}"] [data-test=ws-doc-img]`
  const ERD = `[data-id="${D.erd}"] [data-test=ws-doc-asset-img]`
  const VID = `[data-id="${D.vid}"] video[data-test=ws-doc-media-video]`
  ok('the doc holds the picture (600x200), the asset picture (300x400), the video, a fenced and a section code block', await p.evaluate((s) => Boolean(
    document.querySelector(s.PIC)?.naturalWidth === 600 && document.querySelector(s.ERD)?.naturalWidth === 300
    && document.querySelector(s.VID)?.readyState >= 1
    && document.querySelector(`[data-id="${s.D.code}"] [data-test=ws-doc-para] .code-block pre`)
    && document.querySelector(`[data-id="${s.D.code}"] [data-test=ws-doc-src-view] pre`)), { PIC, ERD, VID, D }))

  console.log('-- a picture: the blog viewer, the doc\'s pictures and videos as its set')
  const img = await openLightbox(p, PIC)
  ok('a click on the picture opens the blog viewer, a modal dialog, at 1 / 3 (picture, asset picture, video)', img.open && img.modal && img.kind === 'img' && img.count === '1 / 3', img)
  ok('the picture is inside the viewport, its 3:1 ratio kept within 1%', img.open && inside(img) && ratioOk(img, 3), img)
  await p.click('[data-test=blog-lightbox-next]').catch(() => null)
  await waitLightbox(p)
  const next = await lightbox(p)
  ok('Next shows the asset picture (2 / 3), 3:4 kept', next.count === '2 / 3' && next.kind === 'img' && ratioOk(next, 0.75), next)
  await p.click('[data-test=blog-lightbox-next]').catch(() => null)
  await waitLightbox(p)
  const third = await lightbox(p)
  ok('Next again shows the video (3 / 3) in a player', third.count === '3 / 3' && third.kind === 'video', third)
  const esc = await escLightbox(p, PIC)
  ok('Esc closes it, focus is back on the picture, nothing is being edited', esc.closed && esc.back && !esc.editing, esc)

  console.log('-- the imported page\'s picture ![..](<page>.assets/<file>)')
  const erd = await openLightbox(p, ERD)
  ok('a click on the asset picture opens the viewer at it (2 / 3), 3:4 kept, inside', erd.open && erd.count === '2 / 3' && ratioOk(erd, 0.75) && inside(erd), erd)
  await p.mouse.click(4, 400)
  const outside = await waitGone(p, 'dialog[data-test=blog-lightbox]')
  ok('a click outside the picture closes it', outside && !(await afterClose(p, ERD)).editing)
  await openLightbox(p, ERD)
  await p.evaluate(() => history.back())
  const back = await waitGone(p, 'dialog[data-test=blog-lightbox]')
  ok('Back closes it, the doc stays open', back && Boolean(await p.$(ERD)), { back })

  console.log('-- a video (review W1)')
  /* the clip is 64x48, all of it under a player's 48px control bar: shown 320 wide, as a real video is */
  await p.$eval(VID, (v) => { v.style.width = '320px' }).catch(() => null)
  const vid = await openLightbox(p, VID)
  ok('a click on the video\'s frame opens it in the viewer (3 / 3), in a player', vid.open && vid.kind === 'video' && vid.count === '3 / 3', vid)
  const vesc = await escLightbox(p, VID)
  ok('Esc closes it, focus is back on the video, nothing is being edited', vesc.closed && vesc.back && !vesc.editing, vesc)
  const bar = await p.$eval(VID, (v) => { const r = v.getBoundingClientRect(); return { x: r.left + r.width / 2, y: r.bottom - 10 } }).catch(() => ({ x: 0, y: 0 }))
  await p.mouse.click(bar.x, bar.y)
  const barOpen = await p.waitForSelector('dialog[data-test=blog-lightbox][open], [data-test=doc-zoom]', { timeout: 1500 }).then(() => true, () => false)
  ok('a click on its control bar stays the player\'s: no viewer, no editor', !barOpen && !(await afterClose(p, VID)).editing, { barOpen })

  console.log('-- the diagram (svg.qto-diagram): DocZoom')
  ok('the diagram is in the read paragraph', await injectDiagram(p, D.dia))
  const DIA = `[data-id="${D.dia}"] [data-test=e2e-diagram]`
  const svg = await clickZoomEsc(p, DIA)
  ok('a click on the diagram opens DocZoom, a modal dialog', svg.open && svg.kind === 'svg' && svg.modal, svg)
  ok('the diagram fills the viewport as far as it fits, its viewBox ratio 4:1 within 1% (not its 200x150 page box)', svg.open && inside(svg) && fills(svg) && ratioOk(svg, 4), svg)
  ok('Tab stays in it; Esc closes it, focus is back on the diagram, the paragraph stays read', svg.trapped && svg.closed && svg.back && !svg.editing, svg)
  await p.click(DIA).catch(() => null)
  await p.waitForSelector('[data-test=doc-zoom]', { timeout: STEP }).catch(() => null)
  await p.evaluate(() => history.back())
  ok('Back closes DocZoom', await waitGone(p, '[data-test=doc-zoom]'))

  console.log('-- the code blocks')
  const cardFont = await p.$eval(`[data-id="${D.code}"] [data-test=ws-doc-para] .code-block pre`, (el) => parseFloat(getComputedStyle(el).fontSize)).catch(() => 0)
  const fence = await clickZoomEsc(p, `[data-id="${D.code}"] [data-test=ws-doc-para] .code-block pre`)
  ok('a click on a fenced code block opens DocZoom, inside the viewport', fence.open && fence.kind === 'code' && inside(fence), fence)
  ok('it shows the whole source with its line breaks (30 lines; the card shows 20), wrapped, no sideways scroll',
    fence.text === FENCE_LINES.join('\n') && !fence.sideways, { lines: (fence.text ?? '').split('\n').length, sideways: fence.sideways })
  ok('at a larger font than the card', fence.font > cardFont, { card: cardFont, viewer: fence.font })
  ok('Esc closes it, focus is back on the block, the paragraph stays read', fence.closed && fence.back && !fence.editing, fence)

  const blocks = await p.$$eval(`[data-id="${D.empty}"] [data-test=ws-doc-para] .code-block pre`, (els) => {
    els[1]?.setAttribute('data-e2e', 'second')
    return els.length
  })
  const empty = await clickZoomEsc(p, `[data-id="${D.empty}"] pre[data-e2e=second]`)
  ok('W2: after an empty fence (2 blocks drawn), a click on the second block shows ITS source', blocks === 2 && empty.open && empty.text === 'ls -la', { blocks, open: empty.open, text: empty.text })

  const srcSel = `[data-id="${D.code}"] [data-test=ws-doc-src-view] pre`
  await p.click(srcSel).catch(() => null)
  await p.waitForSelector('[data-test=doc-zoom-edit]', { visible: true, timeout: STEP }).catch(() => null)
  const src = await viewer(p)
  ok('a click on a section code block opens DocZoom with its source', src.open && src.text === SECTION_SRC, src)
  await p.mouse.click(4, 400)
  ok('a click on the backdrop closes it', await waitGone(p, '[data-test=doc-zoom]'))
  await p.click(srcSel).catch(() => null)
  await p.waitForSelector('[data-test=doc-zoom-edit]', { visible: true, timeout: STEP }).catch(() => null)
  await p.click('[data-test=doc-zoom-edit]').catch(() => null)
  const edited = await p.waitForFunction((id) => document.activeElement === document.querySelector(`[data-id="${id}"] [data-test=ws-doc-src]`), { timeout: STEP }, D.code).then(() => true, () => false)
  ok('DocZoom\'s Edit closes it and opens the section code\'s editor', edited && !(await viewer(p)).open)
  await p.evaluate(() => document.activeElement?.blur())

  console.log('-- phone 390x844, touch')
  /* a fresh page opened at phone width: the mock doc lives in the page */
  const { p: q, D: E } = await docPage({ width: 390, height: 844 })
  const QPIC = `[data-id="${E.pic}"] [data-test=ws-doc-img]`
  const phone = await openLightbox(q, QPIC, true)
  ok('one tap on the picture opens the viewer; the picture is inside the screen, 3:1 kept', phone.open && phone.kind === 'img' && inside(phone) && ratioOk(phone, 3), phone)
  const pesc = await escLightbox(q, QPIC)
  ok('closed again, the paragraph is not being edited (one tap reads, SPL-7706)', pesc.closed && !pesc.editing, pesc)
  const QERD = `[data-id="${E.erd}"] [data-test=ws-doc-asset-img]`
  const perd = await openLightbox(q, QERD, true)
  ok('one tap on the imported page\'s picture opens it (2 / 3), 3:4 kept, inside', perd.open && perd.count === '2 / 3' && ratioOk(perd, 0.75) && inside(perd), perd)
  await q.tap('[data-test=blog-lightbox-close]').catch(() => null)
  ok('its close button closes it', await waitGone(q, 'dialog[data-test=blog-lightbox]') && !(await afterClose(q, QERD)).editing)
} finally {
  await browser.close()
  await server.stop()
  rmSync(dir, { recursive: true, force: true })
}

const failed = results.filter((r) => !r.ok)
console.log(`\n${results.length - failed.length}/${results.length} passed`)
process.exit(failed.length ? 1 : 0)
