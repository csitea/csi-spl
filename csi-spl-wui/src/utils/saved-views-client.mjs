/**
 * Spec 209 row W2 (SPL-8767): the saved views calls (contract
 * csi-spl-doc/specs/209-wui-views-section/contracts/views-v1.md), one method
 * `views(op, ...)` on the spool client, imported by spool-client-lazy.mjs on
 * its first use:
 *
 *   'list'              GET    /v1/views            -> [view]
 *   'save', body        POST   /v1/views            -> view
 *   'edit', id, body    PATCH  /v1/views/{view_id}  -> view
 *   'order', ids        PUT    /v1/views/order      -> [view]
 *   'remove', id        DELETE /v1/views/{view_id}
 *
 * The mock tenant keeps its views in this browser (MOCK_VIEWS_KEY), so they
 * survive a reload as the hub's do, with the hub's refusals a test can reach.
 * The hub puts its built-in view first (4.9); the mock has it when a test
 * stores a row with `builtin: true`.
 */
import { storageGetJson, storageSetJson } from './prefs.mjs'

const JSON_HEAD = { 'content-type': 'application/json' }
const MOCK_VIEWS_KEY = 'spool.mock.views'
const CAP = 100

const refuse = (status, token, detail = '') => Object.assign(new Error(`spool ${status} ${token}`), { status, token, detail })
const uuid = () => globalThis.crypto.randomUUID()
/* the hub folds more (search.Fold); case and Latin accents are enough here */
const nameKey = (s) => s.toLowerCase().normalize('NFD').replace(/\p{Mn}/gu, '')

/** The caller's view as the WUI holds it; `types` null = the line's own kinds. */
function viewRow(v) {
  return {
    view_id: String(v.view_id || ''), name: String(v.name || ''), q: String(v.q || ''),
    sort: v.sort === 'relevance' ? 'relevance' : 'newest', types: v.types ? String(v.types) : null,
    ...(v.builtin === true ? { builtin: true } : {}),
  }
}
const viewRows = (data) => ((data && Array.isArray(data.views) && data.views) || []).map(viewRow).filter((v) => v.view_id)

const send = (ctx, method, path, body) => ctx.live(path, { method, headers: JSON_HEAD, body: JSON.stringify(body) })
const LIVE = {
  list: async (ctx) => viewRows(await ctx.live('/v1/views')),
  save: async (ctx, body) => viewRow((await send(ctx, 'POST', '/v1/views', body)).view),
  edit: async (ctx, id, body) => viewRow((await send(ctx, 'PATCH', `/v1/views/${encodeURIComponent(id)}`, body)).view),
  order: async (ctx, ids) => viewRows(await send(ctx, 'PUT', '/v1/views/order', { view_ids: ids })),
  remove: (ctx, id) => ctx.live(`/v1/views/${encodeURIComponent(id)}`, { method: 'DELETE' }),
}

const mockRows = () => viewRows({ views: storageGetJson(MOCK_VIEWS_KEY, []) })
function mockKeep(rows) {
  storageSetJson(MOCK_VIEWS_KEY, rows)
  return rows
}
/** The hub's checks of one view's fields (hub/views.go checkView). */
function mockCheck(v, rows) {
  const name = v.name.trim()
  if (!name || [...name].length > 80) throw refuse(400, 'bad_view_name', 'name must be 1..80 characters after trim')
  if (!v.q.trim() || v.q.length > 512) throw refuse(400, 'bad_query', 'q must be 1..512 characters')
  if (rows.some((o) => o.view_id !== v.view_id && nameKey(o.name) === nameKey(name))) throw refuse(409, 'view_name_taken')
  return { ...v, name }
}
function mockAt(rows, id) {
  const at = rows.findIndex((v) => v.view_id === id)
  if (at < 0) throw refuse(404, 'not_found', 'no such view')
  if (rows[at].builtin) throw refuse(409, 'built_in_view')
  return at
}
const MOCK = {
  list: mockRows,
  save(body) {
    const rows = mockRows()
    if (rows.filter((v) => !v.builtin).length >= CAP) throw refuse(409, 'views_cap')
    const v = mockCheck(viewRow({ ...body, view_id: uuid() }), rows)
    mockKeep([...rows, v])
    return v
  },
  edit(id, body) {
    const rows = mockRows()
    const at = mockAt(rows, id)
    rows[at] = mockCheck(viewRow({ ...rows[at], ...body }), rows)
    mockKeep(rows)
    return rows[at]
  },
  order(ids) {
    const own = mockRows().filter((v) => v.builtin)
    const rows = mockRows().filter((v) => !v.builtin)
    const next = ids.map((id) => rows.find((v) => v.view_id === id))
    if (next.length !== rows.length || new Set(ids).size !== rows.length || next.includes(undefined)) throw refuse(400, 'bad_order')
    return mockKeep([...own, ...next])
  },
  remove(id) {
    const rows = mockRows()
    rows.splice(mockAt(rows, id), 1)
    mockKeep(rows)
    return null
  },
}

/**
 * One call of the saved views (views-v1.md), on the hub or, in the mock tenant,
 * in this browser. `op`: list | save | edit | order | remove, `args` as the
 * overloads in types/mjs-shims.d.ts. A refusal throws with `status` and `token`.
 */
export async function savedViewsCall(ctx, op, ...args) {
  if (!Object.hasOwn(LIVE, op)) throw refuse(400, 'bad_json', `unknown views op ${op}`)
  return ctx.mock ? MOCK[op](...args) : LIVE[op](ctx, ...args)
}
