import { nextTick } from 'vue'
import { useTopicStore } from '~/stores/topic'
import { useSidePane } from '~/composables/useSidePane'
import { withSessionRetry } from './live-follow.mjs'
import { scrollRowToTop } from './pane-scroll.mjs'
import { FEED_LAND_EVENT } from './scroll-anchor.mjs'
import { cardScrollDelta, hashOnlyLocation, issueKeyForTask, issueLookupTasks, mayBeIssueTopic, parentSection } from './parent-section.mjs'

/**
 * (SPL-15): what "Open parent section" does, loaded only when the
 * item is chosen (MessageCard imports this file dynamically). The initial
 * JS is at its 210 KB gzip ceiling (specs/027 perf-budgets.json), so none of
 * this sits in the chunk every page loads.
 *
 * 1. The issue channel (or the retired #tasks): ask the hub which issue's
 *    discussion the topic is; if one, go to /issues?issue=<key>.
 * 2. Otherwise go to the channel or DM with ?topic= and #<msg>. A thread
 *    opened from /search sits in the live pane; a target that did not change
 *    opens nothing on the new page (useTopicRoute), so the same target is
 *    opened again through openTarget, which moves the thread into that
 *    page's own topic pane.
 * 3. Bring the parent card into view in the middle, pressing the list's
 *    Load more (at most REVEAL_PAGES times) while it is not there yet. A
 *    page whose first rows lack the card releases the topic
 *    (useTopicFeedClose); once the card is loaded the same target and hash
 *    are opened again.
 * 4. HUM-10 (topic c15b557e): the card lands at the reader's edge - the top
 *    of the list when they read newest first, the bottom when newest last
 *    (`newestLast`, Settings -> Behaviour "Message order"). A topic's own
 *    opening card stops at the topic level: the channel or DM selected, the
 *    card selected (focused) at that edge, the topic NOT opened.
 * 5. HUM-10 (topic c15b557e, 13:19Z): the card menu's jump (`showPlace`)
 *    lands fully in its place - the first left panel switches from the list
 *    it holds (the Flow) to Channels (or Direct messages), so the channel row
 *    is the selected one, and a reply is selected (focused) in its thread
 *    even when the address did not change. The Flow's own open
 *    (open-message.mjs) keeps its list.
 *
 * 6. HUM-10 (t1 89b0200d): a message of an archived topic (`msg.archived`,
 *    open-message.mjs) opens the same way, but its card is in no feed: the
 *    topic is opened on the right without waiting for the card, and it stays
 *    open on this place (target.archived, keepsArchivedTopic).
 *
 * @param {Record<string, any>} msg
 * @param {{ self: string, api: any, router: any, localePath: (p: string) => string, newestLast?: boolean, topicLevel?: boolean, showPlace?: boolean }} deps
 * @returns {Promise<boolean>} false when the message names no parent, or
 *   an issue-channel message whose issue nobody could name (SPL-9660)
 */
