import { defineStore } from 'pinia'
import { useSpoolApi } from '~/composables/useSpoolApi'
import { useLive } from '~/composables/useLive'
import { useMentionPoke } from '~/composables/useMentionPoke'
import { currentPageSize } from '~/composables/usePageSize'
import { createSendQueue, isNetworkFailure, isOffline, offlineError, heldMsgId, retryWith, secondTry } from '~/utils/offline-queue.mjs'
import { isChunkLoadError, quietChunk } from '~/utils/chunk-reload'
import {
  applyChannelFrame,
  belongsTo,
  channelFollow,
  channelView,
  dmFollow,
  dropFromTotals,
  catchUpQuery,
  mergeCatchUp,
  mergeTopicTotals,
  channelSlug,
  dmActivity,
  dmReadParams,
  feedRow,
  followPlan,
  mergeLive,
  noteActivity,
  orderChannels,
  rootsByTask,
  topicReplyIndex,
  topicRepliesIn,
  topLevel,
} from '~/utils/channel-feed-core.mjs'
import { loadCursors, readMap } from '~/utils/read-cursor.mjs'
import { useNotificationStore } from '~/stores/notification'
import { pendingRow, withoutMsg } from '~/utils/feed-core.mjs'
import { applyEdit } from '~/utils/msg-apply.mjs'
import { applyReactions as patchReactions } from '~/utils/emoji-core.mjs'
import { withSessionRetry } from '~/utils/live-follow-core.mjs'
import { fillShortList, moreToLoad, readFirstPage, readMore, sameFeed } from '~/utils/feed-read.mjs'
import type { ChannelRow, FileRef, SpoolMessage } from '~/types/spool'
import type { FreshEvent } from '~/utils/topic-list-order.mjs'

export type { ChannelRow }

/** view-v1 §4.2 extras the sidebar reads (hub rows; mock rows lack them). */
export type ChannelInfo = ChannelRow & {
  retention_days?: number
  unread?: number
  last_ts?: string | null
  last_cursor?: string | null
}

export type FeedMessage = SpoolMessage & { count?: number, topic_row?: boolean }

/** utils/priority-place.mjs, handed in by the channel page: the initial script does not carry it */
type PriorityOrder = typeof import('~/utils/priority-place.mjs').priorityOrder

/** One page of the Msgs list when the reader never picked a page size: the
    first paint and every Load more read currentPageSize() (SPL-6933). */
export const WINDOW = 30
/** SPL-6926: at most this many older pages fill a first page shorter than one page of cards (currentPageSize(), SPL-6933). */
const FILL_PAGES = 5


/* SPL-2149: the kept copies (utils/offline-feed.mjs) load after the first page, not in the entry chunk
   (027 budget); null when that chunk did not load (the page is just not kept, nothing is read back) */
type OfflineFeed = typeof import('~/utils/offline-feed.mjs')
const offlineFeed = <T>(f: (m: OfflineFeed) => T) => import('~/utils/offline-feed.mjs').then(f).catch(() => null)

/* The store setup wires the named steps below together (r12-03): each step
   owns one concern and returns the functions the store exposes. */

