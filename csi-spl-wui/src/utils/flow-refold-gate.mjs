/**
 * SPL-9750: the Flow's re-read of its newest folded page (GET /v1/view/flow,
 * fold) after a live event, through one gate, as the badge's count read is
 * (flow-counts-gate.mjs, SPL-8183 F2). Before it, every `flow` frame with an
 * event re-read the page 400 ms later: no read in flight was waited for, a
 * 503 view_timeout was asked again at the next event, and a tab whose Flow
 * pane was closed or hidden re-read on every event for its whole life.
 *
 * - one read in flight: an ask while one is on its way reads once more after
 *   it, so the newest event is still read, and only once;
 * - a burst of asks within the settle is one read, and a read starts at
 *   least REFOLD_GAP_MS after the one before (events spread over a minute
 *   are at most 12 reads, not one per event);
 * - a busy answer (503 or 429) waits a growing, capped pause with some
 *   randomness (the tabs of one member do not ask in step), never a tight retry;
 * - the pane closed or hidden: no read; the page is marked stale and read
 *   once when the pane shows again (`shown()`).
 */
import { countsBusy, countsBackoffMs } from './flow-counts-gate.mjs'

/** A burst of events within this wait is one read. */
export const REFOLD_SETTLE_MS = 400

/** A re-read starts at least this long after the one before. */
export const REFOLD_GAP_MS = 5000

/** The pause after `n` busy answers: the badge's steps, each from half to the whole of it. */
export function refoldPauseMs(n, random = Math.random) {
  const d = countsBackoffMs(n)
  return Math.round(d / 2 + random() * (d / 2))
}

/**
 * @param {{ read: () => Promise<unknown>, open: () => boolean, settleMs?: number, gapMs?: number, random?: () => number, now?: () => number, timers?: { setTimeout: Function, clearTimeout: Function } }} o
 *   read: the re-read (rejects on a failed answer); open: the pane is on screen
 */
export function flowRefoldGate(o) {
  const timers = o.timers || globalThis
  const settleMs = o.settleMs ?? REFOLD_SETTLE_MS
  const gapMs = o.gapMs ?? REFOLD_GAP_MS
  const now = o.now || Date.now
  let lastStart = -Infinity
  /** @type {Promise<void> | null} */
  let inflight = null
  /** @type {unknown} */
  let timer = null
  let again = false
  let stale = false
  let busy = 0

  /** @param {number} ms */
  function due(ms) {
    if (!timer) timer = timers.setTimeout(fire, ms)
  }
  function fire() {
    timer = null
    if (!o.open()) {
      stale = true
      return
    }
    void run()
  }
  function run() {
    again = false
    lastStart = now()
    inflight = (async () => {
      try {
        await o.read()
        busy = 0
      } catch (e) {
        if (countsBusy(e)) due(refoldPauseMs(++busy, o.random))
      } finally {
        inflight = null
        if (again) ask()
      }
    })()
    return inflight
  }
  /** Re-read after the settle; one read at a time; none while the pane is closed. */
  function ask() {
    if (!o.open()) {
      stale = true
      return
    }
    if (inflight) {
      again = true
      return
    }
    due(Math.max(settleMs, lastStart + gapMs - now()))
  }
  return {
    ask,
    /** The pane shows again: a page left stale meanwhile is read once. */
    shown() {
      if (!stale) return
      stale = false
      ask()
    },
    /** Busy answers in a row (0 after a good read). */
    busy: () => busy,
  }
}
