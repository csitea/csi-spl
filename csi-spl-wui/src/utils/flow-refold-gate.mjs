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
 *   once when the pane shows again (`shown()`);
 * - a person who shows the pane again does not wait for a busy pause: it is
 *   dropped and the page is read once, still within the settle and the gap.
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
 * The gate's one timer: a settle or a gap, or (`pause`) the wait after a busy
 * answer. While one stands, another `set` changes nothing.
 * @param {{ setTimeout: Function, clearTimeout: Function }} timers
 * @param {() => void} fire
 */
function oneTimer(timers, fire) {
  /** @type {unknown} */
  let id = null
  let pause = false
  const drop = () => {
    timers.clearTimeout(id)
    id = null
    pause = false
  }
  return {
    set(/** @type {number} */ ms, isPause = false) {
      if (id) return
      pause = isPause
      id = timers.setTimeout(() => {
        drop()
        fire()
      }, ms)
    },
    /** Drops a standing pause; false when none stands. */
    endPause() {
      if (!pause) return false
      drop()
      return true
    },
  }
}

/**
 * @param {{ read: () => Promise<unknown>, open: () => boolean, settleMs?: number, gapMs?: number, random?: () => number, now?: () => number, timers?: { setTimeout: Function, clearTimeout: Function } }} o
 *   read: the re-read (rejects on a failed answer); open: the pane is on screen
 */
export function flowRefoldGate(o) {
  const settleMs = o.settleMs ?? REFOLD_SETTLE_MS
  const gapMs = o.gapMs ?? REFOLD_GAP_MS
  const now = o.now || Date.now
  let lastStart = -Infinity
  /** @type {Promise<void> | null} */
  let inflight = null
  const timer = oneTimer(o.timers || globalThis, fire)
  let again = false
  let stale = false
  let busy = 0

  function fire() {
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
        if (countsBusy(e)) timer.set(refoldPauseMs(++busy, o.random), true)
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
    timer.set(Math.max(settleMs, lastStart + gapMs - now()))
  }
  return {
    ask,
    /**
     * The pane shows again: a page left stale meanwhile, or one whose last
     * read was refused as busy, is read once; it does not wait for the pause.
     */
    shown() {
      const paused = timer.endPause()
      if (!stale && !paused) return
      stale = false
      ask()
    },
    /** Busy answers in a row (0 after a good read). */
    busy: () => busy,
  }
}
