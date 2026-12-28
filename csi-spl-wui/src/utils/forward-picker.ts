// csi-spl-wui/src/utils/forward-picker.ts
//
// Spec 185 row F3 (SPL-7610): the pure half of Forward… (ForwardPickerDialog.vue).
// One list of existing topics (owner Q3): the topics of every channel the
// viewer may post in (`#channel` as hint) and the viewer's DM topics (the
// peer's name as hint, Q5), newest first, the source's own topic left out
// (7.1.5); and whether a pick widens the card's audience (4 step 3, Q5).
// Loaded with the dialog only, never in the initial JS (specs/027 budget).
// A .ts, not a .mjs: the mjs shim count may only fall (mjs-shims-exist).

import { moveTopicChoices } from '~/utils/move-apply.mjs'
import { plainText } from '~/utils/plain-text.mjs'
import { TOPIC_TITLE_CHARS } from '~/utils/view-api.mjs'
import { isPublicChannel } from '~/utils/channel-feed.mjs'

/** One picker row: a channel topic or a DM topic. */
export type ForwardRow = { kind: 'topic' | 'dm', id: string, label: string, hint: string, channel: string, peer: string, at: string }
/** Where a card lives or goes: a channel, else the other end of a DM. */
export type ForwardPlace = { channel?: string | null, peer?: string | null }

type TopicLike = { task_id?: string, channel?: string | null, subject?: string, title?: string, last_ts?: string, first_ts?: string, participants?: string[] }

const NOBODY = new Set(['', 'ALL-0', '@channel'])

/** An `<ID>@<box>` label or a bare id, as its bare id. */
function bare(id: unknown): string {
  return String(id || '').split('@')[0]!
}

/**
 * The other end of a DM: the first of `ends` that is not the viewer (`self`,
 * bare id or `<ID>@<box>`) and names somebody; '' when there is none.
 */
export function forwardPeerOf(ends: unknown, self: string): string {
  const me = bare(self)
  for (const e of Array.isArray(ends) ? ends : []) {
    const id = String(e || '')
    if (!NOBODY.has(id) && !id.startsWith('@') && bare(id) !== me) return id
  }
  return ''
}

/**
 * Where a card lives, as the widening check reads it: `{ channel }` for a
 * channel card, `{ peer }` (the other end, `<ID>@<box>` or a bare id) for a DM.
 */
export function forwardSourcePlace(msg: unknown, self: string): { channel: string, peer: string } {
  const m = (msg || {}) as { channel?: string | null, from?: string, from_box?: string, to?: string, to_box?: string }
  if (m.channel) return { channel: String(m.channel), peer: '' }
  const from = m.from_box ? `${m.from}@${m.from_box}` : m.from
  const to = m.to_box ? `${m.to}@${m.to_box}` : m.to
  return { channel: '', peer: forwardPeerOf([from, to], self) }
}

/**
 * Spec 185 4 step 3 (Q5), plan N4: true when the card would reach people who
 * cannot see the original. A card in a public channel never asks. A card in a
 * members-only channel asks for any other place (another channel, public or
 * not, or a DM). A DM card asks for any channel and for a DM with another
 * person; an unknown DM peer asks (the safe answer).
 */
export function forwardWidensAudience(source: ForwardPlace | null | undefined, target: ForwardPlace | null | undefined): boolean {
  const s = source || {}
  const t = target || {}
  if (s.channel) {
    if (isPublicChannel(s.channel)) return false
    return !(t.channel && String(t.channel).toLowerCase() === String(s.channel).toLowerCase())
  }
  if (t.channel) return true
  const peer = bare(s.peer)
  return !peer || peer !== bare(t.peer)
}

/** forwardRows' input: the places, the topics read, the viewer and the filter. */
export type ForwardRowsInput = {
  channels?: unknown
  channelTopics?: unknown[]
  dmTopics?: unknown[]
  self?: string
  sourceTask?: string
  query?: string
  lobbyTaskId?: string
  nameOf?: (peer: string) => string
}

