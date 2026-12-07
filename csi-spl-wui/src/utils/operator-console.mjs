/**
 * The operator console (spec 074 T008; owner HUM-10, t1 aa35699c): a section
 * of the right-most pane that manages the instance's workspaces through
 * GET/POST /v1/operator/workspaces and PATCH/DELETE /v1/operator/workspaces/{id}.
 * Only an admin of the operator workspace gets a 200 there; everyone else a
 * 403 that names permission operator.workspaces, which stays the real gate.
 * The section hides itself unless the list answered and one row of it is the
 * operator workspace (`operator: true`).
 * Node tests import this file; OperatorPane.vue, agent-caps.mjs and the mock
 * hub (operator-console-mock.mjs) do too.
 */

/** The mock plays a workspace admin; this opt-in makes it the operator admin (e2e). */
export const OPERATOR_MOCK_KEY = 'spool.mock.operator_admin'
/** The status filter, in its menu order; '' = every status. */
export const OPERATOR_STATUSES = Object.freeze(['active', 'suspended', 'archived'])
/** billing_status values the hub accepts (internal/billing ValidStatus). */
export const OPERATOR_BILLING = Object.freeze(['manual', 'active', 'grace', 'unpaid', 'internal'])
/** msg.ValidTenantID's shape (the reserved names are the hub's to refuse). */
export const OPERATOR_WS_ID_RE = /^[a-z0-9][a-z0-9-]{0,31}$/

/** True when err is the hub's "not the operator admin" 403. */
export function operatorForbidden(err) {
  return Boolean(err) && Number(err.status) === 403 && err.permission === 'operator.workspaces'
}

function str(v) {
  return typeof v === 'string' ? v : ''
}

/** One workspace row of the hub → the console's view. */
export function normalizeOperatorWorkspace(raw) {
  const b = raw && typeof raw === 'object' ? raw : {}
  return {
    id: str(b.id),
    displayName: str(b.display_name),
    billingStatus: str(b.billing_status),
    planId: str(b.plan_id),
    createdAt: str(b.created_at),
    suspendedAt: str(b.suspended_at),
    archivedAt: str(b.archived_at),
    operator: b.operator === true,
  }
}

/** GET /v1/operator/workspaces body → rows; junk rows (no id) are dropped. */
export function normalizeOperatorWorkspaces(body) {
  const list = body && Array.isArray(body.workspaces) ? body.workspaces : []
  return list.map(normalizeOperatorWorkspace).filter((w) => w.id)
}

/** archived outranks suspended: DELETE sets both. */
export function operatorWorkspaceStatus(ws) {
  if (ws && ws.archivedAt) return 'archived'
  if (ws && ws.suspendedAt) return 'suspended'
  return 'active'
}

/** Whether the console shows: the list answered and it names the operator workspace. */
export function operatorConsoleVisible(rows) {
  return Array.isArray(rows) && rows.some((w) => w && w.operator === true)
}

/**
 * The rows to show for a search text and a status ('' = all). The search
 * matches the id or the display name, case-insensitive. The operator
 * workspace sorts first, then by display name (else id).
 */
export function filterOperatorWorkspaces(rows, opts = {}) {
  const q = String(opts.q || '').trim().toLowerCase()
  const status = OPERATOR_STATUSES.includes(opts.status) ? opts.status : ''
  const name = (w) => (w.displayName || w.id).toLowerCase()
  return (Array.isArray(rows) ? rows : [])
    .filter((w) => !status || operatorWorkspaceStatus(w) === status)
    .filter((w) => !q || w.id.toLowerCase().includes(q) || w.displayName.toLowerCase().includes(q))
    .sort((a, b) => (Number(b.operator) - Number(a.operator)) || name(a).localeCompare(name(b)))
}

/**
 * The create form's draft → { body } for POST /v1/operator/workspaces, or
 * { error } naming the i18n key of the first field the hub would refuse.
 */
export function operatorCreateBody(draft = {}) {
  const id = String(draft.id || '').trim().toLowerCase()
  const displayName = String(draft.displayName || '').trim()
  const email = String(draft.adminEmail || '').trim().toLowerCase()
  const billing = String(draft.billingStatus || '')
  if (!OPERATOR_WS_ID_RE.test(id)) return { error: 'operator.error_id' }
  if (email && (email.length > 320 || !email.includes('@'))) return { error: 'operator.error_email' }
  if (billing && !OPERATOR_BILLING.includes(billing)) return { error: 'operator.error_billing' }
  const body = { id }
  if (displayName) body.display_name = displayName
  if (email) body.first_admin_email = email
  if (billing) body.billing_status = billing
  return { body }
}

/**
 * The root private key a create answered ONCE ('' when the caller sent its
 * own public key). Read as `body ? body.root_private_key : ''` so the built
 * bundle never reads like `root_private_key=` (checkout-client's leak check).
 */
export function operatorRootKey(body) {
  const v = body && typeof body === 'object' ? body.root_private_key : ''
  return typeof v === 'string' ? v : ''
}

/** Replace one row by id (a PATCH / DELETE answer), keeping the order. */
export function replaceOperatorWorkspace(rows, row) {
  const next = normalizeOperatorWorkspace(row)
  if (!next.id) return rows
  const list = Array.isArray(rows) ? rows : []
  return list.some((w) => w.id === next.id) ? list.map((w) => (w.id === next.id ? next : w)) : [...list, next]
}

/* ---- the mock hub (NUXT_PUBLIC_USE_MOCK=1), the e2e's stand-in ---- */

/**
 * The mock hub's refusal: an Error with the hub's status, token, detail and
 * (when given) the missing permission: the same shape spool-client.mjs builds.
 */
