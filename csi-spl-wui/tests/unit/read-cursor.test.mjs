import { describe, it } from 'node:test'
import assert from 'node:assert/strict'
import {
  loadCursors,
  saveCursors,
  clearCursors,
  isUnread,
  advanceCursor,
  markReadAt,
  CURSOR_KEY,
  cursorFromChannel,
  unreadFromCursors,
  readParams,
  unreadFromChannels,
  readMap,
  firstUnreadId,
  countUnread,
  markTopicReadAt,
  topicUnread,
  topicKey,
  openerUnseen,
  ownReplyReadAt,
} from '../../src/utils/read-cursor.mjs'
import { topicCounts } from '../../src/utils/topic-counts.mjs'
import { countMarks, seedTopicCursors, unseenRepliesSince } from '../../src/utils/topic-seed.mjs'
import { memoryStore } from '../../src/utils/prefs.mjs'

describe('local read cursors', () => {
  it('round-trips JSON through storage try/catch', () => {
    const store = memoryStore()
    assert.deepEqual(loadCursors(store), {})
    const cursors = { 'ch:alerts': { ts: '2026-09-19T05:00:00Z', id: 'm1' } }
    saveCursors(cursors, store)
    assert.equal(Boolean(store.getItem(CURSOR_KEY)), true)
    assert.deepEqual(loadCursors(store), cursors)
    const boom = { getItem() { throw new Error('x') }, setItem() { throw new Error('x') } }
    assert.deepEqual(loadCursors(boom), {})
    assert.equal(saveCursors(cursors, boom), false)
  })

  it('SPL-2556: clearCursors drops the map so the next member starts from none', () => {
    const store = memoryStore()
    saveCursors({ 'ch:alerts': { ts: '2026-09-19T05:00:00Z', id: 'm1' } }, store)
    store.setItem('spool.drafts', '{}')
    assert.equal(clearCursors(store), true)
    assert.equal(store.getItem(CURSOR_KEY), null)
    assert.deepEqual(loadCursors(store), {})
    assert.equal(store.getItem('spool.drafts'), '{}')
    const boom = { getItem() { throw new Error('x') }, removeItem() { throw new Error('x') } }
    assert.equal(clearCursors(boom), false)
  })

  it('SPL-10011: times order as instants, though the hub trims trailing zeros', () => {
    const at = (frac, id) => ({ received_at: `2026-09-19T05:00:00${frac}Z`, msg_id: id })
    const cursor = { ts: '2026-09-19T05:00:00.1234Z', id: 'b' }
    assert.equal(isUnread(at('', 'z'), cursor), false)
    assert.equal(isUnread(at('.12', 'a'), cursor), false)
    assert.equal(isUnread(at('.1234', 'b'), cursor), false)
    assert.equal(isUnread(at('.5', 'c'), cursor), true)
    assert.deepEqual(advanceCursor({ ts: '2026-09-19T05:00:00.12Z', id: 'a' }, at('.1234', 'b')), cursor)
    assert.equal(advanceCursor(cursor, at('.12', 'a')), cursor)
    assert.equal(firstUnreadId([at('.1234', 'b'), at('.12', 'a')], { ts: '2026-09-19T04:00:00Z', id: '' }), 'a')
  })

  it('treats missing cursor as unread and equal ts+id as read', () => {
    const m = { ts: '2026-09-19T05:00:00Z', msg_id: 'a' }
    assert.equal(isUnread(m, null), true)
    assert.equal(isUnread(m, { ts: '2026-09-19T04:00:00Z', id: 'z' }), true)
    assert.equal(isUnread(m, { ts: '2026-09-19T05:00:00Z', id: 'a' }), false)
    assert.equal(isUnread({ ts: '2026-09-19T05:00:00Z', msg_id: 'b' }, { ts: '2026-09-19T05:00:00Z', id: 'a' }), true)
  })

  it('advances to the newer ts and markReadAt writes the key', () => {
    const older = { ts: '2026-09-19T05:00:00Z', id: 'a' }
    const newer = advanceCursor(older, { ts: '2026-09-19T06:00:00Z', msg_id: 'b' })
    assert.deepEqual(newer, { ts: '2026-09-19T06:00:00Z', id: 'b' })
    const same = advanceCursor(newer, { ts: '2026-09-19T05:00:00Z', msg_id: 'a' })
    assert.deepEqual(same, newer)
    const next = markReadAt({}, 'ch:lobby', { ts: '2026-09-19T06:00:00Z', msg_id: 'b' })
    assert.equal(next['ch:lobby'].id, 'b')
  })
})