/** The store's refs and the views computed from them. */
function channelState() {
  const api = useSpoolApi()
  /* the global i18n instance for the fallback error lines (a hub error keeps its own message) */
  const i18n = useNuxtApp().$i18n
  /* SPL-985: resolved at setup - after an await there is no Nuxt context */
  const mentionPoke = useMentionPoke()
  const channels = ref<ChannelInfo[]>([])
  const active = ref<string | null>(null)
  const peer = ref<string | null>(null)
  /* replaced whole on every change (mergeLive / mergeCatchUp / applyEdit ...),
     never mutated in place, so the rows need no deep proxies (CLE-35075) */
  const messages = shallowRef<FeedMessage[]>([])
  const unread = ref<Record<string, number>>({})
  const loading = ref(false)
  const error = ref<string | null>(null)
  /** spec 162 F4: the rejection behind `error`, for the notice (one failure, one journal row) */
  const errorCause = ref<unknown>(null)
  /** SPL-2149: when the open feed is the copy kept on this device (no network), the time it was read; null = from the hub */
  const offlineAt = ref<string | null>(null)
  /**
   * last activity per channel id and per DM peer label, fed by the
   * tab-wide `all` follow (plugins/spool-live.client.ts). The sidebar orders
   * both lists by it, so a message in a channel nobody has open still moves
   * that channel to the top with no refetch and no reload.
   */
  const liveAt = ref<Record<string, string>>({})
  const dmAt = ref<Record<string, string>>({})
  /**
   * The ?dm=true topic rows, each with the hub's per-peer DM counts
   * (dm_counts, against our dm_read= cursors), refreshed by loadDmActivity on
   * first paint and every reconnect. notify.client.ts turns them into the
   * per-peer DM badge "<new>/<total>" (notes.applyDms), the DM twin of the
   * hub channel unread.
   */
  const dmSeed = ref<unknown[]>([])
  /** The sidebar's channel list: newest activity first. */
  const ordered = computed(() => orderChannels(channels.value, liveAt.value) as ChannelInfo[])

  const feed = computed(() => rootsByTask(topLevel(messages.value)))
  /* 013 on /channel and /dm (X3): newest first under the Omnibox, windowed, /search filtered */
  const search = ref('')
  const visible = ref(currentPageSize())
  const lastLive = ref<FeedMessage | null>(null)
  /** view-v1 §4.3 cursor for the next older topic page; null = none left. */
  const olderCursor = ref<string | null>(null)
  /* SPL-1008: the hub's { count, last_ts } per topic, from every page read (topicReplies) */
  const totals = ref<Record<string, { count: number, last_ts: string }>>({})
  const loadingOlder = ref(false)
  const prio = priorityState(api, active, peer, totals)
  /* SPL-9668: the topics of the pages read, as the hub gave them. While older pages are left, a card
     past them (a live message, a changed priority) waits: Load more draws it in its page. */
  const paged = shallowRef<Record<string, { count: number, last_ts: string }>>({})
  const byPriority = shallowRef<PriorityOrder | null>(null)
  const order = computed(() => {
    const [dir, put] = [prio.hubDir.value, byPriority.value]
    const o = { priorityFor: prio.priorityFor, totals: totals.value, paged: olderCursor.value ? paged.value : null }
    return dir && put ? (rows: FeedMessage[]) => put(rows, { dir, ...o }) : undefined
  })
  const view = computed(() => channelView(messages.value, { search: search.value, visible: visible.value, order: order.value }))
  const newestFirst = computed(() => view.value.rows as FeedMessage[])
  /* SPL-6926: the short-list fill stopped at its page cap with a cursor left */
  const fillCapped = ref(false)
  const hasOlder = computed(() => moreToLoad({
    hidden: view.value.hasOlder, cursor: olderCursor.value, shown: view.value.rows.length, page: currentPageSize(),
    searching: Boolean(search.value.trim()), capped: fillCapped.value || view.value.waiting,
  }))
  return {
    api, i18n, mentionPoke, channels, active, peer, messages, unread, loading, error, errorCause, offlineAt, liveAt, dmAt, dmSeed,
    ordered, feed, search, visible, lastLive, olderCursor, paged, byPriority, totals, loadingOlder, view, newestFirst, hasOlder, fillCapped, ...prio,
  }
}

/**
 * SPL-9668 (owner, t1 8359ccff msg 5efe624f): a channel's list sorted by
 * Priority is paged by the hub in that order. `listDir` is the direction asked
 * for ('' = another sort), `hubDir` the one the open feed reads in: a DM and
 * #issues keep their own order, so there Priority sorts the loaded rows only.
 */
function priorityState(api: ReturnType<typeof useSpoolApi>, active: Ref<string | null>, peer: Ref<string | null>, totals: Ref<Record<string, { count: number, last_ts: string }>>) {
  const listDir = ref<'asc' | 'desc' | ''>('')
  const hubDir = computed(() => (!peer.value && active.value !== 'issues' && listDir.value) || undefined)
  /* the client's kept value is not reactive: a set or a live frame counts here */
  const noted = ref(0)
  if (import.meta.client) api.onTopicPriority(() => { noted.value++ })
  /* spec 150 B6: the hub's priority 1..5, the last one a read, a set or a live
     frame gave; undefined when none did (the topic list reads 3) */
  function priorityFor(taskId: string): number | undefined {
    void noted.value
    return api.topicPriorityOf(taskId) ?? (totals.value[taskId] as { priority?: number } | undefined)?.priority
  }
  return { listDir, hubDir, priorityFor }
}

