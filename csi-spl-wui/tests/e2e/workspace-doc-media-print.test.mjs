// Spec 190 row W3 (owner HUM-10, t1 bc3df46d, msg 653f9c91, Q7 A: "Pictures
// print inline; video and audio print as a card (caption, type, length); md
// export keeps the link"): a printed Qto doc shows a media-route picture
// inline, from a signed URL issued at print time, and a card (caption, type,
// length) for a video, an audio file and any other file; never a player.
//
// Done test, on the mock hub with a Dir signer: the mock tenant's issue route
// hands each call to window.__wsDocMediaSign, which this file answers from a
// local HMAC-signed byte server (the hub's DirSigner: path, expiry and both
// response overrides signed, 403 past the expiry, Range answered with 206).
// Print document, then emulateMedia print: the picture is loaded and shown,
// the video (8 s), the audio file (3 s) and the .pdf are cards with their
// caption, type and length, and no <video> or <audio> is rendered; the print
// asked for fresh URLs (a picture issued again after the view's own issue),
// and no signed URL is in the printed text. Print branch of the section with
// one picture and one video: page.pdf() is not empty and holds an image. The
// md export (the file menu) holds the hub paths byte for byte and no
// signature. On origin/master before W3 the print shows the tokens as text:
// no picture, no card (FAIL).
//
// The clip and the tone come from lib/media-clip.mjs; the picture is a PNG
// made here (zlib, no file on disk).
//
//   BASE_URL=<generated bundle> node tests/e2e/workspace-doc-media-print.test.mjs
import { createRequire } from 'node:module'
import { pathToFileURL } from 'node:url'
import { createHmac } from 'node:crypto'
import { createServer } from 'node:http'
import { deflateSync } from 'node:zlib'
import { startServer } from './lib/server.mjs'
import { CLIP, TONE } from './lib/media-clip.mjs'
import { CHROME_LAUNCH_ARGS } from './lib/viewport.mjs'

const NAV_TIMEOUT = Number(process.env.NAV_TIMEOUT ?? 60000)
const STEP = 15000
const TTL = 300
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

/** a w x h PNG of one colour (8-bit RGB, no filter) */
function png(w, h, [r, g, b]) {
  const crcTable = Array.from({ length: 256 }, (_, n) => {
    let c = n
    for (let k = 0; k < 8; k++) c = c & 1 ? 0xedb88320 ^ (c >>> 1) : c >>> 1
    return c >>> 0
  })
  const crc = (buf) => { let c = 0xffffffff; for (const x of buf) c = crcTable[(c ^ x) & 0xff] ^ (c >>> 8); return (c ^ 0xffffffff) >>> 0 }
  const chunk = (type, data) => {
    const td = Buffer.concat([Buffer.from(type), data])
    const len = Buffer.alloc(4); len.writeUInt32BE(data.length)
    const c = Buffer.alloc(4); c.writeUInt32BE(crc(td))
    return Buffer.concat([len, td, c])
  }
  const ihdr = Buffer.alloc(13)
  ihdr.writeUInt32BE(w, 0); ihdr.writeUInt32BE(h, 4); ihdr[8] = 8; ihdr[9] = 2
  const row = Buffer.concat([Buffer.from([0]), Buffer.from(Array.from({ length: w }, () => [r, g, b]).flat())])
  const raw = Buffer.concat(Array.from({ length: h }, () => row))
  return Buffer.concat([Buffer.from([0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a]), chunk('IHDR', ihdr), chunk('IDAT', deflateSync(raw)), chunk('IEND', Buffer.alloc(0))])
}

/* the media of the test document, by name: its bytes and type; the .pdf is a file (a card, never asked at print) */
const hex = (c) => c.repeat(64)
const PIC = `${hex('a')}.png`
const VID = `${hex('b')}.webm`
const AUD = `${hex('c')}.wav`
const PDF = `${hex('d')}.pdf`
const MEDIA = {
  [PIC]: { bytes: png(64, 48, [200, 40, 40]), type: 'image/png' },
  [VID]: { bytes: CLIP, type: 'video/webm' },
  [AUD]: { bytes: TONE, type: 'audio/wav' },
}

