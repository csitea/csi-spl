// Spec 190 row W4, contract C10 (owner HUM-10, t1 bc3df46d, msg 653f9c91,
// Q4 B: "A, plus any other file shown as a download card"): a media-route
// token whose extension is not a picture, a video or an audio file is kind
// 'file' and renders a download card (name, type, a Download button), never
// an inline frame, <object>, <embed> or preview, whatever the type: a .pdf
// and a .html both get the card, neither an <iframe>.
//
// The card (-doc-file-card.ts) is rendered with Vue's own server renderer;
// the view's template is read as shipped, so a view that drops the card or
// gains a frame fails here. Red control: a card that renders an <iframe> for
// a .pdf fails the "no inline frame" case.
//
// Run: node tests/unit/doc-file-card.test.mjs
import { describe, it } from 'node:test'
import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import { dirname, join } from 'node:path'
import { fileURLToPath } from 'node:url'
import ts from 'typescript'
import * as Vue from 'vue'
import { renderToString } from 'vue/server-renderer'
import { importTs } from './lib/load-ts.mjs'

const WUI = join(dirname(fileURLToPath(import.meta.url)), '../..')
const read = (p) => readFileSync(join(WUI, p), 'utf8')

/** -doc-file-card.ts transpiled, its one runtime import (vue) linked to the instance this test renders with */
async function loadCard() {
  const js = ts.transpileModule(read('src/components/workspace-docs/-doc-file-card.ts'), {
    compilerOptions: { module: ts.ModuleKind.ESNext, target: ts.ScriptTarget.ES2022 },
  }).outputText
  const vue = import.meta.resolve('vue')
  const linked = js.replace(/from\s*(['"])vue\1/g, `from '${vue}'`)
  assert.doesNotMatch(linked, /from\s*['"](?!file:)/, 'the card imports nothing but vue at run time')
  return import('data:text/javascript,' + encodeURIComponent(linked).replace(/'/g, '%27'))
}

const { paraRuns } = await importTs('src/components/workspace-docs/-doc-pics.ts')
const { DocFileCard, fileCardSaveAs } = await loadCard()

const DOC = 'd1'
const sha = (c) => c.repeat(64)
const path = (name, doc = DOC) => `/v1/workspace/doctree/${doc}/media/${name}`
const token = (caption, name, doc = DOC) => `![${caption}](${path(name, doc)})`

describe('paraRuns: a media-route token that is no picture, video or audio is kind file', () => {
  for (const [ext, caption] of [['pdf', 'Q3 report'], ['html', 'page'], ['svg', 'logo'], ['bin', 'blob'], ['zip', '']]) {
    it(`.${ext} is a file run with its name and extension`, () => {
      const name = `${sha('a')}.${ext}`
      assert.deepEqual(paraRuns(`Before\n${token(caption, name)}\nAfter`, DOC), [
        { kind: 'text', text: 'Before' },
        { kind: 'file', caption, path: path(name), name, ext },
        { kind: 'text', text: 'After' },
      ])
    })
  }
  it('CONTROL an mp4, a wav and a png of the media route stay players (row W2), not cards', () => {
    for (const [ext, shown] of [['mp4', 'video'], ['wav', 'audio'], ['png', 'image']]) {
      const name = `${sha('b')}.${ext}`
      assert.deepEqual(paraRuns(token('x', name), DOC), [{ kind: 'media', caption: 'x', path: path(name), name, shown }], ext)
    }
  })
  it('another doc\'s file token is no card: it stays text', () => {
    const body = `see ${token('x', `${sha('c')}.pdf`, 'other')}`
    assert.deepEqual(paraRuns(body, DOC), [{ kind: 'text', text: body }])
  })
  it('a name that is not the hub\'s (no sha256, an upper-case extension) stays text', () => {
    for (const name of ['report.pdf', `${sha('d')}.PDF`, `${sha('d')}.toolongextension17`]) {
      const body = token('x', name)
      assert.deepEqual(paraRuns(body, DOC), [{ kind: 'text', text: body }], name)
    }
  })
})

const TEXT = { type: 'PDF file', download: 'Download', gone: 'This file is no longer available.', failed: 'The download could not start. Try again.' }
const session = { doc: DOC, client: { mediaUrl: async () => { throw new Error('the card must not ask for a URL before a click') } } }
const render = (props) => renderToString(Vue.createSSRApp({ render: () => Vue.h(DocFileCard, { session, text: TEXT, ...props }) }))

/** an element that shows a file's bytes in the page: a frame, an object, an embed, or a picture / player */
const INLINE = /<(iframe|object|embed|img|video|audio|picture|source)\b/i

describe('DocFileCard: the download card (C10)', () => {
  for (const ext of ['pdf', 'html']) {
    it(`a .${ext} renders the card: name, type, a Download button, no inline frame or preview`, async () => {
      const name = `${sha('e')}.${ext}`
      const html = await render({ name, ext, caption: 'Quarterly', text: { ...TEXT, type: `${ext.toUpperCase()} file` } })
      assert.match(html, /data-test="ws-doc-file"/)
      assert.match(html, new RegExp(`data-name="${name}"`))
      assert.match(html, new RegExp(`data-ext="${ext}"`))
      assert.match(html, /data-test="ws-doc-file-name"[^>]*>Quarterly</)
      assert.match(html, new RegExp(`data-test="ws-doc-file-type"[^>]*>${ext.toUpperCase()} file<`))
      assert.match(html, /<button[^>]*type="button"[^>]*data-test="ws-doc-file-download"[^>]*>Download</)
      assert.doesNotMatch(html, INLINE, html)
      assert.doesNotMatch(html, /\bhref=|\bsrc=/, 'no URL is rendered before a click')
    })
  }
  it('no caption: the stored name is the card\'s name', async () => {
    const name = `${sha('f')}.zip`
    assert.match(await render({ name, ext: 'zip' }), new RegExp(`data-test="ws-doc-file-name"[^>]*>${name}<`))
  })
  it('the view renders the card for kind file, and its template holds no frame, object or embed', () => {
    const view = read('src/components/workspace-docs/WorkspaceDocView.vue')
    const tpl = view.slice(view.indexOf('<template>'), view.lastIndexOf('</template>'))
    assert.match(tpl, /<DocFileCard v-else-if="r\.kind === 'file'"/)
    assert.doesNotMatch(tpl, /<(iframe|object|embed)\b/i)
  })
})

describe('fileCardSaveAs: the name a download link offers', () => {
  it('the caption with the extension, once', () => {
    assert.equal(fileCardSaveAs('Q3 report', `${sha('a')}.pdf`, 'pdf'), 'Q3 report.pdf')
    assert.equal(fileCardSaveAs('notes.PDF', `${sha('a')}.pdf`, 'pdf'), 'notes.PDF')
  })
  it('path and reserved characters dropped; nothing left = the stored name', () => {
    assert.equal(fileCardSaveAs('../a/b:c', `${sha('a')}.txt`, 'txt'), '..abc.txt')
    assert.equal(fileCardSaveAs(' /\\ ', `${sha('a')}.txt`, 'txt'), `${sha('a')}.txt`)
  })
})