export type ChannelState = ReturnType<typeof channelState>
type Follow = ReturnType<typeof followSteps>
type Outbox = ReturnType<typeof outboxSteps>
type Counts = ReturnType<typeof countSteps>

/** The live socket's subscriptions and the sidebar's activity order. */
function followSteps(s: ChannelState) {
  const { api, feed, active, peer, liveAt, dmAt } = s
  const followed = new Set<string>()
  let followedChannel = ''
  let followedPeer = ''

  /** Live: subscribe the socket to every topic on screen, drop the ones that left. */
  function follow() {
    if (api.mock || !import.meta.client) return
    const live = useLive()
    const client = live.ensure()
    if (!client) return
    const want = feed.value.map((m) => String(m.task_id || ''))
    const plan = followPlan(followed, want, live.lobbyTaskId.value)
    for (const t of plan.add) { client.subscribe(t); followed.add(t) }
    for (const t of plan.drop) { client.unsubscribe(t); followed.delete(t) }
    /* the open channel itself, so a root someone else starts there arrives live (H4) */
    const c = channelFollow(followedChannel, { channel: active.value, peer: peer.value })
    if (c.unsub) client.unsubscribeChannel(c.unsub)
    if (c.sub) client.subscribeChannel(c.sub)
    followedChannel = c.next
    /* the open DM, so a new DM root either side starts arrives live (013 US7, wui-live-ws v0.5) */
    const d = dmFollow(followedPeer, { peer: peer.value })
    if (d.unsub) client.unsubscribePeer(d.unsub)
    if (d.sub) client.subscribePeer(d.sub)
    followedPeer = d.next
  }

  function key() {
    return peer.value ? `dm:${peer.value}` : `ch:${active.value || ''}`
  }

  /**
   * one live frame into the sidebar's order. Called for EVERY frame
   * of the tenant, not only the open view's (ingestLive keeps that filter).
   */
  function noteLive(m: Record<string, unknown>, self = '') {
    const next = noteActivity({ channels: liveAt.value, peers: dmAt.value }, m, self)
    if (next.channels !== liveAt.value) liveAt.value = next.channels
    if (next.peers !== dmAt.value) dmAt.value = next.peers
  }

  return { follow, key, noteLive }
}

/** The sidebar's channel rows: a live frame, delete, archive and unarchive. */
function channelRowSteps(s: ChannelState) {
  const { api, channels } = s
  /** a channel created anywhere in the tenant (hub `channel` frame). */
  /** A live `channel` or `channel_deleted` frame (applyChannelFrame). */
  function addChannel(frame: Record<string, unknown>) {
    channels.value = applyChannelFrame(channels.value, frame) as ChannelInfo[]
  }

  /** SPL-72: DELETE /v1/channels/{channel}, then drop the row here at once. */
  async function deleteChannel(id: string) {
    await withSessionRetry(api, () => api.deleteChannel(id))
    addChannel({ type: 'channel_deleted', channel: id })
  }

  /** rdb 0092: archive a channel, then drop the row here at once. */
  async function archiveChannel(id: string) {
    await withSessionRetry(api, () => api.archiveChannel(id))
    addChannel({ type: 'channel_deleted', channel: id })
  }

  /** rdb 0092: unarchive a channel; the row comes back with the hub's answer. */
  async function unarchiveChannel(id: string) {
    const row = await withSessionRetry(api, () => api.unarchiveChannel(id))
    if (row && row.channel_id) {
      addChannel({ type: 'channel', ...row })
    }
  }

  return { addChannel, deleteChannel, archiveChannel, unarchiveChannel }
}

