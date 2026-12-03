// csi-spl-wui/src/utils/topic-free-notice.mjs
//
// Spec 186 7.1.9 (SPL-7064): the snackbar line of a done or refused Free up
// resources, Close lanes, Close or Discard (topic-free.mjs offers them). Its
// own file because these lines show only after a click and the hub's answer:
// i18n-first-screen.mjs lists it on demand, so its keys wait in the second
// catalogue and stay off the first download (ci_home_gzip_kb). Never name
// these keys in a first-screen file: the split would keep them in core.
// Pure: the Node tests import it.

/**
 * The i18n key of a refused or failed request: the hub's refusals, else the
 * generic one.
 *
 * @param {unknown} err
 * @returns {string}
 */
export function freeErrorKey(err) {
  /* the hub's refusal code (the error's .token field), not a credential */
  const code = err && typeof err === 'object' ? String(/** @type {{ token?: unknown }} */ (err).token || '') : ''
  switch (code) {
    case 'not_allowed': return 'topic.free.err.not_allowed'
    case 'topic_archived': return 'topic.free.err.archived'
    case 'lobby_task': return 'topic.free.err.lobby'
    case 'topic_paused': return 'topic.free.err.paused'
    case 'issue_topic': return 'topic.free.err.issue_topic'
    default: return 'topic.free.err.failed'
  }
}

/**
 * The snackbar key of a done request.
 *
 * @param {'all' | 'lanes'} scope
 * @returns {string}
 */
export function freeDoneKey(scope) {
  return scope === 'lanes' ? 'topic.free.lanes_closed' : 'topic.free.freed'
}

/**
 * The snackbar key of a done Close or Discard: one topic (card) or the
 * bar's count.
 *
 * @param {'close' | 'discard'} act
 * @param {boolean} [bulk]
 * @returns {string}
 */
export function closeDoneKey(act, bulk = false) {
  if (bulk) return act === 'discard' ? 'topic_select.bulk.discarded' : 'topic_select.bulk.closed'
  return act === 'discard' ? 'topic.free.discarded' : 'topic.free.closed'
}

/**
 * The bar's snackbar key of a done Free up resources or Close lanes.
 *
 * @param {'all' | 'lanes'} scope
 * @returns {string}
 */
export function bulkFreeDoneKey(scope) {
  return scope === 'lanes' ? 'topic_select.bulk.lanes_closed' : 'topic_select.bulk.freed'
}
