/**
 * 080 T006 (FR-009, mobile §3.3): send when the network is back.
 *
 * A member on a train writes, presses Enter, and the network is gone. Before
 * this, the send failed after the ack timeout, the row went away and the text
 * came back with a Retry - and Retry minted a NEW msg_id, so a first copy
 * that did reach the hub became a duplicate.
 *
 * Now a send that fails for network reasons keeps its pending row, marked
 * "waiting for network", and is held here under its msg_id. On reconnect (or
 * the browser's `online`) every held send is sent again with the SAME msg_id,
 * so the hub's de-dupe makes the replay safe. TopBar's Retry reuses the
 * msg_id of the send it repeats (retryWith / takeMsgId).
 */
import { failureToken } from './failure-token.mjs'

/** The browser says there is no network (navigator.onLine === false). */
export function isOffline(nav = globalThis.navigator) {
  return Boolean(nav) && nav.onLine === false
}

/**
 * SPL-2149: a live tab whose session probe could not reach the hub
 * ('unknown', auth-v1 section 4) while the browser is offline reads the
 * copies this device kept (utils/offline-feed.mjs).
 */
export function readsKeptCopy(sessionState, nav = globalThis.navigator) {
  return String(sessionState) === 'unknown' && isOffline(nav)
}

/**
 * A failure the network caused, not the hub: the socket closed or the ack
 * never came ('closed' / 'timeout') while the browser is offline or the
 * socket is not open. A timeout on an open socket while online is a slow hub:
 * that one is reported (Retry), not held.
 */
export function isNetworkFailure(err, { offline = false, socket = 'open' } = {}) {
  const t = failureToken(err)
  if (t !== 'closed' && t !== 'timeout') return false
  return Boolean(offline) || socket !== 'open'
}

/** What a send attempted while offline throws: a token like every other one. */
export function offlineError() {
  return Object.assign(new Error('offline'), { token: 'closed' })
}

/**
 * SPL-9724: does the site answer again? The browser's online flag comes back
 * before the network does, so ask: any answer, a 404 too, is a connection.
 * Up to `tries` asks, `waitMs` apart; false when none got through.
 */
async function connectionBack({ ask, tries = 8, waitMs = 1000 }) {
  for (let i = 0; i < tries && !isOffline(); i++) {
    if (i) await new Promise((r) => setTimeout(r, waitMs))
    try { await ask(); return true } catch { /* still down */ }
  }
  return false
}

/** Rejects when the site does not answer; the browser's online flag alone does not tell. */
export const askSite = () => fetch('/build.json', { method: 'HEAD', cache: 'no-store', signal: AbortSignal.timeout(3000) })

/**
 * SPL-9724: the one second try of a `load` the network failed, made once the
 * connection is back. No connection, or a second network failure: one 'closed'
 * error, `final` = the queue reports it instead of holding on. While the
 * browser is offline it is not final: the send waits for `online`. An error
 * `isNetwork` does not know is thrown as it is.
 */
export async function secondTry(load, isNetwork, { ask = askSite, ...o } = {}) {
  const lost = () => Object.assign(offlineError(), { final: !isOffline() })
  if (!(await connectionBack({ ask, ...o }))) throw lost()
  return load().catch((e) => { throw isNetwork(e) ? lost() : e })
}

/**
 * The held sends, by msg_id. `drain()` sends each again in the order held;
 * one that fails for network reasons (`stillOffline(err)`) stays, and the
 * drain stops there for the next reconnect. One that lands - or fails for
 * good - leaves; `onFail(msgId, err)` hears the second kind, so nothing is
 * dropped without a word. A `final` connection error (secondTry) is reported
 * for one send, and the ones behind it stay held: they would fail the same way.
 */
export function createSendQueue({ stillOffline = (err) => isNetworkFailure(err, { offline: isOffline() }), onFail = (_msgId, _err) => {} } = {}) {
  const held = new Map()
  let running = null

  async function runOnce() {
    /* the live map: a send held while this runs is sent by this run */
    for (const [msgId, resend] of held) {
      try {
        await resend()
        /* SPL-7333 W1: a resend that held its msg_id again (the send answered
           `waiting`) left a new hold: keep it for the next reconnect */
        if (held.get(msgId) !== resend) break
        held.delete(msgId)
      } catch (err) {
        if (!err?.final && stillOffline(err)) break
        held.delete(msgId)
        onFail(msgId, err)
        if (err?.final) break
      }
    }
  }

  return {
    hold(msgId, resend) {
      if (msgId) held.set(String(msgId), resend)
    },
    has(msgId) {
      return held.has(String(msgId || ''))
    },
    get size() {
      return held.size
    },
    /** One drain at a time: a call while one runs joins it. */
    drain() {
      if (!running) running = runOnce().finally(() => { running = null })
      return running
    },
  }
}

/* TopBar's Retry: the msg_id of the failed send, for the next send of the
   SAME text only - a different send must never inherit it, or the hub would
   de-dupe a new message into the old one. */
let reuse = null

/** Arm (msgId, text) for the next send; retryWith('') disarms. */
export function retryWith(msgId, text = '') {
  reuse = msgId ? { msgId: String(msgId), text: String(text) } : null
}

/** The armed msg_id when `text` is the retried text, else `fresh`. One use. */
export function takeMsgId(text, fresh) {
  const r = reuse
  reuse = null
  return r && r.text === String(text) ? r.msgId : fresh
}

/** The msg_id of a send held before the send path loaded: the retried one, else a new one. */
export function heldMsgId(text) {
  return takeMsgId(text, globalThis.crypto?.randomUUID?.() || `m${Date.now()}`)
}
