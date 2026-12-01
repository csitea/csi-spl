<!-- Personal event log (topic 4335f075). SPL-3250 (owner HUM-10, t1
     463d7692, msgs 24316f72 + ac1c95f9): Monitoring -> Events, the page that
     was the Event log rail section (pages/events.vue, which now redirects
     here); same rows, same Clear log, for everyone as before.

     Lists GET /api/v1/auth/events via createEventsClient.
     Signed-out shows the catalogue line and never POSTs. A failed read
     is a sentence, never written back into the journal.

     SPL-3366: sort and filter the rows this page already holds. The list
     call stays limit and before. A hash row stays visible when a filter
     would hide it. Clear log still clears the whole personal log.

     Spec 162 B1: the request and code columns (E1), When as ISO 8601 with
     seconds and the viewer's offset (E7), and Clear log asks first (E2).

     Spec 162 B7 (E5): a box per row and a page box, Gmail-style, with the
     Issues list's pure selection (utils/issues-bulk.ts). The selection holds
     row ids, survives sort and filter, and drops ids no longer held. With a
     row checked EventsBulkBar takes the head actions' place; Delete selected
     asks first, one POST /delete per 200 ids (utils/event-delete.ts).

     SPL-5745 (spec 162 F5): a transport drop coded net.offline or
     net.resumed (composables/errorJournal.mjs) is the network going away,
     not the screen failing: its row says Network and reads muted. A drop
     while online and awake (net.unreachable) stays an error row.

     Spec 162 B8 (E3, E6; SPL-6766): a switch Mine | Workspace | System above
     the table (utils/event-log-scope.mjs). Workspace for the workspace's
     owner or an admin (monitoringStaff), System for an admin of the
     operator workspace (useOperatorPane().visible); with neither, no switch.
     The choice is ?log=workspace|system; a reader not allowed it reads Mine,
     and the hub's 403 is the real gate. The two logs show when, kind, level,
     actor, message and origin; select and Delete selected work there too,
     Clear log stays Mine's. Origin links a topic, an issue or a message's
     topic (utils/event-origin.mjs); a Mine row's route links the same way
     when it names a topic or an issue, a component is plain text.

     Spec 162 T5 (10.6, C42; SPL-6819): System adds an error group's columns,
     the count with its fingerprint (8 hex, 16 on hover), first seen, the
     person (HUM-<n>) and the issue link. A row that is no group
     (logGroupOf: an error.* kind with a fingerprint) leaves them empty, and a
     phone's card drops the empty ones. -->
