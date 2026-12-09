<!-- Spec 187 6.2 (row S8, SPL-7559): a task's history, its runs of the
     last history_days, newest first, each linked to its reply in the task's
     topic in #scheduled-runs (6.1, D12): start, outcome, matched and acted
     counts, the failures and the error, the chain (D15) and, for an agent
     run, the agent that ran it (D11). An instance task's runs name their
     workspace (/v1/operator/task-runs?task=). -->
<template>
  <UiDialog :open="true" :title="t('tasks.history_title', { name: task.name })" size="md" @update:open="(o) => { if (!o) emit('close') }">
    <div class="sched-hist" data-test="sched-history">
      <p v-if="error" class="sched-hist__error" role="alert">{{ t(error) }}</p>
      <p v-else-if="loading" class="muted">{{ t('common.loading') }}</p>
      <p v-else-if="!runs.length" class="muted" data-test="sched-history-empty">{{ t('tasks.history_empty') }}</p>
      <ol v-else class="sched-hist__list">
        <li v-for="r in runs" :key="r.run_id" class="sched-hist__row" data-test="sched-history-row" :data-outcome="r.outcome">
          <p class="sched-hist__head">
            <span>{{ when(r.started_at) }}</span>
            <span class="sched-hist__outcome">{{ t(taskOutcomeKey(r.outcome)) }}</span>
            <span>{{ t('tasks.run_counts', { matched: r.matched, acted: r.acted }) }}</span>
            <span v-if="r.tenant">{{ t('tasks.run_tenant', { tenant: r.tenant }) }}</span>
            <span v-if="r.agent_id">{{ t('tasks.run_agent', { agent: r.agent_id }) }}</span>
            <span v-if="r.chain.length">{{ t('tasks.run_chain', { n: r.chain.length + 1 }) }}</span>
          </p>
          <p v-if="r.error" class="sched-hist__err">{{ r.error }}</p>
          <ul v-if="r.failures.length" class="sched-hist__fails">
            <li v-for="x in r.failures" :key="x.object">{{ t('tasks.run_failure', { object: x.object, reason: x.reason }) }}</li>
          </ul>
          <NuxtLink v-if="r.result_msg_id" :to="messageHref(r.result_msg_id, (p) => localePath(p))" data-test="sched-history-link" @click="emit('close')">{{ t('tasks.run_result') }}</NuxtLink>
        </li>
      </ol>
    </div>
  </UiDialog>
</template>

<script setup lang="ts">
import { useSpoolApi } from '~/composables/useSpoolApi'
import { messageHref } from '~/utils/open-message.mjs'
import { isoDateTime } from '~/utils/date-iso.mjs'
import { taskErrorKey, taskOutcomeKey } from '~/utils/scheduled-tasks.mjs'
import type { ScheduledTask, TaskRun } from '~/utils/scheduled-tasks'

const props = defineProps<{ task: ScheduledTask, instance?: boolean }>()
const emit = defineEmits<{ (e: 'close'): void }>()
const { t } = useI18n({ useScope: 'global' })
const api = useSpoolApi()
const localePath = useLocalePath()

const runs = ref<TaskRun[]>([])
const loading = ref(true)
const error = ref('')

onMounted(async () => {
  try {
    const out = props.instance ? await api.tasks('instance', 'runs', props.task.task_id) : await api.tasks('runs', props.task.task_id)
    runs.value = Array.isArray(out?.runs) ? out.runs : []
  } catch (e) {
    error.value = taskErrorKey(e)
  } finally {
    loading.value = false
  }
})

function when(iso: string | null) {
  return iso ? isoDateTime(iso) : ''
}
</script>

<style scoped>
.sched-hist { padding: 14px; display: flex; flex-direction: column; gap: 8px; }
.sched-hist__error { color: var(--color-danger); margin: 0; }
.sched-hist__list { list-style: none; margin: 0; padding: 0; display: flex; flex-direction: column; gap: 8px; }
.sched-hist__row { border: 1px solid var(--color-border); border-radius: var(--radius-sm); padding: 6px 10px; }
.sched-hist__head { margin: 0; display: flex; flex-wrap: wrap; gap: 4px 12px; }
.sched-hist__outcome { font-weight: 600; }
.sched-hist__err { margin: 4px 0 0; color: var(--color-danger); overflow-wrap: anywhere; }
.sched-hist__fails { margin: 4px 0 0; padding-inline-start: 18px; }
</style>
