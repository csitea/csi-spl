// Spec 190 row W1 (owner HUM-10, t1 bc3df46d, msgs b04212f4 and 653f9c91:
// Q3 A, Q4 B, Q5 A): the Qto doc editor's paste, drop and Insert picture
// picker take a video, an audio file or any other file, not only a picture.
// The file is checked in the browser as the hub checks it (C3: type, cap,
// deny list, an executable's first bytes), sent to the media route (C2) and
// its hub path written into the text as the token ![caption](<http_path>).
//
// Done test, on the mock hub (the mock tenant's media route logs every
// upload that reaches it on window.__wsDocMediaPuts): a pasted mp4 and a
// dropped pdf are uploaded and both tokens are in the section body. RED
// CONTROL: a 40 MiB file from the picker, a pasted .exe, an ELF named
// .pdf or a PE labelled video/mp4 reaching the mock hub fails the test
// (the editor must refuse them before any byte leaves, and say so). The W1 N1 review's follow-ups (N1..N3):
// a `#!` script labelled video/mp4 (the type message, as the hub's bad_media), a PE labelled image/png and a file whose
// first bytes cannot be read are refused too; a `#!` .py as kind file is
// sent (the hub stores it: kind file is not sniffed for a type). On origin/master before W1 the paste
// and the drop take pictures only: no media token (FAIL).
//
//   BASE_URL=<generated bundle> node tests/e2e/workspace-doc-media.test.mjs
import { createRequire } from 'node:module'
import { pathToFileURL } from 'node:url'
import { mkdtempSync, rmSync, writeFileSync } from 'node:fs'
import { tmpdir } from 'node:os'
import { join } from 'node:path'
import { startServer } from './lib/server.mjs'
import { CHROME_LAUNCH_ARGS } from './lib/viewport.mjs'

const NAV_TIMEOUT = Number(process.env.NAV_TIMEOUT ?? 60000)
const STEP = 10000
const MiB = 1 << 20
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

/* the first bytes of each file: an mp4 (an ftyp box), a pdf, a PE and an ELF */
const MP4 = '\x00\x00\x00\x18ftypisom\x00\x00\x02\x00isomiso2mp41'
const PDF = '%PDF-1.7\n%\xe2\xe3\xcf\xd3\n1 0 obj\n<<>>\nendobj\n%%EOF\n'
const PE = 'MZ\x90\x00\x03\x00\x00\x00'
const ELF = '\x7fELF\x02\x01\x01\x00'
const MP3 = 'ID3\x04\x00\x00\x00\x00\x00\x00'
const TOKEN = /!\[([^\]\n]*)\]\(\/v1\/workspace\/doctree\/([^/\s()]+)\/media\/[0-9a-f]{64}\.(\w+)\)/g

const tmp = mkdtempSync(join(tmpdir(), 'wsdoc-media-e2e-'))
const big = join(tmp, 'holiday.mp4')
writeFileSync(big, Buffer.concat([Buffer.from(MP4, 'latin1'), Buffer.alloc(40 * MiB)]))

