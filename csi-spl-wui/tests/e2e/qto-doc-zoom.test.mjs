// SPL-7594 (owner HUM-10, topic a07661cf, msg 36181bd7: "create a
// enlarge pic on click feature for any multimedia / picture, dot diagram or
// even code block in the qto docs so that whenever one clicks on it it covers
// as much as possible the screen area without distorting the relations in the
// picture"). One doc holds a wide picture (600x200 PNG, a section image), a
// diagram (an inline svg.qto-diagram, viewBox 400x100, the element SPL-7596
// will draw; injected here, since master renders no dot yet), a 30-line
// fenced code block in a paragraph and a section code block. A click on each:
// - opens the viewer ([data-test=doc-zoom], role dialog, aria-modal);
// - its content box is inside the viewport, touches it on one axis (as large
//   as fits) and, for the picture and the diagram, its width/height ratio is
//   the original's within 1%;
// - a code block shows its WHOLE source (the card shows 20 lines), wrapped
//   (no sideways scroll), at a larger font than the card;
// - Esc closes it and gives focus back to what was clicked; Tab stays inside;
//   a click on the backdrop closes it; the paragraph stays read (no editor);
// - the viewer's Edit opens the section code's editor;
// - on a page opened at phone width (390x844) the picture keeps the 16px gutter.
// Send-back of the a-098 review (W1, W2, N2): a media-route video (64x48) and
// picture (300x100, DocMediaFigure) enlarge too, the page's video paused, the
// video also at phone width; in a paragraph with an empty fence, a quoted
// fence and CRLF line ends each code block shows its own whole source; Enter
// right after Esc on a code block opens the editor.
// Round 2 (a-098 W1, N1): a video's enlarge button opens the viewer at the
// video's own 64x48 (Chrome's controls keep every press on its surface), by
// Enter too; on a touch phone (hasTouch, isMobile) a tap on the button and on
// a picture opens it; the clip is served as a blob: URL, not data:.
// Control: on master 6b2ec9690 a click opens no viewer (the paragraph turns
// into its editor), so every viewer check FAILS.
//
//   BASE_URL=<generated bundle> node tests/e2e/qto-doc-zoom.test.mjs
import { createRequire } from 'node:module'
import { pathToFileURL } from 'node:url'
import { mkdtempSync, rmSync, writeFileSync } from 'node:fs'
import { tmpdir } from 'node:os'
import { join } from 'node:path'
import { startServer } from './lib/server.mjs'
import { CHROME_LAUNCH_ARGS, applyViewport } from './lib/viewport.mjs'
import { CLIP } from './lib/media-clip.mjs'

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
/* W2 of the a-098 review: an empty fence, a quoted fence and CRLF line ends, then a 25-line fence and a last one;
   each rendered block must show its own source, never its neighbour's or the 20-line card preview */
const LONG_LINES = Array.from({ length: 25 }, (_, i) => `printf long-${i + 1}`)
const DRIFT_BODY = ['Empty:', '', '```bash', '```', '', '> quoted:', '>', '> ```', '> quoted-1', '> ```', '',
  'Long:', '', '```bash', ...LONG_LINES, '```', '', 'Last:', '', '```sh', 'last-1', '```'].join('\r\n')
/* W1 of the a-098 review: a media-route video (8 s VP8 WebM, 64x48) and picture (300x100) of DocMediaFigure */
const MEDIA_VIDEO = 'a'.repeat(64) + '.webm'
const MEDIA_PIC = 'b'.repeat(64) + '.png'

/** the doc: five sections, the third with a section code block (attrs.src) */
async function seed(p) {
  return p.evaluate(async (fence, src, drift, video, mpic) => {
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
    const drifts = await add(4, 'Fences', drift)
    const media = await add(5, 'Media', `A clip:\n\n![Clip](/v1/workspace/doctree/${d.id}/media/${video})\n\n![Banner](/v1/workspace/doctree/${d.id}/media/${mpic})`)
    return { doc: d.id, pic, dia, code, drifts, media }
  }, FENCE_LINES, SECTION_SRC, DRIFT_BODY, MEDIA_VIDEO, MEDIA_PIC)
}

