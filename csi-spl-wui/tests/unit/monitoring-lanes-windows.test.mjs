// Spec 153 3.41 row W1 (SPL-9611; owner HUM-10, t1 f11c6364, msg 73d32c18:
// "stil lthe lanes do not show the real situation on the boxes"): the words
// for a lane with no tmux window and for a window with no lane row.
import { describe, it } from 'node:test'
import assert from 'node:assert/strict'
import { readFileSync, readdirSync } from 'node:fs'
import { LANES_MOCK_KEY, LANES_MOCK_OPERATOR_KEY, filterLanes, fleetLanesOf, laneOpen, lanesDefaultFilters, mockFleetLanes } from '../../src/utils/monitoring-lanes.mjs'

const KEYS = ['state_no_window', 'state_no_window_hint', 'no_lane']
const store = (m) => ({ getItem: (k) => (k in m ? m[k] : null) })
const LANES = fleetLanesOf(mockFleetLanes(store({ [LANES_MOCK_OPERATOR_KEY]: '1', [LANES_MOCK_KEY]: 'windows' }), new Date('2026-12-26T10:00:00Z'))).lanes
const of = (id) => LANES.find((l) => l.agentId === id)

describe('spec 153 3.41 W1: no window, no lane', () => {
  it('C226: a no_window row keeps its state and is no open lane', () => {
    assert.equal(of('c-501').state, 'no_window')
    assert.equal(of('c-501').noLaneRow, false)
    assert.equal(laneOpen(of('c-501')), false)
    assert.deepEqual(filterLanes(LANES, { ...lanesDefaultFilters(), state: 'no_window' }).map((l) => l.agentId), ['c-501'])
  })

  it('C227: no_lane_row is read, true only when the hub says true', () => {
    assert.deepEqual(LANES.filter((l) => l.noLaneRow).map((l) => l.agentId), ['c-502', 'c-002'])
    assert.equal(fleetLanesOf({ lanes: [{ agent_id: 'c-1', no_lane_row: 'yes' }] }).lanes[0].noLaneRow, false)
  })

  it('C228: the three texts are in all 19 locales, translated', () => {
    const dir = new URL('../../i18n/locales/', import.meta.url)
    const textOf = (f) => KEYS.map((k) => JSON.parse(readFileSync(new URL(f, dir), 'utf8')).monitoring.lanes[k])
    const files = readdirSync(dir).filter((f) => f.endsWith('.json'))
    assert.equal(files.length, 19)
    const en = textOf('en.json')
    assert.deepEqual(en, ['No window', 'This agent has no open window on its box.', 'No lane'])
    for (const f of files.filter((x) => x !== 'en.json')) {
      textOf(f).forEach((v, i) => assert.ok(typeof v === 'string' && v && v !== en[i], `${f} ${KEYS[i]}: ${v}`))
    }
  })
})
