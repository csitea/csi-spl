// csi-spl-wui/src/utils/event-log-scope.mjs
//
// Spec 162 B8 (E3, owner HUM-10 msg c7769644: "the admins should also see
// events which are not personal but concerning the whole whole workspace or
// the whole system"): the scope switch of Monitoring -> Events, Mine |
// Workspace | System (3.5), and the rows, columns, sort and filter of the
// Workspace and System logs (GET /v1/view/events, GET /v1/operator/events,
// spec 3.2; rdb 0240). Pure, so the unit suite runs it. Mine keeps its own
// sheet (event-sheet.mjs).
//
// Who sees which: Workspace the workspace's owner or an admin
// (monitoringStaff), System an admin of the operator workspace
// (useOperatorPane().visible); with neither, no switch. The choice is the
// URL's ?log=workspace|system (default Mine); a reader not allowed the one
// asked falls back to Mine. The hub's 403 is the real gate.
//
// Spec 162 T5 (10.6, C42; SPL-6819): the System log adds an error group's
// columns, count (with its fingerprint), first seen, the person and the
// issue. Only a row of an error.* kind with a 16-hex fingerprint is a group
// (logGroupOf); any other row shows none of them, whatever it carries.

import {
  emptySheetFilters,
  emptySheetSort,
  nextSheetSort,
  sheetFiltersActive,
  sheetPresentValues,
  sheetRowMatches,
  sheetSortLabel,
  sheetTextHas,
} from './column-sheet.mjs'
import { eventOrigin, eventOriginText } from './event-origin.mjs'

/** @typedef {'mine' | 'workspace' | 'system'} LogScope */
/** @typedef {{ id: number, at: string, kind: string, level: string, actor: string, message: string, origin_kind: string, origin_ref: string, fingerprint?: unknown, first_at?: unknown, n?: unknown, issue_key?: unknown, human_id?: unknown }} LogRow */
/** @typedef {{ fingerprint: string, fp8: string, n: number, first_at: string, human_id: string, issue_key: string, issue_to: string }} LogGroup */

/**
 * The scopes this reader may open, in the switch's order. Only Mine = no
 * switch is drawn.
 * @param {{ staff?: boolean, operator?: boolean }} [who]
 * @returns {LogScope[]}
 */
export function logScopesFor(who = {}) {
  /** @type {LogScope[]} */
  const out = ['mine']
  if (who.staff === true) out.push('workspace')
  if (who.operator === true) out.push('system')
  return out
}

/**
 * The scope the URL asks for (?log=), when this reader may open it; else Mine.
 * @param {Record<string, unknown> | null | undefined} query route.query
 * @param {LogScope[]} allowed logScopesFor
 * @returns {LogScope}
 */
export function logScopeOf(query, allowed) {
  const raw = query ? query.log : ''
  const v = String(Array.isArray(raw) ? raw[0] : raw || '')
  return v !== 'mine' && (allowed || []).includes(/** @type {LogScope} */ (v)) ? /** @type {LogScope} */ (v) : 'mine'
}

/**
 * The query for a scope: Mine drops ?log= (today's link), the others set it;
 * every other key is kept.
 * @param {LogScope} scope
 * @param {Record<string, unknown> | null | undefined} query
 */
export function logScopeQuery(scope, query) {
  const next = { ...(query || {}) }
  delete next.log
  if (scope === 'workspace' || scope === 'system') next.log = scope
  return next
}

/**
 * The kinds the hub writes (store/log_events.go LogEventKinds, pinned by
 * TestLogEventKinds), each with its label key events.kind.<kind>. A kind
 * not listed shows as written.
 */
export const LOG_KINDS = Object.freeze([
  'log.deleted',
  'lease.claim', 'lease.rotation', 'lease.seat_move', 'lease.failover',
  'lease.handback', 'lease.vendor', 'lease.limit', 'hub.started',
  'member.invited', 'member.invite_revoked', 'member.role_changed', 'member.removed',
  'channel.deleted', 'box.join_token_minted', 'box.join_token_revoked', 'box.pin_revoked',
  'error.http_server', 'error.panic', 'error.loop_panic', 'error.log',
  'error.go_fatal', 'error.cloudrun_oom', 'error.cloudrun_crash', 'error.cloudrun_start',
  'error.cloudrun_request', 'error.cloudlog_other', 'evlog.overflow',
])
const KIND_SET = new Set(LOG_KINDS)
const LOG_LEVELS = Object.freeze(['info', 'warn', 'error'])

