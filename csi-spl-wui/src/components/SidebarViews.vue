<!-- Spec 209 section 3 (row W1, SPL-8766; owner HUM-10, t1 3d9033fa: "on the
     first tab ... the favorites - aka saved searches and on the other tab the
     global tags"): column 1 of the Views section, its two tabs. Favorites
     lists the saved searches (row W2), Tags the workspace's tags (row W3).
     Mounted lazily by ChannelSidebar.vue; its words wait in the second
     catalogue (utils/i18n-first-screen.mjs), so it renders once they are in. -->
<template>
  <div v-if="ready" class="views-panel" data-testid="sidebar-views">
    <div class="views-tabs" role="tablist" :aria-label="t('views.tabs_label')" data-testid="views-tabs" @keydown="onTabKey">
      <button
        v-for="item in TABS"
        :id="'views-tab-' + item.id"
        :key="item.id"
        type="button"
        role="tab"
        class="views-tab"
        :data-testid="'views-tab-' + item.id"
        :aria-controls="'views-panel-' + item.id"
        :aria-selected="open === item.id"
        :tabindex="open === item.id ? 0 : -1"
        @click="open = item.id"
      >{{ t(item.labelKey) }}</button>
    </div>
    <div
      v-for="item in TABS"
      v-show="open === item.id"
      :id="'views-panel-' + item.id"
      :key="item.id"
      class="sidebar-scroll"
      role="tabpanel"
      :aria-labelledby="'views-tab-' + item.id"
      :data-testid="'views-panel-' + item.id"
    >
      <LazySidebarViewsFavorites v-if="item.id === 'favorites'" />
      <LazySidebarTopicTags v-else-if="tagsOpened" base="/views/t/" />
    </div>
  </div>
</template>

<script setup lang="ts">
import { productPath } from '~/utils/signed-out-redirect.mjs'

type ViewsTab = 'favorites' | 'tags'
const TABS: readonly { id: ViewsTab, labelKey: string }[] = [
  { id: 'favorites', labelKey: 'views.tab_favorites' },
  { id: 'tags', labelKey: 'views.tab_tags' },
]

const { t, te } = useI18n({ useScope: 'global' })
const ready = computed(() => te('views.tabs_label'))
const route = useRoute()

/* a view's page shows Favorites, a tag's page Tags; any other page keeps the reader's pick */
function tabFor(path: string): ViewsTab | null {
  const p = productPath(path)
  if (p.startsWith('/views/v/')) return 'favorites'
  return p.startsWith('/views/t/') ? 'tags' : null
}
const open = ref<ViewsTab>(tabFor(route.path) || 'favorites')
watch(() => route.path, (path) => { open.value = tabFor(path) || open.value })
/* the tags are read the first time their tab opens */
const tagsOpened = ref(false)
watch(open, (tab) => { if (tab === 'tags') tagsOpened.value = true }, { immediate: true })

/* WAI-ARIA tabs, as Channels | Tags (ChannelSidebar onSubTabKey): either arrow
   moves to the other tab (two of them), Home / End to the ends */
function onTabKey(e: KeyboardEvent) {
  if (e.ctrlKey || e.metaKey || e.altKey) return
  const other: ViewsTab = open.value === 'favorites' ? 'tags' : 'favorites'
  const to = ({ ArrowLeft: other, ArrowRight: other, Home: 'favorites', End: 'tags' } as Record<string, ViewsTab>)[e.key]
  if (!to) return
  e.preventDefault()
  open.value = to
  void nextTick(() => document.getElementById('views-tab-' + to)?.focus())
}
</script>

<style scoped>
.views-panel { display: flex; flex-direction: column; flex: 1 1 auto; min-width: 0; min-height: 0; }
/* the look of Channels | Tags (.channels-subtabs) */
.views-tabs { display: flex; flex: none; gap: 2px; margin: 6px 10px 6px 0; padding: 2px; border: 1px solid var(--color-border); border-radius: var(--radius-sm, 8px); }
.views-tab { flex: 1 1 auto; min-width: 0; min-height: 32px; padding: 2px 8px; white-space: nowrap; overflow: hidden; text-overflow: ellipsis; border: 0; border-radius: var(--radius-xs); background: transparent; color: inherit; font: inherit; font-size: 0.875rem; cursor: pointer; }
.views-tab[aria-selected="true"] { background: var(--color-selected); font-weight: 600; }
.views-tab:focus-visible { outline: var(--focus-ring-w) solid var(--focus-ring); outline-offset: calc(-1 * var(--focus-ring-w)); }
@media (max-width: 820px) {
  .views-tabs { margin-inline: 8px; }
  .views-tab { min-height: var(--tap); }
}
</style>