describe('unread from stored cursors (gap A2, channels-v1 §5.2)', () => {
  const key = (m) => (m.channel ? `ch:${m.channel}` : `dm:${m.from}`)
  const msgs = [
    { msg_id: 'a', ts: '2026-09-19T05:00:00Z', channel: 'lobby' },
    { msg_id: 'b', ts: '2026-09-19T06:00:00Z', channel: 'lobby' },
    { msg_id: 'c', ts: '2026-09-19T07:00:00Z', channel: 'alerts' },
    { msg_id: 'd', ts: '2026-09-19T07:30:00Z', channel: null, from: 'CLE-2' },
  ]

  it('counts only messages newer than each key cursor, after a reload', () => {
    const store = memoryStore()
    saveCursors({ 'ch:lobby': { ts: '2026-09-19T05:00:00Z', id: 'a' } }, store)
    const reloaded = loadCursors(store)
    assert.deepEqual(unreadFromCursors(msgs, reloaded, key), { 'ch:lobby': 1, 'ch:alerts': 1, 'dm:CLE-2': 1 })
    assert.deepEqual(unreadFromCursors(msgs, { ...reloaded, 'ch:alerts': { ts: '2026-09-19T07:00:00Z', id: 'c' } }, key),
      { 'ch:lobby': 1, 'dm:CLE-2': 1 })
  })

  it('keeps the hub cursor and sends it back as read=<channel>~<cursor>', () => {
    const c = advanceCursor(null, { ts: '2026-09-19T05:00:00Z', msg_id: 'a', cursor: 'CUR1' })
    assert.deepEqual(c, { ts: '2026-09-19T05:00:00Z', id: 'a', hub: 'CUR1' })
    const row = cursorFromChannel({ channel: 'alerts', last_ts: '2026-09-19T07:00:00Z', last_cursor: 'CUR2' })
    assert.deepEqual(row, { ts: '2026-09-19T07:00:00Z', id: '', hub: 'CUR2' })
    assert.equal(cursorFromChannel({ channel: 'empty', last_ts: null }), null)
    assert.deepEqual(readParams({ 'ch:lobby': c, 'ch:alerts': row, 'dm:CLE-2': { ts: 'x', id: '', hub: 'NO' }, 'ch:tasks': { ts: 'y', id: '' } }),
      ['lobby~CUR1', 'alerts~CUR2'])
  })

  it('maps hub unread onto ch: keys', () => {
    assert.deepEqual(unreadFromChannels([
      { channel: 'lobby', unread: 2 }, { channel_id: 'alerts', unread: 0 }, { channel: 'tasks' },
    ]), { 'ch:lobby': 2, 'ch:alerts': 0 })
  })
})

describe('New-messages divider boundary (CLE-77804)', () => {
  const msgs = [
    { msg_id: 'a', ts: '2026-09-19T05:00:00Z' },
    { msg_id: 'b', ts: '2026-09-19T06:00:00Z' },
    { msg_id: 'c', ts: '2026-09-19T07:00:00Z' },
  ]
  it('first unread is the earliest message after the frozen boundary', () => {
    const cur = { ts: '2026-09-19T05:00:00Z', id: 'a' }
    assert.equal(firstUnreadId(msgs, cur), 'b')
    assert.equal(countUnread(msgs, cur), 2)
  })
  it('order of the array does not matter — it picks by timestamp', () => {
    const cur = { ts: '2026-09-19T06:00:00Z', id: 'b' }
    assert.equal(firstUnreadId([...msgs].reverse(), cur), 'c')
    assert.equal(countUnread([...msgs].reverse(), cur), 1)
  })
  it('nothing new once the boundary is at the newest', () => {
    const cur = { ts: '2026-09-19T07:00:00Z', id: 'c' }
    assert.equal(firstUnreadId(msgs, cur), '')
    assert.equal(countUnread(msgs, cur), 0)
  })
  it('a never-read feed (no boundary) draws no divider', () => {
    assert.equal(firstUnreadId(msgs, null), '')
    assert.equal(firstUnreadId(msgs, { ts: '', id: '' }), '')
    assert.equal(countUnread(msgs, null), 0)
  })
  it("the reader's own messages are never new (HUM-24, topic 311427c6)", () => {
    const cur = { ts: '2026-09-19T05:00:00Z', id: 'a' }
    const mixed = [
      { msg_id: 'b', ts: '2026-09-19T06:00:00Z', from: 'HUM-1@box-wui' }, // own
      { msg_id: 'c', ts: '2026-09-19T07:00:00Z', from: 'HUM-2' },         // someone else
    ]
    assert.equal(countUnread(mixed, cur, 'HUM-1'), 1)          // only c
    assert.equal(firstUnreadId(mixed, cur, 'HUM-1'), 'c')      // the divider skips own b
    assert.equal(countUnread(mixed, cur, 'HUM-1@box-wui'), 1)  // box-qualified self matches
    assert.equal(countUnread(mixed, cur, ''), 2)               // no self given: both count
  })
})

