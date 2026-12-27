// SPL-9758: under the Priority sort a live message or `topic_priority` frame of
// a topic no page brought reads that topic on its own (stores/channel-place.ts).
// An archived topic, one with no line in this channel and one whose read fails
// placed nothing and left no trace, so EVERY next message read it again. This
// counts the reads: the real store on a fake api, one message every 1.2 s on a
// simulated clock (50 in a minute).
// Run: node --test tests/unit/channel-place-repeat.test.mjs
import { beforeEach, describe, it, mock } from 'node:test'
import assert from 'node:assert/strict'
import { computed, ref, shallowRef } from 'vue'
import { createPinia, defineStore, setActivePinia } from 'pinia'
import { importTsStubbed } from './lib/load-ts-stubbed.mjs'
import { priorityOrder } from '../../src/utils/priority-place.mjs'

const START = Date.parse('2026-12-27T10:00:00Z')
const line = (id, extra = {}) => ({ msg_id: `m-${id}`, task_id: id, ts: '2026-12-01T10:00:00Z', from: 'HUM-2', kind: 'note', body: id, channel: 'alpha', parent_task_id: null, is_parent: 1, ...extra })
/* topics: id -> { archived_at?, channel?, status? } as GET /v1/topics/{id} answers them */
const hub = { topics: {}, reads: [], hold: null }
const api = {
  mock: false, configError: '', tenant: 't',
  listMessages: async () => ({ messages: [line('t1')], totals: { t1: { count: 1, last_ts: '2026-12-01T10:00:00Z', priority: 1 } }, next: null }),
  async getTopic(id) {
    hub.reads.push(id)
    const { status, archived_at, channel = 'alpha' } = hub.topics[id] || {}
    if (hub.hold) await hub.hold
    if (status) throw Object.assign(new Error('view_timeout'), { status })
    return { task_id: id, messages: [line(id, { channel })], next: null, ...(archived_at ? { archived_at } : {}) }
  },
  topicPriorityOf: () => undefined,
  noteTopicPriority() {},
  onTopicPriority: () => () => {},
}
const on = { topic: new Set(), reconnect: new Set() }
const listen = (set) => (fn) => { set.add(fn); return () => set.delete(fn) }
Object.assign(globalThis, { ref, computed, shallowRef, useNuxtApp: () => ({ $i18n: { t: (k) => k } }) })
globalThis.window ??= { addEventListener() {} }
const mod = await importTsStubbed('src/stores/channel.ts', {
  pinia: { defineStore },
  '~/composables/usePageSize': { currentPageSize: () => 30 },
  '~/composables/useSpoolApi': { useSpoolApi: () => api },
  '~/composables/useLive': { useLive: () => ({ ensure: () => null, identity: { value: 'HUM-1' }, state: { value: 'open' }, onReconnected: listen(on.reconnect), onTopic: listen(on.topic) }) },
  '~/composables/useMentionPoke': { useMentionPoke: () => ({ poke: async () => {} }) },
  '~/stores/notification': { useNotificationStore: () => ({ topicUnread: () => 0 }) },
  '~/composables/useFreshTopics': { useFreshTopics: () => ({ note() {} }) },
}, { client: true })
const settle = async () => { for (let i = 0; i < 12; i++) await new Promise((r) => setImmediate(r)) }

