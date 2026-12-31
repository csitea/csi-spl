/**
 * Browser live client for the hub WUI socket (specs/003 contracts/wui-live-ws.md 0.1.0).
 *
 * The box socket /v1/ws (Ed25519 hello) is never used from the browser.
 *
 * Lifecycle: connect → hello (token / display name) → welcome → subscribe(task_id)*
 * → message / presence frames (live) ; send → ack | error. Reconnects with capped
 * backoff and re-subscribes, then signals `onReconnected` so the caller can catch
 * up with view-v1 `after=<last cursor>` (§7); sends made while disconnected wait
 * in a queue.
 */

import { AGENT_ID_RE, cleanAs, tokenStale, WS_PATH, wsUrl } from './live-ws-core.mjs'

import { copyEditFields } from './view-api-core.mjs'

import { perfMark } from './perf-mark-core.mjs'
import { noteLastData } from './last-data-core.mjs'

export const FRAMES = {
  hello: 'hello',
  welcome: 'welcome',
  subscribe: 'subscribe',
  unsubscribe: 'unsubscribe',
  send: 'send',
  message: 'message',
  ack: 'ack',
  error: 'error',
  subscribed: 'subscribed',
  token: 'token',
  presence: 'presence',
  /* a channel created anywhere in the tenant (wui-live-ws v0.6) */
  channel: 'channel',
  /* SPL-72: a channel its creator deleted; sent to its members only */
  channelDeleted: 'channel_deleted',
  /*
   * CLE-3445 / message-edit-v1 §3: a message whose body was edited.
   *
   * It CANNOT be delivered as a second `message` frame, and that is measured
   * rather than assumed. `git show origin/master:src/utils/feed.mjs | sed -n
   * '77,95p'` -> `} else if (list[i].pending && !m.pending) {`: mergeById()
   * replaces a held row ONLY while the held row is pending, so a `message`
   * frame for a msg_id already held as confirmed is silently dropped — on
   * every screen that already had the message, which is every screen that
   * matters. Hence its own type and its own replace-by-msg_id handler.
   */
  edited: 'message_edited',
  /* A message was deleted. Not a `message` frame: mergeById would keep the row. */
  deleted: 'message_deleted',
  /* one message folded into its neighbor — the kept row's edit
     plus `merged_from`, the row that is gone. Handled as the two frames it
     replaces, so every store that applies an edit or a delete applies it. */
  merged: 'message_merged',
  /* SPL-983 (specs/041 §3.4): a topic card archived / unarchived, or deleted with its children. */
  topicArchived: 'topic_archived',
  topicDeleted: 'topic_deleted',
  /* SPL-1024 (specs/045 move-v1 §6): a topic moved to another channel, a reply to another topic. */
  topicMoved: 'topic_moved',
  messageMoved: 'message_moved',
  /* 714c7028: a whole topic folded into another topic, and its undo. */
  topicMerged: 'topic_merged',
  topicUnmerged: 'topic_unmerged',
  /* 8f588edd: a reply made a topic of its own, and its undo. */
  topicPromoted: 'topic_promoted',
  topicDemoted: 'topic_demoted',
  /* spec 150 B3: a topic's priority was set (task_id, priority) */
  topicPriority: 'topic_priority',
  /* spec 182 7.1.2: a topic's loops after a write (task_id, loops), to its readers */
  topicLoops: 'topic_loops',
  /* spec 179 6.1: a topic's agents paused or resumed (task_id, paused, paused_by / resumed_by, ...), to its readers */
  topicPaused: 'topic_paused',
  /* spec 196 2.6: a channel topic's tags after an add or a remove (task_id, channel, tags, added | removed), to its readers */
  topicTags: 'topic_tags',
  /* An emoji was added or removed. Not a `message` frame: mergeById would keep the old row. */
  reaction: 'message_reaction',
  /* issues-v1 §5: pushed to every browser of the tenant. Not a message frame. */
  issue: 'issue',
  issue_label: 'issue_label',
  /* spec 062 §3.2: the viewer's Flow counts (+ the new event), to that member's sockets only */
  flow: 'flow',
  /* spec 209 4.7: this member's saved views changed (no fields: read them again), to that member's sockets only */
  views: 'views_changed',
}

/**
 * Spec 066 M8 reconnect_live: timed only after the tab was away (hidden, or
 * offline) longer than this, and only when a reconnect follows the wake
 * within RECONNECT_TIMED_MS.
 */
const RECONNECT_AWAY_MS = 30_000
const RECONNECT_TIMED_MS = 120_000

/** M8's `hidden_s` bucket for an away time in ms (spec 4.1). */
export function awayBucket(ms) {
  if (ms >= 3_600_000) return '3600+'
  return ms >= 300_000 ? '300-3600' : '30-300'
}

