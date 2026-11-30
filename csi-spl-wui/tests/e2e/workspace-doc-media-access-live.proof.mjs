// Spec 190 row E1, live on dev (owner HUM-10, t1 bc3df46d, msg b04212f4:
// "whoever has access t othe qto doc , must have access to the media files as
// well"; msg 653f9c91, Q2 B: "A short-lived signed URL (5 min) issued after
// the doc check (works for anyone holding it until it expires)", Q6 A:
// "Access follows the doc at every fetch").
//
// Two members of one workspace sign in through the WUI form, each in its own
// browser context. The OWNER builds a throwaway document "(delete me) E1
// media access <ts>", pastes a WebM video into its section in the editor (the
// W1 path: POST .../media), then opens the view and plays it: the <video> src
// is a signed URL of the bucket host (C9) and the bucket answers 200/206. The
// READER (the second member) then runs the access scenario of
// lib/doc-media-access.mjs against the real hub and bucket: issued a URL
// (200, 300 s), the owner locks the document to themselves, the reader's next
// issue answers 404 not_found, the URL already out still reads until its
// expiry, and is refused after it: GCS answers 400 ExpiredToken there, not the
// 403 of C8 (measured on dev 2026-11-30, n=1). This waits the real 300 s (about 6 min a
// run). The red control of the row (the same scenario against an issue route
// without the doc check FAILS) runs on a mock hub, never on dev:
// workspace-doc-media-access.test.mjs.
//
// WRITES one document and one video in the workspace (deleted again unless
// KEEP=1); the lock is lifted before the delete. A test workspace or dev only.
//
//   BASE=https://dev.<BASE_DOMAIN> EMAIL=<owner member> PW_FILE=<0600 file> \
//     READER_EMAIL=<second member> READER_PW_FILE=<0600 file> OUT=<dir> \
//     [TENANT=t1] [KEEP=1] [CHROME_PATH=...] [PUPPETEER_CORE=<path>] \
//     node tests/e2e/workspace-doc-media-access-live.proof.mjs
//
// The passwords are read from their files and never printed; a signed URL is
// printed without its query. Exit 0 = every step PASS.
import { readFileSync, writeFileSync, mkdirSync } from 'node:fs'
import { loadPuppeteer, need, sleep } from './lib/proof.mjs'
import { accessScenario, bare, EXPIRED_GCS } from './lib/doc-media-access.mjs'
import { CLIP } from './lib/media-clip.mjs'

const BASE = need('BASE').replace(/\/+$/, '')
const OUT = need('OUT')
const OWNER = { email: need('EMAIL'), pw: readFileSync(need('PW_FILE'), 'utf8').trim() }
const READER = { email: need('READER_EMAIL'), pw: readFileSync(need('READER_PW_FILE'), 'utf8').trim() }
const TENANT = process.env.TENANT || 't1'
const STEP = 30000
const TOKEN = /!\[[^\]\n]*\]\(\/v1\/workspace\/doctree\/([^/\s()]+)\/media\/([0-9a-f]{64}\.webm)\)/
mkdirSync(OUT, { recursive: true })

const res = { base: BASE, at: new Date().toISOString(), tenant: TENANT, steps: [], console: [] }
let failed = 0
const step = (name, ok, ev = {}) => {
  res.steps.push({ name, ok, ...ev })
  if (!ok) failed++
  console.log(ok ? 'PASS' : 'FAIL', name, JSON.stringify(ev))
}

/** page.goto, once more after a net:: error (the box's network changed under
    Chrome: ERR_NETWORK_CHANGED, seen on 3 of 4 runs 2026-11-30); never after
    an HTTP answer */
async function goto(p, url) {
  try { return await p.goto(url, { waitUntil: 'networkidle2' }) } catch (e) {
    if (!/net::ERR_/.test(String(e))) throw e
    res.console.push(`goto retry ${url.split('?')[0]}: ${String(e).slice(0, 120)}`)
    await sleep(2000)
    return p.goto(url, { waitUntil: 'networkidle2' })
  }
}

