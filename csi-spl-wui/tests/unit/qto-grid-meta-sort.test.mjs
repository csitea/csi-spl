// SPL-7584: the Qto grid's sort by one Meta key: the number parse, the keys
// offered and the order (src/components/workspace-docs/-grid-meta-sort.ts).
//
// Run: node tests/unit/qto-grid-meta-sort.test.mjs
import { describe, it } from 'node:test'
import assert from 'node:assert/strict'
import { importTs } from './lib/load-ts.mjs'

const { metaNumber, metaKeys, sortByMeta } = await importTs('src/components/workspace-docs/-grid-meta-sort.ts')

describe('metaNumber', () => {
  it('reads a decimal comma or point', () => {
    assert.equal(metaNumber('1441,41'), 1441.41)
    assert.equal(metaNumber('1441.41'), 1441.41)
    assert.equal(metaNumber('12'), 12)
  })
  it('reads spaces as thousands separators, no-break and narrow ones too', () => {
    assert.equal(metaNumber('1 441,41'), 1441.41)
    assert.equal(metaNumber('12 345 678.5'), 12345678.5)
    assert.equal(metaNumber('1 441,41'), 1441.41)
    assert.equal(metaNumber('1 441,41'), 1441.41)
    assert.equal(metaNumber('  7,5  '), 7.5)
  })
  it('reads a sign', () => {
    assert.equal(metaNumber('-3,5'), -3.5)
    assert.equal(metaNumber('−1 000'), -1000)
    assert.equal(metaNumber('+2.25'), 2.25)
  })
  it('is NaN for junk', () => {
    for (const v of ['', ' ', 'abc', '12abc', '1,2,3', '1.441,41', '1 2', '12 3456', '--1', '1,', ',5', 'EUR 10', '1e3']) {
      assert.ok(Number.isNaN(metaNumber(v)), v)
    }
  })
})

describe('metaKeys', () => {
  it('lists the keys some row holds a value for, sorted', () => {
    const rows = [{ attrs: { sum: '1', status: '' } }, { attrs: { category: 'x', numbered: false } }, { attrs: null }, {}]
    assert.deepEqual(metaKeys(rows), ['category', 'numbered', 'sum'])
  })
})

const row = (id, sum) => ({ id, attrs: sum === undefined ? {} : { sum } })
const ids = (rows) => rows.map((r) => r.id).join(' ')

describe('sortByMeta', () => {
  const rows = [row('a', '1 441,41'), row('b'), row('c', '200'), row('d', '-5'), row('e', 'n/a'), row('f', '99,9'), row('g', 'abc'), row('h', '')]
  it('sorts numbers as numbers, then text, rows without the key last', () => {
    assert.equal(ids(sortByMeta(rows, 'sum', false)), 'd f c a g e b h')
  })
  it('desc reverses the values, rows without the key stay last', () => {
    assert.equal(ids(sortByMeta(rows, 'sum', true)), 'e g a c f d b h')
  })
  it('keeps document order on ties and returns a new array', () => {
    const tie = [row('x', '1,0'), row('y', '1'), row('z', '1.00')]
    const out = sortByMeta(tie, 'sum', true)
    assert.equal(ids(out), 'x y z')
    assert.notEqual(out, tie)
  })
  it('a key no row holds keeps the order', () => {
    assert.equal(ids(sortByMeta(rows, 'nope', false)), 'a b c d e f g h')
  })
})
