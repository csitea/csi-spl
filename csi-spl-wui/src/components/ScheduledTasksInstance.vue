<!-- Spec 187 6.2 / 5.1 (D10; row S8, SPL-7559): the "Instance" section of
     Settings -> Scheduled tasks, shown only to the admins of the
     instance-admin workspace (t1): it shows only after GET
     /v1/operator/task-settings answered its settings (instanceSectionShown);
     the hub's 403 not_allowed to every other admin hides it. It edits the
     5.1 settings (each value checked by the hub, 400 bad_setting), the
     per-workspace cap overrides (tasks.overrides, replaced whole) and the
     instance tasks (ScheduledTasksManager `instance`).
     SPL-7560: the per-workspace table (task count, runs today, tokens this
     month against the caps) is ScheduledTasksUsage, read again after a
     save, since the caps may have changed. -->
<template>
  <section v-if="shown" class="sched-inst" data-test="sched-instance">
    <h3 class="sched-inst__title">{{ t('tasks.instance.title') }}</h3>
    <form class="sched-inst__form" data-test="sched-instance-settings" @submit.prevent="save">
      <p v-if="error" class="sched-inst__error" role="alert" data-test="sched-instance-error">{{ t(error) }}</p>
      <label class="sched-inst__check">
        <input v-model="vals['tasks.enabled']" type="checkbox" data-test="sched-instance-enabled">
        <span>{{ t('tasks.instance.enabled') }}</span>
      </label>
      <div class="sched-inst__grid">
        <label v-for="k in NUMBER_KEYS" :key="k">
          <span>{{ t(`tasks.instance.key.${k.replace(/\./g, '_')}`) }}</span>
          <input v-model.number="vals[k]" type="number" min="0" :data-test="'sched-instance-' + k">
        </label>
      </div>
      <fieldset class="sched-inst__actions">
        <legend>{{ t('tasks.instance.allowed_actions') }}</legend>
        <label v-for="a in TASK_ACTIONS" :key="a">
          <input v-model="actions" type="checkbox" :value="a" :data-test="'sched-instance-action-' + a">
          <span>{{ t(`tasks.action.${a}`) }}</span>
        </label>
      </fieldset>
      <fieldset class="sched-inst__overrides" data-test="sched-instance-overrides">
        <legend>{{ t('tasks.instance.overrides') }}</legend>
        <div v-for="(o, i) in overrides" :key="i" class="sched-inst__override">
          <input v-model.trim="o.ws" type="text" :aria-label="t('tasks.instance.override_ws')" :placeholder="t('tasks.instance.override_ws')">
          <input v-model="o.runs" type="number" min="0" :aria-label="t('tasks.instance.override_runs')" :placeholder="t('tasks.instance.override_runs')">
          <input v-model="o.tokens" type="number" min="0" :aria-label="t('tasks.instance.override_tokens')" :placeholder="t('tasks.instance.override_tokens')">
          <button type="button" class="icon-btn" :aria-label="t('tasks.delete')" :title="t('tasks.delete')" @click="overrides.splice(i, 1)"><UiIcon name="trash" :size="16" /></button>
        </div>
        <button type="button" class="btn ghost" data-test="sched-instance-override-add" @click="overrides.push({ ws: '', runs: '', tokens: '' })">{{ t('tasks.instance.override_add') }}</button>
      </fieldset>
      <div class="sched-inst__save">
        <button type="submit" class="btn primary" :disabled="busy" data-test="sched-instance-save">{{ t('tasks.instance.save') }}</button>
      </div>
    </form>
    <ScheduledTasksUsage ref="usage" />
    <h4 class="sched-inst__sub">{{ t('tasks.instance.tasks') }}</h4>
    <ScheduledTasksManager instance :floor="Number(vals['tasks.min_interval_min']) || undefined" />
  </section>
</template>

<script setup lang="ts">
import { useSpoolApi } from '~/composables/useSpoolApi'
import { TASK_ACTIONS, instanceSectionShown, taskErrorKey } from '~/utils/scheduled-tasks.mjs'
import ScheduledTasksManager from '~/components/ScheduledTasksManager.vue'
import ScheduledTasksUsage from '~/components/ScheduledTasksUsage.vue'

