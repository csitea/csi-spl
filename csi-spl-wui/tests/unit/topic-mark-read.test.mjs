// SPL-9447 (owner HUM-10, t1 5d3f3e22 msg 68d36b37: "the same way the emails
// are marked as read in gmail"): Mark as read on one discussion and on the
// ticked ones.
//   M  the card menu lists it only while the card shows something new
//   S  a sync write holds at most 200 marks: 450 go in 3 writes, at once, also
//      when the hub clamps them (a device clock running fast); a refused write
//      ends the run and the next one sends what is left
//   T  the reply totals of discussions the page has not loaded
//   N  which ticked discussion holds something new
//   R  the marks: read at the total, a later reply counts as new again
// Run: node tests/unit/topic-mark-read.test.mjs
import { describe, it } from 'node:test'
import assert from 'node:assert/strict'
import { msgMenuItems } from '../../src/utils/msg-menu.mjs'
import { createReadSync, markBatches, pendingMarks } from '../../src/utils/read-sync.mjs'
import { loadCursors, markTopicReadAt, saveCursors, topicUnread } from '../../src/utils/read-cursor.mjs'
import { memoryStore } from '../../src/utils/prefs.mjs'
import { markTopicsReadAt, readTotals, topicHasNew } from '../../src/utils/topic-mark-read-core.mjs'

const T0 = '2026-12-24T10:00:00.000Z'
const T1 = '2026-12-24T11:00:00.000Z'
const T2 = '2026-12-24T12:00:00.000Z'
const marksOf = (n) => Object.fromEntries(Array.from({ length: n }, (_, i) => [`t:task-${i}`, { ts: T1, id: '', count: i + 1 }]))

describe('M: the card menu', () => {
  const ids = (o) => msgMenuItems(o).map((i) => i.id)
  it('lists Mark as read right after Open while the card has something new, desktop and phone', () => {
    assert.deepEqual(ids({ unread: true }).slice(0, 2), ['open', 'mark-read'])
    const phone = ids({ unread: true, touch: true, topicArchive: true, editTags: true, loops: true })
    assert.equal(phone[phone.indexOf('edit-tags') + 1], 'mark-read')
    assert.equal(msgMenuItems({ unread: true })[1].labelKey, 'sidebar.row_menu.mark_read')
  })
  it('does not list it on a card with nothing new', () => {
    assert.ok(!ids({}).includes('mark-read'))
    assert.ok(!ids({ unread: false, touch: true }).includes('mark-read'))
  })
})

describe('S: at most 200 marks in one write', () => {
  /** A hub that keeps what it is sent; `answer(marks, n)` may change or refuse a write. */
  async function syncWith(answer) {
    const store = memoryStore()
    const puts = []
    const fetchFn = async (_url, opts) => {
      if (opts.method !== 'PUT') return { ok: true, json: async () => ({ marks: {} }) }
      const { marks } = JSON.parse(opts.body)
      puts.push(Object.keys(marks))
      return answer(marks, puts.length)
    }
    const sync = createReadSync({ base: 'https://api.example.com', token: '', credentials: 'include' }, { fetchFn, store })
    await sync.ready
    return { store, puts, sync }
  }
  const echo = (marks) => ({ ok: true, json: async () => ({ marks }) })

  it('cuts 450 marks into 200, 200 and 50, none twice; one tick still sends 200', () => {
    const cut = markBatches(marksOf(450), {})
    assert.deepEqual(cut.map((b) => Object.keys(b).length), [200, 200, 50])
    assert.equal(new Set(cut.flatMap((b) => Object.keys(b))).size, 450)
    assert.equal(Object.keys(pendingMarks(marksOf(450), {})).length, 200)
    assert.deepEqual(markBatches(marksOf(200), {}).length, 1)
    assert.deepEqual(markBatches({}, {}), [])
    assert.deepEqual(pendingMarks({}, {}), {})
  })
  it('pushAll sends all 450 in 3 writes, and nothing the second time', async () => {
    const { store, puts, sync } = await syncWith(echo)
    try {
      saveCursors(marksOf(450), store)
      await sync.pushAll()
      assert.deepEqual(puts.map((p) => p.length), [200, 200, 50])
      assert.equal(new Set(puts.flat()).size, 450)
      await sync.pushAll()
      assert.equal(puts.length, 3)
    } finally { sync.stop() }
  })
  it('a hub that clamps the marks to its own clock still gets all 450, once each', async () => {
    const { store, puts, sync } = await syncWith((marks) => echo(Object.fromEntries(Object.entries(marks).map(([k, m]) => [k, { ...m, ts: T0 }]))))
    try {
      saveCursors(marksOf(450), store)
      await sync.pushAll()
      assert.equal(new Set(puts.flat()).size, 450)
      assert.equal(puts.length, 3)
    } finally { sync.stop() }
  })
  it('waits for a write in flight, then sends the rest', async () => {
    const { store, puts, sync } = await syncWith(echo)
    try {
      saveCursors(marksOf(450), store)
      await Promise.all([sync.push(), sync.pushAll()])
      assert.deepEqual(puts.map((p) => p.length), [200, 200, 50])
    } finally { sync.stop() }
  })
  it('a refused write ends the run; the next one sends what is left', async () => {
    const { store, puts, sync } = await syncWith((marks, n) => (n === 2 ? { ok: false } : echo(marks)))
    try {
      saveCursors(marksOf(450), store)
      await sync.pushAll()
      assert.equal(puts.length, 2)
      await sync.pushAll()
      assert.deepEqual(puts.slice(2).map((p) => p.length), [200, 50])
    } finally { sync.stop() }
  })
  it('a write that throws (offline) leaves the sync usable', async () => {
    const { store, puts, sync } = await syncWith((marks, n) => { if (n === 1) throw new TypeError('Failed to fetch'); return echo(marks) })
    try {
      saveCursors(marksOf(3), store)
      await sync.pushAll()
      await sync.push()
      assert.deepEqual(puts.map((p) => p.length), [3, 3])
    } finally { sync.stop() }
  })
})

