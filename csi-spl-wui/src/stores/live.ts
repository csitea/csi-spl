import { defineStore } from 'pinia'
import { useSpoolApi } from '~/composables/useSpoolApi'
import { useLive } from '~/composables/useLive'
import { loadMentionPoke, useMentionPoke } from '~/composables/useMentionPoke'
import { usePaneFocus } from '~/stores/pane-focus'
import { usePaneCollapse } from '~/stores/pane-collapse'
import { useNotificationStore } from '~/stores/notification'
import { useChannelStore } from '~/stores/channel'
import { currentPageSize } from '~/composables/usePageSize'
import { matchesSearch, mergeById, newestFirst, pendingRow, rootAndReplies, windowed, withoutMsg } from '~/utils/feed.mjs'
import { catchUp, isDoor, withSessionRetry } from '~/utils/live-follow.mjs'
import { channelView, parseMention } from '~/utils/channel-feed.mjs'
import { fillShortList, moreToLoad } from '~/utils/feed-read.mjs'
import { emptySendError, isEmptySend, sendFallbackNote, sendWithResend } from '~/utils/send-failure.mjs'
import { takeMsgId } from '~/utils/offline-queue.mjs'
import { uploadWithFreshToken } from '~/utils/upload-retry.mjs'
import { applyEdit } from '~/utils/msg-apply.mjs'
import { applyReactions as patchReactions } from '~/utils/emoji.mjs'
import { archiveStamp } from '~/utils/topic-archive.mjs'
import type { FileRef, SpoolMessage } from '~/types/spool'

import { WINDOW } from '~/utils/feed-window.mjs'
export { WINDOW }
/* loadAll reaches back ~1000 rows whatever the page size, in pages of the
   default WINDOW (a reader's page size of 1 must not mean 1000 reads). Every
   other turn only reveals rows already held, so a turn is half a hub read. */
const MAX_ALL_ROWS = 1000
const MAX_PAGES = 2 * Math.ceil(MAX_ALL_ROWS / WINDOW)

/** SPL-6954: at most this many older pages fill a first page shorter than one page of rows (currentPageSize(), SPL-6933). */
const FILL_PAGES = 5

type FeedKey = 'main' | 'pane'
/** `all`: also page to the oldest row (a pinned root needs it); the pane always does.
    `first`: that same newest window, already asked for (utils/lobby-warm);
    a failed one is asked again here. */
type OpenOpts = { all?: boolean, read?: boolean, first?: Promise<{ messages: SpoolMessage[], next: string | null }> }
type SendOpts = { parentTaskId?: string, channel?: string | null, isParent?: number, pokeChannel?: string }

/** The feed's state: the refs the store returns, and the live listeners it holds. */
function liveState(key: FeedKey) {
  const api = useSpoolApi()
  const live = useLive()
  /* the global i18n instance for the fallback error lines (a hub error keeps its own message) */
  const i18n = useNuxtApp().$i18n
  const { poke } = useMentionPoke()
  const taskId = ref<string | null>(null)
  /* replaced whole on every change (merge / applyEdit / withoutMsg ...), never
     mutated in place, so the rows need no deep proxies (CLE-35075) */
  const messages = shallowRef<SpoolMessage[]>([])
  return {
    key, api, live, i18n, poke, taskId, messages,
    error: ref<string | null>(null),
    /** spec 162 F4: the rejection behind `error`, for the notice (one failure, one journal row) */
    errorCause: ref<unknown>(null),
    /** view-v1 §2: the last read hit the view door (401) — pages show the door prompt. */
    door: ref<{ detail: string } | null>(null),
    sending: ref(false),
    loading: ref(false),
    search: ref(''),
    visible: ref(currentPageSize()),
    liveCount: ref(0),
    /** view-v1 §4.4 desc cursor for the next older server window; null = none left. */
    olderCursor: ref<string | null>(null),
    loadingOlder: ref(false),
    lastLive: ref<SpoolMessage | null>(null),
    /** t1 8fb802cd: the open topic's archive stamp ('' = live); the header marks it. */
    archivedAt: ref(''),
    /** The open topic is one the reader opened (the right pane, the /t page): it is read as it shows. */
    reading: ref(false),
    /** The open topic's read mark (t:<id> count) from before this open read it: its first message shows what was new then. */
    seenAtOpen: ref<number | undefined>(undefined),
    /** SPL-6954: the short-page fill stopped at its page cap with a cursor left. */
    fillCapped: ref(false),
    off: null as (() => void) | null,
    offReconnect: null as (() => void) | null,
    offEdited: null as (() => void) | null,
    offReaction: null as (() => void) | null,
  }
}

