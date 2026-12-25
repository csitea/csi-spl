/*
 * SPL-9447: Mark as read, for one discussion (its card's menu) and for the
 * ticked ones (the selection bar). It writes the mark opening the discussion
 * writes and sends it to the hub the same way, so the card, the left pane and
 * Flow drop at once, a reload keeps it and the member's other devices get it;
 * a later message counts as new again. Nothing opens. Loaded on the click.
 */
import { useFlowKeys } from '~/composables/useFlowBadge'
import type { useSpoolApi } from '~/composables/useSpoolApi'
import { useUnread } from '~/composables/useUnread'
import { useChannelStore } from '~/stores/channel'
import { useNotificationStore } from '~/stores/notification'
import type { TopicPick } from '~/stores/topicSelect'
import type { SpoolMessage } from '~/types/spool'
import { loadCursors, saveCursors } from '~/utils/read-cursor.mjs'
import { pushReads } from '~/utils/read-sync-boot'
import { markTopicsReadAt, readTotals, topicHasNew } from '~/utils/topic-mark-read-core.mjs'

type Api = ReturnType<typeof useSpoolApi>
/** A discussion to mark read, at the replies it has now. */
export type TopicRead = { taskId: string, channel: string, total: number }

/** Every one of `reads` is read: here at once, then on the hub. */
export function markTopicsRead(api: Api, reads: TopicRead[]) {
  if (!reads.length) return
  const notes = useNotificationStore()
  const { dropTopic } = useUnread()
  saveCursors(markTopicsReadAt(loadCursors(), reads))
  notes.topicRead = { ...notes.topicRead, ...Object.fromEntries(reads.map((r) => [r.taskId, r.total])) }
  for (const r of reads) dropTopic(r.taskId, r.channel)
  pushReads(api, true)
}

/** The card menu's Mark as read, at the total the card shows. */
export function markCardRead(api: Api, msg: SpoolMessage, total: number) {
  markTopicsRead(api, [{ taskId: String(msg.task_id || ''), channel: String(msg.channel || ''), total }])
}

/**
 * What the bar does with each pick: the read to write, null = nothing new in
 * it (left as it is), absent = its total could not be read. A discussion the
 * channel store holds from its opening message on has its total there.
 */
export async function planReads(api: Api, picks: TopicPick[], self: string): Promise<Map<string, TopicRead | null>> {
  const channel = useChannelStore()
  const notes = useNotificationStore()
  const held = new Map((channel.messages as SpoolMessage[]).filter((m) => m.msg_id === m.task_id).map((m) => [String(m.task_id), m]))
  const read = await readTotals(api.listTopics, picks.filter((p) => !held.has(p.task_id)))
  const cursors = loadCursors()
  const keys = useFlowKeys().value || {}
  const out = new Map<string, TopicRead | null>()
  for (const p of picks) {
    const opener = held.get(p.task_id)
    const row = read.get(p.task_id)
    if (!opener && !row) continue
    const total = opener ? channel.repliesFor(p.task_id) : row!.total
    const ch = 'ch:' + p.channel
    const isNew = topicHasNew({ total, opener, self, lastTs: row?.lastTs, hub: keys['t:' + p.task_id], mark: cursors['t:' + p.task_id], boundary: notes.boundary[ch] || cursors[ch] })
    out.set(p.task_id, isNew ? { taskId: p.task_id, channel: p.channel, total } : null)
  }
  return out
}
