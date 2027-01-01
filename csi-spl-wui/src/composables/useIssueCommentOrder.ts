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
import { useViewPrefs } from '~/composables/useViewPrefs'
import type { SpoolMessage } from '~/types/spool'

const ORDER_KEY = 'spool.issue-comment-order'
const byId = (id: string) => (typeof document === 'undefined' ? null : document.getElementById(id))
const cardsOf = (flow: HTMLElement) => [...flow.querySelectorAll<HTMLElement>('[data-test=issues-comment]')]

/** What the reader looks at before a change: a comment, or the comment box's end. */
type Held = { scroller: HTMLElement, y: () => number | null, before: number }

/** `comments` oldest first, as the page holds them. */
export function useIssueCommentOrder(comments: Ref<SpoolMessage[]>) {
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

  const landNewest = (own = false) => land(newestLast.value, own)
  useHeldPlace(() => shownComments.value.map((c) => c.msg_id), newestLast)
  return { newestLast, shownComments, reverseComments, landNewest }
}

/* The newest end into view: an opened issue (newest last; newest first already
   opens on it) and the reader's own new comment. */
async function land(newestLast: boolean, own: boolean) {
  await nextTick()
  const flow = byId('issues-comment-flow')
  if (!flow || (!own && !newestLast)) return
  const scroller = scrollerOf(flow) as HTMLElement
  const newest = cardsOf(flow)[0]
  if (own && !newestLast && newest && inView(newest, scroller)) return
  const { landCard } = await import('~/utils/parent-section-open.mjs')
  if (flow.isConnected) landCard(flow, scroller, newestLast)
}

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
function useHeldPlace(keys: () => string[], newestLast: Ref<boolean>) {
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
    if (s) requestAnimationFrame(() => { s.style.overflowAnchor = '' })
    const now = held?.y() ?? null
    if (held && now !== null) held.scroller.scrollTop += now - held.before
    held = null
    if (last === newestLast.value) return
    last = newestLast.value
    /* reversed: the view stays, so the control stays under the pointer; when it
       sits outside the scroller (the discussion fills the dialog) show the newest end */
    if (s && !s.contains(byId('issues-comment-order'))) void land(last, true)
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