<template>
  <div class="monitoring-events" data-test="events-page">
    <!-- a desktop's Clear log sits in the Monitoring header row, top right,
         where the old /events page had it (SPL-2093 keeps the phone's at the
         bottom centre, below); client only: the prerendered tab has no rows -->
    <ClientOnly>
      <Teleport to="#monitoring-head-actions" defer>
        <LazyEventsBulkBar
          v-if="signedIn && !phone && bulkOn"
          :count="selected.length"
          :page-state="bulkPage"
          :busy="busy"
          @toggle-page="togglePage"
          @delete="onDeleteSelected"
          @clear="clearSelection"
        />
        <button
          v-else-if="signedIn && !phone && filtersOn"
          type="button"
          class="btn ghost"
          data-test="events-filter-clear"
          @click="clearFilters"
        >{{ t('issues.filter_clear') }}</button>
        <button
          v-if="signedIn && scope === 'mine' && rows.length && !phone && !bulkOn"
          type="button"
          class="btn"
          data-test="events-clear"
          :disabled="busy"
          @click="onClear"
        >{{ t('events.clear') }}</button>
      </Teleport>
    </ClientOnly>
    <div class="events-body">
      <div v-if="signedIn && scopes.length > 1" class="events-scopes" role="group" :aria-label="t('events.scope_label')" data-test="events-scopes">
        <button
          v-for="s in scopes"
          :key="s"
          type="button"
          class="events-scope"
          :class="{ 'events-scope--on': scope === s }"
          :aria-pressed="scope === s ? 'true' : 'false'"
          :data-test="'events-scope-' + s"
          @click="pickScope(s)"
        >{{ t('events.scope.' + s) }}</button>
      </div>
      <p v-if="session.state === 'loading'" class="muted" data-test="events-loading">{{ t('common.loading') }}</p>
      <p v-else-if="!signedIn" class="muted" data-test="events-signed-out">{{ t('events.signed_out') }}</p>
      <p v-else-if="loadError" class="events-error" role="alert" data-test="events-error">{{ t(loadError) }}</p>
      <p v-else-if="loading" class="muted" data-test="events-loading">{{ t('common.loading') }}</p>
      <p v-else-if="!rows.length" class="muted" data-test="events-empty">{{ t('events.empty') }}</p>
      <div v-else class="events-table-wrap">
        <LazyEventsBulkBar
          v-if="phone && bulkOn"
          :count="selected.length"
          :page-state="bulkPage"
          :busy="busy"
          @toggle-page="togglePage"
          @delete="onDeleteSelected"
          @clear="clearSelection"
        />
        <SheetPhoneBar
          v-if="phone"
          ref="phoneBar"
          :columns="sheetColumns"
          :sort="sort"
          :filters="filters"
          prefix="events"
          :sort-words="sortWords"
          :filters-on="filtersOn"
          @sort="onHeaderSort"
          @filter="onFilter"
          @clear="clearFilters"
        />
        <table class="events-table" data-test="events-table">
          <SheetHead :columns="sheetColumns" :sort="sort" :filters="filters" :phone="phone" prefix="events" @sort="onHeaderSort" @filter="onFilter">
            <template #lead>
              <th scope="col" class="events-check-h">
                <input
                  ref="pageBoxEl"
                  type="checkbox"
                  class="events-check__box"
                  data-test="events-select-page"
                  :checked="bulkPage === 'all'"
                  :aria-label="t('events.select_page')"
                  :title="t('events.select_page')"
                  @click="togglePage"
                >
              </th>
            </template>
            <template #lead-filter>
              <th class="events-check-h" />
            </template>
          </SheetHead>
          <tbody v-if="scope === 'mine'">
            <tr v-for="r in mineView" :id="r.id > 0 ? String(r.id) : undefined" :key="r.id" data-test="events-row" :class="{ 'events-row--focus': route.hash === '#' + r.id, 'events-row--network': isNetworkEventCode(r.code) }">
              <td class="events-check" :data-label="t('events.col_select')">
                <input
                  type="checkbox"
                  class="events-check__box"
                  data-test="events-row-check"
                  :checked="selSet.has(String(r.id))"
                  :aria-label="t('events.select_row', { id: r.error_id || String(r.id) })"
                  @click="onCheck(r, $event)"
                >
              </td>
              <td dir="ltr" :data-label="t('events.col_when')"><time :datetime="utcOf(r) || undefined" :title="utcOf(r) || undefined" data-test="events-when">{{ whenOf(r) }}</time></td>
              <td :data-label="t('events.col_id')"><code dir="ltr">{{ r.error_id }}</code></td>
              <td dir="ltr" :data-label="t('events.col_source')">{{ r.source }}</td>
              <td dir="ltr" :data-label="t('events.col_status')">{{ r.status ? String(r.status) : '' }}</td>
              <td :data-label="t('events.col_request')" data-test="events-request"><code v-if="eventRequestText(r)" dir="ltr" :title="r.origin || undefined">{{ eventRequestText(r) }}</code></td>
              <td :data-label="t('events.col_code')" data-test="events-code"><span class="events-code"><span v-if="isNetworkEventCode(r.code)" class="events-network" data-test="events-network" :title="t('events.network_hint')">{{ t('events.network') }}</span><code v-if="r.code" dir="ltr">{{ r.code }}</code><code v-if="r.name" dir="ltr" class="events-code__name">{{ r.name }}</code></span></td>
              <td :data-label="t('events.col_message')" data-test="events-message">{{ r.message }}</td>
              <td :data-label="t('events.col_route')" data-test="events-route"><NuxtLink v-if="mineOrigin(r).to" :to="localePath(mineOrigin(r).to)" data-test="events-origin-link"><code dir="ltr">{{ r.route }}</code></NuxtLink><code v-else dir="ltr">{{ r.route }}</code></td>
            </tr>
          </tbody>
          <tbody v-else>
            <tr v-for="r in logView" :id="String(r.id)" :key="r.id" data-test="events-row" :class="{ 'events-row--focus': route.hash === '#' + r.id, ['events-row--' + r.level]: r.level === 'warn' || r.level === 'error' }">
              <td class="events-check" :data-label="t('events.col_select')">
                <input
                  type="checkbox"
                  class="events-check__box"
                  data-test="events-row-check"
                  :checked="selSet.has(String(r.id))"
                  :aria-label="t('events.select_row', { id: String(r.id) })"
                  @click="onCheck(r, $event)"
                >
              </td>
              <td dir="ltr" :data-label="t('events.col_when')"><time :datetime="utcOf(r) || undefined" :title="utcOf(r) || undefined" data-test="events-when">{{ whenOf(r) }}</time></td>
              <td :data-label="t('events.col_kind')" data-test="events-kind"><span :title="r.kind">{{ kindLabel(r.kind) }}</span></td>
              <td :data-label="t('events.col_level')" data-test="events-level">{{ levelLabel(r.level) }}</td>
              <td :data-label="t('events.col_actor')"><code dir="ltr">{{ r.actor }}</code></td>
              <td :data-label="t('events.col_message')" data-test="events-message">{{ r.message }}</td>
              <td :data-label="t('events.col_origin')" data-test="events-origin"><template v-if="logOrigin(r).ref"><NuxtLink v-if="logOrigin(r).to" :to="localePath(logOrigin(r).to)" :title="t('events.origin_kind.' + logOrigin(r).kind)" data-test="events-origin-link"><code dir="ltr">{{ logOrigin(r).ref }}</code></NuxtLink><code v-else dir="ltr" :title="t('events.origin_kind.' + logOrigin(r).kind)">{{ logOrigin(r).ref }}</code></template></td>
              <template v-if="scope === 'system'">
                <td :class="{ 'events-group--none': !grp(r) }" :data-label="t('events.group_count')" data-test="events-group-n"><span v-if="grp(r)" class="events-group"><span dir="ltr">{{ grp(r)?.n }}</span><code dir="ltr" class="events-group__fp" :title="grp(r)?.fingerprint" data-test="events-group-fp">{{ grp(r)?.fp8 }}</code></span></td>
                <td :class="{ 'events-group--none': !grp(r) }" dir="ltr" :data-label="t('events.group_first_seen')" data-test="events-group-first"><time v-if="grp(r)?.first_at" :datetime="formatIsoTs(grp(r)?.first_at || '') || undefined" :title="formatIsoTs(grp(r)?.first_at || '') || undefined">{{ isoDateTimeOffset(grp(r)?.first_at || '') || grp(r)?.first_at }}</time></td>
                <td :class="{ 'events-group--none': !grp(r)?.human_id }" :data-label="t('events.group_person')" data-test="events-group-person"><code v-if="grp(r)?.human_id" dir="ltr">{{ grp(r)?.human_id }}</code></td>
                <td :class="{ 'events-group--none': !grp(r)?.issue_to }" :data-label="t('events.origin_kind.issue')" data-test="events-group-issue"><NuxtLink v-if="grp(r)?.issue_to" :to="localePath(grp(r)?.issue_to || '')" data-test="events-group-issue-link"><code dir="ltr">{{ grp(r)?.issue_key }}</code></NuxtLink></td>
              </template>
            </tr>
          </tbody>
        </table>
        <p v-if="!view.length" class="muted" data-test="events-no-match">{{ t('release_notes.no_match') }}</p>
        <button
          v-if="nextBefore"
          type="button"
          class="btn ghost"
          data-test="events-load-more"
          :disabled="busy"
          @click="loadMore"
        >{{ t('events.load_more') }}</button>
      </div>
      <!-- SPL-2093 (owner, t1 04d9c246): on a phone Clear log sits at the
           bottom centre, just above the dock; this spacer lets the last card
           scroll clear of it -->
      <div v-if="phone && signedIn && scope === 'mine' && rows.length" class="events-clear-room" aria-hidden="true" />
    </div>
    <PhoneDockButton
      v-if="phone && signedIn && scope === 'mine' && rows.length && !bulkOn"
      data-test="events-clear"
      :disabled="busy"
      @click="onClear"
    >{{ t('events.clear') }}</PhoneDockButton>
    <UiConfirm
      v-if="clearOpen"
      :open="clearOpen"
      :title="t('events.clear_confirm_title')"
      testid="events-clear-confirm"
      :confirm-label="t('events.clear')"
      :busy-label="t('events.clear')"
      :busy="busy"
      :error="clearError ? t(clearError) : ''"
      @update:open="clearOpen = $event"
      @confirm="onConfirmClear"
    >
      <p>{{ t('events.clear_confirm_body', { n: rows.length }) }}</p>
      <p v-if="nextBefore" data-testid="events-clear-confirm-older">{{ t('events.clear_confirm_older') }}</p>
    </UiConfirm>
    <UiConfirm
      v-if="deleteOpen"
      :open="deleteOpen"
      :title="t('events.delete_confirm_title', { n: selected.length })"
      testid="events-delete-confirm"
      :confirm-label="t('events.delete_selected')"
      :busy-label="t('events.delete_selected')"
      :busy="busy"
      :error="deleteError ? t(deleteError) : ''"
      @update:open="deleteOpen = $event"
      @confirm="onConfirmDelete"
    >
      <p>{{ t('events.delete_confirm_body') }}</p>
    </UiConfirm>
  </div>
