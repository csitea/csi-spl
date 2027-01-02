import { withSessionRetry } from './live-follow.mjs'
import { parentSection } from './parent-section.mjs'
import { requestMessageJump } from './msg-jump.mjs'

/**
 * CLE-77882 (Flow + Search rework, lane A, owner t1 635f8072): open ANY
 * message in its original place. The Flow list and the Search results stay
 * on the left; a click shows the message where it was posted - its channel
 * or DM with its topic open, scrolled to it and marked for ~2 s; a thread
 * reply opens its thread on the right with the reply marked.
 *
 * Loaded only when a message is opened (composables/useOpenMessage imports
 * this file dynamically), so none of it sits in the initial chunk.
 *
 * The place itself is the one Open parent section rule
 * (utils/parent-section-open.mjs): it pushes /channel/<ch> or /dm/<peer>
 * with ?topic= (?in=) and #<msg_id>, reads older pages until the card is
 * there, and keeps the thread open on it. This file adds what a caller
 * holding only an id needs (a deep link /m/<msg_id>), the failure reasons,
 * and the mark.
 */

/** How long the opened message stays marked. */
export const OPEN_FOCUS_MS = 2000

/** The classes the mark sets: `open-focus`, and the search flash it shares a style with. */
export const OPEN_FOCUS_CLASSES = ['open-focus', 'search-focus']

const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/

/** Is this a message id the hub can answer for? (lower-case uuid) */
export function isMessageId(id) {
  return UUID.test(String(id || ''))
}

/** The deep link of one message: /m/<msg_id>, locale-aware through `pathFor`. */
export function messageHref(msgId, pathFor = (p) => p) {
  const id = String(msgId || '')
  if (!id) return ''
  const path = '/m/' + encodeURIComponent(id)
  return String(pathFor(path) || path)
}

/**
 * Why a hub read of the message failed. The hub answers 404 for a message
 * that is gone and for one the reader may not see (rdb 0028: it never tells
 * which), so both are `not_found`; 403 is the role without topics.read.
 * @returns {'not_found' | 'no_access' | 'error'}
 */
export function failureReason(err) {
  const status = Number(err && err.status)
  if (status === 403) return 'no_access'
  if (status === 404 || status === 410 || status === 400) return 'not_found'
  return 'error'
}

/**
 * What a row is besides an open message: a tombstone, or an archived card.
 * Only a tombstone fails to open; an archived topic opens from its link
 * (HUM-10 t1 89b0200d), marked archived.
 * @returns {'' | 'deleted' | 'archived'}
 */
export function rowReason(row) {
  const m = row && typeof row === 'object' ? row : {}
  if (m.deleted || m.deleted_at || m.tombstone) return 'deleted'
  if (m.archived === true || m.archived_at) return 'archived'
  return ''
}

/**
 * The place of a message that was not on the pages read: its channel from
 * move-v1, else the DM ends of its topic's opening row - every row of a task
 * sits in the same channel or the same DM. Without the ends a DM reply had
 * no peer and opened the Topics view (CLE-77909).
 */
export function placeOf(topicRow, info) {
  const t = topicRow && typeof topicRow === 'object' ? topicRow : {}
  const channel = (info && info.channel) || t.channel || null
  if (channel) return { channel }
  const out = { channel: null }
  for (const k of ['from', 'from_box', 'to', 'to_box']) if (t[k]) out[k] = t[k]
  return out
}

/**
 * The full row of a message the caller knows only by id.
 *
 * move-v1 §4 (`moveInfo`) names its task and channel under the reader's
 * own door; the topic read then gives the row itself, with the DM ends
 * and the parent a reply needs. A topic longer than one read still opens:
 * the channel and task are enough for a channel message.
 *
 * @param {string} msgId
 * @param {any} api the spool client
 * @param {{ limit?: number }} [opts]
 * @returns {Promise<{ row: Record<string, any> } | { reason: 'not_found' | 'no_access' | 'error' }>}
 */
