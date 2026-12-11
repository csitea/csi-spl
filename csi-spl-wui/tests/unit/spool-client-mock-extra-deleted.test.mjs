// SPL-7710: a line an e2e adds with the test hook `spool.mock.extra-messages`
// and then deletes stays deleted. The mock's delete takes the row out of the
// feed, but every channel read added back each hook row it did not hold, so a
// read after the delete (a refresh racing the confirm under load) restored the
// deleted line: msg-edit-empty "confirming deletes the message" still saw the
// row 60 s after the confirm. Synthetic rows only.
import { describe, it, beforeEach, afterEach } from 'node:test'
import assert from 'node:assert/strict'
import { mockGetTopic, mockListMessages } from '../../src/utils/spool-client-mock.mjs'

const row = (id) => ({ msg_id: id, task_id: 't1', channel: 'c1', ts: '2026-01-01T00:00:00Z', body: id, is_parent: id === 't1' ? 1 : 0 })
const ids = (r) => r.messages.map((m) => m.msg_id)
const drop = (state, id) => state.messages.splice(state.messages.findIndex((m) => m.msg_id === id), 1)

function fakeStorage(seed) {
  const s = new Map(Object.entries(seed))
  return { getItem: (k) => (s.has(k) ? s.get(k) : null), setItem: (k, v) => s.set(k, String(v)), removeItem: (k) => s.delete(k) }
}

describe('mockListMessages and the extra-messages hook (SPL-7710)', () => {
  let saved
  beforeEach(() => {
    saved = Object.getOwnPropertyDescriptor(globalThis, 'localStorage')
    Object.defineProperty(globalThis, 'localStorage', {
      configurable: true,
      value: fakeStorage({ 'spool.mock.extra-messages': JSON.stringify([row('x1'), row('x2')]) }),
    })
  })
  afterEach(() => {
    if (saved) Object.defineProperty(globalThis, 'localStorage', saved)
    else delete globalThis.localStorage
  })

  it('a hook line held at boot and then deleted does not come back on the next read', () => {
    const state = { messages: [row('t1'), row('x1'), row('x2')] }
    assert.deepEqual(ids(mockListMessages(state, { channel: 'c1' })), ['t1', 'x1', 'x2'])
    drop(state, 'x1')
    assert.deepEqual(ids(mockListMessages(state, { channel: 'c1' })), ['t1', 'x2'], 'the deleted line stays deleted')
    assert.deepEqual(ids(mockListMessages(state, { channel: 'c1' })), ['t1', 'x2'], 'and on every read after')
  })

  it('a hook line first shown by the topic read and then deleted does not come back on a channel read', () => {
    const state = { messages: [row('t1'), row('x1'), row('x2')] }
    assert.deepEqual(ids(mockGetTopic(state, 't1')), ['t1', 'x1', 'x2'])
    drop(state, 'x1')
    assert.deepEqual(ids(mockListMessages(state, { channel: 'c1' })), ['t1', 'x2'])
  })

  it('a hook line added after boot is still held on the next channel read, once', () => {
    const state = { messages: [row('t1')] }
    assert.deepEqual(ids(mockListMessages(state, { channel: 'c1' })), ['t1', 'x1', 'x2'], 'added late, as a socket delivery')
    assert.deepEqual(ids(mockListMessages(state, { channel: 'c1' })), ['t1', 'x1', 'x2'], 'not added twice')
  })
})
