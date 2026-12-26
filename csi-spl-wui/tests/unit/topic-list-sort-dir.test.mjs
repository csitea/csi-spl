// SPL-9144 (owner HUM-10, t1 3228bb21, msgs 523551f5 and 2766b832): the topic
// list's sort direction. Each key has its own asc / desc; its default is
// today's order (last, messages, created desc; priority asc), and the other
// direction reverses the order.
// SPL-9666 (owner HUM-10, t1 8359ccff, msgs 7040e142, 7bdd8636, 0209f025):
// the direction is literal on the drawn rows, no unread group; a key nobody
// chose starts from the person's Message order, a chosen one overrides it.
// Changed on purpose: "the unread group stays at the edge" (now: unread moves
// nothing) and "ties reverse too" (now: one priority / count keeps the last
// updated on top; only under Last update the tie-break turns).
// Red control: in utils/topic-list-order.mjs set `flip` to 1 always -> every
// "reversed" case below fails; set TOPIC_LIST_DIR_DEFAULTS.priority to 'desc'
// -> the default priority case fails; make topicListStartDir ignore
// newestLast -> the start direction cases fail.
import { describe, it } from 'node:test'
import assert from 'node:assert/strict'
import {
  TOPIC_LIST_DIR_DEFAULTS,
  TOPIC_LIST_SORTS,
  flipTopicListDir,
  parseTopicListDir,
  parseTopicListChosen,
  parseTopicListDirs,
  topicListDirs,
  topicListStartDir,
  topicListView,
} from '../../src/utils/topic-list-order.mjs'

/* a topic card: task id, last update, created, total count, priority, unread */
function card(task, lastH, createdH, count, priority, unread = 0) {
  const at = (h) => `2026-10-29T${String(h).padStart(2, '0')}:00:00Z`
  return { msg_id: `m-${task}`, task_id: task, ts: at(createdH), last_ts: at(lastH), count, priority, unread }
}
const ids = (rows) => rows.map((r) => r.task_id)
const unreadOf = (r) => r.unread
/* each key orders these four cards differently, with no ties */
const rows = () => [card('a', 9, 2, 5, 4), card('b', 8, 4, 9, 1), card('c', 7, 1, 1, 2), card('d', 6, 3, 3, 5)]
const DEFAULT_ORDER = {
  last: ['a', 'b', 'c', 'd'],
  messages: ['b', 'a', 'd', 'c'],
  priority: ['b', 'c', 'a', 'd'],
  created: ['b', 'd', 'a', 'c'],
}

describe('SPL-9144 direction defaults are today\'s order', () => {
  it('last, messages and created are desc, priority is asc', () => {
    assert.deepEqual({ ...TOPIC_LIST_DIR_DEFAULTS }, { last: 'desc', messages: 'desc', priority: 'asc', created: 'desc' })
  })
  for (const key of TOPIC_LIST_SORTS) {
    it(`${key}: no dir and its default dir give the same order`, () => {
      assert.deepEqual(ids(topicListView(rows(), { sort: key })), DEFAULT_ORDER[key])
      assert.deepEqual(ids(topicListView(rows(), { sort: key, dir: TOPIC_LIST_DIR_DEFAULTS[key] })), DEFAULT_ORDER[key])
    })
  }
})

