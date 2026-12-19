<!-- Spec 187 6.2 (row S8, SPL-7559): the list of scheduled tasks, its
     per-row actions and its "New task" / "From a template". One component
     for the three places that list tasks:
       - Settings -> Scheduled tasks (no scope): every task of the workspace,
         for an admin (Settings stays admin-only, D23);
       - the "Scheduled tasks" dialog (a scope, D21 / D23): that object's
         tasks, and "New task" binds the scope (bindTaskScope); a member
         edits their own tasks and reads the others (D3, D17);
       - the Instance section (`instance`, D10): the instance's tasks over
         the /v1/operator/tasks routes, which have no "run now".
     A row: name, object, next run, last outcome, state (with the pause
     reason), owner; Edit, Pause / Resume, Run now, History, Delete. -->
<template>
  <div class="sched" data-test="sched-tasks">
    <p v-if="error" class="sched__error" role="alert" data-test="sched-tasks-error">{{ t(error) }}</p>
    <div class="sched__bar">
      <button type="button" class="btn primary" data-test="sched-tasks-new" :disabled="busy" @click="openNew('')">{{ t('tasks.new') }}</button>
      <label class="sched__tpl">
        <span class="sr-only">{{ t('tasks.from_template') }}</span>
        <select data-test="sched-tasks-template" :disabled="busy" :value="''" @change="onTemplate($event)">
          <option value="" disabled>{{ t('tasks.from_template') }}</option>
          <option v-for="id in TASK_TEMPLATES" :key="id" :value="id">{{ t(`tasks.template.${id}.name`) }}</option>
        </select>
      </label>
    </div>
    <p v-if="loading" class="muted">{{ t('common.loading') }}</p>
    <p v-else-if="!tasks.length" class="muted" data-test="sched-tasks-empty">{{ t('tasks.empty') }}</p>
    <ul v-else class="sched__list" data-test="sched-tasks-list">
      <li v-for="task in tasks" :key="task.task_id" class="sched__row" data-test="sched-tasks-row" :data-id="task.task_id" :data-state="task.state">
        <div class="sched__main">
          <p class="sched__name" data-test="sched-tasks-name">{{ task.name }}</p>
          <p class="sched__meta muted">
            <span>{{ t(`tasks.object.${task.scope_object}`) }}</span>
            <span data-test="sched-tasks-next">{{ t('tasks.next_run', { at: nextText(task) }) }}</span>
            <span data-test="sched-tasks-last">{{ t('tasks.last_outcome', { outcome: t(taskOutcomeKey(lastOutcome[task.task_id] || '')) }) }}</span>
            <span data-test="sched-tasks-state">{{ t(taskStateKey(task)) }}</span>
            <span>{{ t('tasks.owner', { who: ownerText(task) }) }}</span>
          </p>
          <!-- spec 182 v0.19 (SPL-8580, msg 49e29593): an agent task's prompt, formatted, about ten lines; maximize reads it whole -->
          <PromptMarkdown v-if="taskPrompt(task)" class="sched__prompt" :text="taskPrompt(task)" :title="task.name" clamp testid="sched-tasks-prompt" />
        </div>
        <div class="sched__actions">
          <button
            v-for="a in rowActions(task)"
            :key="a.id"
            type="button"
            class="icon-btn"
            :data-test="'sched-tasks-' + a.id"
            :disabled="busy || a.locked"
            :aria-label="t(a.label)"
            :title="t(a.locked ? 'tasks.locked' : a.label)"
            @click="act(a.id, task)"
          >
            <UiIcon :name="a.icon" :size="16" />
          </button>
        </div>
      </li>
    </ul>
    <ScheduledTasksEditor
      v-if="editing"
      :form="editing"
      :scope="scope || null"
      :instance="instance"
      :member="!isAdmin"
      :floor="floor"
      :busy="busy"
      :error="saveError"
      @save="save"
      @close="editing = null"
    />
    <ScheduledTasksHistory v-if="historyOf" :task="historyOf" :instance="instance" @close="historyOf = null" />
  </div>
