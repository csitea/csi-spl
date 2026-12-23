/**
 * SPL-9232 (spec 039, "The default #issues channel", SPL-9231): #issues is a
 * default channel with one topic per issue. A topic of #issues IS the issue's
 * `task_id` topic and its comments are the messages stored under `issues`; the
 * topic's opening line, "<KEY> <title>", is DERIVED from the issue row at each
 * read (the hub's `opening` on a topic read) and never stored, so it has no
 * msg_id of its own: it takes no edit, reaction, file or move.
 *
 * Owner HUM-10, t1 d32137c3: 9b835e0a (the channel and its opening line),
 * a86d39f1 (one data set, two views), d649bfbd (each side links to the
 * other), 191868d8 (each issue has exactly one generated topic).
 *
 * Here: the opening row the feed draws as the topic's first card, the
 * address of an issue's topic, and the patch a rename frame makes. Pure:
 * node tests import this file directly.
 */

/** The channel id of the issue topics (hub store.ChannelIssues). */
export const ISSUES_CHANNEL_ID = 'issues'

/** "<KEY> <title>": the opening line's text. */
export function issueOpeningText(key, title) {
  return `${String(key || '').trim()} ${String(title || '').trim()}`.trim()
}

/**
 * The row the feed draws as an issue topic's opening card. Its msg_id is the
 * task id (a topic root's id), so the feed keys it and treats it as the
 * topic's card; `opening` marks it as derived, never a stored message.
 *
 * @param {string} taskId the issue's task_id
 * @param {{ key?: string, title?: string, from?: string, ts?: string }} o
 */
export function issueOpeningRow(taskId, o) {
  const id = String(taskId || '')
  const at = String(o.from || '').indexOf('@')
  const from = at > 0 ? String(o.from).slice(0, at) : String(o.from || '')
  const box = at > 0 ? String(o.from).slice(at + 1) : ''
  const key = String(o.key || '').trim()
  const title = String(o.title || '').trim()
  const ts = String(o.ts || '')
  return {
    msg_id: id, task_id: id, parent_task_id: '', channel: ISSUES_CHANNEL_ID, from, from_box: box, to: '@channel',
    kind: 'note', body: issueOpeningText(key, title), ts, received_at: ts, is_parent: 1,
    files: [], reactions: [], deliveries: [], opening: true, issue_key: key, issue_title: title,
  }
}

/**
 * The opening row from a hub topic read (`issue` + `opening`), or null when
 * the read carries none (not an issue topic, or an after= poll).
 */
export function openingFromRead(taskId, data) {
  const op = data && typeof data.opening === 'object' ? data.opening : null
  if (!op) return null
  const issue = data.issue && typeof data.issue === 'object' ? data.issue : {}
  return issueOpeningRow(taskId, { key: issue.key, title: issue.title, from: op.from || issue.created_by, ts: op.ts || issue.created_at })
}

/**
 * The page with its opening row in place: first for an oldest-first read,
 * last for a newest-first one, and only on the page that reaches the oldest
 * row (`next` null). A row already there is not added again.
 *
 * @param {{ messages: object[], next?: string | null }} page
 * @param {object | null} opening
 * @param {'desc' | string} [order]
 */
export function withOpening(page, opening, order) {
  if (!opening || !page || !Array.isArray(page.messages)) return page
  if (page.messages.some((m) => m && m.msg_id === opening.msg_id)) return page
  if (order === 'desc') return page.next ? page : { ...page, messages: [...page.messages, opening] }
  return { ...page, messages: [opening, ...page.messages] }
}

/**
 * A live topic read's page with the hub's derived opening in place
 * (spool-client.mjs getTopic loads this module only for an issue topic).
 */
export function withReadOpening(page, data, order) {
  return withOpening(page, openingFromRead(page.task_id, data), order)
}

/** The address of an issue's topic in #issues: /channel/issues?topic=<task_id>. */
export function issueTopicLocation(taskId) {
  return { path: '/channel/' + ISSUES_CHANNEL_ID, query: { topic: String(taskId || '') } }
}

/** The address of the issue an opening names: /issues?issue=<KEY>. */
export function issueLocation(key) {
  return { path: '/issues', query: { issue: String(key || '') } }
}

/**
 * An issues-v1 §5 frame's rename, applied to held rows: the opening row of
 * that issue's topic takes the new "<KEY> <title>". The same array when
 * nothing changed, so a caller can skip the write.
 *
 * @param {object[]} rows
 * @param {unknown} frame `{ type: 'issue', issue: { key, title, task_id } }`
 */
export function renameOpenings(rows, frame) {
  const issue = frame && typeof frame === 'object' && frame.issue && typeof frame.issue === 'object' ? frame.issue : null
  if (!issue || !Array.isArray(rows)) return rows
  const task = String(issue.task_id || '')
  const key = String(issue.key || '')
  const title = String(issue.title || '').trim()
  if ((!task && !key) || !title) return rows
  let changed = false
  const out = rows.map((m) => {
    if (!m || !m.opening || (task ? m.task_id !== task : m.issue_key !== key)) return m
    const body = issueOpeningText(m.issue_key || key, title)
    if (m.body === body) return m
    changed = true
    return { ...m, body, issue_title: title }
  })
  return changed ? out : rows
}
