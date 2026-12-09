<!-- SPL-7385 (owner form 90ead457 answer B): the Recent tab's hover help.
     Its own on-demand component (i18n-first-screen.mjs ON_DEMAND_COMPONENTS),
     so its words wait in the second catalogue, off the home page
     (ci_home_gzip_kb); ChannelSidebar.vue mounts it once they are merged.
     ChannelSidebar's :has() rule shows it on the tab's hover or focus. -->
<template>
  <span id="sidebar-help-recent-tip" class="sidebar-help__tip" role="tooltip">{{ t('recent_tab.help') }}</span>
</template>

<script setup lang="ts">
const { t } = useI18n({ useScope: 'global' })
</script>
