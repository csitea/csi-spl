// SPL-7512: the Qto grid's Meta cell as text, and the attrs edit its new text
// asks for (src/components/workspace-docs/-grid-meta.ts).
//
// Run: node tests/unit/qto-grid-meta.test.mjs
import { describe, it } from 'node:test'
import assert from 'node:assert/strict'
import { importTs } from './lib/load-ts.mjs'

const { metaText, parseMeta, metaEdits } = await importTs('src/components/workspace-docs/-grid-meta.ts')

describe('metaText', () => {
  it('shows one key: value line per shown attr, empty values left out', () => {
    assert.equal(metaText({ status: 'wip', tag: '', numbered: false, src: 'a\n  b' }), 'status: wip\nnumbered: false\nsrc: a b')
    assert.equal(metaText(null), '')
    assert.equal(metaText({}), '')
  })
})

describe('parseMeta', () => {
  it('splits on the first colon, trims, a later line wins, skips blanks and keyless lines', () => {
    const m = parseMeta('category:x\n status : done \n\n: nokey\nurl: https://example.com/a\ncategory: y\nbare')
    assert.deepEqual([...m], [['category', 'y'], ['status', 'done'], ['url', 'https://example.com/a'], ['bare', '']])
  })
})

describe('metaEdits', () => {
  it('sets a new key and a changed one', () => {
    assert.deepEqual(metaEdits({ status: 'wip' }, 'status: done\ncategory: x'), { status: 'done', category: 'x' })
  })
  it('drops a removed line and a line left with no value', () => {
    assert.deepEqual(metaEdits({ status: 'wip', tag: 'y', owner: 'z' }, 'status: wip\ntag:'), { tag: '', owner: '' })
  })
  it('empty meta drops every shown key', () => {
    assert.deepEqual(metaEdits({ status: 'wip', tag: 'y' }, '   \n'), { status: '', tag: '' })
  })
  it('keeps an unchanged line as stored: a multi-line src and a boolean are not rewritten', () => {
    const attrs = { kind: 'code', src: 'line one\nline two', numbered: false }
    assert.deepEqual(metaEdits(attrs, metaText(attrs) + '\nstatus: done'), { status: 'done' })
  })
  it('leaves hidden empty keys alone and names nothing when the text is unchanged', () => {
    const attrs = { status: 'wip', tag: '' }
    assert.deepEqual(metaEdits(attrs, metaText(attrs)), {})
    assert.deepEqual(metaEdits(attrs, 'status: wip\ntag:'), {})
  })
  it('a key named like an Object.prototype member is a plain new key, never a crash', () => {
    assert.deepEqual(metaEdits({ status: 'wip' }, 'status: done\nconstructor'), { status: 'done' })
    assert.deepEqual(metaEdits({}, 'toString: foo\nvalueOf: 1\nhasOwnProperty: x'), { toString: 'foo', valueOf: '1', hasOwnProperty: 'x' })
    assert.deepEqual(metaEdits({ constructor: 'kept' }, 'constructor: kept'), {})
  })
  it('a "__proto__" line is ignored, never set', () => {
    assert.deepEqual([...parseMeta('__proto__: x\nstatus: a')], [['status', 'a']])
    const set = metaEdits({ status: 'a' }, '__proto__: x\nstatus: a')
    assert.deepEqual(Object.keys(set), [])
    assert.equal(Object.getPrototypeOf(set), Object.prototype)
  })
})
