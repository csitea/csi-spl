<!-- Spec 071 7.4.1 (SPL-6239 row T9; owner HUM-10, t1 78f0138c, msg
     f87c349b): "the most essential info per box should be on the top in a
     single table, in one row, one box, and then the attributes on the table".
     One row per box of this workspace, in the list's order (online, then
     offline; the list's filter applies), every reading from the box's newest
     box-stats sample (utils/box-summary.mjs). A box with no sample reads
     boxes.now_none across its reading cells, never 0. Without audit.read
     (`readings` false) only the Box column is drawn.

     Spec 071 8.5 (row T15): the columns are the box's ACTUAL readings as
     htop and df show them: CPU %, Load / CPUs (1, 5 and 15 min on hover),
     RAM used / total (%), Swap used / total, the fullest mount's used / size
     (df Use%), the snapshot's time and age (the hub's ISO time on hover),
     and the State of the last refresh (7.4: none for fresh / recent, a mark
     for stale, boxes.now_none for never). The Refresh button sits on the
     table's header (slot `actions`). Narrower than 640 px: Box, CPU, RAM,
     Fullest disk and Snapshot stay; the others are in the row's title. -->
<template>
  <div class="bst" data-test="box-summary">
    <div v-if="$slots.actions" class="bst__head">
      <slot name="actions" />
    </div>
    <table class="bst__table" :aria-label="t('boxes.sum_title')">
      <thead>
        <tr>
          <th scope="col" data-col="box">{{ t('boxes.sum_col_box') }}</th>
          <template v-if="readings">
            <th scope="col" data-col="cpu">{{ t('boxes.sum_col_cpu') }}</th>
            <th scope="col" data-col="load" class="bst__wide">{{ t('boxes.sum_col_load') }}</th>
            <th scope="col" data-col="ram">{{ t('boxes.sum_col_ram_pct') }}</th>
            <th scope="col" data-col="swap" class="bst__wide">{{ t('boxes.swap') }}</th>
            <th scope="col" data-col="disk">{{ t('boxes.sum_col_disk') }}</th>
            <th scope="col" data-col="snap">{{ t('boxes.sum_col_snap') }}</th>
            <th scope="col" data-col="state" class="bst__wide">{{ t('boxes.sum_col_state') }}</th>
          </template>
        </tr>
      </thead>
      <tbody>
        <tr
          v-for="r in rows"
          :key="r.id"
          data-test="box-summary-row"
          :data-box="r.id"
          :data-state="r.state || undefined"
          :title="readings ? rowTitle(r) : undefined"
        >
          <td data-col="box">
            <NuxtLink class="bst__box" :to="localePath('/monitoring/boxes/' + encodeURIComponent(r.id))">
              <span class="dot" :class="{ on: r.online }" />
              <span>{{ r.tag }}</span>
            </NuxtLink>
          </td>
          <template v-if="readings">
            <template v-if="r.sample">
              <td data-col="cpu">{{ cpuText(r.sample) }}</td>
              <td data-col="load" class="bst__wide" :title="loadsText(r.sample)">{{ loadText(r.sample) }}</td>
              <td data-col="ram">{{ ramText(r.sample) }}</td>
              <td data-col="swap" class="bst__wide">{{ swapText(r.sample) }}</td>
              <td data-col="disk">{{ diskText(r.sample) }}</td>
              <td data-col="snap" :title="r.sample.at">{{ snapText(r.sample) }}</td>
            </template>
            <td v-else data-col="none" colspan="6" class="muted">{{ t('boxes.now_none') }}</td>
            <td data-col="state" class="bst__wide" :class="{ 'bst__state--stale': r.state === 'stale' }">{{ stateText(r) }}</td>
          </template>
        </tr>
      </tbody>
    </table>
  </div>
</template>

<script setup lang="ts">
import { ageOf, formatKB, formatLoad } from '~/utils/box-resources.mjs'
import { snapshotTime } from '~/utils/box-summary.mjs'
import type { BoxSummaryRow, BoxSummarySample } from '~/utils/box-summary.mjs'

defineProps<{ rows: BoxSummaryRow[], readings: boolean }>()

const { t } = useI18n({ useScope: 'global' })
const localePath = useLocalePath()

/* a value the box did not send (an older box: no cpu_pct, no swap_total_kb) */
const NONE = '—'

const cpuText = (s: BoxSummarySample) => (s.cpuPct === null ? NONE : t('boxes.sum_pct', { pct: s.cpuPct.toFixed(1) }))
const loadText = (s: BoxSummarySample) => t('boxes.sum_load_val', { load: formatLoad(s.load1), cpus: s.cpus })
const loadsText = (s: BoxSummarySample) => t('boxes.sum_loads_val', { l1: formatLoad(s.load1), l5: formatLoad(s.load5), l15: formatLoad(s.load15) })
const ramText = (s: BoxSummarySample) => t('boxes.sum_used_of', { used: formatKB(s.ramUsedKB), total: formatKB(s.ramTotalKB), pct: s.ramPct })
const swapText = (s: BoxSummarySample) => t('boxes.sum_swap_val', { used: formatKB(s.swapUsedKB), total: s.swapTotalKB === null ? NONE : formatKB(s.swapTotalKB) })
const diskText = (s: BoxSummarySample) => (s.disk
  ? t('boxes.sum_disk_of', { mount: s.disk.mount, used: formatKB(s.disk.usedKB), total: formatKB(s.disk.totalKB), pct: s.disk.pct })
  : NONE)
const snapText = (s: BoxSummarySample) => t('boxes.sum_snap_val', { time: snapshotTime(s.at), age: ageOf(s.at) })

/* spec 071 7.4: fresh and recent show the age only; stale its mark; never
   the page's "No current sample yet." */
function stateText(r: BoxSummaryRow) {
  if (r.state === 'stale') return t('boxes.sum_state_stale')
  if (r.state === 'never') return t('boxes.now_none')
  return ''
}

/* the columns a narrow table drops, as the row's title text */
function rowTitle(r: BoxSummaryRow) {
  const s = r.sample
  const lines = s ? [`${t('boxes.sum_col_load')}: ${loadText(s)} (${loadsText(s)})`, `${t('boxes.swap')}: ${swapText(s)}`] : []
  const state = stateText(r)
  if (state) lines.push(`${t('boxes.sum_col_state')}: ${state}`)
  return lines.length ? lines.join('\n') : undefined
}
</script>

<style scoped>
.bst { container-type: inline-size; min-width: 0; }
.bst__head { display: flex; justify-content: flex-end; flex-wrap: wrap; gap: 6px; margin: 0 0 4px; min-width: 0; }
.bst__table { width: 100%; border-collapse: collapse; font-size: 0.8125rem; }
.bst__table th {
  text-align: left; font-weight: 600; font-size: 0.6875rem; color: var(--color-muted);
  padding: 4px 6px; border-bottom: 1px solid var(--color-border);
}
.bst__table td { padding: 4px 6px; border-bottom: 1px solid var(--color-border); overflow-wrap: anywhere; vertical-align: top; }
.bst__box { display: inline-flex; align-items: center; gap: 6px; color: inherit; text-decoration: none; overflow-wrap: anywhere; }
.bst__box:hover { text-decoration: underline; }
.bst__box .dot { flex: none; }
.bst__state--stale { color: var(--color-danger); }
@container (max-width: 639px) {
  .bst__wide { display: none; }
}
</style>