</template>

<script setup lang="ts">
import { useSessionStore } from '~/stores/session'
import { currentPageSize } from '~/composables/usePageSize'
import { createEventsClient, eventsErrorKey } from '~/utils/event-log.mjs'
import { deleteEventIds, eventsDeleteErrorKey } from '~/utils/event-delete'
import { keepShown, pageState, rangeSelect, toggleAll, toggleKey } from '~/utils/issues-bulk'
import { isoDateTimeOffset } from '~/utils/date-iso-offset.mjs'
import { formatIsoTs } from '~/utils/channel-feed.mjs'
import { scrollRowToTop } from '~/utils/pane-scroll.mjs'
import { eventRowsOf } from '~/utils/event-rows.mjs'
import { eventOrigin, mineOrigin } from '~/utils/event-origin.mjs'
import {
  applyLogSheet,
  emptyLogFilters,
  emptyLogSort,
  logColumnsOf,
  logFiltersActive,
  logGroupOf,
  logKindKey,
  logLevelKey,
  logNextBefore,
  logPresentValues,
  logRowsOf,
  logScopeOf,
  logScopeQuery,
  logScopesFor,
  logSortLabel,
  nextLogSort,
} from '~/utils/event-log-scope.mjs'
import type { LogScope } from '~/utils/event-log-scope.mjs'
import type { LocationQueryRaw } from 'vue-router'
import { monitoringStaff } from '~/utils/monitoring-tabs.mjs'
import { useSpoolApi } from '~/composables/useSpoolApi'
import { isNetworkEventCode } from '~/utils/net-event-code.mjs'
import { usePhone } from '~/composables/useTouchUi'
import {
  EVENT_COLUMNS,
  applyEventSheet,
  emptyEventFilters,
  emptyEventSort,
  eventRequestText,
  eventSortLabel,
  filtersActive as sheetFiltersActive,
  nextEventSort,
  presentValues,
} from '~/utils/event-sheet.mjs'