/** sign in through the WUI form in a fresh context; the page and the hub origin */
async function signIn(browser, who, tag) {
  const ctx = await browser.createBrowserContext()
  const p = await ctx.newPage()
  await p.setViewport({ width: 1280, height: 900 })
  p.on('console', (m) => { if (m.type() === 'error') res.console.push(`${tag}: ${m.text().slice(0, 300)}`) })
  p.on('pageerror', (e) => res.console.push(`${tag} pageerror: ${String(e).slice(0, 300)}`))
  await goto(p, `${BASE}/login?tenant=${encodeURIComponent(TENANT)}&redirect=${encodeURIComponent('/workspace/docs')}`)
  await p.waitForSelector('[data-test=native-auth-email]')
  await p.type('[data-test=native-auth-email]', who.email)
  await p.type('[data-test=native-auth-password]', who.pw)
  await p.click('[data-test=native-auth-submit]')
  const ok = await p.waitForSelector('[data-test=user-menu-trigger]', { timeout: STEP }).then(() => true, () => false)
  step(`${tag} signs in`, ok, { url: p.url() })
  if (!ok) throw new Error(`${tag} not signed in`)
  const site = new URL(p.url()).origin
  const api = await p.evaluate(async () => {
    const c = await (await fetch('/config.json', { cache: 'no-store' })).json().catch(() => ({}))
    return String(c.apiBase || '').replace(/\/+$/, '')
  })
  return { p, site, api }
}

/** one hub call with the page's session: { status, body } */
const call = (s, method, path, body) => s.p.evaluate(async (api, method, path, body) => {
  const r = await fetch(api + path, { method, credentials: 'include', cache: 'no-store', headers: body ? { 'content-type': 'application/json' } : {}, body: body ? JSON.stringify(body) : undefined })
  return { status: r.status, body: await r.json().catch(() => ({})) }
}, s.api, method, path, body)

const docPath = '/v1/workspace/doctree'
const reader = (s) => ({
  issue: (doc, name) => call(s, 'POST', `${docPath}/${doc}/media/${name}/url`),
  lock: async (doc, restricted) => {
    const head = await call(s, 'GET', `${docPath}/${doc}`)
    return call(s, 'PUT', `${docPath}/${doc}/lock`, { restricted, rev: head.body?.rev })
  },
})

/** one GET of a signed URL from node: no cookie, no bearer, a 16-byte Range.
    A network error (no HTTP answer) is tried once more and recorded; an HTTP
    status never is. */
async function fetchSigned(url) {
  for (let i = 0; ; i++) {
    try {
      const r = await fetch(url, { headers: { range: 'bytes=0-15' } })
      const buf = Buffer.from(await r.arrayBuffer())
      return { status: r.status, bytes: buf.length, text: r.ok ? '' : buf.toString('utf8'), ...(i ? { net_retry: i } : {}) }
    } catch (e) {
      res.console.push(`fetchSigned ${bare(url)}: ${String(e)} ${String(e.cause || '')}`.slice(0, 300))
      if (i >= 1) return { status: 0, bytes: 0, text: `${e} ${e.cause || ''}` }
      await sleep(1000)
    }
  }
}

/* the store's clock is the bucket's: the wall clock, waited for */
const waitPast = async (ms) => { while (Date.now() <= ms) await sleep(Math.min(5000, ms - Date.now() + 50)) }

