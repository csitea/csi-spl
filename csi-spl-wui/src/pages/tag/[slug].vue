<!-- Spec 196 3.3 (row T5b, SPL-6959; owner HUM-10, t1 ec5e6237: "one should
     be able to list topics having the same tag from the topic-tags listing ,
     which are not in the same channel"). /tag/<slug> lists the channel topics
     carrying that tag, from every channel the reader can see; /tag/<a>,<b>
     those carrying EVERY tag (AND, form 115fd5b2 #4B). The filter bar under
     the header holds the active tags (each removable), a "+ Filter tag"
     combobox of the workspace's other tags and, from 2 tags on, Clear all.
     Each card names its channel (a pill, MessageCard.vue). A topic that loses
     one of the tags leaves the list at once (stores/topic-tags.ts). Clicking
     a card opens it in the right pane, as on a channel page; on a phone
     Back walks 3 -> 2 (this page, /tag/<a>,<b> kept) -> 1 (Topic tags). -->
<template>
  <div class="feed-col" data-pane="msgs">
    <FeedHeader :title="headerTitle" />
    <div class="tag-filter-bar" role="region" :aria-label="t('topic_tags.filter_bar_label')" data-testid="tag-filter-bar">
      <span v-for="slug in slugs" :key="slug" class="active-tag-chip" data-testid="active-tag-chip" :data-tag="slug">
        <span class="active-tag-chip__name">#{{ slug }}</span>
        <button
          type="button"
          class="active-tag-chip__remove"
          data-testid="active-tag-remove"
          :aria-label="t('topic_tags.filter_remove_aria', { tag: slug })"
          :title="t('topic_tags.filter_remove_aria', { tag: slug })"
          @click="removeSlug(slug)"
        >
          <UiIcon name="x" :size="14" />
        </button>
      </span>
      <span class="tag-filter-add">
        <input
          v-model="query"
          class="tag-filter-add__input"
          data-testid="tag-filter-add"
          type="text"
          role="combobox"
          aria-autocomplete="list"
          :aria-expanded="listOpen && options.length ? 'true' : 'false'"
          aria-controls="tag-filter-options"
          :aria-activedescendant="listOpen && options[pick] ? 'tag-filter-option-' + pick : undefined"
          :aria-label="t('topic_tags.filter_add')"
          :placeholder="t('topic_tags.filter_add')"
          :disabled="full"
          maxlength="40"
          autocomplete="off"
          @focus="listOpen = true"
          @input="listOpen = true; pick = 0"
          @blur="listOpen = false"
          @keydown="onAddKey"
        >
        <ul v-if="listOpen && options.length" id="tag-filter-options" class="tag-filter-options" role="listbox" data-testid="tag-filter-options">
          <li
            v-for="(o, i) in options"
            :id="'tag-filter-option-' + i"
            :key="o.slug"
            role="option"
            class="tag-filter-option"
            data-testid="tag-filter-option"
            :data-tag="o.slug"
            :aria-selected="i === pick ? 'true' : 'false'"
            @mousedown.prevent="addSlug(o.slug)"
          >#{{ o.slug }} <span class="tag-filter-option__n" aria-hidden="true">{{ o.count }}</span></li>
        </ul>
      </span>
      <button v-if="slugs.length > 1" type="button" class="btn ghost tag-filter-clear" data-testid="tag-filter-clear" @click="leaveFilter">
        {{ t('topic_tags.filter_clear') }}
      </button>
      <ViewSaveSlot v-if="slugs.length" :q="tagViewQuery(slugs)" testid="tag-save-view" />
    </div>
    <div class="feed-body">
      <LiveFeed
        :label="t('topic_tags.page_title', { tags: headerTitle })"
        :rows="rows"
        :has-older="Boolean(store.next)"
        :loading="loading"
        :failed="false"
        :count-for="repliesOf"
        :unread-for="unreadOf"
        always-topic
        clickable
        open-button
        clip
        virtual
        :loading-older="loadingOlder"
        @older="loadOlder"
        @open-topic="openRow"
        @deleted="dropCard"
      >
        <template #empty>
          <p class="muted empty" data-testid="tag-page-empty">{{ t(slugs.length > 1 ? 'topic_tags.page_empty_multi' : 'topic_tags.page_empty', { tags: headerTitle }) }}</p>
        </template>
      </LiveFeed>
    </div>
  </div>
</template>

<script setup lang="ts">
import { useTopicTagsStore } from '~/stores/topic-tags'
import { useChannelStore } from '~/stores/channel'
import { useTopicStore } from '~/stores/topic'
import { useLiveFeed } from '~/stores/live'
import { useOmniboxStore } from '~/stores/omnibox'
import { usePaneFocus } from '~/stores/pane-focus'
import { paneTakesLine } from '~/utils/pane-focus'
import { useSpoolApi } from '~/composables/useSpoolApi'
import { useSpoolEvents } from '~/composables/useSpoolEvents'
import { useMobileStack } from '~/composables/useMobileStack'
import { useTopicRoute } from '~/composables/useTopicRoute'
import { useSubmitKey } from '~/composables/useSubmitKey'
import { useNotificationStore } from '~/stores/notification'
import { formatTagSlugsParam, parseTagSlugsParam, toggleTagSlug, topicReplies } from '~/utils/topic-tags'
import { tagSuggestions } from '~/utils/tag-match'
import { tagViewQuery } from '~/utils/saved-views'
import { withSessionRetry } from '~/utils/live-follow.mjs'
import type { SpoolMessage, TopicRow } from '~/types/spool'

type TaggedRow = TopicRow & { inline?: { messages: SpoolMessage[] } }

const { t } = useI18n({ useScope: 'global' })
const route = useRoute()
const localePath = useLocalePath()
const api = useSpoolApi()
const store = useTopicTagsStore()
const channel = useChannelStore()
const topic = useTopicStore()
const mobileStack = useMobileStack()

/* the active AND filter: /tag/<a>,<b> decoded, normalized, at most 10 */
const slugs = computed(() => parseTagSlugsParam(route.params.slug as string | string[]))
const headerTitle = computed(() => slugs.value.map((s) => '#' + s).join(' + '))
useHead({ title: () => t('topic_tags.page_title', { tags: headerTitle.value }) })

/* each card is its topic's opening message; the list row carries at most
   its newest one (per_topic=1), so an opener not in hand is read once */
const openers = ref<Record<string, SpoolMessage>>({})
function inlineOpener(row: TaggedRow): SpoolMessage | null {
  const msgs = row.inline?.messages || []
  const own = msgs.find((m) => m.task_id === row.task_id && m.is_parent !== 0 && !m.parent_task_id)
  return own || (Number(row.count) <= 1 && msgs[0]) || null
}
async function readOpener(row: TaggedRow): Promise<SpoolMessage | null> {
  const own = inlineOpener(row)
  if (own) return own
  const page = await withSessionRetry(api, () => api.getTopic(row.task_id, { limit: 1 })).catch(() => null)
  return page?.messages?.[0] || null
}
async function readOpeners(list: readonly TaggedRow[]) {
  const missing = list.filter((r) => !openers.value[r.task_id])
  const got = await Promise.all(missing.map(readOpener))
  const add: Record<string, SpoolMessage> = {}
  missing.forEach((r, i) => { if (got[i]) add[r.task_id] = got[i] as SpoolMessage })
  if (Object.keys(add).length) openers.value = { ...openers.value, ...add }
}
watch(() => store.topics, (list) => { void readOpeners(list as TaggedRow[]) }, { immediate: true })

/* the hub's order (newest activity first); LiveFeed turns it for newest-last */
const rows = computed(() => store.topics.map((r) => openers.value[r.task_id]).filter((m): m is SpoolMessage => Boolean(m)))
const countOf = computed(() => new Map(store.topics.map((r) => [r.task_id, Number(r.count) || 0])))
const repliesOf = (taskId: string) => topicReplies(countOf.value.get(taskId))
/* SPL-8193 (owner, t1 76886cfb): each card's "<new>/<total>" as on a
   channel's topic list (MessageFeed.vue), the same topicUnread rule */
const notes = useNotificationStore()
const unreadOf = (taskId: string) => notes.topicUnread(taskId, repliesOf(taskId))

const loading = ref(false)
const loadingOlder = ref(false)
watch(slugs, async (want) => {
  if (!want.length) return
  loading.value = true
  try {
    await store.loadTagged(want)
  } catch { /* offline: the list stays empty; a reconnect reads it again */ } finally {
    loading.value = false
  }
}, { immediate: true })
async function loadOlder() {
  if (!store.next || loadingOlder.value) return
  loadingOlder.value = true
  try {
    await store.loadTagged(slugs.value, store.next)
  } catch { /* the Load more button stays for another try */ } finally {
    loadingOlder.value = false
  }
}

/* the + Filter tag combobox: the workspace's other used tags, most used first */
const query = ref('')
const listOpen = ref(false)
const pick = ref(0)
const full = computed(() => slugs.value.length >= 10)
/* row T6 (tag UX panel 2.3): the editor's matcher, folded like the universal
   search and by prefix, a near-duplicate first (cafe finds café, bugs finds bug) */
const options = computed(() => tagSuggestions(query.value, store.tags, slugs.value, Math.max(store.tags.length, 1)).rows)
function onAddKey(e: KeyboardEvent) {
  const n = options.value.length
  if (e.key === 'ArrowDown' || e.key === 'ArrowUp') {
    e.preventDefault()
    listOpen.value = true
    if (n) pick.value = (pick.value + (e.key === 'ArrowDown' ? 1 : n - 1)) % n
  } else if (e.key === 'Enter') {
    e.preventDefault()
    const o = options.value[pick.value]
    if (listOpen.value && o) addSlug(o.slug)
  } else if (e.key === 'Escape' && listOpen.value) {
    e.stopPropagation()
    listOpen.value = false
    query.value = ''
  }
}

/* the filter in the address: one tag more, one less, or none (leave) */
function goTo(next: string[]) {
  return navigateTo(localePath('/tag/' + formatTagSlugsParam(next)))
}
function addSlug(slug: string) {
  query.value = ''
  pick.value = 0
  listOpen.value = false
  void goTo(toggleTagSlug(slugs.value, slug))
}
/* the last tag off: the channel read before (or the lobby); a phone's Topic tags list */
async function leaveFilter() {
  await navigateTo(localePath(channel.active ? '/channel/' + channel.active : '/lobby'))
  mobileStack.home()
}
function removeSlug(slug: string) {
  const next = slugs.value.filter((s) => s !== slug)
  if (!next.length) return void leaveFilter()
  void goTo(next)
}

/* SPL-8105: a card's own Archive or Delete takes it off this list at once,
   as the bulk bar does (SPL-8048); the card says so only after the hub did
   it, so a refused one stays, and the hub's frame then finds nothing left */
function dropCard(msg: SpoolMessage) {
  const task = String(msg.task_id || '')
  if (task) store.dropTopic(task)
}

const { openRow } = useTopicRoute({
  open: (target, root) => topic.openTarget(target, root),
  close: () => topic.close(),
  rowFor: (msgId) => rows.value.find((m) => m.msg_id === msgId),
})

/* the Omnibox replies into the open topic while that pane takes the line;
   else it stays search (a new topic needs a channel, which this page has not) */
const omnibox = useOmniboxStore()
const livePane = useLiveFeed('pane')
const paneFocus = usePaneFocus()
const { hintFor: sk } = useSubmitKey()
const owner = Symbol('tag-page')
const replyTask = computed(() => {
  const id = topic.open ? String(topic.parentTaskId || livePane.taskId || '') : String(livePane.taskId || '')
  return id && paneTakesLine({ paneOpen: Boolean(topic.open || livePane.taskId), lastPane: paneFocus.last }) ? id : ''
})
async function sendReply(text: string, files?: File[]) {
  const id = replyTask.value
  if (!id) return
  const sent = await channel.send(text, id, files, openers.value[id]?.channel || undefined, 0)
  if (sent && livePane.taskId === id) livePane.admit([sent as SpoolMessage])
}
watch(replyTask, (id) => {
  if (!id) return omnibox.unregister(owner)
  omnibox.register({ owner, placeholder: () => t(sk('topic.reply_placeholder')), dock: () => ({ reply: true, target: headerTitle.value }), place: () => 't:' + replyTask.value, send: sendReply })
}, { immediate: true })
onBeforeUnmount(() => omnibox.unregister(owner))

onMounted(() => {
  useSpoolEvents().start()
  if (!store.loaded) void store.loadTags().catch(() => {}) // offline: the combobox stays empty until a reconnect reads the tags
})
</script>

<style scoped>
.tag-filter-bar {
  display: flex;
  flex-wrap: wrap;
  align-items: center;
  gap: 6px;
  padding: 6px 12px;
  border-bottom: 1px solid var(--color-border);
}
.active-tag-chip {
  display: inline-flex;
  align-items: center;
  gap: 2px;
  padding-inline-start: 8px;
  border-radius: var(--radius-pill);
  background: var(--color-selected);
  color: var(--color-fg);
  font-size: 0.8125rem;
}
.active-tag-chip__remove {
  display: inline-flex;
  align-items: center;
  justify-content: center;
  width: 24px;
  height: 24px;
  padding: 0;
  border: 0;
  border-radius: var(--radius-pill);
  background: transparent;
  color: var(--color-muted);
  cursor: pointer;
}
.active-tag-chip__remove:hover { color: var(--color-fg); background: var(--color-surface-hover); }
.active-tag-chip__remove:focus-visible,
.tag-filter-add__input:focus-visible,
.tag-filter-clear:focus-visible { outline: var(--focus-ring-w) solid var(--focus-ring); outline-offset: var(--focus-offset); }
.tag-filter-add { position: relative; }
.tag-filter-add__input {
  width: 9rem;
  padding: 2px 8px;
  border: 1px solid var(--color-border);
  border-radius: var(--radius-sm);
  background: var(--color-surface);
  color: var(--color-fg);
  font-size: 0.8125rem;
}
.tag-filter-options {
  position: absolute;
  z-index: 20;
  inset-inline-start: 0;
  top: 100%;
  min-width: 12rem;
  max-height: 16rem;
  overflow-y: auto;
  margin: 2px 0 0;
  padding: 4px 0;
  list-style: none;
  border: 1px solid var(--color-border);
  border-radius: var(--radius-sm);
  background: var(--color-surface);
  box-shadow: 0 4px 12px rgba(0, 0, 0, 0.2);
}
.tag-filter-option {
  display: flex;
  justify-content: space-between;
  gap: 8px;
  padding: 4px 10px;
  font-size: 0.8125rem;
  cursor: pointer;
}
.tag-filter-option[aria-selected="true"],
.tag-filter-option:hover { background: var(--color-surface-hover); }
.tag-filter-option__n { color: var(--color-muted); }
/* spec 043: 44 px targets and a 16 px input (no iOS zoom) on a phone */
@media (max-width: 820px) {
  .active-tag-chip__remove { width: var(--tap); height: var(--tap); }
  .tag-filter-add__input { min-height: var(--tap); font-size: 1rem; }
  .tag-filter-clear { min-height: var(--tap); }
}
</style>
