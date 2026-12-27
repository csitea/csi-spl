<template>
  <section
    ref="root"
    class="live-feed"
    role="feed"
    :aria-busy="loading ? 'true' : 'false'"
    :aria-label="label"
  >
    <p v-if="search" class="search-chip">
      {{ t('feed.filter_label') }} <strong>{{ search }}</strong> · {{ t('feed.matches', { count: rows.length + (hasOlder ? '+' : '') }) }}
      <button class="btn ghost" type="button" @click="$emit('clear-search')">{{ t('feed.clear') }}</button>
    </p>
    <p v-if="clickable" id="feed-open-hint" class="sr-only">{{ t('feed.open_topic_hint') }}</p>
    <div v-if="!newestLast" class="new-pill-wrap">
      <button v-if="pill" class="btn new-pill" type="button" :aria-label="t('feed.new_pill_label')" data-testid="new-pill" @click="jump">
        ↑ {{ t('feed.new_pill', { n: pill }) }}
      </button>
      <!-- CLE-77804: jump to the New-messages divider when it is scrolled away. -->
      <button v-if="showUnreadJump" class="btn new-pill" type="button" :aria-label="t('feed.unread_jump_label')" data-testid="unread-jump" @click="jumpToUnread">
        ↑ {{ t('feed.unread_jump', { n: newCount }) }}
      </button>
    </div>
    <!-- Newest last (topic c6994436): Load more for older rows sits ABOVE the
         first row, where the older rows go. -->
    <div v-if="olderAbove && hasOlder" class="older-sentinel older-sentinel--top">
      <button
        class="btn ghost load-more"
        type="button"
        data-testid="load-more"
        :disabled="loadingOlder"
        :aria-busy="loadingOlder ? 'true' : 'false'"
        @click="$emit('older')"
      >
        {{ loadingOlder ? t('feed.loading_older') : t('feed.load_more') }}
      </button>
    </div>
    <!-- SPL-2146: a long channel feed draws the rows near the viewport; this
         spacer and the one after the rows stand for the others (useFeedWindow) -->
    <div v-if="windowed" :ref="spacerTop" class="feed-spacer" data-testid="feed-spacer" aria-hidden="true" />
    <TransitionGroup :name="newestLast ? 'append' : 'prepend'" :css="transitionsReady && !windowed" tag="div" class="live-rows" :data-order="newestLast ? 'newest-last' : undefined">
      <!-- CLE-77804 (topic 1e7d56b8): feedItems interleaves the "New messages"
           divider with the rows so each iteration renders exactly ONE keyed
           element (the key lives on the <template>, as Vue requires). The
           divider marks where the unread block starts: newest-last reads top to
           bottom so it sits BEFORE the earliest unread; newest-first has the
           unread at the top, so it sits AFTER it. -->
      <template v-for="it in drawnItems" :key="it.key">
        <div
          v-if="it.divider"
          class="new-divider"
          data-testid="new-divider"
          role="separator"
          :aria-label="t('feed.unread_divider')"
        >
          <span class="new-divider__label">{{ t('feed.unread_divider') }}</span>
        </div>
        <!-- Spec 061 3.6 (lane L10): a reused agent id - the previous
             holder's messages sit on the far side of this line. -->
        <div
          v-else-if="it.seat"
          class="new-divider seat-divider"
          data-testid="seat-divider"
          role="separator"
          :aria-label="seatLabel"
        >
          <span class="new-divider__label">{{ seatLabel }}</span>
        </div>
        <!-- HUM-10 (owner, t1 topics 6fc56905 / 3e073a95): replies this
             viewer hid by a swipe left (this device only). One thicker line
             stands where a run of them was; a tap shows them again. -->
        <button
          v-else-if="it.hidden"
          type="button"
          class="hidden-cards-line"
          data-testid="hidden-cards-line"
          :data-hidden-ids="it.hidden.join(' ')"
          :aria-label="t('feed.hidden_show', { n: it.hidden.length }, it.hidden.length)"
          :title="t('feed.hidden_show', { n: it.hidden.length }, it.hidden.length)"
          @click="hiddenCards.show(it.hidden)"
        >
          <span class="hidden-cards-line__bar" aria-hidden="true" />
        </button>
        <MessageCard
          v-else-if="it.msg"
          :msg="it.msg"
          :posinset="it.i + 1"
          :setsize="hasOlder ? -1 : shown.length"
          :topic-link="openable(it.msg)"
          :count="countFor && countedRow(it.msg) ? countFor(String(it.msg.task_id || '')) : 0"
          :unread="countedRow(it.msg) ? cardNew.repliesNew(it.msg) : 0"
          :opener-new="unreadFor && countedRow(it.msg) ? cardNew.openerNew(it.msg) : false"
          :hub-unread="unreadFor && countedRow(it.msg) ? cardNew.hubUnread(it.msg) : 0"
          :always-topic="alwaysTopic"
          :clickable="clickable"
          :selected="isSelected(it.msg)"
          :since-ms="sinceMs"
          :editable="canEdit(it.msg)"
          :merge-prev="mergeTarget(it.msg, 'previous')"
          :merge-next="mergeTarget(it.msg, 'next')"
          :current-task-id="currentTaskId"
          :clip-mode="clipModeFor()"
          :topic-menu="topicMenuFor(it.msg)"
          :move-ctx="paneMoveCtx"
          :last-msg-id="paneLatestId || undefined"
          :pane-opener="paneOpener"
          :awaiting="awaitingOf(it.msg)"
          :pinned-new="isPinned(it.msg)"
          :topic-select="selectableOf(it.msg)"
          :msg-tag-chips="msgTagChips"
          :list-sort="listSort"
          :class="{ pending: it.msg.pending, 'msg--new': isNew(it.msg) }"
          :data-key="it.msg.msg_id"
          :data-pending="it.msg.pending ? 'true' : undefined"
          :data-unread="isNew(it.msg) ? 'true' : undefined"
          @open-topic="(row: SpoolMessage) => { cardNew.opened(row); $emit('open-topic', row) }"
          @edited="(row: SpoolMessage) => $emit('edited', row)"
          @deleted="(row: SpoolMessage) => $emit('deleted', row)"
          @reacted="(update: ReactionUpdate) => $emit('reacted', update)"
        />
      </template>
    </TransitionGroup>
    <div v-if="windowed" :ref="spacerBottom" class="feed-spacer" data-testid="feed-spacer" aria-hidden="true" />
    <!-- SPL-2141: a parent may say more here (a channel's start, MessageFeed) -->
    <slot v-if="!loading && !failed && !rows.length" name="empty" :search="search">
      <p class="muted empty">{{ search ? t('feed.no_matches') : (emptyText || t('feed.empty')) }}</p>
    </slot>
    <div v-if="newestLast" class="new-pill-wrap new-pill-wrap--bottom">
      <button v-if="showUnreadJump" class="btn new-pill" type="button" :aria-label="t('feed.unread_jump_label')" data-testid="unread-jump" @click="jumpToUnread">
        ↓ {{ t('feed.unread_jump', { n: newCount }) }}
      </button>
      <button v-if="pill" class="btn new-pill" type="button" :aria-label="t('feed.new_pill_label')" data-testid="new-pill" @click="jump">
        ↓ {{ t('feed.new_pill', { n: pill }) }}
      </button>
    </div>
    <div v-if="hasOlder && !olderAbove" class="older-sentinel">
      <button
        class="btn ghost load-more"
        type="button"
        data-testid="load-more"
        :disabled="loadingOlder"
        :aria-busy="loadingOlder ? 'true' : 'false'"
        @click="$emit('older')"
      >
        {{ loadingOlder ? t('feed.loading_older') : t('feed.load_more') }}
      </button>
    </div>
    <p class="sr-only" aria-live="polite">{{ announce }}</p>
    <!-- Phone thread only: one round arrow. Away from the newest end it
         jumps there; at that end it jumps to the oldest. Hidden while a
         card of this feed is being edited: it sat on Save (SPL-5315). -->
    <button
      v-if="phone && props.holdScroll && jumpEnds.show && !feedEditing"
      type="button"
      class="thread-jump"
      data-testid="thread-jump"
      :data-end="jumpEnds.show"
      :data-dir="jumpEnds.dir"
      :aria-label="t(jumpEnds.show === 'newest' ? 'feed.new_pill_label' : 'feed.jump_oldest')"
      @click="jumpThreadEnd"
    >
      <UiIcon :name="jumpEnds.dir === 'up' ? 'chevron-up' : 'chevron-down'" :size="22" />
    </button>
    <!-- A #msg near the end of the thread cannot reach the top of the pane
         unless a viewport of room follows it. Kept while that hash is open. -->
    <div v-if="landTail" data-land-tail aria-hidden="true" :style="{ height: landTail + 'px' }" />
  </section>
</template>

<script setup lang="ts">
import { pendingDeleteId } from '~/composables/useDeleteUndo'
import type { ReactionUpdate, SpoolMessage } from '~/types/spool'
import { useScrollAnchor } from '~/composables/useScrollAnchor'
import { useTopicStore } from '~/stores/topic'
import { isSelectedRow } from '~/utils/topic-open.mjs'
import { useMessageEdit } from '~/composables/useMessageEdit'
import { mergeableSourceIn, neighborIn, threadNeighbors } from '~/utils/msg-menu.mjs'
import { useLive } from '~/composables/useLive'
import { countUnread, firstUnreadId, isUnread } from '~/utils/read-cursor.mjs'
import { countsUnread } from '~/utils/issue-unread.mjs'
import { useTopicCardNew } from '~/composables/useTopicCardNew'
import { useUnreadOrder } from '~/composables/useUnreadOrder'
import { seatDividerId } from '~/utils/seat-divider.mjs'
import { collapseHiddenRuns } from '~/utils/hidden-cards.mjs'
import { useHiddenCards } from '~/composables/useHiddenCards'
import { isoDateTime } from '~/utils/date-iso.mjs'
import { isViewersOwn } from '~/utils/typed-by.mjs'
import { isTopicCard, latestMessageId } from '~/utils/topic-archive.mjs'
import { paneOpenerRow } from '~/utils/move.mjs'
import { useCardClip, type CardClipPane } from '~/composables/useCardClip'
import { useThreadAwait, type AwaitMark } from '~/composables/useAwaitReply'
import { useViewPrefs } from '~/composables/useViewPrefs'
import { displayOrder } from '~/utils/view-prefs.mjs'
import { pinEdge } from '~/utils/topic-list-order.mjs'
import { useMobileStack } from '~/composables/useMobileStack'
import { provideFeedEditing } from '~/composables/useFeedEditing'
import { perfDelivered, perfFeed, perfFeedState, perfOn, perfWatchRouter } from '~/utils/perf-mark.mjs'
import { selectableCard, useTopicSelectStore, type TopicSelectMatcher } from '~/stores/topicSelect'

/* 013: newest first under the Omnibox; entering rows animate. The first page is 30 rows; a Load more
   button under the last row asks for the next 30 (held rows first, then the hub, before=<cursor>).
   US7: a reader scrolled down keeps their place when rows arrive on top, and gets a "new" pill.
   Topic c6994436: `rows` always come newest first (so every window holds the
   newest N); a person who picked "newest last" sees them reversed, Load more
   above the first row, and the pill (↓) at the bottom. */
const props = defineProps<{
  rows: SpoolMessage[]
  hasOlder: boolean
  loading?: boolean
  /** the next older page is in flight — the button waits for it */
  loadingOlder?: boolean
  search?: string
  label: string
  lastLive?: SpoolMessage | null
  currentTaskId?: string | null
  /** /channel and /dm (X3): every card is a topic root with a reply count. */
  countFor?: (taskId: string) => number
  /** CLE-77804 (topic 35053f95): the reader's unread reply count per topic. */
  unreadFor?: (taskId: string) => number
  /** Only this row carries the reply count (a thread pane: its first message, not every reply). */
  countMsgId?: string
  alwaysTopic?: boolean
  /** a click (or Enter / Space) anywhere on a row opens its topic. */
  clickable?: boolean
  /** what "no rows" says here — in a topic pane that is "no replies yet". */
  emptyText?: string
  /** SPL-1839: the load failed; the error notice above says so, "no rows" would be false. */
  failed?: boolean
  /** topic-pane clock (Date.now()); omitted on channel / lobby cards */
  sinceMs?: number
  /** A thread. A new row must not move this list, and nothing scrolls it back. */
  holdScroll?: boolean
  /** The middle pane: every card carries the Open button, which opens its
      topic in the right (threads) pane. Owner, 2026-09-25: "the button should
      be displayed only on the middle pane and it should work so that it will
      open the topic". A thread pane never passes it. */
  openButton?: boolean
  /** A thread pane: its opening card carries the topic menu (Archive,
      Delete, Move, Merge), the same entries the middle card shows. Replies
      stay message menus. The Open button stays middle-only. Without this,
      the menu on the opener while the discussion is open is a message menu,
      so the topic options never appear (t1 cd9b0f47). */
  topicCardMenu?: boolean
  /** spec 212 M3 (R7 W1): the cards show their message tags as filter chips (a topic pane only). */
  msgTagChips?: boolean
  /** a middle-pane feed of level-1 cards takes the pane's height
      mode (titles / 5 rows / full). SPL-945: a thread (the right pane, the
      /t page) passes it too, with clipPane="thread" - its own mode. SPL-963:
      the thread's root card takes that mode as well, so the buttons change
      a thread that has no replies yet. */
  clip?: boolean
  clipPane?: CardClipPane
  /** SPL-1024: a thread whose rows may be moved to another topic (the right pane). */
  moveCtx?: { channel?: string | null, opener?: string, topic?: string } | null
  /** a topic pane's rows read apart from its window: the oldest row, the pinned root */
  openerRows?: Array<SpoolMessage | null | undefined>
  /** CLE-77804 (topic 1e7d56b8): the read cursor frozen when this feed was
      opened. Messages after it are "new": the divider goes before the first,
      they carry a fading highlight, and a "N new" button jumps to the divider.
      null / undefined (a never-read feed, or a pane that opts out) shows none. */
  unreadBoundary?: { ts: string, id: string } | null
  /** HUM-10: a topic pane's latest message (it offers Archive topic). A
      topic-card-menu feed that names none uses its newest stored row. */
  lastMsgId?: string
  /** Spec 061 3.6 (lane L10): when a DM peer's reused agent id was seated by
      its current holder (view-v1 §4.1 boxes[].seated_at). The "new holder
      since" divider goes before that holder's first message. '' = none. */
  seatedAt?: string
  /** SPL-1994: a list of topic rows (/channel, /dm) marks a row whose topic
      waits for an agent's answer; a thread (clipPane "thread") marks the post. */
  awaitFor?: (taskId: string) => AwaitMark
  virtual?: boolean /* SPL-2146: draw only the rows near the viewport (the channel feed) */
  /** spec 189 B3: a channel's topic list only (never a thread): the viewer's own
      new topics, oldest send first, drawn at the very edge new posts go to. */
  pinIds?: readonly string[]
  /** SPL-9665 (spec 150 B8a): a channel's discussion list only: its sort, handed to every card. */
  listSort?: string
  /** SPL-9666: a channel's topic list: `rows` come in drawn order (top
      first), already in the chosen sort; neither the Message order nor the
      unread edge moves them. pinIds still go to the edge. */
  ordered?: boolean
  /** SPL-9668: newest last, but the list goes on at its end (Priority, 1 at the top):
      Load more stands under the last row and the list opens at its top. */
  olderAtEnd?: boolean
}>()
const emit = defineEmits<{ older: [], 'clear-search': [], 'open-topic': [msg: SpoolMessage], edited: [msg: SpoolMessage], deleted: [msg: SpoolMessage], reacted: [update: ReactionUpdate] }>()

const { t } = useI18n({ useScope: 'global' })
const topic = useTopicStore()
const people = useHumanNames()
const { mode: clipMode } = useCardClip(props.clipPane)
function countedRow(msg: SpoolMessage) {
  return !props.countMsgId || msg.msg_id === props.countMsgId
}
/* SPL-1994: the hourglass - a thread marks its waiting post, a topic list
   asks its host per row */
const threadAwait = useThreadAwait(() => props.rows, () => props.clipPane === 'thread' && !props.awaitFor)
function awaitingOf(msg: SpoolMessage): AwaitMark {
  /* SPL-2026: a pending row spins from the click; one held for the network does not */
  if (msg.waiting) return null
  if (props.awaitFor) return countedRow(msg) ? props.awaitFor(String(msg.task_id || '')) : null
  return threadAwait(msg)
}
function clipModeFor() {
  return props.clip ? clipMode.value : undefined
}
const root = ref<HTMLElement | null>(null)
const { newestLast } = useViewPrefs()
/* newest last: older rows and Load more stand above the first one, but for olderAtEnd (SPL-9668) */
const olderAbove = computed(() => newestLast.value && !props.olderAtEnd)
const { viewerId } = useMessageEdit()
/* SPL-2422 / SPL-2506: a counted topic card's unseen opener and hub unread (the template and `shown` ask; before `shown`, which setup reads at once) */
const cardNew = useTopicCardNew(() => props.unreadBoundary, viewerId, props)
/* SPL-2506: cards and replies with unread go to the edge new posts go to, the most at the very edge;
   a thread's opener stays on top (A6), only its replies move. Not a channel's topic list
   (`ordered`, SPL-9666, owner msg 7040e142): there the chosen sort alone decides. */
const unreadOrder = useUnreadOrder()
/* The middle pane marks every card. A thread marks only its opening card:
   its earliest card, not every level-1 row - an agent's DM answer is stored
   at level 1 and is a reply that may move (owner, t1 ffc3b83c). */
const openerRow = computed(() => (props.topicCardMenu
  ? paneOpenerRow(props.rows, { named: String(props.moveCtx?.opener || ''), known: props.openerRows || [], hasOlder: props.hasOlder, taskId: String(props.moveCtx?.topic || '') }) as SpoolMessage | null
  : null))
const openerId = computed(() => String(openerRow.value?.msg_id || ''))
const unreadRank = (m: SpoolMessage) => (openerId.value && String(m.msg_id) === openerId.value ? 0 : countedRow(m) ? cardNew.unseen(m) : Number(isNew(m)))
/* the rows in DOM (= reading) order */
/* CLE-77840: a reply deleted with the Delete key stays hidden while its Undo
   window is open, even if a re-read brings the hub's (not yet deleted) row back.
   Spec 189 B3: the pinned new topics go last, so no other step moves a card past them (C1). */
const shown = computed(() => {
  const rows = props.rows.filter((m) => !pendingDeleteId.value || String(m.msg_id || '') !== pendingDeleteId.value)
  const drawn = props.ordered ? rows : unreadOrder.order(displayOrder(rows, newestLast.value ? 'newest-last' : 'newest-first') as SpoolMessage[], unreadRank, (m) => String(m.ts || ''))
  return pinEdge(drawn, props.pinIds, { atEnd: newestLast.value })
})
const pinSet = computed(() => new Set(props.pinIds || []))
function isPinned(m: SpoolMessage) {
  return pinSet.value.size > 0 && pinSet.value.has(String(m.task_id || ''))
}
/* Newest last: a thread follows new replies too while its reader sits at the
   bottom (A6); a reader scrolled up in it is never moved. */
const { pill, jump, hold } = useScrollAnchor(
  root,
  () => shown.value.map((m) => String(m.msg_id)),
  (id) => Boolean(props.rows.find((m) => m.msg_id === id)?.pending),
  () => props.holdScroll !== true || newestLast.value,
  () => olderAbove.value,
)
/* perf r6 row 06 (SPL-2580): the cold load paints with no enter transition per row (#lobby
   lands in two batches: room task, then its topics); the CSS turns on 400 ms after rows settle. */
const transitionsReady = ref(false)
let gateTimer: ReturnType<typeof setTimeout> | undefined
const stopGate = watch(() => [props.rows.length, props.loading] as const, ([n, busy]) => { clearTimeout(gateTimer); if (n && !busy) gateTimer = setTimeout(() => { transitionsReady.value = true; stopGate() }, 400) }, { immediate: true })

/* CLE-77804: the New-messages divider. `firstNewId` is the earliest message the
   reader had not seen when the feed opened (the boundary is frozen by the page,
   so it stays put while markRead advances the live cursor and clears the badge).
   isNew() drives the fading highlight; newCount the jump button. The reader's
   OWN messages are never new (HUM-24, topic 311427c6): sending one must not
   push it under the divider or bump the "N new" count. */
function isOwn(m: SpoolMessage) {
  return isViewersOwn(m, viewerId.value)
}
/* SPL-9453: in #issues only a line that tags the reader can be new */
const countable = computed(() => shown.value.filter((m) => countsUnread(m, viewerId.value)))
const firstNewId = computed(() => (props.unreadBoundary ? firstUnreadId(countable.value, props.unreadBoundary, viewerId.value) : ''))
const newCount = computed(() => (props.unreadBoundary ? countUnread(countable.value, props.unreadBoundary, viewerId.value) : 0))
function isNew(m: SpoolMessage) {
  return Boolean(props.unreadBoundary) && !isOwn(m) && isUnread(m, props.unreadBoundary) && countsUnread(m, viewerId.value)
}

/* Spec 061 3.6 (lane L10): the first message of a reused id's current holder. */
const seatId = computed(() => (props.seatedAt ? seatDividerId(shown.value, props.seatedAt) : ''))
const seatLabel = computed(() => t('feed.seat_divider', { when: isoDateTime(props.seatedAt || '') }))

/* The rows with the dividers interleaved (one keyed element per iteration).
   Each divider sits on the older side of its message: before it newest-last,
   after it newest-first. */
type FeedItem = { key: string, divider?: true, seat?: true, hidden?: string[], msg?: SpoolMessage, i: number }
/* HUM-10: a thread folds the replies hidden on this device (swipe left) */
const hiddenCards = useHiddenCards()
const feedItems = computed<FeedItem[]>(() => {
  const items = feedRows.value
  if (!props.holdScroll || !hiddenCards.ids.value.length) return items
  return collapseHiddenRuns(items, hiddenCards.isHidden) as FeedItem[]
})
/* One card per shown message, with the seat divider ahead of the new divider
   before the card they mark; newest-first (newestLast false) flips that, so
   the dividers follow the card in reverse order. */
const feedRows = computed<FeedItem[]>(() => {
  const out: FeedItem[] = []
  const fid = firstNewId.value
  const sid = seatId.value
  for (const [i, m] of shown.value.entries()) {
    const before: FeedItem[] = []
    if (sid && m.msg_id === sid) before.push({ key: '__seat-divider__', seat: true, i: -1 })
    if (fid && m.msg_id === fid) before.push({ key: '__new-divider__', divider: true, i: -1 })
    const card: FeedItem = { key: String(m.msg_id), msg: m, i }
    if (newestLast.value) out.push(...before, card)
    else out.push(card, ...before.reverse())
  }
  return out
})
const { drawnItems, windowed, spacerTop, spacerBottom, drawRow } = useFeedWindow({ items: () => feedItems.value, on: () => props.virtual === true, root }) /* SPL-2146 */

/* CLE-77905: no unread jump on a phone (useLiveFeedUnreadJump); the thread arrow is phone-only */
const phone = useMobileStack().isMobile
/* the phone thread's arrow to its other end (useLiveFeedThreadEnds) */
/* SPL-5315: how many of this feed's cards have their editor open */
const feedEditing = provideFeedEditing()
const { jumpEnds, measureJump, jumpThreadEnd } = useLiveFeedThreadEnds({ root, phone, newestLast, holdScroll: () => props.holdScroll, rowCount: () => props.rows.length })
/* CLE-77804 / SPL-2430: the "N new" jump and the landing on open (useLiveFeedUnreadJump) */
const { showUnreadJump, jumpToUnread } = useLiveFeedUnreadJump({ props, root, phone, newestLast, countable, viewerId, firstNewId, newCount, pill, hold, drawRow, measureJump })
onUnmounted(() => clearTimeout(gateTimer))

const announce = computed(() => {
  const m = props.lastLive
  /* SPL-6: a named human is announced by the display name; anyone else as id@box */
  return m ? t('feed.announce_new', { who: people.label(String(m.from || ''), m.from_box) }) : ''
})

/* `e` is offered only on the viewer's OWN browser-authored rows —
   the hub refuses anything else, and a shortcut that opens an editor the
   server will 403 is a defect. The predicate lives in utils/msg-edit.mjs. */
const { canEdit } = useMessageEdit()

const liveConn = useLive()

/** The neighbor in this thread the viewer can both edit and, by deleting this row, fold into. */
/* one sort per thread per `rows`, read twice per card (CLE-35075) */
const neighbors = computed(() => threadNeighbors(props.rows))
function mergeTarget(m: SpoolMessage, which: 'previous' | 'next') {
  if (!canEdit(m)) return null
  const other = neighborIn(neighbors.value, m, which) as SpoolMessage | null
  if (!other || !canEdit(other)) return null
  /* a topic's card is never merged away (hub 409 is_card) */
  if (!mergeableSourceIn(neighbors.value, m, liveConn.lobbyTaskId.value)) return null
  return other
}

/* a pasted or clicked link to a thread line lands on it (useLiveFeedMessageJump) */
const route = useRoute()
const { landTail } = useLiveFeedMessageJump({ props, root, hold, older: () => emit('older') })

/* Spec 066 L6: the timings that end on this feed's paint - M2 the page
   load's first messages, M3 an own send confirmed, M5 a view switch - and M4
   a live row from someone else. A no-op with RUM off. The view key of a
   thread is its topic; of any other feed, its page. */
const perfState = perfFeedState()
perfWatchRouter(useRouter())
watch(() => [props.rows, props.loading, props.label, props.currentTaskId, route.path] as const, () => {
  const thread = props.holdScroll === true
  perfFeed(perfState, {
    rows: props.rows,
    loading: props.loading === true,
    key: thread ? `t|${props.currentTaskId || ''}` : `p|${route.path}|${props.label}`,
    path: route.path,
    thread,
    own: isOwn,
  })
}, { immediate: true })
watch(() => props.lastLive, (m) => {
  if (m && perfOn() && !isOwn(m) && props.rows.some((r) => r.msg_id === m.msg_id)) perfDelivered(m)
})

function openable(m: SpoolMessage) {
  if (props.openButton) return Boolean(m.task_id)
  return Boolean(m.task_id && props.currentTaskId && m.task_id !== props.currentTaskId)
}
function topicMenuFor(m: SpoolMessage) {
  if (props.openButton) return true
  if (!props.topicCardMenu || !isTopicCard(m)) return false
  return !openerId.value || String(m.msg_id) === openerId.value
}
/* HUM-10 (owner, t1 7de82b71): in a thread pane only its latest message
   swipes to archive, on the opener's permission (MessageCard). An opener
   past the loaded page is named by id alone (no level = a card). */
const paneLatestId = computed(() => (props.topicCardMenu ? props.lastMsgId || latestMessageId(props.rows) : ''))
const paneOpener = computed<SpoolMessage | null | undefined>(() => (props.topicCardMenu ? openerRow.value : undefined))
/* the pane's move context names that opener, so a later level-1 row moves as a reply */
const paneMoveCtx = computed(() => (props.moveCtx && openerId.value ? { ...props.moveCtx, opener: openerId.value } : props.moveCtx))

/* Spec 186 7.1.6 (row M3): the middle pane's topic cards of a channel (the
   lobby, general and, SPL-9430, #issues included) carry the select phase's
   box; a DM card and a thread's rows do not. The page's tickable topics, in
   reading order, feed the bar's page box and shift-range; the feed's pager
   feeds "Select all N matching" (it pages under the list's own filter). */
const topicSelect = useTopicSelectStore()
function selectableOf(m: SpoolMessage) {
  return selectableCard(m, Boolean(props.openButton))
}
const cardTitleOf = (m: SpoolMessage) => String(m.body || '').split('\n')[0]!.trim().slice(0, 140)
let dropShown = () => {}
watchEffect(() => {
  if (!props.openButton) return
  dropShown = topicSelect.setShown(shown.value.filter(selectableOf).map((m) => ({ task_id: String(m.task_id), channel: String(m.channel || ''), title: cardTitleOf(m), issue: String(m.issue_key || '') })))
})
/** one older page: asked for, then waited on until the feed is no longer loading */
function loadOlderOnce(): Promise<void> {
  emit('older')
  return new Promise((resolve) => {
    const stop = watch(() => props.loadingOlder, (busy) => { if (!busy) { stop(); resolve() } })
    void nextTick(() => { if (!props.loadingOlder) { stop(); resolve() } })
  })
}
const feedMatcher: TopicSelectMatcher = { more: () => props.hasOlder, load: loadOlderOnce }
onMounted(() => { if (props.openButton) topicSelect.matcher = feedMatcher })
onBeforeUnmount(() => {
  if (topicSelect.matcher === feedMatcher) topicSelect.matcher = null
  dropShown() // only its own list: the next page's feed may have set one already
})

/* The row the open topic is rooted at stays selected. The title in the
   right pane is selected as well, so selecting that pane does not clear this row. */
function isSelected(m: SpoolMessage) {
  return Boolean(props.clickable) && isSelectedRow(m, topic.target)
}
</script>

<style scoped>
/* Newest last (topic c6994436): the mirror of main.css .prepend-* - a new
   row rises from below; the pill sticks to the bottom edge of the feed. */
.append-enter-active { transition: transform .22s ease-out, opacity .22s ease-out; }
.append-enter-from { transform: translateY(12px); opacity: 0; }
.append-move { transition: transform .22s ease-out; }
/* A row the window drops sits at the TOP here. TransitionGroup would keep it
   in the flow for one more frame (a leave with no duration), after the anchor
   has measured, and the view would jump by its height: out of the flow now. */
.append-leave-active { display: none; }
@media (prefers-reduced-motion: reduce) {
  .append-enter-active, .append-move { transition: none; }
}
/* HUM-10: the thicker line where hidden replies are; the whole strip is the
   tap target (a phone thumb), the bar inside it is what shows */
.hidden-cards-line {
  display: flex;
  align-items: center;
  width: 100%;
  min-height: 24px;
  padding: 0 12px;
  border: 0;
  background: transparent;
  cursor: pointer;
}
.hidden-cards-line__bar {
  flex: 1;
  height: 4px;
  border-radius: var(--radius-pill);
  background: var(--color-muted);
}
.hidden-cards-line:hover .hidden-cards-line__bar,
.hidden-cards-line:focus-visible .hidden-cards-line__bar { background: var(--color-accent); }
.hidden-cards-line:focus-visible { outline: 2px solid var(--color-accent); outline-offset: -2px; }
.new-pill-wrap--bottom { top: auto; bottom: 8px; align-items: flex-end; }
/* Above the dock and the keyboard. The rule exists only at the phone width. */
@media (max-width: 820px) {
  .thread-jump {
    position: fixed;
    z-index: 15;
    inset-inline-end: 16px;
    bottom: calc(12px + var(--kb-inset, 0px) + max(var(--composer-dock-h, 0px), env(safe-area-inset-bottom, 0px)));
    width: var(--tap, 44px);
    height: var(--tap, 44px);
    display: inline-flex;
    align-items: center;
    justify-content: center;
    padding: 0;
    border: 1px solid var(--color-border);
    border-radius: 50%;
    background: var(--color-surface);
    color: var(--color-fg);
    box-shadow: 0 2px 8px rgba(0, 0, 0, 0.22);
    cursor: pointer;
  }
  .thread-jump:focus-visible { outline: 2px solid var(--color-accent); outline-offset: 2px; }
}
</style>
