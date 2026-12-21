<!-- Spec 209 section 2 (row W1, SPL-8766): /views/t/<a>[,<b>], a tag or an AND of tags. The middle pane of
     the Views section; its list is the sidebar's (SidebarViews.vue). The
     hits come with row W3. -->
<template>
  <div class="feed-col" data-test="views-tag">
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
const title = computed(() => parseTagSlugsParam(route.params.slug as string | string[]).map((s) => '#' + s).join(' + ') || t('sidebar.views'))
</script>

<style scoped>
.views-landing { padding: 16px; margin: 0; }
</style>
