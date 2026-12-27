<!-- Spec 153 row B5b (A3, section 3.5): the topic page shows the issues
     linked to this topic as chips, each to /issues?issue=<KEY>. Read from
     B5a's GET /v1/view/issues?discussion=<task_id>. None linked: no chip and
     no row. The status code stays untranslated, as in the issues list; its
     hover text is issues.status_hint.<id>. Mounted lazily by the topic page,
     so the page's initial chunk does not grow.
     SPL-7853 (owner HUM-10, t1 8a5df2c8 msg 32558baa): "The issues bar should
     be collapsible. It just takes too much screen area." The row starts folded
     to one line, a button with aria-expanded; a click shows the chips, another
     folds them. The choice is kept on this device per signed-in person
     (utils/issue-chips-fold.mjs).
     SPL-9716 (owner HUM-10, t1 96cccb6b msg ef2cbff5): "A long discussion with
     having done issues , must not have an empty issues list in the issues
     slider - they all should be there ." The read asks for the archived issues
     too: their chips come last, each with the word "Archived". A failed read is
     tried again (utils/issue-chips-read.mjs).
     SPL-9725 (owner HUM-10, t1 96cccb6b msg 821eda01): "what I want to see is
     how many are work in progress out of the total, and then drill down into
     how many have been done. Or have been archived". The line is "<k> in
     progress of <n> issues"; opened, the chips stand in three groups, each
     with its heading and count: In progress, Not finished, Done (done, diss
     and every archived issue). An empty group is not drawn. -->
<template>
  <nav
    v-if="topic.open && chips.length"
    class="topic-issue-chips"
    data-test="topic-issue-chips"
    :aria-label="t('topic.issue_chips_label')"
  >
    <button
      type="button"
      class="topic-issue-chips__toggle"
      data-test="topic-issue-chips-toggle"
      :aria-expanded="open ? 'true' : 'false'"
      :aria-controls="open ? LIST_ID : undefined"
      @click="toggle"
    ><UiIcon :name="open ? 'chevron-down' : 'chevron-right'" :size="14" /><span>{{ t('topic.issue_chips_fold', { n: summary.n, wip: summary.wip }, summary.n) }}</span></button>
    <div v-if="open" :id="LIST_ID" class="topic-issue-chips__list">
      <div v-for="g in groups" :key="g.id" class="topic-issue-group" role="group" data-test="topic-issue-group" :data-group="g.id" :aria-labelledby="`${LIST_ID}-${g.id}`">
        <h3 :id="`${LIST_ID}-${g.id}`" class="topic-issue-group__head" data-test="topic-issue-group-head">{{ t(GROUP_LABEL[g.id]!) }} <span class="topic-issue-group__n">{{ g.chips.length }}</span></h3>
        <div class="topic-issue-group__chips">
          <NuxtLink
            v-for="c in g.chips"
            :key="c.key"
            class="topic-issue-chip"
            :class="{ 'is-archived': c.archived }"
            data-test="topic-issue-chip"
            :data-key="c.key"
            :to="c.href"
            :aria-label="t('topic.issue_chip_aria', { key: c.key, status: withArchived(c, c.status) })"
            :title="withArchived(c, t(statusHintKey(c.status)))"
          ><span class="topic-issue-chip__key">{{ c.key }}</span> <span class="topic-issue-chip__status">{{ c.status }}</span> <span v-if="c.archived" class="topic-issue-chip__archived" data-test="topic-issue-chip-archived">{{ t('issues.archived_badge') }}</span></NuxtLink>
        </div>
      </div>
    </div>
  </nav>
</template>

<script setup lang="ts">
import { useTopicStore } from '~/stores/topic'
import { useSessionStore } from '~/stores/session'
import { useSpoolApi } from '~/composables/useSpoolApi'
import { issueHref } from '~/utils/issue-key-links.mjs'
import { withSessionRetry } from '~/utils/live-follow.mjs'
import { createMockIssues } from '~/utils/issues.mjs'
import { chipGroups, chipsOf, chipsSummary, readChipsOpen, writeChipsOpen } from '~/utils/issue-chips-fold.mjs'
import { chipsReader } from '~/utils/issue-chips-read.mjs'

const props = defineProps<{ taskId: string }>()

const { t } = useI18n({ useScope: 'global' })
const localePath = useLocalePath()
const api = useSpoolApi()
const topic = useTopicStore()
const session = useSessionStore()
/* the mock hub's issues are bound by whoever reads them first (as pages/issues.vue):
   a deep link to /t/<id> reads them here before the issues page ever loads */
if (api.mock) api.bindIssuesMock((me: string) => createMockIssues({ me }))

type Chip = ReturnType<typeof chipsOf>[number]
const chips = ref<Chip[]>([])
/* "done, Archived": said in words, for the hover text and a screen reader too */
const withArchived = (c: Chip, s: string) => (c.archived ? `${s}, ${t('issues.archived_badge')}` : s)
const statusHintKey = (s: string) => `issues.status_hint.${s}`
const LIST_ID = 'topic-issue-chips-list'
const summary = computed(() => chipsSummary(chips.value))
const groups = computed(() => chipGroups(chips.value))
const GROUP_LABEL: Record<string, string> = { wip: 'roadmap.state.in_progress', unfinished: 'topic.issue_chips_unfinished', done: 'roadmap.state.done' }