const server = await startServer()
const browser = await launch()
try {
  const p = await browser.newPage()
  await p.setViewport({ width: 1280, height: 800 })
  await p.goto(server.base + '/workspace/docs', { waitUntil: 'networkidle2', timeout: NAV_TIMEOUT })
  await p.waitForFunction(() => typeof window.__wsDocTreeCall === 'function', { timeout: NAV_TIMEOUT })
  const D = await p.evaluate(async () => {
    const call = window.__wsDocTreeCall
    const d = await call('POST', '', { title: 'E2E doc media' })
    const r = await call('POST', `/${d.id}/items`, { rev: d.rev, anchor: d.root, where: 'child', ord: 1, title: 'Media', body: 'Media below' })
    return { doc: d.id, item: r.item }
  })
  /* a fresh docs page at the document: away to /, then the link (the mock hub keeps the document) */
  const nav = (to) => p.evaluate((to) => document.querySelector('#__nuxt').__vue_app__.config.globalProperties.$router.push(to), to)
  await nav('/')
  await p.waitForFunction(() => !document.querySelector('[data-test=ws-doc-view]'), { timeout: STEP }).catch(() => null)
  await nav(`/workspace/docs?doc=${D.doc}&view=doc`)
  const row = `[data-test=ws-doc-row][data-id="${D.item}"]`
  const box = `${row} [data-test=ws-doc-text]`
  await p.waitForSelector(`${row} [data-test=ws-doc-para] .wsdoc__run`, { visible: true, timeout: STEP })
  await p.evaluate(() => { window.__wsDocMediaPuts = [] })

  const bodyOf = () => p.evaluate(async (d, id) => (await window.__wsDocTreeCall('GET', `/${d}/subtree`)).items.find((x) => x.id === id).body, D.doc, D.item)
  const tokensAre = (n) => p.waitForFunction(async (d, id, n, rx) => {
    const r = await window.__wsDocTreeCall('GET', `/${d}/subtree`)
    return [...(r.items.find((x) => x.id === id)?.body || '').matchAll(new RegExp(rx, 'g'))].length === n
  }, { timeout: STEP, polling: 200 }, D.doc, D.item, n, TOKEN.source).catch(() => null)
  const puts = () => p.evaluate(() => window.__wsDocMediaPuts || [])
  const errorText = () => p.evaluate(() => document.querySelector('[data-test=ws-docs-error]')?.textContent?.trim() || '')
  /** the section's text opened for editing: a click on its read view when it is not open */
  const openText = async () => {
    if (!(await p.$(box))) await p.click(`${row} [data-test=ws-doc-para] .wsdoc__run`)
    await p.waitForFunction((sel) => document.activeElement === document.querySelector(sel), { timeout: STEP }, box).catch(() => null)
  }
  /** a file put on the section's textarea, by a paste or a drop, the cursor at the end */
  const transfer = async (how, name, type, bytes) => (await openText()) ?? p.evaluate((sel, how, name, type, bytes) => {
    const el = document.querySelector(sel)
    el.focus()
    el.setSelectionRange(el.value.length, el.value.length)
    const dt = new DataTransfer()
    dt.items.add(new File([Uint8Array.from(bytes, (c) => c.charCodeAt(0))], name, { type }))
    const e = how === 'paste'
      ? new ClipboardEvent('paste', { clipboardData: dt, bubbles: true, cancelable: true })
      : new DragEvent('drop', { dataTransfer: dt, bubbles: true, cancelable: true })
    el.dispatchEvent(e)
    return e.defaultPrevented
  }, box, how, name, type, bytes)

  await openText()

  /* 1. a pasted mp4 and a dropped pdf go in as media tokens */
  await transfer('paste', 'Demo clip.mp4', 'video/mp4', MP4)
  await tokensAre(1)
  await transfer('drop', 'Release plan.pdf', 'application/pdf', PDF)
  await tokensAre(2)
  const body = await bodyOf()
  const toks = [...body.matchAll(TOKEN)].map((m) => ({ caption: m[1], doc: m[2], ext: m[3] }))
  ok('a pasted mp4 and a dropped pdf are uploaded to the media route and both tokens are in the text',
    toks.length === 2 && toks.every((t) => t.doc === D.doc)
    && toks[0].caption === 'Demo clip' && toks[0].ext === 'mp4' && toks[1].caption === 'Release plan' && toks[1].ext === 'pdf'
    && body.startsWith('Media below\n![Demo clip](/v1/workspace/doctree/'), { body })
  const sent = await puts()
  ok('the mock hub got the mp4 as video/mp4 and the pdf as application/octet-stream (kind file)',
    sent.length === 2 && sent[0].name === 'Demo clip.mp4' && sent[0].type === 'video/mp4'
    && sent[1].name === 'Release plan.pdf' && sent[1].type === 'application/octet-stream', sent)

  /* 2. the Insert picture control's picker offers any file, and a 40 MiB video is refused in the browser */
  await openText()
  const [fc] = await Promise.all([p.waitForFileChooser({ timeout: STEP }), p.click(`${row} [data-test=ws-doc-insert-pic]`)])
  const accept = await p.$eval('[data-test=ws-doc-img-file]', (e) => e.accept)
  await fc.accept([big])
  await p.waitForFunction(() => Boolean(document.querySelector('[data-test=ws-docs-error]')), { timeout: STEP }).catch(() => null)
  const bigErr = await errorText()
  ok('the paragraph\'s picker offers any file (no accept filter)', accept === '', { accept })
  ok('a 40 MiB video from the picker is refused before it reaches the hub, with the size message',
    bigErr.includes('32 MB') && (await puts()).length === 2, { bigErr, puts: await puts() })

  /* 3. a pasted .exe, and an ELF binary named .pdf, are refused before they reach the hub */
  const exeTaken = await transfer('paste', 'setup.exe', 'application/x-msdownload', PE)
  await p.waitForFunction(() => /not allowed/.test(document.querySelector('[data-test=ws-docs-error]')?.textContent || ''), { timeout: STEP }).catch(() => null)
  const exeErr = await errorText()
  await transfer('drop', 'notes.pdf', 'application/pdf', ELF)
  await p.waitForFunction(() => Boolean(document.querySelector('[data-test=ws-docs-error]')), { timeout: STEP }).catch(() => null)
  const elfErr = await errorText()
  /* N1 of the W1 review: a PE labelled video/mp4 (the type alone would pass) is refused by its first bytes too */
  await transfer('paste', 'trailer.mp4', 'video/mp4', PE)
  await p.waitForFunction(() => Boolean(document.querySelector('[data-test=ws-docs-error]')), { timeout: STEP }).catch(() => null)
  const fakeErr = await errorText()
  /* a pasted mp3 after them is taken: once its token is in, the refusals before it are final */
  await transfer('paste', 'Theme song.mp3', 'audio/mpeg', MP3)
  await tokensAre(3)
  const last = await puts()
  ok('a pasted .exe is refused with the deny-list message, the paste kept from the text',
    exeTaken && exeErr.includes('not allowed') && !last.some((x) => /\.exe$/i.test(x.name)), { exeErr, last })
  ok('an ELF binary named .pdf is refused by its first bytes', elfErr.includes('not allowed') && !last.some((x) => x.name === 'notes.pdf'), { elfErr, last })
  ok('an executable labelled video/mp4 is refused by its first bytes', fakeErr.includes('not allowed') && !last.some((x) => x.name === 'trailer.mp4'), { fakeErr, last })
  /* the red control of the row: no file over 32 MiB and no executable ever reached the mock hub */
  ok('RED CONTROL: nothing over 32 MiB and no .exe reached the mock hub; only the mp4, the pdf and the mp3 did',
    last.length === 3 && last.every((x) => x.bytes < 32 * MiB && !/\.exe$/i.test(x.name)) && last[2].name === 'Theme song.mp3' && last[2].type === 'audio/mpeg', last)
  const after = [...(await bodyOf()).matchAll(TOKEN)].map((m) => m[3])
  ok('the refused files wrote no token: the mp4, the pdf and the mp3 are the three', JSON.stringify(after) === '["mp4","pdf","mp3"]', { after })

  /* 4. the follow-ups of the W1 N1 review (N1..N3): each refusal is read on a fresh banner (a taken paste before it
     clears the error), and nothing of it reaches the mock hub */
  const denied = () => p.waitForFunction(() => /not allowed/.test(document.querySelector('[data-test=ws-docs-error]')?.textContent || ''), { timeout: STEP }).catch(() => null)
  const taken = async (name, n) => { await transfer('paste', name, 'audio/mpeg', MP3); await tokensAre(n) }
  /* N3: the file's first bytes cannot be read (the read rejects): refused, nothing sent */
  const before3 = await errorText()
  await p.evaluate(() => {
    const slice = Blob.prototype.slice
    window.__wsDocSlice = slice
    Blob.prototype.slice = function (...a) {
      const b = slice.apply(this, a)
      b.arrayBuffer = () => Promise.reject(new DOMException('read failed', 'NotReadableError'))
      return b
    }
  })
  await transfer('paste', 'unreadable.mp4', 'video/mp4', MP4)
  await denied()
  const readErr = await errorText()
  await p.evaluate(() => { Blob.prototype.slice = window.__wsDocSlice })
  await taken('Sentinel one.mp3', 4)
  /* N1: a `#!` script labelled video/mp4 */
  const before1 = await errorText()
  await transfer('paste', 'run.mp4', 'video/mp4', '#!/bin/sh\necho hi\n')
  await p.waitForFunction(() => /not the type it says/.test(document.querySelector('[data-test=ws-docs-error]')?.textContent || ''), { timeout: STEP }).catch(() => null)
  const shErr = await errorText()
  await taken('Sentinel two.mp3', 5)
  /* N2: a PE labelled image/png (the picture path, which before checked the type only) */
  const before2 = await errorText()
  await transfer('drop', 'photo.png', 'image/png', PE)
  await denied()
  const pngErr = await errorText()
  await taken('Sentinel three.mp3', 6)
  const sent4 = (await puts()).map((x) => x.name)
  const body4 = await bodyOf()
  ok('N3: a file whose first bytes cannot be read is refused with the deny-list message and not sent',
    before3 === '' && readErr.includes('not allowed') && !sent4.includes('unreadable.mp4'), { before3, readErr, sent4 })
  ok('N1: a #! script labelled video/mp4 is refused by its first bytes as the hub does (bad_media: not the type it says) and not sent',
    before1 === '' && shErr.includes('not the type it says') && !sent4.includes('run.mp4'), { before1, shErr, sent4 })
  ok('N2: a PE labelled image/png is refused by its first bytes before the images route, no picture token',
    before2 === '' && pngErr.includes('not allowed') && !/\/images\//.test(body4), { before2, pngErr, body4 })
  ok('RED CONTROL N1..N3: only the mp3 sentinels reached the mock hub after the first three',
    JSON.stringify(sent4.slice(3)) === '["Sentinel one.mp3","Sentinel two.mp3","Sentinel three.mp3"]', { sent4 })

  /* 5. W1 of the N2 review (spec 190 C3): a script's `#!` is refused for a picture, a video or an audio file only.
     A kind 'file' is not sniffed for a type and the hub stores a .py that starts with `#!`, so the editor sends it */
  await transfer('paste', 'build.py', 'text/x-python', '#!/usr/bin/env python3\nprint(1)\n')
  await tokensAre(7)
  const sent5 = await puts()
  const py = sent5[sent5.length - 1]
  ok('W1: a .py that starts with #! is kind file, sent as application/octet-stream and written as a token',
    sent5.length === sent4.length + 1 && py.name === 'build.py' && py.type === 'application/octet-stream', { py, n: sent5.length })
} finally {
  await browser.close()
  await server.stop()
  rmSync(tmp, { recursive: true, force: true })
}

const failed = results.filter((r) => !r.ok).length
console.log(failed ? `workspace-doc-media: ${failed} FAILED` : `workspace-doc-media: all ${results.length} passed`)
process.exit(failed ? 1 : 0)