describe('SPL-9758: a topic read with nothing to place is not read again at every message', () => {
  let store
  let seq = 0
  const say = async (id) => { store.ingestLive(line(id, { msg_id: `r-${++seq}`, is_parent: 0 })); await settle() }
  const minute = async (id, n = 50) => { for (let i = 0; i < n; i++) { await say(id); mock.timers.tick(60_000 / n) } }
  const frame = async (f) => { for (const fn of on.topic) fn(f); await settle() }
  const reads = (id) => hub.reads.filter((r) => r === id).length
  const onList = (id) => store.newestFirst.some((m) => m.msg_id === `m-${id}`)

  beforeEach(async () => {
    mock.timers.reset()
    mock.timers.enable({ apis: ['Date'], now: START })
    mock.restoreAll()
    mock.method(Math, 'random', () => 0.5)
    on.topic.clear()
    on.reconnect.clear()
    setActivePinia(createPinia())
    Object.assign(hub, { topics: { gone: { archived_at: '2026-12-02T10:00:00Z' }, away: { channel: 'beta' }, busy: { status: 503 } }, reads: [], hold: null })
    store = mod.useChannelStore()
    await store.setListDir('asc', priorityOrder)
    await store.selectChannel('alpha')
  })

  it('an archived topic with 50 messages in a minute is read once', async () => {
    await minute('gone')
    assert.equal(reads('gone'), 1)
  })

  it('a topic with no line in this channel is read once', async () => {
    await minute('away')
    assert.equal(reads('away'), 1)
  })

  it('a topic whose read answers 503 is asked a few times in a minute, not 50', async () => {
    await minute('busy')
    assert.equal(reads('busy'), 3, 'at 0 s, after 7.5 s and after 22.5 s more')
  })

  it('after a good answer a topic that failed is placed, and read no more', async () => {
    await say('busy')
    hub.topics.busy = {}
    await say('busy')
    assert.equal(reads('busy'), 1, 'the pause holds')
    mock.timers.tick(7_500)
    await minute('busy')
    assert.equal(reads('busy'), 2)
    assert.ok(onList('busy'))
  })

  it('the pauses grow to 300 s at most', async () => {
    const at = []
    for (let i = 0; i < 2000; i++) {
      const n = hub.reads.length
      await say('busy')
      if (hub.reads.length > n) at.push((Date.now() - START) / 1000)
      mock.timers.tick(500)
    }
    assert.deepEqual(at.map((t, i) => t - (at[i - 1] || 0)), [0, 7.5, 22.5, 67.5, 225, 225, 225, 225])
  })

  it('a topic restored from the archive appears at once, with one read', async () => {
    await minute('gone')
    hub.topics.gone = {}
    await frame({ type: 'topic_archived', task_id: 'gone', msg_id: 'm-gone', archived: false, channel: 'alpha' })
    assert.ok(onList('gone'))
    await minute('gone')
    assert.equal(reads('gone'), 2)
  })

  it('a topic moved into the channel appears at once', async () => {
    await minute('away')
    hub.topics.away = {}
    await frame({ type: 'topic_moved', task_id: 'away', msg_id: 'm-away', channel: 'alpha', from_channel: 'beta' })
    assert.ok(onList('away'))
    assert.equal(reads('away'), 2)
  })

  it('a topic restored while its read is in flight is read once more', async () => {
    let go
    hub.hold = new Promise((r) => { go = r })
    await say('gone')
    await frame({ type: 'topic_archived', task_id: 'gone', archived: false, channel: 'alpha' })
    assert.equal(reads('gone'), 1)
    hub.topics.gone = {} /* the answer on its way was made before: it still says archived */
    hub.hold = null
    go()
    await settle()
    assert.equal(reads('gone'), 2)
    assert.ok(onList('gone'))
  })

  it('frames that bring nothing back read nothing: archived again, another topic, tags', async () => {
    await say('gone')
    await frame({ type: 'topic_archived', task_id: 'gone', archived: true, channel: 'alpha' })
    await frame({ type: 'topic_archived', task_id: 'other', archived: false, channel: 'alpha' })
    await frame({ type: 'topic_tags', task_id: 'gone', channel: 'alpha' })
    await minute('gone')
    assert.deepEqual(hub.reads, ['gone'])
  })

  it('a reconnect ends "nothing to place" (its frames were lost) and keeps the pause of a failed read', async () => {
    await say('gone')
    await say('busy')
    for (const fn of on.reconnect) fn()
    await minute('gone', 5)
    assert.equal(reads('gone'), 2)
    mock.timers.setTime(START + 1_000)
    await say('busy')
    assert.equal(reads('busy'), 1)
  })

  const AGAIN = [
    ['a reload', async () => { await store.refresh() }],
    ['the other direction', async () => { await store.setListDir('desc', priorityOrder) }],
    ['another channel and back', async () => { await store.selectChannel('beta'); await store.selectChannel('alpha') }],
  ]
  for (const [name, act] of AGAIN) {
    it(`${name} forgets the memory`, async () => {
      await minute('gone', 5)
      await say('busy')
      await act()
      await minute('gone', 5)
      await say('busy')
      assert.equal(reads('gone'), 2)
      assert.equal(reads('busy'), 2)
    })
  }

  it('the memory holds 500 topics; the oldest leaves first', async () => {
    for (let i = 0; i <= 500; i++) hub.topics[`x${i}`] = { archived_at: 'then' }
    for (let i = 0; i <= 500; i++) store.ingestLive(line(`x${i}`, { msg_id: `r-x${i}`, is_parent: 0 }))
    await settle()
    assert.equal(hub.reads.length, 501)
    await say('x1')
    assert.equal(reads('x1'), 1, 'still remembered')
    await say('x0')
    assert.equal(reads('x0'), 2, 'the oldest was let go')
  })
})
