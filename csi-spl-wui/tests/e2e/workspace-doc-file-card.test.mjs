// Spec 190 row W4, contract C10 (owner HUM-10, t1 bc3df46d, msg 653f9c91,
// Q4 B: "A, plus any other file shown as a download card"): a file of a Qto
// doc that is not a picture, a video or an audio file shows as a download
// card (name, type, a Download button), never inline. A click asks the hub for
// a fresh signed URL (C5) and downloads it: the store answers `attachment` +
// `application/octet-stream`, the page stays where it is and nothing of the
// file runs in it.
//
// Done test, on the mock hub with a Dir signer: the mock tenant's issue route
// hands each call to window.__wsDocMediaSign, which this file answers from a
// local HMAC-signed byte server (the hub's DirSigner: path, expiry and both
// response overrides signed, kind file always attachment + octet-stream).
// A .pdf and a .html card render with no frame, object or embed and no URL
// before a click; each click issues a new URL and Chrome saves the file
// (Browser.downloadProgress "completed", the bytes as served); the .html never
// runs; an issue 404 shows "no longer available". On origin/master before W4
// the tokens stay text: no card (FAIL).
//
//   BASE_URL=<generated bundle> node tests/e2e/workspace-doc-file-card.test.mjs
import { createRequire } from 'node:module'
import { pathToFileURL } from 'node:url'
import { createHmac } from 'node:crypto'
import { createServer } from 'node:http'
import { mkdtempSync, readFileSync, rmSync } from 'node:fs'
import { tmpdir } from 'node:os'
import { join } from 'node:path'
import { startServer } from './lib/server.mjs'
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

/* the files of the test document, by name; the .html would set a mark in any page it ran in */
const hex = (c) => c.repeat(64)
const PDF = `${hex('a')}.pdf`
const HTML = `${hex('b')}.html`
const GONE = `${hex('c')}.zip`
const FILES = {
  [PDF]: { bytes: Buffer.from('%PDF-1.4\n% W4 e2e\n1 0 obj << >> endobj\ntrailer << >>\n%%EOF\n'), caption: 'Q3 report' },
  [HTML]: { bytes: Buffer.from('<!doctype html><script>try{(window.opener||window.top||window).__w4ran=1}catch(e){}</script><p>ran</p>'), caption: 'page' },
  [GONE]: { gone: true, caption: 'archive' },
}

/* ── the Dir signer: the hub's DirSigner, on its own port ────────────────── */
const SECRET = 'w4-e2e-dir-signer'
const now = () => Math.floor(Date.now() / 1000)
const issued = {} /* name -> issue count */
const urls = {} /* name -> every URL issued */
const served = [] /* { name, status, type, disposition } */
const sig = (key, exp, rt, rd, n) => createHmac('sha256', SECRET).update([key, exp, rt, rd, n].join('\n')).digest('hex')