</template>

<script setup lang="ts">
import type { UiIconName } from '@/utils/uiIcons'
import { useSpoolApi } from '~/composables/useSpoolApi'
import { useAccessStore } from '~/stores/access'
import { useHumanNames } from '~/composables/useHumanNames'
import { browserTimeZone, isoDateTime } from '~/utils/date-iso.mjs'
import {
  TASK_TEMPLATES, bindTaskScope, emptyTaskForm, taskBody, taskErrorKey, taskForm, taskListFilter, taskMayEdit, taskOutcomeKey, taskStateKey, taskTemplateForm,
} from '~/utils/scheduled-tasks.mjs'
import type { ScheduledTask, TaskForm, TaskScope } from '~/utils/scheduled-tasks'
import ScheduledTasksEditor from '~/components/ScheduledTasksEditor.vue'
import ScheduledTasksHistory from '~/components/ScheduledTasksHistory.vue'

const props = defineProps<{
  /** the dialog's object (D21, D23); none in Settings */
  scope?: TaskScope | null
  /** the Instance section's tasks (D10) */
  instance?: boolean
  /** the instance's tasks.min_interval_min, when the section read it */
  floor?: number
}>()
const { t, te } = useI18n({ useScope: 'global' })
const api = useSpoolApi()
const access = useAccessStore()
const people = useHumanNames()

const tasks = ref<ScheduledTask[]>([])
const lastOutcome = ref<Record<string, string>>({})
const loading = ref(true)
const busy = ref(false)
const error = ref('')
const saveError = ref('')
const editing = ref<TaskForm | null>(null)
const historyOf = ref<ScheduledTask | null>(null)
const isAdmin = computed(() => props.instance || api.mock || access.can('tenant.settings'))
const me = computed(() => ({ humanId: access.me?.humanId || null, admin: isAdmin.value }))

async function load() {
  error.value = ''
  try {
    const out = props.instance ? await api.tasks('instance', 'tasks') : await api.tasks('list', taskListFilter(props.scope))
    tasks.value = Array.isArray(out?.tasks) ? out.tasks : []
    void loadOutcomes()
  } catch (e) {
    error.value = taskErrorKey(e)
  } finally {
    loading.value = false
  }
}

/* the last run's outcome per row: one read of its runs each (the task JSON carries none) */
async function loadOutcomes() {
  if (props.instance) return
  const next: Record<string, string> = {}
  await Promise.all(tasks.value.map(async (task) => {
    try {
      const r = await api.tasks('runs', task.task_id)
      next[task.task_id] = r?.runs?.[0]?.outcome || ''
    } catch { next[task.task_id] = '' }
  }))
  lastOutcome.value = next
}

onMounted(() => { void access.load(); void load() })
watch(() => props.scope?.id, () => { loading.value = true; void load() })

function nextText(task: ScheduledTask) {
  if (!task.next_due_at) return task.trigger_kind === 'event' ? t('tasks.next_on_event') : t('tasks.next_none')
  return isoDateTime(task.next_due_at)
}

function taskPrompt(task: ScheduledTask): string {
  const p = task.action_kind === 'agent' ? task.action_spec?.prompt : ''
  return typeof p === 'string' ? p : ''
}

function ownerText(task: ScheduledTask) {
  return task.owner_id === 'HUB-0' ? t('tasks.owner_instance') : people.label(task.owner_id)
}

type RowAction = { id: 'edit' | 'toggle' | 'run' | 'history' | 'delete', icon: UiIconName, label: string, locked: boolean }
function rowActions(task: ScheduledTask): RowAction[] {
  const locked = !taskMayEdit(task, me.value)
  const out: RowAction[] = [
    { id: 'edit', icon: 'pencil', label: 'tasks.edit', locked },
    { id: 'toggle', icon: task.state === 'paused' ? 'play' : 'pause', label: task.state === 'paused' ? 'tasks.resume' : 'tasks.pause', locked },
  ]
  if (!props.instance) out.push({ id: 'run', icon: 'refresh', label: 'tasks.run_now', locked })
  out.push({ id: 'history', icon: 'history', label: 'tasks.history', locked: false })
  out.push({ id: 'delete', icon: 'trash', label: 'tasks.delete', locked })
  return out
}

