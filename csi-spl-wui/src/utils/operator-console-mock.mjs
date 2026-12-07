/**
 * The operator console's mock hub (spec 074 T008, spec 158 V2): the mock
 * client's GET/POST/PATCH/DELETE /v1/operator/workspaces and the readiness
 * read, with their seed rows and the two mock-only storage keys. Only
 * spool-client-lazy.mjs (not on the first screen) and the tests import it, so
 * none of it ships in the first-screen bundle (perf round 25 row 02).
 */

import { storageGetJson } from './prefs.mjs'
import { OPERATOR_MOCK_KEY, OPERATOR_WS_ID_RE, browserStore, opError } from './operator-console.mjs'

/** The mock's workspace rows, kept across reloads. */
export const OPERATOR_MOCK_STORE_KEY = 'spool.mock.operator_workspaces'

/** The mock's seed: its own (operator) workspace and one of each status. */
export function operatorMockSeed() {
  const at = '2026-10-01T09:00:00Z'
  return [
    { id: 't1', display_name: 'Operator', billing_status: 'internal', plan_id: '', created_at: at, suspended_at: null, archived_at: null, operator: true },
    { id: 'acme', display_name: 'Acme', billing_status: 'active', plan_id: '', created_at: at, suspended_at: null, archived_at: null, operator: false },
    { id: 'beta', display_name: 'Beta Labs', billing_status: 'grace', plan_id: '', created_at: at, suspended_at: '2026-10-02T09:00:00Z', archived_at: null, operator: false },
    { id: 'gamma', display_name: 'Gamma', billing_status: 'unpaid', plan_id: '', created_at: at, suspended_at: '2026-10-03T09:00:00Z', archived_at: '2026-10-03T09:00:00Z', operator: false },
  ]
}

function mockGate(store) {
  let on = ''
  try { on = store ? store.getItem(OPERATOR_MOCK_KEY) || '' : '' } catch { on = '' }
  if (on !== '1') throw opError(403, 'forbidden', 'only an admin of the operator workspace manages workspaces', 'operator.workspaces')
}

/** The mock's rows; unset, unreadable or junk reseeds. */
function mockRead(store) {
  /* keep the "no store" guard: storageGetJson would fall back to localStorage */
  const rows = store && typeof store.getItem === 'function' ? storageGetJson(OPERATOR_MOCK_STORE_KEY, null, store) : null
  return Array.isArray(rows) ? rows : operatorMockSeed()
}

function mockWrite(store, rows) {
  try { if (store) store.setItem(OPERATOR_MOCK_STORE_KEY, JSON.stringify(rows)) } catch { /* quota */ }
}

/** The mock's GET /v1/operator/workspaces. */
export function mockOperatorList(store = browserStore()) {
  mockGate(store)
  return { workspaces: mockRead(store) }
}

/** The mock's POST: 409 on an existing id, the hub's 400 tokens on a bad field. */
export function mockOperatorCreate(body = {}, store = browserStore(), now = new Date().toISOString()) {
  mockGate(store)
  const id = String(body.id || '')
  if (!OPERATOR_WS_ID_RE.test(id)) throw opError(400, 'bad_tenant', 'id must be a valid workspace slug')
  const rows = mockRead(store)
  if (rows.some((w) => w.id === id)) throw opError(409, 'exists', 'a workspace with that id exists')
  const ws = { id, display_name: String(body.display_name || ''), billing_status: String(body.billing_status || 'manual'),
    plan_id: '', created_at: now, suspended_at: null, archived_at: null, operator: false }
  mockWrite(store, [...rows, ws])
  const out = { workspace: ws, root_private_key: 'MOCK-ROOT-KEY' }
  if (body.first_admin_email) out.invite = { status: 'invited', email: body.first_admin_email, role: 'admin', mail: 'not_sent' }
  return out
}

function mockTarget(store, id) {
  const rows = mockRead(store)
  const ws = rows.find((w) => w.id === id)
  if (!ws) throw opError(404, 'not_found', 'no such workspace')
  return { rows, ws }
}

