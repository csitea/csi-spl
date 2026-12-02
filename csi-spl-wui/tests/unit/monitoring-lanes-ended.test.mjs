// Spec 153 3.32 (SPL-6827; owner HUM-10, t1 e3ea5f2a, msg 97314c6b: "...
// get done and result into features"): a lane that ended within the window
// is a Lanes row at feature, done or ended, its landed commit and release
// each a column that sorts and filters and links its release notes; the
// window is ?ended=<hours>, 24 by default and then not written.
// RED CONTROL (base a9111a9a7): fleetLanesOf keeps no landed_sha or
// release, the columns and the window helpers do not exist.
import { describe, it } from 'node:test'
import assert from 'node:assert/strict'
import * as ml from '../../src/utils/monitoring-lanes.mjs'

const { LANES_MOCK_KEY, LANES_MOCK_OPERATOR_KEY, fleetLanesOf, mockFleetLanes, sortLanes, filterLanes, LANES_NO_FILTER } = ml
const store = (m) => ({ getItem: (k) => (k in m ? m[k] : null) })
const PIPE = { [LANES_MOCK_OPERATOR_KEY]: '1', [LANES_MOCK_KEY]: 'pipeline' }
const AT = new Date('2026-11-29T10:00:00Z')
const SHA = 'a743bb4fbd2d4f37b398d8cd4d122e6e90bf1552'
const states = (v) => v.lanes.map((l) => l.agentId + ' ' + l.state)

describe('spec 153 3.32: done and feature in the Lanes table', () => {
  it('C174: an ended row keeps its landed commit and release; a bad sha is dropped', () => {
    const v = fleetLanesOf({ lanes: [
      { agent_id: 'c-1', state: 'feature', landed_sha: SHA, release: 'v5.0.2-c4' },
      { agent_id: 'c-2', state: 'done', landed_sha: 'abc123' },
      { agent_id: 'c-3', state: 'ended' },
    ] })
    assert.deepEqual(v.lanes.map((l) => [l.state, l.landedSha, l.release]), [['feature', SHA, 'v5.0.2-c4'], ['done', '', ''], ['ended', '', '']])
    assert.equal(ml.laneLandedPath(v.lanes[0]), '/releases/' + SHA)
    assert.equal(ml.laneReleasePath(v.lanes[0]), '/releases/v5.0.2-c4')
    assert.equal(ml.laneLandedPath(v.lanes[2]), '')
    assert.equal(ml.laneReleasePath(v.lanes[2]), '')
  })

  it('C175: Landed and Release are columns after Origin, before Updated', () => {
    const cols = ml.LANE_COLUMNS
    assert.deepEqual(cols.slice(cols.indexOf('origin'), cols.indexOf('updated') + 1), ['origin', 'landed', 'release', 'updated'])
  })

  it('C176: the mock pipeline at 24 h has a feature and a done row after the live ones; 72 h adds the ended one; 0 none', () => {
    const at = (h) => fleetLanesOf(mockFleetLanes(store(PIPE), AT, {}, h))
    assert.deepEqual(states(at('24')).slice(-2), ['c-622 feature', 'c-401 done'])
    assert.deepEqual(states(at('72')).slice(-3), ['c-622 feature', 'c-401 done', 'c-390 ended'])
    assert.equal(at('0').lanes.filter((l) => l.state !== 'live').length, 0)
    assert.equal(at(undefined).lanes.length, at('0').lanes.length, 'the default is None (0 h)')
  })

  it('C177: Landed and Release sort (an empty cell last both ways) and filter as text; State filters done', () => {
    const v = fleetLanesOf(mockFleetLanes(store(PIPE), AT, {}, '72'))
    const asc = sortLanes(v.lanes, { col: 'release', dir: 'asc' }).map((l) => l.agentId)
    const desc = sortLanes(v.lanes, { col: 'release', dir: 'desc' }).map((l) => l.agentId)
    assert.equal(asc[0], 'c-622')
    assert.equal(desc[0], 'c-622')
    const landed = sortLanes(v.lanes, { col: 'landed', dir: 'asc' }).map((l) => l.agentId)
    assert.deepEqual(landed.slice(0, 2), ['c-622', 'c-401'], 'a743.. before b0b1..; rows with none last')
    assert.deepEqual(filterLanes(v.lanes, { ...LANES_NO_FILTER, landed: 'a743bb4f' }).map((l) => l.agentId), ['c-622'])
    assert.deepEqual(filterLanes(v.lanes, { ...LANES_NO_FILTER, release: 'v5.0.2' }).map((l) => l.agentId), ['c-622'])
    assert.deepEqual(filterLanes(v.lanes, { ...LANES_NO_FILTER, state: 'done' }).map((l) => l.agentId), ['c-401'])
  })

  it('C178: the window in the address: read, written only when not the default, other parameters kept', () => {
    assert.equal(ml.lanesEndedOf({}), '0')
    assert.equal(ml.lanesEndedOf({ ended: '72' }), '72')
    assert.equal(ml.lanesEndedOf({ ended: ['0', '24'] }), '0')
    assert.equal(ml.lanesEndedOf({ ended: '5' }), '0', 'a value not offered reads as the default')
    assert.deepEqual(ml.lanesEndedQuery('72', { lane: 'c-1@b', ended: '0' }), { lane: 'c-1@b', ended: '72' })
    assert.deepEqual(ml.lanesEndedQuery('0', { ended: '72', sort: 'release' }), { sort: 'release' })
    assert.deepEqual(ml.lanesEndedQuery('24', { sort: 'release' }), { sort: 'release', ended: '24' })
    assert.deepEqual(ml.lanesEndedQuery('9', { ended: '72' }), {})
  })

  it('C179: readLanes passes the window to the fleet route only', async () => {
    const calls = []
    const api = { getFleetLanes: async (own, ended) => { calls.push([own, ended]); return {} } }
    await ml.readLanes(api, { own: false, operatorVisible: true }, '72')
    await ml.readLanes(api, { own: true, operatorVisible: false }, '72')
    assert.deepEqual(calls, [[false, '72'], [true, undefined]])
  })
})
