// Spec 153 3.34 (SPL-6994; owner HUM-10, t1 202514b9, msgs c25f5951 "also
// the live rows in the lanes must have setable priority" and 9053d274 "and
// the chaning of a topic's priority should be reflected to it's lanes as
// well"; t1 b9e4d0f4, msg 72f12378 "it should be also sorted by default by
// prio as follows"): a live row's Prio is a control where the hub opened it,
// never on a role seat or a lane with no topic; after a set the note names
// the issue that keeps the lane higher; no sort in the URL is Prio
// ascending, the hub's order within a prio.
// RED CONTROL (base 7e8877c50): lanePrioSettable is false on every live row
// (C191 fails), lanePrioHeld and nextLaneSort do not exist, and no sort
// keeps the hub's order (C193 reads c-10 first).
import { describe, it } from 'node:test'
import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import { join, dirname } from 'node:path'
import { fileURLToPath } from 'node:url'
import * as ml from '../../src/utils/monitoring-lanes.mjs'

const { LANES_MOCK_KEY, LANES_MOCK_OPERATOR_KEY, LANES_MOCK_TOPIC, fleetLanesOf, mockFleetLanes, sortLanes } = ml
const WUI = join(dirname(fileURLToPath(import.meta.url)), '../..')
const store = (m) => ({ getItem: (k) => (k in m ? m[k] : null) })
const LIVE = { [LANES_MOCK_OPERATOR_KEY]: '1', [LANES_MOCK_KEY]: 'liveprio' }
const AT = new Date('2026-12-01T10:00:00Z')
const ids = (lanes) => lanes.map((l) => l.agentId || l.askId).join(',')
const row = (v, id) => v.lanes.find((l) => l.agentId === id)

describe('spec 153 3.34: a live row\'s Prio is a control', () => {
  it('C191: lanePrioSettable for a live, a queued, a role seat and a no-topic row', () => {
    const v = fleetLanesOf({ lanes: [
      { agent_id: 'c-1', state: 'live', discussion: 't1', prio_set: true, priority: 3 },
      { agent_id: '', ask_id: 'a1', state: 'queued', discussion: 't1', prio_set: true, priority: 3 },
      { agent_id: 'c-002', state: 'live', role_seat: true, discussion: 't1', prio_set: true, priority: 1 },
      { agent_id: 'c-4', state: 'live', discussion: '', prio_lock: 'no_discussion', priority: 3 },
      { agent_id: 'c-5', state: 'live', discussion: 't1', prio_lock: 'not_allowed', priority: 3 },
      { agent_id: 'c-6', state: 'done', discussion: 't1', prio_set: true, priority: 3 },
    ] }).lanes
    assert.deepEqual(v.map((l) => ml.lanePrioSettable(l)), [true, true, false, false, false, false])
  })

  it('C191: a read-only live prio says why in its title; a settable one has none', () => {
    const v = fleetLanesOf({ lanes: [
      { agent_id: 'c-002', role_seat: true, priority: 1, priority_source: 'role', prio_lock: 'role_seat' },
      { agent_id: 'c-4', priority: 3, priority_source: 'owner_default', prio_lock: 'no_discussion' },
      { agent_id: 'c-5', discussion: 't', priority: 3, priority_source: 'issue', prio_lock: 'other_workspace' },
      { agent_id: 'c-6', discussion: 't', priority: 3, priority_source: 'issue', prio_lock: 'not_allowed' },
      { agent_id: 'c-7', discussion: 't', priority: 2, priority_source: 'issue', prio_set: true },
    ] }).lanes
    assert.deepEqual(v.map((l) => ml.lanePrioTitleKey(l)), ['monitoring.lanes.prio_lock_role_seat', 'monitoring.lanes.prio_live_lock_no_discussion',
      'monitoring.lanes.prio_lock_other_workspace', 'monitoring.lanes.prio_lock_not_allowed', null])
  })

  it('C192: after a set, the note names the issue that keeps the lane higher', () => {
    const lane = { priority: 1, issues: [{ key: 'SPL-6994', status: 'wip', priority: 2 }, { key: 'SPL-4421', status: 'eval', priority: 1 }] }
    assert.deepEqual(ml.lanePrioHeld(lane, 2), { prio: 1, key: 'SPL-4421' })
    assert.equal(ml.lanePrioHeld({ ...lane, priority: 2 }, 2), null, 'at the value set: no note')
    assert.equal(ml.lanePrioHeld(undefined, 2), null, 'the row is gone: no note')
    assert.deepEqual(ml.lanePrioHeld({ priority: 3, issues: [] }, 1), { prio: 3, key: '' }, 'no issue carries it: the note says none follows the topic')
  })

  it('C192: the mock liveprio mode follows a set to its lanes as the hub does', () => {
    const before = fleetLanesOf(mockFleetLanes(store(LIVE), AT))
    assert.deepEqual(['c-492', 'c-493', 'c-001', 'm-039'].map((a) => ml.lanePrioSettable(row(before, a))), [true, true, false, false])
    assert.equal(row(before, 'c-492').discussion, LANES_MOCK_TOPIC)
    const after = fleetLanesOf(mockFleetLanes(store(LIVE), AT, { [LANES_MOCK_TOPIC]: 2 }))
    assert.equal(row(after, 'c-492').priority, 2)
    assert.deepEqual(ml.lanePrioHeld(row(after, 'c-492'), 2), null)
    assert.deepEqual(ml.lanePrioHeld(row(after, 'c-493'), 2), { prio: 1, key: 'SPL-4421' })
  })

  it('every new key is in every locale', () => {
    const keys = ['prio_lock_role_seat', 'prio_live_lock_no_discussion', 'prio_held', 'prio_held_none']
    const en = JSON.parse(readFileSync(join(WUI, 'i18n/locales/en.json'), 'utf8')).monitoring.lanes
    for (const k of keys) assert.ok(en[k], k)
    assert.match(en.prio_held, /\{key\}/)
  })
})