export async function openParentSection(msg, deps) {
  const { self, api, router, localePath } = deps
  const newestLast = Boolean(deps.newestLast)
  const topic = useTopicStore()
  const open = topic.target ? { ...topic.target } : null
  /* SPL-9660: the hub's topic read named the issue (open-message.mjs withIssueKey) */
  let issueKey = String(msg.issue_key || '')
  if (!issueKey && mayBeIssueTopic(msg)) {
    try {
      /* SPL-9660: an archived issue (CSI-193) is still the home of its discussion */
      const list = await withSessionRetry(api, () => api.listIssues({ filter: { includeArchived: true } }))
      /* SPL-8717: the message's own topic, never an open topic that does not hold it */
      for (const id of issueLookupTasks(msg, open)) {
        issueKey = issueKeyForTask(list, id)
        if (issueKey) break
      }
    } catch {
      /* no answer: the Issues tab (or the retired #tasks) is still the place */
    }
  }
  const to = parentSection(msg, { self, target: open, issueKey, topicLevel: Boolean(deps.topicLevel) })
  /* SPL-9660: no issue named it: no place here, never the bare Issues list. The
     caller opens the discussion itself, the topic page at the message
     (open-message.mjs, useCardMenuActions); #issues lists only issue topics. */
  if (!to || (to.kind === 'issue' && !to.query.issue)) return false
  if (to.kind === 'issue') {
    await router.push({ path: localePath(to.path), query: to.query })
    return true
  }
  const showPlace = Boolean(deps.showPlace)
  if (showPlace) {
    /* the sidebar drops the list it holds (the Flow) for the place's own */
    useSidePane().reveal(to.kind === 'dm' ? 'dm' : 'channels')
    await nextTick()
  }
  const taskId = String(to.query.topic || '')
  if (!taskId) {
    /* a topic's opening card: no topic is opened, the card itself is selected */
    await router.push({ path: localePath(to.path), query: {} })
    if (topic.open) topic.close()
    await revealCard(topic, null, { router, hash: '', newestLast, msgId: String(msg.msg_id || '') })
    return true
  }
  const target = open && open.taskId === taskId
    ? open
    : { taskId, mode: to.query.in ? 'message' : 'task', rootMsgId: to.query.in ? taskId : '', parentTaskId: String(to.query.in || '') }
  await router.push({ path: localePath(to.path), query: to.query, hash: to.hash })
  if (msg.archived === true) {
    const here = String((router.currentRoute && router.currentRoute.value && router.currentRoute.value.path) || localePath(to.path))
    topic.openTarget({ ...target, archived: here }, topic.rootMsg)
    if (showPlace && to.hash) await selectReply(to.hash.slice(1))
    return true
  }
  if (!topic.open) topic.openTarget(target, topic.rootMsg)
  await revealCard(topic, target, { router, hash: to.hash, newestLast })
  if (showPlace && to.hash) await selectReply(to.hash.slice(1))
  return true
}

/** The thread line `msgId` selected (focused) and at the top of its thread,
    once the thread shows it. The thread does this itself for a new #hash;
    the same hash again (the card was opened from there) needs it here. */
async function selectReply(msgId, { tries = 50, every = 100 } = {}) {
  const sel = `aside.live-pane article.msg[data-msg-id="${CSS.escape(msgId)}"]`
  let left = tries
  /* SPL-8561: the reader's own input ends the wait (as in holdCard): a line that
     came late took the focus out of the menu they had opened, and Escape was dead */
  for (const t of READER_INPUTS) document.addEventListener(t, () => { left = 0 }, { capture: true, passive: true, once: true })
  while (left-- > 0) {
    const row = document.querySelector(sel)
    if (row) {
      if (document.activeElement === row) return
      const scroller = row.closest('.feed-body')
      if (scroller) scrollRowToTop(scroller, row)
      row.focus({ preventScroll: true })
      return
    }
    await sleep(every)
  }
}

/** The list's pages it may read back for the parent card. */
export const REVEAL_PAGES = 10

const sleep = (ms) => new Promise((r) => setTimeout(r, ms))

/** Frames the card must keep its place before the hold lets go, and the cap. */
const HOLD_STILL_FRAMES = 10
const HOLD_MAX_MS = 2000

/** SPL-1762: keep the card at the reader's edge while the feed settles. The
    tail under the list lands a frame late, and a card off screen is laid out
    at its content-visibility estimate until it is drawn: once the card is in
    view the rows beside it are drawn at their real height and move it, on a
    slow machine after the first re-measure. Re-apply until the card has kept
    its place HOLD_STILL_FRAMES frames (at most HOLD_MAX_MS); the reader's own
    wheel, touch, key or pointer lets go at once.
    p20-03: a per-frame read forced a layout each frame (~61 ms a topic open
    on a 4x-slowed phone). Those moves are size changes, so the card is
    re-applied in the scroller's ResizeObserver callback (as followTopicPane
    does), after layout, where the read forces nothing; a frame with no
    change counts as still without a read. A ResizeObserver cannot see a
    script's scroll, a row's transform (the feed's move/enter transitions)
    or rows swapped above the card while the list loads (aria-busy): the
    frame after a scroll, and every frame while one of the others is
    pending (HOLD_PENDING), still reads. */
