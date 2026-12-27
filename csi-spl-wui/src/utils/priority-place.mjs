/**
 * SPL-9668: the order of a channel's list sorted by Priority, and where its loaded
 * pages end. Not on the
 * initial script (027 ci_initial_gzip_kb): the channel page brings it and hands
 * it to the store (useTopicListPaging, stores/channel.ts setListDir).
 */

/* a hub time without its Z, so "...00.12" sorts before "...00.123" */
const bare = (ts) => String(ts || '').replace('Z', '')

/**
 * A topic's place in the priority order: rank, last update, task id (the last
 * two newest / highest first). True when `a` stands after `b`.
 * @typedef {[number, string | undefined, string]} Place
 * @param {Place} a @param {Place} b
 */
function placedAfter(a, b) {
  if (a[0] !== b[0]) return a[0] > b[0]
  const [x, y] = [bare(a[1]), bare(b[1])]
  return x === y ? a[2] < b[2] : x < y
}

/**
 * The rows (newest first) in priority order, 1 first (`asc`) or 5 first
 * (`desc`). While older pages are left (`paged`), without those whose place is
 * past the loaded ones. `paged` = the topics of the pages read, as the hub gave
 * them: the last place among them is the end, the place the hub's cursor holds,
 * so a later move does not shift it. `totals` = the totals held now.
 * @template {{ task_id?: string | null, last_ts?: string }} T
 * @param {T[]} rows
 * @param {{ dir: string, priorityFor: (id: string) => number | undefined, totals: Record<string, { last_ts: string }>, paged: Record<string, { last_ts: string, priority?: number }> | null }} o
 * @returns {T[]}
 */
export function priorityOrder(rows, { dir, priorityFor, totals, paged }) {
  /** @param {number | undefined} p */
  const rank = (p) => (dir === 'desc' ? -1 : 1) * (p || 3)
  /** @param {T} m */
  const rankOf = (m) => rank(priorityFor(String(m.task_id || '')))
  /** @type {Place | undefined} */
  let end
  for (const [id, t] of Object.entries(paged || {})) {
    /** @type {Place} */
    const at = [rank(t.priority), t.last_ts, id]
    if (!end || placedAfter(at, end)) end = at
  }
  const last = end
  return rows.filter((m) => {
    const id = String(m.task_id || '')
    /* the later of the held lines and the hub's own last update */
    return !last || [m.last_ts, totals[id]?.last_ts].some((ts) => !placedAfter([rankOf(m), ts, id], last))
  }).sort((a, b) => rankOf(a) - rankOf(b))
}