/** The label key of a kind, '' for one the WUI does not know. */
export function logKindKey(kind) {
  const k = String(kind || '')
  return KIND_SET.has(k) ? 'events.kind.' + k : ''
}

/** The label key of a level, '' for an unknown one. */
export function logLevelKey(level) {
  const l = String(level || '')
  return LOG_LEVELS.includes(l) ? 'events.level.' + l : ''
}

/** The columns of the Workspace and System logs (3.5). */
export const LOG_COLUMNS = [
  { col: 'when', key: 'events.col_when', kind: 'text', words: 'date' },
  { col: 'kind', key: 'events.col_kind', kind: 'choice' },
  { col: 'level', key: 'events.col_level', kind: 'choice' },
  { col: 'actor', key: 'events.col_actor', kind: 'text' },
  { col: 'message', key: 'events.col_message', kind: 'text' },
  { col: 'origin', key: 'events.col_origin', kind: 'text' },
]

/** An error group's columns, System only (10.6). The issue reuses the origin kind's word. */
export const GROUP_COLUMNS = [
  { col: 'n', key: 'events.group_count', kind: 'text', words: 'num' },
  { col: 'first', key: 'events.group_first_seen', kind: 'text', words: 'date' },
  { col: 'person', key: 'events.group_person', kind: 'text' },
  { col: 'issue', key: 'events.origin_kind.issue', kind: 'text' },
]

/* sort and filter know every column; Workspace never offers the group ones */
const SHEET_COLUMNS = [...LOG_COLUMNS, ...GROUP_COLUMNS]

/** The columns a log shows: System adds the group's. */
export function logColumnsOf(scope) {
  return scope === 'system' ? SHEET_COLUMNS : LOG_COLUMNS
}

const FP_RE = /^[0-9a-f]{16}$/
const HUM_RE = /^HUM-[0-9]+$/

/**
 * The error group of a row, or null. A group is a row of an error.* kind
 * with a 16-hex fingerprint (spec 162 10.5); a person is shown only as
 * HUM-<n>, an issue links only when its key is one.
 * @param {LogRow | null | undefined} row
 * @returns {LogGroup | null}
 */
export function logGroupOf(row) {
  if (!row || !String(row.kind || '').startsWith('error.')) return null
  const fp = String(row.fingerprint || '')
  if (!FP_RE.test(fp)) return null
  const n = Number(row.n)
  const human = String(row.human_id || '')
  const issue = eventOrigin('issue', String(row.issue_key || ''))
  return {
    fingerprint: fp,
    fp8: fp.slice(0, 8),
    n: Number.isInteger(n) && n >= 1 ? n : 1,
    first_at: String(row.first_at || ''),
    human_id: HUM_RE.test(human) ? human : '',
    issue_key: issue.to ? issue.ref : '',
    issue_to: issue.to,
  }
}

/**
 * The `events` list of a Workspace or System page as rows. Anything not an
 * object, or with no positive id, is skipped; every field is coerced. Fields
 * beyond these (an error group's, spec 162 10.5) are kept; logGroupOf reads them.
 * @param {unknown} data
 * @returns {LogRow[]}
 */
export function logRowsOf(data) {
  const list = data && typeof data === 'object' ? /** @type {{ events?: unknown }} */ (data).events : null
  if (!Array.isArray(list)) return []
  /** @type {LogRow[]} */
  const out = []
  for (const x of list) {
    if (!x || typeof x !== 'object') continue
    const o = /** @type {Record<string, unknown>} */ (x)
    const id = Number(o.id)
    if (!Number.isInteger(id) || id <= 0) continue
    out.push({
      ...o,
      id,
      at: String(o.at || ''),
      kind: String(o.kind || ''),
      level: String(o.level || ''),
      actor: String(o.actor || ''),
      message: String(o.message || ''),
      origin_kind: String(o.origin_kind || ''),
      origin_ref: String(o.origin_ref || ''),
    })
  }
  return out
}

