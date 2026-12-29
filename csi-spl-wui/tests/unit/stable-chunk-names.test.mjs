// SPL-9967: two builds that differ in one lazy dialog share every other script
// file, by name and by bytes (/_nuxt/** is immutable in the browser), and each
// page carries the whole import map. A small app built by the repo's own Vite;
// the real bundle's numbers: csi-spl-doc/specs/027-spool-performance/stable-chunk-names.md
import { after, describe, it } from 'node:test'
import assert from 'node:assert/strict'
import { mkdirSync, mkdtempSync, rmSync, writeFileSync } from 'node:fs'
import { createRequire } from 'node:module'
import { tmpdir } from 'node:os'
import { join } from 'node:path'
import { gzipSync } from 'node:zlib'
import { pathToFileURL } from 'node:url'
import { importTsPatched } from './lib/load-ts.mjs'

const need = createRequire(import.meta.url)
// a transpiled module has no directory, so its one package import gets an address
const { fromBase, mergeImportMap, stableChunkNamesPlugin } = await importTsPatched('modules/stable-chunk-names.ts', "'@nuxt/kit'", `'${pathToFileURL(need.resolve('@nuxt/kit')).href}'`)
const nuxt = createRequire(need.resolve('nuxt/package.json'))
const { build } = await import(pathToFileURL(createRequire(nuxt.resolve('@nuxt/vite-builder')).resolve('vite')).href)
const tmp = mkdtempSync(join(tmpdir(), 'stable-chunk-names-'))
after(() => rmSync(tmp, { recursive: true, force: true }))

/** Build the app: entry -> page (30 KB of its own text) -> dialog. Returns file -> text, and the map. */
async function app({ text = 'one', color = 'red', on = true } = {}) {
  const root = join(tmp, 'app') // one place for every build, as in CI: a key holds the file's path
  let map = {}
  const filler = Array.from({ length: 1500 }, (_, i) => (i * 2654435761 % 4294967296).toString(36)).join(' ')
  const files = {
    'entry.js': 'import("./page.js").then((m) => m.show())',
    'page.js': `const words = ${JSON.stringify(filler)}\nexport const show = () => { document.title = words; return import("./dialog.js") }`,
    'dialog.js': `import "./dialog.css"\nimport { a } from "./shared.js"\ndocument.body.append(a, ${JSON.stringify(text)})`,
    'shared.js': 'export const a = document.title + "shared"',
    'dialog.css': `.d { color: ${color} }`,
  }
  mkdirSync(root, { recursive: true })
  for (const [f, body] of Object.entries(files)) writeFileSync(join(root, f), body)
  const { output } = await build({
    root, configFile: false, logLevel: 'silent',
    build: { write: false, rolldownOptions: { input: join(root, 'entry.js') } },
    plugins: on ? [stableChunkNamesPlugin((m) => { map = m })] : [],
  })
  return { map, files: new Map(output.filter((o) => /\.(js|css)$/.test(o.fileName)).map((o) => [o.fileName, String(o.code ?? o.source)])) }
}
/** gzip bytes of the files a browser that holds `a` downloads for `b`. */
const again = (a, b) => [...b.files].filter(([f]) => !a.files.has(f)).reduce((s, [, t]) => s + gzipSync(t).length, 0)
const changedInPlace = (a, b) => [...b.files].filter(([f, t]) => a.files.has(f) && a.files.get(f) !== t).map(([f]) => f)

describe('stable chunk names: two builds, one edit', () => {
  it('RED control: without the module a dialog edit renames the page above it', async () => {
    assert.ok(again(await app({ on: false }), await app({ on: false, text: 'two' })) > 5000)
  })
  it('a dialog edit downloads the dialog only', async () => {
    const [a, b] = [await app(), await app({ text: 'two' })]
    assert.ok(again(a, b) < 1000, `${again(a, b)} B`)
    assert.ok(again(a, b) > 0, 'the dialog itself has a new name')
    assert.deepEqual(changedInPlace(a, b), [])
    for (const f of Object.values(b.map)) assert.ok(b.files.has(f.slice(1)), `${f} is in the build`)
  })
  it('a style edit never leaves a file with its old name and other content', async () => {
    const [a, b] = [await app(), await app({ color: 'blue' })]
    assert.ok(again(a, b) > 0)
    assert.deepEqual(changedInPlace(a, b), [])
  })
})

describe('stable chunk names: the page', () => {
  const page = '<head><script type="importmap">{"imports":{"#entry":"/_nuxt/e.js"}}</script><script type="module" src="/_nuxt/e.js"></script></head>'
  it('keeps "#entry" and gains every file of the build, in one map', () => {
    const maps = [...mergeImportMap(page, { '/_nuxt/k.js': '/_nuxt/x.js' }).matchAll(/type="importmap">(.*?)<\/script>/g)]
    assert.deepEqual(maps.map((m) => JSON.parse(m[1])), [{ imports: { '/_nuxt/k.js': '/_nuxt/x.js', '#entry': '/_nuxt/e.js' } }])
  })
  it('a relative address becomes a site address: "./" means another file on /channel/general', () => {
    assert.deepEqual(fromBase({ './_nuxt/k.js': './_nuxt/x.js' }, '/'), { '/_nuxt/k.js': '/_nuxt/x.js' })
  })
  it('refuses a page whose modules start before the map, or that has none; leaves a page without scripts', () => {
    assert.throws(() => mergeImportMap(`<link rel="modulepreload" href="/_nuxt/e.js">${page}`, {}))
    assert.throws(() => mergeImportMap('<script type="module" src="/_nuxt/e.js"></script>', {}))
    assert.equal(mergeImportMap('<p>x</p>', {}), '<p>x</p>')
  })
})
