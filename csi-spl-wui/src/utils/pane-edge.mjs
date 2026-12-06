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
 * How far `scroller` still has to move so `row` sits on `edge` of its visible
 * box (inside its border), clamped to what the scroller can still scroll: 0
 * when the reply is on its edge, or the scroller is at its end that way.
 */
function edgeGap(scroller, row, edge) {
  const s = scroller.getBoundingClientRect()
  const top = s.top + (scroller.clientTop || 0)
  const bottom = scroller.clientHeight ? top + scroller.clientHeight : s.bottom
  const delta = edgeDelta(row.getBoundingClientRect(), { top, bottom }, edge)
  const max = Math.max(0, (scroller.scrollHeight || 0) - (scroller.clientHeight || 0))
  const to = scroller.scrollHeight ? Math.max(0, Math.min(max, scroller.scrollTop + delta)) : scroller.scrollTop + delta
  return to - scroller.scrollTop
}

/**
 * Scroll `scroller` (only it, never the document) so `row` sits on `edge`
 * of its visible box. Smooth unless the reader asked for reduced motion or
 * `instant`.
 */
export function scrollRowToEdge(scroller, row, edge, instant = false) {
  if (!scroller || !row) return
  const gap = edgeGap(scroller, row, edge)
  if (Math.abs(gap) < 1) return
  const to = scroller.scrollTop + gap
  if (!instant && typeof scroller.scrollTo === 'function' && !reduceMotion()) scroller.scrollTo({ top: to, behavior: 'smooth' })
  else scroller.scrollTop = to
}

/** How long a step keeps the reply on its edge while the cards around it settle, in ms. */
const EDGE_SETTLE_MS = 500
/** The longest a step watches, in ms (a long smooth scroll still on its way). */
const EDGE_CAP_MS = 1500
/** A smooth scroll that moved and then stood still this many frames has stopped... */
const EDGE_STILL_FRAMES = 2
/** ...and this long since its last move, in ms: on a busy machine the
 * compositor runs the smooth scroll while scrollTop stands still for a few
 * frames (wf 10 run 47616892096: a 1745 px step jumped after one frame). */
const EDGE_STILL_MS = 150
/** A smooth scroll that has not moved this long after it was asked, in ms, never started. */
const EDGE_START_MS = 300
/** A stalled smooth scroll is asked again this many times before it is
 * finished at once: another writer's scrollTop (the newest-last feed keeping
 * its bottom as a card grows: 1745 -> 1760 in the first frame, traced on a
 * hosted runner, wf 10 run 47672496774) cancels a smooth scroll in Chrome,
 * and snapping it then made the step jump instead of glide. */
const EDGE_SMOOTH_RETRIES = 1

/** `row`'s place in `scroller`'s content (independent of the scroll position). */
const contentTop = (scroller, row) => row.getBoundingClientRect().top - scroller.getBoundingClientRect().top + scroller.scrollTop

let settling = 0

/**
 * One Up / Down step landed on `row`: the topic pane aligns it to its edge,
 * any other feed brings it just inside. The cards re-render after the key
 * (measured on the mock: the card that lost the selection is 88 px for a few
 * frames, then 164 px again), so a box read once lands the reply 76 px off
 * the edge: each frame in which the reply's place in the content moved
 * aligns it again. A smooth scroll that stopped short (R7 N1, c-216: 2 of 8
 * smooth runs left the reply 1664 px off the pane, the scroller standing
 * still) is finished at once: stalled means it moved and then stood still
 * for EDGE_STILL_FRAMES frames and EDGE_STILL_MS, or never started
 * EDGE_START_MS after it was asked; it is asked again smoothly
 * EDGE_SMOOTH_RETRIES times (another writer cancels a smooth scroll) and
 * only then finished at once (R7 W1 on 8d812545f: Chrome starts a
 * smooth scroll a few frames late, so a first still frame is not a stall;
 * on a slow CI runner it also pauses a few frames mid-way, so frames alone
 * are not a stall either). The watch ends when the reply is on its edge
 * and EDGE_SETTLE_MS have passed, at EDGE_CAP_MS, or at the next step; while
 * it runs the scroller carries data-edge-settling (the e2e waits on it).
 */
export function scrollStepIntoPane(scroller, row) {
  const edge = threadEdge(row)
  if (!edge) return scrollRowIntoPane(scroller, row)
  scrollRowToEdge(scroller, row, edge)
  if (typeof requestAnimationFrame !== 'function') return
  const mine = ++settling
  const t0 = Date.now()
  let at = contentTop(scroller, row)
  let was = scroller.scrollTop
  let moved = false
  let stillFor = 0
  /* smooth asks left after a stall before one is finished at once */
  let retries = EDGE_SMOOTH_RETRIES
  /* when the scroller last moved, or the scroll was last asked */
  let lastMove = t0
  const align = (instant) => {
    scrollRowToEdge(scroller, row, edge, instant)
    lastMove = Date.now()
    moved = false
    stillFor = 0
  }
  scroller.setAttribute('data-edge-settling', '1')
  const done = () => { if (mine === settling) scroller.removeAttribute('data-edge-settling') }
  const tick = () => {
    if (mine !== settling) return
    if (!row.isConnected) return done()
    const age = Date.now() - t0
    const off = Math.abs(edgeGap(scroller, row, edge)) >= 1
    if ((!off && age > EDGE_SETTLE_MS) || age > EDGE_CAP_MS) return done()
    const now = contentTop(scroller, row)
    if (Math.abs(scroller.scrollTop - was) < 0.5) stillFor++
    else { moved = true; stillFor = 0; lastMove = Date.now() }
    const stalled = stillFor >= EDGE_STILL_FRAMES && Date.now() - lastMove > (moved ? EDGE_STILL_MS : EDGE_START_MS)
    if (off && Math.abs(now - at) >= 1) align(false)
    else if (off && stalled) align(retries-- <= 0)
    at = now
    was = scroller.scrollTop
    requestAnimationFrame(tick)
  }
  requestAnimationFrame(tick)
}
