<!-- SPL-7662 (owner HUM-10, t1 8c4ce6ab, msgs 2bae893f, 702d6801, b101d58e;
     evolved from spec 153 B5b / SPL-7357): the topic header's linked issues as
     two compact accordion controls in .topic-head__row2 right after the
     priority chooser — OK icon + count for closed issues (done / diss) and
     not-OK icon + count for open issues. Exactly one not-done issue also shows
     as a direct link chip between the OK and not-OK icons. Zero-count groups
     are hidden; a topic with no linked issue renders nothing. Clicking a group
     toggles its scrollable accordion under row 2 (key, title, status, each a
     link to /issues?issue=<KEY>); only one group opens at a time; Escape
     closes it. Lazy-mounted and in ON_DEMAND_COMPONENTS so 0 B land on the
     first screen. -->
<template>
  <nav
    v-if="shown"
    ref="navEl"
    class="topic-issue-groups"
    data-test="topic-issue-chips"
    :aria-label="t('topic.issue_chips_label')"
  >
    <button
      v-if="groups.done.length"
      ref="doneBtn"
      type="button"
      class="topic-issue-btn topic-issue-btn--done"
      :class="{ 'is-open': openGroup === 'done' }"
      data-test="topic-issue-group-done"
      :aria-expanded="openGroup === 'done' ? 'true' : 'false'"
      :aria-controls="openGroup === 'done' ? panelId : undefined"
      :aria-label="t('topic.issue_groups.done_label', { n: groups.done.length })"
      :title="t('topic.issue_groups.done_hint', { n: groups.done.length })"
      @click="toggle('done')"
      @keydown.escape.stop="close(true)"
    >
      <UiIcon name="kind-result" :size="12" />
      <span class="topic-issue-btn__count">{{ groups.done.length }}</span>
    </button>
    <NuxtLink
      v-if="groups.singleNotDone"
      class="topic-issue-chip"
      data-test="topic-issue-chip"
      :data-key="groups.singleNotDone.key"
      :to="groups.singleNotDone.href"
      :aria-label="t('topic.issue_chip_aria', { key: groups.singleNotDone.key, status: groups.singleNotDone.status })"
      :title="t(statusHintKey(groups.singleNotDone.status))"
    ><span class="topic-issue-chip__key">{{ groups.singleNotDone.key }}</span> <span class="topic-issue-chip__status">{{ groups.singleNotDone.status }}</span></NuxtLink>
    <button
      v-if="groups.notDone.length"
      ref="notDoneBtn"
      type="button"
      class="topic-issue-btn topic-issue-btn--not-done"
      :class="{ 'is-open': openGroup === 'not_done' }"
      data-test="topic-issue-group-not-done"
      :aria-expanded="openGroup === 'not_done' ? 'true' : 'false'"
      :aria-controls="openGroup === 'not_done' ? panelId : undefined"
      :aria-label="t('topic.issue_groups.not_done_label', { n: groups.notDone.length })"
      :title="t('topic.issue_groups.not_done_hint', { n: groups.notDone.length })"
      @click="toggle('not_done')"
      @keydown.escape.stop="close(true)"
    >
      <UiIcon name="kind-reject" :size="12" />
      <span class="topic-issue-btn__count">{{ groups.notDone.length }}</span>
    </button>
  </nav>
  <div
    v-if="shown && openGroup && activeItems.length"
    :id="panelId"
    ref="panelEl"
    class="topic-issue-panel"
    data-test="topic-issue-panel"
    :data-group="openGroup"
    role="region"
    :aria-label="panelLabel"
    @keydown.escape.stop="close(true)"
  >
    <ul class="topic-issue-panel__list">
      <li v-for="c in activeItems" :key="c.key" class="topic-issue-panel__row">
        <NuxtLink
          class="topic-issue-panel__link"
          data-test="topic-issue-panel-item"
          :data-key="c.key"
          :to="c.href"
          :aria-label="t('topic.issue_chip_aria', { key: c.key, status: c.status })"
          :title="t(statusHintKey(c.status))"
        >
          <span class="topic-issue-panel__key">{{ c.key }}</span>
          <span class="topic-issue-panel__title">{{ c.title }}</span>
          <span class="topic-issue-panel__status">{{ c.status }}</span>
        </NuxtLink>
      </li>
    </ul>
  </div>