const perfNow = () => (globalThis.performance ? globalThis.performance.now() : Date.now())

export { AGENT_ID_RE, cleanAs, tokenStale, WS_PATH, wsUrl }

export function backoffMs(attempt, { base = 500, cap = 30000 } = {}) {
  return Math.min(cap, base * 2 ** Math.max(0, attempt))
}

/**
 * The wait before reconnect `attempt`: "equal jitter", half of backoffMs fixed
 * and half random (the box client's hubclient/flush.go rule). Every hub deploy
 * drops every browser socket at the same instant; without jitter they all
 * redialled the new revision in the same 500 ms, then the same 1 s, and so on.
 */
export function reconnectDelayMs(attempt, random = Math.random) {
  const d = backoffMs(attempt)
  return Math.round(d / 2 + random() * (d / 2))
}

/** Consecutive refused dials (closed before `open`) after which the session is probed. */
export const REFUSED_PROBE_AFTER = 2

function newId() {
  if (typeof crypto !== 'undefined' && crypto.randomUUID) return crypto.randomUUID()
  return `${Date.now().toString(16)}-${Math.random().toString(16).slice(2)}`
}

/** channels-v1 §2: absent, null and "" all mean absent → null. */
function hubField(v) {
  return typeof v === 'string' && v ? v : null
}

