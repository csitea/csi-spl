<!-- Spec 209 section 2 (row W1, SPL-8766): the middle pane of the Views
     section: /views, a saved view, a tag (or an AND of tags). Mounted lazily by
     pages/views/[[kind]]/[[ref]].vue, which says why. Its list is the sidebar's
     (SidebarViews.vue); the hits come with row W3. -->
<template>
  <div class="feed-col" :data-test="{ v: 'views-view', t: 'views-tag' }[kind] || 'views-index'">
    <header class="feed-header">
      <MobileBack />
      <h2>{{ title }}</h2>
    </header>
    <div class="feed-body">
      <p class="muted views-landing">{{ t('views.landing') }}</p>
    </div>
  </div>
</template>

<script setup lang="ts">
import { parseTagSlugsParam } from '~/utils/topic-tags'

const props = defineProps<{ kind: string, target: string }>()
const { t } = useI18n({ useScope: 'global' })
const title = computed(() => (props.kind === 't' && parseTagSlugsParam(props.target).map((s) => '#' + s).join(' + ')) || t('sidebar.views'))
</script>

<style scoped>
.views-landing { padding: 16px; margin: 0; }
</style>