describe('per-topic unread ("2/7 >>", CLE-77804 topic 35053f95)', () => {
  it('unread = current total minus the total seen at last open', () => {
    const cur = markTopicReadAt({}, 'task-1', 5)[topicKey('task-1')]
    assert.equal(cur.count, 5)
    assert.equal(topicUnread(7, cur), 2)   // 2 new -> "2/7"
    assert.equal(topicUnread(5, cur), 0)   // just opened -> plain "5"
  })
  it('a never-opened topic (no cursor) is 0, so the card shows a plain total', () => {
    assert.equal(topicUnread(7, undefined), 0)
    assert.equal(topicUnread(7, { ts: 'x', id: '' }), 0) // a cursor with no count snapshot
  })
  it('never negative when the total dropped below the snapshot (a delete)', () => {
    const cur = markTopicReadAt({}, 'task-1', 7)[topicKey('task-1')]
    assert.equal(topicUnread(6, cur), 0)
  })
})

describe('mark read now: the wall clock is injectable', () => {
  it('markReadAt with no msg and markTopicReadAt stamp the given clock', () => {
    const now = () => new Date('2026-10-06T08:00:00Z')
    assert.deepEqual(markReadAt({}, 'ch:lobby', null, now)['ch:lobby'], { ts: '2026-10-06T08:00:00.000Z', id: '' })
    assert.equal(markTopicReadAt({}, 'task-1', 3, '', now)[topicKey('task-1')].ts, '2026-10-06T08:00:00.000Z')
  })
})

describe('read map for spool-client listChannels({ read })', () => {
  it('keeps only channel keys with a hub cursor', () => {
    assert.deepEqual(readMap({
      'ch:lobby': { ts: 'a', id: '', hub: 'C1' }, 'ch:tasks': { ts: 'b', id: '' }, 'dm:X': { ts: 'c', id: '', hub: 'C2' },
    }), { lobby: 'C1' })
  })
})

describe('read cursor from a live frame (H4)', () => {
  it('a live frame cursor on the open channel becomes the next read= param', () => {
    const frame = { msg_id: 'm1', channel: 'lobby', received_at: '2026-09-19T09:00:00.123456Z', cursor: 'cur-R' }
    const cursors = markReadAt({ 'ch:lobby': { ts: '2026-09-19T08:00:00Z', id: 'old', hub: 'cur-old' } }, 'ch:lobby', frame)
    assert.deepEqual(cursors['ch:lobby'], { ts: frame.received_at, id: 'm1', hub: 'cur-R' })
    assert.deepEqual(readParams(cursors), ['lobby~cur-R'])
  })
})

