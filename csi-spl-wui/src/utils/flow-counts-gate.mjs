/**
 * SPL-8183 F2: the Flow badge's count read (GET /v1/view/flow?counts_only=true)
 * through one gate, so the browser does not multiply a slow count on the hub
 * (csi-spl-doc/specs/175-alert-root-causes-99-9/hub-5xx-rise-2026-12.md, C1):
 *
 * - one read in flight: an ask while one is on its way waits for that one;
 * - a reconnect asks after a short settle, so a burst of reconnects is one
 *   read, and counts landing meanwhile (a live `flow` frame, a Mine page)
 *   make it none;
 * - a busy answer (503, e.g. view_timeout, or 429) backs off: the next read
 *   waits a growing, capped delay, never a tight retry.
 */

/** A reconnect's read waits this long for the counts to come on their own. */
export const COUNTS_SETTLE_MS = 2000

/** The waits after 1, 2, 3, 4+ busy answers in a row (the last one is the cap). */
export const COUNTS_BACKOFF_MS = [10_000, 30_000, 90_000, 300_000]

/** The hub was too busy to count: a 503 (view_timeout) or a 429. */
export function countsBusy(e) {
  const status = Number(/** @type {{ status?: number }} */ (e || {}).status || 0)
  return status === 503 || status === 429
}

/** The wait after `n` busy answers in a row: grows step by step, then stays at the last. */
export function countsBackoffMs(n, steps = COUNTS_BACKOFF_MS) {
  if (n <= 0 || !steps.length) return 0
  return steps[Math.min(n, steps.length) - 1]
}

/**
 * The gate. `read` does the request and lands the counts (it may reject);
 * `failed` hears every rejection. `fresh()` says counts just landed from
 * elsewhere. `ask(ms)` reads after `ms` (0 = now), unless a read is in
 * flight or already due (a settle or a back-off wait).
 *
 * @param {{ read: () => Promise<unknown>, failed?: (e: unknown) => void, settleMs?: number, steps?: number[], timers?: { setTimeout: Function, clearTimeout: Function } }} o
 */
export function flowCountsGate(o) {
  const timers = o.timers || globalThis
  const settleMs = o.settleMs ?? COUNTS_SETTLE_MS
  /** @type {Promise<void> | null} */
  let inflight = null
  /** @type {unknown} */
  let timer = null
  let fresh = false
  let busy = 0

  function due(ms) {
    if (!timer) timer = timers.setTimeout(fire, ms)
  }
  function fire() {
    timer = null
    if (!fresh) void run()
  }
  function run() {
    fresh = false
    inflight = (async () => {
      try {
        await o.read()
        busy = 0
      } catch (e) {
        if (countsBusy(e)) due(countsBackoffMs(++busy, o.steps))
        if (o.failed) o.failed(e)
      } finally {
        inflight = null
      }
    })()
    return inflight
  }
  return {
    /** Read the counts after `ms` (default: the settle); one read at a time. */
    ask(ms = settleMs) {
      if (inflight) return inflight
      // A frame before this ask predates the reconnect: the due read still runs.
      fresh = false
      if (timer) return Promise.resolve()
      if (ms <= 0) return run()
      due(ms)
      return Promise.resolve()
    },
    /** Counts landed from elsewhere (a live frame, a Mine page): a due read is not needed. */
    fresh() {
      fresh = true
    },
    /** Busy answers in a row (0 after a good read). */
    busy: () => busy,
  }
}
