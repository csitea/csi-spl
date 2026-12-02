// Spec 153 3.31 (SPL-6817; owner HUM-10, t1 e3ea5f2a, msgs 8d7bc6e7,
// be086799, 0e6807c8, 3d965dcf "Lanes is the only view"): the queue in the
// Lanes table. A queued row (no agent yet) is kept and keyed by its ask; its
// Position is the hub's n/total and sorts and filters as a column; its Prio
// is a control only where the hub opened it, else read only with its reason;
// the mock's queue mode reorders by the priorities set in it.
// RED CONTROL (base bcce387c8): fleetLanesOf drops every queued row (no
// agent_id), so C160 finds none; the position helpers do not exist.
import { describe, it } from 'node:test'
import assert from 'node:assert/strict'
import * as ml from '../../src/utils/monitoring-lanes.mjs'
import { topicsOf } from '../../src/utils/monitoring-topics.mjs'

const { LANES_MOCK_KEY, LANES_MOCK_OPERATOR_KEY, LANES_MOCK_TOPIC, fleetLanesOf, mockFleetLanes, sortLanes, filterLanes, LANES_NO_FILTER } = ml
const store = (m) => ({ getItem: (k) => (k in m ? m[k] : null) })
const QUEUE = { [LANES_MOCK_OPERATOR_KEY]: '1', [LANES_MOCK_KEY]: 'queue' }
const AT = new Date('2026-11-29T10:00:00Z')
const queued = (v) => v.lanes.filter((l) => l.state === 'queued')

describe('spec 153 3.31: the queue in the Lanes table', () => {
  it('C160: a queued row with no agent is kept, keyed by its ask, with its place and its prio fields', () => {
    const v = fleetLanesOf({ lanes: [
      { agent_id: '', ask_id: 'a1', state: 'queued', position: 2, queue_len: 5, class: 'bug', discussion: LANES_MOCK_TOPIC, priority: 2, priority_source: 'discussion', prio_set: true },
      { agent_id: '', ask_id: '', state: 'queued' },
      { agent_id: '', ask_id: 'a3', state: 'live' },
    ] })
    assert.equal(v.lanes.length, 1, 'only the queued row with an ask id')
    const [q] = v.lanes
    assert.deepEqual([q.askId, q.position, q.queueLen, q.class, q.discussion, q.prioSet, q.prioLock], ['a1', 2, 5, 'bug', LANES_MOCK_TOPIC, true, ''])
    assert.equal(ml.laneRowKey(q), 'ask:a1')
    assert.equal(ml.lanePositionText(q), '2/5')
    assert.equal(ml.lanePrioSettable(q), true)
    assert.equal(ml.lanePrioTitleKey(q), 'monitoring.lanes.prio_source_discussion')
  })

  it('C161: a read-only queued prio names its reason; an unknown reason is dropped; a live row has no position', () => {
    const v = fleetLanesOf({ lanes: [
      { ask_id: 'a1', state: 'queued', discussion: '', prio_lock: 'no_discussion', priority: 1, priority_source: 'own' },
      { ask_id: 'a2', state: 'queued', discussion: 'x', prio_lock: 'other_workspace', prio_set: false },
      { ask_id: 'a3', state: 'queued', discussion: 'x', prio_lock: 'whatever' },
      { agent_id: 'c-001', agent_box: 'b', state: 'live', position: 4, priority_source: 'owner_default' },
    ] })
    const [a, b, c, live] = v.lanes
    assert.equal(ml.lanePrioSettable(a), false)
    assert.equal(ml.lanePrioTitleKey(a), 'monitoring.lanes.prio_lock_no_discussion')
    assert.equal(ml.lanePrioTitleKey(b), 'monitoring.lanes.prio_lock_other_workspace')
    assert.equal(c.prioLock, '')
    assert.equal(ml.lanePositionText(live), '')
    assert.equal(ml.lanePrioTitleKey(live), 'monitoring.lanes.prio_owner_default')
    assert.equal(ml.laneRowKey(live), 'c-001@b')
  })

  it('C162: Position sorts (empty last) and filters as text', () => {
    const v = fleetLanesOf(mockFleetLanes(store(QUEUE), AT))
    const asc = sortLanes(v.lanes, { col: 'position', dir: 'asc' }).map((l) => ml.lanePositionText(l))
    assert.deepEqual(asc.slice(0, 3), ['1/3', '2/3', '3/3'])
    assert.ok(asc.slice(3).every((p) => p === ''), 'the live lanes after the queue')
    const desc = sortLanes(v.lanes, { col: 'position', dir: 'desc' }).map((l) => ml.lanePositionText(l))
    assert.deepEqual(desc.slice(0, 3), ['3/3', '2/3', '1/3'])
    assert.deepEqual(filterLanes(v.lanes, { ...LANES_NO_FILTER, position: '2/3' }).map((l) => l.askId), [queued(v)[1].askId])
    assert.ok(ml.LANE_COLUMNS.includes('position'))
  })

  it('C163: the mock queue reorders by the priority set on the discussion', () => {
    const before = queued(fleetLanesOf(mockFleetLanes(store(QUEUE), AT)))
    const mine = (rows) => rows.find((l) => l.discussion === LANES_MOCK_TOPIC)
    assert.deepEqual([mine(before).position, mine(before).priority, mine(before).prioritySource], [3, 3, 'default'])
    const after = queued(fleetLanesOf(mockFleetLanes(store(QUEUE), AT, { [LANES_MOCK_TOPIC]: 1 })))
    assert.deepEqual([mine(after).position, mine(after).priority, mine(after).prioritySource], [1, 1, 'discussion'])
    assert.deepEqual(after.map((l) => l.position), [1, 2, 3])
  })

  it('C160b: a paused row with no agent is kept with empty position and excluded from topic lane count', () => {
    const v = fleetLanesOf({ lanes: [
      { agent_id: '', ask_id: 'a-paused', state: 'paused', position: 0, queue_len: 0, class: 'bug',
        topic_id: LANES_MOCK_TOPIC, discussion: LANES_MOCK_TOPIC, priority: 3, priority_source: 'default', prio_set: true },
      { agent_id: '', ask_id: 'a-queued', state: 'queued', position: 1, queue_len: 1, class: 'feature', priority: 3, priority_source: 'default' },
    ] })
    assert.equal(v.lanes.length, 2, 'paused ask row with ask_id must be kept')
    const p = v.lanes.find((l) => l.state === 'paused')
    assert.ok(p)
    assert.equal(ml.laneRowKey(p), 'ask:a-paused')
    assert.equal(ml.lanePositionText(p), '')
    assert.equal(ml.lanePrioTitleKey(p), 'monitoring.lanes.prio_source_default')
    const asc = sortLanes(v.lanes, { col: 'position', dir: 'asc' }).map((l) => l.askId)
    assert.deepEqual(asc, ['a-queued', 'a-paused'])
    assert.equal(topicsOf(v).reduce((n, r) => n + r.lanes.length, 0), 0)
  })

  it('C164: Topics counts lanes only, never a queued request', () => {
    const v = fleetLanesOf(mockFleetLanes(store(QUEUE), AT))
    const lanesOnTopics = topicsOf(v).reduce((n, r) => n + r.lanes.length, 0)
    assert.equal(lanesOnTopics, v.lanes.filter((l) => l.agentId).length)
  })
})