/** What the panes render, derived from the state: newest first, in windows, /search filtered. */
function liveViews(s: ReturnType<typeof liveState>) {
  const { messages, search, visible, olderCursor, fillCapped } = s
  /*
   * SPL-6954 (owner, t1 07de163f): the hub names an older page (`next`) when
   * its page of rows was full, before it drops the rows this reader may not
   * see (a box lock, moderation). A cursor alone is no Load more: the rule of
   * SPL-6926 (moreToLoad), counted in the rows this list shows.
   */
  const more = (v: { hasOlder: boolean, rows: unknown[] }) => moreToLoad({
    hidden: v.hasOlder, cursor: olderCursor.value, shown: v.rows.length, page: currentPageSize(),
    searching: Boolean(search.value.trim()), capped: fillCapped.value,
  })
  const filtered = computed(() => newestFirst(messages.value.filter((m) => matchesSearch(m, search.value))))
  const view = computed(() => windowed(filtered.value, visible.value))
  const newestFirstRows = computed(() => view.value.rows as SpoolMessage[])
  const hasOlder = computed(() => more(view.value))
  /*
   * #lobby pane 2. The room is one task and follow-ups are later messages of
   * that task, usually with no parent_task_id. They are replies: pane 2 keeps
   * the earliest message only. Pane 3 reads the rest of the task.
   */
  const lobbyView = computed(() => channelView(messages.value, { search: search.value, visible: visible.value }))
  const lobbyRows = computed(() => lobbyView.value.rows as SpoolMessage[])
  const lobbyHasOlder = computed(() => more(lobbyView.value))
  const topic = computed(() => rootAndReplies(messages.value.filter((m) => matchesSearch(m, search.value))))
  return Object.assign(s, { view, newestFirstRows, hasOlder, lobbyView, lobbyRows, lobbyHasOlder, topic })
}

type Live = ReturnType<typeof liveViews>

/** By msg_id: new rows are added, a confirmed row replaces our pending one (013 US7). */
function merge(s: Live, rows: SpoolMessage[], fromLive = false) {
  const r = mergeById(s.messages.value, rows)
  const add = r.added as SpoolMessage[]
  if (!add.length && !r.confirmed) return
  s.messages.value = r.rows as SpoolMessage[]
  if (fromLive && add.length) {
    s.liveCount.value += add.length
    s.lastLive.value = add[add.length - 1]
  }
  if (add.length) readOpen(s)
}

/**
 * Owner (t1 56b8cc17): a topic opened on the phone (/t, the Topics list)
 * never left the unread counts. Its t: mark is what the hub's Flow keys
 * drop a topic's lines by; the channel and DM feeds wrote it, this one did
 * not, and the read sync that carries it to the hub was never started.
 */
/** The open topic's reply total: the channel's count, or the replies this feed holds (it reads the whole topic). */
function replyTotal(s: Live) {
  const id = s.taskId.value
  if (!id) return 0
  const held = s.messages.value.filter((m) => m.task_id === id || m.parent_task_id === id).length
  return Math.max(useChannelStore().repliesFor(id), held - 1)
}

function readOpen(s: Live) {
  const id = s.taskId.value
  if (!id || !s.reading.value || !import.meta.client) return
  useNotificationStore().markTopicRead(id, replyTotal(s))
  void import('~/utils/read-sync-boot').then((m) => m.pushReads(s.api))
}

/**
 * an edited message replaces the row held for its msg_id, in
 * place. It is NOT routed through merge(): mergeById drops a repeat of a
 * row already held as confirmed (feed.mjs line 89), which is why the hub
 * sends `message_edited` as its own frame at all. Nothing re-sorts and
 * nothing counts as "new": FR-ED-009 leaves ts / received_at / cursor
 * untouched, so a typo fix must not ring the new-message pill.
 */
function applyEditedRow(s: Live, row: unknown) {
  s.messages.value = applyEdit(s.messages.value, row) as SpoolMessage[]
}

/** An emoji was added or removed on a row this feed holds. */
function applyReactions(s: Live, update: unknown) {
  s.messages.value = patchReactions(s.messages.value, update) as SpoolMessage[]
}

/** A deleted message leaves this feed. A msg_id it does not hold is a no-op. */
function drop(s: Live, msgId: string) {
  const id = String(msgId || '')
  if (!id || !s.messages.value.some((m) => m.msg_id === id)) return
  s.messages.value = withoutMsg(s.messages.value, id) as SpoolMessage[]
}

