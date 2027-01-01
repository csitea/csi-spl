/* SPL-9244 (owner HUM-10, t1 cf354a6b, msg f9e16425): the open issue's comments
   "flow according to the pre-pending or appending setting in the ui for topics
   and discussions", with a control in the dialog that reverses them. Settings ->
   Behaviour -> "Message order" rules until the reader reverses here; that choice
   is kept in this browser for every issue, never on the account, and reversing
   back drops it, so the setting rules again.

   The dialog's scroller also holds the description and the fields, so the feeds'
   useScrollAnchor (whose newest end is the scroller's own end) does not fit: the
   newest end here is the end of #issues-comment-flow, the comments with their box. */
import type { Ref } from 'vue'
import { storageGet, storageSet } from '~/utils/prefs.mjs'
import { displayOrder, type MessageOrder } from '~/utils/view-prefs.mjs'
import { layoutTop, scrollerOf } from '~/utils/scroll-anchor.mjs'
import { cardScrollDelta } from '~/utils/parent-section.mjs'
import { useViewPrefs } from '~/composables/useViewPrefs'
import type { SpoolMessage } from '~/types/spool'

const ORDER_KEY = 'spool.issue-comment-order'
const byId = (id: string) => (typeof document === 'undefined' ? null : document.getElementById(id))
const cardsOf = (flow: HTMLElement) => [...flow.querySelectorAll<HTMLElement>('[data-test=issues-comment]')]

/** What the reader looks at before a change: a comment, or the comment box's end. */
type Held = { scroller: HTMLElement, y: () => number | null, before: number }

/** `comments` oldest first, as the page holds them; `opened` the opened issue's object, null = none. */
export function useIssueCommentOrder(comments: Ref<SpoolMessage[]>, opened: Readonly<Ref<object | null>>) {
  const { messageOrder } = useViewPrefs()
  const choice = ref<MessageOrder | ''>('')
  onMounted(() => {
    const kept = storageGet(ORDER_KEY)
    if (kept === 'newest-first' || kept === 'newest-last') choice.value = kept
  })
  const order = computed<MessageOrder>(() => choice.value || messageOrder.value)
  const newestLast = computed(() => order.value === 'newest-last')
  /* displayOrder takes a feed's rows, newest first */
  const shownComments = computed(() => displayOrder(comments.value.slice().reverse(), order.value) as SpoolMessage[])

  function reverseComments() {
    const next: MessageOrder = newestLast.value ? 'newest-first' : 'newest-last'
    choice.value = next === messageOrder.value ? '' : next
    storageSet(ORDER_KEY, choice.value)
  }

  const view = shallowRef<IssueView | null>(null)
  watch(opened, (issue, _was, onClose) => {
    view.value = issue ? issueView() : null
    if (view.value) onClose(view.value.close)
  }, { immediate: true, flush: 'sync' })
  const landNewest = async (own = false) => { await view.value?.land(newestLast.value, own) }
  useHeldPlace(() => shownComments.value.map((c) => c.msg_id), newestLast, view)
  return { newestLast, shownComments, reverseComments, landNewest }
}

/** How long a landing follows cards that still grow, while the reader has not moved. */
const HOLD_MS = 2000
const READER_INPUTS = ['wheel', 'touchstart', 'keydown', 'pointerdown']

/* Has the reader moved in the open dialog? By a touch, wheel, key or press, or
   by a scroll that neither `scrollBy` nor a list grown shorter made. */
function readerWatch(onMoved: () => void) {
  let moved = false
  let landed = false
  /* where each scroller was left */
  const left = new WeakMap<Element, number>()
  const now = byId('issues-comment-flow')
  if (now) still(scrollerOf(now))

  function still(s: Element) { left.set(s, s.scrollTop) }
  function readerMoved() {
    moved = true
    onMoved()
  }
  function look(s: Element) {
    const was = left.get(s) ?? 0
    const top = s.scrollTop
    const cut = top < was && (!landed || top >= s.scrollHeight - s.clientHeight - 1)
    still(s)
    if (Math.abs(top - was) > 1 && !cut) readerMoved()
  }
  function scrollBy(s: Element, by: number) {
    look(s)
    s.scrollTop += by
    still(s)
  }
  /** a landing starts: what the reader did before it no longer counts */
  function start(s: Element) {
    still(s)
    moved = false
    landed = true
  }
  const onInput = () => { if (!moved && byId('issues-comment-flow')) readerMoved() }
  const onScroll = (e: Event) => {
    const flow = moved ? null : byId('issues-comment-flow')
    if (flow && e.target === scrollerOf(flow)) look(e.target as Element)
  }
  const how = { capture: true, passive: true }
  for (const t of READER_INPUTS) document.addEventListener(t, onInput, how)
  document.addEventListener('scroll', onScroll, how)
  function stop() {
    for (const t of READER_INPUTS) document.removeEventListener(t, onInput, how)
    document.removeEventListener('scroll', onScroll, how)
  }
  return { moved: () => moved, look, scrollBy, start, stop }
}

