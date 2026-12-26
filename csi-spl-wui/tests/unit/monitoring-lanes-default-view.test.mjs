// Spec 153 (SPL-7079): Monitoring -> Lanes opens preset on its first load:
// State = Live, Ended lanes = None ('0'), sorted by prio ascending, Workspace
// = current workspace, and "a default writes no parameter" holds for the
// preset; explicit ?state=all&ended=24&workspace=all still opens that.
import { describe, it } from 'node:test'
import assert from 'node:assert/strict'
import {
  LANES_MOCK_KEY,
  LANES_MOCK_OPERATOR_KEY,
  LANES_NO_FILTER,
  LANES_DEFAULT_FILTERS,
  lanesDefaultFilters,
  lanesEndedOf,
  lanesEndedQuery,
  lanesFiltersCustomized,
  laneSortShown,
  mockFleetLanes,
  fleetLanesOf,
} from '../../src/utils/monitoring-lanes.mjs'
import {
  lanesFiltersOffered,
  lanesStateFromQuery,
  lanesStateQuery,
  lanesUrlSpec,
} from '../../src/utils/monitoring-lanes-url.mjs'

describe('Lanes default preset (SPL-7079)', () => {
  it('Ended window defaults to None (0) and writes no parameter for 0', () => {
    assert.equal(lanesEndedOf({}), '0')
    assert.equal(lanesEndedOf({ ended: 'bad' }), '0')
    assert.equal(lanesEndedOf({ ended: '24' }), '24')
    assert.deepEqual(lanesEndedQuery('0', { ended: '24', lane: 'c-1@b' }), { lane: 'c-1@b' })
    assert.deepEqual(lanesEndedQuery('24', { lane: 'c-1@b' }), { lane: 'c-1@b', ended: '24' })
    const defMock = fleetLanesOf(mockFleetLanes({ getItem: (k) => (k === LANES_MOCK_OPERATOR_KEY ? '1' : k === LANES_MOCK_KEY ? 'pipeline' : null) }, new Date('2026-11-29T10:00:00Z')))
    assert.equal(defMock.lanes.filter((l) => l.state !== 'live').length, 0, 'mock default ended=0 sends no ended row')
  })

  it('default filters preset State=live and current Workspace; sort is prio ascending', () => {
    assert.equal(LANES_DEFAULT_FILTERS.state, 'live:no_window', 'SPL-9611: Live and No window')
    assert.deepEqual(lanesDefaultFilters('mock'), { ...LANES_NO_FILTER, state: 'live:no_window', workspace: 'mock' })
    const s = lanesStateFromQuery({}, 'mock')
    assert.deepEqual(s.filters, { ...LANES_NO_FILTER, state: 'live:no_window', workspace: 'mock' })
    assert.deepEqual(laneSortShown(s.sort), { col: 'priority', dir: 'asc' })
    assert.deepEqual(lanesStateQuery(s, {}, 'mock'), {}, 'a default writes no parameter')
    assert.deepEqual(lanesStateQuery(lanesStateFromQuery({ state: 'live', workspace: 'mock' }, 'mock'), {}, 'mock'), { state: 'live' }, 'SPL-9611: Live by hand is not the default')
  })

  it('explicit ?state=all and ?workspace=all read as All ("") and stay in the URL', () => {
    const s = lanesStateFromQuery({ state: 'all', workspace: 'all' }, 'mock')
    assert.equal(s.filters.state, '')
    assert.equal(s.filters.workspace, '')
    assert.deepEqual(lanesStateQuery(s, {}, 'mock'), { state: 'all', workspace: 'all' })
    assert.equal(lanesFiltersCustomized(s.filters, lanesDefaultFilters('mock')), true)
    assert.equal(lanesFiltersCustomized(lanesDefaultFilters('mock'), lanesDefaultFilters('mock')), false)
  })

  it('lanesFiltersOffered preserves defaults even when choices lack them, and resets bad values to defaults', () => {
    const def = lanesDefaultFilters('mock')
    assert.deepEqual(lanesFiltersOffered(def, { box: [], priority: [], vendor: [], state: [], workspace: [] }, 'mock'), def)
    const bad = { ...def, state: 'gone', workspace: 'w9', box: 'nope' }
    assert.deepEqual(lanesFiltersOffered(bad, { box: ['box-a'], priority: ['2'], vendor: ['claude'], state: ['live'], workspace: [{ id: 'mock', name: 'Mock' }] }, 'mock'), def)
    assert.equal(lanesUrlSpec('mock').defaultFilter.workspace, 'mock')
  })

  it('deepLink=true skips the State and Workspace preset so ?lane= keeps the bare URL and shows all lanes', () => {
    assert.deepEqual(lanesDefaultFilters('mock', true), LANES_NO_FILTER)
    assert.deepEqual(lanesUrlSpec('mock', true).defaultFilter, LANES_NO_FILTER)
    const s = lanesStateFromQuery({ lane: 'a-277@box-b' }, 'mock', true)
    assert.deepEqual(s.filters, LANES_NO_FILTER)
    assert.deepEqual(lanesStateQuery(s, { lane: 'a-277@box-b' }, 'mock', true), { lane: 'a-277@box-b' })
    assert.equal(lanesStateFromQuery({ lane: 'a-277@box-b', workspace: 'all' }, 'mock', true).filters.workspace, '')
    assert.equal(lanesFiltersCustomized(s.filters, lanesDefaultFilters('mock', true)), false)
  })
})