/** The page's next_before: the id to ask below, 0 = no older page. */
export function logNextBefore(data) {
  const n = data && typeof data === 'object' ? Number(/** @type {{ next_before?: unknown }} */ (data).next_before) : 0
  return Number.isInteger(n) && n > 0 ? n : 0
}

function msOf(raw) {
  const n = Date.parse(raw || '')
  return Number.isFinite(n) ? n : 0
}

function instant(row) {
  return msOf(row && row.at)
}

/* a group column's text: count with the fingerprint, so a filter finds either */
function groupText(row, col) {
  const g = logGroupOf(row)
  if (!g) return ''
  if (col === 'n') return g.n + ' ' + g.fingerprint
  if (col === 'first') return g.first_at
  return col === 'person' ? g.human_id : g.issue_key
}

function textOf(row, col) {
  if (!row) return ''
  if (col === 'origin') return eventOriginText(eventOrigin(row.origin_kind, row.origin_ref))
  if (col === 'when') return String(row.at || '')
  if (GROUP_COLUMNS.some((c) => c.col === col)) return groupText(row, col)
  return String(row[col] || '')
}

/* When and First seen read the time or its UTC day; a choice column is the raw value */
const LOG_CELLS = {
  textOf,
  choiceOf: (row, col) => String((row && row[col]) || ''),
  custom: (row, col, q) => {
    if (col !== 'when' && col !== 'first') return undefined
    const raw = col === 'when' ? (row && row.at) : groupText(row, 'first')
    const n = msOf(raw)
    const day = /^\d{4}-\d{2}-\d{2}$/.test(q) ? q : ''
    return sheetTextHas(raw, q.toLowerCase()) || (day !== '' && n > 0 && new Date(n).toISOString().slice(0, 10) === day)
  },
}

/** @returns {{ col: string, dir: string }} */
export function emptyLogSort() {
  return emptySheetSort()
}

/** @returns {Record<string, string>} */
export function emptyLogFilters() {
  return emptySheetFilters(SHEET_COLUMNS)
}

/** A header click: none → asc → desc → none. */
export function nextLogSort(col, cur) {
  return nextSheetSort(col, cur, SHEET_COLUMNS)
}

/** No column sorted still reads as When, newest first. */
export function logSortLabel(sort) {
  return sheetSortLabel(sort, SHEET_COLUMNS, { colKey: 'events.col_when', dirKey: 'issues_mobile.dir_date_desc' })
}

/** True when any filter of the two logs' columns has text. */
export function logFiltersActive(filters) {
  return sheetFiltersActive(filters, SHEET_COLUMNS)
}

/** The distinct values of a choice column on the rows held. */
export function logPresentValues(rows, col) {
  return sheetPresentValues(rows, (row) => String((row && row[col]) || ''))
}

function cmpPrimary(a, b, col) {
  if (col === 'when') return instant(a) - instant(b)
  if (col === 'n') return (logGroupOf(a)?.n || 0) - (logGroupOf(b)?.n || 0)
  if (col === 'first') return msOf(groupText(a, 'first')) - msOf(groupText(b, 'first'))
  return textOf(a, col).localeCompare(textOf(b, col), undefined, { sensitivity: 'base' })
}

/**
 * Filter, then sort; newest first (then the higher id) when no column is
 * sorted. `pinId` stays even when the filter would hide it. Never mutates.
 * @param {LogRow[]} rows
 * @param {{ sort?: { col: string, dir: string }, filters?: Record<string, string>, pinId?: string }} [opts]
 */
