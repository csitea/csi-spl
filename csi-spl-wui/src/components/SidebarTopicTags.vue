<!-- Spec 196 3.1 (row T5a, SPL-6936): the Topic tags sub-panel of the
     Channels section (owner HUM-10, t1 ec5e6237: "split the current channels
     left most section ... into 2 tabs - channels and topic-tags"). The
     workspace's used tags, the most used at the edge where new messages land
     (the reader's Message order, D5: DOM order = reading order). A row opens
     /tag/<slug>; its + / ✓ (and Ctrl / Cmd + click) adds or removes the tag
     in the AND filter /tag/<a>,<b> (form 115fd5b2 #4B). Mounted lazily by
     ChannelSidebar.vue, the first time the sub-tab or a /tag/ page opens.
     Spec 209 section 5 (row W3): also the Tags tab of the Views section, with
     `base` = /views/t/: its rows open there and count every kind of object. -->
<template>
  <div
    v-bind="PANEL"
    class="topic-tags-panel"
  >
    <p v-if="loaded && !rows.length" class="muted topic-tags-empty" data-testid="topic-tags-empty">{{ t('topic_tags.empty') }}</p>
    <div
      v-for="tag in rows"
      :key="tag.slug"
      class="topic-tag-row"
      data-testid="topic-tag-row"
      :data-tag="tag.slug"
    >
      <NuxtLink
        class="nav-item"
        draggable="false"
        :class="{ active: isActive(tag.slug) }"
        :data-tag="tag.slug"
        :aria-current="isActive(tag.slug) ? 'page' : undefined"
        :to="localePath(base + encodeURIComponent(tag.slug))"
        @click="onRowClick($event, tag.slug)"
        @keydown="onTagRowKey($event, toggle)"
      >
        <!-- row T6 (poll bdbd5ee3 #4 B): a tag reads #name; the # is not read out -->
        <span class="label"><span aria-hidden="true">#</span>{{ tag.slug }}</span>
        <!-- SPL-8193 (owner, t1 76886cfb): the row sums its topics' cards,
             "<new>/<total>" as a channel's topic card shows it (the new part on
             the unread badge), a plain total when none is new; an older hub
             that names no topics keeps the topic count -->
        <span
          class="topic-tag-count"
          :class="{ 'badge-unread': sums(tag).unseen > 0 }"
          data-testid="topic-tag-count"
          :data-unread="sums(tag).unseen || undefined"
          :data-total="sums(tag).total"
        >
          <span aria-hidden="true"><template v-if="sums(tag).unseen > 0"><span data-testid="topic-tag-new">{{ sums(tag).unseen }}</span>/</template>{{ sums(tag).total }}</span>
          <span class="sr-only">{{ countAria(tag) }}</span>
        </span>
      </NuxtLink>
      <!-- spec 043 FR-006: always visible, never hover-only; 44 px on a phone -->
      <button
        type="button"
        class="topic-tag-toggle"
        data-testid="topic-tag-toggle"
        :aria-pressed="isActive(tag.slug)"
        :aria-label="t(isActive(tag.slug) ? 'topic_tags.toggle_remove_aria' : 'topic_tags.toggle_add_aria', { tag: tag.slug })"
        :title="t(isActive(tag.slug) ? 'topic_tags.toggle_remove_aria' : 'topic_tags.toggle_add_aria', { tag: tag.slug })"
        @click="toggle(tag.slug)"
      >
        <UiIcon :name="isActive(tag.slug) ? 'check' : 'plus'" :size="16" />
      </button>
    </div>
  </div>
</template>

<script setup lang="ts">
import { useTopicTagsStore } from '~/stores/topic-tags'
import { useChannelStore } from '~/stores/channel'
import { useViewPrefs } from '~/composables/useViewPrefs'
import { useMobileStack } from '~/composables/useMobileStack'
import { useSidebarRowKeys } from '~/composables/useSidebarRowKeys'
import { useNotificationStore } from '~/stores/notification'
import { topicCounts } from '~/utils/topic-counts.mjs'
import { formatTagSlugsParam, orderTopicTags, parseTagSlugsParam, tagNewTotal, toggleTagSlug } from '~/utils/topic-tags'
import type { TopicTagRow } from '~/types/spool'
import { productPath } from '~/utils/signed-out-redirect.mjs'

const props = withDefaults(defineProps<{
  /** where a row leads: the Channels sub-tab's topic page, or the Views section's mixed list */
  base?: '/tag/' | '/views/t/'
}>(), { base: '/tag/' })
const inViews = props.base !== '/tag/'
/* in Views the section's own tab panel holds the list (SidebarViews.vue) */
const PANEL = inViews
  ? { 'data-testid': 'views-tags' }
  : { 'id': 'channels-subpanel-tags', 'class': 'sidebar-scroll', 'role': 'tabpanel', 'aria-labelledby': 'channels-subtab-tags', 'data-testid': 'channels-subpanel-tags' }

const { t } = useI18n({ useScope: 'global' })
const localePath = useLocalePath()
const route = useRoute()
const store = useTopicTagsStore()
const channel = useChannelStore()
const mobileStack = useMobileStack()
const { newestLast } = useViewPrefs()
const { keepRowFocus, onTagRowKey } = useSidebarRowKeys(mobileStack.isMobile)

/* D5: the hub's order (most used first), reversed for newest-last */
const loaded = computed(() => (inViews ? store.allLoaded : store.loaded))
const listed = computed(() => (inViews ? store.allTags : store.tags))
const rows = computed(() => orderTopicTags(listed.value, newestLast.value) as TopicTagRow[])

/* SPL-8193: each row's new / total over its topics, the cards' one rule
   (topicUnread); reactive on the reader's read marks and the live counts.
   A Views row counts objects of every kind and names no topics: its count stays */
const notes = useNotificationStore()
const sumsOf = computed(() => new Map(listed.value.map((tag) => [tag.slug, tag.topics?.length
  ? tagNewTotal(tag.topics, (id, replies) => topicCounts(replies, notes.topicUnread(id, replies)))
  : { unseen: 0, total: tag.count }])))
const sums = (tag: TopicTagRow) => sumsOf.value.get(tag.slug) || { unseen: 0, total: tag.count }
function countAria(tag: TopicTagRow) {
  const { unseen, total } = sums(tag)
  const topics = t('topic_tags.count_aria', { count: tag.count })
  if (!tag.topics?.length) return topics
  const lines = t('search.count_messages', { n: total }, total)
  return unseen > 0 ? `${t('feed.replies_unread', { n: unseen })}, ${lines}, ${topics}` : `${lines}, ${topics}`
}

/* the AND filter of the open <base><a>,<b> page; none elsewhere */
const active = computed(() => {
  const path = productPath(route.path)
  const slugs = path.startsWith(props.base) ? path.slice(props.base.length) : ''
  return slugs && !slugs.includes('/') ? parseTagSlugsParam(slugs) : []
})
const isActive = (slug: string) => active.value.includes(slug)

/* removing the last tag leaves the filter: the channel read before it (or
   the lobby), in Views its first page; on a phone the tag list, level 1 */
async function leaveFilter() {
  const channelPage = channel.active ? '/channel/' + channel.active : '/lobby'
  await navigateTo(localePath(inViews ? '/views' : channelPage))
  mobileStack.home()
}
function toggle(slug: string) {
  const next = toggleTagSlug(active.value, slug)
  if (!next.length) return void leaveFilter()
  void navigateTo(localePath(props.base + formatTagSlugsParam(next)))
}
/* Ctrl / Cmd + click toggles instead of opening (desktop); the router
   leaves a modified click alone, the browser's new tab is held back here */
function onRowClick(e: MouseEvent, slug: string) {
  if (e.ctrlKey || e.metaKey) {
    e.preventDefault()
    toggle(slug)
    return
  }
  keepRowFocus(e)
}

onMounted(() => {
  /* offline: the list stays as it is until a reconnect reads it. No frame
     says that an issue's or a document's tags changed, so Views reads on every open */
  if (inViews) void store.loadAllTags().catch(() => {})
  else if (!store.loaded) void store.loadTags().catch(() => {})
})
</script>

<style scoped>
.topic-tag-row {
  display: flex;
  align-items: center;
  gap: 2px;
  min-width: 0;
}
.topic-tag-row > .nav-item { flex: 1 1 auto; min-width: 0; }
.topic-tag-count {
  margin-inline-start: auto;
  flex: none;
  padding: 0 6px;
  border-radius: var(--radius-pill);
  background: var(--color-surface-hover);
  color: var(--color-muted);
  font-size: 0.75rem;
  line-height: 1.5;
}
/* the unread badge's fill and number colour on a row with new lines */
.topic-tag-count.badge-unread { background: var(--color-accent); color: var(--color-on-accent); font-weight: 600; }
.topic-tag-toggle {
  flex: none;
  display: inline-flex;
  align-items: center;
  justify-content: center;
  width: 32px;
  height: 32px;
  margin-inline-end: 6px;
  padding: 0;
  border: 1px solid var(--color-border);
  border-radius: var(--radius-sm);
  background: transparent;
  color: var(--color-muted);
  cursor: pointer;
}
.topic-tag-toggle:hover { background: var(--color-surface-hover); color: var(--color-fg); }
.topic-tag-toggle[aria-pressed="true"] { background: var(--color-selected); color: var(--color-fg); border-color: transparent; }
.topic-tag-toggle:focus-visible { outline: var(--focus-ring-w) solid var(--focus-ring); outline-offset: var(--focus-offset); }
.topic-tags-empty { padding: 8px 16px; margin: 0; }
/* spec 043 FR-002 / FR-005: 44 px targets on a phone */
@media (max-width: 820px) {
  .topic-tag-toggle { width: var(--tap); height: var(--tap); }
}
</style>