export async function resolveMessage(msgId, api, { limit = 200 } = {}) {
  const id = String(msgId || '').toLowerCase()
  if (!isMessageId(id)) return { reason: 'not_found' }
  let info
  try {
    info = await withSessionRetry(api, () => api.moveInfo(id))
  } catch (e) {
    const reason = failureReason(e)
    return reason === 'not_found' ? resolveTopic(id, api) : { reason }
  }
  const taskId = String((info && info.task_id) || '')
  if (!taskId) return { reason: 'not_found' }
  let rows = []
  let more = false
  try {
    const page = await withSessionRetry(api, () => api.getTopic(taskId, { limit }))
    rows = (page && page.messages) || []
    more = Boolean(page && page.next) || rows.length >= limit
  } catch (e) {
    const reason = failureReason(e)
    if (reason !== 'not_found') return { reason }
  }
  const byId = (m) => String((m && m.msg_id) || '') === id
  let found = rows.find(byId)
  /* CLE-77909: a long topic (a DM of 676 rows on dev) holds a recent reply
     past the oldest page - read the newest page for it too. Flow entries
     and search hits are mostly recent. */
  if (!found && more) {
    try {
      found = ((await withSessionRetry(api, () => api.getTopic(taskId, { limit, order: 'desc' }))).messages || []).find(byId)
    } catch { /* the place below still opens it */ }
  }
  const parent = String((info && info.parent_task_id) || '')
  /* the place of a row on no page read: its topic's opening row, else (a
     thread read that came back empty) the opening row of the parent topic */
  let placeRow = rows[0]
  if (!found && !placeRow && parent && !(info && info.channel)) {
    try {
      placeRow = ((await withSessionRetry(api, () => api.getTopic(parent, { limit: 1 }))).messages || [])[0]
    } catch { /* no place known: the topic page */ }
  }
  const placed = found || { msg_id: id, task_id: taskId, ...placeOf(placeRow, info), ...(parent ? { parent_task_id: parent } : {}) }
  const row = withIssueKey(placed, rows)
  /* the task's opening card: archived, it is in no feed (topic-archive-v1),
     yet its link still opens it (HUM-10 t1 89b0200d), flagged archived */
  const root = rows[0]
  if (root && root.msg_id && typeof api.topicSize === 'function') {
    try {
      const size = await withSessionRetry(api, () => api.topicSize(String(root.msg_id)))
      if (size && size.archived === true) return { row: archivedRow(row, size) }
    } catch { /* not a card (a lobby message), or no answer: open it */ }
  }
  return { row }
}

/**
 * SPL-9660: the row with the issue its topic belongs to, as the hub's topic
 * read names it (the derived opening row, issue-channel.mjs, carries
 * `issue_key`). The hub names an archived issue's topic too, and a row of it
 * with no channel of its own; the issue list holds neither, so a link to
 * such a row stopped on the bare Issues list (CSI-193 archived, msg 60299dc5)
 * or in a DM (CSI-275, msg 4a3ae9de).
 */
export function withIssueKey(row, rows) {
  if (!row || row.issue_key) return row
  const task = String(row.parent_task_id || row.task_id || '')
  const opening = (Array.isArray(rows) ? rows : []).find((m) => m && m.opening && m.issue_key && String(m.task_id || '') === task)
  return opening ? { ...row, issue_key: String(opening.issue_key) } : row
}

/** The row flagged archived, with the hub's stamp when it gave one. */
function archivedRow(row, size) {
  const at = (size && size.archived_at) || row.archived_at
  return { ...row, archived: true, ...(at ? { archived_at: String(at) } : {}) }
}

/**
 * HUM-10 (t1 36ea84a6): /m/<task_id>, a link to a topic (link-target.mjs
 * turns /t/<task> and ?topic=<task> into it). Its opening card is the row, so
 * the topic opens in its channel or DM with that card marked. An id that is
 * neither a message nor a topic stays `not_found`.
 */
export async function resolveTopic(taskId, api) {
  let root
  try {
    root = ((await withSessionRetry(api, () => api.getTopic(taskId, { limit: 1 }))).messages || [])[0]
  } catch (e) {
    return { reason: failureReason(e) }
  }
  if (!root || !root.msg_id) return { reason: 'not_found' }
  if (rowReason(root) === 'deleted') return { reason: 'deleted' }
  if (rowReason(root) === 'archived') return { row: archivedRow(root, null) }
  if (typeof api.topicSize === 'function') {
    try {
      const size = await withSessionRetry(api, () => api.topicSize(String(root.msg_id)))
      if (size && size.archived === true) return { row: archivedRow(root, size) }
    } catch { /* no answer: open it */ }
  }
  return { row: root }
}

/** Which place a row opens: channel, DM, the Issues tab, or its topic page. */
export function placeKind(row, self = '') {
  const to = parentSection(row, { self })
  return to ? to.kind : 'topic'
}

/** Is the element laid out on screen? (a hidden panel's copy is not) */
function isShown(el) {
  if (!el || typeof el.getBoundingClientRect !== 'function') return true
  const r = el.getBoundingClientRect()
  return r.width > 0 && r.height > 0
}

