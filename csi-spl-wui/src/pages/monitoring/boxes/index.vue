<!-- SPL-1991: Monitoring -> Boxes (v1). A list over the roster
     (utils/box-rows.mjs, machines only), each row opening the box's card at
     /monitoring/boxes/<id>.

     SPL-2075 (owner HUM-10, t1 dbf2f39b, msg fd5a2bf4): what the old Boxes
     section's list had comes here before its icon goes: a filter on id/tag,
     the count, and the rows grouped Online / Offline, so a fleet stays
     readable.

     SPL-2031 (owner HUM-10, t1 dbf2f39b, d8f64bc3 / d4cdda5f / 22472356 /
     6cab186b): under each row its system facts (MonitoringBoxFacts), and
     above the list the admins' Allocation (MonitoringAllocation), all
     read-only, each set value "(planned)". A block on this tab, not a tab of
     its own: the allocation is per box (band, place in the order), so one
     fleet-load read serves the block and every row. Both are lazy chunks;
     the allocation shows only when GET /v1/operator/fleet-load answers (the
     operator admins, as Settings -> Fleet load).

     SPL-3399 (owner HUM-10, t1 fb9b6e4b, msgs f9e50fae + 56f0fd00): each
     box's card carries the anchor #box-<id>; the agent card's Box links
     here with it, and the list scrolls to that card and marks it.

     Spec 071 7.4.1 (SPL-6239 row T9; owner HUM-10, t1 78f0138c, msg
     f87c349b): above the cards, one summary table, one row per box of this
     workspace (BoxSummaryTable), from the same box-stats read the cards use;
     the cards below stay as they are (option A, poll c9db41d2 open).

     Spec 071 7.6.4 + 8.5 (row T15): the table's header carries the Refresh
     button (BoxRefreshButton, tenant.settings only); its answer folds into
     the same samples (mergeBoxRefresh), so the table and the cards update
     in place, a stale box keeps its last row with the stale mark, and the
     snapshots the read serves are kept for the live snapshot (row T16a).

     Spec 071 8.5 item 2 (SPL-6318 row T16a): each box card with a sample
     carries its live snapshot (BoxLiveSnapshot: htop header, df -P mounts,
     du top 10) from those rows and snapshots, so a Refresh redraws it too.

     Spec 071 8.5 item 3 (SPL-6318 row T16b): the live boxes lead the page;
     the admins' Allocation moves below every box card, inside a collapsed
     "Configured targets & allocation (planned, not live)" block. -->
