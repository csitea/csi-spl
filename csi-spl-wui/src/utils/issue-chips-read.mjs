/* SPL-9716 (owner HUM-10, t1 96cccb6b msg ef2cbff5): "The list of hte issues
   disappears from time to time." One failed read of a discussion's issues left
   the row (components/TopicIssueChips.vue) away until another discussion was
   opened. This reader tries a failed read again, a bounded number of times
   with a growing pause, and once more on each wake (the connection is back,
   the page is visible again). An answer for a discussion no longer open never
   lands, and a failed read never empties what the same discussion shows. */

/** the pause before each new try of a failed read; after the last only a wake reads */
export const CHIPS_RETRY_MS = [1000, 2000, 4000, 8000]

/**
 * `read(id)` reads one discussion's issues; `show(data)` draws the answer, and
 * `show(null)` clears the row for another discussion.
 * @param {{ read: (id: string) => Promise<any>, show: (data: any) => void,
 *   setTimer?: (fn: () => void, ms: number) => any, clearTimer?: (t: any) => void }} o
 */
export function chipsReader({ read, show, setTimer = (fn, ms) => setTimeout(fn, ms), clearTimer = (t) => clearTimeout(t) }) {
  let seq = 0
  let id = ''
  let tries = 0
  let failed = false
  /** @type {any} */
  let timer = null

  /* forget the pending try, and any answer still on its way */
  function reset() {
    clearTimer(timer)
    timer = null
    failed = false
    return ++seq
  }

  async function run() {
    const mine = reset()
    let data
    try {
      data = await read(id)
    } catch {
      if (mine !== seq) return
      failed = true
      if (tries < CHIPS_RETRY_MS.length) timer = setTimer(run, CHIPS_RETRY_MS[tries++])
      return
    }
    if (mine !== seq) return
    tries = 0
    show(data)
  }

  return {
    /** the discussion on screen; '' = none */
    open(/** @type {string} */ next) {
      reset()
      tries = 0
      if (next !== id) show(null)
      id = next
      return id ? run() : Promise.resolve()
    },
    /** back online or visible again: read now if the last read failed */
    wake() { return failed ? run() : Promise.resolve() },
    stop() { reset() },
  }
}
