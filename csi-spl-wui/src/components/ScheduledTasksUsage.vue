<!-- Spec 187 6.2 "Instance" (D10, SPL-7560): per workspace its task count,
     runs today and AI tokens this month, each next to its cap, from GET
     /v1/operator/task-usage; the instance tasks' own row first (D16). It
     sits in ScheduledTasksInstance, so only the instance-admin workspace's
     admins see it. An empty or failed read shows a plain line, never a blank. -->
<template>
  <section class="sched-usage" data-test="sched-usage" :aria-busy="loading">
    <h4 class="sched-usage__title">{{ t('tasks.usage.title') }}</h4>
    <p v-if="rows === null && !loading" class="sched-usage__line" role="status" data-test="sched-usage-failed">{{ t('tasks.usage.failed') }}</p>
    <p v-else-if="rows && !rows.length" class="sched-usage__line" data-test="sched-usage-empty">{{ t('tasks.usage.empty') }}</p>
    <div v-else-if="rows" class="sched-usage__wrap">
      <table class="sched-usage__table">
        <thead>
          <tr>
            <th scope="col">{{ t('tasks.usage.workspace') }}</th>
            <th scope="col">{{ t('tasks.usage.tasks') }}</th>
            <th scope="col">{{ t('tasks.usage.runs_today') }}</th>
            <th scope="col">{{ t('tasks.usage.tokens_month') }}</th>
          </tr>
        </thead>
        <tbody>
          <tr v-for="r in rows" :key="r.instance ? '' : r.tenant" data-test="sched-usage-row" :data-tenant="r.tenant">
            <th scope="row">
              {{ r.instance ? t('tasks.usage.instance_row') : r.tenant }}
              <span v-if="!r.enabled" class="sched-usage__off">{{ t('tasks.usage.off') }}</span>
            </th>
            <td v-for="c in cells(r)" :key="c.k" :class="{ 'sched-usage__full': c.cell.full }" :data-test="'sched-usage-' + c.k">
              {{ t('tasks.usage.of', { n: num(c.cell.n), cap: num(c.cell.cap) }) }}
              <span v-if="c.cell.full" class="sched-usage__cap">{{ t('tasks.usage.at_cap') }}</span>
            </td>
          </tr>
        </tbody>
      </table>
    </div>
  </section>
</template>

<script setup lang="ts">
import { useSpoolApi } from '~/composables/useSpoolApi'
import { taskUsageRows } from '~/utils/scheduled-tasks.mjs'

type Row = NonNullable<ReturnType<typeof taskUsageRows>>[number]

const { t, locale } = useI18n({ useScope: 'global' })
const api = useSpoolApi()
const rows = ref<Row[] | null>(null)
const loading = ref(true)

const cells = (r: Row) => [{ k: 'tasks', cell: r.tasks }, { k: 'runs', cell: r.runs }, { k: 'tokens', cell: r.tokens }]
const num = (n: number) => new Intl.NumberFormat(locale.value).format(n)

async function load() {
  loading.value = true
  try {
    rows.value = taskUsageRows(await api.tasks('instance', 'usage'))
  } catch {
    rows.value = null
  } finally {
    loading.value = false
  }
}

onMounted(load)
defineExpose({ load })
</script>

<style scoped>
.sched-usage { display: flex; flex-direction: column; gap: 8px; }
.sched-usage__title { margin: 0; }
.sched-usage__line { margin: 0; color: var(--color-muted); }
.sched-usage__wrap { overflow-x: auto; }
.sched-usage__table { border-collapse: collapse; width: 100%; }
.sched-usage__table :is(th, td) { text-align: start; padding: 4px 8px; border-block-end: 1px solid var(--color-border); white-space: nowrap; }
.sched-usage__table td { font-variant-numeric: tabular-nums; }
.sched-usage__off { margin-inline-start: 6px; color: var(--color-muted); font-weight: normal; }
.sched-usage__full { color: var(--color-danger); font-weight: 600; }
.sched-usage__cap { margin-inline-start: 6px; font-weight: normal; }
</style>