/** The mock's PATCH: suspended true / false (resume clears the archive too, as the hub does). */
export function mockOperatorPatch(id, patch = {}, store = browserStore(), now = new Date().toISOString()) {
  mockGate(store)
  const { rows, ws } = mockTarget(store, id)
  if (patch.suspended === true && ws.operator) throw opError(409, 'self', 'the operator workspace cannot suspend itself')
  const next = { ...ws }
  if (typeof patch.display_name === 'string') next.display_name = patch.display_name
  if (typeof patch.billing_status === 'string') next.billing_status = patch.billing_status
  if (patch.suspended === true) next.suspended_at = next.suspended_at || now
  if (patch.suspended === false) { next.suspended_at = null; next.archived_at = null }
  mockWrite(store, rows.map((w) => (w.id === id ? next : w)))
  return { workspace: next }
}

/** The mock's DELETE: soft, suspend + archive. */
export function mockOperatorArchive(id, store = browserStore(), now = new Date().toISOString()) {
  mockGate(store)
  const { rows, ws } = mockTarget(store, id)
  if (ws.operator) throw opError(409, 'self', 'the operator workspace cannot archive itself')
  const next = { ...ws, suspended_at: ws.suspended_at || now, archived_at: ws.archived_at || now }
  mockWrite(store, rows.map((w) => (w.id === id ? next : w)))
  return { workspace: next }
}

/** The mock's per-workspace readiness (e2e writes one hub-shaped body under an id). */
export const OPERATOR_MOCK_READINESS_KEY = 'spool.mock.operator_readiness'

const READINESS_AT = '2026-10-04T12:00:00Z'

function readinessStep(step, u, state, detail, row) {
  const s = { step, u, state, detail }
  if (row) s.row = row
  return s
}

function readinessDone(id) {
  return {
    workspace: id,
    read_at: READINESS_AT,
    steps: [
      readinessStep('invite', 'U2', 'accepted', 'an invited person is a member'),
      readinessStep('host', 'U3', 'ready', ''),
      readinessStep('docs', 'U4', 'ok', 'the docs store answers'),
      readinessStep('pin', 'U5', 'ok', "a member post is signed, box-wui is pinned to this hub's key"),
      readinessStep('seats', 'U6', 'seated', '1 of 1 listed desk boxes pinned here, 1 agents in the roster'),
      readinessStep('first_answer', 'U6', 'answered', "an agent answered a member's post"),
    ],
  }
}

function readinessPatch(id, patch) {
  const body = readinessDone(id)
  body.steps = body.steps.map((s) => (patch[s.step] ? { ...s, ...patch[s.step], step: s.step } : s))
  return body
}

function readinessDefault(id) {
  if (id === 't1') return readinessDone(id)
  if (id === 'acme') {
    return readinessPatch(id, {
      host: { u: 'U3', state: 'waiting', detail: 'no reason recorded', row: 'H3' },
      docs: { u: 'U4', state: 'waiting', detail: 'follows the host: its bucket is applied with it' },
    })
  }
  if (id === 'beta') return readinessPatch(id, { invite: { u: 'U1', state: 'not_sent', detail: 'no invite stored' } })
  if (id === 'gamma') return readinessPatch(id, { pin: { u: 'U5', state: 'revoked', detail: 'box-wui pin is revoked' } })
  return {
    workspace: id,
    read_at: READINESS_AT,
    steps: [
      readinessStep('invite', 'U1', 'not_sent', 'no invite stored'),
      readinessStep('host', 'U3', 'missing', 'no tenant_hosts row'),
      readinessStep('docs', 'U4', 'waiting', 'follows the host: its bucket is applied with it'),
      readinessStep('pin', 'U5', 'missing', 'no box-wui pin row'),
      readinessStep('seats', 'U6', 'unknown', 'no fleet desk box is listed, so nothing seats this workspace', 'S2'),
      readinessStep('first_answer', 'U6', 'no_post', 'no member post in the newest topics'),
    ],
  }
}

/** The mock's GET /v1/operator/workspaces/{id}/readiness, in the hub's shape. */
export function mockOperatorReadiness(id, store = browserStore()) {
  mockGate(store)
  try {
    const raw = store && typeof store.getItem === 'function' ? store.getItem(OPERATOR_MOCK_READINESS_KEY) : null
    if (raw) {
      const map = JSON.parse(raw)
      if (map && typeof map === 'object' && map[id] && typeof map[id] === 'object') return map[id]
    }
  } catch { /* a bad override falls through to the seed */ }
  return readinessDefault(String(id || ''))
}
