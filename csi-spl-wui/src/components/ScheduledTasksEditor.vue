<!-- Spec 187 6.3 (row S8, SPL-7559): the task editor, in the Windows Task
     Scheduler's order, then a summary:
       1. What it concerns (4.1): object type, channels, the common
          conditions as fields that write the query (4.1, the Outlook rule
          wizard's way), the query text, the live match count (D6: a count,
          never an approval) and at most how many objects a run takes;
       2. When (4.2): the five kinds, an event, and under "Advanced" the cron
          field (4.2.1) with its next three fire times (task-cron.mjs, a
          client copy of the hub's rule; no hub route answers them);
       3. What it does (4.3): a fixed action and its argument, or a prompt
          and the agent (D11: a pick of the workspace's agents);
       4. Summary: one sentence, and Save.
     Opened from a dialog the scope stays bound (D24): the bound channel and
     the topic:, key: or epic: leaf cannot be removed, and a member has no
     "all channels" choice. An instance task also names its workspaces. -->
<template>
  <!-- spec 182 v0.19 (SPL-8580; HUM-10, t1 4111ef05 msg 49e29593): 90% of the screen both ways (xl), the prompt box tall -->
  <UiDialog :open="true" :title="t(form.task_id ? 'tasks.editor.title_edit' : 'tasks.editor.title_new')" size="xl" draggable @update:open="(o) => { if (!o) emit('close') }">
    <form class="sched-ed" data-test="sched-editor" @submit.prevent="submit">
      <p v-if="error" class="sched-ed__error" role="alert" data-test="sched-editor-error">{{ t(error) }}</p>
      <label class="sched-ed__field">
        <span>{{ t('tasks.editor.name') }}</span>
        <input v-model="f.name" data-autofocus type="text" :maxlength="TASK_NAME_MAX" data-test="sched-editor-name">
      </label>
      <fieldset class="sched-ed__step" data-test="sched-editor-what">
        <legend>{{ t('tasks.editor.step_what') }}</legend>
        <label class="sched-ed__field">
          <span>{{ t('tasks.editor.object') }}</span>
          <select v-model="f.object" data-test="sched-editor-object" :disabled="objectLocked" @change="onObject">
            <option v-for="o in objects" :key="o" :value="o">{{ t(`tasks.object.${o}`) }}</option>
          </select>
        </label>
        <label v-if="f.object !== 'issue'" class="sched-ed__field">
          <span>{{ t(member ? 'tasks.editor.channels_member' : 'tasks.editor.channels') }}</span>
          <input v-model="whereText" type="text" :disabled="whereLocked" :placeholder="t('tasks.editor.channels_hint')" data-test="sched-editor-where">
        </label>
        <ScheduledTasksConditions :object="f.object" :labels="labels" @add="addTerms" />
        <label class="sched-ed__field">
          <span>{{ t('tasks.editor.query') }}</span>
          <textarea v-model="f.query" rows="2" maxlength="512" data-test="sched-editor-query" />
        </label>
        <p class="muted" data-test="sched-editor-count" aria-live="polite">{{ countText }}</p>
        <label class="sched-ed__field sched-ed__field--short">
          <span>{{ t('tasks.editor.max_objects') }}</span>
          <input v-model.number="f.maxObjects" type="number" min="1" :max="TASK_MAX_OBJECTS" data-test="sched-editor-max">
        </label>
        <label v-if="instance" class="sched-ed__field">
          <span>{{ t('tasks.editor.tenants') }}</span>
          <input v-model="f.tenants" type="text" :placeholder="t('tasks.editor.tenants_hint')" data-test="sched-editor-tenants">
        </label>
      </fieldset>
      <ScheduledTasksWhen :floor="floor || TASK_INTERVAL_FLOOR" />
      <ScheduledTasksAction :labels="labels" :agents="agents" />
      <p class="sched-ed__summary" data-test="sched-editor-summary">{{ summary }}</p>
      <ul v-if="shownErrors.length" class="sched-ed__errors" data-test="sched-editor-errors">
        <li v-for="[field, key] in shownErrors" :key="field" :data-field="field">{{ t(key) }}</li>
      </ul>
      <div class="sched-ed__actions">
        <button type="button" class="btn ghost" data-test="sched-editor-cancel" :disabled="busy" @click="emit('close')">{{ t('common.cancel') }}</button>
        <button type="submit" class="btn primary" data-test="sched-editor-save" :disabled="busy">{{ t('tasks.editor.save') }}</button>
      </div>
    </form>
  </UiDialog>
</template>

<script setup lang="ts">
import { useSpoolApi } from '~/composables/useSpoolApi'
import { useRosterStore } from '~/stores/roster'
import { isAgentId } from '~/utils/agent-id.mjs'
import { createLatest } from '~/utils/latest-only.mjs'
import { isoDateTimeIn } from '~/utils/date-iso-zone.mjs'
import {
  SCHED_TASK_FORM, TASK_INTERVAL_FLOOR, TASK_MAX_OBJECTS, TASK_NAME_MAX, TASK_OBJECTS, splitList, taskFormErrors, taskScopeLeaf, taskSummaryParts,
} from '~/utils/scheduled-tasks.mjs'
import type { TaskForm, TaskScope, TaskSummaryPart } from '~/utils/scheduled-tasks'
import type { IssueLabel } from '~/utils/issues.mjs'
import ScheduledTasksConditions from '~/components/ScheduledTasksConditions.vue'
import ScheduledTasksWhen from '~/components/ScheduledTasksWhen.vue'
import ScheduledTasksAction from '~/components/ScheduledTasksAction.vue'

const props = defineProps<{
  form: TaskForm
  scope: TaskScope | null
  instance?: boolean
  /** a viewer who is no admin: D3's own objects, D24's bound scope */
  member?: boolean
  floor?: number
  busy?: boolean
  error?: string
}>()
const emit = defineEmits<{ (e: 'save', f: TaskForm): void, (e: 'close'): void }>()
const { t } = useI18n({ useScope: 'global' })
const api = useSpoolApi()
const roster = useRosterStore()

/* a JSON copy, not structuredClone(toRaw()): TaskForm is plain data, and toRaw
   (as defineModel's useModel) is used nowhere else, so it would join the
   shared vue chunk every page preloads (R7 W1, ci_initial / ci_home) */
const f = reactive<TaskForm>(cloneForm(props.form))
/* the When and What-it-does steps edit the same form object */
const formRef = computed({ get: () => f, set: (v: TaskForm) => Object.assign(f, v) })
/* the When and the What steps edit this form through inject (SCHED_TASK_FORM), not defineModel (W1) */
provide(SCHED_TASK_FORM, formRef)
function cloneForm(v: TaskForm): TaskForm { return JSON.parse(JSON.stringify(v)) as TaskForm }
const tried = ref(false)
const labels = ref<IssueLabel[]>([])
const count = ref<{ count: number, more: boolean } | null>(null)

/* D24: from a dialog the object's binding stays; a member never makes a channel task (D3) */
const objectLocked = computed(() => props.scope?.kind === 'issue' || props.scope?.kind === 'epic')
const whereLocked = computed(() => props.scope?.kind === 'channel' || props.scope?.kind === 'topic')
const objects = computed(() => TASK_OBJECTS.filter((o) => !(props.member && o === 'channel') && !(props.scope?.kind === 'topic' && (o === 'channel' || o === 'issue'))))
const whereText = computed({
  get: () => f.where.join(', '),
  set: (v: string) => { f.where = splitList(v).map((c) => c.replace(/^#/, '')) },
})
const agents = computed(() => [...new Set(Object.values(roster.roster).flat().filter((id) => isAgentId(id)))].sort())
const errors = computed(() => taskFormErrors(f, { floor: props.floor, member: props.member }))
const shownErrors = computed(() => (tried.value ? errors.value : []))

function onObject() {
  if (f.object === 'issue') f.where = []
}

function addTerms(terms: string) {
  if (terms) f.query = `${f.query.trim()} ${terms}`.trim()
}

/* the bound leaf (topic:, key:, epic:) is put back if the text lost it (D24) */
watch(() => f.query, (q) => {
  const leaf = taskScopeLeaf(props.scope)
  if (leaf && !q.split(/\s+/).includes(leaf)) f.query = `${leaf} ${q}`.trim()
})

function partText(p: TaskSummaryPart) {
  const params: Record<string, string | number> = { ...p.params }
  /* the label action stores the catalogue id; the sentence names the label */
  if (p.key === 'tasks.summary.does.label') params.label = labels.value.find((l) => l.id === params.label)?.name || String(params.label || '')
  if (p.days) params.days = p.days.map((k) => t(k)).join(', ')
  if (p.next) {
    params.next = p.next.length ? p.next.map((ms) => isoDateTimeIn(ms, f.tz || 'UTC')).join('; ') : t('tasks.summary.never')
  }
  return t(p.key, params)
}

const summary = computed(() => {
  const s = taskSummaryParts(f)
  return t('tasks.summary.sentence', { when: partText(s.when), what: partText(s.what), does: partText(s.does) })
})

const countText = computed(() => {
  if (!count.value) return t('tasks.editor.count_unknown')
  return t(count.value.more ? 'tasks.editor.count_more' : 'tasks.editor.count', { n: count.value.count })
})

/* the live count (4.3): one read-only search, the newest answer wins */
const latest = createLatest()
let countTimer: ReturnType<typeof setTimeout> | undefined
function recount() {
  clearTimeout(countTimer)
  countTimer = setTimeout(() => {
    if (props.instance) return
    const tok = latest.next()
    void api.tasks('preview', { object: f.object, where: f.where, q: f.query })
      .then((r) => { if (latest.isLatest(tok)) count.value = r })
      .catch(() => { if (latest.isLatest(tok)) count.value = null })
  }, 400)
}
watch(() => [f.object, f.where.join(','), f.query], recount, { immediate: true })
onBeforeUnmount(() => clearTimeout(countTimer))

onMounted(() => {
  void roster.refresh()
  void api.listIssues({ limit: 1 }).then((r) => { labels.value = r?.labels || [] }).catch(() => { labels.value = [] })
})

function submit() {
  tried.value = true
  if (errors.value.length) return
  emit('save', cloneForm(f))
}
</script>

<style scoped>
.sched-ed { display: flex; flex-direction: column; gap: 12px; padding: 14px; min-width: 0; }
.sched-ed :is(textarea, input, select) { font-size: var(--omnibox-fs); }
.sched-ed__error { color: var(--color-danger); margin: 0; }
.sched-ed__step { display: flex; flex-direction: column; gap: 8px; border: 1px solid var(--color-border); border-radius: var(--radius-sm); padding: 6px 12px 10px; min-width: 0; }
.sched-ed__field { display: flex; flex-direction: column; gap: 4px; min-width: 0; }
.sched-ed__field--short input { width: 8em; }
.sched-ed__field textarea { width: 100%; resize: vertical; }
.sched-ed__summary { margin: 0; padding: 8px 12px; border-inline-start: 3px solid var(--color-accent); background: var(--color-surface-hover); overflow-wrap: anywhere; }
.sched-ed__errors { margin: 0; padding-inline-start: 20px; color: var(--color-danger); }
.sched-ed__actions { display: flex; justify-content: flex-end; gap: 8px; }
</style>
