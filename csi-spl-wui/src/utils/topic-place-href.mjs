// csi-spl-wui/src/utils/topic-place-href.mjs
//
// SPL-7357 (owner HUM-10, t1 9b4d1dd4, msgs 49f84867 and 5416648d: "we need
// to remove this view", "this open in calendar view is just an extra step"):
// a topic opens in its channel's split view, never on the full page
// /t/<task_id>. The one in-app link of a topic:
//
// - its channel known: /channel/<ch>?topic=<task_id>, the split view itself;
// - else /m/<task_id> (or /m/<msg_id> for one message of it), which resolves
//   the topic's channel or DM (utils/open-message.mjs) and replaces itself
//   with that split view, so it leaves no page in the history.
//
// /t/<task_id> stays only as the landing of old links (pages/t/[task_id].vue
// redirects the same way). Pure, so the unit suite runs it.
//
// Only the palette imports this; every other caller writes the same path
// itself (/m/<id>, or the issue discussions' channel link), so this is no
// shared chunk the entry has to list (initial-JS budget, SPL-7357).

/**
 * @param {string} taskId the topic
 * @param {{ channel?: string, msgId?: string }} [opts] its channel when the caller holds it;
 *   a message of the topic to open at
 * @param {(p: string) => string} [pathFor] localePath
 * @returns {string} '' for no topic
 */
export function topicPlaceHref(taskId, opts = {}, pathFor = (p) => p) {
  const task = String(taskId || '').trim()
  if (!task) return ''
  const channel = String((opts && opts.channel) || '').trim()
  const msgId = String((opts && opts.msgId) || '').trim()
  const path = (p) => String(pathFor(p) || p)
  if (channel) {
    return path('/channel/' + encodeURIComponent(channel)) + '?topic=' + encodeURIComponent(task) + (msgId ? '#' + encodeURIComponent(msgId) : '')
  }
  return path('/m/' + encodeURIComponent(msgId || task))
}
