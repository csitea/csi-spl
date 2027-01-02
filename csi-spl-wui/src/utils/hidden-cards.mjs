// HUM-10 (owner, t1 topic 6fc56905, 2026-10-03): "On mobile in the
// reply/thread messages view, it should be possible to hide a message/card by
// just swiping to the left. That would be just hide, not archive, not delete.
// Just hide that card there and indicate that there is a card by having a
// thicker line between the start and stop messages before and after that
// message." And (t1 topic 3e073a95): "when one clicks on that thicker line,
// the hidden message/card should reappear once again."
//
// Hide is this member's, in this browser: a list per member in localStorage.
// Nothing goes to the hub (a cross-device hide would need a hub change).
// Every storage touch is wrapped: without storage the page still works, the
// hide just lasts until the reload. Pure, so tests/unit/swipe-hide.test.mjs
// pins it.
//
// SPL-10430 (owner, t1 topic ca30bb92, 2027-01-02): a comment of an issue
// hides the same way, the hides outlive a sign-out, and "after the discussion
// has been archived, this swipe, the data for whether or not a message is
// hidden, should be removed from the cache". So a mark is
// [msg id, ...the discussions it goes with], kept under the member's id
// (HUM-n, the same person in every workspace; a message id is unique in all).
// The clean-up is utils/hidden-cards-sweep.ts, in the late chunk.

import { storageGetJson, storageSetJson } from './prefs.mjs'

/** localStorage: { <member>: [[msg id, discussion, ...], ...] }, the newest last */
export const HIDDEN_MARKS_KEY = 'spool.hidden-marks'
/** the list before SPL-10430: one flat [msg id], no member, no discussion. A
    tab that runs the older code still reads and writes it; adoptHiddenCards
    hands it to a member. */
export const HIDDEN_CARDS_KEY = 'spool.hidden-cards'
/** the newest this many hides are kept per member; the oldest fall off */
export const HIDDEN_CARDS_MAX = 1000
const isObject = (v) => Boolean(v) && typeof v === 'object' && !Array.isArray(v)
const words = (list) => [...new Set((Array.isArray(list) ? list : []).filter((v) => typeof v === 'string' && v))]

/** A member's list, clean: one mark per message, at most MAX, the newest kept. */
function cleanMarks(raw) {
  const byId = new Map()
  for (const m of Array.isArray(raw) ? raw : []) {
    const [id, ...of] = words(m)
    if (id && m[0] === id && !byId.has(id)) byId.set(id, [id, ...of])
  }
  return [...byId.values()].slice(-HIDDEN_CARDS_MAX)
}

/** `marks` with each member's list mapped by `fn`; an empty list leaves. */
function mapMembers(marks, fn) {
  return Object.fromEntries(Object.entries(isObject(marks) ? marks : {})
    .map(([member, list]) => [member, cleanMarks(fn(cleanMarks(list), member))])
    .filter(([, list]) => list.length))
}

/** Every member's hides in this browser ({} when storage is missing or broken). */
export function readHiddenMarks(store) {
  return mapMembers(storageGetJson(HIDDEN_MARKS_KEY, {}, store), (list) => list)
}

/** False when they could not be kept (private mode, quota): the hide lasts until the reload. */
export function writeHiddenMarks(marks, store) {
  return storageSetJson(HIDDEN_MARKS_KEY, mapMembers(marks, (list) => list), store)
}

/** `marks` with `member`'s message `id` hidden, as the newest. */
export function withHidden(marks, member, id, discussions = []) {
  return mapMembers({ [member]: [], ...marks }, (list, who) => (who === member
    ? [...list.filter((m) => m[0] !== id), [id, ...words(discussions)]]
    : list))
}

/** `marks` without `member`'s messages `ids`. */
export function withoutHidden(marks, member, ids) {
  return mapMembers(marks, (list, who) => (who === member ? list.filter((m) => !ids.includes(m[0])) : list))
}

/** `marks` without any mark, of any member, that goes with one of `discussions`. */
export function withoutDiscussions(marks, discussions) {
  return mapMembers(marks, (list) => list.filter((m) => !m.slice(1).some((d) => discussions.includes(d))))
}

/** Does a mark go with one of `discussions`? */
export function marksOf(marks, discussions) {
  return Object.values(marks).some((list) => list.some((m) => m.slice(1).some((d) => discussions.includes(d))))
}

/** The old flat list goes to `member`, once: it is removed when it is kept. */
export function adoptHiddenCards(member, store) {
  const old = words(storageGetJson(HIDDEN_CARDS_KEY, [], store))
  if (!member || !old.length) return false
  const marks = readHiddenMarks(store)
  const mine = marks[member] || []
  const ids = new Set(mine.map((m) => m[0]))
  if (!writeHiddenMarks({ ...marks, [member]: [...old.filter((id) => !ids.has(id)).map((id) => [id]), ...mine] }, store)) return false
  try { (store || globalThis.localStorage).removeItem(HIDDEN_CARDS_KEY) } catch { /* read again next time */ }
  return true
}

/** An issue's name in a mark: its key is unique in its workspace only. */
export function issueMark(tenant, key) {
  return key ? `${tenant || ''}/${key}` : ''
}

/* what was read before the clean-up runs (it is in the late chunk) waits here */
let early = []
let hearArchived = (seen) => { early.push(...seen) }

/** The clean-up starts: it gets what was read so far, then each next one. */
export function onArchivedRead(fn) {
  hearArchived = fn
  if (early.length) fn(early)
  early = []
}

/** A page read `rows` (issues, topic cards): the archived ones are told to the clean-up. */
export function tellArchived(rows, tenant = '') {
  const seen = words(rows.filter((r) => r && r.archived_at).flatMap((r) => [r.task_id, r.msg_id, issueMark(tenant, r.key)]))
  if (seen.length && typeof window !== 'undefined') hearArchived(seen)
}

/**
 * The feed's items with each run of consecutive hidden cards folded into ONE
 * `{ key, hidden: [ids], i: -1 }` item: the thicker line that stands where
 * they were. Other items (dividers, shown cards) pass through in order.
 */
export function collapseHiddenRuns(items, isHidden) {
  const out = []
  let run = null
  for (const it of items) {
    const id = it && it.msg && it.msg.msg_id ? String(it.msg.msg_id) : ''
    if (id && isHidden(id)) {
      if (run) run.hidden.push(id)
      else {
        run = { key: `__hidden__${id}`, hidden: [id], i: -1 }
        out.push(run)
      }
      continue
    }
    run = null
    out.push(it)
  }
  return out
}
