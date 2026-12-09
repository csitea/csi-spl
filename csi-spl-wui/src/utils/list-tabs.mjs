/**
 * SPL-7385 (owner HUM-10, t1 4aebdaf5): the left panel's three list tabs.
 * Its own module, with no imports, so the home page's sidebar reads the tab
 * ids without the Recent tab's rows, ranking and mock (recent-topics.mjs),
 * which load only when Recent opens (perf-budgets.json ci_home_gzip_kb).
 */

/** The tabs, in the owner's order (poll 325d9800 answer A: "Three: Channels | Tags | Recent"). */
export const LIST_TABS = Object.freeze(['channels', 'tags', 'recent'])

/** A tab name list_tab may hold, else null. */
export function listTabOf(v) {
  return LIST_TABS.includes(v) ? v : null
}

/**
 * Whether a cold load of this product path (no locale prefix) opens the
 * remembered list tab. A page that names its place (a channel, a tag)
 * opens its own tab (spec 050 left-panel-list-tabs.md); the front door
 * (/, /lobby) and every other page take the remembered one.
 */
export function restoresListTab(p) {
  const path = String(p || '')
  for (const own of ['/channel', '/tag']) if (path === own || path.startsWith(own + '/')) return false
  return true
}