type EventRow = ReturnType<typeof eventRowsOf>[number]
type LogRow = ReturnType<typeof logRowsOf>[number]
type AnyRow = EventRow | LogRow
type EventSort = { col: string, dir: string }
type LogApi = {
  getLogEvents: (scope: LogScope, q: { limit: number, before: number }) => Promise<unknown>
  deleteLogEvents: (scope: LogScope, ids: number[]) => Promise<unknown>
}
type ScopeResult = { ok: boolean, data: unknown, error: string }

const { t } = useI18n({ useScope: 'global' })
const route = useRoute()
const router = useRouter()
const localePath = useLocalePath()
const session = useSessionStore()
const phone = usePhone()
const client = createEventsClient({ base: useAuthBase() })
const signedIn = computed(() => session.state === 'in')

/* spec 162 B8: which log, from ?log= and who reads (the hub's 403 is the gate) */
const access = useAccessStore()
const operator = useOperatorPane()
const scopes = computed(() => logScopesFor({ staff: monitoringStaff(access.me), operator: operator.visible }))
const scope = computed<LogScope>(() => logScopeOf(route.query, scopes.value))

const rows = ref<AnyRow[]>([])
const nextBefore = ref(0)
const loading = ref(false)
const busy = ref(false)
const loadError = ref('')
const clearOpen = ref(false)
const clearError = ref('')
const sort = ref<EventSort>(emptyEventSort())
const filters = ref<Record<string, string>>(emptyEventFilters())
/* SPL-5276: the head and the phone's bar and sheets are the column sheet's
   (components/SheetHead.vue, SheetPhoneBar.vue), shared with Lanes */
