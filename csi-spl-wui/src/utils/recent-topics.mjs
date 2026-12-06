/**
 * SPL-7385 (owner HUM-10, t1 4aebdaf5): the left panel's three list tabs and
 * the Recent tab's rows. Recent is "the last 24 hours' most visited topics"
 * of "that particular user": the hub counts the reader's topic opens
 * (rdb 0358, GET/POST /v1/me/visits) and answers them most opens first.
 * The mock (e2e bundle) keeps the same opens in storage and ranks them the
 * same way (store topic_visits.go rankVisits).
 */
import { storageGetJson, storageSetJson } from './prefs.mjs'

/** The tabs, in the owner's order (poll 325d9800 answer A: "Three: Channels | Tags | Recent"). */
export const LIST_TABS = Object.freeze(['channels', 'tags', 'recent'])

/** Recent counts this far back (the owner's 24 hours). */
export const RECENT_WINDOW_MS = 24 * 60 * 60 * 1000

/** The rows Recent shows (the hub's limit; POST /v1/view/previews takes 20). */
export const RECENT_MAX = 20

const UUID_RX = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/

/** A tab name list_tab may hold, else null. */
export function listTabOf(v) {
  return LIST_TABS.includes(v) ? v : null
}

/** A topic id the hub records an open for (a uuid), lower case, else ''. */
export function visitTaskId(id) {
  const s = String(id || '').trim().toLowerCase()
  return UUID_RX.test(s) ? s : ''
}

/**
 * The opens of the last 24 hours ranked as the hub ranks them: most opens
 * first, then the latest open, then the task id.
 * @param {{ task_id: string, at: number }[]} opens
 * @param {number} now ms
 * @returns {{ task_id: string, visits: number, last_at: string }[]}
 */
export function rankRecentOpens(opens, now, max = RECENT_MAX) {
  const by = new Map()
  for (const o of Array.isArray(opens) ? opens : []) {
    const at = Number(o && o.at)
    if (!o || !Number.isFinite(at) || at < now - RECENT_WINDOW_MS) continue
    const row = by.get(o.task_id) || { task_id: o.task_id, visits: 0, last: 0 }
    row.visits += 1
    row.last = Math.max(row.last, at)
    by.set(o.task_id, row)
  }
  return [...by.values()]
    .sort((a, b) => b.visits - a.visits || b.last - a.last || (a.task_id < b.task_id ? -1 : 1))
    .slice(0, max)
    .map((r) => ({ task_id: r.task_id, visits: r.visits, last_at: new Date(r.last).toISOString() }))
}

/** The rows of a GET/POST /v1/me/visits answer, cleaned. */
export function recentRowsOf(data) {
  const rows = data && Array.isArray(data.topics) ? data.topics : []
  return rows
    .map((r) => ({ task_id: visitTaskId(r && r.task_id), visits: Math.max(0, Number(r && r.visits) || 0), last_at: String((r && r.last_at) || '') }))
    .filter((r) => r.task_id && r.visits > 0)
}

/** The mock's opens (e2e bundle only): [{ task_id, at }] in storage. */
export const MOCK_VISITS_KEY = 'spool.mock.visits'

/** The mock's POST /v1/me/visits: store one open, drop the stale ones, answer the list. */
export function mockRecordVisit(taskId, now = Date.now(), store = undefined) {
  const id = visitTaskId(taskId)
  const kept = (storageGetJson(MOCK_VISITS_KEY, [], store) || []).filter((o) => o && Number(o.at) >= now - RECENT_WINDOW_MS)
  if (id) kept.push({ task_id: id, at: now })
  storageSetJson(MOCK_VISITS_KEY, kept, store)
  return { topics: rankRecentOpens(kept, now) }
}

/** The mock's GET /v1/me/visits. */
export function mockRecentVisits(now = Date.now(), store = undefined) {
  return { topics: rankRecentOpens(storageGetJson(MOCK_VISITS_KEY, [], store) || [], now) }
}
