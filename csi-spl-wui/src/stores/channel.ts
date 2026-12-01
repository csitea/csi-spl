import { defineStore } from 'pinia'
import { useSpoolApi } from '~/composables/useSpoolApi'
import { useLive } from '~/composables/useLive'
import { useMentionPoke } from '~/composables/useMentionPoke'
import { currentPageSize } from '~/composables/usePageSize'
import { emptySendError, isEmptySend, sendFallbackNote, sendWithResend } from '~/utils/send-failure.mjs'
import { createSendQueue, isNetworkFailure, isOffline, offlineError, takeMsgId } from '~/utils/offline-queue.mjs'
import { uploadWithFreshToken } from '~/utils/upload-retry.mjs'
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
  rowFromAck,
  parseMention,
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
import type { ChannelRow, FileRef, SendFrame, SpoolMessage } from '~/types/spool'
import type { FreshEvent } from '~/utils/topic-list-order.mjs'

export type { ChannelRow }

/** view-v1 §4.2 extras the sidebar reads (hub rows; mock rows lack them). */
export type ChannelInfo = ChannelRow & {
  retention_days?: number
  unread?: number
  last_ts?: string | null
  last_cursor?: string | null
}

type FeedMessage = SpoolMessage & { count?: number, topic_row?: boolean }

/** One page of the Msgs list when the reader never picked a page size: the
    first paint and every Load more read currentPageSize() (SPL-6933). */
export const WINDOW = 30
/** SPL-6926: at most this many older pages fill a first page shorter than one page of cards (currentPageSize(), SPL-6933). */
const FILL_PAGES = 5


/** What landed() needs of one live send (080 T006: also after a reconnect). */
type SentFrame = {
  frame: SendFrame, text: string, parentTaskId?: string, channelId?: string,
  showHere: boolean, asDm: boolean, peerId: string, channelNow: string | null, from: string,
}

/* SPL-2149: the kept copies (utils/offline-feed.mjs) load after the first page, not in the entry chunk
   (027 budget); null when that chunk did not load (the page is just not kept, nothing is read back) */
type OfflineFeed = typeof import('~/utils/offline-feed.mjs')
const offlineFeed = <T>(f: (m: OfflineFeed) => T) => import('~/utils/offline-feed.mjs').then(f).catch(() => null)

function newId() {
  return globalThis.crypto && globalThis.crypto.randomUUID ? globalThis.crypto.randomUUID() : ''
}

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
  const view = computed(() => channelView(messages.value, { search: search.value, visible: visible.value }))
  const newestFirst = computed(() => view.value.rows as FeedMessage[])
  /* SPL-6926: the short-list fill stopped at its page cap with a cursor left */
  const fillCapped = ref(false)
  const hasOlder = computed(() => moreToLoad({
    hidden: view.value.hasOlder, cursor: olderCursor.value, shown: view.value.rows.length, page: currentPageSize(),
    searching: Boolean(search.value.trim()), capped: fillCapped.value,
  }))
  return {
    api, i18n, mentionPoke, channels, active, peer, messages, unread, loading, error, errorCause, offlineAt, liveAt, dmAt, dmSeed,
    ordered, feed, search, visible, lastLive, olderCursor, totals, loadingOlder, view, newestFirst, hasOlder, fillCapped,
  }
}

type ChannelState = ReturnType<typeof channelState>
type Follow = ReturnType<typeof followSteps>
type Outbox = ReturnType<typeof outboxSteps>
type Counts = ReturnType<typeof countSteps>
type Landing = ReturnType<typeof landedSteps>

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
  const { api, i18n, messages, totals, error, errorCause, search, visible, lastLive, olderCursor, loadingOlder, view, fillCapped } = s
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

/** Edits, reactions, deletes and live frames on the rows this feed holds. */
function rowSteps(s: ChannelState, d: Pick<Follow, 'follow'>) {
  const { active, peer, messages, totals, lastLive } = s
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
  }

  return { applyEdited, applyReactions, drop, ingestLive }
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

  /**
   * a picked File is not a wire value. `stores/live.ts` POSTs each
   * one to /v1/files first and puts the returned ref on the frame; this store
   * never did, so /channel and /dm offered the attach control and then sent a
   * frame with no files at all. Measured on the deployed dev build bb20552,
   * signed in, WS frames captured and held back (n=1 per route): /lobby put
   * 1 file on the frame, /dm and /channel put 0 - and the chip vanished from
   * the composer either way, so it LOOKED sent.
   *
   * Anything that is already a ref passes through untouched, which is what
   * makes the auto-resend on a dropped socket safe: the retry reuses the same
   * frame and must not upload a second time.
   */
  async function toFileRefs(files?: unknown[]) {
    const refs: FileRef[] = []
    for (const f of files || []) {
      if (typeof Blob !== 'undefined' && f instanceof Blob) {
        const live = useLive()
        const up = await uploadWithFreshToken(api, live, f) as { file_id: string, sha256: string, bytes: number }
        refs.push({ mode: 'blob', kind: 'file', file_id: up.file_id, sha256: up.sha256, bytes: up.bytes, name: (f as File).name })
      } else if (f) {
        refs.push(f as FileRef)
      }
    }
    return refs
  }

  return { queueFailure, sendNote, queue, holdForNetwork, toFileRefs, mcHooks }
}

