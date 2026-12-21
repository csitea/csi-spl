<!-- SPL-941: the middle pane's header, one component for the
     channel, DM and lobby pages. The title is what you are reading; a DM or
     the lobby puts its presence / connection dot in front and the words in
     the dot's tooltip; the card height control sits at the right edge. The
     pane label ("Msgs") names the header for screen readers only.
     CLE-77862 (HUM-24): a DM also prints the words beside the name
     (status-shown) - "isn't this green dot MY status?" - so the peer's
     presence reads as the peer's without hovering. Owner
     2026-09-26: no "last 30 · tenant-scoped" note and no channel description
     here (the description lives in channel Properties).
     t1 404cd808 (owner: "it must be a clear indication in this view if
     somethign is archived"): a DM opened on an ARCHIVED topic (?topic=)
     names that topic here, muted, beside the same ArchivedBadge the topic
     pane and the Topics rows carry; a live topic adds nothing.
     Spec 150 B6: the topic list's filter and sort; lazy, in a slot that
     holds its box from the first frame, so the shell's initial chunk does
     not grow and nothing jumps.
     SPL-5349 (owner HUM-10, t1 2fafde5c, option A): two rows - the full
     channel name on row 1 (it wraps, never cut); row 2 holds the filter and
     sort at the left and the card height control at the right.
     Spec 186 4.1 step 1 items 4-5 (row M3): on a channel's or the lobby's
     topic list, while topics are ticked the selection bar
     (TopicSelectBar.vue, lazy) takes this header's place; while none is,
     row 2 offers the select tick.
     SPL-6613 (owner HUM-10, t1 f7b53cf8, msg 5b8f9db2: "make the search by
     title part of the filter and the select the one which actually selects
     either all , but the already listed / filtered"): the title search is a
     field of the filter (TopicListControl.vue), and row 2's tick selects
     exactly the topics listed: all of them unfiltered, the filtered ones
     under a filter. The title filter lives while this header does.
     A DM page has neither (Q8 CHN).
     SPL-8048 (owner HUM-10, t1 86e4ef5b, msg 58f18889): a tag listing
     (/tag/<a>,<b>) has the bar and the tick too, as a channel's list.
     SPL-6815 (owner HUM-10, t1 691423d1): on a phone the bar takes row 2's
     place only, as the issues list's bar lies over its sort bar (SPL-3026):
     both are one 44 px row, so the first tick moves nothing, and Back and
     the channel name stay.
     SPL-6883 (owner HUM-10, t1 0dc58c29, msgs 75b2dbf3 and 9365018d): on a
     channel page a plus half the size of the round + of Notes, People,
     Docs and Calendar (CalendarMainView.vue .cal-main__new: 2.5rem, icon 22),
     the same round shape in a lighter accent, sits ~3 mm (12 px) right of
     the channel name's end on row 1, above the filter / sort / select row;
     it opens the new-topic dialog (spec 189 section 9). -->
<template>
  <LazyTopicSelectBar v-if="selectOn && topicSelect.active && !phone" />
  <header v-else class="feed-header feed-header--pane" data-test="feed-header" :aria-label="t('pane.msgs')">
    <MobileBack />
    <span
      v-if="status"
      class="dot"
      :class="[{ on: status === 'on' }, ring ? 'dot--' + ring : '']"
      :title="statusText"
      :data-status="ring || undefined"
      data-test="feed-header-status"
    />
    <div class="feed-header__who" :class="{ 'feed-header__who--status': statusText && statusShown }">
      <h2 class="feed-header__title" :title="titleTip || title">{{ title }}</h2>
      <button
        v-if="newTopicOn"
        type="button"
        class="feed-header__new-topic"
        data-test="feed-header-new-topic"
        :aria-label="t('new_topic.button', { channel: title })"
        :title="t('new_topic.button', { channel: title })"
        @click="newTopicOpen = true"
      >
        <UiIcon name="plus" :size="11" :stroke-width="2.5" />
      </button>
      <span v-if="statusText && statusShown" class="feed-header__status" data-test="feed-header-status-text">{{ statusText }}</span>
      <span v-else-if="statusText" class="sr-only">{{ statusText }}</span>
    </div>
    <span
      v-if="archivedAt"
      class="feed-header__topic is-archived"
      data-test="feed-header-archived"
      :title="topicTitle || undefined"
    >
      <span v-if="topicTitle" class="feed-header__topic-title">{{ topicTitle }}</span>
      <ArchivedBadge :at="archivedAt" :task-id="topicId" @unarchived="emit('unarchived')" />
    </span>
    <LazyTopicSelectBar v-if="barInRow" phone in-row />
    <div v-else class="feed-header__row2" data-test="feed-header-row2">
      <span class="topic-list-slot"><LazyTopicListControl /></span>
      <input
        v-if="selectOn && topicSelect.shown.length"
        type="checkbox"
        class="feed-header__select tap-check"
        data-test="topic-select-listed"
        :checked="false"
        :aria-label="t('topic_select.select_page')"
        :title="t('topic_select.select_page')"
        @click.prevent="topicSelect.togglePage()"
      >
      <CardClipControl />
    </div>
  </header>
  <LazyNewTopicDialog v-if="newTopicOpen" :open="newTopicOpen" :title="title" @close="newTopicOpen = false" />
</template>

<script setup lang="ts">
import { useTopicSelectStore } from '~/stores/topicSelect'
import { useMobileStack } from '~/composables/useMobileStack'
import { useTopicListChoice } from '~/composables/useTopicListChoice'
import { useTopicSelect } from '~/composables/useTopicSelect'

defineProps<{
  title: string
  /** hover text for the title (a DM shows id@box behind the display name) */
  titleTip?: string
  /** presence / connection dot; omitted = no dot (a string, not a
      boolean: Vue casts an absent boolean prop to false) */
  status?: 'on' | 'off'
  statusText?: string
  /** spec 096: a DM peer's manual status - the ring around the dot */
  ring?: '' | 'busy' | 'unavailable'
  /** print statusText beside the title (DM: the peer's presence); omitted =
      the words stay in the dot's tooltip and for screen readers (lobby) */
  statusShown?: boolean
  /** the open topic's archive stamp ('' or omitted = live: nothing shown) */
  archivedAt?: string
  /** the open topic's title, shown muted beside the badge when archived */
  topicTitle?: string
  /** SPL-1763: the open topic's task, so the badge may unarchive it */
  topicId?: string
}>()
/* SPL-1763: the badge unarchived the topic; the page drops its mark */
const emit = defineEmits<{ unarchived: [] }>()
const { t } = useI18n({ useScope: 'global' })
/* spec 186 (row M3): a channel's, the lobby's or a tag's topic list (SPL-8048) carries the select phase */
const route = useRoute()
const selectOn = computed(() => /\/(?:channel\/[^/]+|lobby|tag\/[^/]+)\/?$/.test(route.path))
/* SPL-6883 (owner HUM-10, t1 0dc58c29): a channel's title row carries the
   small plus that opens the new-topic dialog (NewTopicDialog.vue, lazy) */
const newTopicOn = computed(() => /\/channel\/[^/]+\/?$/.test(route.path))
const newTopicOpen = ref(false)
const topicSelect = useTopicSelectStore()
const phone = useMobileStack().isMobile
/* SPL-6815: on a phone the selection bar is this header's row 2 */
const barInRow = computed(() => selectOn.value && topicSelect.active && phone.value)
/* SPL-6613: the filter's title field narrows the list while this header lives:
   resolved again on a new page (topics opened since), ended when it goes */
const choice = useTopicListChoice()
const { filterByTitle } = useTopicSelect()
onMounted(() => {
  topicSelect.titleHolders++
  if (choice.titleOn.value && choice.title.value.trim()) void filterByTitle(choice.title.value)
})
/* the next page's header may mount before this one goes: only the last holder ends the filter */
onBeforeUnmount(() => {
  if (--topicSelect.titleHolders > 0) return
  topicSelect.titleMatch = null
  topicSelect.titleReq = ''
})
</script>

<style scoped>
/* SPL-5349: row 2 under the full name (main.css: .feed-header--pane) */
.feed-header__row2 {
  display: flex;
  flex: 0 0 100%;
  align-items: center;
  gap: 8px;
  min-width: 0;
}
/* spec 150 B6: the slot holds the two buttons' box (TopicListControl.vue:
   26 x 18 px each, 35 x 32 on a phone, 2 px apart); the card height
   control takes the right edge */
.topic-list-slot {
  display: inline-flex;
  flex-shrink: 0;
  min-width: calc(2 * 26px + 2px);
  min-height: 18px;
}
/* spec 186, SPL-6613: the select tick sits after the filter and sort, as the bar's page box;
   on a phone it is the issues list's 44x44 box (main.css .tap-check, SPL-6815) */
.feed-header__select { flex-shrink: 0; width: 18px; height: 18px; margin: 0; accent-color: var(--color-accent); cursor: pointer; }
@media (max-width: 820px) {
  .feed-header__row2 { min-height: var(--tap); }
  .topic-list-slot {
    min-width: calc(2 * 35px + 2px);
    min-height: 32px;
  }
}
/* SPL-6883: half the round + of CalendarMainView.vue (.cal-main__new, 2.5rem; icon 22 -> 11),
   the same round shape and elevation, a lighter accent fill; ~3 mm (12 px)
   right of the name's end (the .feed-header__who gap is 10 px, + 2 px); centred
   on the name's line. A phone keeps the 20 px look and a 44 px tap box.
   `white` is the lightening operand of color-mix (a tint of the theme accent,
   in every theme), not a colour of its own. */
.feed-header__new-topic {
  position: relative;
  flex: 0 0 auto;
  align-self: center;
  display: inline-flex;
  align-items: center;
  justify-content: center;
  width: 1.25rem;
  height: 1.25rem;
  margin-inline-start: 2px;
  padding: 0;
  border: 0;
  border-radius: 50%;
  background: color-mix(in srgb, var(--color-accent) 55%, white);
  color: var(--color-on-accent);
  cursor: pointer;
  box-shadow: 0 1px 2px rgba(0, 0, 0, 0.25);
  transition: box-shadow 0.15s ease, background-color 0.15s ease, transform 0.1s ease;
}
.feed-header__new-topic:hover {
  background: color-mix(in srgb, var(--color-accent) 75%, white);
  box-shadow: 0 2px 4px rgba(0, 0, 0, 0.28);
}
.feed-header__new-topic:active { transform: scale(0.96); }
/* SPL-6883 R7 W1: a light theme's --color-on-accent is near white, 1.8..2.4:1
   on the tinted fill; its --color-fg is dark: 9.4..6.9:1 on the fill and
   7.3..4.6:1 on the hover fill, above WCAG 1.4.11's 3:1 in every light theme.
   The dark theme keeps --color-on-accent (14.3:1). */
:root[data-theme^="light"] .feed-header__new-topic { color: var(--color-fg); }
@media (prefers-reduced-motion: reduce) {
  .feed-header__new-topic { transition: none; }
  .feed-header__new-topic:active { transform: none; }
}
@media (max-width: 820px) {
  .feed-header__new-topic::before {
    content: '';
    position: absolute;
    inset: calc((var(--tap, 44px) - 1.25rem) / -2);
  }
}
/* gives way (ellipsis) before the name does; the badge never shrinks */
.feed-header__topic {
  display: inline-flex;
  align-items: center;
  gap: 6px;
  flex: 0 2 auto;
  min-width: 0;
  font-size: 0.8125rem;
}
.feed-header__topic-title {
  min-width: 0;
  overflow: hidden;
  text-overflow: ellipsis;
  white-space: nowrap;
}
</style>