/* who the choice belongs to, as the theme and locale preferences key it */
const who = computed(() => String(session.claims?.hum || session.claims?.email || 'in'))
const open = ref(false)
function toggle() {
  open.value = !open.value
  writeChipsOpen(who.value, open.value)
}
onMounted(() => { open.value = readChipsOpen(who.value) })
watch(who, (w) => { open.value = readChipsOpen(w) })

/* no limit = every linked issue in one answer, never a page (hub issues_page.go) */
const reader = chipsReader({
  read: (id) => withSessionRetry(api, () => api.listIssues({ filter: { discussion: id, includeArchived: true } })),
  show: (data) => { chips.value = chipsOf(data, (prefix, key) => issueHref(prefix, key, (p) => localePath(p))) },
})
const onWake = () => { if (document.visibilityState === 'visible') void reader.wake() }
onMounted(() => {
  window.addEventListener('online', onWake)
  document.addEventListener('visibilitychange', onWake)
})
onBeforeUnmount(() => {
  window.removeEventListener('online', onWake)
  document.removeEventListener('visibilitychange', onWake)
  reader.stop()
})

watch(() => props.taskId, (id) => { void reader.open(id) }, { immediate: true })
</script>

<style scoped>
.topic-issue-chips {
  /* the page's thread column is a flex column: sit above the thread */
  order: -1;
  flex: none;
  display: flex;
  flex-direction: column;
  gap: 6px;
  padding: 4px 12px;
  border-bottom: 1px solid var(--color-border);
}
.topic-issue-chips__toggle {
  display: inline-flex;
  align-items: center;
  align-self: flex-start;
  gap: 4px;
  min-height: 28px;
  padding: 2px 6px 2px 2px;
  border: 0;
  border-radius: var(--radius-pill);
  background: none;
  color: var(--color-muted);
  font: inherit;
  font-size: 0.8rem;
  cursor: pointer;
}
.topic-issue-chips__toggle:hover {
  color: var(--color-fg);
}
/* one line at any width and in any language: without room it ends in an ellipsis */
.topic-issue-chips__toggle {
  max-width: 100%;
  white-space: nowrap;
}
.topic-issue-chips__toggle > span {
  overflow: hidden;
  text-overflow: ellipsis;
}
.topic-issue-chips__list {
  display: flex;
  flex-direction: column;
  gap: 8px;
  padding-bottom: 2px;
}
.topic-issue-group__head {
  margin: 0 0 4px;
  font-size: 0.8rem;
  font-weight: 600;
}
.topic-issue-group__n {
  color: var(--color-muted);
  font-weight: 400;
}
.topic-issue-group__chips {
  display: flex;
  flex-wrap: wrap;
  gap: 6px;
}
.topic-issue-chip {
  display: inline-flex;
  align-items: center;
  gap: 4px;
  padding: 2px 8px;
  border: 1px solid var(--color-border);
  border-radius: var(--radius-pill);
  font-size: 0.8rem;
  white-space: nowrap;
}
.topic-issue-chip__status,
.topic-issue-chip__archived {
  color: var(--color-muted);
}
.topic-issue-chip.is-archived {
  border-style: dashed;
}
</style>

<!-- SPL-9147 (owner HUM-10, t1 2bee88ce msgs 607c60bd, 22210afa; t1 0d1b3830
     msg 67a3f197): "the x button for closing the topic's msg card pane should
     be on the upper row of the open / close issues ... but the open close
     issues should start 1,5 x the size of this control to the right on the
     same line with it". While this row is drawn and the pane's X is at the
     start (Mac style, the default), the X is drawn at this row's left end and
     the "<n> issues" toggle starts 1.5 x the X's width to its right. The X
     stays in the header's DOM (Tab order, aria-label, data-test unchanged),
     as the newest-last rule of TopicPane.vue does (SPL-7534). Unscoped: the X
     is TopicPane's; this file is lazy, so the rule loads with the row it
     needs. A phone (<= 820 px) hides the X (Back instead) and keeps its row. -->
<style>
@media (min-width: 821px) {
  .topic.live-pane[data-pane="topic"]:has(.topic-band > .topic-issue-chips) > header > .topic-close[data-close-side="start"] {
    position: absolute;
    inset-block-start: 7px;
    inset-inline-start: 14px;
    z-index: 5;
    background: var(--color-surface);
  }
  .topic.live-pane[data-pane="topic"]:has(.topic-band > .topic-issue-chips) > header > .topic-close[data-close-side="start"]:is(:hover, :focus-visible) {
    background: var(--color-surface-hover);
  }
  /* SPL-9364: this row is lazy, so the X leaves the title's line after the
     title was painted. An empty box of the X's size (.icon-btn) keeps its
     place there: the title has one left edge and width, row or no row. Newest
     last draws the X out of that line from the first frame: no box. */
  .topic.live-pane[data-pane="topic"]:not([data-order="newest-last"]):has(.topic-band > .topic-issue-chips):has(> header > .topic-close[data-close-side="start"]) > header::before {
    content: "";
    flex: none;
    width: 32px;
    height: 32px;
  }
  /* the X (32 px, .icon-btn) at the row's start, then 1.5 x 32 px of space: the toggle starts 2.5 x 32 px in */
  .topic.live-pane[data-pane="topic"]:has(> header > .topic-close[data-close-side="start"]) .topic-band > .topic-issue-chips.topic-issue-chips {
    padding-inline-start: calc(32px * 2.5);
  }
}
</style>