/** A read failed: the door is a prompt, anything else an error line. 404 = empty topic. */
function fail(s: Live, e: unknown, fallback: string) {
  const err = e as { status?: number, message?: string, detail?: string }
  if (isDoor(err)) {
    s.door.value = { detail: String(err.detail || '') }
    return
  }
  if (err.status === 404) return
  s.error.value = err.message || fallback
  s.errorCause.value = e
}

/** wui-live-ws §7: after a reconnect, one after=<last cursor> read, deduped by msg_id. */
async function catchUpAfterReconnect(s: Live) {
  const id = s.taskId.value
  if (!id) return
  try {
    const r = await catchUp(s.api.getTopic, id, s.messages.value)
    if (s.taskId.value !== id) return
    if (r) merge(s, r.rows)
    else await open(s, id)
  } catch (e) {
    fail(s, e, s.i18n.t('feed.error.catch_up_failed'))
  }
}

/** Another task was opened: the old one's rows, stamp, window, search and cursor go. */
function resetFeed(s: Live) {
  s.messages.value = []
  s.archivedAt.value = ''
  s.visible.value = currentPageSize()
  s.search.value = ''
  s.olderCursor.value = null
}

/** The live listeners, each started once per store. */
function follow(s: Live) {
  const { live } = s
  if (!s.off) {
    s.off = live.onMessage((m) => {
      if (m.task_id === s.taskId.value) merge(s, [m as unknown as SpoolMessage], true)
    })
  }
  /* another session edited a row this pane is showing */
  if (!s.offEdited) s.offEdited = live.onEdited((m) => applyEditedRow(s, m))
  if (!s.offReaction) s.offReaction = live.onReaction((m) => applyReactions(s, m))
  if (!s.offReconnect) s.offReconnect = live.onReconnected(() => { void catchUpAfterReconnect(s) })
}

async function open(s: Live, id: string, opts: OpenOpts = {}) {
  if (!id) return
  const { key, taskId } = s
  s.reading.value = key === 'pane' || Boolean(opts.read)
  if (id !== taskId.value) s.seenAtOpen.value = useNotificationStore().topicRead[id]
  /* SPL-2430: the right pane's "new" divider, from the mark before this open */
  if (key === 'pane' && id !== taskId.value) useNotificationStore().enterTopic(id)
  /* SPL-7385: an open in the right pane counts for the Recent tab, its module on demand (a re-read of the topic on screen does not) */
  if (key === 'pane' && id !== taskId.value) { const api = useSpoolApi(); void import('~/utils/topic-visit').then((m) => m.noteTopicVisit(id, api)) }
  /* the lobby's room task is opened by the page, not by the reader: only the right pane's store moves the reader */
  if (key === 'pane') usePaneFocus().openedTopic()
  /* SPL-6889: an opened topic is never left in a collapsed strip. Only a NEW
     topic: a re-read of the one on screen (reconnect, archive Undo, retry)
     keeps the reader's collapse (R7 W2) */
  if (key === 'pane' && id !== taskId.value) usePaneCollapse().showThreads(id)
  const client = s.live.ensure()
  if (taskId.value && taskId.value !== id && client) client.unsubscribe(taskId.value)
  if (taskId.value !== id) resetFeed(s)
  taskId.value = id
  s.error.value = null
  s.door.value = null
  follow(s)
  // wui-live-ws: subscribe first, then catch up over view-v1
  if (client) client.subscribe(id)
  await readNewest(s, id, opts)
}

/** 013: newest window first; older windows on Load more (loadOlder). */
async function readNewest(s: Live, id: string, opts: OpenOpts) {
  const { api } = s
  s.loading.value = true
  try {
    const read = () => withSessionRetry(api, () => api.getTopic(id, { order: 'desc', limit: currentPageSize() }))
    const data = opts.first ? await opts.first.catch(read) : await read()
    merge(s, data.messages)
    s.olderCursor.value = data.next
    s.archivedAt.value = archiveStamp(data)
    if (opts.all || s.key === 'pane') await loadAll(s)
    /* SPL-6954: not awaited - the first page is on screen; the fill only reads behind it */
    void fillFirstPage(s, id)
    readOpen(s)
  } catch (e) {
    fail(s, e, s.i18n.t('feed.error.load_failed'))
  } finally {
    s.loading.value = false
  }
}

/**
 * SPL-6954: the next older page into the held rows, the window kept (Load
 * more widens it; the fill below does not).
 */
async function readBehind(s: Live, id: string) {
  const { olderCursor, loadingOlder } = s
  if (!olderCursor.value || s.taskId.value !== id || loadingOlder.value) return
  loadingOlder.value = true
  try {
    const data = await s.api.getTopic(id, { order: 'desc', limit: currentPageSize(), before: olderCursor.value })
    if (s.taskId.value !== id) return
    merge(s, data.messages)
    olderCursor.value = data.next
  } catch {
    olderCursor.value = null
  } finally {
    loadingOlder.value = false
  }
}

