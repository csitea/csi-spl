/**
 * SPL-9203 (owner HUM-10, t1 ea77bd23 msgs 4e61c524, 2eb5b432; spec 197
 * FR-US-18): while the search panel is open the address carries its search,
 * `?q=` and a non-default `&sort=`, on whatever page is open beside it, so the
 * copied address opens the same search in another browser. The rules only;
 * composables/useSearchUrl.ts applies them to the router.
 */
export type SearchAsk = { q: string, sort: string }
type Query = Record<string, unknown>

/** The hub's sorts besides its default, newest (search-v1 `sort`): any other value is a 400, so it is dropped. */
const SORTS = ['relevance']
const TYPE_TERM = /(^|[\s(])(type|kind):/i
const TYPE_VALUE = /^[\w-]+(,[\w-]+)*$/

const first = (v: unknown): string => {
  const x = Array.isArray(v) ? v[0] : v
  return typeof x === 'string' ? x : ''
}

/** A link's `&type=` joins q as its `type:` term (the hub reads the kinds only there); a term q has already wins. */
function withType(q: string, type: string): string {
  if (!TYPE_VALUE.test(type) || TYPE_TERM.test(q)) return q
  return `type:${type} ${/\sOR\s/.test(q) ? `(${q})` : q}`
}

/** The docs grid keeps its row filter in `?q=` (WorkspaceDocsPage openList): there `q` is not a search. */
export function pageOwnsQ(path: string, query: Query): boolean {
  return /\/workspace\/docs\/?$/.test(path) && first(query.view) === 'grid'
}

/** The search an address asks for; null = none. */
export function searchOfQuery(query: Query): SearchAsk | null {
  const q = first(query.q).trim()
  if (!q) return null
  const sort = first(query.sort)
  return { q: withType(q, first(query.type)), sort: SORTS.includes(sort) ? sort : '' }
}

/** `query` with this search in it, or with none; every other parameter stays. */
export function queryWithSearch(query: Query, ask: SearchAsk | null): Record<string, string> {
  const out = { ...query }
  delete out.q
  delete out.sort
  delete out.type
  const q = ask ? ask.q.trim() : ''
  if (ask && q) {
    out.q = q
    if (ask.sort) out.sort = ask.sort
  }
  return out as Record<string, string>
}

const same = (a: SearchAsk | null, b: SearchAsk | null) => (a?.q ?? '').trim() === (b?.q ?? '').trim() && (a?.sort ?? '') === (b?.sort ?? '')

/**
 * What a finished navigation asks for: `open` = the address names a search the
 * panel does not show; `write` = the address has to follow the panel; '' =
 * they agree. `from` / `to` = the searches of the two addresses. `pop` = Back
 * or Forward. `aside` = a phone's tapped hit covers the panel: its address
 * names no search. A search that only rode along in a page's own
 * `{ ...route.query }` (from = to) never reopens a closed panel.
 */
export function searchUrlStep(s: { open: boolean, aside: boolean, pop: boolean, now: SearchAsk, from: SearchAsk | null, to: SearchAsk | null }): 'open' | 'write' | '' {
  const asked = s.to !== null && (s.pop || !same(s.from, s.to))
  if (!s.open) return asked ? 'open' : s.to ? 'write' : ''
  if (s.aside) return asked && (s.pop || !same(s.to, s.now)) ? 'open' : ''
  if (same(s.to, s.now)) return ''
  return asked ? 'open' : 'write'
}
