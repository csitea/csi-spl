// SPL-7333: the channel store's send path - the mock send, the live send over
// the hub socket, the ack's landing, the multicast and the file upload - moved
// out of stores/channel.ts. The store is on the initial script (plugins
// spool-bootstrap, spool-live, notify) and nothing sends at first paint, so
// this module loads with the first send, upload or multicast
// (channel.ts lazySendSteps), never with the entry chunk (027
// ci_initial_gzip_kb, ci_home_gzip_kb). The functions are the store's own,
// moved as they were; what they share with the rest of the store comes in as
// SendDeps.
import { useLive } from '~/composables/useLive'
import { emptySendError, isEmptySend, sendFallbackNote, sendWithResend } from '~/utils/send-failure.mjs'
import { isNetworkFailure, isOffline, offlineError, takeMsgId } from '~/utils/offline-queue.mjs'
import { uploadWithFreshToken } from '~/utils/upload-retry.mjs'
import { mergeLive } from '~/utils/channel-feed-core.mjs'
import { parseMention, rowFromAck } from '~/utils/channel-feed.mjs'
import { useNotificationStore } from '~/stores/notification'
import { pendingRow, withoutMsg } from '~/utils/feed-core.mjs'
import type { FileRef, SendFrame } from '~/types/spool'
import type { ChannelState, FeedMessage, McCopy, McOutcome, McSend, SendDeps } from '~/stores/channel'

/** What landed() needs of one live send (080 T006: also after a reconnect). */
type SentFrame = {
  frame: SendFrame, text: string, parentTaskId?: string, channelId?: string,
  showHere: boolean, asDm: boolean, peerId: string, channelNow: string | null, from: string,
}

function newId() {
  return globalThis.crypto && globalThis.crypto.randomUUID ? globalThis.crypto.randomUUID() : ''
}

/** The picked files as wire refs (moved from the store's outbox step). */
type ToFileRefs = (files?: unknown[], onWait?: () => void) => Promise<FileRef[]>
/** What every send step takes: the store's shared steps plus the upload. */
type Deps = SendDeps & { toFileRefs: ToFileRefs }
type Landing = ReturnType<typeof landedSteps>

function fileRefs(s: ChannelState): ToFileRefs {
  const { api } = s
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
  async function toFileRefs(files?: unknown[], onWait?: () => void) {
    const refs: FileRef[] = []
    for (const f of files || []) {
      if (typeof Blob !== 'undefined' && f instanceof Blob) {
        const live = useLive()
        const up = await uploadWithFreshToken(api, live, f, { onWait }) as { file_id: string, sha256: string, bytes: number }
        refs.push({ mode: 'blob', kind: 'file', file_id: up.file_id, sha256: up.sha256, bytes: up.bytes, name: (f as File).name })
      } else if (f) {
        refs.push(f as FileRef)
      }
    }
    return refs
  }
  return toFileRefs
}

/** SPL-10293: is the feed a send was made in still on screen? An upload can outlast the reader's stay in it. */
function feedCheck({ active, peer }: ChannelState, channelId?: string) {
  const [a, p] = [active.value, peer.value]
  return () => (channelId ? channelId === active.value : active.value === a && peer.value === p)
}

/**
 * SPL-10293: one send's files as refs. While an upload waits for the network
 * the message shows as a pending row (`row`, "Sending…"). Not a `waiting` one:
 * a feed refresh keeps those only while the send queue holds them. The row goes
 * when the wait ends; a failed upload keeps the msg_id for Retry.
 */