export function applyLogSheet(rows, opts = {}) {
  const on = logFiltersActive(opts.filters)
  const list = (Array.isArray(rows) ? rows : []).filter((r) => !on || (opts.pinId && String(r.id) === String(opts.pinId))
    || sheetRowMatches(r, opts.filters, SHEET_COLUMNS, LOG_CELLS))
  const col = opts.sort && opts.sort.col
  const dir = opts.sort && opts.sort.dir
  const sign = dir === 'desc' ? -1 : 1
  return list.sort((a, b) => {
    const p = col && (dir === 'asc' || dir === 'desc') ? cmpPrimary(a, b, col) * sign : 0
    return p || instant(b) - instant(a) || b.id - a.id
  })
}

/* ── the mock build's two logs (spool-client-lazy.mjs, behind its gates) ── */

/** @type {Record<'workspace' | 'system', LogRow[] | null>} */
const mockLogs = { workspace: null, system: null }

function mockSeed(scope) {
  /* [id, at, kind, level, actor, message, origin_kind, origin_ref] */
  const row = (r) => ({ id: r[0], at: r[1], kind: r[2], level: r[3], actor: r[4], message: r[5], origin_kind: r[6], origin_ref: r[7] })
  if (scope === 'workspace') {
    return [
      row([14, '2026-11-20T09:15:00Z', 'member.invited', 'info', 'HUM-1', 'invited a member as member', 'component', 'members']),
      row([13, '2026-11-20T09:10:00Z', 'channel.deleted', 'info', 'HUM-1', 'channel general deleted', 'component', 'channels/general']),
      row([12, '2026-11-20T09:05:00Z', 'box.join_token_minted', 'info', 'HUM-1', 'join token minted', 'component', 'boxes']),
    ]
  }
  /* spec 162 T5 (C42): row 22 is an error group; row 23 carries group fields
     the hub never sends on a non-error row, and the page must show none */
  const group = { fingerprint: '3f9a0c1d2e4b5a6f', first_at: '2026-11-18T07:45:00Z', n: 100, issue_key: 'SPL-77', issue_n: 40, human_id: 'HUM-3' }
  return [
    { ...row([23, '2026-11-20T10:00:00Z', 'lease.failover', 'warn', 'c-002@box-b', 'orchestrator: c-001@box-a -> c-002@box-b (failover, silent 300s)', 'component', 'lease/main/orchestrator']), ...group, fingerprint: '0a1b2c3d4e5f6a7b' },
    { ...row([22, '2026-11-20T09:30:00Z', 'error.http_server', 'error', 'hub', 'GET /v1/view/x answered 500', 'issue', 'SPL-12']), ...group },
    row([21, '2026-11-20T09:00:00Z', 'hub.started', 'info', 'hub', 'v6.7.0 rev mock instance 0a1b2c3d', 'topic', '0b4e7c1a-2d3f-4a5b-8c6d-7e8f9a0b1c2d']),
  ]
}

/**
 * The mock's GET page of a log, newest first.
 * @param {'workspace' | 'system'} scope
 * @param {{ limit?: number, before?: number }} [q]
 */
export function mockLogPage(scope, q = {}) {
  const all = (mockLogs[scope] ||= mockSeed(scope))
  const before = Number(q.before) > 0 ? Number(q.before) : Infinity
  const limit = Number(q.limit) > 0 ? Number(q.limit) : 50
  const older = all.filter((r) => r.id < before)
  const events = older.slice(0, limit)
  return { events, next_before: older.length > limit ? events[events.length - 1].id : 0 }
}

/**
 * The mock's delete: removes the named rows and leaves one log.deleted row.
 * @param {'workspace' | 'system'} scope
 * @param {number[]} ids
 */
export function mockLogDelete(scope, ids) {
  const all = (mockLogs[scope] ||= mockSeed(scope))
  const gone = new Set((Array.isArray(ids) ? ids : []).map(Number))
  const keep = all.filter((r) => !gone.has(r.id))
  const deleted = all.length - keep.length
  if (deleted) {
    const top = all.reduce((m, r) => Math.max(m, r.id), 0)
    keep.unshift({ id: top + 1, at: new Date().toISOString(), kind: 'log.deleted', level: 'info', actor: 'HUM-1', message: deleted + ' rows deleted', origin_kind: '', origin_ref: '' })
  }
  mockLogs[scope] = keep
  return { deleted }
}
