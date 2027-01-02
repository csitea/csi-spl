import { shallowRef } from 'vue'
import { parseAnswer } from './poll.mjs'

/* SPL-5954: the whole topic of a poll form, read once and shared by every
   form of that topic; a form mounted again after FRESH_MS reads it again.
   R7 W2: the rows belong to the member who read them, so sign-out drops
   them all (clearPollTopics); a read still in flight then fills a holder
   nobody reads any more.
   SPL-10405: an answer sent or received after the read joins the held rows
   (noteTopicRow). Without it a form left and opened again within FRESH_MS
   showed no answer once the feed did not hold that line. */
export const FRESH_MS = 60_000
const cache = new Map()

/* one row per message; the hub's copy (it has a ts) wins over our own note of a send */
function withRow(rows, row) {
  const same = (r) => Boolean(row.msg_id) && r.msg_id === row.msg_id
  return !row.ts && rows.some(same) ? rows : [...rows.filter((r) => !same(r)), row]
}

/** the held rows of `task` ({ rows: ShallowRef }), refilled by `read(task)` when stale */
export function heldTopic(task, read, now = Date.now()) {
  let h = cache.get(task)
  if (!h) cache.set(task, h = { rows: shallowRef([]), at: 0, busy: false, noted: [] })
  if (!h.busy && now - h.at > FRESH_MS) {
    const fill = h
    fill.busy = true
    fill.noted = []
    Promise.resolve()
      .then(() => read(task))
      .then((r) => { fill.rows.value = fill.noted.reduce(withRow, r); fill.at = Date.now() })
      .catch(() => { /* the feed's own rows still show what they hold */ })
      .finally(() => { fill.busy = false })
  }
  return h
}

/** an answer or chat reply just sent or received: kept with its topic's rows when a form reads them */
export function noteTopicRow(row) {
  const h = cache.get(String(row?.task_id || ''))
  if (!h || !parseAnswer(row.body)) return
  h.noted = withRow(h.noted, row)
  h.rows.value = withRow(h.rows.value, row)
}

/** sign-out: the next member in this tab starts with no topic rows */
export function clearPollTopics() {
  cache.clear()
}
