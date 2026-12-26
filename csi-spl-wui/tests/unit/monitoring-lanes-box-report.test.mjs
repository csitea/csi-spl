// Spec 153 3.41 (SPL-9611; owner HUM-10, t1 f11c6364, msg 73d32c18): a box
// that stopped reporting is named once with the time of its last report, and
// its live lanes read "No report", never Live.
import { describe, it } from 'node:test'
import assert from 'node:assert/strict'
import { readFileSync, readdirSync } from 'node:fs'
import * as L from '../../src/utils/monitoring-lanes.mjs'

/* on a page without lanesPageView the hub's rows show as sent: the red control reads a behaviour, not a missing export */
const pageView = (body) => { const v = L.fleetLanesOf(body); return L.lanesPageView ? L.lanesPageView(v) : v }
const row = (agent_id, agent_box, state) => ({ agent_id, agent_box, state, discussion: 'd', prio_set: true })
const LANES = [row('c-1', 'off', 'live'), row('c-2', 'off', 'paused'), row('c-3', 'on', 'live'), row('c-4', 'unlisted', 'live'), row('c-5', 'off', 'no_window'), row('c-6', 'off', 'done')]
const BOXES = [{ box: 'off', reported_at: '2026-12-26T06:50:07Z', fresh: false }, { box: 'on', reported_at: '2026-12-26T07:09:00Z', fresh: true }]
const answer = (o) => ({ as_of: '2026-12-26T07:10:07Z', lanes: LANES, ...o })
const states = (v) => v.lanes.map((l) => l.state).join(',')
const AS_SENT = LANES.map((l) => l.state).join(',')
const ids = (v, state) => L.filterLanes(v.lanes, { ...L.lanesDefaultFilters(), state }).map((l) => l.agentId).join(',')

describe('spec 153 3.41: a box that stopped reporting', () => {
  it('C246: only the live lane of the silent box changes; the box is named once', () => {
    const v = pageView(answer({ boxes: BOXES }))
    assert.equal(states(v), 'no_report,paused,live,live,no_window,done')
    assert.deepEqual(v.silent, [{ box: 'off', reportedAt: '2026-12-26T06:50:07Z', fresh: false }])
  })

  it('C247: the default list keeps its lanes, Live drops them, its own state finds them', () => {
    const v = pageView(answer({ boxes: BOXES }))
    assert.equal(ids(v, L.LANE_STATE_DEFAULT), 'c-1,c-2,c-3,c-4,c-5')
    assert.equal(ids(v, 'live'), 'c-2,c-3,c-4')
    assert.equal(ids(v, 'no_report'), 'c-1')
    assert.equal(L.laneStateSettable(v.lanes[0]), false, 'no control that would read Live')
    assert.equal(L.lanePrioSettable(v.lanes[0]), true, 'its Prio stays a control')
  })

  it('C248: no boxes, an empty list, junk or a fresh report again: the lanes as sent, no box named', () => {
    const again = BOXES.map((b) => ({ ...b, fresh: true }))
    for (const boxes of [undefined, null, [], [null, { box: '', fresh: false }, { box: 'off', reported_at: 'x', fresh: false }], again]) {
      const v = pageView(answer({ boxes }))
      assert.equal(states(v), AS_SENT)
      assert.deepEqual(v.silent, [])
    }
  })

  it('C249: the time is UTC for every reader, with its date on another day', () => {
    const tz = process.env.TZ
    try {
      for (const z of ['UTC', 'Pacific/Auckland', 'America/Los_Angeles']) {
        process.env.TZ = z
        assert.equal(L.boxReportTime('2026-12-26T06:50:07Z', '2026-12-26T07:10:07Z'), '06:50Z')
        assert.equal(L.boxReportTime('2026-12-26T08:50:07+02:00', '2026-12-26T07:10:07Z'), '06:50Z')
        assert.equal(L.boxReportTime('2026-12-25T23:55:00Z', '2026-12-26T00:15:00Z'), '2026-12-25 23:55Z')
        assert.equal(L.boxReportTime('2026-12-25T23:55:00Z', ''), '2026-12-25 23:55Z')
      }
    } finally {
      if (tz === undefined) delete process.env.TZ
      else process.env.TZ = tz
    }
  })

  it('C250: the three texts are in all 19 locales, translated, their placeholders kept', () => {
    const dir = new URL('../../i18n/locales/', import.meta.url)
    const files = readdirSync(dir).filter((f) => f.endsWith('.json'))
    assert.equal(files.length, 19)
    const textOf = (f) => JSON.parse(readFileSync(new URL(f, dir), 'utf8')).monitoring.lanes
    const en = textOf('en.json')
    assert.equal(en.state_no_report, 'No report')
    for (const f of files) {
      const l = textOf(f)
      assert.ok(l.box_no_report.startsWith('{box}: ') && l.box_no_report.includes('{time}'), f)
      if (f !== 'en.json') for (const k of ['state_no_report', 'state_no_report_hint', 'box_no_report']) assert.ok(l[k] && l[k] !== en[k], `${f} ${k}`)
    }
  })
})