/** Spec 189 B2: tell the tab's fresh-topics state (composables/useFreshTopics)
    of a channel switch or an own send. A dynamic import: the store is on the
    initial script and the state is not (ci_initial_gzip_kb); the feed that
    reads the state has loaded it already. */
function noteFresh(ev: FreshEvent) {
  if (import.meta.client) void import('~/composables/useFreshTopics').then((m) => m.useFreshTopics().note(ev))
}

/** SPL-2026 e2e hook (mock only): while `spool.mock.hold-ack` is set, the mock's answer waits. */
function mockAckHold(): Promise<void> | null {
  const on = () => { try { return Boolean(localStorage.getItem('spool.mock.hold-ack')) } catch { return false } }
  if (!import.meta.client || !on()) return null
  return new Promise((resolve) => {
    const t = setInterval(() => { if (!on()) { clearInterval(t); resolve() } }, 100)
  })
}

/** The store's send: the mock path here, the live path in liveSendSteps. */
function sendSteps(s: ChannelState, d: Pick<Outbox, 'holdForNetwork' | 'toFileRefs'> & Pick<Counts, 'repliesFor'> & ReturnType<typeof liveSendSteps>) {
  const { api, active, peer, messages, mentionPoke } = s
  const { holdForNetwork, toFileRefs, repliesFor, sendLive } = d
  /* spec 117 FR-4: `dmPeer` is the other end of a DM topic answered from
     /t/<task_id>, where the store holds no peer; it is sent as on /dm */
  async function send(text: string, parentTaskId?: string, files?: unknown[], channelId?: string, isParent?: number, dmPeer?: string) {
    if (!api.mock) return sendLive({ text, parentTaskId, files, channelId, isParent, dmPeer, msgId: undefined, mcId: undefined })
    const req = {
      channel: channelId || active.value,
      peer: channelId ? undefined : (peer.value || dmPeer || undefined),
      text,
      parent_task_id: parentTaskId,
      is_parent: (isParent === 0 ? 0 : 1) as 0 | 1,
      /* refs, as on the live path: a raw File on the row renders a card with no
         file_id, so the mock could show neither Download nor a preview */
      files: await toFileRefs(files),
      msg_id: takeMsgId(text, newId()) || undefined,
    }
    const showMock = !channelId || channelId === active.value
    /* 080 T006: the mock has no socket to lose, so an offline browser is the
       network failure here - the row waits and `online` sends it (AC8) */
    if (isOffline() && req.msg_id) {
      const own = pendingRow({
        msg_id: req.msg_id, task_id: parentTaskId || newId(), from: useLive().identity.value, to: '@channel', kind: 'note', body: text,
        files: req.files, channel: req.channel, is_parent: req.is_parent,
      }) as unknown as FeedMessage
      const msgId = req.msg_id
      holdForNetwork(msgId, showMock ? own : null, { text, topicId: parentTaskId, channelId }, async () => {
        if (isOffline()) throw offlineError()
        const landed = await api.sendMessage(req) as unknown as FeedMessage
        if (messages.value.some((m) => m.msg_id === msgId)) messages.value = mergeLive(withoutMsg(messages.value, msgId), landed) as FeedMessage[]
      })
      return { ...own, waiting: true }
    }
    /* SPL-2026 e2e hook: `spool.mock.hold-ack` holds the mock's answer like a
       slow hub, so the row is drawn pending first, as on the live path */
    const held = mockAckHold()
    if (held && req.msg_id && showMock) {
      const parsed = parseMention(text)
      useLive().ensure()
      messages.value = mergeLive(messages.value, pendingRow({
        msg_id: req.msg_id, task_id: parentTaskId || newId(), from: useLive().identity.value, to: parsed.to || '@channel', kind: 'note', body: parsed.body,
        files: req.files, channel: req.channel, parent_task_id: parentTaskId || null, is_parent: req.is_parent,
      })) as FeedMessage[]
    }
    if (held) await held
    const body = await api.sendMessage(req)
    const row = body as unknown as FeedMessage
    /* a reply into another channel must not appear in this feed */
    if (showMock) messages.value = [...withoutMsg(messages.value, String(row.msg_id || '')), row]
    /* spec 189 D1: my own new topic is pinned at the list edge (the mock mints its task id) */
    if (showMock) noteFresh({ type: 'send', channel: req.channel, peer: req.peer, parentTaskId, taskId: String(row.task_id || '') })
    /* CLE-77852: the mock pokes nobody, but shows the "sent as a direct
       message" notice for a seated agent outside the channel (the e2e) */
    const pokeAt = channelId || (peer.value ? '' : active.value)
    if (pokeAt) void mentionPoke.poke({ text, addressee: parseMention(text).to || '', where: { channel: pokeAt, taskId: String(row.task_id || '') } })
    /* CLE-77804: the reader's own reply never counts as unread (owner default 2) */
    if (parentTaskId) useNotificationStore().markTopicRead(parentTaskId, repliesFor(parentTaskId))
    return row
  }

  return { send }
}