/** The hub's view cursor for a row: base64url of `<received_at>|<msg_id>` (hub encCursor). */
export function frameCursor(receivedAt, msgId) {
  if (typeof receivedAt !== 'string' || !receivedAt || typeof msgId !== 'string' || !msgId) return undefined
  let bin = ''
  for (const b of new TextEncoder().encode(`${receivedAt}|${msgId}`)) bin += String.fromCharCode(b)
  return btoa(bin).replace(/\+/g, '-').replace(/\//g, '_').replace(/=+$/, '')
}

/** The box a trimmed `message` frame (R2-3) leaves out: the browser's own. */
const WUI_BOX = 'box-wui'

/**
 * Normalise an incoming message frame to a flat v:1-ish object the cards render.
 * Accepts { env: { from_box, to_box, channel?, parent_task_id?, msg } } (view-v1
 * §4.4 shape) or { msg } or a flat message. The hub-envelope `channel` /
 * `parent_task_id` land on the flat object (null when absent).
 *
 * db-payload audit round 2, R2-3: the hub's `message` frame leaves out what it
 * already says once or what is a default - `cursor`, env.channel (= the
 * frame's channel), env.msg.task_id (= the frame's task_id), env.msg.files
 * `[]`, env.sig "" and box-wui ends. Each is put back here, so the object is
 * the one the full frame gave; a full frame (older hub, edits, merges) reads
 * as before.
 */
export function messageFromFrame(f) {
  const x = f || {}
  const env = x.env && typeof x.env === 'object' ? x.env : null
  const inner = env ? env.msg : (x.msg && typeof x.msg === 'object' ? x.msg : x)
  const out = { ...(inner || {}) }
  delete out.type
  delete out.sig
  if (env) {
    out.from_box = 'from_box' in env ? env.from_box : WUI_BOX
    out.to_box = 'to_box' in env ? env.to_box : WUI_BOX
    out.channel = hubField(x.channel) || hubField(env.channel)
    out.parent_task_id = hubField(env.parent_task_id)
    /* env.msg.task_id: the frame's task_id lands on out in copyMoveFields */
    if (x.type === FRAMES.message && inner && typeof inner === 'object' && !('files' in inner)) out.files = []
  }
  if (x.cursor !== undefined) out.cursor = x.cursor
  else if (env && x.type === FRAMES.message) {
    const c = frameCursor(x.received_at, out.msg_id)
    if (c) out.cursor = c
  }
  if (x.received_at !== undefined) out.received_at = x.received_at
  if (x.is_parent === 0 || x.is_parent === 1) out.is_parent = x.is_parent
  /* message-edit-v1 §6: edited_at / edited_by / revision sit on the FRAME,
     beside cursor, not inside env.msg — same allow-list gap as view-api's */
  copyEditFields(x, out)
  /* specs/036 FR-011: the verified typist rides on the frame, like edited_by */
  if (typeof x.typed_by === 'string' && x.typed_by) out.typed_by = x.typed_by
  /* spec 068: the responsible seat rides on the frame too */
  if (typeof x.responsible === 'string' && x.responsible) out.responsible = x.responsible
  /* spec 067: ref_task_id / mirror_of ride on the frame like the view row */
  if (typeof x.ref_task_id === 'string' && x.ref_task_id) out.ref_task_id = x.ref_task_id
  if (typeof x.mirror_of === 'string' && x.mirror_of) out.mirror_of = x.mirror_of
  /* spec 042 "Note to self": the hub's flag rides on the frame like the view row */
  if (x.note_to_self === true) out.note_to_self = true
  return out
}

/** A `message_edited` / `message_merged` frame's row: the message, keyed by the frame's msg_id. */
function editFromFrame(f) {
  const m = messageFromFrame(f)
  if (f.msg_id && !m.msg_id) m.msg_id = f.msg_id
  return m
}

/** A `message_reaction` frame's row: the emoji list that replaces the held one. */
function reactionFromFrame(f) {
  return { msg_id: f.msg_id, task_id: f.task_id, reactions: Array.isArray(f.reactions) ? f.reactions : [] }
}

/** createLiveClient's options and their defaults; a caller's `undefined` keeps the default. */
function liveOptions(opts) {
  const o = {
    url: undefined,
    token: '',
    as: '',
    WebSocketImpl: globalThis.WebSocket,
    onMessage: () => {},
    onState: () => {},
    onWelcome: () => {},
    onToken: () => {},
    onPresence: () => {},
    /** CLE-3425 §3.3 `channel` frames ({ channel, name, created_by, created_at }). */
    onChannel: () => {},
    /** a `message_edited` frame — a REPLACEMENT for a row already held. */
    onEdited: () => {},
    /** `message_deleted`: drop the row. `{ msg_id, task_id }`. */
    onDeleted: () => {},
    /** SPL-983 `topic_archived` / `topic_deleted`, SPL-1024 `topic_moved` / `message_moved`: the whole frame. */
    onTopic: () => {},
    /** `message_reaction`: replace the emoji list on a row already held. */
    onReaction: () => {},
    /** issues-v1 §5 `{type:"issue", op, issue}`. */
    onIssue: () => {},
    /** issues-v1 §5 `{type:"issue_label", label}`. */
    onIssueLabel: () => {},
    onFlow: () => {},
    /** spec 209 4.7 `views_changed`. */
    onViews: () => {},
    onReconnected: () => {},
    /**
     * Resolves true only when the human is signed OUT (auth-v1 §4 session 401).
     * The hub refuses the upgrade of a tab whose session ended with a 401 the
     * browser never sees (the socket just closes before `open`), so without this
     * such a tab redialled every 31 s for as long as it stayed open: 265 refused
     * upgrades in 2 h 15 min from one tab on prd, 2026-09-28. A signed-out
     * answer parks the client in state `signed_out`; connect() resumes it.
     */
    isSignedOut: async () => false,
    /**
     * Bug B (4ecb4b0d): resolves the hub revision serving NEW requests now
     * (GET /v1/wui/revision), '' when unknown. See checkRevision.
     */
    fetchRevision: async () => '',
    random: Math.random,
    setTimer: (fn, ms) => setTimeout(fn, ms),
    clearTimer: (t) => clearTimeout(t),
    ackTimeoutMs: 10000,
    /** spec 186 M12: a request (`topic_select`, `multicast_check`) waits this long for its answer frame. */
    requestTimeoutMs: 30000,
    /** wake(): an open socket that answers nothing within this is re-dialled. */
    probeTimeoutMs: 5000,
    /** M8's clock (performance.now in the browser). */
    now: perfNow,
  }
  for (const [k, v] of Object.entries(opts || {})) if (v !== undefined) o[k] = v
  return o
}

/** One client's mutable state; every step below takes it as `c` (its options are `c.o`). */
function liveContext(opts) {
  const c = {
    o: liveOptions(opts),
    ws: null,
    state: 'idle',
    attempt: 0,
    refused: 0,
    closedByUs: false,
    retryTimer: null,
    welcome: null,
    dropped: false,
    /* bumped by every frame the hub sends: wake() reads it to tell a live
       socket from a half-open one */
    frames: 0,
    /* M8: armed by a wake after a long away, timed by the reconnect that follows */
    woke: null,
    cursors: new Map(),
    subs: new Set(),
    chanSubs: new Set(),
    peerSubs: new Set(),
    queue: [],
    pending: new Map(),
    /* spec 186 M12: the request half; req_id -> { type, resolve, reject, timer } */
    requests: new Map(),
    /* Each waiter is { resolve, reject, timer }: a fresh upload token is asked
       for over the socket (requestToken) or by redialling onto the live revision
       (redialForToken, CLE-77795); both time out rather than hang a stuck tab. */
    tokenWaiters: [],
  }
  c.all = allFollow(c)
  return c
}

/* `all` is ref-counted. The topic list holds it while `/` is open
   and the app shell holds it for the whole tab, so the page leaving `/` must
   not take the shell's follow down with it. */
function allFollow(c) {
  let allSub = 0
  return {
    held: () => allSub > 0,
    /** wui-live-ws v0.5: the whole tenant, for the topic list (DMs only when party). */
    add() {
      allSub++
      if (allSub > 1) return
      if (c.state === 'open') raw(c, { type: FRAMES.subscribe, all: true })
    },
    drop() {
      if (allSub === 0) return
      allSub--
      if (allSub > 0) return
      if (c.state === 'open') raw(c, { type: FRAMES.unsubscribe, all: true })
    },
  }
}

function setState(c, s) {
  c.state = s
  c.o.onState(s)
}

/** M8 end: the socket is live again and the catch-up was handed its cursors. */
function timedReconnect(c) {
  const w = c.woke
  c.woke = null
  const ms = w ? c.o.now() - w.t0 : -1
  if (w && ms <= RECONNECT_TIMED_MS) perfMark('reconnect_live', ms, { hiddenS: w.hiddenS })
}

/** A welcome or a token frame carries a fresh upload token: hand it to every waiter. */
function resolveTokens(c, f) {
  while (c.tokenWaiters.length) {
    const w = c.tokenWaiters.shift()
    c.o.clearTimer(w.timer)
    w.resolve(f)
  }
}

/** The session is gone (signed out): fail the waiters so the caller can say so. */
function rejectTokens(c, err) {
  while (c.tokenWaiters.length) {
    const w = c.tokenWaiters.shift()
    c.o.clearTimer(w.timer)
    w.reject(err)
  }
}

/** Queue a token waiter that `kick` prods, and that rejects after ackTimeoutMs. */
function awaitToken(c, kick) {
  return new Promise((resolve, reject) => {
    const w = { resolve, reject, timer: null }
    w.timer = c.o.setTimer(() => {
      const i = c.tokenWaiters.indexOf(w)
      if (i >= 0) c.tokenWaiters.splice(i, 1)
      reject(Object.assign(new Error('token refresh timed out'), { token: 'timeout' }))
    }, c.o.ackTimeoutMs)
    c.tokenWaiters.push(w)
    kick()
  })
}

function raw(c, obj) {
  c.ws.send(JSON.stringify(obj))
}

/** A frame for the hub: now when the socket is open, else after the next welcome. */
function rawOrQueue(c, obj) {
  if (c.state === 'open') raw(c, obj)
  else c.queue.push(obj)
}

function flush(c) {
  while (c.queue.length && c.state === 'open') raw(c, c.queue.shift())
}

function connect(c) {
  if (typeof c.o.WebSocketImpl !== 'function') throw new Error('no WebSocket')
  c.closedByUs = false
  if (c.state === 'signed_out') c.refused = 0
  if (c.retryTimer) c.o.clearTimer(c.retryTimer)
  c.retryTimer = null
  setState(c, 'connecting')
  const sock = { opened: false }
  c.ws = new c.o.WebSocketImpl(c.o.url)
  c.ws.onopen = () => {
    sock.opened = true
    c.refused = 0
    sayHello(c)
  }
  c.ws.onmessage = (ev) => received(c, ev)
  c.ws.onclose = () => socketClosed(c, sock.opened)
  c.ws.onerror = () => {
    /* onclose follows */
  }
}

function sayHello(c) {
  const hello = { type: FRAMES.hello }
  if (c.o.token) hello.token = c.o.token
  const id = cleanAs(c.o.as)
  if (id) hello.as = id
  raw(c, hello)
}

function received(c, ev) {
  c.frames++
  let f
  try {
    f = JSON.parse(typeof ev.data === 'string' ? ev.data : String(ev.data))
  } catch {
    return
  }
  handle(c, f)
}

/** The socket closed: by us it stays closed, else redial (refused dials probe the session first). */
function socketClosed(c, opened) {
  c.ws = null
  rejectPending(c)
  if (c.closedByUs) {
    setState(c, 'closed')
    return
  }
  c.dropped = true
  setState(c, 'reconnecting')
  if (!opened && ++c.refused >= REFUSED_PROBE_AFTER) {
    probeThenRetry(c)
    return
  }
  retry(c)
}

/* every send still waiting for its ack fails 'closed' (one resend follows) */
function rejectPending(c) {
  for (const [, p] of c.pending) {
    c.o.clearTimer(p.timer)
    p.reject(Object.assign(new Error('socket closed'), { token: 'closed' }))
  }
  c.pending.clear()
  /* spec 186 M12: the hub drops a closed socket's requests, so none is answered */
  for (const reqId of [...c.requests.keys()]) dropRequest(c, reqId, 'closed', 'socket closed')
}

/**
 * Bug B: drop this socket NOW and dial again, without waiting for a close
 * the browser may take minutes to report. The old socket's handlers are
 * detached first so its late onclose cannot schedule a second dial. The
 * welcome on the new socket fires onReconnected - the catch-up read that
 * fetches whatever the old socket never pushed.
 */
function redial(c) {
  if (c.closedByUs || !c.ws) return
  const old = c.ws
  c.ws = null
  old.onopen = old.onmessage = old.onclose = old.onerror = null
  try { old.close() } catch { /* already closing */ }
  rejectPending(c)
  c.dropped = true
  connect(c)
}

function retry(c) {
  c.retryTimer = c.o.setTimer(() => connect(c), reconnectDelayMs(c.attempt++, c.o.random))
}

/* Refused dials: ask whether the session ended before dialling again. Any
   answer other than a definite "signed out" (an error included) keeps the
   usual backoff, so a hub outage never parks a signed-in tab. */
function probeThenRetry(c) {
  Promise.resolve()
    .then(() => c.o.isSignedOut())
    .catch(() => false)
    .then((out) => {
      if (c.closedByUs || c.state !== 'reconnecting') return
      if (out === true) {
        setState(c, 'signed_out')
        /* an upload waiting for a fresh token will never get one now */
        rejectTokens(c, Object.assign(new Error('signed out'), { token: 'signed_out' }))
        return
      }
      retry(c)
    })
}

/** The hub's welcome: the socket is open, so re-subscribe, flush the queue and, after a drop, catch up. */
function welcomed(c, f) {
  c.welcome = f
  c.attempt = 0
  setState(c, 'open')
  for (const id of c.subs) raw(c, { type: FRAMES.subscribe, task_id: id })
  for (const ch of c.chanSubs) raw(c, { type: FRAMES.subscribe, channel: ch })
  for (const p of c.peerSubs) raw(c, { type: FRAMES.subscribe, peer: p })
  if (c.all.held()) raw(c, { type: FRAMES.subscribe, all: true })
  flush(c)
  c.o.onWelcome(f)
  /* the welcome carries a fresh upload token minted on THIS (live)
     revision — resolve any redial/token waiter with it (CLE-77795). */
  resolveTokens(c, f)
  if (c.dropped) {
    c.dropped = false
    /* M8 ends when the catch-up is done: awaited when the caller returns its promise */
    const caught = c.o.onReconnected(f, { cursors: Object.fromEntries(c.cursors) })
    if (c.woke) Promise.resolve(caught).then(() => timedReconnect(c), () => timedReconnect(c))
  }
}

/** An ack or an error frame answers the send waiting on its msg_id: `done` settles it. */
function settle(c, msgId, done) {
  const p = c.pending.get(msgId)
  if (!p) return
  c.o.clearTimer(p.timer)
  c.pending.delete(msgId)
  done(p)
}

function onMessageFrame(c, f) {
  const m = messageFromFrame(f)
  const tid = f.task_id || m.task_id
  if (tid && m.cursor) c.cursors.set(String(tid), m.cursor)
  c.o.onMessage(m, f)
}

function onErrorFrame(c, f) {
  const err = Object.assign(new Error(f.detail || f.error || 'error'), { token: f.error, status: f.status, agent: f.agent })
  if (f.msg_id) settle(c, f.msg_id, (p) => p.reject(err))
}

/* the frames about a whole topic (archive, delete, move, merge, priority, loops, tags, pause): onTopic */
const TOPIC_FRAMES = new Set([
  FRAMES.topicArchived, FRAMES.topicDeleted, FRAMES.topicMoved, FRAMES.messageMoved, FRAMES.topicMerged,
  FRAMES.topicUnmerged, FRAMES.topicPromoted, FRAMES.topicDemoted, FRAMES.topicPriority, FRAMES.topicLoops, FRAMES.topicTags, FRAMES.topicPaused,
])

function handle(c, f) {
  // A frame the hub delivered. An error frame is a refusal, not data.
  // typeof null === 'object', so a null frame must return before f.type.
  if (!f || typeof f !== 'object') return
  if (f.type !== FRAMES.error) noteLastData()
  const { onPresence, onChannel, onEdited, onDeleted, onTopic, onReaction, onIssue, onIssueLabel, onFlow, onViews } = c.o
  if (TOPIC_FRAMES.has(f.type)) {
    onTopic(f)
    return
  }
  switch (f.type) {
    case FRAMES.welcome:
      welcomed(c, f)
      return
    /* spec 096 §7.4: a member's manual status, its own frame type (a tab that
       predates it ignores it); it rides the presence listener (the roster's) */
    case FRAMES.presence:
    case 'status':
      onPresence(f)
      return
    case FRAMES.channel:
    case FRAMES.channelDeleted:
      onChannel(f)
      return
    case FRAMES.token:
      c.o.onToken(f)
      resolveTokens(c, f)
      return
    case FRAMES.message:
      onMessageFrame(c, f)
      return
    case FRAMES.edited: {
      /* The same payload shape as `message` plus msg_id and the three edit
         fields. It is NOT fed to onMessage: an edit is a replacement, and
         the merge every onMessage listener runs appends or ignores.
         message-edit-v1 §FR-ED-009 also guarantees ts / received_at /
         cursor are UNCHANGED by an edit, so the cursor map is deliberately
         left alone here — a typo fix must not move the read position. */
      onEdited(editFromFrame(f), f)
      return
    }
    case FRAMES.deleted:
      onDeleted({ msg_id: f.msg_id, task_id: f.task_id }, f)
      return
    case FRAMES.merged:
      onEdited(editFromFrame(f), f)
      if (f.merged_from) onDeleted({ msg_id: f.merged_from, task_id: f.task_id }, f)
      return
    case FRAMES.reaction:
      onReaction(reactionFromFrame(f), f)
      return
    case FRAMES.issue:
      onIssue(f)
      return
    case FRAMES.issue_label:
      onIssueLabel(f)
      return
    case FRAMES.flow:
      onFlow(f)
      return
    case FRAMES.views:
      onViews(f)
      return
    case FRAMES.ack:
      settle(c, f.msg_id, (p) => p.resolve(f))
      return
    case FRAMES.error:
      onErrorFrame(c, f)
      return
    default: answerRequest(c, f) // spec 186 M12: topic_selected / multicast_checked
  }
}

/**
 * Bug B (t1 #spool-hub-bugs 4ecb4b0d): a hub deploy leaves this socket on
 * the old Cloud Run revision for up to an hour, still ponging, while every
 * post stored by the new revision is pushed only to the sockets IT holds.
 * The reader saw those posts minutes late, at the next drop. So ask which
 * revision serves new requests and, when it is not the one this socket's
 * welcome named, re-dial onto it. Resolves true when it re-dialled.
 */
async function checkRevision(c) {
  const mine = c.welcome && typeof c.welcome.revision === 'string' ? c.welcome.revision : ''
  if (c.state !== 'open' || !mine) return false
  let live = ''
  try { live = String((await c.o.fetchRevision()) || '') } catch { live = '' }
  if (!live || live === mine || c.state !== 'open' || c.welcome.revision !== mine) return false
  redial(c)
  return true
}

/**
 * The tab came back (visible / online): a phone that slept, or a laptop
 * that changed networks, can hold a socket that reads 'open' and is dead.
 * A parked retry dials now; an open socket must answer a token frame
 * within probeTimeoutMs or it is re-dialled. `awayMs` (how long the tab
 * was hidden or offline) arms M8 when it is over RECONNECT_AWAY_MS.
 */
function wake(c, awayMs = 0) {
  if (c.closedByUs) return
  if (awayMs > RECONNECT_AWAY_MS) c.woke = { t0: c.o.now(), hiddenS: awayBucket(awayMs) }
  if (c.state === 'reconnecting' && c.retryTimer) {
    connect(c)
    return
  }
  if (c.state !== 'open' || !c.ws) return
  const sock = c.ws
  const seen = c.frames
  raw(c, { type: FRAMES.token })
  c.o.setTimer(() => {
    if (c.ws === sock && c.frames === seen && c.state === 'open') redial(c)
    /* it answered: the socket was live all along, nothing to time */
    else if (c.ws === sock) c.woke = null
  }, c.o.probeTimeoutMs)
}

function close(c) {
  c.closedByUs = true
  if (c.retryTimer) c.o.clearTimer(c.retryTimer)
  if (c.ws) c.ws.close()
  else setState(c, 'closed')
}

/**
 * CLE-77795: POST /v1/files answered 401 'door' — the process serving REST
 * does not know our upload token. A hub redeploy (or a Cloud Run recycle)
 * leaves this socket on the drained revision, which keeps ponging, so the
 * token looks fresh to us yet the LIVE revision that now answers REST never
 * minted it. Drop the socket so the reconnect lands on the live revision and
 * resolve with its welcome upload token — the browser twin of the box
 * client's session probe (redeploy_test.go). Signed out → the waiter rejects.
 */
function redialForToken(c) {
  return awaitToken(c, () => {
    c.queue.push({ type: FRAMES.token })
    if (c.ws && (c.state === 'open' || c.state === 'connecting')) {
      try { c.ws.close() } catch { /* onclose drives the reconnect */ }
    } else if (c.state !== 'reconnecting') {
      connect(c)
    }
  })
}

/**
 * Resolves with the ack frame; rejects on error frame, timeout or close. kind is
 * a v:1 kind (default note); to defaults to ALL-0 hub-side. `channel` /
 * `parent_task_id` are hub-envelope fields (wui-live-ws §4), sent only when set;
 * a caller `msg_id` makes a resend idempotent. `to_box` (specs/058) pins
 * the box of `to`: CLE-001..003 run on every box, and a bare id announced
 * on two boxes is refused as ambiguous_to_box.
 */
function send(c, { task_id, kind = 'note', body = '', files = [], to, to_box, channel, parent_task_id, is_parent, mc_id, forward_of, msg_id: givenId } = {}) {
  const msg_id = givenId ? String(givenId) : newId()
  /* spec 185 7.1.1: a forward names its source and the target topic only;
     the hub copies body and files, and refuses a forward frame that has any */
  if (forward_of) return sendFrame(c, forwardFrame(msg_id, task_id, forward_of, channel))
  const frame = { type: FRAMES.send, msg_id, task_id: String(task_id || ''), kind, body: String(body), files }
  if (to) frame.to = to
  if (to && to_box) frame.to_box = String(to_box)
  if (channel) frame.channel = String(channel)
  if (parent_task_id) frame.parent_task_id = String(parent_task_id)
  if (is_parent === 0 || is_parent === 1) frame.is_parent = is_parent
  /* spec 186 7.1.1: a multicast copy carries the shared mc_id */
  if (mc_id) frame.mc_id = String(mc_id)
  return sendFrame(c, frame)
}

/** Spec 185 7.1.1: `{ type, msg_id, task_id, forward_of, is_parent: 0, channel? }`, nothing else. */
function forwardFrame(msg_id, task_id, forward_of, channel) {
  const frame = { type: FRAMES.send, msg_id, task_id: String(task_id || ''), forward_of: String(forward_of), is_parent: 0 }
  if (channel) frame.channel = String(channel)
  return frame
}

/** Resolves with the ack of `frame`; it waits in the queue until welcome. */
function sendFrame(c, frame) {
  const { msg_id } = frame
  return new Promise((resolve, reject) => {
    const timer = c.o.setTimer(() => ackTimedOut(c, msg_id, reject), c.o.ackTimeoutMs)
    c.pending.set(msg_id, { resolve, reject, timer })
    rawOrQueue(c, frame)
  })
}

/**
 * SPL-5749: no ack within ackTimeoutMs is treated like a close. The socket
 * that swallowed the frame is suspect: one the hub is closing at its max life
 * (1012 max_life, ws_maxlife.go) answers nothing more, and its close can
 * reach us after this timer. So drop it and dial again, as a close would, and
 * take the frame out of the queue so it is not flushed a second time. The
 * rejection stays 'timeout'; sendWithResend sends once more with the same
 * msg_id, which the hub acks with the stored row if the first copy landed
 * (wui.go wuiAck).
 */
function ackTimedOut(c, msgId, reject) {
  if (!c.pending.delete(msgId)) return
  c.queue = c.queue.filter((f) => f.msg_id !== msgId)
  if (c.state === 'open') redial(c)
  reject(Object.assign(new Error('send timed out'), { token: 'timeout' }))
}

/**
 * Spec 186 M12 (7.1.2): the socket's request half. `topic_select` and
 * `multicast_check` are read-only frames the hub answers with
 * `topic_selected` / `multicast_checked`, matched by req_id. The hub runs one
 * frame of each type per socket and cancels the older one unanswered
 * (wui_multicast.go bulkRuns), so a newer request of the same type fails the
 * older one here at once ('superseded'), as do a close ('closed') and no
 * answer within requestTimeoutMs ('timeout').
 */
function request(c, frame) {
  const type = String(frame?.type || '')
  const req_id = frame?.req_id ? String(frame.req_id) : newId()
  for (const [id, r] of c.requests) {
    if (r.type === type) dropRequest(c, id, 'superseded', `${type} superseded`)
  }
  return new Promise((resolve, reject) => {
    const timer = c.o.setTimer(() => dropRequest(c, req_id, 'timeout', `${type} timed out`), c.o.requestTimeoutMs)
    c.requests.set(req_id, { type, resolve, reject, timer })
    rawOrQueue(c, { ...frame, type, req_id })
  })
}

/** Fail one waiting request with `token`, and take its frame out of the queue so it is never sent late. */
function dropRequest(c, reqId, token, detail) {
  const r = c.requests.get(reqId)
  if (!r) return
  c.requests.delete(reqId)
  c.o.clearTimer(r.timer)
  c.queue = c.queue.filter((f) => f.req_id !== reqId)
  r.reject(Object.assign(new Error(detail), { token }))
}

/** The answer frame type of each request frame type (hub wui_multicast.go). */
const ANSWER_OF = { topic_select: 'topic_selected', multicast_check: 'multicast_checked' }

/** An answer frame settles the request waiting on its req_id; an answer nobody waits for is dropped. */
function answerRequest(c, f) {
  const r = c.requests.get(String(f.req_id || ''))
  if (!r || f.type !== ANSWER_OF[r.type]) return
  c.requests.delete(String(f.req_id))
  c.o.clearTimer(r.timer)
  r.resolve(f)
}

/** A subscription kind (task / channel / peer): `key` reads the id, `field` names it on the frame. */
function subscriber(c, set, key, field) {
  return {
    add(v) {
      const id = key(v)
      if (!id || set.has(id)) return
      set.add(id)
      if (c.state === 'open') raw(c, { type: FRAMES.subscribe, [field]: id })
    },
    drop(v) {
      const id = key(v)
      if (!set.delete(id)) return
      if (c.state === 'open') raw(c, { type: FRAMES.unsubscribe, [field]: id })
    },
  }
}

const plainId = (v) => String(v || '')
const channelId = (v) => String(v || '').replace(/^#/, '').toLowerCase()

/** The subscribe / unsubscribe methods of the client. */
function subscriptionApi(c) {
  const task = subscriber(c, c.subs, plainId, 'task_id')
  /* wui-live-ws v0.4: every message stored in `channel`, new roots included. */
  const chan = subscriber(c, c.chanSubs, channelId, 'channel')
  /* wui-live-ws v0.5: every DM with `peer` (<id> or <id>@<box>), new roots included. */
  const peer = subscriber(c, c.peerSubs, plainId, 'peer')
  return {
    subscribe: task.add,
    unsubscribe: task.drop,
    subscribeChannel: chan.add,
    unsubscribeChannel: chan.drop,
    subscribePeer: peer.add,
    unsubscribePeer: peer.drop,
    subscribeAll: c.all.add,
    unsubscribeAll: c.all.drop,
  }
}

export function createLiveClient(opts = {}) {
  const c = liveContext(opts)
  const api = {
    get state() {
      return c.state
    },
    get welcome() {
      return c.welcome
    },
    /** Last cursor seen per task_id (message frames): the `after=` of a catch-up. */
    lastCursor(taskId) {
      return c.cursors.get(String(taskId || '')) || ''
    },
    connect: () => connect(c),
    redial: () => redial(c),
    checkRevision: () => checkRevision(c),
    wake: (awayMs) => wake(c, awayMs),
    close: () => close(c),
    /** wui-live-ws: {type:"token"} → next token frame (fresh upload token). */
    requestToken: () => awaitToken(c, () => rawOrQueue(c, { type: FRAMES.token })),
    redialForToken: () => redialForToken(c),
    send: (args) => send(c, args),
    /** spec 186 M12: a read-only request frame → its answer frame (same req_id). */
    request: (frame) => request(c, frame),
  }
  return Object.assign(api, subscriptionApi(c))
}

/** How often a tab asks which hub revision is live (bug B). */
export const REVISION_CHECK_MS = 15000

/**
 * Bug B: keep one tab's socket on the live hub revision and awake.
 * Every `everyMs` (a background tab is throttled by the browser to about once
 * a minute, and catches up at once when shown) and whenever the tab becomes
 * visible it checks the revision; on visible and on `online` it also wakes
 * the socket. Returns the function that stops watching.
 */
export function watchLive(client, {
  doc = globalThis.document,
  win = globalThis.window,
  everyMs = REVISION_CHECK_MS,
  setEvery = (fn, ms) => setInterval(fn, ms),
  clearEvery = (t) => clearInterval(t),
  now = perfNow,
} = {}) {
  const check = () => { void client.checkRevision() }
  /* M8: since when the tab was hidden or offline; wake() gets the away time */
  let awayAt = -1
  const away = () => { if (awayAt < 0) awayAt = now() }
  const back = () => {
    const ms = awayAt < 0 ? 0 : now() - awayAt
    awayAt = -1
    return ms
  }
  const onVisible = () => {
    if (doc && doc.visibilityState === 'hidden') { away(); return }
    client.wake(back())
    check()
  }
  const onOnline = () => client.wake(back())
  const timer = setEvery(check, everyMs)
  if (doc && doc.addEventListener) doc.addEventListener('visibilitychange', onVisible)
  if (win && win.addEventListener) {
    win.addEventListener('online', onOnline)
    win.addEventListener('offline', away)
  }
  return () => {
    clearEvery(timer)
    if (doc && doc.removeEventListener) doc.removeEventListener('visibilitychange', onVisible)
    if (win && win.removeEventListener) {
      win.removeEventListener('online', onOnline)
      win.removeEventListener('offline', away)
    }
  }
}