<template>
  <div ref="listEl" class="monitoring-list" data-test="monitoring-boxes">
    <p v-if="rows.length === 0 && fleetRoster.boxes.length === 0" class="muted monitoring-empty" data-test="monitoring-boxes-empty">{{ t('boxes.none') }}</p>
    <template v-if="rows.length + fleetRoster.boxes.length > 0">
      <input
        v-model="filter"
        class="boxes-filter"
        type="search"
        data-test="boxes-filter"
        :placeholder="t('boxes.filter')"
        :aria-label="t('boxes.filter')"
      >
      <p class="muted boxes-count" data-test="boxes-count">{{ t('boxes.count', { count: shown.length + foreignShown.length }) }}</p>
      <p v-if="shown.length + foreignShown.length === 0" class="muted monitoring-empty" data-test="boxes-no-match">{{ t('boxes.no_match') }}</p>
    </template>
    <BoxSummaryTable v-if="summary.length" :rows="summary" :readings="statsReadable">
      <template v-if="canRefresh" #actions>
        <BoxRefreshButton @answer="onRefresh" />
      </template>
    </BoxSummaryTable>
    <template v-for="g in groups" :key="g.key">
      <div v-if="g.rows.length" class="boxes-group" :data-test="'boxes-group-' + g.key">
        <p class="boxes-group__head muted">{{ g.label }} <span class="boxes-group__n">{{ g.rows.length }}</span></p>
        <div
          v-for="b in g.rows"
          :id="'box-' + b.id"
          :key="b.id"
          class="monitoring-box"
          :class="{ 'monitoring-box--target': b.id === target }"
          data-test="monitoring-box"
          :data-box="b.id"
          :data-target="b.id === target ? '1' : undefined"
        >
          <div class="nav-row">
            <NuxtLink
              class="nav-item"
              :data-key="b.id"
              :data-online="b.online ? '1' : '0'"
              :to="localePath('/monitoring/boxes/' + encodeURIComponent(b.id))"
            >
              <UiIcon name="server" :size="20" />
              <span class="dot" :class="{ on: b.online }" />
              <span class="label">{{ b.tag }}</span>
            </NuxtLink>
            <LazyBoxSeatCounts :box="b" />
          </div>
          <p
            v-if="fleetRoster.alsoSeated[b.id]"
            class="muted boxes-seated"
            data-test="boxes-also-seated"
            :title="seatNames(b.id)"
          >{{ t('boxes.also_seated', { count: fleetRoster.alsoSeated[b.id].length }) }}</p>
          <div v-if="statsReadable && latestByBox[b.id]" class="boxes-live">
            <BoxLiveSnapshot :row="latestByBox[b.id]" :snapshot="snapshots[b.id] || null" />
          </div>
          <MonitoringBoxFacts :box="b.id" :detail="roster.boxes[b.id] || null" :stat="latestByBox[b.id] || null" :view="fleet" />
        </div>
      </div>
    </template>
    <div v-for="g in foreign" :key="'ws-' + g.workspace" class="boxes-group" data-test="boxes-group-workspace" :data-workspace="g.workspace">
      <p class="boxes-group__head muted">{{ t('agents.workspace_group', { name: g.name }) }} <span class="boxes-group__n">{{ g.rows.length }}</span></p>
      <div v-for="b in g.rows" :key="g.workspace + '/' + b.id" class="monitoring-box" data-test="monitoring-box" :data-box="b.id" :data-workspace="b.workspace">
        <div class="nav-row">
          <span class="nav-item" :data-key="b.id" :data-online="b.online ? '1' : '0'">
            <UiIcon name="server" :size="20" />
            <span class="dot" :class="{ on: b.online }" />
            <span class="label">{{ boxTag(b.id) }}</span>
          </span>
        </div>
        <p class="muted boxes-seated" data-test="boxes-foreign-agents">{{ b.agents.map((a) => a.id).join(', ') }}</p>
      </div>
    </div>
    <details v-if="fleet" class="boxes-configured" data-test="boxes-configured">
      <summary class="boxes-configured__head" data-test="boxes-configured-summary">{{ t('monitoring.alloc.configured') }}</summary>
      <MonitoringAllocation v-if="fleet" :view="fleet" :split="split" />
    </details>
  </div>
</template>

<script setup lang="ts">
import { useRosterStore } from '~/stores/roster'
import { useAccessStore } from '~/stores/access'
import { useFleetRosterStore } from '~/stores/fleet-roster'
import { boxRows, boxTag, filterBoxes } from '~/utils/box-rows.mjs'
import { byWorkspace, filterForeignBoxes } from '~/utils/fleet-roster.mjs'
import { boxSnapshotsOf, boxStatsOf, mergeBoxRefresh } from '~/utils/box-resources.mjs'
import { boxSummaryRows } from '~/utils/box-summary.mjs'
import BoxSummaryTable from '~/components/BoxSummaryTable.vue'
import BoxRefreshButton from '~/components/BoxRefreshButton.vue'
import BoxLiveSnapshot from '~/components/BoxLiveSnapshot.vue'
import type { BoxRefreshState, BoxSnapshot, BoxStat } from '~/utils/box-resources.mjs'
import { fleetLoadReadable, normalizeFleetLoad } from '~/utils/fleet-load.mjs'
import type { FleetLoadView } from '~/utils/fleet-load.mjs'
import { normalizeTenantSettings } from '~/utils/tenant-settings.mjs'
import { useSpoolApi } from '~/composables/useSpoolApi'

const MonitoringAllocation = defineAsyncComponent(() => import('@/components/MonitoringAllocation.vue'))
const MonitoringBoxFacts = defineAsyncComponent(() => import('@/components/MonitoringBoxFacts.vue'))