function holdCard(card, scroller, apply) {
  if (typeof requestAnimationFrame !== 'function') return
  const until = Date.now() + HOLD_MAX_MS
  const inputs = ['wheel', 'touchstart', 'keydown', 'pointerdown']
  const watch = typeof ResizeObserver === 'function'
  let done = false
  let ro = null
  let last = NaN
  let still = 0
  /* no observer: read every frame, as before */
  let scrolled = !watch
  const onScroll = () => { scrolled = true }
  const stop = () => {
    done = true
    if (ro) ro.disconnect()
    scroller.removeEventListener('scroll', onScroll)
    for (const t of inputs) scroller.removeEventListener(t, stop)
  }
  for (const t of inputs) scroller.addEventListener(t, stop, { passive: true })
  /* apply, then read where the card is: true when it moved since the last read */
  const place = () => {
    apply()
    const at = card.getBoundingClientRect().top - scroller.getBoundingClientRect().top
    const moved = !(Math.abs(at - last) < 1)
    last = at
    return moved
  }
  if (watch) {
    ro = new ResizeObserver(() => {
      if (done || !card.isConnected) return
      if (place()) still = 0
    })
    for (const el of holdTargets(card, scroller)) ro.observe(el)
    scroller.addEventListener('scroll', onScroll, { passive: true })
  }
  const tick = () => {
    if (done) return
    if (!card.isConnected || Date.now() > until) return stop()
    const read = scrolled || Boolean(scroller.querySelector(HOLD_PENDING))
    scrolled = !watch
    still = read && place() ? 0 : still + 1
    if (still >= HOLD_STILL_FRAMES) return stop()
    requestAnimationFrame(tick)
  }
  requestAnimationFrame(tick)
}

/** What can move the card while nothing changes size: a list loading, a row in its move or enter transition. */
const HOLD_PENDING = '[aria-busy="true"], .append-move, .prepend-move, .append-enter-active, .prepend-enter-active'

/** The boxes whose size moves the card: the scroller, its children (the list
    and the tail under it), the card and each box between the two. */
function holdTargets(card, scroller) {
  const out = new Set([scroller, ...scroller.children])
  for (let el = card; el && el !== scroller; el = el.parentElement) out.add(el)
  return [...out]
}

/** Put the card at the reader's edge of its scroller and hold it there while the feed settles.
    SPL-10189: newest last, the feed glued to its bottom moved the card off
    screen on the next row it drew (useScrollAnchor toBottom); the landing
    tells the feed to let go of the bottom first.
 */
export function landCard(card, scroller, newestLast) {
  card.dispatchEvent(new CustomEvent(FEED_LAND_EVENT, { bubbles: true }))
  const apply = () => {
    if (!card.isConnected) return
    const pad = parseFloat(getComputedStyle(scroller).paddingBottom) || 0
    scroller.scrollTop += cardScrollDelta(card.getBoundingClientRect(), scroller.getBoundingClientRect(), newestLast, pad)
  }
  apply()
  holdCard(card, scroller, apply)
}

/** Scroll the parent card to the reader's edge, reading older pages for it,
    and keep the thread open on it - or, with no target, select the card
    `msgId` itself and open nothing.
    It stops once the reader is on another page: a reveal still polling for
    the #alerts card re-opened that topic over the #lobby one a notification
    tap had just opened, and its ?topic= was then dropped as not in #lobby
    (links-open-channel-view 390px, open-in-place 1440 case 12). */
