<!-- Spec 209 section 2 (row W1, SPL-8766): the middle pane of the Views
     section, for its three addresses: /views, /views/v/<view_id> and
     /views/t/<a>[,<b>] (a tag, or an AND of tags). One file on purpose: each
     route record sits in the first-load JS (ci_initial_gzip_kb). Its list is the
     sidebar's (SidebarViews.vue); the hits come with row W3. -->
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

const { t } = useI18n({ useScope: 'global' })
const route = useRoute()
const kind = String(route.params.kind || '')
const target = String(route.params.ref || '')
if (kind && !(target && ['v', 't'].includes(kind))) throw createError({ statusCode: 404, fatal: true })
const title = computed(() => (kind === 't' && parseTagSlugsParam(target).map((s) => '#' + s).join(' + ')) || t('sidebar.views'))
</script>

<style scoped>
.views-landing { padding: 16px; margin: 0; }
</style>