const signer = createServer((req, res) => {
  const u = new URL(req.url, 'http://x')
  const name = decodeURIComponent(u.pathname.replace(/^\/signed\//, ''))
  const q = (k) => u.searchParams.get(k) || ''
  const f = FILES[name]
  if (!f || f.gone || q('X-Sig') !== sig(name, q('X-Exp'), q('response-content-type'), q('response-content-disposition'), q('X-N')) || Number(q('X-Exp')) <= now()) {
    served.push({ name, status: 403 })
    res.writeHead(403, { 'content-type': 'text/plain' })
    return res.end('signature does not match or has expired')
  }
  const head = { 'content-type': q('response-content-type'), 'content-disposition': q('response-content-disposition'), 'x-content-type-options': 'nosniff', 'content-length': f.bytes.length }
  served.push({ name, status: 200, type: head['content-type'], disposition: head['content-disposition'] })
  res.writeHead(200, head)
  res.end(f.bytes)
})
await new Promise((resolve) => signer.listen(0, '127.0.0.1', resolve))
const SIGNER = `http://127.0.0.1:${signer.address().port}`

/** the issue route's answer (C5, C10): a kind file URL is always attachment + application/octet-stream; a gone file 404 */
function issue(name) {
  issued[name] = (issued[name] || 0) + 1
  const f = FILES[name]
  if (!f || f.gone) return { status: 404, body: { error: 'not_found', message: 'no such media' } }
  const exp = String(now() + TTL)
  const rt = 'application/octet-stream'
  const rd = `attachment; filename="${name}"`
  const n = String(issued[name])
  const qs = new URLSearchParams({ 'X-Exp': exp, 'X-N': n, 'response-content-type': rt, 'response-content-disposition': rd, 'X-Sig': sig(name, exp, rt, rd, n) })
  const url = `${SIGNER}/signed/${encodeURIComponent(name)}?${qs}`
  ;(urls[name] ||= []).push(url)
  return { status: 200, body: { url, expires_at: new Date(Number(exp) * 1000).toISOString().replace(/\.\d{3}Z$/, 'Z') } }
}

const dir = mkdtempSync(join(tmpdir(), 'w4-e2e-dl-'))
const server = await startServer()
const browser = await launch()
try {
  /* downloads go to this run's own dir, with their events (Browser domain: every page of the browser) */
  const cdp = await browser.target().createCDPSession()
  await cdp.send('Browser.setDownloadBehavior', { behavior: 'allow', downloadPath: dir, eventsEnabled: true })
  const begun = new Map() /* guid -> { url, file } */
  const done = []
  cdp.on('Browser.downloadWillBegin', (e) => begun.set(e.guid, { url: e.url, file: e.suggestedFilename }))
  cdp.on('Browser.downloadProgress', (e) => { if (e.state === 'completed') done.push({ ...begun.get(e.guid), guid: e.guid }) })
  const downloaded = (name, count) => new Promise((resolve) => {
    const t0 = Date.now()
    const tick = () => {
      const hits = done.filter((d) => d.url?.startsWith(`${SIGNER}/signed/${name}?`))
      if (hits.length >= count || Date.now() - t0 > STEP) return resolve(hits)
      setTimeout(tick, 100)
    }
    tick()
  })

  const p = await browser.newPage()
  await p.exposeFunction('__wsDocMediaSignNode', (_doc, name) => issue(name))
  await p.evaluateOnNewDocument(() => { window.__wsDocMediaSign = (doc, name) => window.__wsDocMediaSignNode(doc, name) })
  await p.goto(server.base + '/workspace/docs', { waitUntil: 'networkidle2', timeout: NAV_TIMEOUT })
  await p.waitForFunction(() => typeof window.__wsDocTreeCall === 'function', { timeout: NAV_TIMEOUT })
  const body = Object.entries(FILES).map(([n, f]) => `![${f.caption}](/v1/workspace/doctree/{doc}/media/${n})`).join('\n')
  const D = await p.evaluate(async (body) => {
    const call = window.__wsDocTreeCall
    const d = await call('POST', '', { title: 'E2E doc file card' })
    const r = await call('POST', `/${d.id}/items`, { rev: d.rev, anchor: d.root, where: 'child', ord: 1, title: 'Files', body: 'Files below\n' + body.replaceAll('{doc}', d.id) })
    return { doc: d.id, item: r.item }
  }, body)
  const nav = (to) => p.evaluate((to) => document.querySelector('#__nuxt').__vue_app__.config.globalProperties.$router.push(to), to)
  await nav('/')
  await p.waitForFunction(() => !document.querySelector('[data-test=ws-doc-view]'), { timeout: STEP }).catch(() => null)
  await nav(`/workspace/docs?doc=${D.doc}&view=doc`)
  const row = `[data-test=ws-doc-row][data-id="${D.item}"]`
  const card = (n) => `${row} [data-test=ws-doc-file][data-name="${n}"]`
  /* a click on a card that is not there (origin/master before W4) is a FAIL row below, not a crash */
  const click = (sel) => p.click(sel).catch(() => null)
  await p.waitForSelector(card(PDF), { timeout: STEP }).catch(() => null)

  /* 1. both a .pdf and a .html render the card, nothing inline, no URL before a click */
  const seen = await p.$eval(row, (r, names) => names.map((n) => {
    const c = r.querySelector(`[data-test=ws-doc-file][data-name="${n}"]`)
    return { n, card: Boolean(c), name: c?.querySelector('[data-test=ws-doc-file-name]')?.textContent?.trim(), type: c?.querySelector('[data-test=ws-doc-file-type]')?.textContent?.trim(), button: Boolean(c?.querySelector('button[data-test=ws-doc-file-download]')) }
  }).concat([{ inline: [...r.querySelectorAll('iframe,object,embed,video,audio,[data-test=ws-doc-file] img')].length, urls: r.innerHTML.includes('/signed/') }]), [PDF, HTML])
    .catch((e) => [{ err: String(e) }])
  const [pdfCard, htmlCard, page] = seen
  ok('a .pdf token renders the download card: its name and type and a Download button', pdfCard?.card && pdfCard.name === 'Q3 report' && pdfCard.type === 'PDF file' && pdfCard.button, pdfCard)
  ok('a .html token renders the download card too', htmlCard?.card && htmlCard.name === 'page' && htmlCard.type === 'HTML file' && htmlCard.button, htmlCard)
  ok('no <iframe>, <object>, <embed>, player or preview in the section, and no signed URL before a click', page?.inline === 0 && page.urls === false && !issued[PDF] && !issued[HTML], { page, issued })

  /* 2. a click issues a fresh URL; the store answers attachment + octet-stream; Chrome saves the bytes; the page stays */
  const at = p.url()
  await click(`${card(PDF)} [data-test=ws-doc-file-download]`)
  const pdf1 = await downloaded(PDF, 1)
  const s1 = served.filter((s) => s.name === PDF)
  ok('the click issued one URL and the store answered 200 attachment + application/octet-stream',
    issued[PDF] === 1 && s1.length === 1 && s1[0].status === 200 && s1[0].type === 'application/octet-stream' && /^attachment; filename="/.test(s1[0].disposition), { issued: issued[PDF], s1 })
  const file1 = pdf1[0] ? readFileSync(join(dir, pdf1[0].file)) : null
  ok('Chrome downloaded the file (completed, the bytes as served, named as the store said)',
    pdf1.length === 1 && pdf1[0].file === PDF && file1?.equals(FILES[PDF].bytes), { pdf1, bytes: file1?.length })
  const stay = await p.evaluate(() => ({ url: location.href, editing: Boolean(document.querySelector('[data-test=ws-doc-row] textarea:focus')) }))
  ok('the page did not navigate and the paragraph did not open for editing', stay.url === at && !stay.editing, { at, stay })

  /* 3. a second click asks again: a new URL, never one kept from before */
  await click(`${card(PDF)} [data-test=ws-doc-file-download]`)
  const pdf2 = await downloaded(PDF, 2)
  ok('each click issues a fresh URL (2 issues, 2 different URLs, 2 downloads)', issued[PDF] === 2 && urls[PDF]?.length === 2 && urls[PDF][0] !== urls[PDF][1] && pdf2.length === 2, { issued: issued[PDF], downloads: pdf2.length })

  /* 4. the .html downloads and never runs: not in this page, not in a new tab */
  const pages = (await browser.pages()).length
  await click(`${card(HTML)} [data-test=ws-doc-file-download]`)
  const html1 = await downloaded(HTML, 1)
  const ran = await p.evaluate(() => window.__w4ran === 1)
  ok('the .html file is downloaded as attachment, not rendered: no mark set, no new tab',
    html1.length === 1 && !ran && (await browser.pages()).length === pages && served.some((s) => s.name === HTML && /^attachment/.test(s.disposition)), { html1, ran })

  /* 5. the issue answers 404 (access gone): "no longer available", the card stays, nothing downloads */
  await click(`${card(GONE)} [data-test=ws-doc-file-download]`)
  await p.waitForSelector(`${card(GONE)} [data-test=ws-doc-file-gone]`, { timeout: STEP }).catch(() => null)
  const gone = await p.$eval(card(GONE), (c) => ({ text: c.querySelector('[data-test=ws-doc-file-gone]')?.textContent?.trim() || '', state: c.dataset.state })).catch(() => ({}))
  ok('an issue 404 shows "no longer available" on the card, and nothing is downloaded', /no longer available/i.test(gone.text || '') && gone.state === 'gone' && issued[GONE] === 1 && !done.some((d) => d.url?.includes(GONE)), gone)

  /* 6. the document's text still names the hub paths only */
  const saved = await p.evaluate(async (d, id) => (await window.__wsDocTreeCall('GET', `/${d}/subtree`)).items.find((x) => x.id === id).body, D.doc, D.item)
  ok('the section body holds the hub paths, never a signed URL', !saved.includes(SIGNER) && !saved.includes('X-Sig') && saved.includes(`/media/${PDF})`), { saved })
} finally {
  await browser.close()
  await server.stop()
  signer.close()
  rmSync(dir, { recursive: true, force: true })
}

const failed = results.filter((r) => !r.ok).length
console.log(failed ? `workspace-doc-file-card: ${failed} FAILED` : `workspace-doc-file-card: all ${results.length} passed`)
process.exit(failed ? 1 : 0)