const puppeteer = await loadPuppeteer()
const browser = await puppeteer.launch({ executablePath: process.env.CHROME_PATH || '/usr/bin/google-chrome', headless: true, args: ['--no-sandbox', '--autoplay-policy=no-user-gesture-required'] })
let own = null
let D = null
try {
  res.build = await (await fetch(BASE + '/build.json')).json().catch(() => ({}))
  own = await signIn(browser, OWNER, 'owner')
  const rd = await signIn(browser, READER, 'reader')
  step('both members talk to the same hub', Boolean(own.api) && own.api === rd.api, { owner: own.api, reader: rd.api })

  /* 1. the owner's throwaway document, one section */
  const title = `(delete me) E1 media access ${new Date().toISOString()}`
  const d = await call(own, 'POST', docPath, { title })
  const it = d.status < 300 ? await call(own, 'POST', `${docPath}/${d.body.id}/items`, { rev: d.body.rev, anchor: d.body.root, where: 'child', ord: 1, title: 'Media', body: 'Media below' }) : { status: 0, body: {} }
  D = { doc: d.body?.id, item: it.body?.item }
  step('the owner builds a document with one section', d.status < 300 && it.status < 300 && Boolean(D.item), { doc: D.doc, status: [d.status, it.status] })
  if (!D.item) throw new Error('no document')

  /* 2. the owner pastes a WebM video into the section in the editor (W1: POST .../media) */
  const p = own.p
  const uploads = []
  p.on('response', (r) => { if (/\/media$/.test(new URL(r.url()).pathname) && r.request().method() === 'POST') uploads.push(r.status()) })
  await goto(p, `${own.site}/workspace/docs?doc=${D.doc}&view=doc`)
  const row = `[data-test=ws-doc-row][data-id="${D.item}"]`
  const box = `${row} [data-test=ws-doc-text]`
  await p.waitForSelector(`${row} [data-test=ws-doc-para] .wsdoc__run`, { visible: true, timeout: STEP })
  await p.click(`${row} [data-test=ws-doc-para] .wsdoc__run`)
  await p.waitForFunction((sel) => document.activeElement === document.querySelector(sel), { timeout: STEP }, box).catch(() => null)
  await p.evaluate((sel, b64) => {
    const el = document.querySelector(sel)
    el.focus()
    el.setSelectionRange(el.value.length, el.value.length)
    const dt = new DataTransfer()
    dt.items.add(new File([Uint8Array.from(atob(b64), (c) => c.charCodeAt(0))], 'E1 clip.webm', { type: 'video/webm' }))
    el.dispatchEvent(new ClipboardEvent('paste', { clipboardData: dt, bubbles: true, cancelable: true }))
  }, box, CLIP.toString('base64'))
  let body = ''
  for (let i = 0; i < 60 && !TOKEN.test(body); i++) {
    await sleep(500)
    const sub = await call(own, 'GET', `${docPath}/${D.doc}/subtree`)
    body = (sub.body?.items || []).find((x) => x.id === D.item)?.body || ''
  }
  const tok = TOKEN.exec(body)
  const NAME = tok?.[2] || ''
  step('the pasted video is uploaded (201) and its token is in the section', Boolean(tok) && tok[1] === D.doc && uploads.includes(201), { uploads, name: NAME, body: body.slice(0, 200) })
  step('the section names the hub path, never a signed URL', !/X-Goog-|https?:\/\//.test(body), {})
  if (!NAME) throw new Error('no media token')

  /* 3. the owner's view plays it from a signed URL of the bucket */
  const bucket = []
  p.on('response', (r) => { const u = r.url(); if (/[?&]X-Goog-Signature=/.test(u)) bucket.push({ status: r.status(), url: bare(u) }) })
  await goto(p, `${own.site}/workspace/docs?doc=${D.doc}&view=doc`)
  const vid = `${row} [data-test=ws-doc-media][data-name="${NAME}"] video[data-test=ws-doc-media-video]`
  await p.waitForSelector(vid, { timeout: STEP }).catch(() => null)
  const src = await p.$eval(vid, (v) => v.getAttribute('src') || '').catch(() => '')
  step('the view renders a <video> whose src is a signed URL (X-Goog-Expires=300)', /^https:\/\/[^/]+\/.+[?&]X-Goog-Expires=300(&|$)/.test(src), { src: bare(src) })
  const played = await p.$eval(vid, async (v) => {
    v.muted = true
    await v.play()
    const t0 = performance.now()
    await new Promise((r, j) => { const tick = () => (v.currentTime > 0.3 ? r() : performance.now() - t0 > 20000 ? j(new Error('no progress')) : requestAnimationFrame(tick)); tick() })
    v.pause()
    return { t: v.currentTime, duration: v.duration }
  }).catch((e) => ({ err: String(e) }))
  step('the video plays (currentTime moves past 0.3 s)', (played.t ?? 0) > 0.3, played)
  step('the bucket served it (200 or 206 on the signed URL)', bucket.some((b) => b.status === 200 || b.status === 206), { bucket: bucket.slice(0, 4) })
  await p.screenshot({ path: `${OUT}/owner-view.png` }).catch(() => {})

  /* 4. the access scenario: the second reader, the lock, the next issue, the URL already out */
  const head = await call(rd, 'GET', `${docPath}/${D.doc}`)
  step('the reader can read the document before the lock (200)', head.status === 200, { status: head.status })
  await accessScenario({ owner: reader(own), reader: reader(rd), doc: D.doc, name: NAME, fetchSigned, waitPast, now: () => Date.now(), expired: EXPIRED_GCS, ok: step })
} catch (e) {
  step('the proof ran to its end', false, { err: String(e).slice(0, 300) })
} finally {
  if (own && D?.doc && process.env.KEEP !== '1') {
    const lift = await call(own, 'GET', `${docPath}/${D.doc}`).then((h) => h.body?.restricted ? reader(own).lock(D.doc, false) : { status: 200 }).catch(() => ({ status: 0 }))
    const sub = await call(own, 'GET', `${docPath}/${D.doc}/subtree`).catch(() => ({ body: {} }))
    const del = await call(own, 'DELETE', `${docPath}/${D.doc}?rev=${sub.body?.rev}`).catch(() => ({ status: 0 }))
    step('the throwaway document is unlocked and deleted', lift.status === 200 && del.status === 200, { lift: lift.status, del: del.status })
  }
  await browser.close()
}

writeFileSync(`${OUT}/result.json`, JSON.stringify(res, null, 2))
console.log(failed ? `workspace-doc-media-access-live: ${failed} FAILED` : `workspace-doc-media-access-live: all ${res.steps.length} PASS`)
process.exit(failed ? 1 : 0)
