// SPL-10405: a poll form keeps its answer when its card leaves the page and
// comes back: the topic's held rows take an answer sent or received after the
// read.
import { beforeEach, describe, it } from 'node:test'
import assert from 'node:assert/strict'
import { clearPollTopics, heldTopic, noteTopicRow } from '../../src/utils/poll-topic.mjs'

const settle = () => new Promise((r) => setTimeout(r, 0))
const answer = (id, task = 't-1', ts = '2027-01-02T07:00:00Z') => ({ msg_id: id, task_id: task, from: 'HUM-1', ts, body: 'Poll: aaaaaaaa-0000\nAnswer: A — The first way' })
const ids = (h) => h.rows.value.map((r) => r.msg_id)

describe('SPL-10405 the held rows of a poll form\'s topic', () => {
  beforeEach(() => clearPollTopics())

  it('an answer after the read is there when the form is mounted again, with no new read', async () => {
    let reads = 0
    const read = async () => { reads++; return [{ msg_id: 'root' }] }
    heldTopic('t-1', read)
    await settle()
    noteTopicRow(answer('a-1'))
    assert.deepEqual(ids(heldTopic('t-1', read)), ['root', 'a-1'])
    assert.equal(reads, 1)
  })
  it('an answer that comes while the read is on its way is not lost to it', async () => {
    let land
    const h = heldTopic('t-1', () => new Promise((r) => { land = r }))
    await settle()
    noteTopicRow(answer('a-1'))
    land([{ msg_id: 'root' }])
    await settle()
    assert.deepEqual(ids(h), ['root', 'a-1'])
  })
  it('one row per message: the live copy takes the place of our own note, never the other way', async () => {
    const h = heldTopic('t-1', async () => [])
    await settle()
    for (const ts of ['', '2027-01-02T07:00:01Z', '']) noteTopicRow(answer('a-1', 't-1', ts))
    assert.deepEqual(h.rows.value.map((r) => r.ts), ['2027-01-02T07:00:01Z'])
  })
  it('control: another topic\'s answer, a plain line and a row after sign-out are not kept', async () => {
    const h = heldTopic('t-1', async () => [])
    await settle()
    noteTopicRow(answer('a-1', 't-2'))
    noteTopicRow({ msg_id: 'p', task_id: 't-1', body: 'a plain line' })
    clearPollTopics()
    noteTopicRow(answer('a-2'))
    assert.deepEqual(ids(h), [])
  })
})
