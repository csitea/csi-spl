// SPL-7841 (CodeQL js/remote-property-injection): the page address's query read
// as a plain object. A parameter named __proto__ (or constructor) is an own
// key like any other: it never reaches the object's prototype.
import { describe, it } from 'node:test'
import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import { dirname, join } from 'node:path'
import { fileURLToPath } from 'node:url'
import { searchQuery } from '../../src/utils/url-query.mjs'

const WUI = join(dirname(fileURLToPath(import.meta.url)), '../..')

describe('searchQuery', () => {
  it('reads every parameter, the last of a repeated one wins', () => {
    assert.deepEqual(searchQuery('https://app.example/issues?a=1&b=two&a=3'), { a: '3', b: 'two' })
  })
  it('a __proto__ parameter is an own key, the prototype is untouched', () => {
    const q = searchQuery('https://app.example/x?__proto__=evil&constructor=c&issue=SPL-1')
    assert.equal(Object.getPrototypeOf(q), Object.prototype)
    assert.equal(Object.hasOwn(q, '__proto__'), true)
    assert.equal(q.issue, 'SPL-1')
    assert.equal(({}).evil, undefined)
  })
  it('the issue and note composables read the address through it, never by a computed write', () => {
    for (const f of ['src/composables/useIssueOpen.ts', 'src/composables/useNoteOpen.ts']) {
      const src = readFileSync(join(WUI, f), 'utf8')
      assert.match(src, /searchQuery\(/, f)
      assert.doesNotMatch(src, /searchParams\.forEach\(\(v, k\) => \{ query\[k\] = v \}\)/, f)
    }
  })
})
