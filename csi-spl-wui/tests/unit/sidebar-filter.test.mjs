// SPL-10439: the filter over the left panel's lists (src/utils/sidebar-filter.ts).
// Run: node --test tests/unit/sidebar-filter.test.mjs
import { it } from 'node:test'
import assert from 'node:assert/strict'
import { importTs } from './lib/load-ts.mjs'

const { filterOffered, nameHolds, rowsHolding } = await importTs('src/utils/sidebar-filter.ts')

it('the field shows for more than 10 rows, and while it holds a text', () => {
  assert.deepEqual([0, 10, 11].map((n) => filterOffered(n, '')), [false, false, true])
  assert.equal(filterOffered(3, 'a'), true)
})
it('a name holds the text whatever the case, the accents or the blanks around it', () => {
  for (const [name, text, want] of [
    ['release-notes', 'NOTE', true], ['Café', 'cafe', true], ['cafe', 'FÉ', true], ['Пётр', 'петр', true],
    ['lobby', ' lob ', true], ['lobby', '', true], ['lobby', '  ', true], ['lobby', 'x', false], ['', 'a', false], ['a.b', '.*', false],
  ]) assert.equal(nameHolds(name, text), want, `${name} / ${text}`)
})
it('the rows left keep their order', () => {
  const rows = [{ n: 'beta' }, { n: 'Alpha' }, { n: 'gamma' }, { n: 'sigma' }]
  assert.deepEqual([...rowsHolding(rows, 'm', (r) => r.n)].map((r) => r.n), ['gamma', 'sigma'])
  assert.equal(rowsHolding(rows, '', (r) => r.n).size, 4)
})
