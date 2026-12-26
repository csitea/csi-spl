/**
 * SPL-952: message kinds and their badge glyphs. The hub's list is
 * internal/msg validKinds; blocker and msg are the two SPL-952 added, the
 * seven after reject came with spec 033 K.2 (SPL-5884, owner msg 890eadfb)
 * and route as a note.
 * Node tests import this file; KindBadge.vue reads it. A person's post with
 * no kind is a note (owner, 2026-09-26).
 */

/** Every kind the hub accepts, in the order a picker lists them. */
export const MSG_KINDS = [
  'msg', 'note', 'task', 'blocker', 'result', 'reject',
  'feature', 'bug', 'alert', 'question', 'idea', 'decision', 'docs',
]

/** uiIcons glyph per kind; an unknown kind has none and shows as its word. */
export const KIND_ICONS = {
  msg: 'kind-msg',
  note: 'kind-note',
  task: 'kind-task',
  blocker: 'kind-blocker',
  result: 'kind-result',
  reject: 'kind-reject',
  feature: 'kind-feature',
  bug: 'kind-bug',
  alert: 'kind-alert',
  question: 'kind-question',
  idea: 'kind-idea',
  decision: 'kind-decision',
  docs: 'kind-docs',
}

export function kindIcon(kind) {
  return KIND_ICONS[String(kind || '')] || ''
}

/** Roles the hub lets set ANY readable message's kind (hub message_kind.go). */
export const KIND_SETTER_ROLES = ['biz_owner', 'admin']

/**
 * May this viewer set the message's kind? The hub's own rule (SPL-952): the
 * author, or a biz_owner / admin. A row still in flight has no confirmed id.
 * SPL-8561: nobody in an archived discussion (the hub answers 409
 * topic_archived, spec 041 3.1). `archivedTopic` is the open discussion's task
 * while it is archived (stores/omnibox.ts archivedTopic), '' otherwise; no row
 * the hub sends carries the stamp itself.
 * This only hides the picker; the hub re-checks every change.
 */
export function canSetKind(msg, viewerId, role, archivedTopic = '') {
  const m = msg || {}
  if (!m.msg_id || m.pending) return false
  if (archivedTopic && [m.msg_id, m.task_id, m.parent_task_id].includes(archivedTopic)) return false
  if (viewerId && String(m.from || '') === String(viewerId)) return true
  return KIND_SETTER_ROLES.includes(String(role || ''))
}

/**
 * The noteError record of a refused kind change. SPL-8561: a discussion
 * somebody archived while the picker was open is a note (`info.`, shown but
 * never shipped to the error events, utils/event-log.mjs), not an error.
 */
export function kindFailure(err, message) {
  const token = err && err.token
  return { source: 'kind-set', message, code: token === 'topic_archived' ? 'info.topic_archived' : token, error: err }
}

/**
 * SPL-3344 (HUM-10 t1 2a9e18c7): may the menu offer Make it a task? Only on a
 * blocker, and only where Kind -> Task is offered (canSetKind).
 */
export function canMakeTask(msg, viewerId, role) {
  return String((msg && msg.kind) || '') === 'blocker' && canSetKind(msg, viewerId, role)
}
