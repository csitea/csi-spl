// SPL-8706 (owner HUM-10, t1 593d3c3c, msg 4d0cb15d: "must add all of the
// other workspaces in the drop down for the workspaces on the lanes"): the
// Lanes Workspace select offers every workspace of the viewer (the top-left
// switcher's rows, from the session claims), not only the workspaces that
// have a lane in the answer. A workspace with no lane filters to nothing.
// The viewer's list is the viewer's own memberships, so per caller it never
// names a workspace that caller is not in (route-authz-matrix, client side:
// the hub still decides which lanes are read).
import { describe, it } from 'node:test'
import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import { join, dirname } from 'node:path'
import { fileURLToPath } from 'node:url'
import { LANES_NO_FILTER, filterLanes, fleetLanesOf, laneFilterChoices } from '../../src/utils/monitoring-lanes.mjs'
import { tenantSwitchOptions } from '../../src/utils/tenant-switcher.mjs'

const WUI = join(dirname(fileURLToPath(import.meta.url)), '../..')
const lanesPage = readFileSync(join(WUI, 'src/pages/monitoring/lanes/index.vue'), 'utf8')

const LANES = fleetLanesOf({ as_of: '2026-12-20T12:00:00Z', lanes: [
  { agent_id: 'c-1', workspace: 'csitea', workspace_name: 'csitea', updated_at: '2026-12-20T11:00:00Z' },
  { agent_id: 'c-2', workspace: 'spool-hub', workspace_name: 'spool-hub', updated_at: '2026-12-20T11:00:00Z' },
] }).lanes

/* the switcher's rows of a session, as the page builds them */
const viewerOf = (tenants, active = '') => tenantSwitchOptions({ tenants, active_tenant: active }, '').options.filter((o) => o.id)
const T = (id, name) => ({ tenant_id: id, display_name: name })

describe('Lanes Workspace select: every workspace of the viewer (SPL-8706)', () => {
  it('offers a workspace of the viewer that has no lane, by name, sorted by name', () => {
    const viewer = viewerOf([T('csitea', 'csitea'), T('spool-hub', 'spool-hub'), T('demo', 'demo'), T('ws-gamma', 'Gamma')], 'csitea')
    assert.deepEqual(laneFilterChoices(LANES, viewer).workspace, [
      { id: 'csitea', name: 'csitea' }, { id: 'demo', name: 'demo' }, { id: 'ws-gamma', name: 'Gamma' }, { id: 'spool-hub', name: 'spool-hub' }])
  })
  it('lists a workspace once when the viewer and a lane name it (case ignored, the lane spelling wins)', () => {
    const viewer = [{ id: 'CSITEA', label: 'CSI Tea' }, { id: 'spool-hub', label: 'Spool hub' }]
    const ws = laneFilterChoices(LANES, viewer).workspace
    assert.deepEqual(ws.map((w) => w.id), ['csitea', 'spool-hub'])
  })
  it('a lane workspace with no name takes the viewer name', () => {
    const lanes = fleetLanesOf({ lanes: [{ agent_id: 'c-3', workspace: 'w7' }] }).lanes
    assert.deepEqual(laneFilterChoices(lanes, [{ id: 'w7', label: 'Seven' }]).workspace, [{ id: 'w7', name: 'Seven' }])
  })
  it('a workspace with no lane filters to an empty sheet', () => {
    assert.equal(filterLanes(LANES, { ...LANES_NO_FILTER, workspace: 'demo' }).length, 0)
  })
  it('no viewer list keeps the answer-only choices (the old call)', () => {
    assert.deepEqual(laneFilterChoices(LANES).workspace, [{ id: 'csitea', name: 'csitea' }, { id: 'spool-hub', name: 'spool-hub' }])
    assert.deepEqual(laneFilterChoices(LANES, null).workspace.length, 2)
    assert.deepEqual(laneFilterChoices(LANES, [null, { id: '' }, { id: 5 }]).workspace.length, 2)
  })
  /* per caller: only the caller's own memberships are added */
  const CALLERS = [
    { who: 'owner of csitea and demo', tenants: [T('csitea', 'csitea'), T('demo', 'demo')], lanes: LANES, want: ['csitea', 'demo', 'spool-hub'] },
    { who: 'member of ws-delta only, reading its own lanes', tenants: [T('ws-delta', 'ws-delta')], lanes: [], want: ['ws-delta'] },
    { who: 'member of ws-delta and ws-eps', tenants: [T('ws-delta', 'ws-delta'), T('ws-eps', 'ws-eps')], lanes: [], want: ['ws-delta', 'ws-eps'] },
    { who: 'owner of another workspace (ws-gamma) and spool-hub', tenants: [T('ws-gamma', 'ws-gamma'), T('spool-hub', 'spool-hub')], lanes: [], want: ['spool-hub', 'ws-gamma'] },
    { who: 'no session', tenants: [], lanes: [], want: [] },
  ]
  for (const c of CALLERS) {
    it(`caller: ${c.who} sees only its own workspaces (and the answer's)`, () => {
      const got = laneFilterChoices(c.lanes, viewerOf(c.tenants)).workspace.map((w) => w.id).sort()
      assert.deepEqual(got, c.want)
      for (const id of got) assert.ok(c.tenants.some((t) => t.tenant_id === id) || c.lanes.some((l) => l.workspace === id), id + ' is not this caller\'s')
    })
  }
  it('the page passes the switcher rows from the session claims (no hub call)', () => {
    assert.match(lanesPage, /tenantSwitchOptions\(session\.claims, api\.tenant\)\.options\.filter\(\(o\) => o\.id\)/)
    assert.match(lanesPage, /laneFilterChoices\(view\.value \? view\.value\.lanes : \[\], viewerWorkspaces\.value\)/)
  })
})