const phoneBar = ref<{ close: () => void } | null>(null)
const sheetColumns = computed(() => (scope.value === 'mine' ? EVENT_COLUMNS : logColumnsOf(scope.value)).map((c) => ({
  col: c.col,
  cls: 'events-col-' + c.col,
  label: t(c.key),
  kind: c.kind as 'text' | 'choice',
  choices: c.kind === 'choice' ? choicesFor(c.col).map((v) => ({ value: v, label: choiceLabel(c.col, v) })) : undefined,
})))

const pinId = computed(() => {
  const hash = decodeURIComponent(String(route.hash || '').replace(/^#/, ''))
  return /^[1-9][0-9]*$/.test(hash) ? hash : ''
})
const sheetOpts = computed(() => ({ sort: sort.value, filters: filters.value, pinId: pinId.value }))
const mineView = computed(() => (scope.value === 'mine' ? applyEventSheet(rows.value as EventRow[], sheetOpts.value) as EventRow[] : []))
const logView = computed(() => (scope.value === 'mine' ? [] : applyLogSheet(rows.value as LogRow[], sheetOpts.value)))
const view = computed<AnyRow[]>(() => (scope.value === 'mine' ? mineView.value : logView.value))
const filtersOn = computed(() => (scope.value === 'mine' ? sheetFiltersActive(filters.value) : logFiltersActive(filters.value)))
const sortWords = computed(() => {
  const bits = scope.value === 'mine' ? eventSortLabel(sort.value) : logSortLabel(sort.value)
  return t('issues_mobile.sort_now', { col: t(bits.colKey), dir: t(bits.dirKey) })
})

/* CLE-77908 (owner, 07b84fd7): stored UTC, shown in the person's own zone for
   this workspace (Settings -> Appearance, else the browser's); the hover and
   the <time datetime> keep the exact UTC instant, ISO 8601 with Z. Spec 162
   E7: the cell carries seconds and the offset; When sorts by eventInstant. */
function rawAt(r: AnyRow) {
  return r.at || ('received_at' in r ? r.received_at : '') || ''
}
function whenOf(r: AnyRow) {
  const raw = rawAt(r)
  return isoDateTimeOffset(raw) || raw
}
function utcOf(r: AnyRow) {
  const raw = rawAt(r)
  return raw ? formatIsoTs(raw) : ''
}

/* a kind or a level the WUI does not know shows as written */
function kindLabel(kind: string) {
  const key = logKindKey(kind)
  return key ? t(key) : kind
}
function levelLabel(level: string) {
  const key = logLevelKey(level)
  return key ? t(key) : level
}
function choiceLabel(col: string, v: string) {
  if (scope.value !== 'mine' && col === 'kind') return kindLabel(v)
  if (scope.value !== 'mine' && col === 'level') return levelLabel(v)
  return v
}
function logOrigin(r: LogRow) {
  return eventOrigin(r.origin_kind, r.origin_ref)
}
/* spec 162 T5: each shown row's error group, read once per page view */
const groups = computed(() => new Map(logView.value.map((r) => [r.id, logGroupOf(r)])))
function grp(r: LogRow) {
  return groups.value.get(r.id) || null
}

function onHeaderSort(col: string) {
  sort.value = scope.value === 'mine' ? nextEventSort(col, sort.value) : nextLogSort(col, sort.value)
}
function onFilter(col: string, value: string) {
  filters.value = { ...filters.value, [col]: value }
}
function clearFilters() {
  filters.value = scope.value === 'mine' ? emptyEventFilters() : emptyLogFilters()
}
function resetSheet() {
  sort.value = scope.value === 'mine' ? emptyEventSort() : emptyLogSort()
  clearFilters()
  if (phoneBar.value) phoneBar.value.close()
}
function choicesFor(field: string): string[] {
  return scope.value === 'mine' ? presentValues(rows.value as EventRow[], field) : logPresentValues(rows.value, field)
}

/* Spec 162 B7 (E5): the selection is row ids as text, in the order checked.
   Sort and filter keep it; a row the page no longer holds leaves it. */
const selected = ref<string[]>([])
const selSet = computed(() => new Set(selected.value))
const bulkOn = computed(() => selected.value.length > 0)
const viewIds = computed(() => view.value.map((r) => String(r.id)))
const bulkPage = computed(() => pageState(selected.value, viewIds.value))
const pageBoxEl = ref<HTMLInputElement | null>(null)
const deleteOpen = ref(false)
const deleteError = ref('')
let checkAnchor = ''
watchEffect(() => { if (pageBoxEl.value) pageBoxEl.value.indeterminate = bulkPage.value === 'some' })
watch(rows, (list) => {
  const next = keepShown(selected.value, list.map((r) => String(r.id)))
  if (next !== selected.value) selected.value = next
})

/* a shift-click checks (or unchecks) the run from the last row clicked, in
   the order shown */
function onCheck(r: AnyRow, ev: MouseEvent) {
  const id = String(r.id)
  const on = !selSet.value.has(id)
  selected.value = ev.shiftKey && checkAnchor
    ? rangeSelect(selected.value, viewIds.value, checkAnchor, id, on)
    : toggleKey(selected.value, id, on)
  checkAnchor = id
}
function togglePage() {
  selected.value = toggleAll(selected.value, viewIds.value)
}
function clearSelection() {
  selected.value = []
  checkAnchor = ''
}

function onDeleteSelected() {
  if (!signedIn.value || busy.value || !bulkOn.value) return
  deleteError.value = ''
  deleteOpen.value = true
}

/* the rows leave on the hub's answer; a failure is a sentence in the
   confirm and its rows stay */
async function onConfirmDelete() {
  if (!signedIn.value || busy.value || !bulkOn.value) return
  busy.value = true
  deleteError.value = ''
  const res = await deleteEventIds(scopeClient(scope.value), selected.value)
  busy.value = false
  if (res.done.length) {
    const gone = new Set(res.done)
    rows.value = rows.value.filter((r) => !gone.has(r.id))
  }
  if (!res.ok) {
    deleteError.value = eventsDeleteErrorKey(res.error)
    return
  }
  deleteOpen.value = false
  /* spec 162 3.1: a Workspace or System delete leaves its log.deleted row */
  if (scope.value !== 'mine') void load()
}

/* spec 162 B8: the Workspace and System logs through the spool client, in
   the events client's answer shape, so load and Delete selected are one path */
function scopeErr(e: unknown) {
  const st = Number((e as { status?: unknown })?.status)
  if (st === 401) return 'unauthenticated'
  return st === 403 ? 'forbidden' : 'unavailable'
}
async function scopeCall(fn: () => Promise<unknown>): Promise<ScopeResult> {
  try {
    return { ok: true, data: await fn(), error: '' }
  } catch (e) {
    return { ok: false, data: null, error: scopeErr(e) }
  }
}
function scopeClient(s: LogScope) {
  if (s === 'mine') return client
  const api = () => useSpoolApi() as unknown as LogApi
  return {
    list: (q: { limit: number, before: number }) => scopeCall(() => api().getLogEvents(s, q)),
    delete: (ids: number[]) => scopeCall(() => api().deleteLogEvents(s, ids)),
  }
}
function loadErrorKey(error: string) {
  return error === 'forbidden' ? 'events.log_forbidden' : eventsErrorKey(error)
}

function pickScope(s: LogScope) {
  if (s === scope.value) return
  void router.replace({ query: logScopeQuery(s, route.query) as LocationQueryRaw, hash: route.hash })
}

async function load(before = 0, append = false) {
  if (!signedIn.value) {
    rows.value = []
    nextBefore.value = 0
    loadError.value = ''
    return
  }
  if (append) busy.value = true
  else loading.value = true
  loadError.value = ''
  /* owner 73c9704c: "use the last 30 entries ... to be quick and nimble" -
     a page of 30, Load more for older (it was 50); SPL-6933: a page is the
     reader's page size, 30 when never picked */
  const s = scope.value
  const q = { limit: currentPageSize(), before }
  const res = s === 'mine' ? await client.list(q) : await scopeClient(s).list(q)
  /* the reader switched logs while this page was on its way */
  if (s !== scope.value) return
  if (!res.ok) {
    loadError.value = loadErrorKey(res.error)
    if (!append) rows.value = []
  } else {
    const page: AnyRow[] = s === 'mine' ? eventRowsOf(res.data) : logRowsOf(res.data)
    rows.value = append ? [...rows.value, ...page] : page
    /* every log pages the same way: the answer's next_before, 0 = no older page */
    nextBefore.value = logNextBefore(res.data)
  }
  loading.value = false
  busy.value = false
}

function loadMore() {
  if (!nextBefore.value || busy.value) return
  void load(nextBefore.value, true)
}

/* Spec 162 E2: one tap used to wipe up to 500 rows; Clear log now asks
   first (UiConfirm), and only its OK POSTs. */
function onClear() {
  if (!signedIn.value || busy.value) return
  clearError.value = ''
  clearOpen.value = true
}

async function onConfirmClear() {
  if (!signedIn.value || busy.value) return
  busy.value = true
  clearError.value = ''
  const res = await client.clear()
  busy.value = false
  if (!res.ok) {
    clearError.value = eventsErrorKey(res.error)
    return
  }
  clearOpen.value = false
  rows.value = []
  nextBefore.value = 0
  resetSheet()
}

/* another log: its own rows, columns, sort, filter and selection */
watch(scope, () => {
  clearSelection()
  busy.value = false
  deleteOpen.value = false
  rows.value = []
  nextBefore.value = 0
  resetSheet()
  if (session.state === 'in') void load()
})

watch(() => session.state, (st) => {
  if (st === 'in') void load()
  else if (st === 'out') {
    rows.value = []
    nextBefore.value = 0
    loadError.value = ''
    clearOpen.value = false
    deleteOpen.value = false
    resetSheet()
  }
}, { immediate: true })

function revealEvent() {
  const hash = decodeURIComponent(String(route.hash || '').replace(/^#/, ''))
  if (!/^[1-9][0-9]*$/.test(hash)) return
  nextTick(() => {
    const el = document.getElementById(hash)
    const scroller = el?.closest<HTMLElement>('.feed-body')
    if (el && scroller) scrollRowToTop(scroller, el)
  })
}
watch(view, () => revealEvent())
watch(() => route.hash, () => revealEvent())
</script>

<style scoped>
.monitoring-events { min-width: 0; max-width: 100%; }
/* SPL-2093: the phone's Clear log is components/PhoneDockButton.vue */
.events-clear-room { height: calc(var(--tap, 44px) + 16px); }
.events-error {
  margin: 0;
  color: var(--color-danger);
  overflow-wrap: anywhere;
}
.events-table-wrap {
  max-width: 100%;
  min-width: 0;
  overflow-x: auto;
}
.events-table {
  width: 100%;
  table-layout: fixed;
  border-collapse: collapse;
  font-size: 0.875rem;
}
/* SPL-2120 (owner HUM-10, t1 28559e83 msg 68dd229e): the events alternate a
   lighter and a darker row, on a phone each card; the focused one (#<id>)
   keeps its selected fill over the shade. The filter row is a thead row, so
   the alternate fill stays on the body rows. */
.events-table tbody tr:nth-child(even) { background: var(--color-row-alt); }
.events-table tbody tr.events-row--focus { background: var(--color-selected); }
.events-table :deep(th),
.events-table td {
  text-align: start;
  padding: 0.4rem 0.6rem;
  border-bottom: 1px solid var(--color-border);
  overflow-wrap: anywhere;
  vertical-align: top;
}
/* the names and filter row are SheetHead.vue's cells: :deep reaches them */
.events-table :deep(th) {
  font-size: 0.75rem;
  font-weight: 600;
  color: var(--color-muted);
  text-transform: uppercase;
  letter-spacing: 0.04em;
}
.events-table code {
  font-family: var(--font-mono);
  font-size: 0.8125rem;
}
/* the code cell: the code, then the error name on a second line */
.events-code { display: flex; flex-direction: column; min-width: 0; }
.events-code__name { color: var(--color-muted); }
/* SPL-5745: a network row (offline, or the tab was asleep) is no failure */
.events-network {
  align-self: flex-start;
  padding: 0 0.4rem;
  border: 1px solid var(--color-border);
  border-radius: var(--radius-sm);
  color: var(--color-muted);
}
.events-table tbody tr.events-row--network td { color: var(--color-muted); }
/* SPL-6065 (owner HUM-10, t1 6faa2976): the Request column takes twice the
   eighth it had, the other seven share the rest, so a long request wraps to
   a few lines instead of a dozen and the rows come out about the same height.
   The fixed layout sizes columns from the head row; a phone hides it. */
.events-table :deep(th.events-col-request) { width: 25%; }
/* spec 162 B7: the box column, before When */
.events-table :deep(.events-check-h),
.events-table td.events-check { width: 2.25rem; }
.events-check__box {
  width: 18px;
  height: 18px;
  margin: 0;
  accent-color: var(--color-accent);
  cursor: pointer;
}
.events-table-wrap .btn { margin-top: 0.75rem; }
/* spec 162 B8: the scope switch, one segmented control above the table */
.events-scopes {
  display: inline-flex;
  margin: 0 0 0.75rem;
  border: 1px solid var(--color-border);
  border-radius: var(--radius-md);
  overflow: hidden;
}
.events-scope {
  min-height: 2rem;
  padding: 0.25rem 0.9rem;
  border: 0;
  background: transparent;
  color: inherit;
  font: inherit;
  font-size: 0.875rem;
  cursor: pointer;
}
.events-scope + .events-scope { border-inline-start: 1px solid var(--color-border); }
.events-scope--on {
  background: var(--color-selected);
  font-weight: 600;
}
.events-scope:focus-visible { outline: var(--focus-ring-w) solid var(--focus-ring); outline-offset: -2px; }
.events-table tbody tr.events-row--warn td:nth-child(4) { color: var(--color-warn); font-weight: 600; }
.events-table tbody tr.events-row--error td:nth-child(4) { color: var(--color-danger); font-weight: 600; }
/* spec 162 T5: the group's narrow columns; the count over its fingerprint */
.events-table :deep(th.events-col-n),
.events-table :deep(th.events-col-person),
.events-table :deep(th.events-col-issue) { width: 6.5rem; }
.events-group { display: flex; flex-direction: column; min-width: 0; }
.events-group__fp { color: var(--color-muted); }
/* SPL-993: on a phone each event is a card - its label beside each value,
   the column headers (still in the DOM for readers) visually hidden - so six
   columns never squeeze into one letter per line or widen the page. */
@media (max-width: 600px) {
  .events-table,
  .events-table tbody,
  .events-table tr,
  .events-table td { display: block; }
  .events-table thead {
    position: absolute;
    width: 1px;
    height: 1px;
    overflow: hidden;
    clip-path: inset(50%);
    white-space: nowrap;
  }
  .events-table tr {
    padding: 0.5rem 0.75rem;
    margin-bottom: 0.5rem;
    border: 1px solid var(--color-border);
    border-radius: var(--radius-md);
  }
  .events-table td {
    display: grid;
    grid-template-columns: 6.5rem minmax(0, 1fr);
    gap: 0.5rem;
    padding: 0.2rem 0;
    border-bottom: 0;
  }
  .events-table td::before {
    content: attr(data-label);
    font-size: 0.75rem;
    font-weight: 600;
    color: var(--color-muted);
    text-transform: uppercase;
    letter-spacing: 0.04em;
  }
  .events-table-wrap { overflow-x: visible; }
  .events-table-wrap .btn { min-height: var(--tap, 44px); }
  /* the card's box row spans the card; a bigger box for a thumb */
  .events-table td.events-check { width: auto; align-items: center; }
  .events-check__box { width: 24px; height: 24px; }
  .events-scope { min-height: var(--tap, 44px); }
  /* a card shows only the group fields its row has */
  .events-table td.events-group--none { display: none; }
}
</style>
