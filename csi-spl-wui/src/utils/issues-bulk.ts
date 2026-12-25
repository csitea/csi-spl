/**
 * Gmail-style selection on the /issues list (owner HUM-10, t1 53ab04e7, msg
 * 14b0e604: "the issues listing should have checkboxes to perform multiple
 * actions the same way as in gmail").
 *
 * The selection is a list of issue keys, kept in the order they were checked.
 * Everything here is pure: the page holds the ref, these functions return the
 * next value. A shift-click checks (or unchecks) the whole run between the
 * last row clicked (the anchor) and this one, the way Gmail does.
 *
 * The hub has no bulk route (measured 2026-10-12 on dev, n=6 status PATCHes,
 * ~0.3..0.6 s each at the hub), so a bulk action is one call per issue, a few
 * at a time (BULK_PARALLEL), and one summary naming the rows that failed.
 */

/** how many per-issue calls run at once */
export const BULK_PARALLEL: number = 4

/** `key` checked or unchecked: `on` true / false, or the opposite of now. */
export function toggleKey(sel: string[], key: string, on?: boolean): string[] {
  const list = Array.isArray(sel) ? sel : []
  if (!key) return list
  const has = list.includes(key)
  const want = typeof on === 'boolean' ? on : !has
  if (want === has) return list
  return want ? [...list, key] : list.filter((k) => k !== key)
}

/**
 * Shift-click: every key in `order` between `anchor` and `key` (both
 * included) takes the state `on`. No anchor, or an anchor no longer in the
 * list, behaves as a plain click on `key`.
 */
export function rangeSelect(sel: string[], order: string[], anchor: string, key: string, on?: boolean): string[] {
  const keys = Array.isArray(order) ? order : []
  const a = anchor ? keys.indexOf(anchor) : -1
  const b = keys.indexOf(key)
  if (b < 0) return Array.isArray(sel) ? sel : []
  if (a < 0) return toggleKey(sel, key, on)
  const [lo, hi] = a <= b ? [a, b] : [b, a]
  let out = Array.isArray(sel) ? sel : []
  for (const k of keys.slice(lo, hi + 1)) out = toggleKey(out, k, on)
  return out
}

/** The header box's state for the rows shown: 'none', 'some' or 'all'. */
export function pageState(sel: string[], shown: string[]): 'none' | 'some' | 'all' {
  const keys = Array.isArray(shown) ? shown : []
  const set = new Set(Array.isArray(sel) ? sel : [])
  const n = keys.filter((k) => set.has(k)).length
  if (!n) return 'none'
  return n === keys.length ? 'all' : 'some'
}

/** The header box clicked: every shown row checked, or (all already were) none. */
export function toggleAll(sel: string[], shown: string[]): string[] {
  const keys = Array.isArray(shown) ? shown : []
  const list = Array.isArray(sel) ? sel : []
  if (pageState(list, keys) === 'all') {
    const drop = new Set(keys)
    return list.filter((k) => !drop.has(k))
  }
  const have = new Set(list)
  return [...list, ...keys.filter((k) => !have.has(k))]
}

/** Only the keys still on the list (a row deleted, archived or filtered away leaves the selection). */
export function keepShown(sel: string[], keys: string[]): string[] {
  const list = Array.isArray(sel) ? sel : []
  const set = new Set(Array.isArray(keys) ? keys : [])
  const out = list.filter((k) => set.has(k))
  return out.length === list.length ? list : out
}

/**
 * Run `fn(key)` for every key, at most `parallel` at once. Never throws:
 * `{ done: [keys], failed: [{ key, error }] }`, in the keys' order.
 * `onProgress(finished, total)` after each call.
 */
export async function runBulk(
  keys: string[],
  fn: (key: string) => Promise<unknown>,
  { parallel = BULK_PARALLEL, onProgress }: { parallel?: number, onProgress?: (finished: number, total: number) => void } = {},
): Promise<{ done: string[], failed: { key: string, error: unknown }[] }> {
  const list = Array.isArray(keys) ? [...keys] : []
  const outcome: { ok: boolean, error?: unknown }[] = new Array(list.length)
  let next = 0
  let finished = 0
  const worker = async () => {
    while (next < list.length) {
      const i = next++
      try {
        await fn(list[i]!)
        outcome[i] = { ok: true }
      } catch (error) {
        outcome[i] = { ok: false, error }
      }
      finished++
      if (typeof onProgress === 'function') onProgress(finished, list.length)
    }
  }
  const n = Math.max(1, Math.min(Number(parallel) || 1, list.length))
  await Promise.all(Array.from({ length: list.length ? n : 0 }, worker))
  const done: string[] = []
  const failed: { key: string, error: unknown }[] = []
  list.forEach((key, i) => {
    if (outcome[i]!.ok) done.push(key)
    else failed.push({ key, error: outcome[i]!.error })
  })
  return { done, failed }
}

/** SPL-9423 (owner HUM-10, t1 c9da6a6a, msgs 00a436cb + 86d2312b): every
 *  field an issue takes one value for, set on every checked row. */
export const BULK_FIELDS = ['status', 'assign', 'review', 'priority', 'deadline', 'level', 'move-epic']
/** what a bulk Level offers: 3 needs a level-2 parent picked per row */
export const BULK_LEVELS = [1, 2]

export type BulkRow = { key: string, kind?: string, level?: number, epic?: string }

/**
 * The PATCH body of one checked row, the single-row editor's
 * (useIssuePicker pickBody / moveLevel): null = the row already holds the
 * value (no call). Throws 'not movable' for a row that cannot take it
 * (named as not changed, never changed another way): an epic or feature
 * under an epic, or a level move that needs a parent picked for it.
 * `value` of a deadline is the hub's RFC 3339 UTC, '' clears it.
 */
export function bulkPatchBody(kind: string, value: string, row: BulkRow | undefined): Record<string, unknown> | null {
  if (kind === 'status') return { status: value }
  if (kind === 'assign') return { assignee: value }
  if (kind === 'review') return { reviewer: value }
  if (kind === 'priority') return { priority: Number(value) }
  if (kind === 'deadline') return { deadline: value }
  const top = row?.kind === 'epic' || row?.kind === 'feature'
  if (kind === 'move-epic') {
    if (!row || top || row.key === value) throw new Error('not movable')
    return { kind: 'issue', parent: value }
  }
  if (kind === 'level') {
    const want = Number(value)
    if (!row || !BULK_LEVELS.includes(want)) throw new Error('not movable')
    if (want === row.level) return null
    if (want === 1) return { kind: 'feature' }
    if (row.level === 3 && row.epic) return { parent: row.epic }
    throw new Error('not movable')
  }
  throw new Error('unknown field')
}
