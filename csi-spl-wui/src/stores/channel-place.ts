/**
 * SPL-9668 (spec 150 3.2): one topic of the open channel, read on its own.
 *
 * Sorted by Priority the hub pages the list in that order, so a live message
 * or a changed priority may name a topic no page has brought yet. Its lines,
 * its card and its priority are read here once and join the held rows; the
 * list's sort then puts the card in its place.
 *
 * SPL-9758: a topic read with nothing to place (archived, or no line in this
 * channel) is remembered, so its next message does not read it again; one
 * whose read failed waits a growing pause. The memory ends when the feed is
 * read again (another channel or sort, a reload); a reconnect ends what was
 * found empty; a restore or a move of the topic ends its own entry.
 *
 * Lazy (stores/channel.ts imports it with import()): the store is on the
 * initial script (027 ci_initial_gzip_kb).
 */
import { useLive } from '~/composables/useLive'
import { currentPageSize } from '~/composables/usePageSize'
import type { ChannelState, FeedMessage } from '~/stores/channel'
import { belongsTo, feedRow, mergeCatchUp, mergeTopicTotals } from '~/utils/channel-feed-core.mjs'
import { generation, readMore } from '~/utils/feed-read.mjs'
import { countsBackoffMs } from '~/utils/flow-counts-gate.mjs'
import { withSessionRetry } from '~/utils/live-follow-core.mjs'
import { withCard } from '~/utils/topic-card-read.mjs'

/** The topics remembered per channel store; the oldest leaves first. */
export const PLACE_MEMORY = 500

/* `until`: no read before this time (Infinity: nothing to place); `fails`: failed reads in a row */
type Skip = { until: number, fails: number }
type Memory = { gen: number, skips: Map<string, Skip> }

const memories = new WeakMap<ChannelState, Memory>()
/* the reads in flight, so a burst of messages in one topic asks once */
const reading = new Set<string>()
/* the topics restored or moved while their read was in flight: its answer may be the old one */
const changed = new Set<string>()

/* the frames that may bring a topic into the channel, next to a restore */
const MOVES = new Set(['topic_moved', 'message_moved', 'topic_merged', 'topic_unmerged'])
const nothing = (k?: Skip) => k?.until === Infinity

/** The memory of the feed on screen: a feed read again since starts an empty one. */
function memoryOf(s: ChannelState, follow: () => void): Memory {
  const gen = generation(s)
  let m = memories.get(s)
  if (!m) {
    m = { gen, skips: new Map() }
    memories.set(s, m)
    listen(s, m, follow)
  }
  if (m.gen !== gen) {
    m.gen = gen
    m.skips.clear()
  }
  return m
}

/** What makes a remembered topic worth a read again, before its next message. */
function listen(s: ChannelState, m: Memory, follow: () => void) {
  const live = useLive()
  live.onTopic((f) => {
    const back = f.type === 'topic_archived' ? f.archived === false : MOVES.has(String(f.type))
    if (!back) return
    for (const id of new Set([f.task_id, f.from_task].map((t) => String(t || '')))) {
      if (reading.has(id)) changed.add(id)
      else if (m.skips.delete(id)) void placeTopic(s, id, follow)
    }
  })
  /* the frames sent while the socket was down are lost; a pause after a failed read stays */
  live.onReconnected(() => {
    for (const id of reading) changed.add(id)
    for (const [id, k] of m.skips) if (nothing(k)) m.skips.delete(id)
  })
}

function remember(m: Memory, id: string, k: Skip) {
  m.skips.delete(id)
  m.skips.set(id, k)
  if (m.skips.size > PLACE_MEMORY) m.skips.delete(m.skips.keys().next().value as string)
}

/** The Flow badge's steps, each from half to the whole of it, so the tabs do not ask in step. */
function pauseMs(fails: number) {
  const d = countsBackoffMs(fails)
  return d / 2 + Math.random() * (d / 2)
}

export async function placeTopic(s: ChannelState, id: string, follow: () => void) {
  if (!s.hubDir.value || s.totals.value[id]) return
  const memory = memoryOf(s, follow)
  const was = memory.skips.get(id)
  if (reading.has(id) || (was && Date.now() < was.until)) return
  reading.add(id)
  const { api, active, messages, totals } = s
  try {
    await readMore(s, {
      read: () => withSessionRetry(api, async () => {
        const page = await api.getTopic(id, { order: 'desc', limit: currentPageSize() })
        return page.next ? withCard(api, page) : page
      }),
      land: (page: Awaited<ReturnType<typeof api.getTopic>>) => {
        const rows = (page.messages || []).filter((m) => belongsTo(m, { channel: active.value }))
        if (page.archived_at || !rows.length) return remember(memory, id, { until: Infinity, fails: 0 })
        memory.skips.delete(id)
        messages.value = mergeCatchUp(messages.value, rows.map(feedRow) as unknown as FeedMessage[])
        totals.value = mergeTopicTotals({ [id]: { count: 0, last_ts: '' } }, totals.value)
        follow()
      },
      /* the message itself is in the list; only its card's place waits for the read after the pause */
      fail: () => {
        const fails = (was?.fails || 0) + 1
        remember(memory, id, { until: Date.now() + pauseMs(fails), fails })
      },
    })
  } finally {
    reading.delete(id)
  }
  if (changed.delete(id) && nothing(memory.skips.get(id))) {
    memory.skips.delete(id)
    await placeTopic(s, id, follow)
  }
}
