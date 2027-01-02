/**
 * SPL-10436: the last searches of one member in one workspace, kept in this
 * browser only (nothing goes to the hub) under `spool.recent-searches` as
 * `{<owner>: [<newest>, ...]}`. The phone search shows them while no search
 * is open (SearchRecent.vue). A sign-out removes the whole key
 * (stores/session.ts logout, by name). Pure: `store` is any Storage-shaped
 * object (default localStorage); one that refuses or is full keeps nothing.
 */
import { storageGetJson, storageSetJson } from '~/utils/prefs.mjs'

export const RECENT_SEARCHES_KEY = 'spool.recent-searches'
export const RECENT_SEARCHES_MAX = 5
/** the hub refuses a longer query (search-v1, MaxQueryUnits), so a row of it could never run */
export const RECENT_SEARCH_MAX_LEN = 512

/** whose list: the member in the workspace; '' (nothing is kept) until both are known */
export function recentSearchOwner(workspace: unknown, hum: unknown): string {
  return workspace && hum ? `${workspace}\n${hum}` : ''
}

function readAll(store?: Storage): Record<string, unknown> {
  const all = storageGetJson(RECENT_SEARCHES_KEY, null, store)
  return all && typeof all === 'object' && !Array.isArray(all) ? { ...all } : {}
}

/** newest first, at most five; whatever else the browser holds there is dropped */
export function recentSearches(owner: string, store?: Storage): string[] {
  const all = readAll(store)
  const list = owner && Object.hasOwn(all, owner) ? all[owner] : []
  return Array.isArray(list) ? list.filter((q) => typeof q === 'string' && q.trim()).slice(0, RECENT_SEARCHES_MAX) : []
}

/** `query` was run: it goes on top, once */
export function keepRecentSearch(owner: string, query: string, store?: Storage): void {
  const q = query.trim()
  if (!owner || !q || q.length > RECENT_SEARCH_MAX_LEN) return
  const list = [q, ...recentSearches(owner, store).filter((x) => x !== q)].slice(0, RECENT_SEARCHES_MAX)
  storageSetJson(RECENT_SEARCHES_KEY, { ...readAll(store), [owner]: list }, store)
}

/** the one control: this member's list in this workspace goes */
export function clearRecentSearches(owner: string, store?: Storage): void {
  const all = readAll(store)
  delete all[owner]
  storageSetJson(RECENT_SEARCHES_KEY, all, store)
}
