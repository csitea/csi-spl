<!-- Spec 186 7.1.9 (SPL-7064; owner HUM-10, t1 9eef3919, msgs 1dc95ac8 and
     2f513dab): the selection bar's Free up menu, under its button: Free up
     resources, Close lanes, Close and Discard, the card menu's four entries (topic-free.mjs,
     the same names). It only answers the pick; the bar asks the hub once per
     ticked topic (useTopicBulkActions.ts). Loaded lazily by the bar. -->
<template>
  <UiPointMenu
    :open="Boolean(ask)"
    :x="ask?.x || 0"
    :y="ask?.y || 0"
    :items="items"
    :label="t('topic_select.bulk.free_up')"
    block="msg-menu"
    testid="topic-bulk-free"
    @choose="choose"
    @close="answer(null)"
    @escape="answer(null)"
  />
</template>

<script setup lang="ts">
import { CLOSE_ACT, FREE_SCOPE, closeMenuItems, freeMenuItems } from '~/utils/topic-free.mjs'
import { useTopicBulkFreeAsk } from '~/composables/useTopicBulkActions'

const { t } = useI18n({ useScope: 'global' })
const ask = useTopicBulkFreeAsk()
/* the hub re-checks each topic, so the bar offers all four, enabled */
const items = [...freeMenuItems(false, true), ...closeMenuItems(true)]
type Pick = 'all' | 'lanes' | 'close' | 'discard'
function answer(pick: Pick | null) {
  ask.value?.answer(pick)
}
function choose(id: string) {
  answer(({ ...FREE_SCOPE, ...CLOSE_ACT } as Record<string, Pick>)[id] || null)
}
</script>