/** The sidebar's channel list and the DM order. */
function sidebarSteps(s: ChannelState, d: { selectChannel: (name: string) => Promise<void> }) {
  const { api, i18n, channels, dmAt, dmSeed } = s
  const { selectChannel } = d
  const channelRows = channelRowSteps(s)

  /**
   * the last DM per peer, so the DM list is ordered by activity on
   * the first paint too (live frames keep it fresh afterwards). A hub without
   * the route, or a closed door, leaves the previous map alone.
   */
  async function loadDmActivity(self = '') {
    if (api.mock) return
    try {
      /* DB payload cut 1 (audit 2026-10-02): the hub counts each DM's per-peer
         unread against our dm_read= cursors and its total (dm_counts), so the
         same read orders the list and seeds the badges (notes.applyDms) with
         no message inlined — it used to pull 50 envelopes per DM topic. */
      const dmRead = dmReadParams(loadCursors()) as string[]
      const page = await withSessionRetry(api, () => api.listTopics({ dm: true, limit: 50, dmCounts: true, dmRead }))
      dmAt.value = { ...dmAt.value, ...dmActivity(page.topics, self) }
      dmSeed.value = page.topics
    } catch {
      /* the sidebar still lists peers; only the order falls back to a-z */
    }
  }

  /** Live: send read=<ch>~<cursor> so the hub counts unread per reader (channels-v1 §5.2). */
  async function loadChannels() {
    const read: Record<string, string> = api.mock ? {} : readMap(loadCursors()) as Record<string, string>
    /* a member's first read of a fresh page flips the door to the session cookie (010 FR-009), as the lobby does */
    try {
      channels.value = await withSessionRetry(api, () => api.listChannels({ read })) as ChannelInfo[]
    } catch (e) {
      /* SPL-2149: no network - the list this device read last, if any */
      const kept = await offlineFeed((m) => m.keptChannelRows(api.tenant, e)) as ChannelInfo[] | null
      if (!kept) throw e
      if (!channels.value.length) channels.value = kept
      return
    }
    const rows = channels.value
    void offlineFeed((m) => m.saveChannels(api.tenant, rows))
  }

  async function createChannel(name: string, description = '') {
    const slug = channelSlug(name)
    if (!slug) throw new Error(i18n.t('sidebar.channel_name_required'))
    const row = await withSessionRetry(api, () => api.createChannel({ channel_id: slug, name, description }))
    const id = String(row.channel_id || slug)
    await loadChannels()
    await selectChannel(id)
    return { ...row, channel_id: id }
  }

  return { ...channelRows, loadDmActivity, loadChannels, createChannel }
}

/** The Msgs window: search, and Load more over the held rows and older pages. */
function viewSteps(s: ChannelState, d: Pick<Follow, 'follow'>) {
  const { api, i18n, messages, totals, error, errorCause, search, visible, lastLive, olderCursor, paged, loadingOlder, view, fillCapped } = s
  const { follow } = d
  function resetView() {
    search.value = ''
    visible.value = currentPageSize()
    lastLive.value = null
    olderCursor.value = null
    fillCapped.value = false
  }

  /**
   * Load more: reveal the next older window of rows already held, then
   * fetch the next §4.3 topic page (`before=<next>`), append older rows at
   * the BOTTOM (storage stays oldest-first; channelView sorts newest-first),
   * de-duplicated by msg_id. Stops when `next` is null.
   */
  /* SPL-6926: `reveal` false = the short-list fill (fillStep): read the next page, keep the window */
  async function loadOlder(reveal = true) {
    if (reveal && view.value.hasOlder) {
      visible.value += currentPageSize()
      return
    }
    if (!olderCursor.value || loadingOlder.value) return
    loadingOlder.value = true
    /* SPL-5250: an older page of a feed left behind (or opened again since) changes nothing here */
    const before = olderCursor.value || undefined
    try {
      await readMore(s, {
        read: (where: { channel?: string, peer?: string }) => withSessionRetry(api, () => api.listMessages({ ...where, limit: currentPageSize(), before })),
        land: (page: Awaited<ReturnType<typeof api.listMessages>>) => {
          const incoming = (page.messages || []).map(feedRow) as unknown as FeedMessage[]
          const seen = new Set(messages.value.map((m) => m.msg_id))
          const add = incoming.filter((m) => m.msg_id && !seen.has(m.msg_id))
          if (add.length) messages.value = [...messages.value, ...add]
          totals.value = mergeTopicTotals(totals.value, page.totals)
          olderCursor.value = page.next || null
          paged.value = { ...paged.value, ...page.totals }
          if (reveal) visible.value += currentPageSize()
          follow()
        },
        fail: (e: unknown) => {
          error.value = e instanceof Error ? e.message : i18n.t('feed.error.load_older_failed')
          errorCause.value = e
          olderCursor.value = null
        },
      })
    } finally {
      loadingOlder.value = false
    }
  }

  function setSearch(q: string) {
    search.value = q
    visible.value = currentPageSize()
  }

  return { resetView, loadOlder, setSearch }
}