</template>

<script setup lang="ts">
import { useSpoolApi } from '~/composables/useSpoolApi'
import { issueHref } from '~/utils/issue-key-links.mjs'
import { withSessionRetry } from '~/utils/live-follow.mjs'
import { groupTopicIssues, type TopicLinkedIssue } from '~/utils/topic-issues'

type GroupKind = 'done' | 'not_done'

const props = defineProps<{ taskId: string }>()

const { t, te } = useI18n({ useScope: 'global' })
const localePath = useLocalePath()
const api = useSpoolApi()
const panelId = `topic-issues-${useId()}`

/* Second-catalogue gate (i18n-first-screen.mjs ON_DEMAND_COMPONENTS): render
   only once this component's own keys have merged, keeping 0 B in core. */
const ready = computed(() => te('topic.issue_groups.done_label'))

/* Mock hub issues bind lazily on first mock read so live builds drop issues.mjs. */
let mockBound: Promise<void> | null = null
const ensureMock = () => (mockBound ||= api.mock
  ? import('~/utils/issues.mjs').then((m) => api.bindIssuesMock((me: string) => m.createMockIssues({ me })))
  : Promise.resolve())

const items = ref<TopicLinkedIssue[]>([])
const openGroup = ref<GroupKind | null>(null)
const navEl = ref<HTMLElement | null>(null)
const panelEl = ref<HTMLElement | null>(null)
const doneBtn = ref<HTMLButtonElement | null>(null)
const notDoneBtn = ref<HTMLButtonElement | null>(null)

const statusHintKey = (s: string) => `issues.status_hint.${s}`
const groups = computed(() => groupTopicIssues(items.value))
const shown = computed(() => ready.value && groups.value.total > 0)
const activeItems = computed(() => (openGroup.value === 'done' ? groups.value.done : openGroup.value === 'not_done' ? groups.value.notDone : []))
const panelLabel = computed(() => (openGroup.value === 'done'
  ? t('topic.issue_groups.done_label', { n: groups.value.done.length })
  : t('topic.issue_groups.not_done_label', { n: groups.value.notDone.length })))

function toggle(kind: GroupKind) {
  openGroup.value = openGroup.value === kind ? null : kind
}

function close(refocus = false) {
  const prev = openGroup.value
  if (!prev) return
  openGroup.value = null
  if (!refocus) return
  nextTick(() => {
    const btn = prev === 'done' ? doneBtn.value : notDoneBtn.value
    btn?.focus()
  })
}

let escCtl: AbortController | null = null
function stopEscListener() {
  escCtl?.abort()
  escCtl = null
}

watch(openGroup, (next) => {
  stopEscListener()
  if (!next || !import.meta.client) return
  escCtl = new AbortController()
  window.addEventListener('keydown', (e) => {
    if (e.key !== 'Escape' || e.defaultPrevented) return
    const active = document.activeElement
    const inside = Boolean(active && (navEl.value?.contains(active) || panelEl.value?.contains(active)))
    e.stopPropagation()
    close(inside)
  }, { signal: escCtl.signal })
})
onUnmounted(stopEscListener)

let seq = 0
async function load(id: string) {
  const mine = ++seq
  items.value = []
  openGroup.value = null
  if (!id) return
  try {
    await ensureMock()
    const data = await withSessionRetry(api, () => api.listIssues({ filter: { discussion: id } }))
    if (mine !== seq) return
    const prefix = data?.prefix || ''
    items.value = (data?.issues || [])
      .map((i) => ({
        key: String(i.key || ''),
        title: String(i.title || ''),
        status: String(i.status || ''),
        href: issueHref(prefix, i.key, (p) => localePath(p)),
      }))
      .filter((c) => c.href)
  } catch {
    /* a refused or failed read shows no control: the thread is still the page */
  }
}

watch(() => props.taskId, (id) => { void load(id) }, { immediate: true })
</script>

<style scoped>
/* Sits in .topic-head__row2 right after .prio-slot (order 1). The row's
   column-gap (8px desktop / 10px phone) plus --spacing-sm (~9px at default
   18px root) gives ~17-19 px (~5 mm) separation from the priority control. */
