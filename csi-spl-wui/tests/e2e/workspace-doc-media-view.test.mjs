// Spec 190 row W2 (owner HUM-10, t1 bc3df46d, msg 653f9c91, Q2 B: "A
// short-lived signed URL (5 min) issued after the doc check"): the Qto doc
// view shows a media token's video, audio or picture from a signed URL it asks
// the hub for (C5), never from bytes the hub serves. It asks again before
// expires_at - 60 s and swaps the src keeping currentTime and the paused state,
// asks once more when the store answers 403, and shows "no longer available"
// when the issue answers 404 (C8).
//
// Done test, on the mock hub with a Dir signer: the mock tenant's issue route
// hands each call to window.__wsDocMediaSign, which this file answers from a
// local HMAC-signed byte server (the hub's DirSigner: path, expiry and both
// response overrides signed, 403 past the expiry, Range answered with 206).
// The video plays and seeks (a 206 in the network log); a fake clock moved
// past 240 s swaps the src and keeps currentTime; an audio file whose first
// URL has expired plays from the second; a file whose every URL is refused is
// asked for exactly twice, and not again once it has failed; an issue 404 reads "no longer available". On
// origin/master before W2 the view shows the tokens as text: no player (FAIL).
//
// The clip is made here with ffmpeg (no binary in the tree).
//
//   BASE_URL=<generated bundle> node tests/e2e/workspace-doc-media-view.test.mjs
import { createRequire } from 'node:module'
import { pathToFileURL } from 'node:url'
import { createHmac } from 'node:crypto'
import { spawnSync } from 'node:child_process'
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
        args: [...CHROME_LAUNCH_ARGS, '--autoplay-policy=no-user-gesture-required'],
      })
    } catch { /* next */ }
  }
  throw new Error('puppeteer-core not resolvable: set PUPPETEER_CORE')
}

/* an 8 s VP8 clip with a key frame each second, and a 3 s tone */
const tmp = mkdtempSync(join(tmpdir(), 'wsdoc-media-view-e2e-'))
function ffmpeg(args, out) {
  const r = spawnSync(process.env.FFMPEG || 'ffmpeg', ['-hide_banner', '-loglevel', 'error', '-y', ...args, join(tmp, out)], { encoding: 'utf8' })
  if (r.status !== 0) throw new Error(`ffmpeg ${out}: ${r.error?.message || r.stderr}`)
  return readFileSync(join(tmp, out))
}
const CLIP = ffmpeg(['-f', 'lavfi', '-i', 'testsrc=size=160x120:rate=10:duration=8', '-c:v', 'libvpx', '-g', '10', '-b:v', '200k'], 'clip.webm')
const TONE = ffmpeg(['-f', 'lavfi', '-i', 'sine=frequency=440:duration=3'], 'tone.wav')

/* the media of the test document, by name: its bytes, type, and how the signer treats it */
const hex = (c) => c.repeat(64)
const MEDIA = {
  [`${hex('a')}.webm`]: { bytes: CLIP, type: 'video/webm', mode: 'ok' },
  [`${hex('b')}.wav`]: { bytes: TONE, type: 'audio/wav', mode: 'stale-once' },
  [`${hex('c')}.webm`]: { bytes: CLIP, type: 'video/webm', mode: 'stale' },
  [`${hex('d')}.mp4`]: { bytes: CLIP, type: 'video/mp4', mode: 'gone' },
}

/* ── the Dir signer: the hub's DirSigner, on its own port ────────────────── */
const SECRET = 'w2-e2e-dir-signer'
let serverSkew = 0 /* seconds the signer's clock is ahead (the fake clock) */
const now = () => Math.floor(Date.now() / 1000) + serverSkew
const issued = {} /* name -> issue count */
const served = [] /* { name, status, range } */
const sig = (key, exp, rt, rd) => createHmac('sha256', SECRET).update([key, exp, rt, rd].join('\n')).digest('hex')