async function revealCard(topic, target, { router, hash, newestLast, msgId = '', alive = () => true }, { tries = 150, every = 100 } = {}) {
  const sel = target
    ? `.spool-main article.msg[data-task-id="${CSS.escape(target.taskId)}"]`
    : `.spool-main article.msg[data-msg-id="${CSS.escape(msgId)}"]`
  const here = routePath(router)
  const stale = () => !alive() || routePath(router) !== here
  let pages = 0
  for (let i = 0; i < tries; i++) {
    if (stale()) return
    const card = document.querySelector(sel)
    if (card) {
      if (target && (!topic.open || !topic.target || topic.target.taskId !== target.taskId)) {
        topic.openTarget(target, topic.rootMsg)
        await sleep(0)
        if (stale()) return
        if (hash) await router.replace(hashOnlyLocation(router.currentRoute && router.currentRoute.value, hash))
      }
      const scroller = card.closest('.feed-body')
      if (scroller) landCard(card, scroller, newestLast)
      if (!target) card.focus({ preventScroll: true, focusVisible: true })
      return
    }
    /* SPL-2146: a long channel feed draws only the rows near the viewport;
       ask it to draw this one if it holds it (useFeedWindow) */
    document.dispatchEvent(new CustomEvent('spool:feed-reveal', { detail: target ? { taskId: target.taskId } : { msgId } }))
    await sleep(0)
    if (document.querySelector(sel)) continue
    const feed = document.querySelector('.spool-main [role="feed"]')
    const busy = !feed || feed.getAttribute('aria-busy') === 'true'
    const more = document.querySelector('.spool-main [data-testid="load-more"]')
    if (!busy && more && !more.disabled && pages < REVEAL_PAGES) {
      pages += 1
      more.click()
    } else if (!busy && !more) {
      return
    }
    await sleep(every)
  }
}

/** Scroll the topic card named by ?topic= to the reader's edge.
    A plain link does not run the menu's openParentSection, so the channel
    and direct-message feeds call this when the address carries ?topic=. */
export function scrollTopicCard({ router, newestLast = false, taskId = '', hash = '', alive = () => true } = {}) {
  if (typeof document === 'undefined') return Promise.resolve()
  const id = String(taskId || '')
  if (!id) return Promise.resolve()
  const topic = useTopicStore()
  const target = { taskId: id, mode: 'task', rootMsgId: '', parentTaskId: '' }
  return revealCard(topic, target, { router, hash: String(hash || ''), newestLast: Boolean(newestLast), alive })
}

function routePath(router) {
  return String((router && router.currentRoute && router.currentRoute.value && router.currentRoute.value.path) || '')
}

/** The quiet time after the last size change before the card lands again. */
const RESIZE_SETTLE_MS = 100
const READER_INPUTS = ['wheel', 'touchstart', 'keydown', 'pointerdown']

/** SPL-2150: the room after the list was sized once, at landing, so a pane
    that grew later (a taller window, a phone turned, the list shown again on
    a phone) clamped the scroll and the ?topic= card slid down. Follow the
    pane's height: hand each settled height to setTail (it resolves once the
    tail is drawn) and land the card again, until the reader moves the pane
    themselves. Returns the function that stops following.
 */
export function followTopicPane({ scroller, taskId = '', newestLast = () => false, setTail = async () => {} } = {}) {
  const id = String(taskId || '')
  if (!scroller || !id || typeof ResizeObserver !== 'function') return () => {}
  let landed = true
  let timer
  const leave = () => { landed = false }
  const settle = async () => {
    const h = scroller.clientHeight
    if (h <= 0) return
    await setTail(h)
    if (!landed) return
    const card = scroller.querySelector(`article.msg[data-task-id="${CSS.escape(id)}"]`)
    if (card) landCard(card, scroller, Boolean(newestLast()))
  }
  const ro = new ResizeObserver(() => {
    clearTimeout(timer)
    timer = setTimeout(() => { void settle() }, RESIZE_SETTLE_MS)
  })
  for (const t of READER_INPUTS) scroller.addEventListener(t, leave, { passive: true })
  ro.observe(scroller)
  return () => {
    clearTimeout(timer)
    ro.disconnect()
    for (const t of READER_INPUTS) scroller.removeEventListener(t, leave)
  }
}