/** sendLive's arguments, as one object: every key is required, so a call that
    leaves one out fails typecheck instead of sending it as undefined. */
type LiveSendArgs = {
  text: string, parentTaskId: string | undefined, files: unknown[] | undefined,
  channelId: string | undefined, isParent: number | undefined, dmPeer: string | undefined,
  /** spec 186 4.3: a multicast copy's own msg_id (kept for its resend and Retry) and the shared mc_id */
  msgId: string | undefined, mcId: string | undefined,
}

/** The hub frame sendLive sends: who it goes to, on which box, in which channel. */
async function liveSendFrame(s: ChannelState, a: LiveSendArgs, toFileRefs: Outbox['toFileRefs']) {
  const { active, peer } = s
  const { text, parentTaskId, files, channelId, isParent, dmPeer } = a
  const dmTo = peer.value || dmPeer || ''
  const [peerId, peerBox] = dmTo.split('@')
  const parsed = parseMention(text)
  const asDm = !channelId && Boolean(dmTo)
  const parentBit: 0 | 1 = isParent === 0 ? 0 : 1
  const frame: SendFrame = {
    task_id: parentTaskId || newId(),
    kind: 'note' /* owner 2026-09-26 (topic 1a9a8a84): a person's post is a note; re-type it from the card's kind badge */,
    body: asDm ? text : parsed.body,
    files: await toFileRefs(files),
    to: asDm ? peerId : (parsed.to === '@channel' ? undefined : parsed.to),
    is_parent: parentBit,
  }
  /* specs/058 (CLE-77932): the DM peer's box, or the box a leading
     `@CLE-001@sat` named - without it the hub refuses an id that two boxes
     announce (ambiguous_to_box) */
  const toBox = asDm ? peerBox : parsed.toBox
  if (frame.to && toBox) frame.to_box = toBox
  if (a.mcId) frame.mc_id = a.mcId
  const channelNow = channelId || active.value
  if (channelNow) frame.channel = channelNow
  return { frame, asDm, peerId, channelNow, parentBit }
}

/**
 * Live send over the hub WUI socket (wui-live-ws §4); the echo frame lands via ingestLive.
 * `channelId` is the channel an `in:` clause named. It is a channel post even
 * when this page is a DM, and the row stays out of this feed when that
 * channel is not the one on screen.
 */