/** The viewer's DM topics as rows, minus the ids in `seen` (which it extends). */
function dmRows(dmTopics: unknown[], self: string, seen: Set<string>, name: (peer: string) => string): ForwardRow[] {
  const out: ForwardRow[] = []
  for (const raw of Array.isArray(dmTopics) ? dmTopics : []) {
    const t = (raw || {}) as TopicLike
    const id = String(t.task_id || '')
    if (!id || seen.has(id) || t.channel) continue
    seen.add(id)
    const peer = forwardPeerOf(t.participants, self)
    const label = plainText(String(t.subject || t.title || ''), TOPIC_TITLE_CHARS) || id
    out.push({ kind: 'dm', id, label, hint: peer ? String(name(peer)) : '', channel: '', peer, at: String(t.last_ts || t.first_ts || '') })
  }
  return out
}

/**
 * The picker's rows (7.1.5), newest activity first, filtered by `query`
 * (title or hint): `{ kind: 'topic', id, label, hint: '#channel', channel }`
 * for `channelTopics` in the channels the viewer may post in (the source's
 * own channel included, the lobby and `issues` left out), `{ kind: 'dm', id,
 * label, hint: <peer name>, peer }` for `dmTopics`. `sourceTask` is never offered.
 */
export function forwardRows(input: ForwardRowsInput = {}): ForwardRow[] {
  const { channels = [], channelTopics = [], dmTopics = [], self = '', sourceTask = '', query = '', lobbyTaskId = '', nameOf } = input
  const q = String(query || '').trim().toLowerCase()
  const exclude = [String(sourceTask || '')]
  const name = typeof nameOf === 'function' ? nameOf : (p: string) => p
  const rows: ForwardRow[] = moveTopicChoices(channelTopics, { channels: Array.isArray(channels) ? channels : [], exclude, query: '', lobbyTaskId })
    .map((r) => ({ kind: 'topic' as const, id: r.task_id, label: r.title || r.task_id, hint: '#' + r.channel, channel: r.channel, peer: '', at: r.last_ts }))
  const seen = new Set([...exclude, ...rows.map((r) => r.id)])
  rows.push(...dmRows(dmTopics, self, seen, name))
  const hit = (r: ForwardRow) => !q || r.label.toLowerCase().includes(q) || r.hint.toLowerCase().includes(q)
  return rows.filter(hit).sort((a, b) => b.at.localeCompare(a.at))
}

/** The i18n key of a refused forward (7.1.1): the hub's token, else the plain error. */
export function forwardErrorKey(e: unknown): 'feed.forward.error_not_found' | 'feed.forward.error_no_topic' | 'feed.forward.error' {
  const token = e && typeof e === 'object' ? String((e as { token?: unknown }).token || '') : ''
  if (token === 'forward_not_found') return 'feed.forward.error_not_found'
  if (token === 'forward_no_topic') return 'feed.forward.error_no_topic'
  return 'feed.forward.error'
}

/** The 7.1.1 forward: the target topic and the source; no body, files, `to`, `to_box` or `mc_id`. */
export type ForwardFrame = { task_id: string, forward_of: string, is_parent: 0, channel?: string, msg_id?: string }
type ForwardSocket = { send(frame: ForwardFrame): Promise<unknown> }
type ForwardApi = { sendMessage(opts: ForwardFrame & { text: string }): Promise<unknown> }

/**
 * Send one forward. On a live tenant it goes over the WUI socket
 * (`live.ensure()`), as every other live send does; the api's own live send
 * needs a sender nobody sets, and refuses `no_socket`. Without a socket (the
 * mock client) the api's sendMessage stores the copy.
 */
export function forwardSend(sock: ForwardSocket | null | undefined, api: ForwardApi, frame: ForwardFrame): Promise<unknown> {
  if (sock) return sock.send(frame)
  return api.sendMessage({ text: '', ...frame })
}
