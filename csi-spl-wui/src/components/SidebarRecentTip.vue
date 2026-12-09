<!-- SPL-7385 (owner form 90ead457 answer B): the Recent tab's hover help.
     Its own on-demand component (i18n-first-screen.mjs ON_DEMAND_COMPONENTS),
     so its words wait in the second catalogue, off the home page
     (ci_home_gzip_kb). ChannelSidebar.vue builds it on the tab's first hover
     or focus; it renders once its own words are merged (a-135 R7 W1).
     ChannelSidebar's :has() rule shows it on the tab's hover or focus. -->
<template>
  <span v-if="ready" id="sidebar-help-recent-tip" class="sidebar-help__tip" role="tooltip">{{ t('recent_tab.help') }}</span>
</template>

<script setup lang="ts">
const { t, te } = useI18n({ useScope: 'global' })
const ready = computed(() => te('recent_tab.help'))
</script>
