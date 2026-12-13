/* SPL-7853 (owner HUM-10, t1 8a5df2c8 msg 32558baa): "The issues bar should
   be collapsible. It just takes too much screen area." The linked-issue chips
   above a topic (components/TopicIssueChips.vue) start folded to one line,
   "<n> issues (<k> open)"; the reader's choice is kept on this device, per
   signed-in person, through the try/catch helpers of utils/prefs.mjs. */
import { storageGetJson, storageSetJson } from './prefs.mjs'

const ISSUE_CHIPS_OPEN_KEY = 'spool.issue-chips-open'

/* done and diss close an issue (utils/issues.mjs); every other status is open */
const CLOSED = new Set(['done', 'diss'])

/** { n, open } of a chip list: how many issues, how many of them still open */
export function chipsSummary(chips) {
  const list = Array.isArray(chips) ? chips : []
  return { n: list.length, open: list.filter((c) => !CLOSED.has(String(c?.status || ''))).length }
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
