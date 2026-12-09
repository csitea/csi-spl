// SPL-7275: an agent assignee is stored bare (c-198) or box-qualified
// (c-198@sat); the filter matches across the two forms in both directions,
// never the same id on another box.
import { describe, it } from 'node:test'
import assert from 'node:assert/strict'
import { matchIssue, normalizeIssue } from '../../src/utils/issues.mjs'

const list = [
  ['SPL-1', 'c-198@sat'], ['SPL-2', 'c-198'], ['SPL-3', 'c-198@tnk'],
  ['SPL-4', 'c-199@sat'], ['SPL-5', ''], ['SPL-6', 'HUM-10'],
].map(([key, assignee]) => normalizeIssue({ key, title: key, status: 'todo', assignee }))
const pick = (assignee, me = '') => list.filter((i) => matchIssue(i, { assignee }, me)).map((i) => i.key)

describe('matchIssue: an assignee id matches across boxes (SPL-7275)', () => {
  it('a bare filter matches the id on any box', () => {
    assert.deepEqual(pick(['c-198']), ['SPL-1', 'SPL-2', 'SPL-3'])
  })
  it('a qualified filter matches that box and the bare-stored id, not another box', () => {
    assert.deepEqual(pick(['c-198@sat']), ['SPL-1', 'SPL-2'])
    assert.deepEqual(pick(['c-198@tnk', 'none']), ['SPL-2', 'SPL-3', 'SPL-5'])
  })
  it('a prefix, none and a human id stay exact', () => {
    assert.deepEqual(pick(['c-19']), [])
    assert.deepEqual(pick(['none']), ['SPL-5'])
    assert.deepEqual(pick(['me'], 'HUM-10'), ['SPL-6'])
  })
})