const signer = createServer((req, res) => {
  const u = new URL(req.url, 'http://x')
  const name = decodeURIComponent(u.pathname.replace(/^\/signed\//, ''))
  const exp = u.searchParams.get('X-Exp') || ''
  const rt = u.searchParams.get('response-content-type') || ''
  const rd = u.searchParams.get('response-content-disposition') || ''
  const m = MEDIA[name]
  const log = (status) => served.push({ name, status, range: req.headers.range || '' })
  if (!m || u.searchParams.get('X-Sig') !== sig(name, exp, rt, rd) || Number(exp) <= now()) {
    log(403)
    res.writeHead(403, { 'content-type': 'text/plain' })
    return res.end('signature does not match or has expired')
  }
  const all = m.bytes.length
  const r = /^bytes=(\d+)-(\d*)$/.exec(req.headers.range || '')
  const head = { 'content-type': rt, 'content-disposition': rd, 'accept-ranges': 'bytes', 'x-content-type-options': 'nosniff' }
  if (!r) {
    log(200)
    res.writeHead(200, { ...head, 'content-length': all })
    return res.end(m.bytes)
  }
  const a = Number(r[1])
  const b = Math.min(r[2] ? Number(r[2]) : all - 1, all - 1)
  log(206)
  res.writeHead(206, { ...head, 'content-length': b - a + 1, 'content-range': `bytes ${a}-${b}/${all}` })
  res.end(m.bytes.subarray(a, b + 1))
})
await new Promise((resolve) => signer.listen(0, '127.0.0.1', resolve))
const SIGNER = `http://127.0.0.1:${signer.address().port}`

/** the issue route's answer for one name (C5): {url, expires_at}, or the 404 of C1 */
function issue(name) {
  issued[name] = (issued[name] || 0) + 1
  const m = MEDIA[name]
  if (!m || m.mode === 'gone') return { status: 404, body: { error: 'not_found', message: 'no such media' } }
  const stale = m.mode === 'stale' || (m.mode === 'stale-once' && issued[name] === 1)
  const exp = String(stale ? now() - 1 : now() + TTL)
  const rt = m.type
  const rd = 'inline'
  const q = new URLSearchParams({ 'X-Exp': exp, 'response-content-type': rt, 'response-content-disposition': rd, 'X-Sig': sig(name, exp, rt, rd) })
  return { status: 200, body: { url: `${SIGNER}/signed/${encodeURIComponent(name)}?${q}`, expires_at: new Date(Number(exp) * 1000).toISOString().replace(/\.\d{3}Z$/, 'Z') } }
}

/* ── the fake clock in the page: Date.now runs ahead by window.__skew ms, and a
   timer of 60 s or more waits for __advance instead of the wall clock ────── */
const FAKE_CLOCK = () => {
  const realNow = Date.now.bind(Date)
  const realSet = window.setTimeout.bind(window)
  const realClear = window.clearTimeout.bind(window)
  window.__skew = 0
  window.__long = new Map()
  let seq = 1e9
  Date.now = () => realNow() + window.__skew
  window.setTimeout = (fn, ms, ...a) => {
    if (typeof ms !== 'number' || ms < 60000) return realSet(fn, ms, ...a)
    seq += 1
    window.__long.set(seq, { at: Date.now() + ms, fn, a })
    return seq
  }
  window.clearTimeout = (id) => (window.__long.delete(id) ? undefined : realClear(id))
  window.__advance = (ms) => {
    window.__skew += ms
    for (const [id, t] of [...window.__long]) {
      if (t.at > Date.now()) continue
      window.__long.delete(id)
      t.fn(...t.a)
    }
  }
  window.__wsDocMediaSign = (doc, name) => window.__wsDocMediaSignNode(doc, name)
}

const server = await startServer()
const browser = await launch()
try {
  const p = await browser.newPage()
  await p.exposeFunction('__wsDocMediaSignNode', (_doc, name) => issue(name))
  await p.evaluateOnNewDocument(FAKE_CLOCK)
  const net = []
  p.on('response', (r) => { if (r.url().startsWith(SIGNER)) net.push({ status: r.status(), name: decodeURIComponent(new URL(r.url()).pathname.slice(8)) }) })
  await p.goto(server.base + '/workspace/docs', { waitUntil: 'networkidle2', timeout: NAV_TIMEOUT })
  await p.waitForFunction(() => typeof window.__wsDocTreeCall === 'function', { timeout: NAV_TIMEOUT })
  const body = Object.keys(MEDIA).map((n, i) => `![Media ${i + 1}](/v1/workspace/doctree/{doc}/media/${n})`).join('\n')
  const D = await p.evaluate(async (body) => {
    const call = window.__wsDocTreeCall
    const d = await call('POST', '', { title: 'E2E doc media view' })
    const r = await call('POST', `/${d.id}/items`, { rev: d.rev, anchor: d.root, where: 'child', ord: 1, title: 'Media', body: 'Media below\n' + body.replaceAll('{doc}', d.id) })
    return { doc: d.id, item: r.item }
  }, body)
  const nav = (to) => p.evaluate((to) => document.querySelector('#__nuxt').__vue_app__.config.globalProperties.$router.push(to), to)
  await nav('/')
  await p.waitForFunction(() => !document.querySelector('[data-test=ws-doc-view]'), { timeout: STEP }).catch(() => null)
  await nav(`/workspace/docs?doc=${D.doc}&view=doc`)
  const row = `[data-test=ws-doc-row][data-id="${D.item}"]`
  const fig = (n) => `${row} [data-test=ws-doc-media][data-name="${n}"]`
  const [CLIP_N, TONE_N, DEAD_N, GONE_N] = Object.keys(MEDIA)
  await p.waitForSelector(`${fig(CLIP_N)} video[data-test=ws-doc-media-video]`, { timeout: STEP }).catch(() => null)

  /* 1. the video's src is the signed URL, and it plays and seeks: GCS (here the signer) answers the Range with 206 */
  const src1 = await p.$eval(`${fig(CLIP_N)} video`, (v) => v.getAttribute('src')).catch(() => '')
  ok('the video token renders a <video> whose src is the signed URL from the issue route',
    src1.startsWith(`${SIGNER}/signed/${CLIP_N}?`), { src1 })
  const played = await p.$eval(`${fig(CLIP_N)} video`, async (v) => {
    v.muted = true
    await v.play()
    await new Promise((r) => { const tick = () => (v.currentTime > 0.3 ? r() : requestAnimationFrame(tick)); tick() })
    v.pause()
    await new Promise((r) => { v.addEventListener('seeked', r, { once: true }); v.currentTime = 4 })
    return { t: v.currentTime, paused: v.paused, attrs: { controls: v.controls, preload: v.preload, cross: v.hasAttribute('crossorigin') } }
  }).catch((e) => ({ err: String(e) }))
  ok('the video plays, then seeks to 4 s', played.t >= 3.9 && played.t <= 4.1 && played.paused, played)
  ok('<video controls preload="metadata">, no crossorigin attribute (C5: the signature is the credential)',
    played.attrs?.controls && played.attrs?.preload === 'metadata' && !played.attrs?.cross, played.attrs)
  ok('the store answered a Range read with 206 (network log)', net.some((r) => r.name === CLIP_N && r.status === 206), net.filter((r) => r.name === CLIP_N))

  /* 2. the audio's first URL has expired: the store's 403 makes the view ask once more, and it loads */
  await p.waitForFunction((sel) => (document.querySelector(sel)?.readyState ?? 0) >= 1, { timeout: STEP }, `${fig(TONE_N)} audio[data-test=ws-doc-media-audio]`).catch(() => null)
  const tone = await p.$eval(`${fig(TONE_N)} audio`, (a) => ({ ready: a.readyState, controls: a.controls, preload: a.preload })).catch(() => ({}))
  ok('an audio file whose first URL the store refused (403) loads from the second issue', tone.ready >= 1 && issued[TONE_N] === 2
    && served.some((s) => s.name === TONE_N && s.status === 403), { tone, issued: issued[TONE_N] })

  /* 3. every URL refused: asked exactly twice (one retry), then the figure gives up */
  await p.waitForSelector(`${fig(DEAD_N)}[data-state=failed]`, { timeout: STEP }).catch(() => null)
  ok('a file whose every URL is refused is issued exactly twice, then marked failed (no loop)',
    issued[DEAD_N] === 2 && Boolean(await p.$(`${fig(DEAD_N)}[data-state=failed]`)), { issued: issued[DEAD_N] })
  const toneIssued = issued[TONE_N]

  /* 4. a fake clock past 240 s: the view asks again before expires_at - 60 s and swaps the src, keeping currentTime and paused */
  const before = issued[CLIP_N]
  serverSkew += 241
  await p.evaluate(() => window.__advance(241000))
  await p.waitForFunction((sel, old) => document.querySelector(sel)?.getAttribute('src') !== old, { timeout: STEP }, `${fig(CLIP_N)} video`, src1).catch(() => null)
  const after = await p.$eval(`${fig(CLIP_N)} video`, async (v) => {
    if (v.readyState < 1) await new Promise((r) => v.addEventListener('loadedmetadata', r, { once: true }))
    await new Promise((r) => (v.seeking ? v.addEventListener('seeked', r, { once: true }) : r()))
    return { src: v.getAttribute('src'), t: v.currentTime, paused: v.paused }
  }).catch((e) => ({ err: String(e) }))
  ok('past 240 s the view issued a fresh URL and swapped the src', issued[CLIP_N] === before + 1 && after.src !== src1 && after.src?.startsWith(`${SIGNER}/signed/`), { issued: issued[CLIP_N], before, after })
  ok('the swap kept currentTime (4 s) and the paused state', Math.abs((after.t ?? -9) - 4) < 0.15 && after.paused === true, after)

  ok('a failed file is not asked for again when its renewal time passes', issued[DEAD_N] === 2, { issued: issued[DEAD_N] })
  ok('the audio file is renewed with the video (one more issue each, no other)', issued[TONE_N] === toneIssued + 1, { issued: issued[TONE_N], toneIssued })

  /* 5. the issue answers 404 (access gone): "no longer available", no player */
  await p.waitForSelector(`${fig(GONE_N)} [data-test=ws-doc-media-gone]`, { timeout: STEP }).catch(() => null)
  const gone = await p.$eval(`${fig(GONE_N)}`, (f) => ({ text: f.querySelector('[data-test=ws-doc-media-gone]')?.textContent?.trim() || '', player: Boolean(f.querySelector('video,audio,img')) })).catch(() => ({}))
  ok('an issue 404 shows "no longer available" and no player', /no longer available/i.test(gone.text || '') && !gone.player, gone)

  /* 6. the document's text still names the hub path only: no signed URL was written back */
  const saved = await p.evaluate(async (d, id) => (await window.__wsDocTreeCall('GET', `/${d}/subtree`)).items.find((x) => x.id === id).body, D.doc, D.item)
  ok('the section body holds the hub paths, never a signed URL', !saved.includes(SIGNER) && !saved.includes('X-Sig') && saved.includes(`/media/${CLIP_N})`), { saved })
} finally {
  await browser.close()
  await server.stop()
  signer.close()
  rmSync(tmp, { recursive: true, force: true })
}

const failed = results.filter((r) => !r.ok).length
console.log(failed ? `workspace-doc-media-view: ${failed} FAILED` : `workspace-doc-media-view: all ${results.length} passed`)
process.exit(failed ? 1 : 0)
