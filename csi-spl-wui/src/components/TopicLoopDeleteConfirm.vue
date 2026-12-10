<!-- Spec 182 "On a phone" (SPL-7622): on a phone a tap on a loop's trash asks
     first (TopicLoopsDialog askRemove): the loop's title, one sentence, then
     [Cancel] [Delete] (UiConfirm, SPL-1001). A desktop deletes at once, as
     before. Its strings wait in the second catalogue (ON_DEMAND_COMPONENTS,
     "idle"), so they cost the first screen nothing (ci_home_gzip_kb): it opens
     once te() of its own title key holds. Never quote one of its keys in a
     first-screen file, or it stays in the core catalogue. -->
<template>
  <UiConfirm
    :open="ready"
    :title="t('feed.loop_delete.title')"
    testid="topic-loops-delete-confirm"
    :confirm-label="t('feed.topic_loops.delete')"
    :busy-label="t('feed.loop_delete.busy')"
    :busy="busy"
    :error="error"
    @update:open="(v: boolean) => { if (!v) emit('cancel') }"
    @confirm="emit('confirm')"
  >
    <p class="loop-delete__name">{{ name }}</p>
    <p>{{ t('feed.loop_delete.body') }}</p>
  </UiConfirm>
</template>

<script setup lang="ts">
import UiConfirm from '~/components/UiConfirm.vue'

defineProps<{ name: string, busy?: boolean, error?: string }>()
const emit = defineEmits<{ cancel: [], confirm: [] }>()
const { t, te } = useI18n({ useScope: 'global' })
const ready = computed(() => te('feed.loop_delete.title'))
</script>

<style scoped>
.loop-delete__name { margin: 0 0 8px; font-weight: 600; overflow-wrap: anywhere; }
</style>