async function sendFiles({ messages }: ChannelState, upload: (onWait: () => void) => Promise<FileRef[]>, onScreen: () => boolean, row: Parameters<typeof pendingRow>[0]) {
  let shown = false
  try {
    return await upload(() => {
      if (!row.msg_id || shown || !onScreen()) return
      shown = true
      messages.value = mergeLive(messages.value, pendingRow(row)) as FeedMessage[]
    })
  } catch (e) {
    if (e && typeof e === 'object' && row.msg_id) Object.assign(e, { msgId: row.msg_id })
    throw e
  } finally {
    if (shown) messages.value = withoutMsg(messages.value, row.msg_id) as FeedMessage[]
  }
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
function sendSteps(s: ChannelState, d: Deps & ReturnType<typeof liveSendSteps>) {
  const { api, active, peer, messages, mentionPoke } = s
  const { holdForNetwork, toFileRefs, repliesFor, sendLive, noteFresh } = d
  /* spec 117 FR-4: `dmPeer` is the other end of a DM topic answered from
     /t/<task_id>, where the store holds no peer; it is sent as on /dm */
  async function send(text: string, parentTaskId?: string, files?: unknown[], channelId?: string, isParent?: number, dmPeer?: string) {
    if (!api.mock) return sendLive({ text, parentTaskId, files, channelId, isParent, dmPeer, msgId: undefined, mcId: undefined })
    const showMock = feedCheck(s, channelId)
    const msgId = takeMsgId(text, newId()) || undefined
    const taskId = parentTaskId || newId()
    const channel = channelId || active.value
    const req = {
      channel,
      peer: channelId ? undefined : (peer.value || dmPeer || undefined),
      text,
      parent_task_id: parentTaskId,
      is_parent: (isParent === 0 ? 0 : 1) as 0 | 1,
      /* refs, as on the live path: a raw File on the row renders a card with no
         file_id, so the mock could show neither Download nor a preview */
      files: await sendFiles(s, (onWait) => toFileRefs(files, onWait), showMock, { msg_id: msgId || '', task_id: taskId, from: useLive().identity.value, to: '@channel', body: text, channel, is_parent: isParent === 0 ? 0 : 1 }),
      msg_id: msgId,
    }
    /* 080 T006: the mock has no socket to lose, so an offline browser is the
       network failure here - the row waits and `online` sends it (AC8) */
    if (isOffline() && req.msg_id) {
      const own = pendingRow({
        msg_id: req.msg_id, task_id: taskId, from: useLive().identity.value, to: '@channel', kind: 'note', body: text,
        files: req.files, channel: req.channel, is_parent: req.is_parent,
      }) as unknown as FeedMessage
      const msgId = req.msg_id
      holdForNetwork(msgId, showMock() ? own : null, { text, topicId: parentTaskId, channelId }, async () => {
        if (isOffline()) throw offlineError()
        const landed = await api.sendMessage(req) as unknown as FeedMessage
        if (messages.value.some((m) => m.msg_id === msgId)) messages.value = mergeLive(withoutMsg(messages.value, msgId), landed) as FeedMessage[]
      })
      return { ...own, waiting: true }
    }
    /* SPL-2026 e2e hook: `spool.mock.hold-ack` holds the mock's answer like a
       slow hub, so the row is drawn pending first, as on the live path */
    const held = mockAckHold()
    if (held && req.msg_id && showMock()) {
      const parsed = parseMention(text)
      useLive().ensure()
      messages.value = mergeLive(messages.value, pendingRow({
        msg_id: req.msg_id, task_id: taskId, from: useLive().identity.value, to: parsed.to || '@channel', kind: 'note', body: parsed.body,
        files: req.files, channel: req.channel, parent_task_id: parentTaskId || null, is_parent: req.is_parent,
      })) as FeedMessage[]
    }
    if (held) await held
    const body = await api.sendMessage(req)
    const row = body as unknown as FeedMessage
    /* a reply into another channel must not appear in this feed */
    if (showMock()) messages.value = [...withoutMsg(messages.value, String(row.msg_id || '')), row]
    /* spec 189 D1: my own new topic is pinned at the list edge (the mock mints its task id) */
    if (showMock()) noteFresh({ type: 'send', channel: req.channel, peer: req.peer, parentTaskId, taskId: String(row.task_id || '') })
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
function liveSendFrame(s: ChannelState, a: LiveSendArgs) {
  const { active, peer } = s
  const { text, parentTaskId, channelId, isParent, dmPeer } = a
  const dmTo = peer.value || dmPeer || ''
  const [peerId, peerBox] = dmTo.split('@')
  const parsed = parseMention(text)
  const asDm = !channelId && Boolean(dmTo)
  const parentBit: 0 | 1 = isParent === 0 ? 0 : 1
  const frame: SendFrame = {
    task_id: parentTaskId || newId(),
    kind: 'note' /* owner 2026-09-26 (topic 1a9a8a84): a person's post is a note; re-type it from the card's kind badge */,
    body: asDm ? text : parsed.body,
    files: [],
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
function liveSendSteps(s: ChannelState, d: Deps & Landing) {
  const { api, messages } = s
  const { toFileRefs, repliesFor, waitForNetwork, landed, noteFresh } = d
  async function sendLive(a: LiveSendArgs) {
    const { text, parentTaskId, channelId } = a
    const live = useLive()
    const client = live.ensure()
    if (!client) throw new Error(`live socket unavailable (${api.configError || 'no base'})`)
    /* SPL-10293: the target, the msg_id and the feed are read before the upload,
       which may wait for the network while the reader moves on */
    const { frame, asDm, peerId, channelNow, parentBit } = liveSendFrame(s, a)
    if (a.msgId) frame.msg_id = a.msgId
    else frame.msg_id = takeMsgId(text, newId()) || undefined
    const onScreen = feedCheck(s, channelId)
    if (a.files?.length) {
      frame.files = await sendFiles(s, (onWait) => toFileRefs(a.files, onWait), onScreen, {
        msg_id: frame.msg_id || '', task_id: frame.task_id, from: live.identity.value, to: frame.to || '@channel', body: frame.body, channel: channelNow, is_parent: parentBit,
      })
    }
    /* The last point that knows the real payload: an empty box with no files
       is refused here, where parseMention has already run, because an empty
       row reads exactly like a lost one. A bare `@CLE-00` is NOT empty - it
       keeps the mention as its body (channel-feed parseMention, e09a72f7) and
       sends. */
    if (isEmptySend(frame.body, frame.files)) throw emptySendError()
    /* 013 US7 FR-013: our card shows at once under the msg_id we send; echo / ack replace it */
    const showHere = onScreen()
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
function landedSteps(s: ChannelState, d: Deps) {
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

/**
 * Spec 186 4.3 (row M11): a multicast is N ordinary sends, one sendLive per
 * target, each with its own msg_id and the one mc_id, at most MC_PARALLEL in
 * flight. A copy the network failed waits under its msg_id and reports
 * `sent` when the reconnect lands it (mcHooks). The page's own send, draft
 * and composer are not used.
 */
function multicastSteps(s: ChannelState, d: Deps & ReturnType<typeof liveSendSteps>) {
  const { api, active, messages } = s
  const { toFileRefs, mcHooks, sendLive, errToken } = d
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

/** The store's send, sendMulticast and uploadFiles, built on its shared steps (channel.ts lazySendSteps). */
export function channelSendSteps(s: ChannelState, deps: SendDeps) {
  const d: Deps = { ...deps, toFileRefs: fileRefs(s) }
  const sendLive = liveSendSteps(s, { ...d, ...landedSteps(s, d) })
  return { ...sendSteps(s, { ...d, ...sendLive }), ...multicastSteps(s, { ...d, ...sendLive }) }
}
