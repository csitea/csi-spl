<!-- Spec 153 row B5b (A3, section 3.5): the topic page shows the issues
     linked to this topic as chips, each to /issues?issue=<KEY>. Read from
     B5a's GET /v1/view/issues?discussion=<task_id>. None linked: no chip and
     no row. The status code stays untranslated, as in the issues list; its
     hover text is issues.status_hint.<id>. Mounted lazily by the topic page,
     so the page's initial chunk does not grow.
     SPL-7853 (owner HUM-10, t1 8a5df2c8 msg 32558baa): "The issues bar should
     be collapsible. It just takes too much screen area." The row starts folded
     to one line, "<n> issues (<k> open)", a button with aria-expanded; a click
     shows the chips, another folds them. The choice is kept on this device per
     signed-in person (utils/issue-chips-fold.mjs). Which issues and their
     order do not change. -->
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
    ><UiIcon :name="open ? 'chevron-down' : 'chevron-right'" :size="14" /><span>{{ t('topic.issue_chips_fold', { n: summary.n, open: summary.open }, summary.n) }}</span></button>
    <div v-if="open" :id="LIST_ID" class="topic-issue-chips__list">
      <NuxtLink
        v-for="c in chips"
        :key="c.key"
        class="topic-issue-chip"
        data-test="topic-issue-chip"
        :data-key="c.key"
        :to="c.href"
        :aria-label="t('topic.issue_chip_aria', { key: c.key, status: c.status })"
        :title="t(statusHintKey(c.status))"
      ><span class="topic-issue-chip__key">{{ c.key }}</span> <span class="topic-issue-chip__status">{{ c.status }}</span></NuxtLink>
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
import { chipsSummary, readChipsOpen, writeChipsOpen } from '~/utils/issue-chips-fold.mjs'

const props = defineProps<{ taskId: string }>()

const { t } = useI18n({ useScope: 'global' })
const localePath = useLocalePath()
const api = useSpoolApi()
const topic = useTopicStore()
const session = useSessionStore()
/* the mock hub's issues are bound by whoever reads them first (as pages/issues.vue):
   a deep link to /t/<id> reads them here before the issues page ever loads */
if (api.mock) api.bindIssuesMock((me: string) => createMockIssues({ me }))

type Chip = { key: string, status: string, href: string }
const chips = ref<Chip[]>([])
const statusHintKey = (s: string) => `issues.status_hint.${s}`
const LIST_ID = 'topic-issue-chips-list'
const summary = computed(() => chipsSummary(chips.value))

/* who the choice belongs to, as the theme and locale preferences key it */
const who = computed(() => String(session.claims?.hum || session.claims?.email || 'in'))
const open = ref(false)
function toggle() {
  open.value = !open.value
  writeChipsOpen(who.value, open.value)
}
onMounted(() => { open.value = readChipsOpen(who.value) })
watch(who, (w) => { open.value = readChipsOpen(w) })

let seq = 0
async function load(id: string) {
  const mine = ++seq
  chips.value = []
  if (!id) return
  try {
    const data = await withSessionRetry(api, () => api.listIssues({ filter: { discussion: id } }))
    if (mine !== seq) return
    const prefix = data?.prefix || ''
    chips.value = (data?.issues || [])
      .map((i) => ({ key: String(i.key || ''), status: String(i.status || ''), href: issueHref(prefix, i.key, (p) => localePath(p)) }))
      .filter((c) => c.href)
  } catch {
    /* a refused or failed read shows no chip: the thread is still the page */
  }
}

watch(() => props.taskId, (id) => { void load(id) }, { immediate: true })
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
.topic-issue-chips__list {
  display: flex;
  flex-wrap: wrap;
  gap: 6px;
  padding-bottom: 2px;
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
.topic-issue-chip__status {
  color: var(--color-muted);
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
  .topic.live-pane[data-pane="topic"]:has(> .topic-issue-chips) > header > .topic-close[data-close-side="start"] {
    position: absolute;
    inset-block-start: 4px;
    inset-inline-start: 12px;
    z-index: 5;
    background: var(--color-surface);
  }
  .topic.live-pane[data-pane="topic"]:has(> .topic-issue-chips) > header > .topic-close[data-close-side="start"]:is(:hover, :focus-visible) {
    background: var(--color-surface-hover);
  }
  /* SPL-9364: this row is lazy, so the X leaves the title's line after the
     title was painted. An empty box of the X's size (.icon-btn) keeps its
     place there: the title has one left edge and width, row or no row. Newest
     last draws the X out of that line from the first frame: no box. */
  .topic.live-pane[data-pane="topic"]:not([data-order="newest-last"]):has(> .topic-issue-chips):has(> header > .topic-close[data-close-side="start"]) > header::before {
    content: "";
    flex: none;
    width: 32px;
    height: 32px;
  }
  /* the X (32 px, .icon-btn) at 12 px, then 1.5 x 32 px of space: the toggle starts 12 + 2.5 x 32 px in */
  .topic.live-pane[data-pane="topic"]:has(> header > .topic-close[data-close-side="start"]) > .topic-issue-chips {
    padding-inline-start: calc(12px + 32px * 2.5);
  }
  .topic.live-pane[data-pane="topic"]:has(> header > .topic-close[data-close-side="start"]) > .topic-issue-chips > .topic-issue-chips__toggle {
    min-height: 32px;
  }
  /* newest last: the X now sits on this row, so the replies need no band of their own for it */
  .topic.live-pane[data-pane="topic"][data-order="newest-last"]:has(> .topic-issue-chips):has(> header > .topic-close[data-close-side="start"]) > .feed-body {
    padding-block-start: 0;
  }
}
</style>