/* the media route's signed URLs, answered in the page (the mock's test hook): the clip and a 300x100 picture as data: URLs */
const MEDIA_SIGN = (clip, video) => {
  window.__wsDocMediaSign = (_doc, name) => {
    /* a blob: URL, not data: (N1 of round 2): nuxi dev's CSP lists blob: in media-src, not data:, and the generated bundle takes both */
    if (!window.__e2eClip) window.__e2eClip = URL.createObjectURL(new Blob([Uint8Array.from(atob(clip), (c) => c.charCodeAt(0))], { type: 'video/webm' }))
    let url = window.__e2eClip
    if (name !== video) {
      const c = document.createElement('canvas')
      c.width = 300
      c.height = 100
      const g = c.getContext('2d')
      g.fillStyle = '#26a'
      g.fillRect(0, 0, 300, 100)
      url = c.toDataURL('image/png')
    }
    return { status: 200, body: { url, expires_at: new Date(Date.now() + 300000).toISOString() } }
  }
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

/** the diagram SPL-7596 will draw: an inline svg.qto-diagram in the read paragraph (viewBox 400x100, drawn 200x150 on the page) */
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

/** the open viewer: its box against the viewport, its kind, what holds focus */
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
    /* the page's own players stand still while the viewer shows one */
    paused: [...document.querySelectorAll('[data-test=ws-doc-media-video]')].every((m) => m.paused),
  }
})

const inside = (s) => s.x >= 0 && s.y >= 0 && s.x + s.w <= s.vw + 0.5 && s.y + s.h <= s.vh + 0.5
/* as large as fits: it reaches the 16px gutter on the sides or the top bar + bottom pad */
const fills = (s) => Math.abs(s.w - (s.vw - 32)) < 1.5 || Math.abs(s.h - (s.vh - 72)) < 1.5
const ratioOk = (s, want) => s.h > 0 && Math.abs(s.w / s.h - want) / want < 0.01

/* Chrome's own controls take every press on a video drawn as small as the 64x48 clip (measured 12-09 on the satellite box, n=1 each:
   at 64x48 not even a document capture listener saw the click; drawn at 320x240 the click reached the paragraph and
   the viewer opened). A doc video is drawn at a real size, so the test draws the clip at 320 px wide, its 4:3 kept */
const drawVideo = (p, sel) => p.$eval(sel, (v) => { v.style.width = '320px'; v.style.height = 'auto' }).catch(() => null)

/** press `sel` (a mouse click; 'tap': a touch tap at its centre; 'key': focus it, then Enter), read the viewer, Esc, read where focus went */
async function clickZoomEsc(p, sel, how = 'click') {
  await p.$eval(sel, (el) => el.scrollIntoView({ block: 'center' })).catch(() => null)
  if (how === 'tap') {
    const b = await p.$eval(sel, (el) => { const r = el.getBoundingClientRect(); return { x: r.x + r.width / 2, y: r.y + r.height / 2 } }).catch(() => null)
    if (b) await p.touchscreen.tap(b.x, b.y)
  } else if (how === 'key') {
    await p.focus(sel).catch(() => null)
    await p.keyboard.press('Enter')
  } else await p.click(sel).catch(() => null)
  await p.waitForSelector('[data-test=doc-zoom-box]', { visible: true, timeout: STEP }).catch(() => null)
  await p.waitForFunction(() => {
    const b = document.querySelector('[data-test=doc-zoom-box]')
    return b && b.getBoundingClientRect().width > 0
  }, { timeout: STEP }).catch(() => null)
  const s = await viewer(p)
  for (let i = 0; i < 4; i++) await p.keyboard.press('Tab')
  const trapped = (await viewer(p)).focusIn
  await p.keyboard.press('Escape')
  await p.waitForFunction(() => !document.querySelector('[data-test=doc-zoom]'), { timeout: STEP }).catch(() => null)
  const after = await p.evaluate((sel) => ({
    closed: !document.querySelector('[data-test=doc-zoom]'),
    back: document.activeElement === document.querySelector(sel) || Boolean(document.querySelector(sel)?.contains(document.activeElement)),
    /* the clicked section's text and code stay read (the preamble's empty box is always a textarea) */
    editing: Boolean(document.querySelector(sel)?.closest('[data-id]')?.querySelector('[data-test=ws-doc-text], [data-test=ws-doc-src]')),
  }), sel)
  return { ...s, trapped, ...after }
}

