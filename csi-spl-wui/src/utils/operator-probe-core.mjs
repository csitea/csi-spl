/**
 * The operator console's probe (stores/operator-pane.ts): the hub's workspace
 * rows in the console's shape, and whether they name the operator workspace.
 *
 * SPL-7606 (spec 027, lazy-load study Batch 1 C4): the store is on the first
 * screen (the rail button reads it), the console is not. Importing these two
 * from operator-console.mjs pulled the console's filters, forms, readiness
 * texts and mock into every first download. operator-console.mjs re-exports
 * them, so its other importers keep working.
 * Node tests import this file.
 */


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

/** Whether the console shows: the list answered and it names the operator workspace. */
export function operatorConsoleVisible(rows) {
  return Array.isArray(rows) && rows.some((w) => w && w.operator === true)
}