/**
 * SPL-6926: a first page of fewer cards than one page (currentPageSize()) that still carries a
 * cursor reads the older pages (at most FILL_PAGES) until the list holds a
 * full page or the hub names none, so Load more never sits under a short
 * list with nothing behind it (moreToLoad in channelState).
 */
function fillStep(s: ChannelState, loadOlder: (reveal?: boolean) => Promise<void>) {
  const { active, peer, olderCursor, view, fillCapped } = s
  return async function fillFirstPage() {
    fillCapped.value = false
    const where = { channel: active.value || undefined, peer: peer.value || undefined }
    fillCapped.value = await fillShortList({
      cursor: () => olderCursor.value,
      cards: () => view.value.rows.length,
      same: () => sameFeed(where, s),
      readOlder: () => loadOlder(false),
    }, { page: currentPageSize(), maxPages: FILL_PAGES })
  }
}

/**
 * A first page of the open feed: `rows` (the hub's, or a kept copy), plus the
 * sends not on the hub yet. 080 T006: a send held for the network - keep its
 * row; SPL-2026: so is one still waiting for its ack (the mock's 4 s poll ran over it).
 */
function withHeld(s: ChannelState, queue: Outbox['queue'], rows: unknown[]) {
  const { active, peer, messages } = s
  const fresh = rows.map(feedRow) as unknown as FeedMessage[]
  const inFlight = (m: FeedMessage) => (m.waiting ? queue.has(m.msg_id) : Boolean(m.pending) && belongsTo(m, { channel: active.value, peer: peer.value }))
  const held = messages.value.filter((m) => inFlight(m) && !fresh.some((f) => f.msg_id === m.msg_id))
  return [...fresh, ...held]
}

/** Opening a channel or DM, its first page, and the catch-up after a reconnect. */
function pageSteps(s: ChannelState, d: Pick<Follow, 'follow'> & Pick<Outbox, 'queue'> & { resetView: () => void, fillFirstPage: () => Promise<void> }) {
  const { api, i18n, active, peer, messages, unread, error, errorCause, totals } = s
  const { follow, queue, resetView, fillFirstPage } = d
  async function selectChannel(name: string) {
    if (active.value !== name || peer.value) resetView()
    peer.value = null
    active.value = name
    noteFresh({ type: 'channel', channel: name }) /* spec 189 D2: another channel ends the pin */
    unread.value[name] = 0
    await refresh()
  }

  async function selectDm(id: string) {
    if (peer.value !== id) resetView()
    active.value = null
    peer.value = id
    noteFresh({ type: 'channel', channel: '' })
    unread.value[`dm:${id}`] = 0
    await refresh()
  }

  /* SPL-5037: `background` is the mock tenant's poll. It re-reads a feed already
     on screen, so it leaves `loading` alone: both empty states are gated on it,
     and a flip unmounts their buttons for the length of the read.
     SPL-5250: a read that returns after the open feed changed changes nothing. */
  async function refresh({ background = false } = {}) {
    const kept = (rows: unknown[]) => withHeld(s, queue, rows)
    await readFirstPage(s, {
      read: (where: { channel?: string, peer?: string }) => withSessionRetry(api, () => api.listMessages({ ...where, limit: currentPageSize() })),
      withHeld: kept,
      keep: (where: unknown, page: unknown) => { void offlineFeed((m) => m.keepPage(api.tenant, where, page)) },
      showKept: (e: unknown, where: unknown) => offlineFeed((m) => m.showKept(s, kept, e, where)),
      follow,
      failed: (e: unknown) => e instanceof Error ? e.message : i18n.t('feed.error.load_failed'),
    }, { background })
    /* SPL-6926: not awaited - the first page is on screen; the fill only reads behind it */
    if (!background) void fillFirstPage()
  }

  /**
   * After a socket reconnect (013 US7 FR-015): re-read the first page and
   * merge it by msg_id, so older pages already loaded and pending sends stay.
   */
  /* R2-2: the hub's `sync` cursor from the last catch-up of this feed */
  let catchUpSync = { key: '', cursor: '' }
  async function catchUp() {
    if (api.mock) return refresh()
    const key = `${active.value || ''}|${peer.value || ''}`
    /* R2-2: only the topics changed after the newest row held (or the last
       sync); the hub answers the full page when it cannot vouch for a delta */
    const q = catchUpQuery(messages.value, catchUpSync.key === key ? catchUpSync.cursor : '')
    /* SPL-5250: a catch-up of a feed left behind (or opened again since) changes nothing */
    await readMore(s, {
      read: (where: { channel?: string, peer?: string }) => withSessionRetry(api, () => api.listMessages({ ...where, limit: 50,
        ...(q ? { changedSince: q.since, rx: q.rx } : {}) })),
      land: (page: Awaited<ReturnType<typeof api.listMessages>>) => {
        catchUpSync = { key, cursor: page.sync || '' }
        const fresh = (page.messages || []).map(feedRow) as unknown as FeedMessage[]
        messages.value = mergeCatchUp(messages.value, fresh,
          { delta: page.delta === true, goneTasks: page.goneTasks, goneMsgs: page.goneMsgs, sinceAt: q ? q.sinceAt : '' }) as FeedMessage[]
        totals.value = mergeTopicTotals(totals.value, page.totals)
        follow()
      },
      fail: (e: unknown) => {
        error.value = e instanceof Error ? e.message : i18n.t('feed.error.catch_up_failed')
        errorCause.value = e
      },
    })
  }

  return { selectChannel, selectDm, refresh, catchUp }
}