export function opError(status, token, detail, permission) {
  const err = new Error(detail || token)
  err.status = status
  err.token = token
  err.detail = detail || ''
  if (permission) err.permission = permission
  return err
}

/**
 * The browser's localStorage, or null (no window, or private mode denies it).
 * agent-caps.mjs uses this copy; its byte-identical twins in fleet-load.mjs and
 * vendor-keys.mjs are a later lane.
 */
export function browserStore() {
  try {
    if (typeof globalThis.localStorage !== 'undefined') return globalThis.localStorage
  } catch { /* private mode */ }
  return null
}

/** Spec 158 V2: the six readiness steps, in the hub's order. */
export const READINESS_STEPS = Object.freeze(['invite', 'host', 'docs', 'pin', 'seats', 'first_answer'])

/** A step is done only in these states. Any other state, and an unknown name, is stuck. */
const READINESS_DONE = Object.freeze({
  invite: Object.freeze(['accepted', 'sent']),
  host: Object.freeze(['ready']),
  docs: Object.freeze(['ok']),
  pin: Object.freeze(['ok', 'no_post']),
  seats: Object.freeze(['seated']),
  first_answer: Object.freeze(['answered', 'no_post']),
})

/** True when the step is stuck: unknown name, or a state outside the done set. */
export function readinessStuck(step) {
  const name = step && typeof step === 'object' ? str(step.step) : ''
  const done = READINESS_DONE[name]
  if (!done) return true
  return !done.includes(str(step.state))
}

function readinessBlank(name) {
  return { step: name, u: '', state: 'unknown', detail: '', at: '', row: '' }
}

/** Hub GET readiness body → six steps in order. Junk, extras and a repeated name drop out. */
export function normalizeOperatorReadiness(body) {
  const b = body && typeof body === 'object' ? body : {}
  const raw = Array.isArray(b.steps) ? b.steps : []
  const byName = new Map()
  for (const s of raw) {
    if (!s || typeof s !== 'object') continue
    const name = str(s.step)
    if (!READINESS_STEPS.includes(name) || byName.has(name)) continue
    byName.set(name, {
      step: name,
      u: str(s.u),
      state: str(s.state) || 'unknown',
      detail: str(s.detail),
      at: str(s.at),
      row: str(s.row),
    })
  }
  return {
    workspace: str(b.workspace),
    readAt: str(b.read_at),
    steps: READINESS_STEPS.map((name) => byName.get(name) || readinessBlank(name)),
  }
}

/** Fixed hub readiness details (operator_readiness.go). A string with no key stays as the hub wrote it. */
export const READINESS_DETAIL_KEYS = Object.freeze({
  "this hub's store keeps no member directory": 'operator.ready_detail_no_member_directory',
  'an invited person is a member': 'operator.ready_detail_invited_member',
  'no invite stored': 'operator.ready_detail_no_invite',
  'mailed, not accepted yet': 'operator.ready_detail_mailed',
  'stored, never mailed': 'operator.ready_detail_stored_never_mailed',
  'no tenant_hosts row': 'operator.ready_detail_no_tenant_hosts',
  'no reason recorded': 'operator.ready_detail_no_reason',
  'follows the host: its bucket is applied with it': 'operator.ready_detail_follows_host',
  'this hub serves no workspace docs': 'operator.ready_detail_no_workspace_docs',
  'the docs store did not answer a list': 'operator.ready_detail_docs_no_list',
  'the docs store answers': 'operator.ready_detail_docs_answers',
  'no box-wui pin row': 'operator.ready_detail_no_pin_row',
  'box-wui pin is revoked': 'operator.ready_detail_pin_revoked',
  'this hub has no box-wui key to compare': 'operator.ready_detail_no_wui_key',
  "box-wui is pinned to a key that is not this hub's": 'operator.ready_detail_pin_other_key',
  "a member post is signed, box-wui is pinned to this hub's key": 'operator.ready_detail_pin_signed',
  "box-wui is pinned to this hub's key, no member post in the newest topics": 'operator.ready_detail_pin_no_post',
  "this hub's store cannot read a post's env_sig": 'operator.ready_detail_no_env_sig',
  'a member post is stored with an empty env_sig': 'operator.ready_detail_empty_env_sig',
  'no fleet desk box is listed, so nothing seats this workspace': 'operator.ready_detail_no_desk_box',
  'no member post in the newest topics': 'operator.ready_detail_no_member_post',
  "an agent answered a member's post": 'operator.ready_detail_agent_answered',
  'a member posted, no agent answered yet': 'operator.ready_detail_member_waiting',
})

/** The seats line is a count, not one fixed string (operator_readiness.go readySeats). */
export const READINESS_SEATS_COUNT_KEY = 'operator.ready_detail_seats_count'

const READINESS_SEATS_RE = /^(\d+) of (\d+) listed desk boxes pinned here, (\d+) agents in the roster$/

/** The locale text of a hub detail, or the hub's own text when this catalogue has no key for it. */
export function readinessDetailText(detail, translate, hasKey) {
  const text = str(detail)
  if (!text) return ''
  const key = READINESS_DETAIL_KEYS[text]
  if (key && hasKey(key)) return translate(key)
  const found = READINESS_SEATS_RE.exec(text)
  if (found && hasKey(READINESS_SEATS_COUNT_KEY)) {
    return translate(READINESS_SEATS_COUNT_KEY, {
      pinned: found[1], desks: found[2], agents: found[3],
    })
  }
  return text
}

/** loading while the read is in flight, failed when it erred or returned nothing, else ready. */
export function readinessBagKind(bag) {
  if (!bag || bag.pending) return 'loading'
  if (bag.error || !bag.body) return 'failed'
  return 'ready'
}
