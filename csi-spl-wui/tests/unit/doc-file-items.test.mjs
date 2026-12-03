// SPL-7119 (owner HUM-10, t1 60bf4e56, msg 06a6925f: "add the export to pdf
// option in the right click menu , which will NOT export the folder structure
// on the left , but only the current document"): the Qto doc view's Document
// actions menu holds Export to PDF in the doc view (Outline), right after
// Print, disabled on an empty document like Print; Grid has none. Every
// locale names it. Control: on origin/master before SPL-7119 there is no
// -doc-file-items.ts and no export_pdf key, so this file FAILS.
//
// Run: node tests/unit/doc-file-items.test.mjs
import { describe, it } from 'node:test'
import assert from 'node:assert/strict'
import { readFileSync, readdirSync, writeFileSync, mkdtempSync, rmSync } from 'node:fs'
import { tmpdir } from 'node:os'
import { join, dirname } from 'node:path'
import { fileURLToPath, pathToFileURL } from 'node:url'
import ts from 'typescript'

const WUI = join(dirname(fileURLToPath(import.meta.url)), '../..')
const tmp = mkdtempSync(join(tmpdir(), 'doc-file-items-'))
let a
try {
  const src = readFileSync(join(WUI, 'src/components/workspace-docs/-doc-file-items.ts'), 'utf8')
  const js = ts.transpileModule(src, { compilerOptions: { module: ts.ModuleKind.ESNext, target: ts.ScriptTarget.ES2022 } }).outputText
  writeFileSync(join(tmp, 'a.mjs'), js)
  a = await import(pathToFileURL(join(tmp, 'a.mjs')).href)
} finally {
  rmSync(tmp, { recursive: true, force: true })
}

const ids = (items) => items.map((i) => i.id)
const pick = (items, id) => items.find((i) => i.id === id)

describe('docFileItems', () => {
  it('the doc view holds Export to PDF right after Print, before Export to Markdown', () => {
    const items = a.docFileItems('doc', false)
    assert.deepEqual(ids(items), ['print', 'export_pdf', 'export_md', 'background', 'view_doc', 'view_grid'])
    assert.equal(pick(items, 'export_pdf').labelKey, 'ws_doctree.menu.export_pdf')
    assert.equal(pick(items, 'export_pdf').disabled, false)
  })
  it('an empty document disables Export to PDF, like Print and Export to Markdown', () => {
    const items = a.docFileItems('doc', true)
    for (const id of ['print', 'export_pdf', 'export_md']) assert.equal(pick(items, id).disabled, true, id)
    assert.notEqual(pick(items, 'background').disabled, true)
  })
  it('Grid has no Export to PDF (nor the other Outline entries), and its Print stays on', () => {
    for (const empty of [false, true]) {
      const items = a.docFileItems('grid', empty)
      assert.deepEqual(ids(items), ['print', 'view_doc', 'view_grid'])
      assert.equal(pick(items, 'print').disabled, false)
    }
  })
  it('the current view is the checked one', () => {
    assert.equal(pick(a.docFileItems('doc', false), 'view_doc').icon, 'check')
    assert.equal(pick(a.docFileItems('grid', false), 'view_grid').icon, 'check')
  })
})

describe('the export_pdf label', () => {
  it('every locale names ws_doctree.menu.export_pdf, never empty', () => {
    const dir = join(WUI, 'i18n/locales')
    const files = readdirSync(dir).filter((f) => f.endsWith('.json'))
    assert.ok(files.length > 1)
    for (const f of files) {
      const v = JSON.parse(readFileSync(join(dir, f), 'utf8')).ws_doctree?.menu?.export_pdf
      assert.equal(typeof v, 'string', f)
      assert.ok(v.includes('PDF'), `${f}: ${v}`)
    }
  })
})