/**
 * SPL-6954: a first page that shows fewer rows than one page (currentPageSize()) and still has a
 * cursor reads the older pages behind it (at most FILL_PAGES), so Load more
 * never sits under a short list with nothing behind it and no message is out
 * of reach. The lobby (main) counts its topic starters, the pane its rows.
 */
async function fillFirstPage(s: Live, id: string) {
  s.fillCapped.value = false
  const shown = () => (s.key === 'main' ? s.lobbyView.value : s.view.value).rows.length
  const capped = await fillShortList({
    cursor: () => s.olderCursor.value,
    cards: shown,
    same: () => s.taskId.value === id,
    readOlder: () => readBehind(s, id),
  }, { page: currentPageSize(), maxPages: FILL_PAGES })
  if (s.taskId.value === id) s.fillCapped.value = capped
}

/** A message that is not part of the open task, shown in this feed anyway. */
function admit(s: Live, rows: SpoolMessage[]) {
  merge(s, rows || [])
}

function close(s: Live) {
  const client = s.live.ensure()
  if (s.taskId.value && client) client.unsubscribe(s.taskId.value)
  if (s.offEdited) s.offEdited()
  s.offEdited = null
  s.taskId.value = null
  s.messages.value = []
  s.archivedAt.value = ''
  /* SPL-6889: a closed pane ends the reload's re-open window */
  if (s.key === 'pane') usePaneCollapse().endReopen()
}

/**
 * Load more was pressed: reveal the next older window. Rows
 * already held are shown first; then the next server window (before=).
 * `step` is the reader's page size (SPL-6933); loadAll passes WINDOW.
 */
async function loadOlder(s: Live, which?: 'lobby', step = currentPageSize()) {
  const { olderCursor, loadingOlder, visible } = s
  const heldMore = which === 'lobby' ? s.lobbyView.value.hasOlder : s.view.value.hasOlder
  if (heldMore) {
    visible.value += step
    return
  }
  if (!olderCursor.value || !s.taskId.value || loadingOlder.value) return
  loadingOlder.value = true
  try {
    const data = await s.api.getTopic(s.taskId.value, { order: 'desc', limit: step, before: olderCursor.value })
    merge(s, data.messages)
    olderCursor.value = data.next
    visible.value += step
  } catch (e) {
    fail(s, e, s.i18n.t('feed.error.load_older_failed'))
    olderCursor.value = null
  } finally {
    loadingOlder.value = false
  }
}

/** The pinned root of a long topic needs the oldest row: page to the end. */
async function loadAll(s: Live) {
  for (let i = 0; i < MAX_PAGES && s.olderCursor.value; i++) await loadOlder(s, undefined, WINDOW)
}

function setSearch(s: Live, q: string) {
  s.search.value = q
  s.visible.value = currentPageSize()
}

/**
 * `opts` is what a MESSAGE-rooted topic needs. Its task_id is the
 * clicked message's msg_id, a task the hub has never seen, so the reply says
 * which task it hangs off (`parentTaskId` -> parent_task_id, hub checkTags:
 * a UUID other than task_id) and which channel it belongs to, and the topic
 * is then reachable from the channel it was started in. Both are omitted for
 * an ordinary reply, which changes nothing about the frame.
 *
 * SPL-964: a send that does not land REJECTS. The caller is the Omnibox
 * (TopBar.onSend), which puts the text back and names the failure; this
 * store used to catch everything, so a reply pending when the socket
 * dropped was lost on the Topics page with the box already empty. A
 * closed socket is resent once with the same frame, as channel.sendLive does.
 */
