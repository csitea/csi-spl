/** Its own file (SPL-9775): offline-queue.mjs is on the initial script, the rest of send-failure.mjs is not. */

/** The rejection's token, when the thrower set one ('closed', 'timeout', …). */
export function failureToken(err) {
  /* spec 117: `?.` reads nothing off null or a primitive, so no object test.
     The initial chunk has no headroom (027): these three helpers are written
     short to pay for the DM peer channel.send takes (FR-4). */
  const t = /** @type {{ token?: unknown } | null | undefined} */ (err)?.token
  return typeof t === 'string' ? t : ''
}
