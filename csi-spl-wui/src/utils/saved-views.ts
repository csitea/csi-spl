/*
 * Spec 209 row W2 (SPL-8767): the pure half of a saved view - what each search
 * surface saves (4.3), the name the dialog starts with, and the words of a
 * refusal (4.6).
 */
import type { SavedView } from '~/types/spool'

/** 4.9: the hub's built-in view first, whatever order the rows came in. */
export function builtinFirst(rows: readonly SavedView[]): SavedView[] {
  return [...rows.filter((v) => v.builtin), ...storedViews(rows)]
}

/** The person's own views: the ones that are renamed, edited, moved, deleted and counted. */
export function storedViews(rows: readonly SavedView[]): SavedView[] {
  return rows.filter((v) => !v.builtin)
}

/** The name a view is shown by: the built-in one's in the reader's language. */
export function viewName(v: Pick<SavedView, 'name' | 'builtin'>, t: (key: string) => string): string {
  return v.builtin ? t('views.builtin_unanswered_polls') : v.name
}

/** 4.2, Q6 = A: at most this many stored views per person per workspace. */
export const VIEWS_CAP = 100
/** 4.1: a name's length, in characters (the hub counts runes). */
const VIEW_NAME_MAX = 80

/** The name a search is offered: its line on one row, cut to 80 characters. */
export function viewNameFor(q: string): string {
  return [...q.replace(/\s+/g, ' ').trim()].slice(0, VIEW_NAME_MAX).join('').trim()
}

/** The tag filter bar's search: every tag of it. '' without a tag. */
export function tagViewQuery(slugs: readonly string[]): string {
  return slugs.map((s) => 'tag:' + s).join(' ')
}

/** The calendar search's: calendar entries only. '' for an empty line. */
export function calendarViewQuery(line: string): string {
  const s = line.trim()
  return s && 'type:calendar ' + s
}

/** The line picks its kinds itself: search-v1 admits one such term, so `types` must go (4.1). */
export function picksKinds(q: string): boolean {
  return /(^|[\s(])(type|kind):/i.test(q)
}

/** The line a stored view runs: its own, with its `types` as the one `type:` term (4.4). */
export function viewLine(v: Pick<SavedView, 'q' | 'types'>): string {
  return v.types && !picksKinds(v.q) ? `${v.q} type:${v.types}` : v.q
}

const REFUSALS: Readonly<Record<string, string>> = {
  view_name_taken: 'views.name_taken',
  views_cap: 'views.cap_reached',
  bad_view_name: 'views.bad_name',
  bad_query: 'search.bad_query',
  bad_sort: 'views.bad_sort',
  bad_order: 'views.bad_order',
  not_found: 'views.not_found',
  demo_read_only: 'views.demo_read_only',
}

/** The key of the sentence a failed write shows, and what it fills in. */
export function viewRefusal(e: unknown): { key: string, params: { detail: string } } {
  const x = (e || {}) as { token?: string, detail?: string }
  return { key: REFUSALS[String(x.token || '')] || 'views.failed', params: { detail: String(x.detail || '') } }
}

/** `id` moved one place up (-1) or down (+1); null when it is at that end. */
export function stepView(rows: readonly SavedView[], id: string, delta: -1 | 1): string[] | null {
  const ids = rows.map((v) => v.view_id)
  const from = ids.indexOf(id)
  const to = from + delta
  if (from < 0 || to < 0 || to >= ids.length) return null
  ids.splice(from, 1)
  ids.splice(to, 0, id)
  return ids
}