/**
 * SPL-9668: the list is sorted by Priority (`dir`) or not (''). A cursor holds
 * for one order only, so the open channel is read again from its first page.
 */
function orderStep(s: ChannelState, refresh: () => Promise<void>) {
  const { active, visible, olderCursor, byPriority, listDir, hubDir } = s
  return async function setListDir(dir: 'asc' | 'desc' | '', order: PriorityOrder) {
    byPriority.value = order
    const was = hubDir.value
    listDir.value = dir
    if (hubDir.value === was || !active.value) return
    olderCursor.value = null
    visible.value = currentPageSize()
    await refresh()
  }
}

/** Edits, reactions, deletes and live frames on the rows this feed holds. */
function rowSteps(s: ChannelState, d: Pick<Follow, 'follow'>) {
  const { api, active, peer, messages, totals, lastLive, hubDir } = s
  const { follow } = d
  /**
   * a message this store holds was edited — here, or in another
   * session via a `message_edited` frame. applyEdit replaces it at its index
   * and never re-sorts (FR-ED-009: an edit does not move the message), and
   * ignores a msg_id this feed does not hold.
   */
  function applyEdited(row: unknown) {
    messages.value = applyEdit(messages.value, row) as FeedMessage[]
  }

  /** An emoji was added or removed on a row this feed holds. */
  function applyReactions(update: unknown) {
    messages.value = patchReactions(messages.value, update) as FeedMessage[]
  }

  /** A deleted message leaves this feed. A msg_id it does not hold is a no-op. */
  function drop(msgId: string) {
    const id = String(msgId || '')
    const gone = messages.value.find((m) => m.msg_id === id)
    if (!id || !gone) return
    totals.value = dropFromTotals(totals.value, gone)
    messages.value = withoutMsg(messages.value, id) as FeedMessage[]
  }

  /** One live WS message (useSpoolEvents): no poll in live mode. */
  function ingestLive(m: Record<string, unknown>) {
    if (!belongsTo(m, { channel: active.value, peer: peer.value })) return
    const before = messages.value
    messages.value = mergeLive(before, m) as FeedMessage[]
    if (messages.value !== before) lastLive.value = m as unknown as FeedMessage
    follow()
    placeTopic(String(m.task_id || ''))
  }

  /** SPL-9668: under Priority a topic no page brought (new, or past the pages
      read) is read on its own: its card and its priority put it in its place. */
  function placeTopic(id: string) {
    if (!hubDir.value || !id || totals.value[id]) return
    void import('~/stores/channel-place').then((m) => m.placeTopic(s, id, follow))
      .catch(() => { /* the chunk did not load: the topic's next message or frame asks again */ })
  }

  /** SPL-9668: a live `topic_priority` frame moves the topic's card, or brings it. */
  function applyPriority(f: Record<string, unknown>) {
    const id = String(f.task_id || '')
    api.noteTopicPriority(id, f.priority)
    if (belongsTo(f, { channel: active.value, peer: peer.value })) placeTopic(id)
  }

  return { applyEdited, applyReactions, drop, ingestLive, applyPriority }
}

