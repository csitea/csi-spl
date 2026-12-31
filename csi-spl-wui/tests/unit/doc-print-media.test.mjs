// Spec 190 row W3 (owner HUM-10, t1 bc3df46d, msg 653f9c91, Q7 A: "Pictures
// print inline; video and audio print as a card (caption, type, length); md
// export keeps the link").
//
// The print snapshot: a printed paragraph (DocPrintBody, -doc-print-media.ts)
// rendered with Vue's own server renderer shows a media-route picture inline
// from the URL issued at print time, and the download card of row W4
// (DocFileCard, printed: no button) for a video, an audio file and any other
// file, with its caption, type and length; never a <video>, <audio>,
// <iframe>, <object> or <embed>. The page's template is read as shipped, so a
// print that drops the media props fails here.
//
// The md export (-doctree-export.ts) keeps every media-route token byte for
// byte and never writes a signed URL: the round trip (export, then parse the
// export back) gives the same media runs. Red control: an export that writes
// a signed URL in place of the hub path fails the round trip (the CONTROL
// case below plants it in a copy).
//
// Run: node tests/unit/doc-print-media.test.mjs
import { describe, it } from 'node:test'
import assert from 'node:assert/strict'
import { mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs'
import { tmpdir } from 'node:os'
import { dirname, join } from 'node:path'
import { fileURLToPath, pathToFileURL } from 'node:url'
import ts from 'typescript'
import * as Vue from 'vue'
import { renderToString } from 'vue/server-renderer'

const WUI = join(dirname(fileURLToPath(import.meta.url)), '../..')
const DIR = 'src/components/workspace-docs'
const read = (p) => readFileSync(join(WUI, p), 'utf8')

/** the print and export modules and their imports, transpiled side by side, vue linked to the instance this test renders with */
async function load(patch = (_name, js) => js) {
  const tmp = mkdtempSync(join(tmpdir(), 'doc-print-media-'))
  const vue = import.meta.resolve('vue')
  try {
    for (const name of ['-doc-pics', '-doc-outline', '-doc-file-card', '-doc-print-media', '-doctree-export']) {
      const js = ts.transpileModule(read(`${DIR}/${name}.ts`), { compilerOptions: { module: ts.ModuleKind.ESNext, target: ts.ScriptTarget.ES2022 } }).outputText
        .replace(/from\s*(['"])vue\1/g, `from '${vue}'`)
        .replace(/from '\.\/(-[a-z-]+)'/g, "from './$1.mjs'")
      assert.doesNotMatch(js, /from\s*['"](?!file:|\.\/-)/, `${name} imports nothing but vue and its siblings at run time`)
      writeFileSync(join(tmp, `${name}.mjs`), patch(name, js))
    }
    const at = (n) => import(pathToFileURL(join(tmp, `${n}.mjs`)).href)
    return { ...(await at('-doc-print-media')), ...(await at('-doctree-export')), ...(await at('-doc-pics')) }
  } finally {
    rmSync(tmp, { recursive: true, force: true })
  }
}

const M = await load()
const DOC = 'd1'
const sha = (c) => c.repeat(64)
const media = (name, doc = DOC) => `/v1/workspace/doctree/${doc}/media/${name}`
const token = (caption, name, doc = DOC) => `![${caption}](${media(name, doc)})`
const PNG = `${sha('a')}.png`
const MP4 = `${sha('b')}.mp4`
const MP3 = `${sha('c')}.mp3`
const PDF = `${sha('d')}.pdf`
const GONE = `${sha('e')}.webm`
const SIGNED = 'https://storage.example.com/ws-bucket/qto-media/x.png?X-Goog-Algorithm=GOOG4-RSA-SHA256&X-Goog-Expires=300&X-Goog-Signature=abc123'
const LABELS = {
  figure: (n) => `Figure ${n}:`, video: (ext) => `${ext} video`, audio: (ext) => `${ext} audio`,
  file: (ext) => `${ext} file`, length: (len) => `Length: ${len}`, gone: 'This file is no longer available.',
}
const BODY = ['Intro', token('Site map', PNG), token('Walkthrough', MP4), token('Theme', MP3), token('Q3 report', PDF), token('Old clip', GONE), 'End'].join('\n')

async function printed(body, found) {
  const app = Vue.createSSRApp({ render: () => Vue.h(M.DocPrintBody, { runs: M.printRuns(body, DOC), srcs: {}, media: found, labels: LABELS }) })
  return renderToString(app)
}

describe('print: a media-route picture prints inline, a video, audio file or other file as the card', async () => {
  const html = await printed(BODY, { [PNG]: { url: SIGNED }, [MP4]: { length: 8 }, [MP3]: { length: 3725.4 }, [GONE]: { gone: true } })
  const card = (name) => new RegExp(`<div[^>]*data-test="ws-doc-print-card"[^>]*data-name="${name}"[^>]*>(.*?)</div>`).exec(html)?.[1] ?? ''

  it('the picture prints inline from the URL issued at print time, with its caption', () => {
    assert.match(html, new RegExp(`<figure[^>]*data-test="ws-doc-print-media-pic"[^>]*data-name="${PNG}"[^>]*><img src="${SIGNED.replace(/[?.]/g, '\\$&').replace(/&/g, '&amp;')}" alt="Site map"><figcaption>Site map</figcaption></figure>`))
  })
  it('the video prints as the card: caption, type, length', () => {
    assert.match(card(MP4), /MP4<\/span>.*Walkthrough<\/span>.*MP4 video<\/span>.*Length: 0:08<\/span>/)
  })
  it('the audio file prints as the card, its length past an hour as h:mm:ss', () => {
    assert.match(card(MP3), /MP3<\/span>.*Theme<\/span>.*MP3 audio<\/span>.*Length: 1:02:05<\/span>/)
  })
  it('any other file prints as the same card: caption and type, no length', () => {
    assert.match(card(PDF), /PDF<\/span>.*Q3 report<\/span>.*PDF file<\/span>/)
    assert.doesNotMatch(card(PDF), /Length/)
  })
  it('a file the print found gone says so on its card', () => {
    assert.match(html, new RegExp(`data-name="${GONE}"[^>]*data-state="gone"[^>]*>.*This file is no longer available\\.`))
  })
  it('no player, frame, object, embed or button is printed', () => {
    assert.doesNotMatch(html, /<(video|audio|iframe|object|embed|button)\b/)
  })
  it('the text around the files prints as text', () => {
    assert.match(html, /^<!--\[--><span>Intro<\/span>/)
    assert.match(html, /<span>End<\/span><!--\]-->$/)
  })
  it('the only signed URL is the src of the picture: no card, caption or text carries one', () => {
    assert.equal(html.split('X-Goog-Signature').length - 1, 1)
  })
})

describe('print: what the page asks for at print time', () => {
  it('each media file once, with how it shows; another doc\'s token and a file card are not asked', () => {
    const items = [{ id: 'a', body: BODY }, { id: 'b', body: `${token('again', PNG)}\n${token('other doc', MP4, 'd2')}` }]
    assert.deepEqual(M.printMediaNames(items, DOC), [
      { name: PNG, shown: 'image' }, { name: MP4, shown: 'video' }, { name: MP3, shown: 'audio' }, { name: GONE, shown: 'video' }])
  })
  it('a length is m:ss, h:mm:ss from an hour, and empty when unknown', () => {
    assert.deepEqual([8, 59.6, 600, 3725.4, Infinity, NaN, undefined].map(M.mediaLength), ['0:08', '1:00', '10:00', '1:02:05', '', '', ''])
  })
  it('images-route pictures keep their figure numbers, counted from first', () => {
    const pic = `![map](/v1/workspace/doctree/${DOC}/images/${sha('0')}.png)`
    const runs = M.printRuns(`${pic}\n${token('clip', MP4)}\n${pic}`, DOC, 3)
    assert.deepEqual(runs.map((r) => [r.kind, r.n]), [['pic', 3], ['media', undefined], ['pic', 4]])
  })
  it('the page passes the media it found to the print', () => {
    assert.match(read(`${DIR}/WorkspaceDocsPage.vue`), /<WorkspaceDocPrint [^>]*:media="printMedia"/)
    assert.match(read(`${DIR}/WorkspaceDocsPage.vue`), /resolvePrintMedia\(client, s\.source, r\.items\)/)
    assert.match(read(`${DIR}/WorkspaceDocPrint.vue`), /<DocPrintBody :runs="runsOf\(it\)" :srcs="srcs" :media="media" :labels="labels" :text-run="MdRun" \/>/)
  })
})

/** the media runs of a markdown text, read back as the view reads a body */
const mediaOf = (md) => M.paraRuns(md, DOC)?.filter((r) => r.kind === 'media' || r.kind === 'file') ?? []

describe('md export: the media tokens stay the hub path, byte for byte, never a signed URL', () => {
  const items = [{ id: 'a', outline: '1', depth: 1, title: 'Media', body: BODY + '\n', attrs: {} }]
  const f = { doc: DOC, figs: new Map([['a', { first: 1, image: 0 }]]), figure: (n) => `Figure ${n}:` }

  it('the body exports as stored, every token as written', () => {
    assert.equal(M.branchToMarkdown(items, 'Untitled', f), `# 1 Media\n\n${BODY}\n`)
  })
  it('holds no X-Goog-Signature and no signed host', () => {
    const md = M.branchToMarkdown(items, 'Untitled', f)
    assert.doesNotMatch(md, /X-Goog-|storage\.example\.com/)
  })
  it('round trip: the export read back gives the same media runs as the body', () => {
    assert.deepEqual(mediaOf(M.branchToMarkdown(items, 'Untitled', f)), mediaOf(BODY))
    assert.equal(mediaOf(BODY).length, 5)
  })
  it('CONTROL an export that writes a signed URL in place of the hub path fails the round trip', async () => {
    const bad = await load((name, js) => (name === '-doctree-export'
      ? js.replace('function bodyWithFigures(it, f) {', `function bodyWithFigures(it, f) {\n  return it.body.replace(/\\/v1\\/workspace\\/doctree\\/[^/]+\\/media\\/[^)]+/g, ${JSON.stringify(SIGNED)});`)
      : js))
    const md = bad.branchToMarkdown(items, 'Untitled', f)
    assert.match(md, /X-Goog-Signature/)
    assert.notDeepEqual(mediaOf(md), mediaOf(BODY))
  })
})
