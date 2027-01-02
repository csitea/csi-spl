<template>
  <!-- spec 212 M3 (5.2, owner e0410b8d): only the cards carrying an active tag, from every
       readable topic, oldest first, each with its source topic; Clear filter / Escape restore the topic -->
  <section class="mtf" data-testid="msg-tag-filter" :aria-label="t('message_tags.filter_label')">
    <div class="mtf__bar" data-testid="msg-tag-filter-bar">
      <span class="mtf__label">{{ t('message_tags.filter_label') }}</span>
      <span v-for="tag in store.active" :key="tag" class="mtf__chip" data-testid="msg-tag-filter-chip" :data-tag="tag">
        #{{ tag }}
        <button type="button" class="mtf__x" data-testid="msg-tag-filter-remove" :aria-label="t('message_tags.remove_aria', { tag })" :title="t('message_tags.remove_aria', { tag })" @click="store.remove(tag)">×</button>
        <NuxtLink v-if="issueHrefOf(tag)" class="mtf__issue" data-testid="msg-tag-open-issue" :data-tag="tag" :to="issueHrefOf(tag)" :aria-label="openIssueName(tag)">{{ t('message_tags.open_issue') }}</NuxtLink>
      </span>
      <button
        type="button"
        class="mtf__clear"
        data-testid="msg-tag-filter-clear"
        :aria-label="t('message_tags.clear')"
        :title="t('message_tags.clear_hint')"
        @click="store.clear()"
      ><UiIcon name="filter-x" :size="14" /></button>
    </div>
    <p v-if="store.failed" class="mtf__note" role="alert" data-testid="msg-tag-filter-failed">{{ t('message_tags.failed') }}</p>
    <p v-else-if="store.loading && !store.rows.length" class="mtf__note" data-testid="msg-tag-filter-loading">{{ t('message_tags.loading') }}</p>
    <p v-else-if="!store.rows.length" class="mtf__note" data-testid="msg-tag-filter-empty">{{ t('message_tags.empty') }}</p>
    <ol class="mtf__rows" data-testid="msg-tag-filter-rows">
      <li v-for="m in store.rows" :key="m.msg_id" class="mtf__row" data-testid="msg-tag-filter-row" :data-msg-id="m.msg_id" :data-task-id="m.task_id">
        <NuxtLink class="mtf__source" data-testid="msg-tag-source" :to="sourceTo(m)" @click="store.clear()">{{ sourceText(m) }}</NuxtLink>
        <MessageCard :msg="m" msg-tag-chips />
      </li>
    </ol>
    <button v-if="store.next" type="button" class="mtf__more" data-testid="msg-tag-filter-more" :disabled="store.loading" @click="store.more()">{{ t('message_tags.more') }}</button>
  </section>
</template>

<script setup lang="ts">
import { useMessageTagsStore } from '~/stores/message-tags'
import { activeIssueLinker } from '~/utils/issue-link-hook.mjs'
import type { SpoolMessage } from '~/types/spool'

const { t } = useI18n({ useScope: 'global' })
const localePath = useLocalePath()
const store = useMessageTagsStore()

/** "Open issue" when the slug is one of this workspace's issue keys (the linker knows the prefix). */
function issueHrefOf(slug: string): string {
  return activeIssueLinker()?.inline(slug.toUpperCase()) || ''
}
/* R7 W4: each link names its issue ("Open issue SPL-12"), so two active issue tags read apart */
function openIssueName(slug: string): string {
  return t('message_tags.open_issue') + ' ' + slug.toUpperCase()
}
function sourceText(m: SpoolMessage): string {
  const where = m.channel ? '#' + m.channel : t('message_tags.dm')
  return t('message_tags.source', { where, title: m.topic_title || t('topic.title') })
}
/* the card in its topic: a channel topic in its channel (as the /tag/ pill), a DM's by its id */
function sourceTo(m: SpoolMessage) {
  const task = String(m.task_id || '')
  const hash = '#' + encodeURIComponent(String(m.msg_id || ''))
  return m.channel ? localePath({ path: '/channel/' + m.channel, query: { topic: task }, hash }) : localePath('/t/' + encodeURIComponent(task)) + hash
}

