// Spec 190 row W1 (owner HUM-10, t1 bc3df46d, msg 653f9c91: Q3 A, Q4 B): the
// Qto doc editor checks a file as the hub's media route checks it (C3), so a
// refused file never leaves the browser. Two halves:
//   1. the mirror: -doc-media.ts's table, caps and deny list equal the hub's
//      (docMediaTypes, DocTreeImageMax, DocMediaMax, DefaultDocMediaDeny in
//      csi-spl-api .../internal/hub/wsdoc_media_av.go), read from both files;
//   2. the check: type, deny list and size, including the 32 MiB edge that
//      never reaches the hub on Cloud Run (spec 190 section 9, G8).
//
// Run: node tests/unit/doc-media-types.test.mjs
import { describe, it } from 'node:test'
import assert from 'node:assert/strict'
import { readFileSync, writeFileSync, mkdtempSync, rmSync } from 'node:fs'
import { tmpdir } from 'node:os'
import { join, dirname } from 'node:path'
import { fileURLToPath, pathToFileURL } from 'node:url'
import ts from 'typescript'

const WUI = join(dirname(fileURLToPath(import.meta.url)), '../..')
const HUB = join(WUI, '../csi-spl-api/src/go/spool-hub-api/internal/hub')

/** -doc-media.ts transpiled, then imported */
async function loadMedia() {
  const tmp = mkdtempSync(join(tmpdir(), 'doc-media-types-'))
  try {
    const src = readFileSync(join(WUI, 'src/components/workspace-docs/-doc-media.ts'), 'utf8')
    const js = ts.transpileModule(src, { compilerOptions: { module: ts.ModuleKind.ESNext, target: ts.ScriptTarget.ES2022 } }).outputText
    writeFileSync(join(tmp, 'doc-media.mjs'), js)
    return await import(pathToFileURL(join(tmp, 'doc-media.mjs')).href)
  } finally {
    rmSync(tmp, { recursive: true, force: true })
  }
}

/** a Go `NAME = a << b` constant of the hub package */
function goShift(src, name) {
  const m = new RegExp(`\\b${name}\\s*=\\s*(\\d+)\\s*<<\\s*(\\d+)`).exec(src)
  assert.ok(m, `${name} not found in the hub source`)
  return Number(m[1]) * 2 ** Number(m[2])
}

/** the hub's table, caps and deny list, read from its Go source */
function hubTable() {
  const av = readFileSync(join(HUB, 'wsdoc_media_av.go'), 'utf8')
  const caps = { DocTreeImageMax: goShift(readFileSync(join(HUB, 'wsdoc_media.go'), 'utf8'), 'DocTreeImageMax'), DocMediaMax: goShift(av, 'DocMediaMax') }
  const block = /var docMediaTypes = map\[string\]docMediaType\{([\s\S]*?)\n\}/.exec(av)
  assert.ok(block, 'docMediaTypes not found in wsdoc_media_av.go')
  const types = {}
  for (const m of block[1].matchAll(/"([^"]+)":\s*\{"(\w+)",\s*"(\w+)",\s*(\w+),/g)) types[m[1]] = { kind: m[2], ext: m[3], max: caps[m[4]] }
  const deny = /DefaultDocMediaDeny = \[\]string\{([^}]*)\}/.exec(av)
  assert.ok(deny, 'DefaultDocMediaDeny not found in wsdoc_media_av.go')
  return { types, max: caps.DocMediaMax, deny: [...deny[1].matchAll(/"([^"]+)"/g)].map((m) => m[1]) }
}

const m = await loadMedia()
const MiB = 1 << 20

describe('the editor mirrors the hub media table (C3)', () => {
  const hub = hubTable()
  it('reads ten media types from the hub source', () => assert.equal(Object.keys(hub.types).length, 10))
  it('the same types, kinds, extensions and caps', () => assert.deepEqual(m.DOC_MEDIA_TYPES, hub.types))
  it('the same cap of any other file', () => assert.equal(m.DOC_MEDIA_MAX, hub.max))
  it('the same deny list', () => assert.deepEqual(m.DOC_MEDIA_DENY, hub.deny))
})

describe('docMediaCheck: type, deny list, size', () => {
  const check = (name, type, size) => m.docMediaCheck({ name, type, size })
  it('an mp4 is a video sent as video/mp4', () => assert.deepEqual(check('clip.mp4', 'video/mp4', 20 * MiB), { kind: 'video', type: 'video/mp4' }))
  it('an mp3 is an audio', () => assert.deepEqual(check('song.mp3', 'audio/mpeg', 3 * MiB), { kind: 'audio', type: 'audio/mpeg' }))
  it('a png is a picture', () => assert.deepEqual(check('a.png', 'image/png', 1000), { kind: 'image', type: 'image/png' }))
  it('a pdf is kind file, sent as application/octet-stream', () => assert.deepEqual(check('spec.pdf', 'application/pdf', 2 * MiB), { kind: 'file', type: 'application/octet-stream' }))
  it('an svg is never a picture, only a file', () => assert.equal(check('logo.svg', 'image/svg+xml', 900).kind, 'file'))
  it('a file with no type and no extension is a file', () => assert.equal(check('README', '', 10).kind, 'file'))
  for (const [name, type] of [['setup.exe', 'application/x-msdownload'], ['SETUP.EXE', ''], ['run.sh', 'application/x-sh'], ['app.js', 'text/javascript'], ['x.PS1', '']]) {
    it(`${name} is refused by the deny list`, () => assert.deepEqual(check(name, type, 100), { error: 'ws_doctree.err_media_denied' }))
  }
  it('a picture of 5 MiB is taken, one byte more is refused', () => {
    assert.equal(check('a.png', 'image/png', 5 * MiB).kind, 'image')
    assert.deepEqual(check('a.png', 'image/png', 5 * MiB + 1), { error: 'ws_doctree.err_media_size' })
  })
  it('a video of exactly 32 MiB is refused (Cloud Run refuses it before the hub, G8); one byte less is taken', () => {
    assert.deepEqual(check('v.mp4', 'video/mp4', 32 * MiB), { error: 'ws_doctree.err_media_size' })
    assert.equal(check('v.mp4', 'video/mp4', 32 * MiB - 1).kind, 'video')
  })
  it('a 40 MiB video, audio or file is refused', () => {
    for (const [n, t] of [['v.mp4', 'video/mp4'], ['s.wav', 'audio/wav'], ['big.zip', 'application/zip']]) assert.deepEqual(check(n, t, 40 * MiB), { error: 'ws_doctree.err_media_size' })
  })
})

describe('docMediaExecutable and the upload query', () => {
  const bytes = (s) => Uint8Array.from(s, (c) => c.charCodeAt(0))
  it('a PE, an ELF and a Mach-O are executables', () => {
    for (const h of ['MZ\x90\x00', '\x7fELF', '\xcf\xfa\xed\xfe', '\xca\xfe\xba\xbe']) assert.equal(m.docMediaExecutable(bytes(h)), true, JSON.stringify(h))
  })
  it('a pdf is not', () => assert.equal(m.docMediaExecutable(bytes('%PDF-1.7')), false))
  it('a kind file sends its name, a media kind none', () => {
    assert.equal(m.docMediaQuery('file', 'Q3 plan.pdf'), '?filename=Q3%20plan.pdf')
    assert.equal(m.docMediaQuery('video', 'clip.mp4'), '')
  })
})