/** Sends held for the network, and picked files turned into wire refs. */
function outboxSteps(s: ChannelState) {
  const { api, messages } = s
  /**
   * 080 T006 (FR-009): sends that failed for network reasons, by msg_id. Each
   * keeps its pending row marked `waiting`; reconnect / `online` sends them
   * again with the same msg_id (utils/offline-queue.mjs). One the hub then
   * refuses for good is handed to TopBar (`queueFailure`) with its text.
   */
  const queueFailure = ref<{ err: unknown, text: string, msgId: string, topicId?: string, channelId?: string } | null>(null)
  /* 014 §3.2 (t1 894678f1): a send the hub posted to the topic instead of a
     retired agent seat; TopBar shows it as a note under the box. Set by every
     store that sends a frame (this one and stores/live.ts). */
  const sendNote = ref<{ key: string, params: { retired: string } } | null>(null)
  const heldText = new Map<string, { text: string, topicId?: string, channelId?: string }>()
  /* spec 186 4.4: a multicast copy held for the network reports its end to the dialog, not to TopBar */
  const mcHooks = new Map<string, (r: McOutcome) => void>()
  const queue = createSendQueue({
    stillOffline: (err) => isNetworkFailure(err, { offline: isOffline(), socket: api.mock ? 'open' : String(useLive().state.value) }),
    onFail: (msgId, err) => {
      messages.value = withoutMsg(messages.value, msgId) as FeedMessage[]
      const held = heldText.get(msgId)
      heldText.delete(msgId)
      const mc = mcHooks.get(msgId)
      mcHooks.delete(msgId)
      if (mc) return mc({ state: 'refused', error: errToken(err) })
      if (held) queueFailure.value = { err, msgId, ...held }
    },
  })
  if (import.meta.client) {
    window.addEventListener('online', () => { void queue.drain() })
    useLive().onReconnected(() => { void queue.drain() })
  }

  /** Keep a send for the network: its row stays, marked waiting, until `resend` lands. */
  function holdForNetwork(msgId: string, row: FeedMessage | null, ctx: { text: string, topicId?: string, channelId?: string }, resend: () => Promise<unknown>) {
    if (row) messages.value = mergeLive(withoutMsg(messages.value, msgId), { ...row, pending: true, waiting: true }) as FeedMessage[]
    heldText.set(msgId, ctx)
    queue.hold(msgId, async () => {
      await resend()
      heldText.delete(msgId)
    })
  }

  return { queueFailure, sendNote, queue, holdForNetwork, mcHooks }
}

/** Spec 189 B2: tell the tab's fresh-topics state (composables/useFreshTopics)
    of a channel switch or an own send. A dynamic import: the store is on the
    initial script and the state is not (ci_initial_gzip_kb); the feed that
    reads the state has loaded it already. */
function noteFresh(ev: FreshEvent) {
  if (import.meta.client) void import('~/composables/useFreshTopics').then((m) => m.useFreshTopics().note(ev))
}




/** One copy of a multicast: its target topic, the topic's channel and the copy's own msg_id. */
export type McCopy = { task_id: string, channel: string, msg_id: string }
/** Where one copy ended: acked, held for the network (it goes again on reconnect), or refused. */
export type McOutcome = { state: 'sent' | 'waiting' | 'refused', error?: string }
/** sendMulticast's arguments: the text, the file refs (uploaded once), the shared mc_id, the copies, and the per-copy report. */
export type McSend = { text: string, files: FileRef[], mcId: string, copies: McCopy[], onResult: (msgId: string, r: McOutcome) => void }

function errToken(e: unknown): string {
  const x = e as { token?: string, message?: string } | null
  return String(x?.token || x?.message || 'error')
}


/** What the send path (stores/channel-send.ts) takes from the store's other steps. */
export type SendDeps = Pick<Follow, 'follow'> & Omit<Outbox, 'queueFailure'> & Pick<Counts, 'repliesFor'>
  & { noteFresh: typeof noteFresh, errToken: typeof errToken }
type SendSteps = ReturnType<typeof import('~/stores/channel-send').channelSendSteps>

/**
 * SPL-7333: send, sendMulticast and uploadFiles load stores/channel-send.ts
 * with their first call: the store is on the initial script and nothing sends
 * at first paint (027 ci_initial_gzip_kb). A failed chunk load is asked
 * again on the next call. A send whose chunk did not load (offline before
 * its prefetch landed, a deploy in between) is held in the outbox queue as a
 * waiting row and sent under that msg_id once the chunk loads (080 T006).
 * SPL-9724: the first failure is quiet (a reload with no network loses the
 * row); the second try, once the site answers, is not, so a tab whose chunk a
 * deploy removed still reloads. The first load that works sends what is held.
 */