describe('T: totals of discussions the page has not loaded', () => {
  const rows = (ch, from, n) => Array.from({ length: n }, (_, i) => ({ task_id: `${ch}-${from + i}`, count: 5, last_ts: T2 }))
  it('pages each channel until every asked one is found, the opening message left out', async () => {
    const asked = []
    const list = async (q) => {
      asked.push([q.channel, q.before])
      assert.equal(q.limit, 200)
      return q.before ? { topics: rows(q.channel, 200, 200), next: 'more' } : { topics: rows(q.channel, 0, 200), next: 'p2' }
    }
    const got = await readTotals(list, [{ task_id: 'a-3', channel: 'a' }, { task_id: 'a-250', channel: 'a' }, { task_id: 'b-1', channel: 'b' }])
    assert.deepEqual(asked, [['a', undefined], ['a', 'p2'], ['b', undefined]])
    assert.deepEqual(got.get('a-250'), { total: 4, lastTs: T2 })
    assert.equal(got.size, 3)
  })
  it('one the list does not hold, or whose channel cannot be read, is absent', async () => {
    const list = async (q) => {
      if (q.channel === 'shut') throw Object.assign(new Error('spool 403'), { status: 403 })
      return { topics: rows('a', 0, 2), next: null }
    }
    const got = await readTotals(list, [{ task_id: 'x', channel: 'shut' }, { task_id: 'gone', channel: 'a' }, { task_id: 'a-1', channel: 'a' }])
    assert.deepEqual([...got.keys()], ['a-1'])
  })
  it('asks nothing when every one is loaded', async () => {
    assert.equal((await readTotals(async () => assert.fail('asked'), [])).size, 0)
  })
})

describe('N: which ticked discussion holds something new', () => {
  const opener = { msg_id: 'o', task_id: 'o', from: 'CLE-07', ts: T0, is_parent: 1 }
  it('unread replies, the hub\'s key, or an unseen opening message', () => {
    assert.equal(topicHasNew({ total: 3, mark: { ts: T1, count: 2 }, opener }), true)
    assert.equal(topicHasNew({ total: 3, hub: 1, mark: { ts: T1, count: 3 }, opener }), true)
    assert.equal(topicHasNew({ total: 0, opener, boundary: { ts: '2026-12-24T09:00:00.000Z' }, self: 'HUM-1' }), true)
  })
  it('a read one, the reader\'s own new one and one never seen in a never read channel hold nothing new', () => {
    assert.equal(topicHasNew({ total: 3, mark: { ts: T1, count: 3 }, opener }), false)
    assert.equal(topicHasNew({ total: 0, opener: { ...opener, from: 'HUM-1' }, boundary: { ts: '2026-12-24T09:00:00.000Z' }, self: 'HUM-1' }), false)
    assert.equal(topicHasNew({ total: 3, opener }), false)
  })
  it('not loaded and with no mark of its own: new when it moved after the channel\'s mark', () => {
    assert.equal(topicHasNew({ total: 3, lastTs: T2, boundary: { ts: T1 } }), true)
    assert.equal(topicHasNew({ total: 3, lastTs: T0, boundary: { ts: T1 } }), false)
    assert.equal(topicHasNew({ total: 3, lastTs: T2, mark: { ts: T1, count: 3 }, boundary: { ts: T0 } }), false)
  })
})

describe('R: the marks', () => {
  it('each is the mark opening the discussion writes, the other cursors stay', () => {
    const now = () => new Date(T2)
    const was = { 'ch:a': { ts: T0, id: 'x' }, 't:one': { ts: T0, id: '', count: 1, own: ['m1'] } }
    const next = markTopicsReadAt(was, [{ taskId: 'one', total: 4 }, { taskId: 'two', total: 0 }, { taskId: '', total: 1 }], now)
    assert.deepEqual(next['t:one'], markTopicReadAt(was, 'one', 4, '', now)['t:one'])
    assert.deepEqual(next, { 'ch:a': was['ch:a'], 't:one': { ts: T2, id: '', count: 4, own: ['m1'] }, 't:two': { ts: T2, id: '', count: 0 } })
    assert.deepEqual(was['t:one'].count, 1)
  })
  it('a reply that comes afterwards counts as new again', () => {
    const store = memoryStore()
    saveCursors(markTopicsReadAt({}, [{ taskId: 'one', total: 4 }]), store)
    assert.equal(topicUnread(4, loadCursors(store)['t:one']), 0)
    assert.equal(topicUnread(5, loadCursors(store)['t:one']), 1)
  })
})