.topic-issue-groups {
  order: 1;
  display: inline-flex;
  flex-wrap: wrap;
  align-items: center;
  gap: var(--spacing-xs);
  margin-inline-start: var(--spacing-sm);
  min-width: 0;
  max-width: 100%;
}
.topic-issue-btn {
  position: relative;
  box-sizing: border-box;
  display: inline-flex;
  align-items: center;
  gap: 3px;
  height: 18px;
  padding: 0 6px;
  border: 1px solid var(--color-border);
  border-radius: var(--radius-pill);
  background: var(--color-bg);
  color: var(--color-fg);
  font-family: inherit;
  font-size: 0.75rem;
  font-weight: 600;
  line-height: 1;
  cursor: pointer;
  white-space: nowrap;
}
.topic-issue-btn--done {
  color: var(--color-ok);
  border-color: color-mix(in srgb, var(--color-ok) 45%, var(--color-border));
}
.topic-issue-btn--not-done {
  color: var(--color-danger);
  border-color: color-mix(in srgb, var(--color-danger) 45%, var(--color-border));
}
.topic-issue-btn:hover,
.topic-issue-btn.is-open {
  background: var(--color-surface-hover);
  border-color: currentColor;
}
.topic-issue-chip {
  position: relative;
  box-sizing: border-box;
  display: inline-flex;
  align-items: center;
  gap: 4px;
  height: 18px;
  padding: 0 7px;
  border: 1px solid var(--color-border);
  border-radius: var(--radius-pill);
  background: var(--color-bg);
  color: var(--color-fg);
  font-size: 0.75rem;
  line-height: 1;
  text-decoration: none;
  white-space: nowrap;
}
.topic-issue-chip:hover {
  background: var(--color-surface-hover);
  text-decoration: underline;
}
.topic-issue-chip__key {
  font-weight: 600;
}
.topic-issue-chip__status {
  color: var(--color-muted);
}
.topic-issue-panel {
  order: 11;
  flex: 0 0 100%;
  min-width: 0;
  margin-top: var(--spacing-xs);
  border: 1px solid var(--color-border);
  border-radius: var(--radius-sm);
  background: var(--color-bg-2);
  max-height: min(14rem, 35vh);
  overflow-y: auto;
}
.topic-issue-panel__list {
  margin: 0;
  padding: 4px 0;
  list-style: none;
}
.topic-issue-panel__row + .topic-issue-panel__row {
  border-top: 1px solid var(--color-border);
}
.topic-issue-panel__link {
  display: flex;
  align-items: baseline;
  gap: 8px;
  padding: 5px 10px;
  color: var(--color-fg);
  font-size: 0.8125rem;
  line-height: 1.3;
  text-decoration: none;
  min-width: 0;
}
.topic-issue-panel__link:hover {
  background: var(--color-surface-hover);
}
.topic-issue-panel__key {
  flex-shrink: 0;
  font-family: var(--font-mono);
  font-size: 0.75rem;
  font-weight: 600;
  color: var(--color-accent);
}
.topic-issue-panel__title {
  flex: 1 1 auto;
  min-width: 0;
  overflow: hidden;
  text-overflow: ellipsis;
  white-space: nowrap;
}
.topic-issue-panel__status {
  flex-shrink: 0;
  font-size: 0.75rem;
  color: var(--color-muted);
}
:is(.topic-issue-btn, .topic-issue-chip, .topic-issue-panel__link):focus-visible {
  outline: var(--focus-ring-w) solid var(--focus-ring);
  outline-offset: 1px;
}
@media (max-width: 820px) {
  .topic-issue-btn,
  .topic-issue-chip {
    height: 32px;
    min-height: 32px;
    padding: 0 8px;
    font-size: 0.8125rem;
  }
  /* Full 44 px vertical tap area without colliding horizontally with sibling pills */
  .topic-issue-btn::before,
  .topic-issue-chip::before {
    content: '';
    position: absolute;
    left: 0;
    right: 0;
    top: 50%;
    height: max(100%, var(--tap, 44px));
    transform: translateY(-50%);
  }
  .topic-issue-panel {
    max-height: min(12rem, 30vh);
  }
  .topic-issue-panel__link {
    min-height: var(--tap);
    align-items: center;
  }
}
</style>
