<!-- Spec 186 7.1.8 (SPL-6983; owner poll 6b996ccc answer 2, msg 1dc95ac8):
     the selection bar's AI actions menu, under its button: the card menu's
     seven AI actions (utils/msg-ai-actions.mjs AI_ACTIONS, the same names).
     It only answers the pick; the bar runs it on every ticked topic
     (useTopicBulkActions.ts). Loaded lazily by the bar. -->
<template>
  <UiPointMenu
    :open="Boolean(ask)"
    :x="ask?.x || 0"
    :y="ask?.y || 0"
    :items="items"
    :label="t('feed.msg_menu.ai.group')"
    block="msg-menu"
    testid="topic-bulk-ai"
    @choose="answer"
    @close="answer(null)"
    @escape="answer(null)"
  />
</template>

<script setup lang="ts">
import { AI_ACTIONS } from '~/utils/msg-ai-actions.mjs'
import { useTopicBulkAiAsk } from '~/composables/useTopicBulkActions'
import { isIssuePick, useTopicSelectStore } from '~/stores/topicSelect'
import type { UiIconName } from '~/utils/uiIcons'

const { t } = useI18n({ useScope: 'global' })
const ask = useTopicBulkAiAsk()
/* SPL-8212: "Turn into an issue" opens one draft to Create, so it is not a bulk action */
const all = AI_ACTIONS.filter((a) => a.mode !== 'issue').map((a) => ({ id: a.id, icon: a.icon as UiIconName, labelKey: `feed.msg_menu.ai.${a.key}`, topicOnly: Boolean(a.topicOnly) }))
/* SPL-9430: Re-incarnate starts a new topic in the topic's channel, which #issues refuses (409
   issue_topic_needs_issue, spec 039): not offered while only issue discussions are ticked */
const store = useTopicSelectStore()
const items = computed(() => (store.picks.length && store.picks.every(isIssuePick) ? all.filter((a) => !a.topicOnly) : all))
function answer(id: string | null) {
  ask.value?.answer(id)
}
</script>