/* Escape leaves the filter, unless a field, a menu or a dialog has it. R7 W3: an open
   dialog, menu, picker or status card above the filter owns Escape even when focus is on
   the body or outside it; this listener may run before theirs, so ask the page. */
const ESC_OWNERS = '.point-menu, .kind-picker, .emoji-picker, .status-strip__card, [role="dialog"][aria-modal="true"], dialog[open]'
function onKey(e: KeyboardEvent) {
  if (e.key !== 'Escape' || e.defaultPrevented) return
  const el = e.target as HTMLElement | null
  if (el?.closest?.('input, textarea, select, [contenteditable="true"], [role="dialog"], [role="menu"]')) return
  if (document.querySelector(ESC_OWNERS)) return
  store.clear()
}
onMounted(() => window.addEventListener('keydown', onKey))
onUnmounted(() => window.removeEventListener('keydown', onKey))
</script>

<style scoped>
.mtf { display: flex; flex-direction: column; gap: 8px; min-width: 0; }
.mtf__bar {
  position: sticky;
  inset-block-start: 0;
  z-index: 2;
  display: flex;
  flex-wrap: wrap;
  align-items: center;
  gap: 6px;
  padding: 6px 8px;
  background: var(--color-surface);
  border-bottom: 1px solid var(--color-border);
}
.mtf__label { color: var(--color-muted); font-size: 0.75rem; }
.mtf__chip {
  display: inline-flex;
  flex-wrap: wrap;
  align-items: center;
  gap: 4px;
  max-width: 100%;
  min-width: 0;
  padding: 0 6px;
  border-radius: var(--radius-pill);
  background: var(--color-selected);
  font-size: 0.75rem;
  overflow-wrap: anywhere;
}
.mtf__x, .mtf__clear, .mtf__more {
  border: 0;
  background: transparent;
  color: inherit;
  font: inherit;
  cursor: pointer;
}
.mtf__x { min-width: 24px; min-height: 24px; }
/* SPL-10484: round filter-x icon button so it fits beside the chip at 390 px;
   ::after holds the 44 px phone touch target without stretching the bar */
.mtf__clear {
  position: relative;
  display: inline-flex;
  align-items: center;
  justify-content: center;
  flex: 0 0 auto;
  width: 24px;
  height: 24px;
  padding: 0;
  border: 1px solid var(--color-border);
  border-radius: 50%;
  color: var(--color-muted);
}
.mtf__clear:hover { color: var(--color-fg); border-color: var(--color-fg); background: var(--color-surface-hover); }
.mtf__more { padding: 2px 8px; border: 1px solid var(--color-border); border-radius: var(--radius-pill); font-size: 0.75rem; }
.mtf__issue { font-size: 0.75rem; }
.mtf :is(.mtf__x, .mtf__clear, .mtf__more, .mtf__issue, .mtf__source):focus-visible { outline: var(--focus-ring-w) solid var(--focus-ring); outline-offset: var(--focus-offset); }
.mtf__note { margin: 0; padding: 0 8px; color: var(--color-muted); }
.mtf__rows { list-style: none; margin: 0; padding: 0; display: flex; flex-direction: column; gap: 4px; }
.mtf__row { min-width: 0; }
.mtf__source { display: inline-block; margin-inline-start: 8px; color: var(--color-muted); font-size: 0.75rem; max-width: calc(100% - 8px); overflow: hidden; text-overflow: ellipsis; white-space: nowrap; }
@media (pointer: coarse), (max-width: 820px) {
  .mtf__clear::after {
    content: '';
    position: absolute;
    left: 50%;
    top: 50%;
    width: max(100%, var(--tap, 44px));
    height: max(100%, var(--tap, 44px));
    transform: translate(-50%, -50%);
  }
}
@media (pointer: coarse) {
  .mtf__x { min-width: 44px; min-height: 44px; }
}
</style>
