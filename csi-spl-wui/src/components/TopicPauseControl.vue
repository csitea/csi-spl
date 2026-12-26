<!-- Spec 179 row B6 (SPL-6969), section 6.3 step 2: the open topic's
     "Pause agents" button, on the issues row above the title (SPL-9685), where the
     Paused badge sits once paused (TopicPane.vue, LiveTopicPane.vue). Not on
     row 2 as 6.3 says: on a 360-390 px phone row 2 has no room beside the
     priority bar (topic-priority-phone.test.mjs measured it squeezed). Shown to a viewer the workspace's "Who can archive
     topics" setting lets pause (mayPauseTopic on the opening card, 3.1),
     while the topic is live; once paused, the header's PausedBadge is the
     one-tap Resume. One click pauses (PUT /v1/topics/{task_id}/pause), with
     no reason; the hub writes the notice into the topic (6.2). A refusal
     keeps its line under the button. The tap area is 44 px on a phone,
     an invisible ::after, so the row does not grow. SPL-7320 (owner HUM-10,
     t1 2c9c1224: "just the pause button, no text there"): on a phone the
     button is its icon alone; "Pause agents" stays its name (aria-label). Never on the lobby task
     itself nor an archived topic: the hub refuses both whoever asks
     (pauseOffered; R7 W1, W2). -->
<template>
  <span v-if="shown" class="topic-pause" data-testid="topic-pause-control">
    <button
      type="button"
      class="topic-pause__btn"
      data-testid="topic-pause-btn"
      :disabled="busy"
      :title="t('topic.pause.hint')"
      :aria-label="t('topic.pause.pause_agents')"
      @click="set(true)"
    >
      <UiIcon name="pause" :size="12" :stroke-width="2" />
      <span class="topic-pause__label">{{ t('topic.pause.pause_agents') }}</span>
    </button>
    <span class="topic-pause__note" :class="{ 'sr-only': !failed }" role="status" data-testid="topic-pause-note">{{ status }}</span>
  </span>
</template>

<script setup lang="ts">
import { useTopicPause } from '~/composables/useTopicPause'

const props = defineProps<{ taskId: string, card?: unknown, archivedAt?: string }>()
const { t } = useI18n({ useScope: 'global' })
const { pause, offered, allowed, busy, status, failed, set } = useTopicPause(() => props.taskId, () => props.card, () => props.archivedAt)
/* a failed pause keeps its line while the button stays */
const shown = computed(() => offered.value && allowed.value && !pause.value)
</script>

<style scoped>
.topic-pause {
  display: inline-flex;
  align-items: center;
  gap: 6px;
  min-width: 0;
}
.topic-pause__btn {
  position: relative;
  display: inline-flex;
  align-items: center;
  gap: 3px;
  padding: 1px 4px;
  border: 1px solid var(--color-border);
  border-radius: var(--radius-pill);
  background: transparent;
  color: var(--color-muted);
  font-family: inherit;
  font-size: 0.75rem;
  line-height: 1.4;
  white-space: nowrap;
  cursor: pointer;
}
.topic-pause__btn::after {
  content: '';
  position: absolute;
  left: 50%;
  top: 50%;
  width: max(100%, var(--tap, 44px));
  height: max(100%, var(--tap, 44px));
  transform: translate(-50%, -50%);
}
.topic-pause__btn:hover { color: var(--color-warn); border-color: var(--color-warn); }
.topic-pause__btn:focus-visible { outline: 2px solid var(--color-accent, currentColor); outline-offset: 2px; }
.topic-pause__btn:disabled { cursor: progress; opacity: 0.6; }
/* SPL-7320 / SPL-7386: icon alone on a phone with half the horizontal white space so the title runs closer */
@media (max-width: 820px) {
  .topic-pause__btn { padding: 3px 3px; }
  .topic-pause__label { display: none; }
}
.topic-pause__note {
  color: var(--color-danger, var(--color-warn));
  font-size: 0.75rem;
}
</style>
