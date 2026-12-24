// Spec 212 M3 (SPL-9440), R7 round 1 W2: the message-tag store keeps only the
// newest read. Its old guard compared the tag lists, so a slow read that
// answered after Clear and a second pick of the same tag (or after a remove
// and re-add, or a topic switch) wrote its stale page, or flipped loading /
// failed under the new read. Each case below holds the reads open by hand
// (a deferred per call) and answers them out of order.
//
// Run: node --test tests/unit/message-tags-store.test.mjs
import { beforeEach, describe, it } from 'node:test'
import assert from 'node:assert/strict'
import { createPinia, defineStore, setActivePinia } from 'pinia'
import { importTsStubbed } from './lib/load-ts-stubbed.mjs'

/* each listTaggedMessages call waits until the test answers or fails it */
const calls = []
const fakeApi = {
  listTaggedMessages(tags, opts = {}) {
    let answer, fail
    const done = new Promise((res, rej) => { answer = res; fail = rej })
    calls.push({ tags: tags.slice(), after: opts.after, answer, fail })
    return done
  },
}
const { useMessageTagsStore } = await importTsStubbed('src/stores/message-tags.ts', {
  pinia: { defineStore },
  '~/composables/useSpoolApi': { useSpoolApi: () => fakeApi },
})
const flush = () => new Promise((r) => setTimeout(r, 0))
const page = (ids, next = null) => ({ messages: ids.map((msg_id) => ({ msg_id })), next })
const ids = (store) => store.rows.map((m) => m.msg_id)

describe('stores/message-tags.ts: only the newest read writes (R7 W2)', () => {
  let store
  beforeEach(() => {
    calls.length = 0
    setActivePinia(createPinia())
    store = useMessageTagsStore()
  })

  it('a slow first read that answers after Clear and the same pick again is dropped', async () => {
    store.add('spl-1')
    store.clear()
    store.add('spl-1')
    assert.equal(calls.length, 2)
    calls[0].answer(page(['OLD'], 'c-old'))
    await flush()
    assert.deepEqual(ids(store), [], 'the stale read wrote its rows')
    assert.equal(store.next, null, 'the stale read wrote its cursor')
    assert.equal(store.loading, true, 'the stale read ended the loading of the new one')
    calls[1].answer(page(['NEW']))
    await flush()
    assert.deepEqual(ids(store), ['NEW'])
    assert.equal(store.loading, false)
  })

  it('a slow first read that fails after the same pick again does not mark the new read failed', async () => {
    store.add('spl-1')
    store.clear()
    store.add('spl-1')
    calls[0].fail(new Error('slow and gone'))
    await flush()
    assert.equal(store.failed, false)
    assert.equal(store.loading, true)
  })

  it('add #b, then remove it while #a is in flight: only the last read writes', async () => {
    store.add('spl-1')
    store.add('spl-2')
    store.remove('spl-2')
    assert.deepEqual(calls.map((c) => c.tags.join()), ['spl-1', 'spl-1,spl-2', 'spl-1'])
    calls[0].answer(page(['A-first']))
    calls[1].answer(page(['A-or-B']))
    await flush()
    assert.deepEqual(ids(store), [], 'an older read with the same tags wrote')
    calls[2].answer(page(['A-last']))
    await flush()
    assert.deepEqual(ids(store), ['A-last'])
  })

  it('a late second page after Clear and the same pick is not appended', async () => {
    store.add('spl-1')
    calls[0].answer(page(['P1'], 'c2'))
    await flush()
    store.more()
    assert.equal(calls[1].after, 'c2')
    store.clear()
    store.add('spl-1')
    calls[2].answer(page(['P1b']))
    await flush()
    calls[1].answer(page(['P2-stale']))
    await flush()
    assert.deepEqual(ids(store), ['P1b'], 'the old page 2 was appended to the new read')
  })

  it('the newest read still writes, and Show more appends its page (no regression)', async () => {
    store.add('spl-1')
    calls[0].answer(page(['P1'], 'c2'))
    await flush()
    store.more()
    calls[1].answer(page(['P1', 'P2']))
    await flush()
    assert.deepEqual(ids(store), ['P1', 'P2'])
    assert.equal(store.next, null)
    assert.equal(store.loading, false)
  })
})
