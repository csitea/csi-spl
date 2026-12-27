/**
 * SPL-9668 (spec 150 3.2): one topic of the open channel, read on its own.
 *
 * Sorted by Priority the hub pages the list in that order, so a live message
 * or a changed priority may name a topic no page has brought yet. Its lines,
 * its card and its priority are read here once and join the held rows; the
 * list's sort then puts the card in its place.
 *
 * Lazy (stores/channel.ts imports it with import()): the store is on the
 * initial script (027 ci_initial_gzip_kb).
 */
import { currentPageSize } from '~/composables/usePageSize'
import type { ChannelState, FeedMessage } from '~/stores/channel'
import { belongsTo, feedRow, mergeCatchUp, mergeTopicTotals } from '~/utils/channel-feed-core.mjs'
import { readMore } from '~/utils/feed-read.mjs'
import { withSessionRetry } from '~/utils/live-follow-core.mjs'
import { withCard } from '~/utils/topic-card-read.mjs'

/* the reads in flight, so a burst of messages in one topic asks once */
const reading = new Set<string>()

export async function placeTopic(s: ChannelState, id: string, follow: () => void) {
  if (reading.has(id)) return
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
        if (page.archived_at || !rows.length) return
        messages.value = mergeCatchUp(messages.value, rows.map(feedRow) as unknown as FeedMessage[])
        totals.value = mergeTopicTotals({ [id]: { count: 0, last_ts: '' } }, totals.value)
        follow()
      },
      /* the message itself is in the list; only its card's place waits for the next read */
      fail: () => {},
    })
  } finally {
    reading.delete(id)
  }
}