const NUMBER_KEYS = [
  'tasks.runs_per_day.default', 'tasks.tokens_per_month.default', 'tasks.instance.runs_per_day', 'tasks.instance.tokens_per_month',
  'tasks.max_per_workspace', 'tasks.min_interval_min', 'tasks.max_chain_depth', 'tasks.agent_run_timeout_min', 'tasks.history_days',
]
type Override = { ws: string, runs: string | number, tokens: string | number }

const { t } = useI18n({ useScope: 'global' })
const api = useSpoolApi()
const shown = ref(false)
const busy = ref(false)
const error = ref('')
const vals = reactive<Record<string, unknown>>({})
const actions = ref<string[]>([])
const overrides = ref<Override[]>([])
const usage = ref<{ load: () => Promise<void> } | null>(null)

function apply(settings: Record<string, unknown>) {
  Object.assign(vals, settings)
  actions.value = Array.isArray(settings['tasks.allowed_actions']) ? (settings['tasks.allowed_actions'] as string[]).slice() : []
  const o = (settings['tasks.overrides'] || {}) as Record<string, { runs_per_day?: number, tokens_per_month?: number }>
  overrides.value = Object.entries(o).map(([ws, c]) => ({ ws, runs: c.runs_per_day ?? '', tokens: c.tokens_per_month ?? '' }))
}

onMounted(async () => {
  try {
    const out = await api.tasks('instance', 'settings')
    shown.value = instanceSectionShown(out)
    if (shown.value && out?.settings) apply(out.settings)
  } catch {
    shown.value = false
  }
})

function overridesValue() {
  const out: Record<string, { runs_per_day?: number, tokens_per_month?: number }> = {}
  for (const o of overrides.value) {
    if (!o.ws) continue
    const c: { runs_per_day?: number, tokens_per_month?: number } = {}
    if (o.runs !== '') c.runs_per_day = Number(o.runs)
    if (o.tokens !== '') c.tokens_per_month = Number(o.tokens)
    out[o.ws] = c
  }
  return out
}

async function save() {
  error.value = ''
  busy.value = true
  // a plain copy: the reactive array is a Proxy, which structuredClone (the mock's answer) refuses
  const settings: Record<string, unknown> = { 'tasks.enabled': Boolean(vals['tasks.enabled']), 'tasks.allowed_actions': [...actions.value], 'tasks.overrides': overridesValue() }
  for (const k of NUMBER_KEYS) settings[k] = Number(vals[k])
  try {
    const out = await api.tasks('instance', 'put-settings', settings)
    if (out?.settings) apply(out.settings)
    void usage.value?.load()
  } catch (e) {
    error.value = taskErrorKey(e)
  } finally {
    busy.value = false
  }
}
</script>

<style scoped>
.sched-inst { margin-block-start: 24px; padding-block-start: 16px; border-block-start: 1px solid var(--color-border); display: flex; flex-direction: column; gap: 12px; }
.sched-inst__title, .sched-inst__sub { margin: 0; }
.sched-inst__form { display: flex; flex-direction: column; gap: 10px; }
.sched-inst :is(input, select) { font-size: var(--omnibox-fs); }
.sched-inst__error { color: var(--color-danger); margin: 0; }
.sched-inst__check { display: inline-flex; align-items: center; gap: 6px; }
.sched-inst__grid { display: grid; grid-template-columns: repeat(auto-fill, minmax(min(100%, 14rem), 1fr)); gap: 8px; }
.sched-inst__grid label { display: flex; flex-direction: column; gap: 4px; min-width: 0; }
.sched-inst__actions { display: flex; flex-wrap: wrap; gap: 4px 12px; border: 1px solid var(--color-border); border-radius: var(--radius-sm); padding: 6px 12px; }
.sched-inst__actions label { display: inline-flex; align-items: center; gap: 4px; }
.sched-inst__overrides { display: flex; flex-direction: column; gap: 6px; border: 1px solid var(--color-border); border-radius: var(--radius-sm); padding: 6px 12px; }
.sched-inst__override { display: flex; flex-wrap: wrap; gap: 6px; align-items: center; }
.sched-inst__override input { flex: 1 1 8rem; min-width: 0; }
.sched-inst__save { display: flex; justify-content: flex-end; }
</style>
