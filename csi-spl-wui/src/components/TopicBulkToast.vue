<!-- Spec 186 7.1.8 (SPL-6983): the count of a selection-bar run that
     emptied the selection ("Archived 3 of 3", "Copied 3 links"): the bar is
     gone by then, so the shell's snackbar says it (UndoSnackbar, no Undo).
     Keyed by the run, so a second run restarts the window. -->
<template>
  <UndoSnackbar
    v-if="notice"
    :key="notice.id"
    icon="check"
    testid="topic-bulk-toast"
    :text="t(notice.key, { done: notice.done, total: notice.total, count: notice.done }) + (notice.skipped ? ' ' + t('topic_select.bulk.skipped', { count: notice.skipped }) : '')"
    :show-undo="false"
    :close-label="t('common.close')"
    :duration="TOPIC_BULK_TOAST_MS"
    @dismiss="dismiss()"
  />
</template>

<script setup lang="ts">
import UndoSnackbar from '~/components/UndoSnackbar.vue'
import { useTopicBulkNotice } from '~/composables/useTopicBulkNotice'

/** long enough to read a count; held while hovered, focused or touched (UndoSnackbar) */
const TOPIC_BULK_TOAST_MS = 4000
const { t } = useI18n({ useScope: 'global' })
const { notice, dismiss } = useTopicBulkNotice()
</script>
