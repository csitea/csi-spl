import { describe, it } from 'node:test'
import assert from 'node:assert/strict'
import { countsUnread, inIssues } from '../../src/utils/issue-unread.mjs'
import { mockFlowEvents, mockFlowKeys } from '../../src/utils/flow-badge.mjs'

/* SPL-9453 (owner, t1 9ae1bc6e): in #issues only a message that tags the reader directly is unread. */
const T = '00000000-0000-4000-8000-000000000002'
const line = (n, body, channel = 'issues', more = {}) => ({
  msg_id: `m${n}`, task_id: T, channel, from: 'c-034', to: '@channel', body, ts: `2026-10-18T01:0${n}:00Z`, ...more,
})
const untagged = ['status: green', '@HUM-2 yours', '@HUM-10 not one', '@channel @all', 'done']

describe('countsUnread', () => {
  it('#issues: only the reader\'s own id, tagged in the text', () => {
    for (const body of untagged) assert.equal(countsUnread(line(1, body), 'HUM-1'), false, body)
    assert.equal(countsUnread(line(1, 'only addressed', 'issues', { to: 'HUM-1' }), 'HUM-1'), false)
    assert.equal(countsUnread(line(1, 'hey @HUM-1, look'), 'HUM-1'), true)
    assert.equal(countsUnread(line(1, '@HUM-10'), 'HUM-10'), true)
    assert.equal(countsUnread(line(1, 'no reader known yet'), ''), false)
  })
  it('every other channel and a DM count every message', () => {
    assert.equal(countsUnread(line(1, 'x', 'alerts'), 'HUM-1'), true)
    assert.equal(countsUnread(line(1, 'x', null), 'HUM-1'), true)
    assert.equal(inIssues(null), false)
  })
})

describe('the mock Flow keys follow the hub rule', () => {
  const mine = (ch) => line(0, 'mine', ch, { from: 'HUM-1' })
  const keys = (rows) => mockFlowKeys(mockFlowEvents(rows, 'HUM-1'))
  it('5 untagged comments: none in #issues, 5 in an ordinary channel; one tag: 1', () => {
    const five = (ch) => [mine(ch), ...untagged.map((b, i) => line(i + 1, b, ch))]
    assert.deepEqual(keys(five('issues')), {})
    assert.deepEqual(keys(five('alerts')), { 'ch:alerts': 5, [`t:${T}`]: 5 })
    assert.deepEqual(keys([...five('issues'), line(6, '@HUM-1 which one?')]), { 'ch:issues': 1, [`t:${T}`]: 1 })
  })
})
