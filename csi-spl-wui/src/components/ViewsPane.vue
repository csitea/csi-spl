<!-- Spec 209 section 2 (row W1, SPL-8766): the middle pane of the Views
     section: /views, a saved view, a tag (or an AND of tags). Mounted lazily by
     pages/views/[[kind]]/[[ref]].vue, which says why. Its list is the sidebar's
     (SidebarViews.vue); the hits come with row W3. A saved view's page names
     it; a deleted one, or another person's, is not found (4.5, row W2). -->
<template>
  <div class="feed-col" :data-test="{ v: 'views-view', t: 'views-tag' }[kind] || 'views-index'">
    <header class="feed-header">
      <MobileBack />
      <h2>{{ title }}</h2>
    </header>
    <div class="feed-body">
      <p v-if="gone" class="views-landing" data-testid="view-not-found">
        {{ t('views.not_found') }}
        <NuxtLink :to="localePath('/views')">{{ t('views.all_views') }}</NuxtLink>
      </p>
      <p v-else class="muted views-landing">{{ t('views.landing') }}</p>
    </div>
  </div>
</template>

<script setup lang="ts">
import { useViewsStore } from '~/stores/views'
import { parseTagSlugsParam } from '~/utils/topic-tags'

const props = defineProps<{ kind: string, target: string }>()
const { t } = useI18n({ useScope: 'global' })
const localePath = useLocalePath()
const views = useViewsStore()
const view = computed(() => (props.kind === 'v' ? views.list.find((v) => v.view_id === props.target) : undefined))
const gone = computed(() => props.kind === 'v' && views.loaded && !view.value)
const title = computed(() => view.value?.name
  || (props.kind === 't' && parseTagSlugsParam(props.target).map((s) => '#' + s).join(' + ')) || t('sidebar.views'))
onMounted(() => {
  if (props.kind === 'v' && !views.loaded) void views.load().catch(() => {}) // the sidebar's list says it; a reconnect reads it again
})
</script>

<style scoped>
.views-landing { padding: 16px; margin: 0; }
</style>
