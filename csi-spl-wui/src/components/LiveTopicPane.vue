<template>
  <aside
    v-if="pane.taskId"
    class="topic live-pane"
    :class="{ selected: topic.paneSelected }"
    data-pane="topic"
    data-test="topic-section"
    data-section="live"
    :data-selected="topic.paneSelected ? 'true' : undefined"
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
        <span class="topic-stripe__slot topic-stripe__slot--pause">
          <LazyPausedBadge v-if="pane.taskId && paused" header :task-id="pane.taskId" :card="openingCard" />
          <TopicPauseControl v-else-if="pane.taskId" :task-id="pane.taskId" :card="openingCard" :archived-at="pane.archivedAt" />
        </span>
        <span class="topic-stripe__slot">
          <ArchivedBadge v-if="pane.archivedAt" :at="pane.archivedAt" :show-when="true" :task-id="pane.taskId || ''" @unarchived="pane.archivedAt = ''" />
          <TopicArchiveButton v-else-if="pane.taskId" :task-id="String(pane.taskId)" :card="openingCard" />
        </span>
      </div>
      <!-- SPL-1133: the X at the chosen corner (Mac = here, the default) -->
      <!-- SPL-9331 (owner HUM-10, t1 96cccb6b msg 3948f4f5): the title is cut at 2 lines at every width; a tap or click (or Enter / Space when focused) shows it whole, a second cuts it again (main.css) -->
      <UiCloseButton side="start" class="icon-btn topic-close" data-test="live-topic-close" @click="close()" />
      <strong class="topic-heading__title" :class="{ 'is-archived': pane.archivedAt, 'is-whole': titleWhole }" data-test="topic-heading" data-selected="true" aria-current="true" :title="heading" tabindex="0" role="button" :aria-expanded="titleWhole" @click="titleWhole = !titleWhole" @keydown.enter.space.self.prevent="titleWhole = !titleWhole"><span v-if="titleText" class="topic-heading__label">{{ t('topic.list_title', { text: '' }) }}</span><NuxtLink v-if="issueKey && titleText" class="topic-heading__text topic-heading__issue" data-test="topic-heading-issue-link" :data-issue-key="issueKey" :to="localePath({ path: '/issues', query: { issue: issueKey } })" :aria-label="t('issues_channel.open_issue', { key: issueKey })" @click.stop>{{ titleText }}</NuxtLink><span v-else class="topic-heading__text">{{ titleText || t('topic.title') }}</span></strong>
      <ArchivedBadge v-if="!phone && pane.archivedAt" :at="pane.archivedAt" :show-when="true" :task-id="pane.taskId || ''" @unarchived="pane.archivedAt = ''" />
      <!-- spec 179 B6: "Agents paused by <who>"; a one-tap Resume for a viewer who may -->
      <LazyPausedBadge v-if="!phone && pane.taskId && paused" header :task-id="pane.taskId" :card="openingCard" />
      <!-- SPL-7707 (owner HUM-10, t1 1ac0a6c0 msgs 66be9522, 02af97e3): Archive takes Pause's place here, after the title (eager: it paints with the title, so the title does not narrow when it mounts). Pause agents (spec 179 B6) is on a desktop in the card menu (⋯) only. SPL-9331: a phone has both in the stripe above -->
      <TopicArchiveButton v-if="!phone && pane.taskId" :task-id="String(pane.taskId)" :card="openingCard" :archived-at="pane.archivedAt" />
      <UiCloseButton side="end" class="icon-btn topic-close" data-test="live-topic-close" @click="close()" />
      <!-- SPL-5349 / SPL-7386: ONE control row under the title. SPL-9331 (owner HUM-10, t1 96cccb6b msgs
           12250a1a, e9774173, f7279fac): left to right Back (phone only; the X hides there, SPL-989), the prio
           label + dropdown, 0.5 cm right of it +T, and the replies' rows-per-view control at the far right.
           The open tags wrap onto a line of their own inside the row. .prio-slot__room holds the lazy
           priority's width from the first frame, so +T never moves. -->
      <div class="topic-head__row2" data-test="topic-head-row2">
        <MobileBack />
        <div v-if="pane.taskId" class="prio-slot"><span class="prio-slot__room" aria-hidden="true">{{ t('topic.priority.short') }}</span><LazyTopicPriorityChooser :task-id="pane.taskId" /></div>
        <div v-if="tagRow && te('topic_tags.placeholder')" class="tags-slot" data-test="topic-head-tags"><LazyTopicTagsBar :task-id="pane.taskId" :editable="tagsEditable" /></div>
        <!-- SPL-8708 (spec 078 3.6): beside / below the list, this view; desktop only -->
        <PaneArrangeToggle v-if="!phone" />
        <!-- SPL-8867: stacked only, the topic above or below the list, this view -->
        <PaneStackSwap v-if="!phone" />
        <span class="clip-slot"><LazyCardClipControl pane="thread" /></span>
      </div>
    </header>
    <!-- Topic c6994436: newest last puts the new-topic cards under the feed,
         at the newest end of the pane. -->
    <BornTopics v-if="!newestLast" />
    <div class="pinned-root feed-body" data-test="topic-root">
      <!-- spec 179 B6: the inline notice while the agents are paused (the hub's post says who and when, 6.2) -->
      <p v-if="paused" class="topic-pause-notice" role="note" data-testid="topic-pause-notice">{{ t('topic.pause.notice') }}</p>
      <ViewTokenForm v-if="pane.door" :detail="pane.door.detail" @saved="pane.taskId && pane.open(pane.taskId)" />
      <!-- SPL-1839: one plain sentence + Try again; the technical part only with the Debug pane on (own box: a bare lazy v-if threw insertBefore in #lobby) -->
      <div v-if="pane.error" class="plain-err-slot">
        <LazyPlainErrorNotice :message="pane.error" :error="pane.errorCause" retry source="live-pane" test-id="live-pane-error" @retry="pane.taskId && pane.open(pane.taskId)" />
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
        :has-older="pane.hasOlder"
        :loading-older="pane.loadingOlder"
        @older="pane.loadOlder()"
        :loading="pane.loading"
        :failed="!!pane.error"
        :search="pane.search"
        :last-live="pane.lastLive"
        :empty-text="t('topic.no_replies')"
        :since-ms="sinceMs"
        :count-for="rootCount"
        :unread-for="rootUnread"
        :count-msg-id="rootId"
        :unread-boundary="unreadBoundary"
        @clear-search="pane.setSearch('')"
        @edited="onEdited"
        :move-ctx="moveCtx"
      />
    </div>
    <BornTopics v-if="newestLast" />
    <!-- 050: the thread panel's collapse triangle, bottom corner (see
         TopicPane.vue). A DIRECT child of .topic for the collapse CSS. -->
    <PaneCollapseToggle pane="threads" />
  </aside>
</template>

<script setup lang="ts">
import { useLiveFeed } from '~/stores/live'
import { useArchivedTopicMark } from '~/stores/omnibox'
import { useTopicStore } from '~/stores/topic'
import { useNotificationStore } from '~/stores/notification'
import { topicKey } from '~/utils/read-cursor.mjs'
import { newestFirst } from '~/utils/feed.mjs'
import { topicTitleFromRows } from '~/utils/view-api.mjs'
import { plainText } from '~/utils/plain-text.mjs'
import { useMessageEdit } from '~/composables/useMessageEdit'
import { useViewPrefs } from '~/composables/useViewPrefs'
import { useTopicPause } from '~/composables/useTopicPause'
import { useLive } from '~/composables/useLive'
import { usePhone } from '~/composables/useTouchUi'
import { useTopicTagsStore } from '~/stores/topic-tags'
import { useMessageTagsStore } from '~/stores/message-tags'
import { isDemoVisitor, mayEditTopicTags } from '~/utils/topic-tags'
import { useAccessStore } from '~/stores/access'
import type { SpoolMessage } from '~/types/spool'

/* Messages prepend at the top. The newest row is first; an older one sits below it. */
const pane = useLiveFeed('pane')
useArchivedTopicMark(() => (pane.archivedAt ? String(pane.taskId || '') : ''))
/* te: the tag bar's text is in the second catalogue (i18n-first-screen ON_DEMAND_COMPONENTS) */
const { t, te } = useI18n({ useScope: 'global' })
const sinceMs = useNowTick(() => Boolean(pane.taskId))
const topic = useTopicStore()
const { newestLast } = useViewPrefs()
const { onTopicPaneClick } = useTopicPaneClick()

/*
 * two shapes of topic land in this pane.
 *
 * task-rooted (a /search hit, a topic row): the pane's own task holds the
 * root and its replies, as before — rootAndReplies over what it read.
 *
 * message-rooted (a #lobby row): the root is the clicked message, which is
 * NOT in the task this pane reads (that task holds only the replies to it,
 * and holds nothing at all until the first one is written). The feed hands
 * the row over as topic.rootMsg; a deep link that arrives without one looks
 * it up in the feed, and until the feed has it the pane shows the empty line
 * rather than promoting a reply to root.
 */
const target = computed(() => (topic.target && topic.target.taskId === pane.taskId ? topic.target : null))
const messageRooted = computed(() => target.value?.mode === 'message')
/* The clicked message is not in the task this pane reads. It joins the
   same newest-first list, so it sits where its time puts it. */
const messages = computed(() => {
  /* pane.newestFirst is already in this order (stores/live.ts sorts it with
     the same newestFirst), so only the extra root row needs a sort (CLE-35075) */
  if (!messageRooted.value) return pane.newestFirst
  return newestFirst([topic.rootMsg, ...pane.newestFirst].filter((m): m is SpoolMessage => Boolean(m)))
})
/* Owner (HUM-10, t1 7ef63cfc): the topic's first message carries the same
   "<new>/<total> >>" as its card in the channel feed - one rule (topicUnread),
   one component. Opening the pane reads the topic, so "new" is counted from
   the mark it had before (as the channel's divider is). A message-rooted
   topic (a #lobby row) is not a reply count. */
const notes = useNotificationStore()
const rootId = computed(() => {
  if (messageRooted.value) return ''
  const rows = messages.value
  return String(rows[rows.length - 1]?.msg_id || '')
})
function rootCount(id: string) {
  return rootId.value && id === pane.taskId ? pane.replyTotal() : 0
}
function rootUnread(id: string) {
  return notes.topicUnread(id, rootCount(id), pane.seenAtOpen)
}
/* SPL-2430 (owner, t1 89010926): the "new" divider before the first unseen
   reply, from the topic's mark before this open (live.ts open) */
const unreadBoundary = computed(() => notes.boundary[topicKey(pane.taskId || '')] || null)

/* spec 179 B6: the topic's pause (the client's: the pane's read, a set, a frame); who may is
   decided on the opening card (3.1): the clicked #lobby row, else the oldest row */
const openingCard = computed(() => (messageRooted.value ? topic.rootMsg : messages.value[messages.value.length - 1]) || null)
const { pause: topicPause } = useTopicPause(() => String(pane.taskId || ''), () => openingCard.value)
const paused = computed(() => Boolean(topicPause.value))

/* spec 196 3.2 (row T6): the tag row shows when the topic has tags or the
   viewer may add one: any member who can read a channel topic (e659ae15 A) */
const tagStore = useTopicTagsStore()
const lobbyTask = useLive().lobbyTaskId
/* SPL-7359: a demo visitor is not offered the editor (3.2); the hub refuses it */
const access = useAccessStore()
const tagsEditable = computed(() => mayEditTopicTags({
  task_id: String(pane.taskId || ''),
  channel: openingCard.value?.channel || '',
  archived_at: pane.archivedAt || '',
}, lobbyTask.value, isDemoVisitor(access.me)))
const tagRow = computed(() => Boolean(pane.taskId) && (tagsEditable.value || (tagStore.tagsByTask[String(pane.taskId)] || []).length > 0))

/* The open topic's own title, selected at the top of this pane. */
/* SPL-9232 (owner d649bfbd): an #issues topic's title, its opening "<KEY> <title>", links to the issue */
const localePath = useLocalePath()
const issueKey = computed(() => {
  const rows = [openingCard.value, ...messages.value]
  const op = rows.find((m) => m && m.opening && m.task_id === pane.taskId || '')
  return op ? String(op.issue_key || '') : ''
})
const titleText = computed(() => plainText(topicTitleFromRows(pane.messages, messageRooted.value ? topic.rootMsg : null)))
const heading = computed(() => (titleText.value ? t('topic.list_title', { text: titleText.value }) : t('topic.title')))
/* SPL-7320, SPL-9331: the 2-line title shown whole after a tap or click; cut again for the next topic */
const titleWhole = ref(false)
const phone = usePhone()
watch(() => pane.taskId, () => { titleWhole.value = false })
/* spec 212 M3: the message-tag filter belongs to the discussion it was picked in */
const msgTagFilter = useMessageTagsStore()
/* R7 W1: immediate, so a pane mounted after its topic is set never opens in a filter left on elsewhere */
watch(() => pane.taskId, () => msgTagFilter.clear(), { immediate: true })
onUnmounted(() => msgTagFilter.clear())

/*
 * an edit landed. Which stores hold this row depends on the
 * topic's shape (a task-rooted pane reads its root from the feed store, a
 * MESSAGE-rooted one pins topic.rootMsg, which no feed owns) AND on the
 * route behind the panel, so the pane does not try to work it out: it tells
 * all of them. See applyEverywhere — the first version of this told two
 * stores and left the lobby feed behind the panel on the OLD body.
 */
const { applyEverywhere } = useMessageEdit()

function onEdited(row: SpoolMessage) {
  applyEverywhere(row)
}

/* SPL-1024: a reply here may be moved to another topic when it names its
   channel (a lobby thread never: utils/move.mjs) */
const moveCtx = computed(() => ({ channel: '', opener: String(target.value?.rootMsgId || ''), topic: String(pane.taskId || '') }))

function close() {
  pane.close()
  topic.close()
}
</script>
<style scoped>
/* SPL-7386: the lazy tag bar's holder adds no box of its own; its +T button
   sits right of the priority on row 2 and its chips/input wrap under row 2 only when opened. */
.tags-slot { display: contents; }
</style>

