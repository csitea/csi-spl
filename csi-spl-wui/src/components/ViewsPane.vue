<!-- Spec 209 section 2 (row W1, SPL-8766): the middle pane of the Views
     section: /views, a saved view, a tag (or an AND of tags). Mounted lazily by
     pages/views/[[kind]]/[[ref]].vue, which says why. Its list is the sidebar's
     (SidebarViews.vue). A saved view's page names it; a deleted one, or another
     person's, is not found (4.5, row W2). Row W3 (SPL-8768): the header's
     search line and buttons (4.4), the hits (ViewHitList.vue), and beside them
     the preview of a hit that is no topic; a topic is the topic pane's. The
     built-in Unanswered polls (4.9, row W5, SPL-8770) has no Edit and its own
     words for an empty list. -->
<template>
  <div class="views-cols">
    <div class="feed-col" :data-test="{ v: 'views-view', t: 'views-tag' }[kind] || 'views-index'">
      <header class="feed-header">
        <MobileBack />
        <h2>{{ title }}</h2>
        <div v-if="line" class="views-tools">
          <ViewSaveSlot v-if="kind === 't'" :q="line" testid="tag-save-view" />
          <button v-for="b in tools" :key="b.id" type="button" class="icon-btn views-tool" :data-testid="'view-' + b.id" :aria-label="t(b.labelKey)" :title="t(b.labelKey)" @click="b.run">
            <UiIcon :name="b.icon" :size="16" />
          </button>
        </div>
      </header>
      <p v-if="line" class="views-line"><code dir="ltr" data-testid="view-line">{{ line }}</code></p>
      <LazyViewHitList v-if="line" ref="list" :q="line" :sort="sort" :tags="slugs" :label="title" :zero="zero" @preview="(hit) => (shown = hit)" @search="openSearch" />
      <div v-else class="feed-body">
        <p v-if="gone" class="views-landing" data-testid="view-not-found">
          {{ t('views.not_found') }}
          <NuxtLink :to="localePath('/views')">{{ t('views.all_views') }}</NuxtLink>
        </p>
        <p v-else class="muted views-landing">{{ kind === 'v' ? t('search.loading') : t('views.landing') }}</p>
      </div>
    </div>
    <LazyViewHitPreview v-if="shown && !pane.taskId" :hit="shown" @close="shown = null" @open="list?.open(shown.row.key)" />
    <LazyViewSaveDialog v-if="editing && view" mode="edit" :view="view" @close="editing = false" />
  </div>
</template>

<script setup lang="ts">
import type { ViewHit } from '~/components/ViewHitList.vue'
import { useLiveFeed } from '~/stores/live'
import { useSearchStore } from '~/stores/search'
import { useViewsStore } from '~/stores/views'
import { tagViewQuery, viewLine, viewName } from '~/utils/saved-views'
import { parseTagSlugsParam } from '~/utils/topic-tags'

const props = defineProps<{ kind: string, target: string }>()
const { t } = useI18n({ useScope: 'global' })
const localePath = useLocalePath()
const views = useViewsStore()
const search = useSearchStore()
const pane = useLiveFeed('pane')
const view = computed(() => (props.kind === 'v' ? views.list.find((v) => v.view_id === props.target) : undefined))
const gone = computed(() => props.kind === 'v' && views.loaded && !view.value)
const slugs = computed(() => (props.kind === 't' ? parseTagSlugsParam(props.target) : []))
const title = computed(() => (view.value && viewName(view.value, t)) || slugs.value.map((s) => '#' + s).join(' + ') || t('sidebar.views'))
/* SPL-10214: the browser tab's name */
usePageName(() => title.value)
const line = computed(() => (view.value ? viewLine(view.value) : tagViewQuery(slugs.value)))
const zero = computed(() => t(view.value?.builtin ? 'views.unanswered_polls_empty' : 'views.zero_hits'))
const sort = computed(() => view.value?.sort || '')

const list = ref<{ refresh: () => void, open: (key: string) => void } | null>(null)
const shown = shallowRef<ViewHit | null>(null)
const editing = ref(false)
function openSearch() {
  search.openPanel(line.value, sort.value)
}
const tools = computed(() => [
  { id: 'open-search', icon: 'search' as const, labelKey: 'views.open_in_search', run: openSearch },
  { id: 'refresh', icon: 'refresh' as const, labelKey: 'views.refresh', run: () => list.value?.refresh() },
  ...(view.value && !view.value.builtin ? [{ id: 'edit', icon: 'pencil' as const, labelKey: 'views.edit', run: () => { editing.value = true } }] : []),
])
onMounted(() => {
  if (props.kind === 'v' && !views.loaded) void views.load().catch(() => {}) // the sidebar's list says it; a reconnect reads it again
})
</script>

<style scoped>
.views-cols { display: flex; flex: 1 1 auto; min-width: 0; min-height: 0; max-width: 100%; }
/* the reader's pane arrangement (spec 078 3.6): stacked, the preview is below the list, or above it */
[data-pane-arrange="stacked"] .views-cols { flex-direction: column; }
[data-pane-stack="topic-top"] .views-cols { flex-direction: column-reverse; }
.views-landing { padding: 16px; margin: 0; }
.views-tools { display: flex; flex: none; gap: 4px; margin-inline-start: auto; }
.views-line { flex: none; margin: 0; padding: 6px 16px; min-width: 0; overflow: hidden; text-overflow: ellipsis; white-space: nowrap; font-size: 0.75rem; }
.views-line code { font-family: var(--font-mono); }
@media (max-width: 820px) {
  .views-tool { width: var(--tap); height: var(--tap); }
  .views-landing > a { display: inline-flex; align-items: center; min-width: var(--tap); min-height: var(--tap); }
}
</style>
