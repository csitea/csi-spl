<!-- Spec 150 row B7 / SPL-7386 (owner HUM-10, 2026-12-06: "The prio must be a
     Dropbox", "There should be only one row. On the first row, there should be
     the plus tag button, then it should be the prio label; and the prio dropbox
     control, and then, on the rightmost part, the how many rows per view
     control"): the open topic's priority as a native <select> dropdown (1..5,
     default 3). A change saves at once; a failed save puts the old value back
     and says why. The value comes from the client (topicPriorityOf: the pane's
     own topic read, a set, a `topic_priority` frame), so the chooser does no
     read of its own.
     A saved pick flashes "✓ N" right of the dropdown for under 1 s (in the
     label's place if it would touch another control or leave the window);
     screen readers hear the whole sentence. A failed save keeps its line. -->
<template>
  <div ref="rootEl" class="topic-prio" :class="{ 'topic-prio--ok-at-label': okAtLabel }" data-testid="topic-priority" :data-priority="value" :title="t('topic.priority.hint')">
    <label :id="labelId" :for="selectId" class="topic-prio__label">{{ t('topic.priority.short') }}</label>
    <select
      :id="selectId"
      ref="selectEl"
      class="topic-prio__select"
      data-testid="topic-priority-select"
      :value="value"
      :disabled="saving"
      :aria-labelledby="labelId"
      @change="onChange"
    >
      <option
        v-for="n in LEVELS"
        :key="n"
        :value="n"
        :data-testid="`topic-priority-${n}`"
      >{{ n }}</option>
    </select>
    <span v-if="okShown" :key="okAtLabel ? 'at-label' : 'right'" ref="okEl" class="topic-prio__ok" :class="{ 'topic-prio__ok--at-label': okAtLabel }" aria-hidden="true" data-testid="topic-priority-ok">{{ okValue }}</span>
    <span class="topic-prio__note" :class="{ 'topic-prio__note--err': failed, 'sr-only': !failed }" role="status" data-testid="topic-priority-note">{{ note }}</span>
  </div>
</template>

<script setup lang="ts">
import { TOPIC_PRIORITY_DEFAULT, topicPriority } from '~/utils/topic-list-order.mjs'
import { useSpoolApi } from '~/composables/useSpoolApi'
import { useLive } from '~/composables/useLive'

const LEVELS = [1, 2, 3, 4, 5]

const props = defineProps<{ taskId: string }>()
const { t } = useI18n({ useScope: 'global' })
const api = useSpoolApi()
const name = `topic-prio-${useId()}`
const labelId = `${name}-label`
const selectId = `${name}-select`
const value = ref<number>(TOPIC_PRIORITY_DEFAULT)
const saving = ref(false)
const failed = ref(false)
const note = ref('')
/* the visible "✓ N": shown on a saved pick, gone under 1 s (CSS fades it) */
const meets = (a: DOMRect, b: DOMRect) => a.left < b.right && b.left < a.right && a.top < b.bottom && b.top < a.bottom
/* right of the select, unless it would meet another control of the row (the
   chooser's slot's siblings) or leave the window: then over the label */
function okCollides(): boolean {
  const ok = okEl.value?.getBoundingClientRect()
  const slot = rootEl.value?.parentElement
  if (!ok || !slot?.parentElement) return false
  if (ok.left < 0 || ok.right > document.documentElement.clientWidth) return true
  /* SPL-9331: +T sits right of the priority, inside a holder with no box of its own (.tags-slot, display: contents) */
  return [...slot.parentElement.querySelectorAll(':scope > *, :scope > .tags-slot > *')].some((el) => el !== slot && meets(ok, el.getBoundingClientRect()))
}
const OK_MS = 800
const okShown = ref(false)
const okValue = ref(0)
const okAtLabel = ref(false)
const rootEl = ref<HTMLElement | null>(null)
const selectEl = ref<HTMLSelectElement | null>(null)
const okEl = ref<HTMLElement | null>(null)
let okTimer: ReturnType<typeof setTimeout> | undefined
function flashOk(n: number) {
  clearTimeout(okTimer)
  okValue.value = n
  okShown.value = false
  nextTick(() => {
    okAtLabel.value = false
    okShown.value = true
    /* measured before the frame is painted: the check never shows over another control */
    nextTick(() => { okAtLabel.value = okCollides() })
    okTimer = setTimeout(() => { okShown.value = false; okAtLabel.value = false }, OK_MS)
  })
}
onUnmounted(() => clearTimeout(okTimer))

watch(() => props.taskId, (id) => {
  value.value = topicPriority(api.topicPriorityOf(id))
  note.value = ''
  failed.value = false
  okShown.value = false
}, { immediate: true })

/* the pane's read, this tab's set, another tab's frame */
const offNoted = api.onTopicPriority((id, p) => {
  if (id === props.taskId && !saving.value) value.value = p
})
onUnmounted(offNoted)
if (import.meta.client && !api.mock) {
  const offFrame = useLive().onTopic((f) => {
    if (f.type === 'topic_priority') api.noteTopicPriority(String(f.task_id || ''), f.priority)
  })
  onUnmounted(offFrame)
}

function onChange(e: Event) {
  const n = Number((e.target as HTMLSelectElement).value)
  void choose(n)
}

async function choose(n: number) {
  const old = value.value
  if (n === old || saving.value) return
  value.value = n
  saving.value = true
  try {
    await api.setTopicPriority(props.taskId, n)
    failed.value = false
    note.value = t('topic.priority.saved', { n })
    flashOk(n)
  } catch (e) {
    value.value = old
    if (selectEl.value) selectEl.value.value = String(old)
    failed.value = true
    okShown.value = false
    note.value = t('topic.priority.failed', { token: String((e as { token?: string })?.token || (e as { status?: number })?.status || '') })
  } finally {
    saving.value = false
  }
}
</script>

<style scoped>
/* SPL-7386: compact prio dropdown on row 2, 18 px on desktop and 32 px on a
   phone (drawn; a 44 px target, SPL-7412) to align with CardClipControl and
   keep row 2 one line on 320+ px */
.topic-prio {
  position: relative;
  display: flex;
  align-items: center;
  gap: 4px 6px;
  min-width: 0;
  font-size: 0.75rem;
  line-height: 1;
  color: var(--color-muted);
}
.topic-prio:has(> .topic-prio__note--err) { flex-wrap: wrap; }
.topic-prio__label { flex-shrink: 0; white-space: nowrap; }
.topic-prio__select {
  box-sizing: border-box;
  height: 18px;
  min-width: 2.5rem;
  padding: 0 4px;
  border: 1px solid var(--color-border);
  border-radius: var(--radius-sm);
  background: var(--color-bg);
  color: var(--color-fg);
  font-family: inherit;
  font-size: 0.75rem;
  font-weight: 600;
  line-height: 1;
  cursor: pointer;
}
.topic-prio__select:focus-visible {
  outline: var(--focus-ring-w) solid var(--focus-ring);
  outline-offset: 1px;
}
.topic-prio__select:disabled { cursor: progress; opacity: 0.6; }
/* right of the dropdown, out of the flow: no row height, nothing jumps */
.topic-prio__ok {
  position: absolute;
  inset-inline-start: 100%;
  margin-inline-start: 6px;
  font-weight: 600;
  white-space: nowrap;
  color: var(--color-ok);
  animation: topic-prio-ok 750ms ease-in forwards;
}
.topic-prio__ok--at-label {
  inset-inline-start: 0;
  margin-inline-start: 0;
}
.topic-prio--ok-at-label .topic-prio__label { visibility: hidden; }
.topic-prio__ok::before { content: '\2713\00a0'; }
@keyframes topic-prio-ok {
  0%, 55% { opacity: 1; }
  100% { opacity: 0; }
}
@media (prefers-reduced-motion: reduce) {
  .topic-prio__ok { animation: none; }
}
.topic-prio__note--err { flex-basis: 100%; color: var(--color-danger); }
/* phone: drawn 32 px tall matching CardClipControl, 1rem font prevents iOS
   zoom. SPL-7412: the tap target is 44 px (--tap) like CardClipControl's:
   transparent top and bottom borders take the box to 44 px and stay
   undrawn, the 1 px edge is an inset shadow on the padding box, and the
   vertical radius grows by the border so the drawn corners stay 8 px */
@media (max-width: 820px) {
  /* SPL-9683 (owner msg 977b4350): the dropdown 2 mm after the label */
  .topic-prio { column-gap: 2mm; font-size: 0.8125rem; }
  .topic-prio__select {
    --topic-prio-pad-y: calc((var(--tap) - 32px) / 2);
    height: var(--tap);
    min-width: 2.75rem;
    padding: 0 7px;
    border-width: var(--topic-prio-pad-y) 0;
    border-color: transparent;
    border-radius: var(--radius-sm) / calc(var(--radius-sm) + var(--topic-prio-pad-y));
    background-clip: padding-box;
    box-shadow: inset 0 0 0 1px var(--color-border);
    font-size: 1rem;
  }
  .topic-prio__select:focus-visible { outline-offset: calc(1px - var(--topic-prio-pad-y)); }
}
</style>