function lazySendSteps(s: ChannelState, d: SendDeps) {
  let steps: Promise<SendSteps> | null = null
  const load = (quiet = false) => {
    if (!steps) {
      steps = import('~/stores/channel-send').then((m) => m.channelSendSteps(s, d), (e) => { steps = null; throw e })
      if (quiet) void quietChunk(steps)
      steps.then(() => d.queue.drain(), () => { /* the caller has the error */ })
    }
    return steps
  }
  return {
    send: async (...a: Parameters<SendSteps['send']>) => {
      const [text, topicId, , channelId, isParent] = a
      let st: SendSteps
      try { st = await load(true) } catch (e) {
        if (!isChunkLoadError(e)) throw e
        const msgId = heldMsgId(text)
        const row = pendingRow({ msg_id: msgId, task_id: topicId || msgId, from: useLive().identity.value, to: '@channel', body: text, channel: channelId || s.active.value, is_parent: isParent === 0 ? 0 : 1 }) as unknown as FeedMessage
        d.holdForNetwork(msgId, !channelId || channelId === s.active.value ? row : null, { text, topicId, channelId }, async () => {
          if (isOffline()) throw offlineError()
          const again = await secondTry(load, isChunkLoadError)
          retryWith(msgId, text)
          /* SPL-7333 W1: a send that answered `waiting` held this msg_id
             again; it stays held (and its text kept) for the next reconnect */
          if ((await again.send(...a) as { waiting?: boolean }).waiting) throw offlineError()
        })
        if (!isOffline()) void d.queue.drain()
        return { ...row, waiting: true }
      }
      return st.send(...a)
    },
    sendMulticast: async (a: McSend) => (await load()).sendMulticast(a),
    uploadFiles: async (files?: unknown[]) => (await load()).uploadFiles(files),
  }
}

/** The reply count and the unread replies a topic card shows. */
function countSteps(s: ChannelState) {
  const { messages, totals } = s
  /* one pass over the held rows per change, read by every card (CLE-35075) */
  const replyIndex = computed(() => topicReplyIndex(messages.value))
  function repliesFor(taskId: string) {
    return topicRepliesIn(replyIndex.value, taskId, totals.value[taskId])
  }
  /* CLE-77804 (topic 35053f95): unread replies for this topic = current total
     minus what the reader had seen when they last opened it (0 if never opened,
     so an untouched topic shows a plain total). Spec 079 FR-005: the topic
     card keeps reading this, not useUnread().rowOf('t:' + id) - the hub keys
     let a ch: mark cover a topic's replies (062 FR-006), which would zero the
     card on opening the channel and undo CLE-77930 (owner, t1 bf737f3f). */
  function unreadFor(taskId: string) {
    return useNotificationStore().topicUnread(taskId, repliesFor(taskId))
  }
  return { repliesFor, unreadFor }
}

export const useChannelStore = defineStore('channel', () => {
  const s = channelState()
  const { follow, ...live } = followSteps(s)
  const { queue, holdForNetwork, mcHooks, ...outbox } = outboxSteps(s)
  const counts = countSteps(s)
  const { resetView, ...view } = viewSteps(s, { follow })
  const fillFirstPage = fillStep(s, view.loadOlder)
  const page = pageSteps(s, { follow, queue, resetView, fillFirstPage })
  const sends = lazySendSteps(s, { follow, holdForNetwork, queue, mcHooks, sendNote: outbox.sendNote, repliesFor: counts.repliesFor, noteFresh, errToken })
  /* the steps share these; the store never exposed them */
  const { api, i18n, mentionPoke, visible, olderCursor, paged, byPriority, totals, view: rowsView, fillCapped, listDir, ...state } = s
  return {
    ...state,
    /** the hub names older pages not read yet (hasOlder is the Load more button's rule) */
    olderLeft: computed(() => Boolean(olderCursor.value)),
    ...live,
    ...outbox,
    ...view,
    ...page,
    setListDir: orderStep(s, page.refresh),
    ...counts,
    ...sidebarSteps(s, page),
    ...rowSteps(s, { follow }),
    ...sends,
  }
})