describe('CLE-77930: thread replies counted by the channel badge stay visible as new', () => {
  const B = { ts: '2026-10-02T02:00:00Z', id: 'b' }
  const rows = [
    { msg_id: 'r1', task_id: 'T1', from: 'CLE-1', received_at: '2026-10-01T10:00:00Z' },
    { msg_id: 'r2', task_id: 'T1', from: 'CLE-1', received_at: '2026-10-01T11:00:00Z' },
    { msg_id: 'r3', task_id: 'T1', from: 'CLE-1', received_at: '2026-10-02T02:05:00Z' },
    { msg_id: 'r4', task_id: 'T1', from: 'CLE-2', received_at: '2026-10-02T02:06:00Z' },
    { msg_id: 'r5', task_id: 'T1', from: 'HUM-10', received_at: '2026-10-02T02:07:00Z' },
    { msg_id: 'o2', task_id: 'T2', from: 'CLE-1', received_at: '2026-10-02T02:10:00Z' },
    { msg_id: 'c1', task_id: 'T3', parent_task_id: 'T2', from: 'CLE-3', received_at: '2026-10-02T02:11:00Z' },
  ]
  const totals = { T1: 4, T2: 1, T3: 0 }
  const totalOf = (id) => totals[id] || 0

  it('counts replies after the boundary per thread; an opener is not its own reply; own lines are listed apart', () => {
    const m = unseenRepliesSince(rows, B, 'HUM-10')
    assert.deepEqual(m.get('T1'), { unseen: 2, own: ['r5'] })
    assert.deepEqual(m.get('T2'), { unseen: 1, own: [] })
    assert.equal(m.has('T3'), false)
  })

  it('seeds a cursor at the boundary for an unopened thread, so its card reads <new>/<total>', () => {
    const next = seedTopicCursors({}, B, rows, totalOf, 'HUM-10')
    assert.deepEqual(next['t:T1'], { ts: B.ts, id: 'b', count: 2, own: ['r5'] })
    assert.equal(topicUnread(totalOf('T1'), next['t:T1']), 2)
    assert.equal(topicUnread(totalOf('T2'), next['t:T2']), 1)
  })

  it('never overwrites a thread the reader already opened, and seeds nothing with no boundary', () => {
    const had = { 't:T1': { ts: '2026-10-02T02:06:30Z', id: '', count: 3 } }
    const next = seedTopicCursors(had, B, rows, totalOf, 'HUM-10')
    assert.equal(next['t:T1'], had['t:T1'])
    const none = {}
    assert.equal(seedTopicCursors(none, null, rows, totalOf, 'HUM-10'), none)
    assert.equal(seedTopicCursors(none, { ts: '' }, rows, totalOf, 'HUM-10'), none)
  })

  it('an own reply already counted as seen is not counted again when its echo lands', () => {
    const next = seedTopicCursors({}, B, rows, totalOf, 'HUM-10')
    assert.equal(ownReplyReadAt(next, 'T1', rows[4]), next)
  })

  it('returns the same object when nothing is new', () => {
    const c = {}
    assert.equal(seedTopicCursors(c, { ts: '2026-10-03T00:00:00Z', id: '' }, rows, totalOf, 'HUM-10'), c)
  })
})

describe('SPL-2286: a t: mark with no count reads the replies after its ts, as the hub row does', () => {
  /* dev t1 #live-proof a0dbc16b: the mark {ts 10-02, id}, no count; 2 agent replies 10-08 */
  const rows = [
    { msg_id: 'root', task_id: 'T', from: 'CLE-1', received_at: '2026-10-02T19:00:00Z' },
    { msg_id: 'a1', task_id: 'T', from: 'CLE-1', received_at: '2026-10-08T10:00:00Z' },
    { msg_id: 'a2', task_id: 'T', from: 'CLE-2', received_at: '2026-10-08T11:00:00Z' },
  ]
  const mark = { ts: '2026-10-02T19:50:04Z', id: 'm0' }
  const totalOf = () => 2

  it('the card reads 2/2: the mark counts the 0 replies seen at its ts', () => {
    const next = countMarks({ 't:T': mark }, rows, totalOf, 'HUM-4')
    assert.deepEqual(next['t:T'], { ...mark, count: 0 })
    assert.equal(topicUnread(totalOf('T'), next['t:T']), 2)
  })

  it('the channel open fills it too, though a mark of its own keeps the boundary seed off', () => {
    const next = seedTopicCursors({ 't:T': mark }, { ts: '2026-10-01T00:00:00Z', id: '' }, rows, totalOf, 'HUM-4')
    assert.equal(topicUnread(2, next['t:T']), 2)
    assert.equal(next['t:T'].ts, mark.ts)
    assert.equal(topicUnread(2, seedTopicCursors({ 't:T': mark }, null, rows, totalOf, 'HUM-4')['t:T']), 2)
  })

  it('replies at or before the ts are seen; the reader\'s own after it are seen and remembered', () => {
    const at = { ts: '2026-10-08T10:30:00Z', id: '' }
    assert.equal(topicUnread(2, countMarks({ 't:T': at }, rows, totalOf, 'HUM-4')['t:T']), 1)
    const own = [...rows, { msg_id: 'h1', task_id: 'T', from: 'HUM-4', received_at: '2026-10-08T12:00:00Z' }]
    const c = countMarks({ 't:T': at }, own, () => 3, 'HUM-4')['t:T']
    assert.equal(topicUnread(3, c), 1)
    assert.deepEqual(c.own, ['h1'])
  })

  it('leaves a counted mark, and a mark of a thread this feed does not hold, as they are', () => {
    const counted = { 't:T': { ...mark, count: 1 } }
    assert.equal(countMarks(counted, rows, totalOf, 'HUM-4'), counted)
    const other = { 't:X': mark }
    assert.equal(countMarks(other, rows, totalOf, 'HUM-4'), other)
  })
})