/** a page at `vp` holding the seeded doc with its picture uploaded */
async function docPage(vp) {
  const p = await browser.newPage()
  await p.setViewport(vp)
  await p.evaluateOnNewDocument(MEDIA_SIGN, CLIP.toString('base64'), MEDIA_VIDEO)
  await p.goto(server.base + '/workspace/docs', { waitUntil: 'networkidle2', timeout: NAV_TIMEOUT })
  await p.waitForFunction(() => typeof window.__wsDocTreeCall === 'function', { timeout: NAV_TIMEOUT })
  const D = await seed(p)
  await p.goto(`${server.base}/workspace/docs?doc=${D.doc}&view=doc`, { waitUntil: 'networkidle2', timeout: NAV_TIMEOUT })
  await applyViewport(p, vp)
  await p.waitForSelector('[data-test=ws-doc-para]', { visible: true, timeout: STEP }).catch(() => null)
  await addImage(p, D.pic, await widePng(p, dir))
  return { p, D }
}

const server = await startServer()
const browser = await launch()
const dir = mkdtempSync(join(tmpdir(), 'qto-doc-zoom-'))
try {
  const { p, D } = await docPage({ width: 1280, height: 800 })
  ok('the doc holds the picture (600x200), a fenced and a section code block', await p.evaluate((d) => Boolean(
    document.querySelector(`[data-id="${d.pic}"] [data-test=ws-doc-img]`)?.naturalWidth === 600
    && document.querySelector(`[data-id="${d.code}"] [data-test=ws-doc-para] .code-block pre`)
    && document.querySelector(`[data-id="${d.code}"] [data-test=ws-doc-src-view] pre`)), D))

  console.log('-- the picture')
  const img = await clickZoomEsc(p, `[data-id="${D.pic}"] [data-test=ws-doc-img]`)
  ok('a click on the picture opens the viewer, a modal dialog', img.open && img.kind === 'img' && img.modal, img)
  ok('the picture fills the viewport as far as it fits, inside it', img.open && inside(img) && fills(img), img)
  ok('the picture keeps its 3:1 ratio within 1%', img.open && ratioOk(img, 3), img)
  ok('Tab stays in the viewer; Esc closes it and focus is back on the picture; nothing is being edited', img.trapped && img.closed && img.back && !img.editing, img)

  console.log('-- the diagram (svg.qto-diagram)')
  ok('the diagram is in the read paragraph', await injectDiagram(p, D.dia))
  const svg = await clickZoomEsc(p, `[data-id="${D.dia}"] [data-test=e2e-diagram]`)
  ok('a click on the diagram opens the viewer', svg.open && svg.kind === 'svg', svg)
  ok('the diagram fills the viewport as far as it fits, its viewBox ratio 4:1 within 1% (not its 200x150 page box)', svg.open && inside(svg) && fills(svg) && ratioOk(svg, 4), svg)
  ok('Esc closes it, focus is back on the diagram, the paragraph stays read', svg.closed && svg.back && !svg.editing, svg)

  console.log('-- the code blocks')
  const cardFont = await p.$eval(`[data-id="${D.code}"] [data-test=ws-doc-para] .code-block pre`, (el) => parseFloat(getComputedStyle(el).fontSize))
  const fence = await clickZoomEsc(p, `[data-id="${D.code}"] [data-test=ws-doc-para] .code-block pre`)
  ok('a click on a fenced code block opens the viewer, inside the viewport', fence.open && fence.kind === 'code' && inside(fence), fence)
  ok('it shows the whole source with its line breaks (30 lines; the card shows 20), wrapped, no sideways scroll',
    fence.text === FENCE_LINES.join('\n') && !fence.sideways, { lines: (fence.text || '').split('\n').length, sideways: fence.sideways })
  ok('at a larger font than the card', fence.font > cardFont, { card: cardFont, viewer: fence.font })
  ok('Esc closes it, focus is back on the block, the paragraph stays read', fence.closed && fence.back && !fence.editing, fence)

  const srcSel = `[data-id="${D.code}"] [data-test=ws-doc-src-view] pre`
  await p.click(srcSel)
  await p.waitForSelector('[data-test=doc-zoom-edit]', { visible: true, timeout: STEP }).catch(() => null)
  const src = await viewer(p)
  ok('a click on a section code block opens the viewer with its source', src.open && src.text === SECTION_SRC, src)
  await p.mouse.click(4, 400)
  const backdrop = await p.waitForFunction(() => !document.querySelector('[data-test=doc-zoom]'), { timeout: STEP }).then(() => true, () => false)
  ok('a click on the backdrop closes it', backdrop)
  await p.click(srcSel)
  await p.waitForSelector('[data-test=doc-zoom-edit]', { visible: true, timeout: STEP }).catch(() => null)
  await p.click('[data-test=doc-zoom-edit]').catch(() => null)
  const edited = await p.waitForFunction((id) => document.activeElement === document.querySelector(`[data-id="${id}"] [data-test=ws-doc-src]`), { timeout: STEP }, D.code).then(() => true, () => false)
  ok('the viewer\'s Edit closes it and opens the section code\'s editor', edited && !(await viewer(p)).open)
  await p.evaluate(() => document.activeElement?.blur())

  console.log('-- media of the media route (DocMediaFigure, spec 190): a video and a picture')
  const mv = `[data-id="${D.media}"] video[data-test=ws-doc-media-video]`
  const mi = `[data-id="${D.media}"] img[data-test=ws-doc-media-img]`
  await p.waitForFunction((v, i) => document.querySelector(v)?.videoWidth > 0 && document.querySelector(i)?.naturalWidth === 300, { timeout: STEP }, mv, mi).catch(() => null)
  await p.$eval(mv, (v) => { v.muted = true; return v.play().then(() => true, () => false) }).catch(() => null)
  await drawVideo(p, mv)
  const vid = await clickZoomEsc(p, mv)
  ok('a click on a media video opens the viewer', vid.open && vid.kind === 'video' && vid.modal, vid)
  ok('the video fills the viewport as far as it fits, inside it, its 64x48 ratio within 1%', vid.open && inside(vid) && fills(vid) && ratioOk(vid, 64 / 48), vid)
  ok('the page\'s own video stands paused while the viewer shows it', vid.open && vid.paused, vid)
  ok('Esc closes it, focus is back on the video, the paragraph stays read', vid.closed && vid.back && !vid.editing, vid)
  /* round 2 W1: a video drawn at its own 64x48 takes no click on its surface (Chrome's controls keep it); its enlarge button does */
  const mz = `[data-id="${D.media}"] [data-test=ws-doc-media-zoom]`
  await p.$eval(mv, (v) => { v.style.width = ''; v.style.height = '' }).catch(() => null)
  const small = await p.$eval(mv, (v) => { const r = v.getBoundingClientRect(); return { w: r.width, h: r.height } }).catch(() => null)
  const btn = await clickZoomEsc(p, mz)
  ok('a 64x48 video\'s enlarge button opens the viewer on the video, as large as fits, 4:3 within 1%', small && small.h < 60 && btn.open && btn.kind === 'video' && inside(btn) && fills(btn) && ratioOk(btn, 64 / 48), { small, ...btn })
  ok('Esc closes it, focus is back on the button, the paragraph stays read', btn.closed && btn.back && !btn.editing, btn)
  const key = await clickZoomEsc(p, mz, 'key')
  ok('Enter on the focused enlarge button opens the viewer too, the paragraph stays read', key.open && key.kind === 'video' && key.closed && !key.editing, key)
  /* N1 of the round-2 review: after Esc the button is still a Tab stop (focus came back without tabindex=-1) */
  const tabs = await p.$eval(`[data-id="${D.media}"] figure`, (f) => ({ button: f.querySelector('[data-doc-zoom]')?.tabIndex, video: f.querySelector('video')?.tabIndex })).catch(() => null)
  ok('after Esc the enlarge button and the video stay in the Tab order (tabIndex 0)', tabs && tabs.button === 0 && tabs.video === 0, tabs)
  const zl = await p.$eval(mz, (b) => b.getAttribute('aria-label') || '').catch(() => '')
  ok('the enlarge button has its label (ws_doctree.expand)', zl.length > 0, { zl })
  const mpic = await clickZoomEsc(p, mi)
  ok('a click on a media picture opens the viewer, as large as fits, inside, 3:1 within 1%', mpic.open && mpic.kind === 'img' && inside(mpic) && fills(mpic) && ratioOk(mpic, 3), mpic)
  ok('Esc closes it, focus is back on the picture, the paragraph stays read', mpic.closed && mpic.back && !mpic.editing, mpic)

  console.log('-- fences a count over the text misreads: empty, quoted, CRLF line ends')
  const nBlocks = await p.evaluate((id) => {
    const pres = [...document.querySelectorAll(`[data-id="${id}"] [data-test=ws-doc-para] .code-block pre`)]
    pres.forEach((el, i) => el.setAttribute('data-e2e-n', String(i)))
    return pres.length
  }, D.drifts)
  ok('the section draws 4 code blocks: empty, quoted, 25 lines, last', nBlocks === 4, { nBlocks })
  const nth = (i) => `[data-id="${D.drifts}"] [data-e2e-n="${i}"]`
  const quoted = await clickZoomEsc(p, nth(1))
  ok('the quoted fence shows its own line', quoted.open && quoted.text === 'quoted-1', { text: quoted.text })
  const long = await clickZoomEsc(p, nth(2))
  ok('after an empty fence, the 25-line fence shows all its 25 lines (not the 20-line card)', long.open && long.text === LONG_LINES.join('\n'), { lines: (long.text || '').split('\n').length, first: (long.text || '').slice(0, 40) })
  const last = await clickZoomEsc(p, nth(3))
  ok('the last fence shows its own source', last.open && last.text === 'last-1', { text: last.text })
  await p.keyboard.press('Enter')
  const enterEdits = await p.waitForFunction((id) => Boolean(document.querySelector(`[data-id="${id}"] [data-test=ws-doc-text]`)), { timeout: STEP }, D.drifts).then(() => true, () => false)
  ok('Enter right after Esc on a code block opens the paragraph\'s editor', last.back && enterEdits, { back: last.back, enterEdits })
  await p.keyboard.press('Escape')
  await p.evaluate(() => document.activeElement?.blur())

  console.log('-- phone width 390x844')
  /* a fresh page opened at phone width: the mock doc lives in the page */
  /* a touch phone: Chrome gives a tap on <video controls> to its controls at any size, never a click (round 2 W1) */
  const { p: q, D: E } = await docPage({ width: 390, height: 844, isMobile: true, hasTouch: true })
  const touch = await q.evaluate(() => navigator.maxTouchPoints > 0 && matchMedia('(pointer: coarse)').matches)
  ok('the phone page is a touch page (maxTouchPoints, pointer: coarse)', touch, { touch })
  const phone = await clickZoomEsc(q, `[data-id="${E.pic}"] [data-test=ws-doc-img]`, 'tap')
  ok('on a phone the picture fills the width less the 16px gutter, ratio kept, inside', phone.open && Math.abs(phone.x - 16) < 1 && inside(phone) && ratioOk(phone, 3), phone)
  const qv = `[data-id="${E.media}"] video[data-test=ws-doc-media-video]`
  await q.waitForFunction((v) => document.querySelector(v)?.videoWidth > 0, { timeout: STEP }, qv).catch(() => null)
  const mpTap = await clickZoomEsc(q, `[data-id="${E.media}"] img[data-test=ws-doc-media-img]`, 'tap')
  ok('a tap on a media picture opens the viewer, inside, 3:1 within 1%', mpTap.open && mpTap.kind === 'img' && inside(mpTap) && ratioOk(mpTap, 3), mpTap)
  const tapTarget = await q.$eval(`[data-id="${E.media}"] [data-test=ws-doc-media-zoom]`, (b) => { const r = b.getBoundingClientRect(); return { w: r.width, h: r.height } }).catch(() => null)
  ok('the enlarge button is a 44px tap target on a touch phone', tapTarget && tapTarget.w >= 44 && tapTarget.h >= 44, { tapTarget })
  const qvid = await clickZoomEsc(q, `[data-id="${E.media}"] [data-test=ws-doc-media-zoom]`, 'tap')
  ok('a tap on the video\'s enlarge button opens it; the video fills the width less the 16px gutter, its 64x48 ratio within 1%, inside', qvid.open && qvid.kind === 'video' && Math.abs(qvid.x - 16) < 1 && inside(qvid) && ratioOk(qvid, 64 / 48), qvid)
} finally {
  await browser.close()
  await server.stop()
  rmSync(dir, { recursive: true, force: true })
}

const failed = results.filter((r) => !r.ok)
console.log(`\n${results.length - failed.length}/${results.length} passed`)
process.exit(failed.length ? 1 : 0)

