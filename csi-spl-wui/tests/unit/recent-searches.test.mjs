// SPL-10436: the last five searches, per workspace and member, in this browser.
import { describe, it } from 'node:test'
import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import { importTs } from './lib/load-ts.mjs'
import { memoryStore } from '../../src/utils/prefs.mjs'

const { RECENT_SEARCHES_KEY, RECENT_SEARCH_MAX_LEN, clearRecentSearches, keepRecentSearch, recentSearches, recentSearchOwner } = await importTs('src/utils/recent-searches.ts')
const ME = recentSearchOwner('t1', 'HUM-1')
const kept = (...qs) => {
  const s = memoryStore()
  for (const q of qs) keepRecentSearch(ME, q, s)
  return s
}

describe('recent searches', () => {
  it('keeps the last five, newest first', () => {
    assert.deepEqual(recentSearches(ME, kept('a', 'b', 'c', 'd', 'e', 'f')), ['f', 'e', 'd', 'c', 'b'])
  })
  it('the same search twice is one row, on top, whatever spaces stand around it', () => {
    assert.deepEqual(recentSearches(ME, kept('a', 'b', ' a ')), ['a', 'b'])
  })
  it('keeps no empty search, no spaces and none longer than the hub takes', () => {
    const top = 'x'.repeat(RECENT_SEARCH_MAX_LEN)
    assert.deepEqual(recentSearches(ME, kept('', '   ', top, top + 'x')), [top])
  })
  it('another workspace and another member have their own list; clear takes only mine', () => {
    const s = kept('mine')
    const others = [recentSearchOwner('t2', 'HUM-1'), recentSearchOwner('t1', 'HUM-2')]
    for (const o of others) {
      assert.deepEqual(recentSearches(o, s), [])
      keepRecentSearch(o, 'theirs', s)
    }
    clearRecentSearches(ME, s)
    assert.deepEqual(recentSearches(ME, s), [])
    for (const o of others) assert.deepEqual(recentSearches(o, s), ['theirs'])
  })
  it('nobody signed in, or no workspace known: nothing is kept', () => {
    const s = memoryStore()
    for (const o of [recentSearchOwner('t1', undefined), recentSearchOwner('', 'HUM-1')]) {
      keepRecentSearch(o, 'a', s)
      assert.deepEqual(recentSearches(o, s), [])
    }
    assert.equal(s.getItem(RECENT_SEARCHES_KEY), null)
  })
  it('a store that refuses, or holds something else, is an empty list and no error', () => {
    const refuse = () => { throw new Error('QuotaExceededError') }
    const shut = { getItem: refuse, setItem: refuse }
    keepRecentSearch(ME, 'a', shut)
    clearRecentSearches(ME, shut)
    assert.deepEqual(recentSearches(ME, shut), [])
    const full = { getItem: () => JSON.stringify({ [ME]: ['old'] }), setItem: refuse }
    keepRecentSearch(ME, 'new', full)
    assert.deepEqual(recentSearches(ME, full), ['old'])
    for (const raw of ['{', 'null', '[]', '7', JSON.stringify({ [ME]: 'a' }), JSON.stringify({ [ME]: [1, null, ' '] })]) {
      const s = memoryStore({ [RECENT_SEARCHES_KEY]: raw })
      assert.deepEqual(recentSearches(ME, s), [], raw)
      keepRecentSearch(ME, 'a', s)
      assert.deepEqual(recentSearches(ME, s), ['a'], raw)
    }
  })
  it('sign-out removes the whole key, by the name it is kept under', () => {
    const session = readFileSync(new URL('../../src/stores/session.ts', import.meta.url), 'utf8')
    const logout = session.slice(session.indexOf('async function logout()'), session.indexOf('async function stopActingAs()'))
    assert.ok(logout.includes(`localStorage.removeItem('${RECENT_SEARCHES_KEY}')`))
  })
})
