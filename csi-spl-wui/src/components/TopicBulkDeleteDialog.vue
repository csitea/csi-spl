<!-- Spec 186 7.1.8 (SPL-6983; owner HUM-10, t1 7058517f, msg db6305d6):
     the confirm behind the selection bar's Delete, as the single Delete's
     (TopicDeleteDialog.vue): it names how many topics, says the deletion
     cannot be undone, and offers Archive instead. SPL-9430: with issue
     discussions ticked it says that their issues are deleted too, how many. It only answers; the bar
     runs the calls (useTopicBulkActions.ts). Loaded lazily by the bar. -->
<template>
  <UiConfirm
    :open="Boolean(ask)"
    :title="t('topic_select.bulk.delete_title', { count: ask?.count || 0 })"
    testid="topic-bulk-delete"
    :confirm-label="t('topic_select.bulk.delete_confirm', { count: ask?.count || 0 })"
    :busy-label="t('feed.topic_delete.busy')"
    @update:open="(open) => { if (!open) answer(null) }"
    @confirm="answer('delete')"
  >
    <p>{{ t('topic_select.bulk.delete_body') }}</p>
    <p v-if="ask?.issues" data-testid="topic-bulk-delete-issues">{{ t('topic_select.bulk.delete_issues', { count: ask.issues }) }}</p>
    <p class="topic-bulk-delete__archive">
      {{ t('topic_select.bulk.archive_hint') }}
      <button type="button" class="topic-bulk-delete__archive-link" data-testid="topic-bulk-delete-archive" @click="answer('archive')">
        {{ t('feed.topic_delete.archive') }}
      </button>
    </p>
  </UiConfirm>
</template>

<script setup lang="ts">
import { useTopicBulkDeleteAsk, type TopicBulkDeleteAnswer } from '~/composables/useTopicBulkActions'

const { t } = useI18n({ useScope: 'global' })
const ask = useTopicBulkDeleteAsk()
function answer(how: TopicBulkDeleteAnswer) {
  ask.value?.answer(how)
}
</script>

<style scoped>
.topic-bulk-delete__archive { color: var(--color-muted); }
.topic-bulk-delete__archive-link {
  padding: 0;
  background: none;
  border: 0;
  color: var(--color-accent);
  font: inherit;
  text-decoration: underline;
  cursor: pointer;
}
</style>