async function send(s: Live, body: string, files: File[] = [], opts: SendOpts = {}) {
  const { api, live, i18n, poke, taskId, messages, sending, error } = s
  if (!taskId.value) throw new Error(i18n.t('feed.error.send_failed'))
  let msgId = ''
  sending.value = true
  error.value = null
  try {
    const refs: FileRef[] = []
    for (const f of files) {
      const up = await uploadWithFreshToken(api, live, f) as { file_id: string, sha256: string, bytes: number }
      refs.push({ mode: 'blob', kind: 'file', file_id: up.file_id, sha256: up.sha256, bytes: up.bytes, name: f.name })
    }
    const parsed = parseMention(body)
    const kind = 'note' /* owner 2026-09-26 (topic 1a9a8a84): a person's post is a note; re-type it from the card's kind badge */
    const to = parsed.to === '@channel' ? undefined : parsed.to
    const text = parsed.body
    if (isEmptySend(text, refs)) throw emptySendError()
    const client = live.ensure()
    /* 013 US7 FR-013: shown at once under the msg_id we send; the pushed echo replaces it */
    msgId = takeMsgId(body, crypto.randomUUID())
    const task = taskId.value
    const parent = opts.parentTaskId && opts.parentTaskId !== task ? opts.parentTaskId : undefined
    const channel = opts.channel || undefined
    const parentBit: 0 | 1 = opts.isParent === 0 ? 0 : 1
    merge(s, [pendingRow({ msg_id: msgId, task_id: task, from: live.identity.value, to, kind, body: text, files: refs, channel: channel || null, parent_task_id: parent || null, is_parent: parentBit }) as SpoolMessage])
    if (client) {
      /* specs/058: `@CLE-001@sat …` keeps its box (ambiguous_to_box otherwise) */
      const frame = { task_id: task, kind, body: text, files: refs, to, to_box: to ? parsed.toBox : undefined, msg_id: msgId, parent_task_id: parent, channel, is_parent: parentBit }
      const ack = await sendWithResend(() => client.send(frame)) as { cursor?: string, received_at?: string }
      useChannelStore().sendNote = sendFallbackNote(ack)
      /* SPL-985 (spec 042 §3): the mention poke. This send names only a
         task, so where it lives (K4) is read from the topic's other rows. */
      const named = channel !== undefined ? { channel } : opts.pokeChannel !== undefined ? { channel: opts.pokeChannel } : null
      const rows = named ? [] : messages.value.filter((m) => m.msg_id !== msgId)
      void loadMentionPoke().then(({ topicWhere }) => {
        const at = named || topicWhere(rows, task)
        void poke({ text: body, addressee: to || '', where: at ? { ...at, taskId: task } : { unknown: true, taskId: task } })
      }, () => {})
      const own = messages.value.find((m) => m.msg_id === msgId)
      if (own && own.pending && taskId.value === task) {
        merge(s, [{ ...own, pending: false, cursor: ack.cursor, received_at: ack.received_at || own.received_at }])
      }
    } else {
      const own = messages.value.find((m) => m.msg_id === msgId)
      if (own) merge(s, [{ ...own, pending: false }])
    }
  } catch (e) {
    /* the row goes; the text goes back into the Omnibox with the reason */
    if (msgId) messages.value = withoutMsg(messages.value, msgId) as SpoolMessage[]
    /* 080 T006: TopBar's Retry resends under this same msg_id */
    if (msgId && e && typeof e === 'object') Object.assign(e, { msgId })
    throw e
  } finally {
    sending.value = false
  }
}

/**
 * A live feed for one task_id (005 T022, 013 reverse prepend). History from
 * view-v1 §4.4 (paged via next — §4.4 is oldest-first, spec 013 D1), then live
 * WS frames merged in. Rendered newest-first in windows; /search filters.
 * One store per pane: useLiveFeed('main') and useLiveFeed('pane').
 */
function setup(key: FeedKey) {
  const s = liveViews(liveState(key))
  const { taskId, messages, newestFirstRows, hasOlder, lobbyRows, lobbyHasOlder, topic, error, errorCause, door, sending, loading } = s
  const { search, liveCount, lastLive, loadingOlder, archivedAt, seenAtOpen } = s
  const applyEdited = (row: unknown) => applyEditedRow(s, row)
  return {
    taskId, messages, newestFirst: newestFirstRows, hasOlder, lobbyRows, lobbyHasOlder, topic, error, errorCause, door, sending, loading,
    search, liveCount, lastLive,
    open: (id: string, opts?: OpenOpts) => open(s, id, opts),
    close: () => close(s),
    send: (body: string, files?: File[], opts?: SendOpts) => send(s, body, files, opts),
    admit: (rows: SpoolMessage[]) => admit(s, rows),
    loadOlder: (which?: 'lobby') => loadOlder(s, which),
    loadAll: () => loadAll(s),
    setSearch: (q: string) => setSearch(s, q),
    catchUpAfterReconnect: () => catchUpAfterReconnect(s),
    applyEdited, loadingOlder,
    drop: (msgId: string) => drop(s, msgId),
    applyReactions: (update: unknown) => applyReactions(s, update),
    archivedAt,
    replyTotal: () => replyTotal(s),
    seenAtOpen,
  }
}

export function useLiveFeed(key: FeedKey = 'main') {
  return defineStore(`live-${key}`, () => setup(key))()
}
