// Spec 196 row T6 (SPL-7138), owner poll bdbd5ee3 #2 A: the tag editor's
// matcher (src/utils/tag-match.ts).
// - foldTag is the hub's search.Fold: the fold parity test reads the Go
//   TestFold cases from api/internal/search/smart_test.go and runs each one
//   through the JS port, so the two cannot drift apart unseen;
// - an existing or near-duplicate tag is the top row and Enter's pick; a new
//   tag only through the explicit "Create tag x" row;
// - a pasted "a, b, c" is three tags.
//
// Run: node --test tests/unit/tag-match.test.mjs
import { describe, it } from 'node:test'
import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import { join, dirname } from 'node:path'
import { fileURLToPath } from 'node:url'
import { importTs } from './lib/load-ts.mjs'

const root = join(dirname(fileURLToPath(import.meta.url)), '..', '..')
const tm = await importTs('src/utils/tag-match.ts')

/** The `"in": "want"` pairs of Go's TestFold map literal. */
function goFoldCases() {
  const src = readFileSync(join(root, '..', 'csi-spl-api/src/go/spool-hub-api/internal/search/smart_test.go'), 'utf8')
  const body = src.match(/func TestFold\(t \*testing\.T\) \{\s*for in, want := range map\[string\]string\{([\s\S]*?)\n\t\} \{/)
  assert.ok(body, 'TestFold map found in smart_test.go')
  return [...body[1].matchAll(/"((?:[^"\\]|\\.)*)":\s*"((?:[^"\\]|\\.)*)"/g)].map((m) => [JSON.parse(`"${m[1]}"`), JSON.parse(`"${m[2]}"`)])
}

describe('foldTag: the hub\'s search.Fold, case for case', () => {
  it('every Go TestFold case gives the same answer in JS', () => {
    const cases = goFoldCases()
    assert.ok(cases.length >= 10, `read ${cases.length} cases`)
    for (const [input, want] of cases) assert.equal(tm.foldTag(input), want, `Fold(${JSON.stringify(input)})`)
  })
  it('a decomposed é folds like the composed one; ı and İ fold to i', () => {
    assert.equal(tm.foldTag('café'), 'cafe')
    assert.equal(tm.foldTag('ılık'), 'ilik')
    assert.equal(tm.foldTag('İzmir'), 'izmir')
  })
})

const tags = [
  { slug: 'billing', count: 9 },
  { slug: 'bug', count: 7 },
  { slug: 'café', count: 4 },
  { slug: 'release-notes', count: 3 },
  { slug: 'q4-plan', count: 2 },
  { slug: 'ops', count: 1 },
]
const slugs = (s) => s.rows.map((r) => r.slug)

describe('tagSuggestions: existing tag first, "Create" explicit (bdbd5ee3 #2 A)', () => {
  it('bugs with bug in use: bug is the top row and Enter\'s pick; Create tag bugs is the last row', () => {
    const s = tm.tagSuggestions('bugs', tags)
    assert.equal(slugs(s)[0], 'bug')
    assert.equal(s.active, 0)
    assert.equal(s.create, 'bugs')
  })
  it('cafe finds café (accents folded); typing the exact tag offers no Create row', () => {
    assert.deepEqual(slugs(tm.tagSuggestions('cafe', tags)), ['café'])
    const exact = tm.tagSuggestions('Billing', tags)
    assert.equal(slugs(exact)[0], 'billing')
    assert.equal(exact.create, '')
    assert.equal(exact.active, 0)
  })
  it('release_notes and releasenotes are near release-notes; notes finds it by its part prefix', () => {
    assert.equal(slugs(tm.tagSuggestions('release_notes', tags))[0], 'release-notes')
    assert.equal(slugs(tm.tagSuggestions('releasenotes', tags))[0], 'release-notes')
    assert.deepEqual(slugs(tm.tagSuggestions('notes', tags)), ['release-notes'])
  })
  it('a prefix with no near-duplicate: matches listed by use, the Create row active', () => {
    const s = tm.tagSuggestions('b', tags)
    assert.deepEqual(slugs(s), ['billing', 'bug'])
    assert.equal(s.create, 'b')
    assert.equal(s.active, 2, 'Enter makes the typed tag, explicitly')
  })
  it('tags already on the topic are never offered, nor created again', () => {
    const s = tm.tagSuggestions('bug', tags, ['bug'])
    assert.deepEqual(slugs(s), [])
    assert.equal(s.create, '')
  })
  it('empty input: the most used tags, at most 8, no Create row; a bad tag: no Create row', () => {
    const many = Array.from({ length: 12 }, (_, i) => ({ slug: 't' + i, count: 12 - i }))
    const s = tm.tagSuggestions('', many)
    assert.equal(s.rows.length, 8)
    assert.equal(s.create, '')
    assert.equal(tm.tagSuggestions('!!', tags).create, '')
  })
  it('the near key drops a final s / es and the separators', () => {
    assert.ok(tm.nearDuplicate('bug', 'bugs'))
    assert.ok(tm.nearDuplicate('box', 'boxes'))
    assert.ok(tm.nearDuplicate('q4-plan', 'q4_plan'))
    assert.ok(!tm.nearDuplicate('billing', 'bill'))
  })
})

describe('splitTagInput: a pasted "a, b, c" is three tags', () => {
  it('each part once, normalized, the invalid ones dropped', () => {
    assert.deepEqual(tm.splitTagInput('Alpha, #beta,  , alpha, gamma delta, !!'), ['alpha', 'beta', 'gamma-delta'])
  })
})