/**
 * Mark the copies of the message the reader can SEE, for `hold` ms from the
 * first one. A hidden copy is skipped (on a phone the middle card is there,
 * hidden, long before the thread pane draws the copy on screen), and a copy
 * that shows DURING the hold is marked too. Gives up after `tries` without one.
 * A message the reader hid on this device (SPL-10430) is in a line that names it:
 * the line is opened, as by a tap.
 *
 * The timer chain stops itself: after `hold` ms once a copy is marked, or after
 * `tries` polls when none ever shows. `now` (wall clock, ms) and `setTimer`
 * (setTimeout's shape) default to the real ones; a test passes a manual clock
 * and timer instead of sleeping.
 */
export function markOpened(msgId, {
  tries = 100, every = 100, hold = OPEN_FOCUS_MS, doc = globalThis.document,
  now = Date.now, setTimer = setTimeout,
} = {}) {
  if (!doc || !msgId) return
  const sel = `.msg[data-msg-id="${CSS.escape(String(msgId))}"]`
  const hiddenIn = `[data-hidden-ids~="${CSS.escape(String(msgId))}"]`
  const marked = new Set()
  let left = tries
  let until = 0
  const tick = () => {
    for (const el of doc.querySelectorAll(sel)) {
      if (marked.has(el) || !isShown(el)) continue
      marked.add(el)
      for (const c of OPEN_FOCUS_CLASSES) el.classList.add(c)
    }
    if (!until && marked.size) until = now() + hold
    if (!until) [...doc.querySelectorAll(hiddenIn)].find(isShown)?.click()
    if (until && now() >= until) {
      for (const el of marked) for (const c of OPEN_FOCUS_CLASSES) el.classList.remove(c)
      return
    }
    if (!until && left-- <= 0) return
    setTimer(tick, until ? Math.min(every, Math.max(0, until - now())) : every)
  }
  tick()
}

/**
 * Open a message where it was posted.
 *
 * @param {string | Record<string, any>} ref a msg_id, or the row (Flow entry, search hit)
 * @param {{ self: string, api: any, router: any, localePath: (p: string) => string, replace?: boolean,
 *           showPlace?: boolean, topicLevel?: boolean, newestLast?: boolean (passed to openSection),
 *           topicPage?: boolean (false: a row with no channel or DM answers no_place, not /t/),
 *           openSection?: (msg: any, deps: any) => Promise<boolean>, mark?: (id: string) => void }} deps
 * @returns {Promise<{ ok: true, kind: string, msgId: string } | { ok: false, reason: string, msgId: string }>}
 */
export async function openMessage(ref, deps) {
  let row = ref && typeof ref === 'object' ? ref : null
  const msgId = String(row ? row.msg_id || '' : ref || '').toLowerCase()
  if (!msgId) return { ok: false, reason: 'not_found', msgId }
  if (rowReason(row) === 'deleted') return { ok: false, reason: 'deleted', msgId }
  if (!row || !row.task_id) {
    const got = await resolveMessage(msgId, deps.api)
    if ('reason' in got) return { ok: false, reason: got.reason, msgId }
    row = got.row
  }
  if (rowReason(row) === 'deleted') return { ok: false, reason: 'deleted', msgId }
  /* an archived topic opens in its place too; the pane shows it archived */
  if (rowReason(row) === 'archived' && row.archived !== true) row = archivedRow(row, null)

  const router = deps.replace ? { ...deps.router, push: (to) => deps.router.replace(to) } : deps.router
  const openSection = deps.openSection || (await import('./parent-section-open.mjs')).openParentSection
  let kind = placeKind(row, deps.self)
  let opened = false
  try {
    opened = await openSection(row, { ...deps, router })
  } catch {
    opened = false
  }
  if (!opened) {
    /* a DM row naming only the reader: its topic page, at the message */
    const task = String(row.parent_task_id || row.task_id || '')
    if (!task) return { ok: false, reason: 'not_found', msgId }
    /* SPL-7357: the topic page itself asks (it redirects old /t/ links): no
       place, so it shows the thread itself rather than push itself again */
    if (deps.topicPage === false) return { ok: false, reason: 'no_place', msgId }
    await router.push({ path: deps.localePath('/t/' + encodeURIComponent(task)), hash: '#' + msgId })
    kind = 'topic'
  }
  /* a topic id (resolveTopic) marks its opening card */
  const markId = String(row.msg_id || msgId).toLowerCase()
  ;(deps.mark || markOpened)(markId)
  /* the place may be the address already shown: the thread feed scrolls to it itself (msg-jump.mjs) */
  requestMessageJump(markId)
  return { ok: true, kind, msgId }

}