/* One opened issue's view, from its opening to its close. It brings the newest
   end into view: of an opened issue (newest last; newest first already opens on
   it; no comment, no landing: it opens at its top) and after the reader's own new
   comment, and keeps it there while the cards settle. The reader's first own move
   ends that, also one made before the comments have arrived: they are never
   pulled back. */
function issueView() {
  let closed = false
  let held: HTMLElement | null = null
  let letGo = () => {}
  const release = () => { letGo() }
  const reader = readerWatch(release)

  async function land(newestLast: boolean, own: boolean) {
    await nextTick()
    const flow = byId('issues-comment-flow')
    if (closed || !flow) return
    const s = scrollerOf(flow) as HTMLElement
    const newest = cardsOf(flow)[0]
    if (!own) {
      reader.look(s)
      if (!newestLast || !newest || reader.moved()) return
    }
    if (own && !newestLast && newest && inView(newest, s)) return
    reader.start(s)
    hold(flow, s, newestLast)
  }
  function hold(flow: HTMLElement, s: HTMLElement, newestLast: boolean) {
    release()
    const put = () => {
      const pad = parseFloat(getComputedStyle(s).paddingBottom) || 0
      reader.scrollBy(s, cardScrollDelta(flow.getBoundingClientRect(), s.getBoundingClientRect(), newestLast, pad))
    }
    const sizes = new ResizeObserver(() => {
      reader.look(s)
      if (held && flow.isConnected) put()
    })
    const timer = setTimeout(release, HOLD_MS)
    letGo = () => {
      letGo = () => {}
      held = null
      sizes.disconnect()
      clearTimeout(timer)
      s.style.overflowAnchor = ''
    }
    held = s
    /* the browser's own anchoring would read as the reader's scroll */
    s.style.overflowAnchor = 'none'
    put()
    for (let el: Element | null = flow; el; el = el === s ? null : el.parentElement) sizes.observe(el)
  }
  function close() {
    closed = true
    release()
    reader.stop()
  }
  return { land, release, close, scrollBy: reader.scrollBy, holds: (s: HTMLElement) => held === s }
}
type IssueView = ReturnType<typeof issueView>

/* newest first: the box may stay in view over the list (.issues-compose), so
   what is seen of the list starts under it */
function edgeUnderBox(view: DOMRect) {
  return Math.max(view.top, byId('issues-compose')?.getBoundingClientRect().bottom ?? view.top)
}

function inView(newest: HTMLElement, scroller: HTMLElement) {
  const r = newest.getBoundingClientRect()
  const s = scroller.getBoundingClientRect()
  return r.top >= edgeUnderBox(s) && r.bottom <= s.bottom
}

/* A comment that arrives, goes or comes back leaves what the reader looks at
   where it is; a reader at the box under the newest comment follows it, as in a
   feed read at its bottom. */
function useHeldPlace(keys: () => string[], newestLast: Ref<boolean>, view: Ref<IssueView | null>) {
  let held: Held | null = null
  let scroller: HTMLElement | null = null
  let last = newestLast.value

  function capture() {
    held = null
    const flow = byId('issues-comment-flow')
    if (!flow) return
    scroller = scrollerOf(flow) as HTMLElement
    /* the browser's own anchoring would move it a second time */
    scroller.style.overflowAnchor = 'none'
    if (last === newestLast.value) held = heldPlace(flow, scroller, last)
  }

  function restore() {
    const s = scroller
    scroller = null
    if (s) requestAnimationFrame(() => { if (!view.value?.holds(s)) s.style.overflowAnchor = '' })
    const now = held?.y() ?? null
    if (held && now !== null) view.value?.scrollBy(held.scroller, now - held.before)
    held = null
    if (last === newestLast.value) return
    last = newestLast.value
    view.value?.release()
    /* reversed: the view stays, so the control stays under the pointer; when it
       sits outside the scroller (the discussion fills the dialog) show the newest end */
    if (s && !s.contains(byId('issues-comment-order'))) void view.value?.land(last, true)
  }

  watch(keys, capture, { flush: 'pre' })
  watch(keys, restore, { flush: 'post' })
}

function heldPlace(flow: HTMLElement, scroller: HTMLElement, newestLast: boolean): Held | null {
  const view = scroller.getBoundingClientRect()
  const end = flow.getBoundingClientRect().bottom
  if (newestLast && end > view.top && end <= view.bottom + 1) {
    const y = () => layoutTop(flow) + flow.offsetHeight
    return { scroller, y, before: y() }
  }
  const edge = newestLast ? view.top : edgeUnderBox(view)
  const cards = cardsOf(flow)
  if (!cards[0] || cards[0].getBoundingClientRect().top >= edge) return null
  const row = cards.find((c) => c.getBoundingClientRect().bottom > edge)
  if (!row) return null
  return { scroller, y: () => (row.isConnected ? layoutTop(row) : null), before: layoutTop(row) }
}
