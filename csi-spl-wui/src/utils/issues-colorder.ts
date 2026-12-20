/**
 * The column order of the /issues sheet (SPL-8734, spec 039 "Column order").
 * Owner HUM-10, t1 a2e64d82 msg 8b531f7e: "The users should be able to create
 * a personalized view here ... by being able to drag the ordre of the columns
 * and each time after the dragging when the user accesses it the last order
 * whould be the current one".
 *
 * Key is the sheet's frozen first column (sticky, it holds the row boxes): it
 * never moves. The other columns move: drag a header, or Alt+Shift+ArrowLeft /
 * ArrowRight on it. Signed in, the order is the person's, per workspace (the
 * `issues_col_order` session claim, PUT /api/v1/auth/preferences); signed out
 * it is kept per browser, like the widths (issues-colw.mjs).
 *
 * The hub admits exactly what isColOrder accepts (auth.IsIssuesColOrder); the
 * unit test tests/unit/issues-colorder.test.mjs pins the two lists equal.
 */
import { storageGetJson, storageSetJson } from './prefs.mjs'

/** The per-browser store key (signed out). */
export const ISSUES_COLORDER_KEY = 'spool.issues.colorder'
/** The frozen first column. */
export const ISSUES_COL_FIXED = 'key'
/** The columns that move, in the sheet's default order. */
export const ISSUES_COL_ORDER_COLS: readonly string[] = Object.freeze(['title', 'status', 'priority', 'level', 'assignee', 'reviewer', 'label', 'deadline', 'updated'])

/** The hub's shape: 1..9 distinct movable columns. */
export function isColOrder(raw: unknown): boolean {
  if (!Array.isArray(raw) || raw.length === 0 || raw.length > ISSUES_COL_ORDER_COLS.length) return false
  return new Set(raw).size === raw.length && raw.every((c) => ISSUES_COL_ORDER_COLS.includes(c))
}

/**
 * The full movable order: the known columns `raw` names, first, in its order
 * (unknown and repeated ones dropped), then every column it does not name, in
 * the default order. Junk -> the default order. Always a NEW array.
 */
export function normalizeColOrder(raw: unknown): string[] {
  const out: string[] = []
  if (Array.isArray(raw)) {
    for (const c of raw) if (ISSUES_COL_ORDER_COLS.includes(c) && !out.includes(c)) out.push(c)
  }
  for (const c of ISSUES_COL_ORDER_COLS) if (!out.includes(c)) out.push(c)
  return out
}

/** Two orders put the columns in the same places. */
export function sameColOrder(a: unknown, b: unknown): boolean {
  const x = normalizeColOrder(a)
  const y = normalizeColOrder(b)
  return x.every((c, i) => c === y[i])
}

/** The order is the sheet's default one. */
export function isDefaultColOrder(raw: unknown): boolean {
  return sameColOrder(raw, ISSUES_COL_ORDER_COLS)
}

/** Every column of the sheet in its drawn order: Key, then the movable ones. */
export function sheetColOrder(raw: unknown): string[] {
  return [ISSUES_COL_FIXED, ...normalizeColOrder(raw)]
}

/**
 * Move `col` so it sits at `to` (an index into the movable order, before the
 * move's removal is counted: 0 = first after Key, length = last). Key or an
 * unknown column -> the order unchanged. A NEW array.
 */
export function moveColTo(order: unknown, col: string, to: number): string[] {
  const cur = normalizeColOrder(order)
  const from = cur.indexOf(col)
  if (from < 0) return cur
  const at = Math.max(0, Math.min(cur.length, Math.round(Number(to) || 0)))
  cur.splice(from, 1)
  cur.splice(at > from ? at - 1 : at, 0, col)
  return cur
}

/** One place left (-1) or right (+1); at either end it stays. A NEW array. */
export function stepCol(order: unknown, col: string, step: number): string[] {
  const cur = normalizeColOrder(order)
  const from = cur.indexOf(col)
  if (from < 0) return cur
  const at = from + (step < 0 ? -1 : 1)
  if (at < 0 || at >= cur.length) return cur
  cur.splice(from, 1)
  cur.splice(at, 0, col)
  return cur
}

type KeyLike = { key: string, altKey: boolean, shiftKey: boolean, ctrlKey: boolean, metaKey: boolean }

/**
 * A key on a header: -1 / +1 for Alt+Shift+ArrowLeft / ArrowRight (mirrored
 * right-to-left), else 0. Alt+ArrowLeft alone stays the width's key.
 */
export function keyStep(ev: KeyLike | null, rtl = false): -1 | 0 | 1 {
  if (!ev || !ev.altKey || !ev.shiftKey || ev.ctrlKey || ev.metaKey) return 0
  if (ev.key === 'ArrowLeft') return rtl ? 1 : -1
  if (ev.key === 'ArrowRight') return rtl ? -1 : 1
  return 0
}

/**
 * Where a header dropped at `x` lands: the index (0..n) into the movable
 * order of the first header whose middle is past `x`. `mids` are the movable
 * headers' horizontal middles, in drawn order. Right-to-left mirrors it.
 */
export function dropIndex(mids: number[], x: number, rtl = false): number {
  for (let i = 0; i < mids.length; i++) {
    if (rtl ? x > mids[i] : x < mids[i]) return i
  }
  return mids.length
}

/** As stored: the full order, or null when it is the default one. */
export function colOrderClaim(raw: unknown): string[] | null {
  return isDefaultColOrder(raw) ? null : normalizeColOrder(raw)
}

/** The per-browser order (signed out), normalized; the default when none. */
export function loadColOrder(store?: unknown): string[] {
  return normalizeColOrder(storageGetJson(ISSUES_COLORDER_KEY, null, store))
}

/** Keep the per-browser order (signed out); the default one is kept as null. */
export function saveColOrder(order: unknown, store?: unknown): boolean {
  return storageSetJson(ISSUES_COLORDER_KEY, colOrderClaim(order), store)
}

type ColOrderIo = {
  current: unknown
  apply: (v: string[] | null) => void
  save: (v: string[] | null) => Promise<{ ok: boolean }>
}

/**
 * The save, optimistic like the widths: mirror the claim at once, store it,
 * put the old order back on a refusal. The default order is stored as null.
 */
export async function applyColOrder(want: unknown, { current, apply, save }: ColOrderIo): Promise<{ ok: boolean, value: string[], out?: unknown }> {
  const prev = normalizeColOrder(current)
  const next = normalizeColOrder(want)
  if (sameColOrder(prev, next)) return { ok: true, value: prev }
  apply(colOrderClaim(next))
  let out: { ok: boolean } | { ok: false, error: unknown }
  try {
    out = await save(colOrderClaim(next))
  } catch (e) {
    out = { ok: false, error: e }
  }
  if (out && out.ok) return { ok: true, value: next }
  apply(colOrderClaim(prev))
  return { ok: false, value: prev, out }
}
