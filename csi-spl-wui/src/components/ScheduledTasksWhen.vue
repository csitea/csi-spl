<!-- Spec 187 4.2 (row S8, SPL-7559): the editor's "When" step. The five
     schedule kinds and an event are the first choice; the cron field sits
     under "Advanced" (4.2.1, D20) with its next three fire times in the
     task's zone, read with the hub's rule copied (task-cron.mjs). The zone
     starts as the browser's (spec 182's daily_tz way). -->
<template>
  <fieldset class="sched-when" data-test="sched-editor-when">
    <legend>{{ t('tasks.editor.step_when') }}</legend>
    <div class="sched-when__kinds" role="radiogroup" :aria-label="t('tasks.editor.step_when')">
      <label v-for="k in TASK_TRIGGERS" :key="k" class="sched-when__kind">
        <input v-model="form.trigger" type="radio" name="sched-trigger" :value="k" :disabled="k === 'event' && !events.length" :data-test="'sched-trigger-' + k">
        <span>{{ t(`tasks.trigger.${k}`) }}</span>
      </label>
    </div>
    <div class="sched-when__fields">
      <label v-if="form.trigger === 'once'">
        <span>{{ t('tasks.editor.at') }}</span>
        <input v-model="form.at" type="datetime-local" data-test="sched-editor-at">
      </label>
      <label v-if="form.trigger === 'every_n_minutes'">
        <span>{{ t('tasks.editor.interval', { min: floor, max: TASK_INTERVAL_MAX }) }}</span>
        <input v-model.number="form.interval" type="number" :min="floor" :max="TASK_INTERVAL_MAX" data-test="sched-editor-interval">
      </label>
      <label v-if="clock">
        <span>{{ t('tasks.editor.at_time') }}</span>
        <input v-model.trim="form.atTime" type="text" inputmode="numeric" maxlength="5" pattern="([01][0-9]|2[0-3]):[0-5][0-9]" :placeholder="t('tasks.editor.at_time_hint')" data-test="sched-editor-at-time">
      </label>
      <fieldset v-if="form.trigger === 'weekly'" class="sched-when__days">
        <legend>{{ t('tasks.editor.weekdays') }}</legend>
        <label v-for="d in 7" :key="d">
          <input v-model="form.weekdays" type="checkbox" :value="d" :data-test="'sched-editor-weekday-' + d">
          <span>{{ t(`tasks.weekday.${DAYS[d]}`) }}</span>
        </label>
      </fieldset>
      <label v-if="form.trigger === 'monthly'">
        <span>{{ t('tasks.editor.month_day') }}</span>
        <select v-model.number="form.monthDay" data-test="sched-editor-month-day">
          <option v-for="d in 28" :key="d" :value="d">{{ d }}</option>
          <option :value="0">{{ t('tasks.editor.month_last') }}</option>
        </select>
      </label>
      <label v-if="form.trigger === 'event'">
        <span>{{ t('tasks.editor.on') }}</span>
        <select v-model="form.on" data-test="sched-editor-on">
          <option v-for="e in events" :key="e" :value="e">{{ t(`tasks.event.${e}`) }}</option>
        </select>
      </label>
      <label v-if="form.trigger !== 'event' && form.trigger !== 'every_n_minutes'">
        <span>{{ t('tasks.editor.tz') }}</span>
        <input v-model="form.tz" type="text" list="sched-zones" data-test="sched-editor-tz">
        <datalist id="sched-zones">
          <option v-for="z in zones" :key="z" :value="z" />
        </datalist>
      </label>
    </div>
    <details class="sched-when__adv" :open="form.trigger === 'cron'" data-test="sched-editor-advanced">
      <summary>{{ t('tasks.editor.advanced') }}</summary>
      <label class="sched-when__kind">
        <input v-model="form.trigger" type="radio" name="sched-trigger" value="cron" data-test="sched-trigger-cron">
        <span>{{ t('tasks.trigger.cron') }}</span>
      </label>
      <label v-if="form.trigger === 'cron'">
        <span>{{ t('tasks.editor.cron') }}</span>
        <input v-model="form.cron" type="text" :maxlength="CRON_MAX" spellcheck="false" :placeholder="t('tasks.editor.cron_hint')" data-test="sched-editor-cron">
      </label>
      <ol v-if="form.trigger === 'cron'" class="sched-when__next" data-test="sched-editor-cron-next" :aria-label="t('tasks.editor.cron_next')">
        <li v-for="ms in nextTimes" :key="ms">{{ fmt(ms) }}</li>
        <li v-if="!nextTimes.length" class="muted">{{ t(cronOk ? 'tasks.summary.never' : 'tasks.err.cron') }}</li>
      </ol>
    </details>
  </fieldset>
</template>

<script setup lang="ts">
import { knownTimeZones } from '~/utils/date-iso.mjs'
import { CRON_MAX, cronNextTimes, parseCron } from '~/utils/task-cron.mjs'
import { isoDateTimeIn } from '~/utils/date-iso-zone.mjs'
import { TASK_INTERVAL_MAX, TASK_TRIGGERS, taskEventsFor } from '~/utils/scheduled-tasks.mjs'
import type { WritableComputedRef } from 'vue'
import type { TaskForm } from '~/utils/scheduled-tasks'
import { SCHED_TASK_FORM } from '~/utils/scheduled-tasks.mjs'

defineProps<{ floor: number }>()
/* the editor's form (ScheduledTasksEditor provides it; R7 W1: no defineModel) */
const form = inject(SCHED_TASK_FORM) as WritableComputedRef<TaskForm>
const { t } = useI18n({ useScope: 'global' })

const DAYS = ['', 'mon', 'tue', 'wed', 'thu', 'fri', 'sat', 'sun']
const zones = knownTimeZones()
const clock = computed(() => ['daily', 'weekly', 'monthly'].includes(form.value.trigger))
const events = computed(() => taskEventsFor(form.value.object))
const cronOk = computed(() => parseCron(form.value.cron).ok)
const nextTimes = computed(() => (form.value.trigger === 'cron' ? cronNextTimes(form.value.cron, form.value.tz || 'UTC', Date.now()) : []))

watch(events, (list) => {
  if (!list.includes(form.value.on)) form.value.on = list[0] || ''
  if (!list.length && form.value.trigger === 'event') form.value.trigger = 'daily'
}, { immediate: true })

function fmt(ms: number) {
  return isoDateTimeIn(ms, form.value.tz || 'UTC')
}
</script>

<style scoped>
.sched-when { display: flex; flex-direction: column; gap: 8px; border: 1px solid var(--color-border); border-radius: var(--radius-sm); padding: 6px 12px 10px; min-width: 0; }
.sched-when :is(input, select) { font-size: var(--omnibox-fs); }
.sched-when__kinds { display: flex; flex-wrap: wrap; gap: 6px 14px; }
.sched-when__kind { display: inline-flex; align-items: center; gap: 6px; }
.sched-when__fields { display: flex; flex-wrap: wrap; gap: 8px 14px; align-items: flex-end; }
.sched-when__fields > label, .sched-when__adv > label { display: flex; flex-direction: column; gap: 4px; min-width: 0; }
.sched-when__days { display: flex; flex-wrap: wrap; gap: 4px 10px; border: 0; padding: 0; margin: 0; }
.sched-when__days label { display: inline-flex; align-items: center; gap: 4px; }
.sched-when__adv summary { cursor: pointer; }
.sched-when__adv { display: flex; flex-direction: column; gap: 6px; }
.sched-when__next { margin: 4px 0 0; padding-inline-start: 20px; font-variant-numeric: tabular-nums; }
</style>
