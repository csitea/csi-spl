<!-- Spec 123 section 13.2, row P06 (SPL-9961; owner HUM-10, t1 e2c0e6b4): the
     project's cost per month of the year to date, one bar per month split in
     its parts, inline SVG, no chart library. The hub's year answer holds no
     months, so this reads each closed month as the other Costs labels do
     (one GET /v1/tenant/costs/project?month= each, in parallel); the month
     so far is the answer the page already holds. The amounts are written
     beside the bars (a phone has no hover). A part that is not known is in no
     bar and no sum; a month with none known is a dash. Imported ONLY by
     pages/reporting/costs/project.vue, lazily: its own chunk, never the
     shell's. Colours are fill attributes (CSP: no inline style). -->
<template>
  <figure class="cost-bars" data-test="project-bars" :data-state="state">
    <figcaption class="cost-bars-title">{{ t('reporting.costs.table_label') }}</figcaption>
    <p v-if="state === 'loading'" class="muted">{{ t('monitoring.costs.loading') }}</p>
    <p v-else-if="state === 'error'" class="cost-bars-error" data-test="project-bars-error">{{ t('monitoring.costs.error') }}</p>
    <template v-else>
      <ul class="cost-bars-legend">
        <li v-for="p in current.parts" :key="p.part">
          <svg class="cost-bars-swatch" viewBox="0 0 10 10" aria-hidden="true"><rect width="10" height="10" :fill="costProjectColor(p.part)" /></svg>
          {{ partName(p.part) }}
        </li>
      </ul>
      <ul class="cost-bars-rows">
        <li v-for="b in bars" :key="b.month" data-test="project-bar" :data-month="b.month" :data-micros="b.total ?? ''">
          <span>{{ b.soFar ? t('monitoring.costs.month_so_far', { month: b.month }) : b.month }}</span>
          <span class="cost-bars-amount">{{ money(b.total) }}<span v-if="b.partial" class="cost-bars-partial">{{ t('reporting.costs.project.total_partial') }}</span></span>
          <svg class="cost-bars-svg" viewBox="0 0 100 10" preserveAspectRatio="none" role="img" :aria-label="spoken(b)">
            <rect v-for="s in b.segments" :key="s.part" :x="s.x" :width="s.w" height="10" :fill="costProjectColor(s.part)" data-test="project-bar-part" :data-part="s.part" :data-micros="s.v"><title>{{ partName(s.part) }}: {{ money(s.v) }}</title></rect>
          </svg>
        </li>
      </ul>
    </template>
  </figure>
</template>

<script setup lang="ts">
import { useSpoolApi } from '~/composables/useSpoolApi'
import { costProjectBars, costProjectColor, costProjectOf } from '~/utils/cost-project.mjs'

type View = ReturnType<typeof costProjectOf>
type Bar = ReturnType<typeof costProjectBars>[number]
type ProjectApi = { getTenantCostsProject: (period: { month?: string }, secondCurrency?: string) => Promise<unknown> }

const props = defineProps<{
  /** the closed months of the year, YYYY-MM, oldest first */
  closed: string[]
  /** the month so far, as the page read it */
  current: View
  currency: string
  /** the reader's second currency, '' for the default */
  pick: string
  /** an amount's text, a dash for null */
  money: (v: number | null) => string
}>()
const { t } = useI18n({ useScope: 'global' })

const past = shallowRef<View[]>([])
const state = ref<'loading' | 'ok' | 'error'>('loading')
const bars = computed(() => costProjectBars([...past.value, props.current], props.currency))
const partName = (part: string) => t('reporting.costs.project.part.' + part)
const spoken = (b: Bar) => b.month + ': ' + b.segments.map((s: Bar['segments'][number]) => partName(s.part) + ' ' + props.money(s.v)).join(', ')

let seq = 0
async function load() {
  const mine = ++seq
  state.value = 'loading'
  const api = useSpoolApi() as unknown as ProjectApi
  try {
    const bodies = await Promise.all(props.closed.map((month) => api.getTenantCostsProject({ month }, props.pick)))
    if (mine !== seq) return
    past.value = bodies.map((b) => costProjectOf(b))
    state.value = 'ok'
  } catch {
    if (mine === seq) state.value = 'error'
  }
}
watch(() => [props.closed.join(','), props.pick], () => { void load() }, { immediate: true })
</script>

<style scoped>
.cost-bars { margin: 0; min-width: 0; display: flex; flex-direction: column; gap: 8px; }
.cost-bars-title { font-weight: 600; }
.cost-bars-error { color: var(--color-danger); }
.cost-bars-legend, .cost-bars-rows { list-style: none; margin: 0; padding: 0; display: flex; }
.cost-bars-legend { flex-wrap: wrap; gap: 4px 16px; }
.cost-bars-rows { flex-direction: column; gap: 8px; }
.cost-bars-rows li { display: flex; flex-wrap: wrap; justify-content: space-between; gap: 2px 8px; }
.cost-bars-amount { font-variant-numeric: tabular-nums; }
.cost-bars-partial { margin-inline-start: 8px; color: var(--color-warn); }
.cost-bars-swatch { width: 12px; height: 12px; }
.cost-bars-svg { flex: 0 0 100%; width: 100%; height: 14px; }
</style>
