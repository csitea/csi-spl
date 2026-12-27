<!-- SPL-9232 (spec 039, the default #issues channel; owner HUM-10, t1
     d32137c3, msgs d649bfbd and 191868d8): every issue shows ONE visible link
     to its own generated topic in #issues, /channel/issues?topic=<task_id>,
     in the open issue and on its row or card of the list, without a menu. A
     real link (right click, new tab, keyboard); Back returns. Its linked
     discussions stay in their own list (IssueDiscussions.vue), named as links,
     so nobody takes a link for the issue's own topic. An issue with no
     task_id (a new one not yet saved) shows nothing.
     SPL-9416, SPL-9792 (owner HUM-10, t1 4e487bde, msgs 6ebf7869, ff4935b2): in
     the list and in the open issue the link is the discussion icon alone; its
     words are the tooltip and the accessible name. In the open issue the glyph
     has the size and the colour of the header's buttons. -->
<template>
  <NuxtLink
    v-if="taskId"
    class="issue-topic-link"
    :class="'issue-topic-link--' + (variant || 'inline')"
    data-test="issue-topic-link"
    :data-task-id="taskId"
    :data-issue-key="issueKey || undefined"
    :to="localePath({ path: '/channel/issues', query: { topic: taskId } })"
    :aria-label="t('issues_channel.topic_link_aria', { key: issueKey || '' })"
    :title="t('issues_channel.topic_link_aria', { key: issueKey || '' })"
    @click.stop
    @pointerdown.stop
    @keydown.stop
  ><UiIcon name="messages" :size="variant === 'line' ? 20 : variant === 'tool' ? 18 : 16" /></NuxtLink>
</template>

<script setup lang="ts">
defineProps<{
  /** the issue's task_id: its topic in #issues */
  taskId?: string
  /** the issue's key, for the link's name */
  issueKey?: string
  /** inline (a list row), card (a phone card's corner), tool (the open issue's header), line (a phone's open issue, under its top bar) */
  variant?: 'inline' | 'card' | 'tool' | 'line'
}>()
const { t } = useI18n({ useScope: 'global' })
const localePath = useLocalePath()
</script>

<style scoped>
.issue-topic-link {
  display: inline-flex;
  align-items: center;
  flex: 0 0 auto;
  color: var(--color-accent);
  border-radius: var(--radius-sm, 4px);
}
.issue-topic-link:focus-visible {
  outline: var(--focus-ring);
  outline-offset: 1px;
}
.issue-topic-link--inline {
  justify-content: center;
  min-width: 24px;
  min-height: 24px;
}
.issue-topic-link--tool {
  justify-content: center;
  min-width: 32px;
  min-height: 32px;
  color: var(--color-muted);
}
.issue-topic-link--line {
  align-self: flex-start;
  justify-content: center;
  min-width: var(--tap, 44px);
  min-height: var(--tap, 44px);
  color: var(--color-muted);
}
.issue-topic-link--tool:hover, .issue-topic-link--line:hover { color: var(--color-fg); }
.issue-topic-link--card {
  position: absolute;
  inset-block-end: 2px;
  inset-inline-end: 4px;
  justify-content: center;
  min-width: var(--tap, 44px);
  min-height: var(--tap, 44px);
  z-index: 1;
}
</style>
