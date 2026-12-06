<!-- Spec 179 row B6 (SPL-6969; owner HUM-10: "Pause all agents on this
     discussion. No need to stand by"): the mark of a paused discussion,
     modelled on ArchivedBadge.vue. The pause icon and the word, never
     icon-only, so a phone shows it too; the hover title says who paused it,
     when and why. In the open topic's header (`header`) it also prints
     "by <who>", and when the viewer may resume (mayPauseTopic on the opening
     card, 6.3) it is a button: one tap resumes the agents (DELETE
     /v1/topics/{task_id}/pause), as the Archived label unarchives
     (SPL-1763). Same box either way; the 44 px tap area is an invisible
     ::after around it. On a topic card it is the label only. SPL-7320
     (owner HUM-10, t1 2c9c1224): in the header on a phone the words are
     for screen readers only, the warn pill and its icon stay; the pane's
     inline notice says the agents are paused. -->
<template>
  <span v-if="pause" class="paused-badge-wrap">
    <component
      :is="canResume ? 'button' : 'span'"
      class="paused-badge"
      :class="{ 'paused-badge--btn': canResume, 'paused-badge--head': header }"
      data-testid="paused-badge"
      :type="canResume ? 'button' : undefined"
      :disabled="canResume && busy ? true : undefined"
      :aria-label="canResume ? t('topic.pause.resume_agents') : undefined"
      :title="title"
      @click.stop="canResume && set(false)"
    >
      <UiIcon name="pause" :size="12" :stroke-width="2" />
      <span class="paused-badge__label">{{ t('topic.pause.badge') }}</span>
      <span v-if="header && who" class="paused-badge__who" data-testid="paused-badge-who">{{ t('topic.pause.by_who', { who }) }}</span>
    </component>
    <span v-if="header" class="paused-badge__note" :class="{ 'sr-only': !failed }" role="status" data-testid="paused-badge-note">{{ status }}</span>
  </span>
</template>

<script setup lang="ts">
import { isoDateTime } from '~/utils/date-iso.mjs'
import { useTopicPause } from '~/composables/useTopicPause'

/* taskId: the topic; card: its opening card (who may resume); header: the open topic's header */
const props = defineProps<{ taskId: string, card?: unknown, header?: boolean }>()
const { t } = useI18n({ useScope: 'global' })
const people = useHumanNames()
const { pause, offered, allowed, busy, status, failed, set } = useTopicPause(() => props.taskId, () => props.card)
/* never a Resume the hub refuses whoever asks (the lobby task itself; R7 W1) */
const canResume = computed(() => Boolean(props.header && offered.value && allowed.value))
const who = computed(() => (pause.value?.by ? people.label(pause.value.by) : ''))
const title = computed(() => {
  const p = pause.value
  if (!p) return undefined
  const parts = [t('topic.pause.paused_by_at', { who: who.value, when: p.at ? isoDateTime(p.at) : '' })]
  if (p.reason) parts.push(t('topic.pause.reason', { reason: p.reason }))
  if (canResume.value) parts.push(t('topic.pause.resume_agents'))
  return parts.join(' · ')
})
</script>

<style scoped>
.paused-badge-wrap {
  display: inline-flex;
  align-items: center;
  flex: none;
  min-width: 0;
}
.paused-badge {
  display: inline-flex;
  align-items: center;
  gap: 3px;
  flex: none;
  padding: 1px 6px;
  border: 1px solid var(--color-warn);
  border-radius: var(--radius-pill);
  color: var(--color-warn);
  font-size: 0.625rem;
  font-weight: 600;
  letter-spacing: 0.06em;
  line-height: 1.4;
  text-transform: uppercase;
  white-space: nowrap;
  vertical-align: middle;
}
.paused-badge__who {
  letter-spacing: 0;
  text-transform: none;
  font-weight: 500;
}
/* the button keeps the label's box; the tap area is at least 44 x 44 px */
.paused-badge--btn {
  position: relative;
  margin: 0;
  background: transparent;
  font-family: inherit;
  cursor: pointer;
}
.paused-badge--btn::after {
  content: '';
  position: absolute;
  left: 50%;
  top: 50%;
  width: max(100%, var(--tap, 44px));
  height: max(100%, var(--tap, 44px));
  transform: translate(-50%, -50%);
}
.paused-badge--btn:hover { background: color-mix(in srgb, var(--color-warn) 12%, transparent); }
.paused-badge--btn:focus-visible { outline: 2px solid var(--color-accent, currentColor); outline-offset: 2px; }
.paused-badge--btn:disabled { cursor: progress; opacity: 0.6; }
/* SPL-7320 / SPL-7386: the header's badge is its icon on a phone with tight horizontal padding */
@media (max-width: 820px) {
  .paused-badge--head { padding: 3px 3px; }
  .paused-badge--head :is(.paused-badge__label, .paused-badge__who) {
    position: absolute;
    width: 1px;
    height: 1px;
    overflow: hidden;
    clip-path: inset(50%);
    white-space: nowrap;
  }
}
.paused-badge__note {
  margin-inline-start: 6px;
  color: var(--color-danger, var(--color-warn));
  font-size: 0.75rem;
}
</style>
