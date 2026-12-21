<!-- Spec 209 section 2 (row W1, SPL-8766): /views/v/<view_id>, a saved view. The middle pane of
     the Views section; its list is the sidebar's (SidebarViews.vue). The
     hits come with row W3. -->
<template>
  <div class="feed-col" data-test="views-view">
    <header class="feed-header">
      <MobileBack />
      <h2>{{ t('sidebar.views') }}</h2>
    </header>
    <div class="feed-body">
      <p class="muted views-landing">{{ t('views.landing') }}</p>
    </div>
  </div>
</template>

<script setup lang="ts">
const { t } = useI18n({ useScope: 'global' })
</script>

<style scoped>
.views-landing { padding: 16px; margin: 0; }
</style>