function newForm(template: string): TaskForm {
  const tz = browserTimeZone() || 'UTC'
  const channel = props.scope?.kind === 'channel' ? props.scope.id : props.scope?.channel
  const f = template
    ? taskTemplateForm(template, { tz, channel, name: t(`tasks.template.${template}.name`), prompt: te(`tasks.template.${template}.prompt`) ? t(`tasks.template.${template}.prompt`) : '' })
    : emptyTaskForm(tz)
  return bindTaskScope(f, props.scope || null)
}

function openNew(template: string) {
  saveError.value = ''
  editing.value = newForm(template)
}

function onTemplate(ev: Event) {
  const sel = ev.target as HTMLSelectElement
  const id = sel.value
  sel.value = ''
  if (id) openNew(id)
}

async function call<T>(fn: () => Promise<T>, onErr: (key: string) => void): Promise<T | null> {
  busy.value = true
  try {
    return await fn()
  } catch (e) {
    onErr(taskErrorKey(e))
    return null
  } finally {
    busy.value = false
  }
}

/* a workspace task's PUT / POST, or the instance's (5.1) */
function writeTask(id: string, body: Record<string, unknown>): Promise<unknown> {
  return props.instance ? api.tasks('instance', 'save', id, body) : api.tasks('save', id, body)
}

async function save(f: TaskForm) {
  saveError.value = ''
  const body = taskBody(f, { instance: props.instance })
  const done = await call(() => writeTask(f.task_id, body), (k) => { saveError.value = k })
  if (done === null) return
  editing.value = null
  await load()
}

async function toggle(task: ScheduledTask) {
  const f = taskForm(task)
  f.state = task.state === 'paused' ? 'on' : 'paused'
  const body = taskBody(f, { instance: props.instance })
  await call(() => writeTask(task.task_id, body), (k) => { error.value = k })
  await load()
}

async function remove(task: ScheduledTask) {
  if (!window.confirm(t('tasks.delete_confirm', { name: task.name }))) return
  await call((): Promise<unknown> => (props.instance ? api.tasks('instance', 'delete', task.task_id) : api.tasks('delete', task.task_id)), (k) => { error.value = k })
  await load()
}

function act(id: RowAction['id'], task: ScheduledTask) {
  error.value = ''
  if (id === 'edit') { saveError.value = ''; editing.value = taskForm(task); return }
  if (id === 'history') { historyOf.value = task; return }
  if (id === 'toggle') { void toggle(task); return }
  if (id === 'delete') { void remove(task); return }
  void call(() => api.tasks('run', task.task_id), (k) => { error.value = k }).then(() => load())
}
</script>

<style scoped>
.sched { display: flex; flex-direction: column; gap: 12px; min-width: 0; }
.sched__error { color: var(--color-danger); margin: 0; }
.sched__bar { display: flex; flex-wrap: wrap; gap: 8px; align-items: center; }
.sched__tpl select { font-size: var(--omnibox-fs); }
.sched__list { list-style: none; margin: 0; padding: 0; display: flex; flex-direction: column; gap: 8px; }
.sched__row { display: flex; flex-wrap: wrap; gap: 8px; align-items: flex-start; justify-content: space-between; border: 1px solid var(--color-border); border-radius: var(--radius-sm); padding: 8px 12px; }
.sched__main { flex: 1 1 16rem; min-width: 0; }
.sched__name { margin: 0; font-weight: 600; overflow-wrap: anywhere; }
.sched__meta { margin: 2px 0 0; display: flex; flex-wrap: wrap; gap: 4px 12px; }
.sched__prompt { margin-top: 6px; padding: 4px 8px; border-inline-start: 3px solid var(--color-border); }
.sched__actions { display: flex; gap: 4px; flex: 0 0 auto; }
</style>
