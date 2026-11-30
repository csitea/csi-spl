<!-- Spec 071 8.5 item 2 (SPL-6318 row T16a; owner HUM-10, t1 78f0138c:
     "the means to see the RAM and disk utilization rates on the boxes", the
     ACTUAL values as htop, df and du show them). One box's live snapshot:
     its newest box-stats sample (`row`) and its snapshot (`snapshot`, GET
     /v1/tenant/box-stats `snapshots[box]` or a refresh's `boxes[].snapshot`),
     never the 24-hour daily facts.

     - Header: when it was taken, local time and age, the hub's ISO time on
       hover; the `actions` slot holds a Refresh button where the page has one.
     - htop header strip (8.3.3): CPU total with user / sys / iowait and one
       bar per core (up to LIVE_CORES_INLINE_MAX inline, more fold into a
       chip with an expand toggle), memory used / total (%) with available,
       buffers and cache, swap used / total, load 1 5 15, tasks, uptime.
     - df -P (8.3.1): every mount as a table, Mount | Type | Used | Size |
       Avail | Use% (df's Capacity), never only in a hover.
     - du (8.3.2): the top 10 with ITS OWN time (top_dirs_at), a partial
       badge (unvisited count on hover), the unprivileged-scan note, and in
       place of the table the redacted note when the hub withheld the paths
       (details_redacted, 8.7.2).
     A value the box did not send reads as a dash, never 0. -->
<template>
  <section v-if="live" class="bls" data-test="box-live" :aria-label="t('boxes.live_title')">
    <div class="bls__head">
      <p class="bls__title">
        <strong>{{ t('boxes.live_title') }}</strong>
        <span class="muted" data-test="box-live-taken" :title="live.at">{{ t('boxes.live_taken', { time: snapshotTime(live.at), age: ageOf(live.at) }) }}</span>
      </p>
      <slot name="actions" />
    </div>

    <dl class="bls__htop" data-test="box-live-htop">
      <dt>{{ t('boxes.live_cpu') }}</dt>
      <dd data-test="box-live-cpu">
        <span>{{ pct(live.cpuPct) }}</span>
        <span v-if="live.cpuUserPct !== null" class="muted bls__split" data-test="box-live-cpu-split">{{ t('boxes.live_cpu_split', { user: fix1(live.cpuUserPct), sys: fix1(live.cpuSysPct), iowait: fix1(live.cpuIowaitPct) }) }}</span>
        <span v-if="live.cores.n" class="bls__cores" data-test="box-live-cores" :data-n="live.cores.n" role="group" :aria-label="t('boxes.live_cores')">
          <template v-if="live.cores.n <= LIVE_CORES_INLINE_MAX || coresOpen">
            <span
              v-for="(c, i) in live.cores.list"
              :key="i"
              class="bls__core"
              data-test="box-live-core"
              :title="t('boxes.live_core', { n: i, pct: fix1(c) })"
              :aria-label="t('boxes.live_core', { n: i, pct: fix1(c) })"
              role="img"
            ><span class="bls__coreFill" :style="{ height: c + '%' }" /></span>
          </template>
          <button
            v-if="live.cores.n > LIVE_CORES_INLINE_MAX"
            type="button"
            class="bls__chip"
            data-test="box-live-cores-toggle"
            :aria-expanded="coresOpen ? 'true' : 'false'"
            @click="coresOpen = !coresOpen"
          >{{ coresOpen ? t('boxes.live_cores_hide') : t('boxes.live_cores_sum', { n: live.cores.n, avg: fix1(live.cores.avg), max: fix1(live.cores.max) }) }}</button>
        </span>
      </dd>
      <dt>{{ t('boxes.live_mem') }}</dt>
      <dd data-test="box-live-mem">
        <span>{{ t('boxes.sum_used_of', { used: formatKB(live.memUsedKB), total: formatKB(live.memTotalKB), pct: live.memPct }) }}</span>
        <span class="muted bls__split" data-test="box-live-mem-more">{{ t('boxes.live_mem_more', { avail: formatKB(live.memAvailKB), buffers: kb(live.memBuffersKB), cache: kb(live.memCachedKB) }) }}</span>
      </dd>
      <dt>{{ t('boxes.live_swap') }}</dt>
      <dd data-test="box-live-swap">{{ t('boxes.sum_swap_val', { used: formatKB(live.swapUsedKB), total: kb(live.swapTotalKB) }) }}</dd>
      <dt>{{ t('boxes.live_load') }}</dt>
      <dd data-test="box-live-load">{{ t('boxes.sum_loads_val', { l1: formatLoad(live.load1), l5: formatLoad(live.load5), l15: formatLoad(live.load15) }) }} <span class="muted">({{ t('boxes.sum_load_val', { load: formatLoad(live.load1), cpus: live.cpus }) }})</span></dd>
      <dt>{{ t('boxes.live_tasks') }}</dt>
      <dd data-test="box-live-tasks">{{ t('boxes.live_tasks_val', { total: n(live.tasksTotal), threads: n(live.tasksThreads), running: n(live.tasksRunning), agents: live.agentsLive }) }}</dd>
      <dt>{{ t('boxes.live_uptime') }}</dt>
      <dd data-test="box-live-uptime">{{ uptime ? t('boxes.live_uptime_val', { d: uptime.d, hms: uptime.hms }) : NONE }}</dd>
    </dl>

    <div class="bls__part" data-test="box-live-disks">
      <p class="bls__sub">{{ t('boxes.live_disks') }}</p>
      <table v-if="live.mounts.length" class="bls__table bls__table--df">
        <thead>
          <tr>
            <th scope="col" data-col="mount">{{ t('boxes.live_col_mount') }}</th>
            <th scope="col" data-col="type">{{ t('boxes.live_col_type') }}</th>
            <th scope="col" data-col="used" class="bls__num">{{ t('boxes.live_col_used') }}</th>
            <th scope="col" data-col="size" class="bls__num">{{ t('boxes.live_col_size') }}</th>
            <th scope="col" data-col="avail" class="bls__num">{{ t('boxes.live_col_avail') }}</th>
            <th scope="col" data-col="pct" class="bls__num">{{ t('boxes.live_col_pct') }}</th>
          </tr>
        </thead>
        <tbody>
          <tr v-for="m in live.mounts" :key="m.mount" data-test="box-live-mount" :data-mount="m.mount">
            <td data-col="mount"><code>{{ m.mount }}</code></td>
            <td data-col="type">{{ m.fstype || NONE }}</td>
            <td data-col="used" class="bls__num">{{ formatKB(m.usedKB) }}</td>
            <td data-col="size" class="bls__num">{{ formatKB(m.totalKB) }}</td>
            <td data-col="avail" class="bls__num">{{ formatKB(m.availKB) }}</td>
            <td data-col="pct" class="bls__num">{{ t('boxes.sum_pct', { pct: m.pct }) }}</td>
          </tr>
        </tbody>
      </table>
      <p v-else class="muted" data-test="box-live-disks-none">{{ t('boxes.live_disks_none') }}</p>
    </div>

    <div class="bls__part" data-test="box-live-dirs" :data-redacted="dirs && dirs.redacted ? '1' : undefined">
      <p class="bls__sub">
        <span data-test="box-live-dirs-title" :title="dirs && dirs.at ? dirs.at : undefined">{{ dirs && dirs.at ? t('boxes.live_dirs_taken', { time: snapshotTime(dirs.at), age: ageOf(dirs.at) }) : t('boxes.live_dirs') }}</span>
        <span
          v-if="dirs && dirs.partial"
          class="bls__badge"
          data-test="box-live-dirs-partial"
          :title="dirs.unvisited > 0 ? t('boxes.live_dirs_unvisited', { n: dirs.unvisited }) : undefined"
        >{{ t('boxes.live_dirs_partial') }}</span>
      </p>
      <p v-if="dirs && dirs.redacted" class="muted" data-test="box-live-dirs-redacted">{{ t('boxes.live_dirs_redacted') }}</p>
      <template v-else-if="dirs && dirs.rows.length">
        <table class="bls__table bls__table--du">
          <thead>
            <tr>
              <th scope="col" data-col="dir">{{ t('boxes.live_col_dir') }}</th>
              <th scope="col" data-col="mount">{{ t('boxes.live_col_mount') }}</th>
              <th scope="col" data-col="size" class="bls__num">{{ t('boxes.live_col_size') }}</th>
            </tr>
          </thead>
          <tbody>
            <tr v-for="d in dirs.rows" :key="d.path" data-test="box-live-dir" :data-partial="d.partial ? '1' : undefined">
              <td data-col="dir"><code>{{ d.path }}</code></td>
              <td data-col="mount"><code>{{ d.mount }}</code></td>
              <td data-col="size" class="bls__num">{{ d.partial ? t('boxes.live_dir_atleast', { size: formatKB(d.sizeKB) }) : formatKB(d.sizeKB) }}</td>
            </tr>
          </tbody>
        </table>
      </template>
      <p v-else class="muted" data-test="box-live-dirs-none">{{ t('boxes.live_dirs_none') }}</p>
      <!-- the unreadable note also when no directory could be read at all -->
      <p v-if="dirs && !dirs.redacted && dirs.unreadable > 0" class="muted bls__note" data-test="box-live-dirs-unreadable">{{ t('boxes.live_dirs_unreadable', { n: dirs.unreadable }) }}</p>
    </div>
  </section>
</template>

<script setup lang="ts">
import { LIVE_CORES_INLINE_MAX, ageOf, formatKB, formatLoad, liveSnapshotOf, uptimeOf } from '~/utils/box-resources.mjs'
import type { BoxSnapshot, BoxStat } from '~/utils/box-resources.mjs'
import { snapshotTime } from '~/utils/box-summary.mjs'

const props = defineProps<{ row: BoxStat | null, snapshot?: BoxSnapshot | null }>()

const { t } = useI18n({ useScope: 'global' })

/* a value the box did not send */
const NONE = '—'

const live = computed(() => liveSnapshotOf(props.row, props.snapshot ?? null))
const dirs = computed(() => live.value?.dirs ?? null)
const uptime = computed(() => uptimeOf(live.value?.uptimeS ?? null))
const coresOpen = ref(false)

const fix1 = (v: number | null) => (v === null ? NONE : v.toFixed(1))
const pct = (v: number | null) => (v === null ? NONE : t('boxes.sum_pct', { pct: v.toFixed(1) }))
const kb = (v: number | null) => (v === null ? NONE : formatKB(v))
const n = (v: number | null) => (v === null ? NONE : String(v))
</script>

<style scoped>
.bls { display: flex; flex-direction: column; gap: 10px; min-width: 0; font-size: 0.8125rem; }
.bls__head { display: flex; flex-wrap: wrap; align-items: center; justify-content: space-between; gap: 6px; min-width: 0; }
.bls__title { margin: 0; display: flex; flex-wrap: wrap; align-items: baseline; gap: 6px; min-width: 0; overflow-wrap: anywhere; }
.bls__htop { display: grid; grid-template-columns: auto minmax(0, 1fr); gap: 4px 12px; margin: 0; }
.bls__htop dt { color: var(--color-muted); font-size: 0.75rem; }
.bls__htop dd { margin: 0; min-width: 0; overflow-wrap: anywhere; display: flex; flex-wrap: wrap; align-items: center; gap: 4px 8px; }
.bls__split { font-size: 0.75rem; }
.bls__cores { display: flex; flex-wrap: wrap; align-items: flex-end; gap: 2px; min-width: 0; flex-basis: 100%; }
.bls__core {
  position: relative; width: 8px; height: 20px; flex: none;
  background: var(--color-surface-hover); border: 1px solid var(--color-border); border-radius: var(--radius-xs); overflow: hidden;
}
.bls__coreFill { position: absolute; inset-inline: 0; bottom: 0; background: var(--color-accent); }
.bls__chip {
  font: inherit; font-size: 0.75rem; padding: 1px 8px; cursor: pointer;
  color: var(--color-fg); background: var(--color-surface); border: 1px solid var(--color-border); border-radius: var(--radius-sm);
}
.bls__chip:focus-visible { outline: 2px solid var(--focus-ring); outline-offset: 2px; }
.bls__part { min-width: 0; }
.bls__sub { margin: 0 0 4px; font-weight: 600; font-size: 0.75rem; display: flex; flex-wrap: wrap; align-items: center; gap: 6px; overflow-wrap: anywhere; }
.bls__badge {
  font-weight: 600; font-size: 0.6875rem; padding: 0 6px; border-radius: var(--radius-sm);
  color: var(--color-danger); border: 1px solid currentColor;
}
.bls__note { margin: 4px 0 0; font-size: 0.75rem; }
.bls__table { width: 100%; table-layout: fixed; border-collapse: collapse; font-size: 0.75rem; }
.bls__table th { text-align: start; font-weight: 600; font-size: 0.6875rem; color: var(--color-muted); padding: 3px 4px; border-bottom: 1px solid var(--color-border); overflow-wrap: anywhere; }
.bls__table td { padding: 3px 4px; border-bottom: 1px solid var(--color-border); overflow-wrap: anywhere; vertical-align: top; }
.bls__table code { font-size: inherit; overflow-wrap: anywhere; }
.bls__table .bls__num { text-align: end; }
.bls__table--df th[data-col="mount"] { width: 28%; }
.bls__table--du th[data-col="dir"] { width: 55%; }
</style>
