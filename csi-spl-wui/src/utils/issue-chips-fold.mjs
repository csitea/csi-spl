/* SPL-7853 (owner HUM-10, t1 8a5df2c8 msg 32558baa): "The issues bar should
   be collapsible. It just takes too much screen area." The linked-issue chips
   above a topic (components/TopicIssueChips.vue) start folded to one line,
   "<n> issues (<k> open)"; the reader's choice is kept on this device, per
   signed-in person, through the try/catch helpers of utils/prefs.mjs. */
import { storageGetJson, storageSetJson } from './prefs.mjs'

const ISSUE_CHIPS_OPEN_KEY = 'spool.issue-chips-open'

/* done and diss close an issue (utils/issues.mjs); every other status is open */
const CLOSED = new Set(['done', 'diss'])

/**
 * SPL-9716: the chips of the hub's issue list, every linked issue: open, done,
 * diss and archived. The hub's order, the archived ones last. `hrefOf(prefix,
 * key)` gives a chip its link; a key without one is no issue of this workspace.
 * @param {{ prefix?: string, issues?: any[] } | null | undefined} data
 * @param {(prefix: string, key: string) => string} hrefOf
 * @returns {{ key: string, status: string, archived: boolean, href: string }[]}
 */
export function chipsOf(data, hrefOf) {
  const prefix = data?.prefix || ''
  const chips = (data?.issues || [])
    .map((i) => ({ key: String(i.key || ''), status: String(i.status || ''), archived: Boolean(i.archived_at), href: hrefOf(prefix, i.key) }))
    .filter((c) => c.href)
  return [...chips.filter((c) => !c.archived), ...chips.filter((c) => c.archived)]
}

/** { n, open } of a chip list: how many issues, how many of them still open; an archived one never is */
export function chipsSummary(chips) {
  const list = Array.isArray(chips) ? chips : []
  return { n: list.length, open: list.filter((c) => !c?.archived && !CLOSED.has(String(c?.status || ''))).length }
}

/** the storage key of one person's choice; 'in' when the session names nobody */
export function chipsOpenKey(who) {
  return `${ISSUE_CHIPS_OPEN_KEY}.${String(who || '') || 'in'}`
}

/** folded unless this person chose expanded: only the literal true opens */
export function readChipsOpen(who, store) {
  return storageGetJson(chipsOpenKey(who), false, store) === true
}

/** keep this person's choice; false when storage refuses it */
export function writeChipsOpen(who, open, store) {
  return storageSetJson(chipsOpenKey(who), open === true, store)
}