describe('spec 153 3.34: no sort is Prio ascending', () => {
  it('C193: no sort equals ?sort=priority&dir=asc, ties in the hub order, no prio last', () => {
    const v = fleetLanesOf({ lanes: [{ agent_id: 'c-1', priority: 3 }, { agent_id: 'c-2' }, { agent_id: 'c-3', priority: 1 },
      { agent_id: 'c-4', priority: 3 }, { agent_id: 'c-5', priority: 1 }] }).lanes
    assert.equal(ids(sortLanes(v, { col: '', dir: '' })), 'c-3,c-5,c-1,c-4,c-2')
    assert.equal(ids(sortLanes(v, { col: '', dir: '' })), ids(sortLanes(v, { col: 'priority', dir: 'asc' })))
    assert.equal(ids(sortLanes(v, { col: 'agent', dir: 'desc' })), 'c-5,c-4,c-3,c-2,c-1', 'a URL that names a sort wins')
  })

  it('C193: the mock liveprio mode with no sort shows the prio-1 rows first', () => {
    const v = fleetLanesOf(mockFleetLanes(store(LIVE), AT))
    assert.equal(ids(sortLanes(v.lanes, { col: '', dir: '' })), 'c-493,c-001,c-492,m-039')
  })

  it('C193: the cycle starts from the sort shown and returns to the default', () => {
    const none = { col: '', dir: '' }
    let s = ml.nextLaneSort('priority', none)
    assert.deepEqual(s, { col: 'priority', dir: 'desc' }, 'Prio already shows ▲: the first click is ▼')
    assert.deepEqual(ml.nextLaneSort('priority', s), none, 'then back to the default')
    s = ml.nextLaneSort('agent', none)
    assert.deepEqual(s, { col: 'agent', dir: 'asc' })
    s = ml.nextLaneSort('agent', s)
    assert.deepEqual(s, { col: 'agent', dir: 'desc' })
    assert.deepEqual(ml.nextLaneSort('agent', s), none)
    assert.deepEqual(ml.laneSortShown(none), { col: 'priority', dir: 'asc' })
    assert.deepEqual(ml.laneSortShown({ col: 'agent', dir: 'asc' }), { col: 'agent', dir: 'asc' })
  })

  it('C193: the phone bar names the default in words: Prio, 1-9', () => {
    assert.deepEqual({ ...ml.LANES_DEFAULT_SORT }, { colKey: 'issues.field_priority', dirKey: 'issues_mobile.dir_num_asc' })
  })
})
