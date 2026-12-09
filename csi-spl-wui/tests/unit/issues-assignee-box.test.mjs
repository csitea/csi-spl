// SPL-7275: an agent assignee is stored bare (c-198) or box-qualified
// (c-198@box-a); the filter matches across the two forms in both directions,
// never the same id on another box.
import { describe, it } from 'node:test'
import assert from 'node:assert/strict'
import { matchIssue, normalizeIssue } from '../../src/utils/issues.mjs'

const list = [
  ['SPL-1', 'c-198@box-a'], ['SPL-2', 'c-198'], ['SPL-3', 'c-198@box-b'],
  ['SPL-4', 'c-199@box-a'], ['SPL-5', ''], ['SPL-6', 'HUM-10'], ['SPL-7', '@box-a'],
].map(([key, assignee]) => normalizeIssue({ key, title: key, status: 'todo', assignee }))
const pick = (assignee, me = '') => list.filter((i) => matchIssue(i, { assignee }, me)).map((i) => i.key)

describe('matchIssue: an assignee id matches across boxes (SPL-7275)', () => {
  it('a bare filter matches the id on any box', () => {
    assert.deepEqual(pick(['c-198']), ['SPL-1', 'SPL-2', 'SPL-3'])
  })
  it('a qualified filter matches that box and the bare-stored id, not another box', () => {
    assert.deepEqual(pick(['c-198@box-a']), ['SPL-1', 'SPL-2'])
    assert.deepEqual(pick(['c-198@box-b', 'none']), ['SPL-2', 'SPL-3', 'SPL-5'])
    assert.deepEqual(pick(['c-198@box-a', 'c-199']), ['SPL-1', 'SPL-2', 'SPL-4'])
  })
  it('a prefix, none and a human id stay exact', () => {
    assert.deepEqual(pick(['c-19']), [])
    assert.deepEqual(pick(['none']), ['SPL-5'])
    assert.deepEqual(pick(['me'], 'HUM-10'), ['SPL-6'])
  })
})

// The hub test TestAssigneeAllowsPairs (internal/hub/issues_assignee_box_test.go)
// pins the same table, so the hub and the WUI give the same answer ('' is none).
const pairs = [
  ['c-198', 'c-198', true],
  ['c-198', 'c-198@box-a', true],
  ['c-198@box-a', 'c-198', true],
  ['c-198@box-a', 'c-198@box-a', true],
  ['c-198@box-a', 'c-198@box-b', false],
  ['c-198', 'c-198x', false],
  ['c-198', 'c-198x@box-a', false],
  ['c-19', 'c-198@box-a', false],
  ['c-198@', 'c-198@box-a', false],
  ['c-198@box-a', 'c-198@', false],
  ['c-198@', 'c-198', false],
  ['c-198', 'c-198@', false],
  ['c-198@', 'c-198@', true],
  ['c-198@@box-a', 'c-198@box-b', false],
  ['c-198@box-b', 'c-198@@box-a', false],
  ['c-198@box-a@x', 'c-198', false],
  ['c-198', 'c-198@box-a@x', false],
  ['', '@box-a', false],
  ['@box-a', '', false],
  ['@box-a', 'c-198', false],
  ['', '', true],
]

describe('matchIssue: one filter id against one stored id, same table as the hub (SPL-7275)', () => {
  for (const [want, got, ok] of pairs) {
    it(`filter ${JSON.stringify(want)} vs stored ${JSON.stringify(got)} -> ${ok}`, () => {
      const issue = normalizeIssue({ key: 'SPL-1', title: 't', status: 'todo', assignee: got })
      assert.equal(matchIssue(issue, { assignee: [want === '' ? 'none' : want] }, ''), ok)
    })
  }
})
