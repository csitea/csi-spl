<!-- SPL-9331, SPL-9685 (owner HUM-10, t1 96cccb6b msgs 587cbf7b, 49555bc5, 44f9496c, 7b87d32b): the open
     discussion's first row, the issues row: the issues' line, then pause, 3 mm, Archive at the right end,
     Archive last. The Paused / Archived badge takes its button's slot. The row and both slots are there from
     the first frame, issues or not. TopicPane and LiveTopicPane draw it; its look is .topic-band in main.css. -->
<template>
  <div class="topic-band" data-test="topic-band">
    <LazyTopicIssueChips v-if="issues" :task-id="taskId" />
    <span class="topic-band__slot">
      <!-- spec 179 B6: "Agents paused by <who>"; a one-tap Resume for a viewer who may -->
      <LazyPausedBadge v-if="taskId && paused" header :task-id="taskId" :card="pauseCard" />
      <TopicPauseControl v-else-if="taskId" :task-id="taskId" :card="pauseCard" :archived-at="archivedAt" />
    </span>
    <span class="topic-band__slot">
      <ArchivedBadge v-if="archivedAt" :at="archivedAt" :show-when="true" :task-id="taskId" @unarchived="emit('unarchived')" />
      <TopicArchiveButton v-else-if="taskId" :task-id="taskId" :card="card" />
    </span>
  </div>
</template>

<script setup lang="ts">
import type { SpoolMessage } from '~/types/spool'

/* card: the opening card Archive acts on; pauseCard: the one that says who may pause */
defineProps<{ taskId: string, card?: SpoolMessage | null, pauseCard?: SpoolMessage | null, paused?: boolean, archivedAt?: string, issues?: boolean }>()
const emit = defineEmits<{ unarchived: [] }>()
</script>
