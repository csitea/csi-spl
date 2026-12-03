<!-- Spec 186 7.1.9 (SPL-7064; owner HUM-10, t1 9eef3919, form 2aa904ee):
     the confirm of Close and Discard, once, with the count, for one topic
     (card menu) or the selection bar. Close archives the topics and frees
     their agents now; Discard also declines their open and queued spawn
     requests. It only answers (useTopicCloseAsk.ts); the caller runs the
     calls. Mounted by the card or the bar the ask names (`where`). -->
<template>
  <UiConfirm
    :open="Boolean(ask)"
    :title="t(`topic.close_confirm.${act}_title`, { count })"
    testid="topic-close-confirm"
    :confirm-label="t(`topic.close_confirm.${act}_confirm`, { count })"
    :busy-label="t(`topic.close_confirm.${act}_confirm`, { count })"
    @update:open="(open) => { if (!open) ask?.answer(false) }"
    @confirm="ask?.answer(true)"
  >
    <p>{{ t(`topic.close_confirm.${act}_body`) }}</p>
  </UiConfirm>
</template>

<script setup lang="ts">
import { useTopicCloseAsk } from '~/composables/useTopicCloseAsk'

const { t } = useI18n({ useScope: 'global' })
const ask = useTopicCloseAsk()
const act = computed(() => ask.value?.act || 'close')
const count = computed(() => ask.value?.count || 0)
</script>
