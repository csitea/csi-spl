<!-- Spec 182 row L3 (SPL-6034; HUM-10, t1 f08c0c58 msg 19acb8f9): behind a
     topic card's Discussion loops… entry. It lists the topic's loops (first
     line of the prompt, the checked triggers, on / paused / held until hh:mm
     by the cap, the author) with Edit, Pause / Resume and Delete per row, and
     Add loop. Add and Edit share one form: the prompt and the twelve trigger
     radios of section 1.2 (v0.4 less Q11 C's "before each human reply"), with each box's own field next to it:
     n for "each n minutes" and "no reply for n minutes", the word or phrase
     for "a post that contains", a time and a zone (the browser's to start)
     for "every day at". At least one box must be checked, and a field is
     required exactly when its box is (utils/topic-loops.mjs loopFormError). The routes are those of
     section 7.1.2; the hub re-checks the archive policy on every write, and
     `may_edit` from the list read locks the buttons. A `topic_loops` frame
     (another tab or member) replaces the list. Loaded lazily
     (LazyTopicLoopsDialog): needed only after the entry is picked.
     Spec 182 v0.11 (HUM-10, t1 6e8c1cdb): one trigger per loop, a radio
     group (msg febf1db4, SPL-6582); the trigger with its parameter is the
     loop's title, set the moment a radio is picked and shown on the list row
     above the prompt's first line (msgs 543a5bde, 9e3161d9, a04bba37,
     SPL-6580 / SPL-6581). A loop stored with several triggers names them on
     its row; its form opens on the first and says a save keeps only one.
     Section 13 (HUM-10, t1 4d943c08, SPL-9876): under the list, Add loop is
     an icon button (a loop with a plus), and right of it Export loops and
     Import loops (LoopsFileButtons, LoopsImportPreview, loops-yaml.mjs). -->
<template>
  <!-- v0.11 changes 4 and 5 (msgs e68509d5, ac0a7377): dragged by its header, 70% wide, 10% from the top -->
  <UiDialog :open="open && ready" :title="t('feed.topic_loops.title')" size="wide" draggable @update:open="emit('update:open', $event)">
    <div class="topic-loops" data-testid="topic-loops">
      <p v-if="error" class="topic-loops__error" role="alert" data-testid="topic-loops-error">{{ t(error, errorParams) }}</p>
      <form v-if="form" class="topic-loops__form" data-testid="topic-loops-form" @submit.prevent="save">
        <h3 v-if="formTitle" class="topic-loops__title" data-testid="topic-loops-form-title">{{ formTitle }}</h3>
        <!-- v0.11 change 11 (msgs 534340d9, ca849d36, SPL-6592): two columns on a desktop, the prompt left, Run it right -->
        <div class="topic-loops__cols" data-testid="topic-loops-cols">
        <!-- spec 182 v0.19 (SPL-8580, msg e7f786fc): Preview flips the box to the formatted prompt and back;
             maximize reads the whole prompt as a doc. The textarea stays the editor, 8000 characters -->
        <div class="topic-loops__field">
          <div class="topic-loops__field-head">
            <label :for="promptId">{{ t('feed.topic_loops.prompt') }}</label>
            <button
              type="button"
              class="btn ghost topic-loops__preview-btn"
              :aria-pressed="preview ? 'true' : 'false'"
              data-testid="topic-loops-prompt-preview"
              @click="preview = !preview"
            >{{ t(preview ? 'prompt_md.write' : 'prompt_md.preview') }}</button>
            <PromptMarkdown :text="form.prompt" :title="formTitle" :view="false" testid="topic-loops-form-prompt" />
          </div>
          <PromptMarkdown
            v-if="preview"
            class="topic-loops__preview"
            :text="form.prompt"
            :button="false"
            testid="topic-loops-form-prompt-view"
          />
          <textarea
            v-else
            :id="promptId"
            v-model="form.prompt"
            data-autofocus
            rows="5"
            :maxlength="LOOP_PROMPT_MAX"
            :placeholder="t('feed.topic_loops.prompt_placeholder')"
            :disabled="busy"
            data-testid="topic-loops-prompt"
          />
        </div>
        <fieldset class="topic-loops__triggers" :disabled="busy">
          <legend>{{ t('feed.topic_loops.triggers') }}</legend>
          <p v-if="form.others.length" class="topic-loops__note" data-testid="topic-loops-multi-note">{{ t('feed.topic_loops.multi_note', { triggers: othersText }) }}</p>
          <!-- spec 182 v0.13 (HUM-10, t1 1b5f403a msg b577ea7c, SPL-6764): the triggers are one group of
               buttons, about twice the row's icon-btn; still one pick (role=radio), the arrows move it -->
          <div class="topic-loops__trigger-group" role="radiogroup" :aria-label="t('feed.topic_loops.triggers')" data-testid="topic-loops-trigger-group">
          <div v-for="k in LOOP_TRIGGERS" :key="k" class="topic-loops__trigger" :class="{ 'topic-loops__trigger--wide': k === LOOP_DAILY }">
            <button
              type="button"
              role="radio"
              class="topic-loops__trigger-btn"
              :aria-checked="form.trigger === k ? 'true' : 'false'"
              :tabindex="triggerTabStop === k ? 0 : -1"
              :value="k"
              :data-testid="'topic-loops-trigger-' + k"
              @click="pickTrigger(k)"
              @keydown="onTriggerKey($event, k)"
            >{{ t('feed.topic_loops.trigger.' + k) }}</button>
            <input
              v-if="k === LOOP_EVERY_N || k === LOOP_IDLE"
              v-model.number="form[k === LOOP_IDLE ? 'idle' : 'interval']"
              class="topic-loops__interval"
              type="number"
              :min="LOOP_INTERVAL_MIN"
              :max="LOOP_INTERVAL_MAX"
              :disabled="form.trigger !== k"
              :aria-label="t('feed.topic_loops.interval', { min: LOOP_INTERVAL_MIN, max: LOOP_INTERVAL_MAX })"
              :data-testid="k === LOOP_IDLE ? 'topic-loops-idle' : 'topic-loops-interval'"
            >
            <input
              v-if="k === LOOP_KEYWORD"
              v-model="form.keyword"
              class="topic-loops__keyword"
              type="text"
              :maxlength="LOOP_KEYWORD_MAX"
              :disabled="form.trigger !== k"
              :aria-label="t('feed.topic_loops.keyword')"
              :placeholder="t('feed.topic_loops.keyword')"
              data-testid="topic-loops-keyword"
            >
            <template v-if="k === LOOP_DAILY">
              <!-- SPL-6589: a 24-hour HH:MM field, never the locale's AM/PM; loopFormError checks it -->
              <input
                v-model.trim="form.dailyAt"
                class="topic-loops__time"
                type="text"
                inputmode="numeric"
                maxlength="5"
                pattern="([01][0-9]|2[0-3]):[0-5][0-9]"
                placeholder="HH:MM"
                :disabled="form.trigger !== k"
                :aria-label="t('feed.topic_loops.daily_time')"
                data-testid="topic-loops-daily-at"
              >
              <input
                v-model="form.dailyTz"
                class="topic-loops__zone"
                type="text"
                list="topic-loops-zones"
                :disabled="form.trigger !== k"
                :aria-label="t('feed.topic_loops.daily_tz')"
                :title="t('feed.topic_loops.daily_tz')"
                data-testid="topic-loops-daily-tz"
              >
              <datalist id="topic-loops-zones">
                <option v-for="z in zones" :key="z" :value="z" />
              </datalist>
            </template>
          </div>
          </div>
          <small v-if="form.trigger === 'after_agent_reply'" class="topic-loops__note" data-testid="topic-loops-self-fire-note">{{ t('feed.topic_loops.self_fire_note') }}</small>
        </fieldset>
        <!-- spec 182 v0.12 (HUM-10, t1 0cf1d4cf msg 122b69a5, SPL-6744): a time trigger may be limited to
             working days and a 24-hour HH:MM window in the loop's zone; off on a new loop -->
        <!-- v0.14 (SPL-6909): its own fieldset after Run it, so on a desktop it sits in the free space under
             the prompt and the whole form fits the screen; one column keeps it under the triggers -->
        <!-- spec 182 v0.18 (SPL-7654): Silent toggle next to workdays, available on any trigger -->
        <div class="topic-loops__opts">
        <label class="topic-loops__silent">
          <input v-model="form.silent" type="checkbox" :disabled="busy" data-testid="topic-loops-silent">
          <span>{{ t('feed.loop_silent.silent') }}</span>
        </label>
        <fieldset v-if="LOOP_TIMED.includes(form.trigger)" class="topic-loops__window" :disabled="busy" data-testid="topic-loops-window">
          <label>
            <input v-model="form.workdays" type="checkbox" data-testid="topic-loops-workdays">
            <span>{{ t('feed.topic_loops.workdays') }}</span>
          </label>
          <div class="topic-loops__trigger">
            <label>
              <input v-model="form.windowOn" type="checkbox" data-testid="topic-loops-window-on">
              <span>{{ t('feed.topic_loops.window') }}</span>
            </label>
            <input
              v-model.trim="form.windowFrom"
              class="topic-loops__time"
              type="text"
              inputmode="numeric"
              maxlength="5"
              pattern="([01][0-9]|2[0-3]):[0-5][0-9]"
              placeholder="HH:MM"
              :disabled="!form.windowOn"
              :aria-label="t('feed.topic_loops.window_from')"
              :title="t('feed.topic_loops.window_from')"
              data-testid="topic-loops-window-from"
            >
            <span aria-hidden="true">–</span>
            <input
              v-model.trim="form.windowTo"
              class="topic-loops__time"
              type="text"
              inputmode="numeric"
              maxlength="5"
              pattern="([01][0-9]|2[0-3]):[0-5][0-9]"
              placeholder="HH:MM"
              :disabled="!form.windowOn"
              :aria-label="t('feed.topic_loops.window_to')"
              :title="t('feed.topic_loops.window_to')"
              data-testid="topic-loops-window-to"
            >
          </div>
          <input
            v-if="form.workdays || form.windowOn"
            v-model="form.dailyTz"
            class="topic-loops__zone"
            type="text"
            list="topic-loops-zones"
            :aria-label="t('feed.topic_loops.window_tz')"
            :title="t('feed.topic_loops.window_tz')"
            data-testid="topic-loops-window-tz"
          >
          <small class="topic-loops__note">{{ t('feed.topic_loops.window_note') }}</small>
        </fieldset>
        </div>
        <!-- v0.14 R7 W1 (SPL-6909): on a desktop Save / Cancel sit in the left column under the
             prompt and the work window, so they stay in view on a 1280 x 720 screen however
             tall Run it is; one column keeps them last -->
        <div class="topic-loops__actions">
          <button type="button" class="btn ghost" data-testid="topic-loops-cancel" :disabled="busy" @click="closeForm">{{ t('common.cancel') }}</button>
          <button type="submit" class="btn primary" data-testid="topic-loops-save" :disabled="busy">{{ t('feed.topic_loops.save') }}</button>
        </div>
        </div>
      </form>
      <LazyTopicLoopRuns
        v-else-if="runsLoop"
        :task-id="props.taskId"
        :loop="runsLoop"
        :title="loopTitle(runsLoop, t, locale)"
        @back="runsLoop = null"
      />
      <LazyLoopsImportPreview
        v-else-if="plan"
        :plan="plan"
        :busy="busy"
        @cancel="closeImport"
        @confirm="importLoops"
      />
      <template v-else>
        <p v-if="loading" class="muted">{{ t('common.loading') }}</p>
        <p v-else-if="!loops.length" class="muted" data-testid="topic-loops-empty">{{ t('feed.topic_loops.empty') }}</p>
        <ul v-else ref="listEl" class="topic-loops__list" data-testid="topic-loops-list">
          <li
            v-for="l in shown"
            :key="l.loop_id"
            class="topic-loops__row"
            :class="{ 'topic-loops__row--dragging': drag.draggingId.value === l.loop_id }"
            data-testid="topic-loops-row"
            :data-state="loopRowState(l).state"
            :data-reorder-id="l.loop_id"
          >
            <!-- v0.11 change 8 (SPL-6587): drag the grip (mouse, pen, touch),
                 or Arrow Up / Down on the focused grip -->
            <button
              type="button"
              class="topic-loops__grip"
              data-testid="topic-loops-grip"
              :disabled="!writable || loops.length < 2"
              :aria-label="t('settings.rail_order.drag')"
              :title="lockTitle || t('settings.rail_order.drag')"
              aria-keyshortcuts="ArrowUp ArrowDown"
              @pointerdown="drag.down($event, l.loop_id)"
              @keydown.up.prevent="step(l.loop_id, -1)"
              @keydown.down.prevent="step(l.loop_id, 1)"
            >
              <UiIcon name="grip" :size="18" />
            </button>
            <div class="topic-loops__body">
              <p class="topic-loops__first" data-testid="topic-loops-row-title">{{ loopTitle(l, t, locale) }}</p>
              <!-- spec 182 v0.19 (SPL-8580): the whole prompt, formatted, about ten lines high; maximize reads it all -->
              <PromptMarkdown class="topic-loops__prompt" :text="l.prompt" :title="loopTitle(l, t, locale)" clamp testid="topic-loops-row-prompt" />
              <p class="topic-loops__meta muted">
                <span data-testid="topic-loops-row-state">{{ stateText(l) }}</span>
                <span v-if="l.silent" data-testid="topic-loops-row-silent">{{ t('feed.loop_silent.silent_badge') }}</span>
                <span v-if="loopWindowLabel(l)" data-testid="topic-loops-row-window">{{ windowText(l) }}</span>
                <span>{{ t('feed.topic_loops.by', { who: people.label(l.set_by) }) }}</span>
              </p>
              <div class="topic-loops__row-actions">
                <button v-if="l.silent" type="button" class="icon-btn" data-testid="topic-loops-runs" :disabled="busy || loading" :aria-label="t('feed.loop_silent.runs')" :title="t('feed.loop_silent.runs')" @click="openRuns(l)">
                  <UiIcon name="history" :size="16" />
                </button>
                <button type="button" class="icon-btn" data-testid="topic-loops-edit" :disabled="!writable" :aria-label="t('feed.topic_loops.edit')" :title="lockTitle || t('feed.topic_loops.edit')" @click="openForm(l)">
                  <UiIcon name="pencil" :size="16" />
                </button>
                <button type="button" class="icon-btn" data-testid="topic-loops-pause" :disabled="!writable" :aria-label="pauseLabel(l)" :title="lockTitle || pauseLabel(l)" @click="toggle(l)">
                  <UiIcon :name="l.state === 'paused' ? 'play' : 'pause'" :size="16" />
                </button>
                <button type="button" class="icon-btn" data-testid="topic-loops-delete" :disabled="!writable" :aria-label="t('feed.topic_loops.delete')" :title="lockTitle || t('feed.topic_loops.delete')" @click="askRemove(l)">
                  <UiIcon name="trash" :size="16" />
                </button>
              </div>
            </div>
          </li>
        </ul>
        <p class="sr-only" role="status" aria-live="polite">{{ announce }}</p>
        <p v-if="!loading && !mayEdit" class="muted" data-testid="topic-loops-locked">{{ t('feed.topic_loops.locked') }}</p>
        <div class="topic-loops__actions">
          <button type="button" class="icon-btn icon-btn--accent" data-testid="topic-loops-add" :disabled="!writable" :aria-label="t('feed.topic_loops.add')" :title="lockTitle || t('feed.topic_loops.add')" @click="openForm(null)">
            <UiIcon name="loop-add" :size="20" />
          </button>
          <LoopsFileButtons
            :loops="loops"
            :file-name="loopsFileName(props.channel, props.taskId)"
            :writable="writable"
            :disabled="loading"
            :lock-title="lockTitle"
            @read="openImport"
            @refused="refuseFile"
          />
        </div>
      </template>
    </div>
    <!-- spec 182 "On a phone" (SPL-7622): a tap on the trash asks first on a phone; a desktop deletes at once, as before -->
    <LazyTopicLoopDeleteConfirm
      v-if="confirmLoop"
      :name="loopTitle(confirmLoop, t, locale)"
      :busy="busy"
      :error="error ? t(error) : ''"
      @cancel="cancelRemove"
      @confirm="confirmRemove"
    />
  </UiDialog>
</template>

<script setup lang="ts">
import { useSpoolApi } from '~/composables/useSpoolApi'
import { useHumanNames } from '~/composables/useHumanNames'
import { useLive } from '~/composables/useLive'
import { useDragReorder } from '~/composables/useDragReorder'
import { usePhone } from '~/composables/useTouchUi'
import { moveBy } from '~/utils/rail-order'
import { createLatest } from '~/utils/latest-only.mjs'
import { browserTimeZone, isoClock, knownTimeZones } from '~/utils/date-iso.mjs'
import {
  LOOP_DAILY, LOOP_EVERY_N, LOOP_IDLE, LOOP_INTERVAL_MAX, LOOP_INTERVAL_MIN, LOOP_KEYWORD, LOOP_KEYWORD_MAX, LOOP_PROMPT_MAX, LOOP_TIMED, LOOP_TRIGGERS,
  emptyLoopForm, formLoop, formOthersLoop, loopBody, loopErrorKey, loopForm, loopFormError, loopRowState, loopsFromFrame, loopTitle,
  loopWindowLabel,
} from '~/utils/topic-loops.mjs'
import type { TopicLoop, TopicLoopForm } from '~/utils/topic-loops'
import { loopsFileName, planLoopImport, runLoopImport } from '~/utils/loops-yaml.mjs'
import type { LoopText } from '~/utils/loops-yaml.mjs'

const props = defineProps<{ open: boolean, taskId: string, channel?: string }>()
const emit = defineEmits<{ 'update:open': [boolean] }>()
const { t, te, locale } = useI18n({ useScope: 'global' })
const ready = computed(() => te('feed.loop_silent.silent'))
const api = useSpoolApi()
const people = useHumanNames()

const loops = ref<TopicLoop[]>([])
const mayEdit = ref(false)
const loading = ref(true)
const busy = ref(false)
const error = ref('')
/* the params of an import's error; every other error has none */
const errorParams = ref<Record<string, unknown>>({})
/* null: the list; else the form, with the loop it edits ('' = a new one) */
const form = ref<TopicLoopForm | null>(null)
const editing = ref('')
const runsLoop = ref<TopicLoop | null>(null)
/* spec 182 v0.19 (SPL-8580): the form's prompt box shows the formatted prompt instead of the textarea */
const preview = ref(false)
const promptId = useId()

const writable = computed(() => mayEdit.value && !busy.value && !loading.value)
const lockTitle = computed(() => (mayEdit.value ? undefined : t('feed.topic_loops.locked')))
// Icon-only row buttons (SPL-6585): the label is the hover title and the aria-label.
const pauseLabel = (l: TopicLoop) => t(l.state === 'paused' ? 'feed.topic_loops.resume' : 'feed.topic_loops.pause')

/* a new loop's zone is the browser's (4.1 step 2); the list is read once, on the form */
const tz = browserTimeZone() || 'UTC'
const zones = computed(() => (form.value ? knownTimeZones() : []))

/* the title follows the picked radio and its field (v0.11, change 1) */
const formTitle = computed(() => (form.value ? loopTitle(formLoop(form.value), t, locale.value) : ''))
const othersText = computed(() => (form.value ? loopTitle(formOthersLoop(form.value), t, locale.value) : ''))

/* v0.13 (SPL-6764): one Tab stop in the trigger buttons, the picked one (the
   first before a pick); the arrows, Home and End move and pick, as radios do */
const triggerTabStop = computed(() => form.value?.trigger || LOOP_TRIGGERS[0])
function pickTrigger(k: string) {
  if (form.value) form.value.trigger = k
}
const TRIGGER_STEP: Record<string, number> = { ArrowRight: 1, ArrowDown: 1, ArrowLeft: -1, ArrowUp: -1 }
function onTriggerKey(e: KeyboardEvent, k: string) {
  const n = LOOP_TRIGGERS.length
  const at = LOOP_TRIGGERS.indexOf(k)
  const to = e.key === 'Home' ? 0 : e.key === 'End' ? n - 1 : e.key in TRIGGER_STEP ? (at + TRIGGER_STEP[e.key] + n) % n : -1
  if (to < 0) return
  e.preventDefault()
  const next = LOOP_TRIGGERS[to]
  pickTrigger(next)
  void nextTick(() => (e.currentTarget as HTMLElement | null)?.closest('[role=radiogroup]')?.querySelector<HTMLButtonElement>(`[data-testid="topic-loops-trigger-${next}"]`)?.focus())
}

/* v0.12: the row names the work window, e.g. "Working days, 08:00–17:00 (Europe/Helsinki)" */
function windowText(l: TopicLoop): string {
  const w = loopWindowLabel(l)
  return w ? t(w[0], w[1]) : ''
}

function stateText(l: TopicLoop): string {
  const s = loopRowState(l)
  if (s.state === 'held') return t('feed.topic_loops.state_held', { time: isoClock(s.until) })
  if (s.state === 'idle') return t(s.why)
  return t(s.state === 'paused' ? 'feed.topic_loops.state_paused' : 'feed.topic_loops.state_on')
}

/* the dialog can re-open for another topic while a read is in flight */
const latest = createLatest()
async function load() {
  const mine = latest.next()
  loading.value = true
  error.value = ''
  try {
    const out = await api.listTopicLoops(props.taskId)
    if (!latest.isLatest(mine)) return
    loops.value = Array.isArray(out?.loops) ? out.loops : []
    mayEdit.value = out?.may_edit === true
  } catch (e) {
    if (latest.isLatest(mine)) error.value = loopErrorKey(e)
  } finally {
    if (latest.isLatest(mine)) loading.value = false
  }
}

function openForm(l: TopicLoop | null) {
  error.value = ''
  runsLoop.value = null
  editing.value = l ? l.loop_id : ''
  preview.value = false
  form.value = l ? loopForm(l, tz) : emptyLoopForm(tz)
}

function openRuns(l: TopicLoop) {
  error.value = ''
  form.value = null
  runsLoop.value = l
}

function closeForm() {
  form.value = null
  editing.value = ''
  error.value = ''
}

/* every write answers the loop; the list is re-read so it matches the hub */
async function run(write: () => Promise<unknown>): Promise<boolean> {
  if (busy.value) return false
  busy.value = true
  error.value = ''
  try {
    await write()
    await load()
    return true
  } catch (e) {
    error.value = loopErrorKey(e)
    return false
  } finally {
    busy.value = false
  }
}

async function save() {
  if (!form.value) return
  const bad = loopFormError(form.value)
  if (bad) {
    error.value = bad
    return
  }
  const body = loopBody(form.value)
  const id = editing.value
  const ok = await run(() => (id ? api.editTopicLoop(props.taskId, id, body) : api.addTopicLoop(props.taskId, body)))
  if (ok) closeForm()
}

/* section 13: the picked file's entries; the plan is judged against the list
   as it is now, so another tab's change shows in the preview */
const entries = ref<unknown[] | null>(null)
const plan = computed(() => (entries.value ? planLoopImport(entries.value, { existing: loops.value }) : null))

function openImport(read: unknown[]) {
  error.value = ''
  entries.value = read
}

function closeImport() {
  error.value = ''
  entries.value = null
}

function refuseFile([key, params]: LoopText) {
  error.value = key
  errorParams.value = params
}

async function importLoops() {
  const add = plan.value?.add
  if (!add?.length || busy.value) return
  busy.value = true
  const task = props.taskId
  const { done, failed, cause } = await runLoopImport(add, {
    addLoop: (body) => api.addTopicLoop(task, body),
    pauseLoop: (l) => api.editTopicLoop(task, l.loop_id, { state: 'paused' }),
  })
  busy.value = false
  if (task !== props.taskId) return
  closeImport()
  await load()
  if (failed) refuseFile(['feed.loops_file.stopped', { n: done, total: add.length, name: loopTitle(failed.config, t, locale.value), error: t(loopErrorKey(cause)) }])
}

function toggle(l: TopicLoop) {
  void run(() => api.editTopicLoop(props.taskId, l.loop_id, { state: l.state === 'paused' ? 'on' : 'paused' }))
}

function remove(l: TopicLoop) {
  void run(() => api.deleteTopicLoop(props.taskId, l.loop_id))
}

/* spec 182 "On a phone" (SPL-7622): a finger on a small screen hits the trash
   by mistake more often than a mouse, so a phone confirms first */
const phone = usePhone()
const confirmLoop = ref<TopicLoop | null>(null)
function askRemove(l: TopicLoop) {
  if (!phone.value) return remove(l)
  error.value = ''
  confirmLoop.value = l
}
/* R7 a-341 W2: a refused delete says why inside the confirm, which covers the
   sheet (and its error line); Cancel clears it */
function cancelRemove() {
  error.value = ''
  confirmLoop.value = null
}
async function confirmRemove() {
  const l = confirmLoop.value
  if (!l) return
  const id = l.loop_id
  if (await run(() => api.deleteTopicLoop(props.taskId, id))) confirmLoop.value = null
}

/* v0.11 change 8 (SPL-6587): the order is the hub's (PUT .../loops/order).
   The list shows the new order at once; a refused write reads it back. */
const listEl = ref<HTMLElement | null>(null)
const announce = ref('')
const drag = useDragReorder<string>({
  order: () => loops.value.map((l) => l.loop_id),
  items: () => [...(listEl.value?.querySelectorAll<HTMLElement>('[data-reorder-id]') || [])],
  onDrop: (next) => { void reorder(next) },
})
const shown = computed(() => {
  const ids = drag.preview.value
  if (!ids) return loops.value
  const byId = new Map(loops.value.map((l) => [l.loop_id, l]))
  return ids.map((id) => byId.get(id)).filter((l): l is TopicLoop => Boolean(l))
})

async function reorder(ids: string[]): Promise<boolean> {
  const byId = new Map(loops.value.map((l) => [l.loop_id, l]))
  loops.value = ids.map((id) => byId.get(id)).filter((l): l is TopicLoop => Boolean(l))
  const ok = await run(() => api.orderTopicLoops(props.taskId, ids))
  if (!ok) void load()
  return ok
}

async function step(id: string, delta: number) {
  const order = loops.value.map((l) => l.loop_id)
  const next = moveBy(order, id, delta)
  if (next.every((x, i) => x === order[i]) || !(await reorder(next))) return
  const l = loops.value.find((x) => x.loop_id === id)
  announce.value = t('settings.rail_order.moved', { name: l ? loopTitle(l, t, locale.value) : id, n: loops.value.findIndex((x) => x.loop_id === id) + 1 })
  /* the grip was disabled while the write ran: give the keyboard it back */
  await nextTick()
  listEl.value?.querySelector<HTMLButtonElement>(`[data-reorder-id="${id}"] [data-testid=topic-loops-grip]`)?.focus()
}

function onFrame(f: unknown) {
  const next = loopsFromFrame(f, props.taskId)
  if (next && !busy.value) loops.value = next as TopicLoop[]
}

watch(() => [props.open, props.taskId], ([open]) => {
  confirmLoop.value = null
  runsLoop.value = null
  entries.value = null
  if (open) void load()
})
onMounted(() => { if (props.open) void load() })
let offFrame: () => void = () => {}
if (import.meta.client) {
  if (api.mock) void api.onMockTopicLoops(onFrame).then((off) => { offFrame = off })
  else offFrame = useLive().onTopic(onFrame)
}
onUnmounted(() => offFrame())
</script>

<style scoped>
.topic-loops { display: flex; flex-direction: column; gap: 10px; padding: 10px 14px; min-width: 0; }
.topic-loops__error { color: var(--color-danger); margin: 0; }
/* SPL-6593: no text in the dialog under the omnibox's size; fields do not inherit font-size */
.topic-loops :is(textarea, input, select) { font-size: var(--omnibox-fs); }
.topic-loops__form { display: flex; flex-direction: column; gap: 12px; }
.topic-loops__field { display: flex; flex-direction: column; gap: 4px; }
.topic-loops__field-head { display: flex; align-items: center; gap: 6px; }
.topic-loops__field-head > label { flex: 1 1 auto; }
/* compact on a desktop, so the prompt box still starts level with Run it (v0.11 change 11) */
@media (min-width: 601px) {
  .topic-loops__field-head .btn, .topic-loops__field-head :deep(.icon-btn) { height: 1.75rem; min-height: 0; padding-block: 0; }
  .topic-loops__field-head :deep(.icon-btn) { width: 1.75rem; }
}
/* SPL-6593: the Preview button and the prompt's code no smaller than the omnibox */
.topic-loops__preview-btn { padding: 2px 10px; font-size: var(--omnibox-fs); }
.topic-loops :deep(.prompt-md code) { font-size: var(--omnibox-fs); }
/* spec 182 v0.19: the preview takes the textarea's box and scrolls inside it */
.topic-loops__preview { height: 17vh; min-height: 6lh; overflow-y: auto; resize: vertical; padding: 4px 8px; border: 1px solid var(--color-border); border-radius: var(--radius-sm); box-sizing: border-box; }
/* v0.11 change 7 (msg ae3a2d5c, SPL-6586): still resizable; by default about
   17% of the screen's height (the owner's hand-sized box, ~11 lines) */
.topic-loops__field textarea { width: 100%; resize: vertical; height: 17vh; min-height: 6lh; }
.topic-loops__cols { display: grid; grid-template-columns: minmax(0, 1fr); gap: 12px; align-items: start; }
@media (min-width: 601px) {
  /* v0.14 (SPL-6909): the work window under the prompt, Run it beside both */
  /* R7 W1: Run it gets 3/5 of the width, so its chips sit two (or more) a row at 1280 px */
  .topic-loops__cols { grid-template-columns: minmax(0, 2fr) minmax(0, 3fr); grid-template-areas: "prompt run" "window run" "actions run"; grid-template-rows: auto auto 1fr; row-gap: 8px; }
  .topic-loops__cols > .topic-loops__field { grid-area: prompt; }
  .topic-loops__cols > .topic-loops__triggers { grid-area: run; }
  .topic-loops__cols > .topic-loops__opts { grid-area: window; align-self: start; }
  .topic-loops__cols > .topic-loops__actions { grid-area: actions; align-self: start; }
}
.topic-loops__triggers { border: 1px solid var(--color-border); border-radius: var(--radius-sm); padding: 4px 12px 6px; display: flex; flex-direction: column; gap: 6px; }
.topic-loops__trigger { display: flex; flex-wrap: wrap; align-items: center; gap: 6px; }
/* v0.13 (SPL-6764): each trigger a button about twice the row's .icon-btn
   in HEIGHT (32 px -> 64 px). v0.14 (SPL-6909, HUM-10 t1 1c09886c msg
   7375e955 "the loop ui is broken"): the text is the dialog's own size, not
   1.75rem, and the buttons are a wrapping grid of chips (two or more per
   row on a desktop), each trigger's field inside its chip, so the whole
   form and its Save fit a desktop screen. R7 W1: a grid of columns at
   least 12rem wide (two a row at 1280 px, the owner's 2x screen), so no
   chip is squeezed by its field; 60 px is still about twice the icon-btn */
.topic-loops__trigger-group { display: grid; grid-template-columns: repeat(auto-fill, minmax(min(100%, 12rem), 1fr)); gap: 4px; min-width: 0; }
.topic-loops__trigger-group > .topic-loops__trigger { min-width: 0; flex-wrap: nowrap; }
.topic-loops__trigger-group > .topic-loops__trigger--wide { grid-column: 1 / -1; }
.topic-loops__trigger-btn {
  flex: 1 1 auto; min-height: 60px; max-width: 100%; padding: 2px 10px; box-sizing: border-box;
  font: inherit; line-height: 1.2; text-align: start; overflow-wrap: anywhere;
  color: var(--color-fg); background: transparent; border: 1px solid var(--color-border); border-radius: var(--radius-sm); cursor: pointer;
}
.topic-loops__trigger-btn:not(:disabled):hover { background: var(--color-surface-hover); }
.topic-loops__trigger-btn[aria-checked="true"] { background: var(--color-selected); border-color: var(--color-accent); box-shadow: inset 0 0 0 1px var(--color-accent); font-weight: 600; }
.topic-loops__trigger-btn:focus-visible { outline: var(--focus-ring-w) solid var(--focus-ring); outline-offset: 2px; }
.topic-loops__trigger-btn:disabled { opacity: 0.6; cursor: default; }
.topic-loops__trigger :is(input):disabled { opacity: 0.5; }
.topic-loops__trigger label { display: inline-flex; align-items: center; gap: 6px; }
.topic-loops__interval { flex: 0 1 5em; width: 5em; min-width: 3.5em; }
.topic-loops__keyword { flex: 1 1 7em; min-width: 6em; }
.topic-loops__zone { flex: 1 1 9em; min-width: 0; }
.topic-loops__time { flex: 0 0 auto; width: 6ch; font-variant-numeric: tabular-nums; }
.topic-loops__opts { display: flex; flex-direction: column; gap: 4px; min-width: 0; }
.topic-loops__silent { display: inline-flex; align-items: center; gap: 6px; }
.topic-loops__window { display: flex; flex-direction: column; gap: 3px; min-width: 0; margin: 0; padding: 4px 10px; border: 1px solid var(--color-border); border-radius: var(--radius-sm); }
.topic-loops__window > label { display: inline-flex; align-items: center; gap: 6px; }
.topic-loops__window .topic-loops__note { padding-left: 0; }
.topic-loops__window > .topic-loops__zone { flex: 0 0 auto; }
.topic-loops__note { flex-basis: 100%; padding-left: 24px; font-size: var(--omnibox-fs); color: var(--color-muted); }
.topic-loops__list { list-style: none; margin: 0; padding: 0; display: flex; flex-direction: column; gap: 8px; }
.topic-loops__row { display: flex; gap: 8px; border: 1px solid var(--color-border); border-radius: var(--radius-sm); padding: 8px 12px 8px 4px; }
.topic-loops__row--dragging { background: var(--color-surface-hover); }
.topic-loops__body { flex: 1 1 auto; min-width: 0; }
/* the grip: pointer drag, and touch without the page panning under it */
.topic-loops__grip { flex: 0 0 auto; display: grid; place-items: center; min-width: 32px; padding: 0; border: 0; background: none; color: var(--color-muted); cursor: grab; touch-action: none; }
.topic-loops__grip:disabled { cursor: default; opacity: 0.4; }
.topic-loops__row--dragging .topic-loops__grip { cursor: grabbing; }
.topic-loops__title { margin: 0; font-size: 1rem; font-weight: 600; color: var(--color-heading); overflow-wrap: anywhere; }
.topic-loops__first { margin: 0; font-weight: 600; overflow-wrap: anywhere; }
.topic-loops__prompt { margin: 2px 0 0; overflow-wrap: anywhere; }
.topic-loops__meta { margin: 4px 0; font-size: var(--omnibox-fs); display: flex; flex-wrap: wrap; gap: 4px 12px; }
/* R7 a-099 N2: a locked or busy row's icon buttons look disabled */
.topic-loops__row-actions .icon-btn:disabled, .topic-loops__actions :deep(.icon-btn:disabled) { opacity: 0.4; cursor: default; }
.topic-loops__row-actions, .topic-loops__actions { display: flex; flex-wrap: wrap; justify-content: flex-end; gap: 6px; }
/* spec 182 "On a phone" (SPL-7622): below 600 px UiDialog is a full-screen
   sheet; here every tap target is 44 px, the triggers are one column, nothing
   is wider than the screen, and Save / Cancel (and Add loop) stay docked at
   the sheet's bottom, above the on-screen keyboard: --kb-inset is its height
   on iOS (useKeyboardInset); Android shrinks the page itself
   (interactive-widget=resizes-content), so the dock follows it */
@media (max-width: 600px) {
  /* R7 a-341 W1: on iOS the keyboard covers the sheet's bottom without
     shrinking it; the padding lets the last fields (daily_at, the work
     window) scroll above it and the docked Save (Android: 0, as before) */
  .topic-loops { padding: 12px 12px var(--kb-inset, 0px); }
  .topic-loops__field textarea, .topic-loops__preview { height: 22vh; }
  .topic-loops__trigger-group { grid-template-columns: minmax(0, 1fr); }
  .topic-loops__trigger-btn { min-height: var(--tap, 44px); }
  .topic-loops :is(input, textarea) { min-height: var(--tap, 44px); box-sizing: border-box; max-width: 100%; }
  .topic-loops__silent, .topic-loops__window > label, .topic-loops__window .topic-loops__trigger label { min-height: var(--tap, 44px); }
  .topic-loops__grip { min-width: var(--tap, 44px); min-height: var(--tap, 44px); }
  .topic-loops__row { padding-inline-end: 8px; }
  .topic-loops__row-actions { gap: 4px; }
  .topic-loops__row-actions .icon-btn, .topic-loops__actions :deep(.icon-btn) { min-width: var(--tap, 44px); min-height: var(--tap, 44px); }
  .topic-loops__actions {
    position: sticky;
    bottom: var(--kb-inset, 0px);
    z-index: 1;
    margin-inline: -12px;
    padding: 8px 12px max(8px, env(safe-area-inset-bottom));
    background: var(--color-surface);
    border-top: 1px solid var(--color-border);
  }
  .topic-loops__actions .btn { min-height: var(--tap, 44px); flex: 1 1 0; }
}
</style>