/* ── the Dir signer: the hub's DirSigner, on its own port ────────────────── */
const SECRET = 'w3-e2e-dir-signer'
const now = () => Math.floor(Date.now() / 1000)
const issued = {} /* name -> issue count */
const served = [] /* { name, status } */
const sig = (key, exp, rt, rd) => createHmac('sha256', SECRET).update([key, exp, rt, rd].join('\n')).digest('hex')

const signer = createServer((req, res) => {
  const u = new URL(req.url, 'http://x')
  const name = decodeURIComponent(u.pathname.replace(/^\/signed\//, ''))
  const exp = u.searchParams.get('X-Exp') || ''
  const rt = u.searchParams.get('response-content-type') || ''
  const rd = u.searchParams.get('response-content-disposition') || ''
  const m = MEDIA[name]
  if (!m || u.searchParams.get('X-Sig') !== sig(name, exp, rt, rd) || Number(exp) <= now()) {
    served.push({ name, status: 403 })
    res.writeHead(403, { 'content-type': 'text/plain' })
    return res.end('signature does not match or has expired')
  }
  const all = m.bytes.length
  const r = /^bytes=(\d+)-(\d*)$/.exec(req.headers.range || '')
  const head = { 'content-type': rt, 'content-disposition': rd, 'accept-ranges': 'bytes', 'x-content-type-options': 'nosniff' }
  if (!r) {
    served.push({ name, status: 200 })
    res.writeHead(200, { ...head, 'content-length': all })
    return res.end(m.bytes)
  }
  const a = Number(r[1])
  const b = Math.min(r[2] ? Number(r[2]) : all - 1, all - 1)
  served.push({ name, status: 206 })
  res.writeHead(206, { ...head, 'content-length': b - a + 1, 'content-range': `bytes ${a}-${b}/${all}` })
  res.end(m.bytes.subarray(a, b + 1))
})
await new Promise((resolve) => signer.listen(0, '127.0.0.1', resolve))
const SIGNER = `http://127.0.0.1:${signer.address().port}`

/** the issue route's answer for one name (C5): {url, expires_at}, or the 404 of C1 */
function issue(name) {
  issued[name] = (issued[name] || 0) + 1
  const m = MEDIA[name]
  if (!m) return { status: 404, body: { error: 'not_found', message: 'no such media' } }
  const exp = String(now() + TTL)
  const rt = m.type
  const rd = 'inline'
  const q = new URLSearchParams({ 'X-Exp': exp, 'X-N': String(issued[name]), 'response-content-type': rt, 'response-content-disposition': rd, 'X-Sig': sig(name, exp, rt, rd) })
  return { status: 200, body: { url: `${SIGNER}/signed/${encodeURIComponent(name)}?${q}`, expires_at: new Date(Number(exp) * 1000).toISOString().replace(/\.\d{3}Z$/, 'Z') } }
}

const server = await startServer()
const browser = await launch()
try {
  const p = await browser.newPage()
  await p.exposeFunction('__wsDocMediaSignNode', (_doc, name) => issue(name))
  await p.evaluateOnNewDocument(() => {
    window.__wsDocMediaSign = (doc, name) => window.__wsDocMediaSignNode(doc, name)
    window.__printed = 0
    window.print = () => { window.__printed += 1 }
  })
  await p.goto(server.base + '/workspace/docs', { waitUntil: 'networkidle2', timeout: NAV_TIMEOUT })
  await p.waitForFunction(() => typeof window.__wsDocTreeCall === 'function', { timeout: NAV_TIMEOUT })
  const tok = (caption, name) => `![${caption}](/v1/workspace/doctree/{doc}/media/${name})`
  const clipBody = ['Before', tok('Site map', PIC), tok('Walkthrough', VID), 'After'].join('\n')
  const moreBody = [tok('Theme', AUD), tok('Q3 report', PDF)].join('\n')
  const D = await p.evaluate(async (clipBody, moreBody) => {
    const call = window.__wsDocTreeCall
    const d = await call('POST', '', { title: 'E2E doc media print' })
    const a = await call('POST', `/${d.id}/items`, { rev: d.rev, anchor: d.root, where: 'child', ord: 1, title: 'Clip', body: clipBody.replaceAll('{doc}', d.id) })
    const b = await call('POST', `/${d.id}/items`, { rev: a.rev, anchor: d.root, where: 'child', ord: 2, title: 'More', body: moreBody.replaceAll('{doc}', d.id) })
    return { doc: d.id, clip: a.item, more: b.item, clipBody: clipBody.replaceAll('{doc}', d.id), moreBody: moreBody.replaceAll('{doc}', d.id) }
  }, clipBody, moreBody)
  const nav = (to) => p.evaluate((to) => document.querySelector('#__nuxt').__vue_app__.config.globalProperties.$router.push(to), to)
  await nav('/')
  await p.waitForFunction(() => !document.querySelector('[data-test=ws-doc-view]'), { timeout: STEP }).catch(() => null)
  await nav(`/workspace/docs?doc=${D.doc}&view=doc`)
  await p.waitForSelector(`[data-test=ws-doc-row][data-id="${D.clip}"] [data-test=ws-doc-media-video]`, { timeout: STEP }).catch(() => null)
  const viewIssued = { ...issued }

  /* 1. print document: the page asks for fresh URLs, then prints */
  await p.click('[data-test=ws-doc-file-btn]').catch(() => null)
  await p.click('[data-test=ws-doc-file-menu-print]').catch(() => null)
  await p.waitForFunction(() => window.__printed === 1, { timeout: STEP }).catch(() => null)
  ok('print document called the browser\'s print once', await p.evaluate(() => window.__printed === 1))
  ok('the print asked the hub for a fresh URL of the picture, the video and the audio file at print time',
    issued[PIC] > (viewIssued[PIC] || 0) && issued[VID] > (viewIssued[VID] || 0) && issued[AUD] > (viewIssued[AUD] || 0) && !issued[PDF], { viewIssued, issued })

  /* 2. as printed (emulateMedia print): the picture inline, the cards, no player */
  await p.emulateMediaType('print')
  const out = await p.evaluate((PIC, VID, AUD, PDF) => {
    const shown = (el) => Boolean(el) && el.getClientRects().length > 0 && getComputedStyle(el).visibility !== 'hidden'
    const art = document.querySelector('[data-test=ws-doc-print]')
    const fig = art?.querySelector(`[data-test=ws-doc-print-media-pic][data-name="${PIC}"]`)
    const img = fig?.querySelector('img')
    const card = (n) => {
      const c = art?.querySelector(`[data-test=ws-doc-print-card][data-name="${n}"]`)
      return c && { shown: shown(c), name: c.querySelector('[data-test=ws-doc-file-name]')?.textContent, type: c.querySelector('[data-test=ws-doc-file-type]')?.textContent, length: c.querySelector('[data-test=ws-doc-file-length]')?.textContent || '', button: Boolean(c.querySelector('button')) }
    }
    return {
      art: shown(art),
      view: shown(document.querySelector('[data-test=ws-doc-view]')),
      pic: { shown: shown(img), loaded: Boolean(img?.complete && img.naturalWidth === 64), caption: fig?.querySelector('figcaption')?.textContent },
      vid: card(VID), aud: card(AUD), pdf: card(PDF),
      players: [...document.querySelectorAll('video,audio')].filter(shown).length,
      inPrint: art ? art.querySelectorAll('video,audio,iframe,object,embed').length : -1,
      text: art?.innerText || '',
    }
  }, PIC, VID, AUD, PDF)
  ok('as printed, the print is shown and the doc view is not', out.art && !out.view, { art: out.art, view: out.view })
  ok('the picture prints inline, loaded, with its caption', out.pic.shown && out.pic.loaded && out.pic.caption === 'Site map', out.pic)
  ok('the video prints as a card: caption, type, length', out.vid?.shown && out.vid.name === 'Walkthrough' && out.vid.type === 'WEBM video' && out.vid.length === 'Length: 0:08' && !out.vid.button, out.vid)
  ok('the audio file prints as a card: caption, type, length', out.aud?.shown && out.aud.name === 'Theme' && out.aud.type === 'WAV audio' && out.aud.length === 'Length: 0:03' && !out.aud.button, out.aud)
  ok('the .pdf prints as the download card, no button', out.pdf?.shown && out.pdf.name === 'Q3 report' && out.pdf.type === 'PDF file' && !out.pdf.button, out.pdf)
  ok('no <video> or <audio> is rendered as printed, and the print holds no player or frame', out.players === 0 && out.inPrint === 0, { players: out.players, inPrint: out.inPrint })
  ok('no signed URL is in the printed text', !out.text.includes(SIGNER) && !out.text.includes('X-Sig') && /Walkthrough/.test(out.text), { text: out.text.slice(0, 200) })
  await p.emulateMediaType(null)
  await p.evaluate(() => window.dispatchEvent(new Event('afterprint')))

  /* 3. print branch of the section with one picture and one video: the PDF is not empty and holds the picture */
  await p.evaluate((id) => document.querySelector(`[data-test=ws-doc-row][data-id="${id}"] [data-test=ws-doc-title]`)?.scrollIntoView({ block: 'center' }), D.clip)
  await p.click(`[data-test=ws-doc-row][data-id="${D.clip}"] [data-test=ws-doc-title]`, { button: 'right' }).catch(() => null)
  const item = await p.waitForSelector('[data-testid="ws-doc-menu-print"]', { visible: true, timeout: STEP }).catch(() => null)
  await item?.click()
  await p.waitForFunction(() => window.__printed === 2, { timeout: STEP }).catch(() => null)
  const branch = await p.evaluate(() => ({
    items: [...document.querySelectorAll('[data-test=ws-doc-print-item]')].length,
    pic: Boolean(document.querySelector('[data-test=ws-doc-print-media-pic] img')?.naturalWidth),
    cards: [...document.querySelectorAll('[data-test=ws-doc-print-card]')].map((c) => c.dataset.name),
  }))
  ok('print branch prints the one section: its picture and its video card', branch.items === 1 && branch.pic && JSON.stringify(branch.cards) === JSON.stringify([VID]), branch)
  const pdf = Buffer.from(await p.pdf({ format: 'A4', printBackground: false }))
  const latin = pdf.toString('latin1')
  ok('page.pdf() of the section with one picture and one video is not empty and holds an image',
    pdf.length > 1500 && latin.startsWith('%PDF-') && /\/Type\s*\/Page\b/.test(latin) && /\/Subtype\s*\/Image/.test(latin), { bytes: pdf.length, image: /\/Subtype\s*\/Image/.test(latin) })
  await p.evaluate(() => window.dispatchEvent(new Event('afterprint')))

  /* 4. the md export keeps the hub-path tokens byte for byte and holds no signed URL */
  const md = await p.evaluate(async () => {
    let text = ''
    const real = URL.createObjectURL
    URL.createObjectURL = (b) => { b.text().then((t) => { text = t }); return real.call(URL, b) }
    document.querySelector('[data-test=ws-doc-file-btn]')?.click()
    await new Promise((r) => setTimeout(r, 300))
    document.querySelector('[data-test=ws-doc-file-menu-export_md], [data-test=ws-doc-file-menu-md]')?.click()
    for (let i = 0; i < 50 && !text; i++) await new Promise((r) => setTimeout(r, 100))
    URL.createObjectURL = real
    return text
  })
  ok('the md export holds both bodies as stored, every media token byte for byte', md.includes(D.clipBody) && md.includes(D.moreBody), { md: md.slice(0, 300) })
  ok('the md export holds no signed URL', md.length > 0 && !md.includes(SIGNER) && !md.includes('X-Sig') && !md.includes('X-Goog-Signature'))
} finally {
  await browser.close()
  await server.stop()
  signer.close()
}

const failed = results.filter((r) => !r.ok).length
console.log(failed ? `workspace-doc-media-print: ${failed} FAILED` : `workspace-doc-media-print: all ${results.length} passed`)
process.exit(failed ? 1 : 0)