type MonitoringApi = {
  getFleetLoad: () => Promise<unknown>
  getTenantSettings: () => Promise<unknown>
  boxStats: (opts?: { box?: string, since?: string }) => Promise<unknown>
}

const { t } = useI18n({ useScope: 'global' })
const localePath = useLocalePath()
const roster = useRosterStore()
const rows = computed(() => boxRows(roster.people, roster.boxes))
const filter = ref('')
const shown = computed(() => filterBoxes(rows.value, filter.value))
/* spec 153 3.18 (SPL-4786): the operator's list also holds the boxes the
   other workspaces have on their own, one group per workspace after its own
   (no card: the box card reads this workspace); its own box seated in other
   workspaces too says in how many (their names on hover) */
const fleetRoster = useFleetRosterStore()
const foreignShown = computed(() => filterForeignBoxes(fleetRoster.boxes, filter.value))
const foreign = computed(() => byWorkspace(foreignShown.value))
const seatNames = (id: string) => (fleetRoster.alsoSeated[id] || []).map((w) => w.workspaceName).join(', ')
const groups = computed(() => [
  { key: 'online', label: t('people.online'), rows: shown.value.filter((b) => b.online) },
  { key: 'offline', label: t('people.offline'), rows: shown.value.filter((b) => !b.online) },
])

/* #box-<id>: scroll to that card once it is drawn (the roster may answer
   after mount), and mark it; a new hash jumps again. The lazy blocks above
   it (other boxes' facts) arrive later and push it down, so
   for SETTLE_MS a resize of the list scrolls it back, until the reader
   scrolls on their own. */
const SETTLE_MS = 3000
const route = useRoute()
const listEl = ref<HTMLElement | null>(null)
const target = computed(() => {
  const m = /^#box-(.+)$/.exec(route.hash || '')
  if (!m) return ''
  try { return decodeURIComponent(m[1]) } catch { return m[1] }
})
let jumped = ''
let settleUntil = 0
function scrollToTarget() {
  document.getElementById('box-' + target.value)?.scrollIntoView({ block: 'start' })
}
function jumpToTarget() {
  const id = target.value
  if (!id || jumped === id || !document.getElementById('box-' + id)) return
  jumped = id
  settleUntil = Date.now() + SETTLE_MS
  scrollToTarget()
}
function stopSettle() { settleUntil = 0 }
const READER_SCROLL = ['wheel', 'touchstart', 'keydown'] as const
let settle: ResizeObserver | null = null
onMounted(() => {
  watch([target, () => rows.value.length], () => { void nextTick(jumpToTarget) }, { immediate: true })
  settle = new ResizeObserver(() => { if (Date.now() < settleUntil) scrollToTarget() })
  if (listEl.value) settle.observe(listEl.value)
  for (const ev of READER_SCROLL) window.addEventListener(ev, stopSettle, { passive: true })
})
onUnmounted(() => {
  settle?.disconnect()
  for (const ev of READER_SCROLL) window.removeEventListener(ev, stopSettle)
})

const fleet = ref<FleetLoadView | null>(null)
const split = ref<Record<string, number> | null>(null)
const access = useAccessStore()
const stats = ref<BoxStat[]>([])
/* each box's newest sample, once per read (a card reads it three times) */
const latestByBox = computed(() => {
  const out: Record<string, BoxStat> = {}
  for (const r of stats.value) if (r && r.box && (!out[r.box] || String(r.at) > String(out[r.box].at))) out[r.box] = r
  return out
})
/* spec 071 7.4.1: the table's readings are drawn for audit.read only, the
   box-stats read's own rule; until /v1/view/me says so, Box only */
const statsReadable = ref(false)
const summary = computed(() => boxSummaryRows(groups.value.flatMap((g) => g.rows), stats.value, states.value))
/* spec 071 7.5: Refresh makes every box work, an operator action:
   tenant.settings (biz_owner, admin) */
