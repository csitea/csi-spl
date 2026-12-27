// Spec 153 3.41 row W1 (SPL-9611; owner HUM-10, t1 f11c6364, msg 73d32c18:
// "stil lthe lanes do not show the real situation on the boxes"): the words
// for a lane with no tmux window and for a window with no lane row.
import { describe, it } from 'node:test'
import assert from 'node:assert/strict'
import { readFileSync, readdirSync } from 'node:fs'
import { LANES_MOCK_KEY, LANES_MOCK_OPERATOR_KEY, filterLanes, fleetLanesOf, laneIdText, laneOpen, lanePrioSettable, laneRowKey, laneStateSettable, lanesDefaultFilters, mockFleetLanes } from '../../src/utils/monitoring-lanes.mjs'
import { lanesStateFromQuery, lanesStateQuery } from '../../src/utils/monitoring-lanes-url.mjs'

/** the default State's value (LANE_STATE_DEFAULT), written out so the red control reads a behaviour, not a missing export */
const LANE_STATE_DEFAULT = 'live:no_window'
const KEYS = ['state_no_window', 'state_no_window_hint', 'no_lane']
const store = (m) => ({ getItem: (k) => (k in m ? m[k] : null) })
const LANES = fleetLanesOf(mockFleetLanes(store({ [LANES_MOCK_OPERATOR_KEY]: '1', [LANES_MOCK_KEY]: 'windows' }), new Date('2026-12-26T10:00:00Z'))).lanes
const of = (id) => LANES.find((l) => l.agentId === id)

describe('spec 153 3.41 W1: no window, no lane', () => {
  it('C226: a no_window row keeps its state and is no open lane', () => {
    assert.equal(of('c-501').state, 'no_window')
    assert.equal(of('c-501').noLaneRow, false)
    assert.equal(laneOpen(of('c-501')), false)
    assert.deepEqual(filterLanes(LANES, { ...lanesDefaultFilters(), state: 'no_window' }).map(laneIdText), ['c-501@box-a', 'grok'])
  })

  it('C238: the default list shows Live and No window together; a state picked by hand only that state', () => {
    const ids = (f) => filterLanes(LANES, f).map((l) => l.agentId).sort()
    const def = lanesDefaultFilters()
    assert.equal(def.state, LANE_STATE_DEFAULT)
    const open = LANES.filter(laneOpen).map((l) => l.agentId)
    assert.deepEqual(ids(def), [...open, 'c-501', ''].sort(), 'the default keeps the no_window rows and every open lane')
    assert.deepEqual(ids({ ...def, state: 'live' }), [...open].sort(), 'Live by hand: no no_window row')
    assert.deepEqual(ids({ ...def, state: 'no_window' }), ['', 'c-501'])
    const noWin = LANES.filter((l) => l.state !== 'no_window')
    assert.deepEqual(filterLanes(noWin, def), filterLanes(noWin, { ...def, state: 'live' }), 'no row without a window: the list as with Live')
    assert.deepEqual(lanesStateFromQuery({}).filters.state, LANE_STATE_DEFAULT, 'the default address')
    assert.deepEqual(lanesStateQuery(lanesStateFromQuery({})), {}, 'the default writes no parameter')
    const live = lanesStateFromQuery({ state: 'live' })
    assert.equal(live.filters.state, 'live', 'an address naming a state keeps its meaning')
    assert.deepEqual(lanesStateQuery(live), { state: 'live' })
  })

  it('C227: no_lane_row is read, true only when the hub says true', () => {
    assert.deepEqual(LANES.filter((l) => l.noLaneRow).map(laneIdText), ['c-502@box-a', 'c-002@box-a', 'ad-hoc', 'grok'])
    assert.equal(fleetLanesOf({ lanes: [{ agent_id: 'c-1', no_lane_row: 'yes' }] }).lanes[0].noLaneRow, false)
  })

  it('C257: an agent with no id reads its plain name, has a key of its own and no control', () => {
    const noId = LANES.filter((l) => !l.agentId && l.brief)
    assert.deepEqual(noId.map((l) => [laneIdText(l), l.box, l.state]), [['ad-hoc', 'box-a', 'live'], ['grok', 'box-a', 'no_window']])
    assert.equal(new Set(LANES.map(laneRowKey)).size, LANES.length, 'no two rows share a key')
    for (const l of noId) assert.equal(lanePrioSettable(l) || laneStateSettable(l), false, 'shown, never paused or ended from here')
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
