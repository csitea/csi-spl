// Spec 179 3.4 (SPL-7196; owner HUM-10, t1 8ed88c16: "the status should be
// paused / on-hold", "available to be changed from the status ... queued
// and paused are different statuses"; poll f2c4a1ff = A): a lane of a
// paused discussion reads paused; an open lane (live or paused) of a
// discussion the hub opened to the reader has a State control; the preset
// State = live keeps the paused lanes in view; the confirm counts the open
// lanes of the discussion; the mock marks the rows of a paused topic.
// RED CONTROL (base: this lane's parent commit): laneOpen,
// laneStateSettable and laneDiscussionLanes do not exist (C401..C403 throw),
// the live filter drops c-2 (C404) and the mock reads c-492 live (C405).
import { describe, it } from 'node:test'
import assert from 'node:assert/strict'
import * as ml from '../../src/utils/monitoring-lanes.mjs'

const { LANES_MOCK_KEY, LANES_MOCK_OPERATOR_KEY, LANES_MOCK_TOPIC, fleetLanesOf, mockFleetLanes, filterLanes, lanesDefaultFilters } = ml
const store = (m) => ({ getItem: (k) => (k in m ? m[k] : null) })
const AT = new Date('2026-12-03T18:00:00Z')
const LANES = fleetLanesOf({ lanes: [
  { agent_id: 'c-1', state: 'live', discussion: 't1', prio_set: true },
  { agent_id: 'c-2', state: 'paused', discussion: 't1', prio_set: true },
  { agent_id: 'c-3', state: 'paused', discussion: 't1', prio_lock: 'not_allowed' },
  { agent_id: 'c-002', state: 'paused', role_seat: true, discussion: 't1', prio_set: true },
  { agent_id: '', ask_id: 'a1', state: 'queued', discussion: 't1', prio_set: true },
  { agent_id: 'c-6', state: 'done', discussion: 't1', prio_set: true },
  { agent_id: 'c-7', state: 'live', discussion: 't2', prio_set: true },
] }).lanes

describe('spec 179 3.4: the paused lane state', () => {
  it('C401: laneOpen is live or paused, never queued or done', () => {
    assert.deepEqual(LANES.map((l) => ml.laneOpen(l)), [true, true, true, true, false, false, true])
  })

  it('C402: the State control: an open lane the hub opened to the reader, never a role seat', () => {
    assert.deepEqual(LANES.map((l) => ml.laneStateSettable(l)), [true, true, false, false, false, false, true])
    assert.deepEqual([...ml.LANE_SET_STATES], ['live', 'paused'])
  })

  it('C403: the confirm counts the open lanes of the discussion', () => {
    assert.equal(ml.laneDiscussionLanes(LANES, 't1'), 4)
    assert.equal(ml.laneDiscussionLanes(LANES, 't2'), 1)
    assert.equal(ml.laneDiscussionLanes(LANES, ''), 0)
  })

  it('C404: the preset State = live keeps the paused lanes; paused keeps only those', () => {
    const live = filterLanes(LANES, lanesDefaultFilters()).map((l) => l.agentId)
    assert.deepEqual(live, ['c-1', 'c-2', 'c-3', 'c-002', 'c-7'])
    const paused = filterLanes(LANES, { ...lanesDefaultFilters(), state: 'paused' }).map((l) => l.agentId)
    assert.deepEqual(paused, ['c-2', 'c-3', 'c-002'])
    assert.ok(ml.laneFilterChoices(LANES).state.includes('paused'))
  })

  it('C405: the mock marks the open rows of a paused topic paused, the others stay', () => {
    const s = store({ [LANES_MOCK_OPERATOR_KEY]: '1', [LANES_MOCK_KEY]: 'liveprio' })
    const st = (v) => Object.fromEntries(v.lanes.map((l) => [l.agent_id, l.state]))
    assert.deepEqual(st(mockFleetLanes(s, AT, {}, undefined, {})), { 'c-492': 'live', 'c-493': 'live', 'c-001': 'live', 'm-039': 'live' })
    const p = st(mockFleetLanes(s, AT, {}, undefined, { [LANES_MOCK_TOPIC]: { paused_by: 'HUM-1' } }))
    assert.deepEqual(p, { 'c-492': 'paused', 'c-493': 'paused', 'c-001': 'live', 'm-039': 'live' })
  })
})