const canRefresh = ref(false)
const snapshots = ref<Record<string, BoxSnapshot>>({})
const states = ref<Record<string, BoxRefreshState>>({})
function onRefresh(answer: unknown) {
  const m = mergeBoxRefresh(stats.value, snapshots.value, answer)
  stats.value = m.rows
  snapshots.value = m.snapshots
  states.value = m.states
}

/* three reads, each on its own: a 403 or a hub without the route hides
   only its part (the hub's 403 is the gate, as on the settings pages) */
onMounted(() => {
  const api = useSpoolApi() as unknown as MonitoringApi
  void fleetRoster.load()
  /* SPL-4451: only a reader /v1/view/me may name the operator admin */
  void access.ensure().then(async (me) => {
    if (!fleetLoadReadable(me)) return
    fleet.value = normalizeFleetLoad(await api.getFleetLoad())
    try {
      split.value = { ...normalizeTenantSettings(await api.getTenantSettings()).agentSplit }
    } catch { split.value = null }
  }).catch(() => { fleet.value = null })
  /* SPL-4451 (row 5's box-stats lines): the hub reads box stats for
     audit.read only; a reader /v1/view/me names without it is not read */
  void access.ensure().then(async () => {
    if (!access.can('audit.read')) return
    statsReadable.value = true
    canRefresh.value = access.can('tenant.settings')
    const body = await api.boxStats({ since: '1h' }) as { rows?: unknown[], snapshots?: unknown } | null
    stats.value = boxStatsOf(body).rows
    snapshots.value = boxSnapshotsOf(body)
  }).catch(() => { stats.value = [] })
})
</script>

<style scoped>
.monitoring-list { display: flex; flex-direction: column; gap: 8px; }
.monitoring-box { border-bottom: 1px solid var(--color-border); min-width: 0; scroll-margin-top: 8px; }
/* SPL-3399: the card #box-<id> named (from an agent's Box link) */
.monitoring-box--target {
  background: color-mix(in srgb, var(--color-accent) 12%, transparent);
  box-shadow: inset 3px 0 0 var(--color-accent);
  border-radius: var(--radius-sm);
}
/* BoxSeatCounts sits on a second line under the name (absolute), as in the
   sidebar, whose row rules are scoped to ChannelSidebar */
.monitoring-box .nav-row { position: relative; }
/* SPL-2083/SPL-2228: every row starts at the left edge, icon, dot and name at
   one x on every row whatever the name's length; a long name wraps inside its
   row. Without it a row is centred (e2e monitoring-boxes-align, red control). */
.monitoring-box .nav-row > .nav-item { padding-bottom: 20px; display: flex; justify-content: flex-start; }
/* SPL-2075: the old Boxes list's filter, count and status groups */
.boxes-filter {
  width: 100%; box-sizing: border-box; margin: 4px 0 0;
  padding: 5px 8px; font: inherit; font-size: 0.8125rem;
  color: var(--color-fg); background: var(--color-surface);
  border: 1px solid var(--color-border); border-radius: var(--radius-sm);
}
.boxes-count { margin: 0; font-size: 0.6875rem; }
.boxes-group { display: flex; flex-direction: column; gap: 8px; }
.boxes-group__head { margin: 6px 0 0; font-size: 0.6875rem; text-transform: uppercase; letter-spacing: 0.04em; }
.boxes-group__n { opacity: 0.7; }
.boxes-live { padding: 0 8px 8px 36px; min-width: 0; }
@media (max-width: 480px) { .boxes-live { padding-inline-start: 8px; } }
.boxes-seated { margin: 0 0 6px; padding: 0 8px 0 36px; font-size: 0.6875rem; overflow-wrap: anywhere; }
/* spec 071 8.5 item 3: the configured targets, collapsed, under the boxes */
.boxes-configured { margin-top: 8px; min-width: 0; }
.boxes-configured__head { cursor: pointer; padding: 6px 0; font-size: 0.85rem; font-weight: 600; color: var(--color-muted); }
.boxes-configured[open] > .boxes-configured__head { margin-bottom: 8px; }
@media (max-width: 820px) { .boxes-configured__head { padding: 12px 0; } }
</style>
