<!-- Spec 212 5.2 (SPL-9441; owner HUM-10, t1 6e0c6a0c, msgs 9b37ec8e and
     82052619): a message elsewhere that names the issue's key shows in the
     issue's Discussion tab as a read-only comment. This pill above its card
     names where it was written (#channel · Topic title) and opens it there,
     /t/<task_id>#<msg_id>, where it is edited or deleted. -->
<template>
  <NuxtLink
    v-if="to"
    class="issue-comment-source"
    data-test="issues-comment-source"
    :data-task-id="msg.source_task_id"
    :to="to"
    :title="t('issues.comment_mirror_open', { where: label })"
    :aria-label="t('issues.comment_mirror_open', { where: label })"
  ><UiIcon name="hash" :size="12" /><span class="issue-comment-source__text">{{ label }}</span></NuxtLink>
</template>

<script setup lang="ts">
const props = defineProps<{
  /** the mirrored comment: its msg_id and source fields */
  msg: { msg_id?: string, source_task_id?: string, source_topic_title?: string, source_channel?: string }
}>()
const { t } = useI18n({ useScope: 'global' })
const localePath = useLocalePath()
/* `#channel · Topic title`; a DM has no channel, the lobby no title */
const label = computed(() => [props.msg.source_channel ? `#${props.msg.source_channel}` : '', props.msg.source_topic_title || ''].filter(Boolean).join(' · ') || t('issues.comment_mirror_other'))
/* the message in its own topic, /t/<task_id>#<msg_id> */
const to = computed(() => (props.msg.source_task_id ? localePath({ path: `/t/${props.msg.source_task_id}`, hash: `#${props.msg.msg_id || ''}` }) : ''))
</script>

<style scoped>
.issue-comment-source {
  display: inline-flex;
  align-self: flex-start;
  align-items: center;
  gap: 2px;
  max-width: 100%;
  margin: 4px 0 0;
  padding: 1px 8px;
  border: 1px solid var(--color-border);
  border-radius: var(--radius-pill);
  color: var(--color-accent);
  font-size: 0.75rem;
  line-height: 1.4;
  text-decoration: none;
}
.issue-comment-source__text {
  min-width: 0;
  overflow: hidden;
  text-overflow: ellipsis;
  white-space: nowrap;
}
.issue-comment-source:focus-visible {
  outline: var(--focus-ring-w) solid var(--focus-ring);
  outline-offset: 1px;
}
</style>
