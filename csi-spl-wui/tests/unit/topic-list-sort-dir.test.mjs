// SPL-9144 (owner HUM-10, t1 3228bb21, msgs 523551f5 and 2766b832): the topic
// list's sort direction. Each key has its own asc / desc; its default is
// today's order (last, messages, created desc; priority asc), and the other
// direction reverses the order inside each unread group, the edge kept.
// Red control: in utils/topic-list-order.mjs set `flip` to 1 always -> every
// "reversed" case below fails; set TOPIC_LIST_DIR_DEFAULTS.priority to 'desc'
// -> the default priority case fails.
import { describe, it } from 'node:test'
import assert from 'node:assert/strict'
import {
  TOPIC_LIST_DIR_DEFAULTS,
  TOPIC_LIST_SORTS,
  flipTopicListDir,
  parseTopicListDir,
  parseTopicListDirs,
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
  it('the unread group stays at the edge in either direction', () => {
    const list = [card('a', 9, 2, 5, 4), card('b', 8, 4, 9, 1, 2), card('c', 7, 1, 1, 2), card('d', 6, 3, 3, 5, 1)]
    assert.deepEqual(ids(topicListView(list, { sort: 'messages', unreadOf })), ['b', 'd', 'a', 'c'])
    assert.deepEqual(ids(topicListView(list, { sort: 'messages', dir: 'asc', unreadOf })), ['d', 'b', 'c', 'a'])
  })
  it('ties reverse too, so the order stays stable and total', () => {
    const list = [card('a', 9, 1, 2, 3), card('b', 8, 1, 2, 3), card('c', 7, 1, 2, 3)]
    assert.deepEqual(ids(topicListView(list, { sort: 'messages', dir: 'asc' })), ['c', 'b', 'a'])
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
