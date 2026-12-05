// csi-spl-wui/src/utils/pane-edge.mjs
//
// SPL-7335 (HUM-10, t1 3944bfc5): Up / Down in the topic pane put the new
// reply on the pane's top edge (newest first) or bottom edge (newest last).
// Its own module, loaded on the first step in the thread
// (pane-scroll.mjs stepScroll), so the first download does not grow
// (perf-budgets.json ci_home_gzip_kb). The other feeds keep
// pane-scroll.mjs's nearest-edge walk.
import { scrollRowIntoPane } from './pane-scroll.mjs'

/**
 * SPL-7335 (HUM-10, t1 3944bfc5, msg 235e2b33): "an automatic scroll till
 * the bottom or the top of the screen based on the pre-pending or appending
 * setting of the current user". The edge a reply selected with Up / Down in
 * the topic pane (aside.topic) is aligned to: 'top' when the reader reads
 * newest first, 'bottom' when newest last (the feed's `.live-rows` carries
 * data-order="newest-last", LiveFeed). '' outside the topic pane: the
 * middle list keeps the nearest-edge walk (scrollRowIntoPane).
 */
export function threadEdge(row) {
  if (!row || typeof row.closest !== 'function' || !row.closest('aside.topic')) return ''
  const rows = row.closest('.live-rows')
  return rows && rows.getAttribute('data-order') === 'newest-last' ? 'bottom' : 'top'
}

/**
 * How far the scroller moves so `row` meets `edge` of its visible box
 * (`pane`: { top, bottom } in viewport px). A row taller than the pane
 * aligns its start (the top), whatever the edge.
 * @param {{ top: number, bottom: number }} row
 * @param {{ top: number, bottom: number }} pane
 * @param {'top' | 'bottom'} edge
 */
export function edgeDelta(row, pane, edge) {
  const tall = row.bottom - row.top > pane.bottom - pane.top
  return edge === 'bottom' && !tall ? row.bottom - pane.bottom : row.top - pane.top
}

const reduceMotion = () => typeof window !== 'undefined' && typeof window.matchMedia === 'function'
  && window.matchMedia('(prefers-reduced-motion: reduce)').matches

/**
 * Scroll `scroller` (only it, never the document) so `row` sits on `edge`
 * of its visible box (inside its border). Smooth unless the reader asked
 * for reduced motion.
 */
export function scrollRowToEdge(scroller, row, edge) {
  if (!scroller || !row) return
  const s = scroller.getBoundingClientRect()
  const top = s.top + (scroller.clientTop || 0)
  const bottom = scroller.clientHeight ? top + scroller.clientHeight : s.bottom
  const delta = edgeDelta(row.getBoundingClientRect(), { top, bottom }, edge)
  if (!delta) return
  const to = scroller.scrollTop + delta
  if (typeof scroller.scrollTo === 'function' && !reduceMotion()) scroller.scrollTo({ top: to, behavior: 'smooth' })
  else scroller.scrollTop = to
}

/** How long a step keeps the reply on its edge while the cards around it settle, in ms. */
const EDGE_SETTLE_MS = 500

/** `row`'s place in `scroller`'s content (independent of the scroll position). */
const contentTop = (scroller, row) => row.getBoundingClientRect().top - scroller.getBoundingClientRect().top + scroller.scrollTop

let settling = 0

/**
 * One Up / Down step landed on `row`: the topic pane aligns it to its edge,
 * any other feed brings it just inside. The cards re-render after the key
 * (measured on the mock: the card that lost the selection is 88 px for a few
 * frames, then 164 px again), so a box read once lands the reply 76 px off
 * the edge. For EDGE_SETTLE_MS after the key, each frame in which the reply's
 * place in the content moved aligns it again; the next step ends the watch.
 */
export function scrollStepIntoPane(scroller, row) {
  const edge = threadEdge(row)
  if (!edge) return scrollRowIntoPane(scroller, row)
  scrollRowToEdge(scroller, row, edge)
  if (typeof requestAnimationFrame !== 'function') return
  const mine = ++settling
  const t0 = Date.now()
  let at = contentTop(scroller, row)
  const tick = () => {
    if (mine !== settling || !row.isConnected || Date.now() - t0 > EDGE_SETTLE_MS) return
    const now = contentTop(scroller, row)
    if (Math.abs(now - at) >= 1) {
      at = now
      scrollRowToEdge(scroller, row, edge)
    }
    requestAnimationFrame(tick)
  }
  requestAnimationFrame(tick)
}