describe('SPL-9144 the other direction reverses each key', () => {
  for (const key of TOPIC_LIST_SORTS) {
    it(`${key}: ${flipTopicListDir(TOPIC_LIST_DIR_DEFAULTS[key])} is the reverse`, () => {
      const dir = flipTopicListDir(TOPIC_LIST_DIR_DEFAULTS[key])
      assert.deepEqual(ids(topicListView(rows(), { sort: key, dir })), DEFAULT_ORDER[key].slice().reverse())
    })
  }
  it('asc / desc by value: messages asc = fewest first, priority desc = 5 first', () => {
    assert.deepEqual(ids(topicListView(rows(), { sort: 'messages', dir: 'asc' })), ['c', 'd', 'a', 'b'])
    assert.deepEqual(ids(topicListView(rows(), { sort: 'priority', dir: 'desc' })), ['d', 'a', 'c', 'b'])
  })
  it('SPL-9666: unread moves no card in either direction', () => {
    const list = [card('a', 9, 2, 5, 4), card('b', 8, 4, 9, 1, 2), card('c', 7, 1, 1, 2), card('d', 6, 3, 3, 5, 1)]
    assert.deepEqual(ids(topicListView(list, { sort: 'messages', unreadOf })), ['b', 'a', 'd', 'c'])
    assert.deepEqual(ids(topicListView(list, { sort: 'messages', dir: 'asc', unreadOf })), ['c', 'd', 'a', 'b'])
  })
  it('SPL-9666: equal keys keep the last updated on top in both directions; under Last update the tie-break turns', () => {
    const list = [card('a', 9, 1, 2, 3), card('b', 8, 1, 2, 3), card('c', 7, 1, 2, 3)]
    assert.deepEqual(ids(topicListView(list, { sort: 'messages', dir: 'asc' })), ['a', 'b', 'c'])
    assert.deepEqual(ids(topicListView(list, { sort: 'priority', dir: 'desc' })), ['a', 'b', 'c'])
    assert.deepEqual(ids(topicListView(list, { sort: 'last', dir: 'asc' })), ['c', 'b', 'a'])
  })
})

describe('SPL-9144 parsing the stored direction', () => {
  it('a bad or missing value is the key\'s default', () => {
    assert.equal(parseTopicListDir('priority', 'bogus'), 'asc')
    assert.equal(parseTopicListDir('last', undefined), 'desc')
    assert.equal(parseTopicListDir('bogus', null), 'desc', 'an unknown key reads as last')
    assert.equal(parseTopicListDir('last', 'asc'), 'asc')
  })
  it('parseTopicListDirs fills every key', () => {
    assert.deepEqual(parseTopicListDirs(null), { ...TOPIC_LIST_DIR_DEFAULTS })
    assert.deepEqual(parseTopicListDirs('junk'), { ...TOPIC_LIST_DIR_DEFAULTS })
    assert.deepEqual(parseTopicListDirs({ messages: 'asc', priority: 'x' }), { last: 'desc', messages: 'asc', priority: 'asc', created: 'desc' })
  })
  it('flip toggles', () => {
    assert.equal(flipTopicListDir('asc'), 'desc')
    assert.equal(flipTopicListDir('desc'), 'asc')
  })
})

describe('SPL-9666 the start direction and the chosen one', () => {
  it('nobody chose: newest first starts each key at its default, newest last at the other direction', () => {
    for (const key of TOPIC_LIST_SORTS) {
      assert.equal(topicListStartDir(key, false), TOPIC_LIST_DIR_DEFAULTS[key], key)
      assert.equal(topicListStartDir(key, true), flipTopicListDir(TOPIC_LIST_DIR_DEFAULTS[key]), key)
    }
    assert.equal(topicListStartDir('priority', true), 'desc', 'newest last: 5 on top, 1 at the bottom edge, as drawn before')
  })
  it('newest last, nobody chose: the drawn order is the newest-first order turned (as before SPL-9666)', () => {
    for (const key of TOPIC_LIST_SORTS) {
      assert.deepEqual(ids(topicListView(rows(), { sort: key, dir: topicListStartDir(key, true) })), DEFAULT_ORDER[key].slice().reverse(), key)
    }
  })
  it('only the chosen keys are kept; a bad value or key is dropped', () => {
    assert.deepEqual(parseTopicListChosen(null), {})
    assert.deepEqual(parseTopicListChosen('junk'), {})
    assert.deepEqual(parseTopicListChosen({ priority: 'asc', messages: 'x', bogus: 'desc' }), { priority: 'asc' })
  })
  it('a chosen direction overrides the Message order; the others follow it (owner msg 0209f025)', () => {
    assert.deepEqual(topicListDirs({ priority: 'asc' }, true), { last: 'asc', messages: 'asc', priority: 'asc', created: 'asc' })
    assert.deepEqual(topicListDirs({ priority: 'asc' }, false), { last: 'desc', messages: 'desc', priority: 'asc', created: 'desc' })
    assert.deepEqual(topicListDirs({ last: 'desc' }, true).last, 'desc', 'last update desc under newest last: the last updated at the top')
    assert.deepEqual(topicListDirs(null, true), { last: 'asc', messages: 'asc', priority: 'desc', created: 'asc' })
  })
})
