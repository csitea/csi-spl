<template>
  <aside
    v-if="topic.open"
    class="topic live-pane"
    :class="{ selected: topic.paneSelected }"
    data-pane="topic"
    data-test="topic-section"
    data-section="channel"
    :data-selected="topic.paneSelected ? 'true' : undefined"
    :data-order="newestLast ? 'newest-last' : 'newest-first'"
    :aria-label="heading"
    @click="onTopicPaneClick"
  >
    <!-- Owner 2026-09-26 (prd topic b8cbfbe1): the X first, then the title.
         SPL-5349 (owner HUM-10, t1 2fafde5c): the title is shown in full
         (it wraps) and the controls go to a second row. SPL-945: the
         replies' height control at the right edge; lazy, so the shell's
         initial chunk does not grow. -->
    <header>
      <!-- SPL-9331 (owner HUM-10, t1 96cccb6b msgs 587cbf7b, 49555bc5, e9774173): a phone's first row, the issues
           stripe: the issues' line, then pause and Archive at its right end. The Paused / Archived badge takes
           its button's slot; the stripe and both slots are there from the first frame, issues or not. -->
      <div v-if="phone" class="topic-stripe" data-test="topic-stripe">
        <LazyTopicIssueChips :task-id="String(topic.parentTaskId || '')" />
        <span class="topic-stripe__slot topic-stripe__slot--pause">
          <LazyPausedBadge v-if="topic.parentTaskId && paused" header :task-id="topic.parentTaskId" :card="openingCard" />
          <TopicPauseControl v-else-if="topic.parentTaskId" :task-id="topic.parentTaskId" :card="openingCard" :archived-at="archivedAt" />
        </span>
        <span class="topic-stripe__slot">
          <ArchivedBadge v-if="archivedAt" :at="archivedAt" :show-when="true" :task-id="topic.parentTaskId || ''" @unarchived="archivedAt = ''" />
          <TopicArchiveButton v-else-if="topic.parentTaskId" :task-id="String(topic.parentTaskId)" :card="headCard" />
        </span>
      </div>
      <!-- SPL-1133: the X at the chosen corner (Mac = here, the default) -->
      <!-- SPL-9331 (owner HUM-10, t1 96cccb6b msg 3948f4f5): the title is cut at 2 lines at every width; a tap or click (or Enter / Space when focused) shows it whole, a second cuts it again (main.css) -->
      <UiCloseButton side="start" class="icon-btn topic-close" data-test="topic-pane-close" @click="topic.close()" />
      <strong class="topic-heading__title" :class="{ 'is-archived': archivedAt, 'is-whole': titleWhole }" data-test="topic-heading" data-selected="true" aria-current="true" :title="heading" tabindex="0" role="button" :aria-expanded="titleWhole" @click="titleWhole = !titleWhole" @keydown.enter.space.self.prevent="titleWhole = !titleWhole"><span v-if="titleText" class="topic-heading__label">{{ t('topic.list_title', { text: '' }) }}</span><NuxtLink v-if="issueKey && titleText" class="topic-heading__text topic-heading__issue" data-test="topic-heading-issue-link" :data-issue-key="issueKey" :to="localePath({ path: '/issues', query: { issue: issueKey } })" :aria-label="t('issues_channel.open_issue', { key: issueKey })" @click.stop>{{ titleText }}</NuxtLink><span v-else class="topic-heading__text">{{ titleText || t('topic.title') }}</span></strong>
      <ArchivedBadge v-if="!phone && archivedAt" :at="archivedAt" :show-when="true" :task-id="topic.parentTaskId || ''" @unarchived="archivedAt = ''" />
      <!-- spec 179 B6: "Agents paused by <who>"; a one-tap Resume for a viewer who may -->
      <LazyPausedBadge v-if="!phone && topic.parentTaskId && paused" header :task-id="topic.parentTaskId" :card="openingCard" />
      <!-- SPL-7707 (owner HUM-10, t1 1ac0a6c0 msgs 66be9522, 02af97e3): Archive takes Pause's place here, after the title (eager: it paints with the title, so the title does not narrow when it mounts). Pause agents (spec 179 B6) is on a desktop in the card menu (⋯) only. SPL-9331: a phone has both in the stripe above -->
      <TopicArchiveButton v-if="!phone && topic.parentTaskId" :task-id="String(topic.parentTaskId)" :card="headCard" :archived-at="archivedAt" />
      <UiCloseButton side="end" class="icon-btn topic-close" data-test="topic-pane-close" @click="topic.close()" />
      <!-- SPL-5349 / SPL-7386: ONE control row under the title. SPL-9331 (owner HUM-10, t1 96cccb6b msgs
           12250a1a, e9774173, f7279fac): left to right Back (phone only; the X hides there, SPL-989), the prio
           label + dropdown, 0.5 cm right of it +T, and the replies' rows-per-view control at the far right.
           The open tags wrap onto a line of their own inside the row. .prio-slot__room holds the lazy
           priority's width from the first frame, so +T never moves. -->
      <div class="topic-head__row2" data-test="topic-head-row2">
        <MobileBack />
        <div v-if="topic.parentTaskId" class="prio-slot"><span class="prio-slot__room" aria-hidden="true">{{ t('topic.priority.short') }}</span><LazyTopicPriorityChooser :task-id="topic.parentTaskId" /></div>
        <div v-if="tagRow && te('topic_tags.placeholder')" class="tags-slot" data-test="topic-head-tags"><LazyTopicTagsBar :task-id="String(topic.parentTaskId || '')" :editable="tagsEditable" /></div>
        <!-- SPL-8708 (spec 078 3.6): beside / below the list, this view; desktop only -->
        <PaneArrangeToggle v-if="!phone" />
        <!-- SPL-8867: stacked only, the topic above or below the list, this view -->
        <PaneStackSwap v-if="!phone" />
        <span class="clip-slot"><LazyCardClipControl pane="thread" /></span>
      </div>
    </header>
    <!-- SPL-7357 (owner HUM-10, t1 9b4d1dd4): the topic's issues as chips, above the head as on the old /t/ page (order: -1); lazy, so the initial chunk does not grow -->
    <LazyTopicIssueChips v-if="!phone" :task-id="String(topic.parentTaskId || '')" />
    <!-- Topic c6994436: newest last puts the new-topic cards under the feed,
         at the newest end of the pane. -->
    <BornTopics v-if="!newestLast" />
    <div class="pinned-root feed-body" data-test="topic-root">
      <!-- spec 179 B6: the inline notice while the agents are paused (the hub's post says who and when, 6.2) -->
      <p v-if="paused" class="topic-pause-notice" role="note" data-testid="topic-pause-notice">{{ t('topic.pause.notice') }}</p>
      <!-- SPL-1839: one plain sentence + Try again; the technical part only with the Debug pane on (own box: a bare lazy v-if threw insertBefore in #lobby) -->
      <div v-if="loadError" class="plain-err-slot">
        <LazyPlainErrorNotice :message="loadError" :error="loadErr" retry source="topic" test-id="topic-error" @retry="retryTick++" />
      </div>
      <!-- spec 212 M3: a picked message tag shows only its cards, from every topic -->
      <LazyMessageTagFilter v-if="msgTagFilter.active.length" />
      <LiveFeed
        clip
        clip-pane="thread"
        hold-scroll
        v-show="!msgTagFilter.active.length"
        topic-card-menu
        msg-tag-chips
        :label="t('topic.replies_label')"
        :rows="messages"
        :has-older="hasOlder"
        :loading="loading"
        :failed="!!loadError"
        :loading-older="loadingOlder"
        :search="search"
        :last-live="lastLive"
        :last-msg-id="latestId"
        :empty-text="t('topic.empty')"
        :since-ms="sinceMs"
        :unread-boundary="unreadBoundary"
        @older="loadOlder"
        @clear-search="search = ''"
        @edited="onEdited"
        @deleted="onDeleted"
        @reacted="onReacted"
        :move-ctx="moveCtx"
        :opener-rows="[oldestRow, topic.rootMsg]"
      />
    </div>
    <BornTopics v-if="newestLast" />
    <!-- 050: the thread panel's collapse triangle, bottom corner. Distinct from
         the header X: the X closes the topic, this collapses it to a strip and
         keeps it loaded. A DIRECT child of .topic so the collapse CSS hides its
         siblings and keeps only this strip. -->
    <PaneCollapseToggle pane="threads" />
  </aside>
</template>

<script setup lang="ts">
import { useArchivedTopicMark } from '~/stores/omnibox'
import { useTopicStore } from '~/stores/topic'
import { useNotificationStore } from '~/stores/notification'
import { useChannelStore } from '~/stores/channel'
import { useSpoolApi } from '~/composables/useSpoolApi'
import { useLive } from '~/composables/useLive'
import { usePhone } from '~/composables/useTouchUi'
import { matchesSearch, mergeById, newestFirst, withoutMsg } from '~/utils/feed.mjs'
import { rowsForRightPane } from '~/utils/channel-feed.mjs'
import { topicTitleFromRows } from '~/utils/view-api.mjs'
import { plainText } from '~/utils/plain-text.mjs'
import { topicKey } from '~/utils/read-cursor.mjs'
import { latestMessageId, openingCardId } from '~/utils/topic-archive.mjs'
import { applyEdit } from '~/utils/msg-edit.mjs'
import { applyReactions as patchReactions } from '~/utils/emoji.mjs'
import { useMessageEdit } from '~/composables/useMessageEdit'
import { onDeleteRestore } from '~/composables/useDeleteUndo'
import { useViewPrefs } from '~/composables/useViewPrefs'
import { useMove } from '~/composables/useMove'
import { useTopicPaneRead } from '~/composables/useTopicPaneRead'
import { useTopicPause } from '~/composables/useTopicPause'
import { useTopicTagsStore } from '~/stores/topic-tags'
import { useMessageTagsStore } from '~/stores/message-tags'
import { isDemoVisitor, mayEditTopicTags } from '~/utils/topic-tags'
import { useAccessStore } from '~/stores/access'
import { POLL_ROWS } from '~/utils/poll-fence.mjs'
import type { ReactionUpdate, SpoolMessage } from '~/types/spool'

const topic = useTopicStore()
/* SPL-2430 (owner, t1 89010926): the "new" divider before the first unseen
   reply, from the topic's mark as the open found it (topic.openTarget) */
const notes = useNotificationStore()
const unreadBoundary = computed(() => notes.boundary[topicKey(topic.parentTaskId || '')] || null)
const { newestLast } = useViewPrefs()
const { onTopicPaneClick } = useTopicPaneClick()
const sinceMs = useNowTick(() => topic.open)
const channel = useChannelStore()
const api = useSpoolApi()
/* te: the tag bar's text is in the second catalogue (i18n-first-screen ON_DEMAND_COMPONENTS) */
const { t, te } = useI18n({ useScope: 'global' })

/* the topic read and paging (first page, Load more, catch-up, #<msg_id>): composables/useTopicPaneRead.ts */
const {
  liveRows, loadError, loadErr, retryTick, loading, search, lastLive,
  loadingOlder, oldestRow, archivedAt, hasOlder, catchUp, loadOlder,
} = useTopicPaneRead({ topic, api, t })
useArchivedTopicMark(() => (topic.open && archivedAt.value ? String(topic.parentTaskId || '') : ''))
/* spec 179 B6: the topic's pause (the client's: this pane's read, a set, a frame); who may is
   decided on the opening card (3.1) */
const openingCard = computed(() => topic.rootMsg || oldestRow.value || null)
const { pause: topicPause } = useTopicPause(() => String(topic.parentTaskId || ''), () => openingCard.value)
const paused = computed(() => Boolean(topicPause.value))

/* spec 196 3.2 (row T6): the tag row shows when the topic has tags or the
   viewer may add one: any member who can read a channel topic (e659ae15 A) */
const tagStore = useTopicTagsStore()
const lobbyTask = useLive().lobbyTaskId
/* SPL-7359: a demo visitor is not offered the editor (3.2); the hub refuses it */
const access = useAccessStore()
const tagsEditable = computed(() => mayEditTopicTags({
  task_id: String(topic.parentTaskId || ''),
  /* the opening card when read, else any row: every row of a topic carries its channel */
  channel: (openingCard.value || paneRows.value[0])?.channel || '',
  archived_at: archivedAt.value || '',
}, lobbyTask.value, isDemoVisitor(access.me)))
const tagRow = computed(() => Boolean(topic.parentTaskId) && (tagsEditable.value || (tagStore.tagsByTask[String(topic.parentTaskId)] || []).length > 0))
/* A reply with is_parent 0 lives in the channel store as well as here.
   Keep it on this pane after the send stops being pending. */
const paneRows = computed(() => {
  const mockRows = liveRows.value.length ? mergeById(topic.messages, liveRows.value).rows : topic.messages
  return (api.mock ? mockRows : rowsForRightPane(liveRows.value, channel.messages, topic.parentTaskId || '')) as SpoolMessage[]
})
const messages = computed(() => newestFirst(paneRows.value.filter((m) => matchesSearch(m, search.value))) as SpoolMessage[])
/* SPL-1637: a ```poll form in this topic reads its answers from these replies */
provide(POLL_ROWS, () => paneRows.value)
/* HUM-10: the topic's latest message offers Archive topic, a search or not */
const latestId = computed(() => latestMessageId(paneRows.value))
/* The open topic's own title, selected at the top of this pane. */
/* SPL-9232 (owner d649bfbd): an #issues topic's title, its opening "<KEY> <title>", links to the issue */
const localePath = useLocalePath()
const issueKey = computed(() => {
  const rows = [openingCard.value, ...messages.value]
  const op = rows.find((m) => m && m.opening && m.task_id === topic.parentTaskId || '')
  return op ? String(op.issue_key || '') : ''
})
const titleText = computed(() => {
  const rows = (api.mock ? topic.messages : liveRows.value) as SpoolMessage[]
  const subject = topicTitleFromRows(oldestRow.value ? [oldestRow.value, ...rows] : rows, topic.rootMsg)
  return plainText(subject)
})
/* SPL-7707: the card the header's Archive acts for: the opening card, else (a /t/ page before the
   opener is read) the earliest level-1 row of the pane, as the card menu resolves it */
const headCard = computed(() => {
  if (openingCard.value) return openingCard.value
  const rows = [...paneRows.value].sort((a, b) => String(a.ts || '').localeCompare(String(b.ts || '')))
  const id = openingCardId(rows, '')
  return rows.find((m) => m.msg_id === id) || null
})
const heading = computed(() => (titleText.value ? t('topic.list_title', { text: titleText.value }) : t('topic.title')))
/* SPL-7320, SPL-9331: the 2-line title shown whole after a tap or click; cut again for the next topic */
const titleWhole = ref(false)
const phone = usePhone()
watch(() => topic.parentTaskId, () => { titleWhole.value = false })
/* spec 212 M3: the message-tag filter belongs to the discussion it was picked in */
const msgTagFilter = useMessageTagsStore()
/* R7 W1: immediate, so a pane mounted after its topic is set never opens in a filter left on elsewhere */
watch(() => topic.parentTaskId, () => msgTagFilter.clear(), { immediate: true })
onUnmounted(() => msgTagFilter.clear())

/*
 * SPL-1024: a reply of a channel topic may be moved to another topic (drag
 * it onto a middle card, or its menu's Move to topic…). A DM pane offers
 * nothing. This pane reads its rows into a ref of its own, so a move is
 * applied here too: a reply that left the open topic goes, a topic that
 * gained one is read again. With no channel page behind it (the /t/ topic
 * browser, a DM) each row's own channel decides: a DM row moves only when an
 * agent sent it to the viewer, out to a channel topic (move.mjs; owner, t1
 * ffc3b83c).
 */
const moveCtx = computed(() => ({
  channel: channel.peer ? '' : channel.active || '',
  opener: String(topic.target?.rootMsgId || ''),
  topic: String(topic.parentTaskId || ''),
}))
const offMoved = useMove().onMoved((f, m) => {
  const id = String(topic.parentTaskId || '')
  // 714c7028: a merge / unmerge touching this pane's topic re-reads it (the rows
  // changed task in one transaction; a hand-patch would drift).
  const mf = m.mergeFrame(f)
  if (mf) {
    if (id && (mf.task_id === id || mf.from_task === id)) void catchUp()
    return
  }
  let rows = m.applyMoveRows(liveRows.value, f) as SpoolMessage[]
  const gone = m.moveLeavesTask(f, id)
  if (gone.length) rows = rows.filter((r) => !gone.includes(String(r.msg_id || '')))
  if (rows !== liveRows.value) liveRows.value = rows
  if (m.moveJoinsTask(f, id)) void catchUp()
})
onUnmounted(() => offMoved())

if (import.meta.client && !api.mock) {
  const live = useLive()
  const off = live.onMessage((m) => {
    const row = m as unknown as SpoolMessage
    const id = topic.parentTaskId
    if (!id || (row.task_id !== id && row.parent_task_id !== id)) return
    if (liveRows.value.some((r) => r.msg_id === row.msg_id)) return
    liveRows.value = [...liveRows.value, row]
    lastLive.value = row
  })
  const offReconnect = live.onReconnected(() => { void catchUp() })
  onUnmounted(() => { off(); offReconnect() })
}

/*
 * an edit landed (here, or in another session via a
 * `message_edited` frame). This pane reads its own rows, so it patches its
 * own copy; the channel store holds the same message in the feed behind the
 * pane and is told too, or closing the pane would show the old body again.
 */
const { applyEverywhere } = useMessageEdit()

function onEdited(row: SpoolMessage) {
  /* this pane reads its replies into a ref of its own, so it patches that
     itself and then hands the row to every store that may also hold it */
  liveRows.value = applyEdit(liveRows.value, row) as SpoolMessage[]
  applyEverywhere(row)
}

/** This pane's own copy. The card already told the stores. */
function onReacted(update: ReactionUpdate) {
  liveRows.value = patchReactions(liveRows.value, update) as SpoolMessage[]
}

/** This pane's own copy of the thread. The stores are dropped separately. */
function onDeleted(row: { msg_id?: string }) {
  liveRows.value = withoutMsg(liveRows.value, String(row?.msg_id || '')) as SpoolMessage[]
}
/* CLE-77840: Undo of a Delete-key delete hands the row back to this pane's own rows */
const offRestore = onDeleteRestore((row) => {
  if (String(row.task_id || '') !== String(topic.parentTaskId || '')) return
  liveRows.value = mergeById(liveRows.value, [row]).rows as SpoolMessage[]
})
onUnmounted(() => offRestore())

if (import.meta.client && !api.mock) {
  const liveEdits = useLive()
  const offEdited = liveEdits.onEdited((m) => onEdited(m as unknown as SpoolMessage))
  const offDeleted = liveEdits.onDeleted((m) => onDeleted(m as { msg_id?: string }))
  const offReaction = liveEdits.onReaction((m) => onReacted(m as unknown as ReactionUpdate))
  onUnmounted(() => { offEdited(); offDeleted(); offReaction() })
}
</script>
<style scoped>
/* SPL-7335 (HUM-10, t1 3944bfc5, msg ffc5d95d): "the active topic will stay at
   the top or the bottom based on whether or not the person uses pre-pend or
   append setting". The header (the topic's text) is outside the replies'
   scroller, so it stays put while they scroll: at the pane's top for newest
   first, at its bottom for newest last, the end new replies arrive at. Desktop
   widths only: a phone keeps its Back row on top. */
@media (min-width: 821px) {
  .topic[data-order="newest-last"] > header {
    order: 1;
    border-bottom: 0;
    border-top: 1px solid var(--color-border);
  }
  /* R7 W1 (c-216 on 0cd027540): at the pane's bottom the header's last row (the
     tags, or row 2) shares the band of the collapse triangle (.pane-collapse:
     inset-block-end 10px, 24px, 4px in from the start or end corner, the side
     by the Win/Mac close_buttons rule). Its inline padding keeps the row's
     controls (+ Add tag) clear of it on either side, so a click on them never
     collapses the pane. */
  .topic[data-order="newest-last"] > header > :is(.topic-head__row2, .tags-slot):last-child {
    padding-inline: calc(4px + 24px + 4px);
  }
  /* SPL-7534 (HUM-24, csitea msg b879959c: "the X for closing discussions is
     gone"): the header pinned at the bottom took the close X with it, so the
     pane's top had none and the X at the bottom read as the composer's. The X
     stays in the header's DOM (Tab order, aria-label, title, Enter / Space
     unchanged) but is drawn in the pane's top corner, on the Win/Mac side;
     the replies' list starts with a band of the header's top padding plus the
     X for it. The band is the list's own top padding, not the pane's, so the
     list keeps its height and a reply aligned to its bottom edge stays there
     (thread-arrow-autoscroll); a reply scrolled under the X passes behind it. */
  .topic[data-order="newest-last"] > .feed-body {
    padding-block-start: calc(12px + 32px + 4px);
  }
  .topic[data-order="newest-last"] > header > .topic-close {
    position: absolute;
    inset-block-start: 12px;
    z-index: 5;
    background: var(--color-surface);
  }
  .topic[data-order="newest-last"] > header > .topic-close:is(:hover, :focus-visible) {
    background: var(--color-surface-hover);
  }
  .topic[data-order="newest-last"] > header > .topic-close[data-close-side="start"] { inset-inline-start: 14px; }
  .topic[data-order="newest-last"] > header > .topic-close[data-close-side="end"] { inset-inline-end: 14px; }
}
/* SPL-7386: the lazy tag bar's holder adds no box of its own; its +T button
   sits right of the priority on row 2 and its chips/input wrap under row 2 only when opened. */
.tags-slot { display: contents; }
</style>