/* SPL-2422 (owner HUM-10, t1 89010926): "the first msg in a discussin counts as
   1 for the persons who has not seen this first msg", "<new>/<total>" kept */
describe('topicCounts: the hub t: key marks the card the channel badge counts (SPL-2506)', () => {
  /* owner t1 d8fa6f9c: #spool-hub-ui showed badge 1, no topic card marked new.
     The badge is the hub ch: key, the sum of its topics' t: keys; a card read
     only the local cursor (0 for a topic never opened on this device). */
  it('a topic with no local mark but 1 unread on the hub reads 1/8, not a plain 8', () => {
    assert.deepEqual(topicCounts(7, 0, false, 1), { total: 8, unseen: 1 })
  })
  it('the larger of the two wins: the local count is never lowered by a hub key a ch: mark zeroed', () => {
    assert.deepEqual(topicCounts(7, 3, false, 1), { total: 8, unseen: 3 })
    assert.deepEqual(topicCounts(7, 2, true, 0), { total: 8, unseen: 3 })
    assert.deepEqual(topicCounts(7, 1, false, 4), { total: 8, unseen: 4 })
  })
  it('the hub count is capped at the card total, and junk reads 0', () => {
    assert.deepEqual(topicCounts(2, 0, false, 9), { total: 3, unseen: 3 })
    assert.deepEqual(topicCounts(2, 0, false, Number.NaN), { total: 3, unseen: 0 })
    assert.deepEqual(topicCounts(2, 0, false, -1), { total: 3, unseen: 0 })
  })
})

describe('openerUnseen / topicCounts: the first message counts (SPL-2422)', () => {
  const opener = { msg_id: 'o1', task_id: 'T', is_parent: 1, from: 'HUM-2', ts: '2026-10-17T10:00:00.000Z' }
  const before = { ts: '2026-10-17T09:00:00.000Z', id: '' }
  const after = { ts: '2026-10-17T11:00:00.000Z', id: '' }

  it('an unseen first message is 1 new: a fresh topic with only its opening post reads 1/1', () => {
    const fresh = openerUnseen(opener, undefined, before, 'HUM-1')
    assert.equal(fresh, true)
    assert.deepEqual(topicCounts(0, 0, fresh), { total: 1, unseen: 1 })
  })
  it('new/total counts the first message: 2 unread of 7 replies, opener unseen -> 3/8; seen -> 2/8', () => {
    assert.deepEqual(topicCounts(7, 2, true), { total: 8, unseen: 3 })
    assert.deepEqual(topicCounts(7, 2, false), { total: 8, unseen: 2 })
  })
  it('the t: mark wins over the channel boundary: opening the topic (mark after it) makes it seen', () => {
    assert.equal(openerUnseen(opener, { ...after, count: 0 }, before, 'HUM-1'), false)
    /* a mark seeded at the channel boundary (CLE-77930) keeps it new */
    assert.equal(openerUnseen(opener, { ...before, count: 0 }, after, 'HUM-1'), true)
  })
  it('seen: before the boundary, the reader\'s own, a reply row, a pending row, or no mark and no boundary', () => {
    assert.equal(openerUnseen(opener, undefined, after, 'HUM-1'), false)
    assert.equal(openerUnseen(opener, undefined, before, 'HUM-2'), false)
    assert.equal(openerUnseen({ ...opener, is_parent: 0 }, undefined, before, 'HUM-1'), false)
    assert.equal(openerUnseen({ ...opener, pending: true }, undefined, before, 'HUM-1'), false)
    assert.equal(openerUnseen(opener, undefined, null, 'HUM-1'), false)
    assert.equal(openerUnseen(null, undefined, before, 'HUM-1'), false)
  })
  it('the unread replies are capped at the replies, never below 0', () => {
    assert.deepEqual(topicCounts(3, 9, false), { total: 4, unseen: 3 })
    assert.deepEqual(topicCounts(3, -2, false), { total: 4, unseen: 0 })
  })
})
