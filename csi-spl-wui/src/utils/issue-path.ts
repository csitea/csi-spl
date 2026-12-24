// SPL-9283 (owner, t1 3d25fd24, msgs 87fc81b0 + df26413c): many posts link an
// issue as /issues/<KEY>, and no page has that address. The address the owner
// named is ISSUE_LIST_QUERY plus issue=<KEY>. do_spl_desk_reply and
// do_spl_desk_post refuse the old form (csi-spl-orc spl-desk-issue-link-check).

const ISSUE_PATH = /^(\/[a-z]{2}(?:-[A-Za-z]+)?)?\/issues\/([^?#]*[^/?#])\/*$/
const ISSUE_KEY = /^[A-Z][A-Z0-9]{0,9}-[1-9][0-9]{0,8}$/

const ISSUE_LIST_QUERY = Object.freeze({ view: 'list', fold: 'wip,blocked,qas' })

/**
 * Where /issues/<KEY> (with or without a locale prefix) goes: the issues page
 * with that issue open. What is no key goes to the same list, no issue named.
 * null = not such a path. The link's own query is kept.
 */
export function issuePathTarget<Q extends Record<string, unknown>>(path: string, query?: Q) {
  const m = ISSUE_PATH.exec(String(path || ''))
  if (!m) return null
  const key = String(m[2]).toUpperCase()
  return {
    path: (m[1] || '') + '/issues',
    query: { ...ISSUE_LIST_QUERY, ...query, ...(ISSUE_KEY.test(key) ? { issue: key } : {}) },
  }
}