function liveSendSteps(s: ChannelState, d: Pick<Outbox, 'toFileRefs'> & Pick<Counts, 'repliesFor'> & Landing) {
  const { api, active, messages } = s
  const { toFileRefs, repliesFor, waitForNetwork, landed } = d
  async function sendLive(a: LiveSendArgs) {
    const { text, parentTaskId, channelId } = a
    const live = useLive()
    const client = live.ensure()
    if (!client) throw new Error(`live socket unavailable (${api.configError || 'no base'})`)
    const { frame, asDm, peerId, channelNow, parentBit } = await liveSendFrame(s, a, toFileRefs)
    /* The last point that knows the real payload: an empty box with no files
       is refused here, where parseMention has already run, because an empty
       row reads exactly like a lost one. A bare `@CLE-00` is NOT empty - it
       keeps the mention as its body (channel-feed parseMention, e09a72f7) and
       sends. */
    if (isEmptySend(frame.body, frame.files)) throw emptySendError()
    /* 013 US7 FR-013: our card shows at once under the msg_id we send; echo / ack replace it */
    if (a.msgId) frame.msg_id = a.msgId
    else frame.msg_id = takeMsgId(text, newId()) || undefined
    const showHere = !channelId || channelId === active.value
    if (frame.msg_id && showHere) {
      const own = pendingRow({
        msg_id: frame.msg_id, task_id: frame.task_id, from: live.identity.value, to: frame.to || '@channel',
        kind: frame.kind, body: frame.body, files: frame.files, channel: channelNow,
        is_parent: parentBit,
      })
      messages.value = mergeLive(messages.value, own) as FeedMessage[]
      /* spec 189 D1: my own new topic is pinned at the list edge from its pending row */
      noteFresh({ type: 'send', channel: channelNow, peer: asDm ? peerId : null, parentTaskId, taskId: frame.task_id })
    }
    /* CLE-77804: the reader's own reply never counts as unread (owner default 2).
       CLE-77889: synchronously, before the store's watcher ingests the pending
       row, and naming its msg_id, so the own-reply rule never counts it again */
    if (parentTaskId && showHere) useNotificationStore().markTopicRead(parentTaskId, repliesFor(parentTaskId), frame.msg_id)
    /* one automatic resend when the socket went away underneath a
       pending frame. The frame carries our own msg_id, so the hub de-dupes
       the race where the first copy did land, and live-ws will have queued
       and flushed on the new socket by the time this second call runs. Any
       other failure is REPORTED, not retried - see utils/send-failure.mjs.

       The optimistic row stays put across the retry: rolling it back was half
       of how the owner's message disappeared without a trace on 2026-09-21.
       It is removed only when the send has definitively failed, and by then
       the caller is showing the text again with a Retry. */
    const sent: SentFrame = { frame, text, parentTaskId, channelId, showHere, asDm, peerId, channelNow, from: live.identity.value }
    /* 080 T006 (FR-009): a send the NETWORK failed (offline, or the socket
       down) is not rolled back: its row waits, marked, and goes again with
       this same msg_id on reconnect. Anything else is reported as before. */
    if (frame.msg_id && isOffline()) return waitForNetwork(sent, client)
    let ack
    try {
      ack = await sendWithResend(() => client.send(frame))
    } catch (e) {
      if (frame.msg_id && isNetworkFailure(e, { offline: isOffline(), socket: client.state })) return waitForNetwork(sent, client)
      if (frame.msg_id && showHere) messages.value = withoutMsg(messages.value, frame.msg_id) as FeedMessage[]
      if (e && typeof e === 'object' && frame.msg_id) Object.assign(e, { msgId: frame.msg_id })
      throw e
    }
    return landed(sent, ack)
  }

  return { sendLive }
}

/** A sent frame waiting for the network, and the hub's ack of it. */
function landedSteps(s: ChannelState, d: Pick<Follow, 'follow'> & Pick<Outbox, 'holdForNetwork' | 'sendNote' | 'queue' | 'mcHooks'>) {
  const { peer, messages, mentionPoke } = s
  const { follow, holdForNetwork, sendNote, queue, mcHooks } = d
  /** 080 T006: hold a sent frame for the network; its row stays, marked waiting. */
  function waitForNetwork(sent: SentFrame, client: { send: (f: SendFrame) => Promise<unknown> }) {
    const msgId = String(sent.frame.msg_id)
    const own = messages.value.find((m) => m.msg_id === msgId) || null
    holdForNetwork(msgId, own, { text: sent.text, topicId: sent.parentTaskId, channelId: sent.channelId }, async () => {
      landed(sent, await client.send(sent.frame))
    })
    return { ...(own || {}), msg_id: msgId, pending: true, waiting: true } as FeedMessage
  }

  /** The hub stored a sent frame (at once, or later from the offline queue). */
  function landed(sent: SentFrame, ack: unknown) {
    const { frame, text, asDm, peerId, channelNow } = sent
    /* SPL-985 (spec 042 §3): stored - now each person or agent the text
       mentions gets a DM asking them to act. The DM peer, or the agent a
       leading @ already dispatched to, has the message itself (K3). */
    void mentionPoke.poke({
      text,
      addressee: asDm ? peerId : (frame.to || ''),
      where: asDm ? { peer: String(peer.value || ''), taskId: frame.task_id } : { channel: channelNow || '', taskId: frame.task_id },
    })
    sendNote.value = sendFallbackNote(ack)
    const row = rowFromAck(ack as Parameters<typeof rowFromAck>[0], frame, { from: sent.from, channel: channelNow })
    if (!row.msg_id) row.msg_id = String(frame.msg_id || '')
    /* spec 186 4.4: a held multicast copy landed after the reconnect */
    const mcKey = String(row.msg_id || '')
    const mc = mcHooks.get(mcKey)
    mcHooks.delete(mcKey)
    mc?.({ state: 'sent' })
    /* a held send lands later: its row is replaced only where it still shows */
    const shown = !queue.has(row.msg_id) || messages.value.some((m) => m.msg_id === row.msg_id)
    if (row.msg_id && sent.showHere && shown) {
      messages.value = mergeLive(messages.value, row) as FeedMessage[]
      follow()
    }
    return row
  }

  return { waitForNetwork, landed }
}

