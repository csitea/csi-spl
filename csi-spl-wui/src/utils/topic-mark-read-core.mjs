/**
 * SPL-9447 (owner HUM-10, t1 5d3f3e22 msg 68d36b37: "the same way the emails
 * are marked as read in gmail"): the pure half of Mark as read on a
 * discussion, for one card and for the selection bar. The stores and the hub
 * push are topic-mark-read.ts. Both load on the click, never with the page
 * (027 ci_initial_gzip_kb).
 */
import { isUnread, markTopicReadAt, openerUnseen, topicKey, topicUnread } from './read-cursor.mjs'

/** The hub's largest page of GET /v1/view/topics (viewLimitMax), and how many pages one channel may take. */
const PAGE = 200
const PAGES_MAX = 100

/**
 * The reply totals of discussions this page has not loaded ("Select all
 * matching" under a title filter names a task and its channel, no count):
 * the topic list's own rows, read per channel until each asked one is found.
 * One the list does not hold (archived meanwhile, no access), or whose
 * channel cannot be read, is absent: the caller refuses it.
 *
 * @param {(q: { channel: string, limit: number, before?: string }) => Promise<{ topics: { task_id: string, count: number, last_ts: string }[], next?: string | null }>} listTopics
 * @param {{ task_id: string, channel: string }[]} picks
 * @returns {Promise<Map<string, { total: number, lastTs: string }>>} task id -> replies (the opening message left out) and last activity
 */
export async function readTotals(listTopics, picks) {
  const want = new Map()
  for (const p of picks) want.set(p.channel, (want.get(p.channel) || new Set()).add(p.task_id))
  const out = new Map()
  for (const [channel, ids] of want) {
    try {
      await readChannelTotals(listTopics, channel, ids, out)
    } catch {
      /* this channel's discussions stay absent: the bar names them as not done and keeps them ticked */
    }
  }
  return out
}

async function readChannelTotals(listTopics, channel, ids, out) {
  let before
  for (let i = 0; i < PAGES_MAX && ids.size; i++) {
    const page = await listTopics({ channel, limit: PAGE, before })
    for (const t of page.topics || []) {
      if (ids.delete(t.task_id)) out.set(t.task_id, { total: Math.max(0, (Number(t.count) || 0) - 1), lastTs: String(t.last_ts || '') })
    }
    if (!page.next) return
    before = page.next
  }
}

/**
 * Does the discussion hold something new for the reader? The card's own rule
 * (topicCounts: unread replies, the unseen opening message, the hub's t:
 * key). One the page has not loaded has no opening row; with no mark of its
 * own it is new when it moved after the channel's mark, as its card would be
 * once loaded (topic-seed.mjs).
 *
 * @param {{ total: number, hub?: number, mark?: any, boundary?: any, opener?: any, lastTs?: string, self?: string }} t
 */
export function topicHasNew({ total, hub = 0, mark = null, boundary = null, opener = null, lastTs = '', self = '' }) {
  if (Number(hub) > 0 || topicUnread(total, mark) > 0) return true
  if (opener) return openerUnseen(opener, mark, boundary, self)
  const at = mark && mark.ts ? mark : boundary
  return Boolean(lastTs && at && at.ts && !Number.isFinite(mark && mark.count)) && isUnread({ ts: lastTs }, at)
}

/**
 * The cursors with every discussion of `reads` marked read at its total: the
 * mark opening it writes (markTopicReadAt), all in one copy of the map.
 *
 * @param {Record<string, any>} cursors
 * @param {{ taskId: string, total: number }[]} reads
 * @param {() => Date} [now]
 */
export function markTopicsReadAt(cursors, reads, now) {
  const next = { ...(cursors || {}) }
  for (const r of reads) {
    const key = topicKey(r.taskId)
    if (key) Object.assign(next, markTopicReadAt(next[key] ? { [key]: next[key] } : {}, r.taskId, r.total, '', now))
  }
  return next
}
