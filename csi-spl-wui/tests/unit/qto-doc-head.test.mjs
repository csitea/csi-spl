// SPL-7286: the Qto tree's head for a document past the hub's 200-doc list
// (-doc-head.ts). The list carries the live title, so a listed document's
// head is the list's; an older one's comes from its folder node (docHeadOf),
// rooted where its subtree read found the root (readRoot). Before the fix
// that root was always '': the hub (wsdoc_tree.go docTreeWhole) and the mock
// leave the root item out of a whole read, and the tree took the root only
// from an item with no parent, so its sections hung from nothing and the
// tree drew no heading rows. CONTROLS: plant root: '' in docHeadOf's
// fallback, or take the root only from a parentless item in readRoot, and
// the matching case fails.
//
// Run: node tests/unit/qto-doc-head.test.mjs
import { describe, it } from 'node:test'
import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import { join, dirname } from 'node:path'
import { fileURLToPath } from 'node:url'
import ts from 'typescript'

const WUI = join(dirname(fileURLToPath(import.meta.url)), '../..')
const src = readFileSync(join(WUI, 'src/components/workspace-docs/-doc-head.ts'), 'utf8')
const js = ts.transpileModule(src, { compilerOptions: { module: ts.ModuleKind.ESNext, target: ts.ScriptTarget.ES2022 } }).outputText
const { docHeadOf, readRoot } = await import('data:text/javascript,' + encodeURIComponent(js))

const listed = { id: 'doc-a', title: 'Listed title', description: '', rev: 7, items: 3, root: 'root-a', topic_id: '', updated_at: '2026-12-01T00:00:00Z' }
const node = (doc) => ({ doc, title: 'Node title', description: 'Node text' })

describe('docHeadOf', () => {
  it('a listed document: the list\'s head, whatever root is passed', () => {
    assert.equal(docHeadOf([listed], node('doc-a'), 'other'), listed)
  })
  it('a document past the list: the node\'s title, rooted where its subtree read found', () => {
    const h = docHeadOf([listed], node('doc-b'), 'root-b')
    assert.deepEqual({ id: h.id, title: h.title, description: h.description, root: h.root }, { id: 'doc-b', title: 'Node title', description: 'Node text', root: 'root-b' })
  })
  it('a document past the list, not read yet: root \'\'', () => {
    assert.equal(docHeadOf([], node('doc-c'), '').root, '')
  })
})

describe('readRoot', () => {
  /* a whole read, in document order, as the hub sends it: the root left out */
  const read = [{ id: 'a', parent: 'root' }, { id: 'a1', parent: 'a' }, { id: 'b', parent: 'root' }]
  it('the root left out of the read: the one parent the read does not hold', () => {
    assert.equal(readRoot(read), 'root')
  })
  it('the root in the read: that item', () => {
    assert.equal(readRoot([{ id: 'root', parent: '' }, ...read]), 'root')
  })
  it('an empty document: \'\'', () => {
    assert.equal(readRoot([]), '')
  })
})