/** Spec 186 4.3: copies in flight at most. */
const MC_PARALLEL = 4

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

/**
 * Spec 186 4.3 (row M11): a multicast is N ordinary sends, one sendLive per
 * target, each with its own msg_id and the one mc_id, at most MC_PARALLEL in
 * flight. A copy the network failed waits under its msg_id and reports
 * `sent` when the reconnect lands it (mcHooks). The page's own send, draft
 * and composer are not used.
 */
function multicastSteps(s: ChannelState, d: Pick<Outbox, 'toFileRefs' | 'mcHooks'> & ReturnType<typeof liveSendSteps>) {
  const { api, active, messages } = s
  const { toFileRefs, mcHooks, sendLive } = d
  async function sendCopy(a: McSend, c: McCopy): Promise<McOutcome> {
    if (api.mock) {
      const row = await api.sendMessage({ channel: c.channel, task_id: c.task_id, text: a.text, is_parent: 0, files: a.files, msg_id: c.msg_id, mc_id: a.mcId }) as unknown as FeedMessage
      if (c.channel === active.value) messages.value = mergeLive(withoutMsg(messages.value, c.msg_id), row) as FeedMessage[]
      return { state: 'sent' }
    }
    const row = await sendLive({ text: a.text, parentTaskId: c.task_id, files: a.files, channelId: c.channel, isParent: 0, dmPeer: undefined, msgId: c.msg_id, mcId: a.mcId })
    if (!(row as { waiting?: boolean }).waiting) return { state: 'sent' }
    mcHooks.set(c.msg_id, (r) => a.onResult(c.msg_id, r))
    return { state: 'waiting' }
  }
  async function sendMulticast(a: McSend) {
    const todo = [...a.copies]
    const worker = async () => {
      for (let c = todo.shift(); c; c = todo.shift()) {
        let r: McOutcome
        try { r = await sendCopy(a, c) } catch (e) { r = { state: 'refused', error: errToken(e) } }
        a.onResult(c.msg_id, r)
      }
    }
    await Promise.all(Array.from({ length: Math.min(MC_PARALLEL, todo.length) }, worker))
  }
  /** the picked files as refs, uploaded once for every copy (Q7 SHR) */
  const uploadFiles = (files?: unknown[]) => toFileRefs(files)
  return { sendMulticast, uploadFiles }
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
  /* spec 150 B6: the hub's priority 1..5 from the topic totals; undefined when
     the hub sent none (the topic list reads 3) */
  function priorityFor(taskId: string): number | undefined {
    return (totals.value[taskId] as { priority?: number } | undefined)?.priority
  }

  return { repliesFor, unreadFor, priorityFor }
}

export const useChannelStore = defineStore('channel', () => {
  const s = channelState()
  const { follow, ...live } = followSteps(s)
  const { queue, holdForNetwork, toFileRefs, mcHooks, ...outbox } = outboxSteps(s)
  const counts = countSteps(s)
  const { resetView, ...view } = viewSteps(s, { follow })
  const fillFirstPage = fillStep(s, view.loadOlder)
  const page = pageSteps(s, { follow, queue, resetView, fillFirstPage })
  const landing = landedSteps(s, { follow, holdForNetwork, queue, mcHooks, sendNote: outbox.sendNote })
  const sendLive = liveSendSteps(s, { toFileRefs, ...counts, ...landing })
  /* the steps share these; the store never exposed them */
  const { api, i18n, mentionPoke, visible, olderCursor, totals, view: rowsView, fillCapped, ...state } = s
  return {
    ...state,
    ...live,
    ...outbox,
    ...view,
    ...page,
    ...counts,
    ...sidebarSteps(s, page),
    ...rowSteps(s, { follow }),
    ...sendSteps(s, { holdForNetwork, toFileRefs, ...counts, ...sendLive }),
    ...multicastSteps(s, { toFileRefs, mcHooks, ...sendLive }),
  }
})
