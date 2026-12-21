// Spec 153 3.8, case C214 (SPL-8006; owner HUM-10, t1 aab86a9a, msg
// cb7082d5: "the queue must also show all of the linked objects the same way
// the live lanes do it"): a queued row keeps every linked object the hub
// sends, as a live row does: its topic (a link), its issue, its brief slug
// in the id column (it has no agent yet), and that id sorts and filters.
// RED CONTROL (master 708c98d11): fleetLanesOf drops `brief` and
// laneIdText does not exist.
import { describe, it } from 'node:test'
import assert from 'node:assert/strict'
import * as ml from '../../src/utils/monitoring-lanes.mjs'

const TOPIC = '0b9f2c4e-1d2a-4c3b-8e5f-6a7b8c9d0e1f'
const queued = {
  ask_id: 'a1', state: 'queued', brief: 'c003-spec206-r08', scope: 'QUEUE spec 206 row R08', topic_id: TOPIC,
  topic_title: 'Spec 206', workspace: 't1', workspace_name: 'Operator', discussion: TOPIC, position: 1, queue_len: 2,
  issues: [{ key: 'SPL-12', status: 'wip' }],
}
const live = { agent_id: 'c-096', agent_box: 'deb', state: 'live', scope: 'live lane', topic_id: TOPIC, topic_title: 'Spec 206', workspace: 't1', issues: [] }

describe('spec 153 3.8 (SPL-8006): a queued row shows its linked objects', () => {
  it('C214: brief, topic, issue and scope survive fleetLanesOf; the id cell names the brief', () => {
    const v = ml.fleetLanesOf({ lanes: [live, queued, { ask_id: 'a2', state: 'queued' }] })
    const [l, q, bare] = v.lanes
    assert.deepEqual([q.brief, q.scope, q.topicId, q.topicTitle], ['c003-spec206-r08', 'QUEUE spec 206 row R08', TOPIC, 'Spec 206'])
    assert.deepEqual(q.issues.map((i) => i.key), ['SPL-12'])
    assert.deepEqual(ml.laneTopicRef(q, 't1'), { kind: 'topic', workspace_id: 't1', ref: TOPIC })
    assert.deepEqual(ml.laneIssueRef(q.issues[0], q, 't1'), { kind: 'issue', workspace_id: 't1', ref: 'SPL-12' })
    assert.equal(ml.laneIdText(q), 'c003-spec206-r08')
    assert.equal(ml.laneIdText(l), 'c-096@deb', 'a live row keeps its agent')
    assert.equal(ml.laneIdText(bare), '', 'no brief: the cell stays a dash')
    assert.equal(ml.laneName(q), '', 'the agent name (selection, console) stays empty for a queued row')
  })

  it('C214: the id column sorts and filters a queued row by its brief', () => {
    const v = ml.fleetLanesOf({ lanes: [live, queued] })
    const asc = ml.sortLanes(v.lanes, { col: 'agent', dir: 'asc' }).map(ml.laneIdText)
    assert.deepEqual(asc, ['c-096@deb', 'c003-spec206-r08'])
    const hit = ml.filterLanes(v.lanes, { ...ml.LANES_NO_FILTER, agent: 'spec206' })
    assert.deepEqual(hit.map((x) => x.askId), ['a1'])
  })
})
