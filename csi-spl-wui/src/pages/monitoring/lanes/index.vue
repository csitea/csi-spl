<!-- Spec 153 3.2 (build row B4, SPL-3215; owner HUM-10, prd t1 5e7b15c9,
     msgs 5949d68e and 5c7d1395): Monitoring -> Lanes, the fleet's active
     lanes from GET /v1/operator/fleet-lanes (B3). One row per lane: the
     agent id@box, its kind, the scope, the discussion (linked to /t/<uuid>
     when it is this workspace's topic), the issue keys (linked), when the
     row was written and the last token minute, and the workspace the row
     belongs to (3.8, SPL-3818), the first column since 3.36 (SPL-6996),
     with the scope last. Newest write first, as the hub sends
     it. An admin of the operator workspace reads every lane; a
     workspace's owner or admin (3.6, row B6, SPL-3229) reads the lanes on
     its own topics from GET /v1/view/lanes: the page asks the fleet route
     while the operator console shows (or is not known yet) and, once it
     answers 403, the workspace route for the rest of the page's life. The
     tab shows to those two and to the operator workspace's product owner, who
     reads the fleet route (SPL-5181; utils/monitoring-tabs.mjs); anyone else
     reaching the URL sees the hub's 403 as a sentence, never a table.
     Refresh (P4): every 60 s while the browser tab is visible (a hidden tab
     makes no call; it catches up when shown), plus a Refresh button, with
     the age of the last answer: amber after 90 s, red after 180 s.
     Sort and filter (SPL-3887; owner HUM-10, t1 31f6f470, msgs 1eedefed and
     08b25696): the Issues sheet's controls. A column name sorts by that
     column (▲, ▼, then back to the hub's order; components/SheetSortButton.vue),
     the row under the names filters by box, vendor, state, age and text, and
     Clear filters resets them. Both survive the minute's refresh.
     Box (SPL-4458; owner HUM-10, t1 0acd4eaa, msg 97453531): the box a lane
     works on is its own column after the agent, sortable, its select under
     it; the workspace route sends no box, so the cell is a dash there.
     Prio (3.14, SPL-4727; owner HUM-10, t1 0d0bc34c, msgs 136f2e49 and
     c78812f2): the lane's prio, the highest among its issues (1 highest),
     is the 3rd column, sortable like the others; a lane with no issue
     shows a dash and sorts last.
     Workspace filter (SPL-4705; owner HUM-10, t1 0ea86216, msg c50a260f):
     a select under the Workspace column offering the answer's workspaces
     by name and matching on the row's id; it also offers every workspace
     of the viewer, the top-left switcher's list (SPL-8706; owner HUM-10,
     t1 593d3c3c, msg 4d0cb15d): one with no lane filters to an empty sheet. Column order (3.36, SPL-6996;
     owner HUM-10, t1 5b4dde68, msgs d9cca925 and 53805809): Workspace is
     the first column and Scope the last (it was 3.13's "stays last").
     Deep link (3.9, SPL-4206; owner HUM-10, t1 fb9b6e4b, msg 470ae116): a
     lane on the agent card opens this page at ?lane=<id@box>; that row is
     marked selected and scrolled into view once it is in the answer.
     Shareable list (3.15, SPL-4729; owner HUM-10, t1 0a730c21, msg
     ea87c5c1): the sort and the filter row live in the address
     (utils/monitoring-lanes-url.mjs, composables/useSheetListUrl.ts), so a
     copied URL opens the same list.
     A change replaces the address, never adds a history entry; a default
     writes no parameter; Clear filters drops them; ?lane= stays. The first
     answer sets back to All a box, vendor, state or workspace it does not
     offer: a member reads the workspace route, which sends no box, so an
     operator's link with a box shows the member's lanes, never a false
     empty list.
     Id links (SPL-4798; owner HUM-10, t1 0c2d08a2, msg ea369ab0): the
     discussion (a topic uuid, a dispatch-<topic8> task), the issue keys and
     the origin issue link through the one `type:id` renderer
     (composables/useLaneLinks.ts -> utils/note-links.mjs), on the workspace
     host they belong to, at render time; `unknown` and an id with no known
     host stay text.
     Like the Event log (SPL-5276; owner HUM-10, t1 e1e97af9, msgs 7ccb6bfa
     and 2dedcc73: "Sorting and filtering in lanes should behave exactly as
     sorting and filtering for the event log", "the refresh button should be
     in the same place where the clear lock button is"): the sheet is the
     Event log's (components/SheetHead.vue, SheetPhoneBar.vue,
     utils/column-sheet.mjs). On a desktop each name sorts (▲, ▼, then the
     hub's order) and the row under the names holds one filter per column; on
     a phone a bar shows the sort in words and opens a Sort and a Filters
     sheet. Clear filters shows while a filter is on, before the last action.
     Refresh takes Clear log's place: the right end of the tabs' row on a
     desktop, the bottom centre above the dock on a phone
     (components/PhoneDockButton.vue).
     One view of the queue (3.31, SPL-6817; owner HUM-10, t1 e3ea5f2a, msgs
     8d7bc6e7, be086799, 0e6807c8, 3d965dcf "Lanes is the only view"): a
     queued request is a row with no agent yet, its Position n/total the
     placer's (sortable, in the URL as every column); its Prio is a 1..5
     control for whoever may set its discussion's priority today (the hub's
     prio_set; the call is PUT /v1/topics/{discussion}/priority, as the
     topic's own chooser), and after the save the table is read again, so the
     row shows its new place. A read-only queued prio says why in its title.
     A queued row whose discussion is another workspace's topic is the same
     control for an admin of the operator workspace (SPL-8677, prio_via ask):
     it sets the request's own priority, PUT
     /v1/operator/fleet-asks/{ask_id}/priority.
     A live row's Prio is the same control (3.34, SPL-6994; owner HUM-10, t1
     202514b9, msgs c25f5951 and 9053d274): its topic's priority, which the
     hub follows to the lane's issues; when another issue keeps the lane
     higher, the note names it. A role seat (always 1) and a lane with no
     topic stay read only, their title says why. With no sort in the address
     the table shows Prio ascending, 1 first (3.34, msg 72f12378).
     Done and feature (3.32, SPL-6827; owner HUM-10, t1 e3ea5f2a, msg
     97314c6b: "... get done and result into features"): a lane that ended
     within the Ended window (none the default [3.37], 24 h, 72 h, 7 days; the
     address keeps it as ?ended=<hours>) stays a row after the queue, at
     feature, done or ended. Landed links its commit's release note
     (/releases/<sha>), Release the version that carries it
     (/releases/<version>). -->
<template>
  <div class="monitoring-lanes" data-test="lanes-page">
    <!-- 3.16 (SPL-4730; owner HUM-10, t1 3238db2c, msg 2dd25d62): the age,
         Clear filters and Refresh sit on the tabs' row, on the right
         (monitoring.vue #monitoring-head-actions); client only, as Events'
         Clear log: the prerendered tab has no answer yet. SPL-5276: in the
         Event log's order, Clear filters (desktop, a filter on) and then
         Refresh last, where Clear log is; a phone's Refresh is at the
         bottom centre, as its Clear log -->
    <ClientOnly>
      <Teleport to="#monitoring-head-actions" defer>
        <span v-if="view" class="ln-age" :data-stale="stale" data-test="lanes-age">{{ t('monitoring.tokens.updated', { n: lag }) }}</span>
        <button v-if="view && view.lanes.length && !phone && filtersCustomized" type="button" class="btn ghost" data-test="lanes-filter-clear" @click="clearFilters()">{{ t('issues.filter_clear') }}</button>
        <button v-if="!phone" type="button" class="btn ln-refresh" :aria-busy="busy ? 'true' : 'false'" :disabled="busy" data-test="lanes-refresh" @click="refresh()">
          <UiIcon name="refresh" class="mh-icon" /><span class="mh-label">{{ t('monitoring.tokens.refresh') }}</span>
        </button>
      </Teleport>
    </ClientOnly>
    <!-- the red stale line and "shown n of total" stay above the table, a row only while one shows -->
    <div v-if="view && (stale === 'red' || (view.lanes.length && filtered))" class="ln-head">
      <span v-if="stale === 'red'" class="ln-stale" role="status" data-test="lanes-stale-red">{{ t('monitoring.lanes.stale_red') }}</span>
      <span v-if="view.lanes.length && filtered" class="ln-age" role="status" data-test="lanes-shown">{{ t('monitoring.lanes.shown', { n: rows.length, total: view.lanes.length }) }}</span>
    </div>
    <!-- 3.41 (SPL-9611): once per box whose newest report is stale; gone with the answer that has a fresh one -->
    <div v-if="view && view.silent.length" class="ln-silent" role="status" data-test="lanes-silent">
      <p v-for="b in view.silent" :key="b.box" :data-box="b.box" data-test="lanes-silent-box">{{ t('monitoring.lanes.box_no_report', { box: b.box, time: boxReportTime(b.reportedAt, view.asOf) }) }}</p>
    </div>
    <!-- 3.32: the ended lanes' window; the workspace route sends none -->
    <label v-if="view && state !== 'forbidden' && !lanesRead.own" class="ln-ended" data-test="lanes-ended">
      <span>{{ t('monitoring.lanes.ended_label') }}</span>
      <select :value="ended" data-test="lanes-ended-select" @change="setEnded(($event.target as HTMLSelectElement).value)">
        <option v-for="h in LANES_ENDED_CHOICES" :key="h" :value="h">{{ h === '0' ? t('monitoring.lanes.ended_none') : t('monitoring.lanes.ended_hours', { n: Number(h) }) }}</option>
      </select>
    </label>
    <p v-if="prioNote" class="ln-prio-note" :class="{ 'ln-error': prioFailed }" role="status" data-test="lanes-prio-note">{{ prioNote }}</p>

    <p v-if="state === 'loading' && !view" class="muted" data-test="lanes-loading">{{ t('monitoring.lanes.loading') }}</p>
    <p v-else-if="state === 'forbidden'" class="ln-error" data-test="lanes-forbidden">{{ t('monitoring.lanes.forbidden') }}</p>
    <p v-else-if="state === 'error' && !view" class="ln-error" data-test="lanes-error">
      {{ t('monitoring.lanes.error') }}
      <button type="button" class="btn" data-test="lanes-retry" @click="refresh()">{{ t('monitoring.tokens.retry') }}</button>
    </p>

    <template v-if="view && state !== 'forbidden'">
      <p v-if="view.lanes.length === 0" class="muted" data-test="lanes-empty">{{ t('monitoring.lanes.empty') }}</p>
      <div v-else class="ln-table-wrap">
        <SheetPhoneBar
          v-if="phone"
          :columns="sheetColumns"
          :sort="shownSort"
          :filters="filters"
          prefix="lanes"
          :sort-words="sortWords"
          :filters-on="filtersCustomized"
          @sort="toggleSort"
          @filter="onFilter"
          @clear="clearFilters"
        />
        <table class="ln-table" :aria-label="t('monitoring.lanes.table_label')" data-test="lanes-table">
          <SheetHead :columns="sheetColumns" :sort="shownSort" :filters="filters" :phone="phone" prefix="lanes" @sort="toggleSort" @filter="onFilter" />
          <tbody>
            <tr v-if="rows.length === 0">
              <td :colspan="sheetColumns.length" class="muted" data-test="lanes-no-match">{{ t('monitoring.lanes.no_match') }}</td>
            </tr>
            <tr
              v-for="l in rows"
              :key="laneRowKey(l)"
              class="ln-row"
              data-test="lanes-row"
              :data-agent="l.agentId || undefined"
              :data-ask="l.askId || undefined"
              :data-lane="laneName(l)"
              :data-selected="laneName(l) === selectedLane ? '1' : undefined"
              :aria-current="laneName(l) === selectedLane ? 'true' : undefined"
              @contextmenu="openHoldMenu(l, $event)"
            >
              <!-- 3.36 (SPL-6996): the workspace first, the scope last -->
              <td class="ln-ws" :title="l.workspace || undefined" data-test="lanes-workspace">{{ l.workspaceName || DASH }}</td>
              <!-- 3.20 (SPL-4810): the lane opens in a dialog, its console at the end -->
              <th scope="row" class="ln-id" data-test="lanes-agent">
                <button v-if="l.agentId" type="button" class="ln-open" :title="t('monitoring.lanes.console.open_title')" data-test="lanes-open" @click="openLane(l)">{{ laneName(l) }}</button>
                <span v-else-if="l.brief" class="ln-mono" data-test="lanes-brief">{{ l.brief }}</span>
                <span v-else class="muted">{{ DASH }}</span>
              </th>
              <td class="ln-box" data-test="lanes-box">{{ l.box || DASH }}</td>
              <td class="ln-prio-cell" data-test="lanes-priority" :data-priority="l.priority || undefined" :data-priority-source="l.prioritySource || undefined" :data-prio-lock="l.prioLock || undefined" :title="prioTitle(l)">
                <select
                  v-if="lanePrioSettable(l)"
                  class="ln-prio-set"
                  :class="'ln-prio--' + l.priority"
                  :value="l.priority || 3"
                  :disabled="!!prioSaving"
                  :aria-label="t(lanePrioViaAsk(l) ? 'monitoring.lanes.prio_set_label_ask' : 'monitoring.lanes.prio_set_label', { summary: l.scope })"
                  data-test="lanes-prio-set"
                  @change="setRowPrio(l, $event.target as HTMLSelectElement)"
                >
                  <option v-for="n in PRIO_LEVELS" :key="n" :value="n">{{ n }}</option>
                </select>
                <span v-else-if="l.priority" class="ln-prio" :class="'ln-prio--' + l.priority">{{ l.priority }}</span>
                <span v-else class="muted">{{ DASH }}</span>
              </td>
              <td data-test="lanes-vendor">{{ l.vendor || DASH }}</td>
              <td data-test="lanes-state" :data-state="l.state">
                <!-- spec 179 3.4: an open lane's state is its discussion's Pause / Resume -->
                <select
                  v-if="laneStateSettable(l)"
                  class="ln-state-set"
                  :value="l.state"
                  :disabled="stateBusy"
                  :aria-label="t('monitoring.lanes.state_set_label', { summary: l.scope })"
                  data-test="lanes-state-set"
                  @change="askState(l, $event.target as HTMLSelectElement)"
                >
                  <option v-for="v in LANE_SET_STATES" :key="v" :value="v">{{ stateLabel(v) }}</option>
                </select>
                <!-- 3.41 (SPL-9611): hover shows why, a tap or Enter opens it -->
                <details v-else-if="l.state === 'no_window'" class="ln-why" :title="t('monitoring.lanes.state_no_window_hint')" data-test="lanes-no-window">
                  <summary>{{ stateLabel(l.state) }}</summary>
                  <span class="ln-why-text">{{ t('monitoring.lanes.state_no_window_hint') }}</span>
                </details>
                <details v-else-if="l.state === LANE_STATE_NO_REPORT" class="ln-why" :title="t('monitoring.lanes.state_no_report_hint')" data-test="lanes-no-report">
                  <summary>{{ stateLabel(l.state) }}</summary>
                  <span class="ln-why-text">{{ t('monitoring.lanes.state_no_report_hint') }}</span>
                </details>
                <template v-else>{{ stateLabel(l.state) }}</template>
              </td>
              <!-- a phone's card drops an empty cell: a lane's dash would cost it a line (3.25) -->
              <td class="ln-pos" data-test="lanes-position" :data-position="l.position || undefined">{{ lanePositionText(l) || (phone ? '' : DASH) }}</td>
              <td class="ln-cut" :title="l.topicTitle || l.topicId || undefined" data-test="lanes-topic">
                <NuxtLink v-if="topicTo(l).href" :to="toOf(topicTo(l))" data-test="lanes-topic-link">{{ l.topicTitle || l.topicId }}</NuxtLink>
                <span v-else-if="l.topicId" class="ln-mono">{{ l.topicId }}</span>
                <span v-else-if="l.roleSeat" class="muted" data-test="lanes-role-seat">{{ t('monitoring.lanes.role_seat') }}</span>
                <span v-else-if="l.noLaneRow" class="muted" data-test="lanes-no-lane">{{ t('monitoring.lanes.no_lane') }}</span>
                <span v-else class="muted">{{ DASH }}</span>
              </td>
              <!-- 3.39: the lane's own issue; a reviewer's row reads "review of <key>" -->
              <td class="ln-issues" :title="issuesText(l) || undefined" data-test="lanes-issues">
                <span v-if="l.issues.length === 0 && l.roleSeat" class="muted" data-test="lanes-role-seat">{{ t('monitoring.lanes.role_seat') }}</span>
                <span v-else-if="l.issues.length === 0 && l.noLaneRow" class="muted" data-test="lanes-no-lane">{{ t('monitoring.lanes.no_lane') }}</span>
                <span v-else-if="l.issues.length === 0" class="muted">{{ DASH }}</span>
                <template v-for="i in l.issues" :key="i.key">
                  <NuxtLink v-if="issueTo(i, l).href" class="ln-issue" :to="toOf(issueTo(i, l))" :title="i.status ? statusLabel(i.status) : undefined" :data-review="i.review || undefined" data-test="lanes-issue-link">{{ issueText(i) }}</NuxtLink>
                  <span v-else class="ln-issue" :data-review="i.review || undefined" data-test="lanes-issue">{{ issueText(i) }}</span>
                </template>
              </td>
              <td data-test="lanes-origin">
                <template v-if="l.originIssue">
                  <NuxtLink v-if="issueTo(l.originIssue, l).href" class="ln-issue" :to="toOf(issueTo(l.originIssue, l))" :title="l.originIssue.status ? statusLabel(l.originIssue.status) : undefined" data-test="lanes-origin-link">{{ l.originIssue.key }}</NuxtLink>
                  <span v-else class="ln-issue">{{ l.originIssue.key }}</span>
                </template>
              </td>
              <!-- 3.32: an ended lane's landed commit and its release, each opening its release notes -->
              <td class="ln-mono" :title="l.landedSha || undefined" data-test="lanes-landed">
                <NuxtLink v-if="l.landedSha" :to="laneLandedPath(l)" data-test="lanes-landed-link">{{ l.landedSha.slice(0, 8) }}</NuxtLink>
                <span v-else-if="!phone" class="muted">{{ DASH }}</span>
              </td>
              <td data-test="lanes-release">
                <NuxtLink v-if="l.release" :to="laneReleasePath(l)" data-test="lanes-release-link">{{ l.release }}</NuxtLink>
                <span v-else-if="!phone" class="muted">{{ DASH }}</span>
              </td>
              <td class="num" :title="t('monitoring.lanes.col_updated')" data-test="lanes-updated">{{ ago(l.updatedAt) }}</td>
              <td class="num" :title="t('monitoring.tokens.col_last')" data-test="lanes-active">{{ ago(l.lastActive) }}</td>
              <td class="ln-cut" :title="l.scope || undefined" data-test="lanes-scope">{{ l.scope || DASH }}</td>
            </tr>
          </tbody>
        </table>
      </div>
    </template>
    <!-- the room the phone's Refresh needs under the last card -->
    <div v-if="phone" class="ln-dock-room" aria-hidden="true" />
    <PhoneDockButton v-if="phone" class="ln-refresh" :aria-busy="busy ? 'true' : 'false'" :disabled="busy" data-test="lanes-refresh" @click="refresh()">
      {{ t('monitoring.tokens.refresh') }}
    </PhoneDockButton>
    <!-- SPL-6895: a row's right-click menu, its one item Pause / set on-hold -->
    <UiPointMenu
      :open="Boolean(holdMenu)"
      :x="holdMenu ? holdMenu.x : 0"
      :y="holdMenu ? holdMenu.y : 0"
      :items="holdItems"
      :label="t('monitoring.lanes.menu_label')"
      block="lane-menu"
      testid="lane-menu"
      data-test="lanes-ctxmenu"
      wide
      @choose="chooseHold"
      @close="closeHoldMenu"
    />
    <UiConfirm
      :open="Boolean(stateAsk)"
      :title="t(stateAsk?.paused ? 'monitoring.lanes.state_pause_title' : 'monitoring.lanes.state_resume_title')"
      testid="lanes-state-confirm"
      :confirm-label="t(stateAsk?.paused ? 'monitoring.lanes.state_pause_confirm' : 'monitoring.lanes.state_resume_confirm')"
      :busy-label="t('monitoring.lanes.state_busy')"
      :busy="stateBusy"
      :error="stateError"
      @update:open="cancelState"
      @confirm="confirmState"
    >
      <p>{{ t(stateAsk?.paused ? 'monitoring.lanes.state_pause_body' : 'monitoring.lanes.state_resume_body', { topic: stateAsk?.topic || '', n: stateAsk?.n || 0 }) }}</p>
    </UiConfirm>
    <LaneDialog
      v-if="opened"
      :open="!!opened"
      :title="laneName(opened)"
      :agent-id="opened.agentId"
      :agent-box="opened.box"
      :live="laneOpen(opened)"
      :own="openedOwn"
      :fields="openedFields"
      @close="opened = null"
    />
  </div>
</template>

<script setup lang="ts">
import { useSpoolApi } from '~/composables/useSpoolApi'
import { useOperatorReader } from '~/composables/useOperatorReader'
import { useAccessStore } from '~/stores/access'
import { useSessionStore } from '~/stores/session'
import { gateMe, lanesReadPlan } from '~/utils/read-gates.mjs'
import { lagSeconds } from '~/utils/monitoring-tokens.mjs'
import { boxReportTime, LANE_AGE_COLUMNS, LANE_AGES, LANE_QUERY, LANE_SHEET_COLUMNS, LANES_DEFAULT_SORT, LANES_ENDED_CHOICES, filterLanes, fleetLanesOf, laneFilterChoices, laneIssueRef, laneIssueText, laneLandedPath, laneName, lanePositionText, lanePrioHeld, lanePrioSettable, lanePrioTitleKey, lanePrioViaAsk, LANE_SET_STATES, LANE_STATE_DEFAULT, LANE_STATE_NO_REPORT, laneOpen, laneStateSettable, laneReleasePath, laneRowKey, laneSortShown, laneTopicRef, lanesDefaultFilters, lanesEndedOf, lanesEndedQuery, lanesFiltered, lanesFiltersCustomized, lanesPageView, lanesStaleLevel, minutesAgo, nextLaneSort, readLanes, sortLanes, startLanesPoll } from '~/utils/monitoring-lanes.mjs'
import { lanesUrlSpec, plainQuery } from '~/utils/monitoring-lanes-url.mjs'
import { useSheetListUrl } from '~/composables/useSheetListUrl'
import { sheetSortLabel } from '~/utils/column-sheet.mjs'
import { tenantSwitchOptions } from '~/utils/tenant-switcher.mjs'
import { usePhone } from '~/composables/useTouchUi'
import { useLaneLinks, type LaneLink } from '~/composables/useLaneLinks'
import { useLaneHold } from '~/composables/useLaneHold'
import { useLaneState } from '~/composables/useLaneState'
import { statusLabel } from '~/utils/issues-view.mjs'

type LanesApi = { getFleetLanes: (own?: boolean, ended?: string) => Promise<unknown>, setTopicPriority: (taskId: string, priority: number) => Promise<unknown>, setFleetAskPriority: (askId: string, priority: number) => Promise<unknown>, setTopicPaused: (taskId: string, paused: boolean) => Promise<unknown> }
type LanesView = ReturnType<typeof lanesPageView>

const DASH = '—'
const { t } = useI18n({ useScope: 'global' })
const operatorReader = useOperatorReader()
const route = useRoute()
const router = useRouter()
const phone = usePhone()
/* SPL-4798: a row's ids as links, on the host of the workspace they belong to */
const { pageTenant, linkOf } = useLaneLinks()
const topicTo = (l: LanesView['lanes'][number]) => linkOf(laneTopicRef(l, pageTenant.value))
const issueTo = (i: { key: string, status: string }, l: LanesView['lanes'][number]) => linkOf(laneIssueRef(i, l, pageTenant.value))
/** the Issues cell as one line, for its title and the phone card (3.39) */
const issueText = (i: { key: string, review?: boolean }) => laneIssueText(i, (key: string) => t('monitoring.lanes.review_of', { key }))
const issuesText = (l: LanesView['lanes'][number]) => l.issues.map(issueText).join(', ')
/** this host: the router's path; another workspace's host: the whole address */
const toOf = (to: LaneLink) => (to.here ? to.path : to.href)
/* the fleet route refused this reader (403, s.own): read the workspace's own lanes */
const lanesRead = reactive({ own: false, operatorVisible: false })
/* 3.32 / 3.37: the ended lanes' window in hours, from the address (default 0 = None, no parameter) */
const ended = computed(() => lanesEndedOf(route.query))
function setEnded(h: string) {
  void router.replace({ query: lanesEndedQuery(h, plainQuery(route.query)) })
}
watch(ended, () => refresh())
const view = ref<LanesView | null>(null)
const state = ref<'loading' | 'ok' | 'forbidden' | 'error'>('loading')
const busy = ref(false)
/* when the last answer arrived (ms), and a clock that ticks the age while visible */
const fetchedAt = ref(0)
const now = ref(Date.now())
const lag = computed(() => (fetchedAt.value ? lagSeconds(fetchedAt.value, now.value) : 0))
const stale = computed(() => lanesStaleLevel(lag.value))

/* the sheet's columns, the sort (none = Prio ascending, 3.34) and one filter per
   column: the Event log's (SPL-5276, utils/column-sheet.mjs) */
const COLUMN_EXTRA: Record<string, { cls?: string, test?: string }> = {
  box: { cls: 'ln-tight', test: 'lanes-col-box' },
  priority: { cls: 'ln-tight', test: 'lanes-col-priority' },
  position: { cls: 'ln-tight', test: 'lanes-col-position' },
  origin: { test: 'lanes-col-origin' },
  landed: { test: 'lanes-col-landed' },
  release: { test: 'lanes-col-release' },
  updated: { cls: 'num' },
  active: { cls: 'num' },
  workspace: { test: 'lanes-col-workspace' },
}
const sort = ref<{ col: string, dir: string }>({ col: '', dir: '' })
/* what the head and the phone bar mark: the address's sort, else Prio ▲ */
const shownSort = computed(() => laneSortShown(sort.value))
function toggleSort(col: string) {
  sort.value = nextLaneSort(col, sort.value)
}
const api = useSpoolApi()
const session = useSessionStore()
/* the lane a deep link selects (?lane=<id@box>), scrolled into view once it is shown */
const selectedLane = computed(() => {
  const q = route.query[LANE_QUERY]
  return String((Array.isArray(q) ? q[0] : q) || '')
})
const deepLink = computed(() => Boolean(selectedLane.value))
const currentWorkspace = computed(() => (api.mock ? String(session.claims?.t || api.tenant || '') : pageTenant.value))
const defaultFilters = computed(() => lanesDefaultFilters(currentWorkspace.value, deepLink.value))
const filters = reactive<Record<string, string>>({ ...defaultFilters.value })
const filtered = computed(() => lanesFiltered(filters))
const filtersCustomized = computed(() => lanesFiltersCustomized(filters, defaultFilters.value))
function onFilter(col: string, value: string) {
  filters[col] = value
}
function clearFilters() {
  Object.assign(filters, defaultFilters.value)
}
function workspaceLabel(id: string) {
  const tenants = (session.claims as { tenants?: { tenant_id?: string, display_name?: string, name?: string }[] } | null)?.tenants || []
  const hit = tenants.find((x) => String(x.tenant_id || '').toLowerCase() === id.toLowerCase())
  return hit?.display_name || hit?.name || id
}
function withSelectedChoice(list: { value: string, label: string }[], value: string, label: string) {
  return value && !list.some((o) => o.value === value) ? [{ value, label }, ...list] : list
}
/* SPL-8706: every workspace of the viewer, the switcher's rows (session claims, no hub call) */
const viewerWorkspaces = computed(() => tenantSwitchOptions(session.claims, api.tenant).options.filter((o) => o.id))
const choices = computed(() => laneFilterChoices(view.value ? view.value.lanes : [], viewerWorkspaces.value))
/** a choice column's options: the answer's values, in words where the page has them */
function choicesOf(col: string): { value: string, label: string }[] {
  if (LANE_AGE_COLUMNS.includes(col)) return LANE_AGES.map((a) => ({ value: a, label: ageLabel(a) }))
  if (col === 'workspace') return withSelectedChoice(choices.value.workspace.map((w) => ({ value: w.id, label: w.name })), filters.workspace, workspaceLabel(filters.workspace))
  if (col === 'state') return withSelectedChoice(stateChoices(), filters.state, stateLabel(filters.state))
  const list: string[] = (choices.value as unknown as Record<string, string[]>)[col] || []
  return list.map((v) => ({ value: v, label: v }))
}
const sheetColumns = computed(() => LANE_SHEET_COLUMNS.map((c) => ({
  col: c.col,
  label: t(c.key),
  kind: c.kind,
  choices: c.kind === 'choice' ? choicesOf(c.col) : undefined,
  ...COLUMN_EXTRA[c.col],
})))
const sortWords = computed(() => {
  const bits = sheetSortLabel(sort.value, LANE_SHEET_COLUMNS, LANES_DEFAULT_SORT)
  return t('issues_mobile.sort_now', { col: t(bits.colKey), dir: t(bits.dirKey) })
})
const rows = computed(() => (view.value ? sortLanes(filterLanes(view.value.lanes, filters, view.value.asOf), sort.value) : []))

/* the sort and the filters follow the address and back (3.15, SPL-4729);
   SPL-5430: the code is composables/useSheetListUrl.ts, shared with Topics */
useSheetListUrl({ spec: () => lanesUrlSpec(currentWorkspace.value, deepLink.value), sort, filters, answer: view, choices: () => choices.value })
/** the age filter's choices in words */
function ageLabel(a: string) {
  if (a === '1h') return t('monitoring.lanes.age_1h')
  if (a === '24h') return t('monitoring.lanes.age_24h')
  return t('monitoring.lanes.age_older')
}
/* 3.41.2 (SPL-9611): the default State, live and no window, is always offered
   first, so it can be picked again after another state */
function stateChoices() {
  return [LANE_STATE_DEFAULT, ...choices.value.state].map((v) => ({ value: v, label: stateLabel(v) }))
}
/** live / paused / queued in words; a state the page does not know shows as sent */
function stateLabel(s: string) {
  if (s === LANE_STATE_DEFAULT) {
    const words = [t('monitoring.lanes.state_live'), t('monitoring.lanes.state_no_window')]
    if (choices.value.state.includes(LANE_STATE_NO_REPORT)) words.push(t('monitoring.lanes.state_no_report'))
    return words.join(', ')
  }
  if (s === 'live') return t('monitoring.lanes.state_live')
  if (s === 'paused') return t('monitoring.lanes.state_paused')
  if (s === 'queued') return t('monitoring.lanes.state_queued')
  if (s === 'ended') return t('monitoring.lanes.state_ended')
  if (s === 'done') return t('monitoring.lanes.state_done')
  if (s === 'feature') return t('monitoring.lanes.state_feature')
  if (s === 'no_window') return t('monitoring.lanes.state_no_window')
  if (s === LANE_STATE_NO_REPORT) return t('monitoring.lanes.state_no_report')
  return s
}

/* 3.31 (SPL-6817): a queued row's prio sets its discussion's priority, then
   the table is read again so the row shows its new place; 3.34 (SPL-6994):
   a live row's the same, and when the row read again is not at the value
   set, the note says which issue holds it */
const PRIO_LEVELS = [1, 2, 3, 4, 5]
const prioSaving = ref('')
const prioNote = ref('')
const prioFailed = ref(false)
const prioPending = ref<{ key: string, n: number } | null>(null)
watch(view, (v) => {
  const p = prioPending.value
  if (!p || !v) return
  prioPending.value = null
  const held = lanePrioHeld(v.lanes.find((x) => laneRowKey(x) === p.key), p.n)
  if (!held) return
  prioNote.value = held.key
    ? t('monitoring.lanes.prio_held', { n: p.n, key: held.key, prio: held.prio })
    : t('monitoring.lanes.prio_held_none', { n: p.n, prio: held.prio })
})
function prioTitle(l: LanesView['lanes'][number]) {
  const key = lanePrioTitleKey(l)
  return key ? t(key) : undefined
}
async function setRowPrio(l: LanesView['lanes'][number], el: HTMLSelectElement) {
  const n = Number(el.value)
  if (!lanePrioSettable(l) || n === l.priority || prioSaving.value) return
  prioSaving.value = laneRowKey(l)
  try {
    const api = useSpoolApi() as unknown as LanesApi
    /* SPL-8677: another workspace's discussion: the request's own priority */
    await (lanePrioViaAsk(l) ? api.setFleetAskPriority(l.askId, n) : api.setTopicPriority(l.discussion, n))
    prioFailed.value = false
    prioNote.value = t('monitoring.lanes.prio_saved', { n })
    prioPending.value = { key: laneRowKey(l), n }
    refresh()
  } catch (e) {
    prioFailed.value = true
    prioNote.value = t('monitoring.lanes.prio_failed', { token: String((e as { token?: string })?.token || (e as { status?: number })?.status || '') })
    el.value = String(l.priority || 3) /* the select shows the row's value again */
  } finally {
    prioSaving.value = ''
  }
}

/* SPL-6895: Pause / set on-hold, the row menu (composables/useLaneHold) */
const { holdMenu, holdItems, openHoldMenu, closeHoldMenu, chooseHold } = useLaneHold({
  api: () => useSpoolApi() as unknown as { updateIssue: (ref: string, patch: { status: string }) => Promise<unknown> },
  t, note: prioNote, failed: prioFailed, refresh: () => refresh(),
})

/* spec 179 3.4 (SPL-7196): the State cell's paused <-> live, the discussion's Pause / Resume */
const { stateAsk, stateBusy, stateError, askState, cancelState, confirmState } = useLaneState({
  api: () => useSpoolApi() as unknown as LanesApi,
  t, lanes: () => view.value?.lanes || [], note: prioNote, failed: prioFailed, refresh: () => refresh(),
})

/** "N min ago" against the answer's as_of; a dash for none */
function ago(at: string) {
  const m = view.value ? minutesAgo(at, view.value.asOf) : null
  return m === null ? DASH : t('monitoring.lanes.min_ago', { n: m })
}

const access = useAccessStore()
let seq = 0
async function load() {
  const mine = ++seq
  busy.value = true
  try {
    const api = useSpoolApi() as unknown as LanesApi
    /* SPL-4453: /v1/view/me picks the read; a member sends none and gets the line */
    const [, me] = await Promise.all([
      session.state === 'loading' || session.state === 'unknown' ? session.probe().catch(() => { /* a failed probe leaves session.claims empty; Workspace preset stays unset */ }) : Promise.resolve(),
      gateMe(access),
    ])
    const plan = lanesReadPlan(me)
    if (mine !== seq) return
    lanesRead.operatorVisible = operatorReader.value
    if (plan === 'none') {
      view.value = null
      state.value = 'forbidden'
      return
    }
    if (plan === 'own') lanesRead.own = true
    const body = await readLanes(api, lanesRead, ended.value)
    if (mine !== seq) return
    view.value = lanesPageView(fleetLanesOf(body))
    fetchedAt.value = Date.now()
    now.value = fetchedAt.value
    state.value = 'ok'
  } catch (e) {
    if (mine !== seq) return
    const err = e as { status?: number }
    if (err && err.status === 403) {
      view.value = null
      state.value = 'forbidden'
    } else state.value = 'error'
  } finally {
    if (mine === seq) busy.value = false
  }
}

let scrolledTo = ''
watch([selectedLane, rows], async () => {
  const want = selectedLane.value
  if (!want || want === scrolledTo || !rows.value.some((l) => laneName(l) === want)) return
  scrolledTo = want
  await nextTick()
  const row = document.querySelector(`[data-test=lanes-row][data-lane="${CSS.escape(want)}"]`)
  if (row) row.scrollIntoView({ block: 'center' })
})

let poll: ReturnType<typeof startLanesPoll> | null = null
let clock: ReturnType<typeof setInterval> | null = null
function refresh() {
  if (poll) poll.refresh()
}
function onVisibility() {
  if (document.visibilityState !== 'visible') return
  now.value = Date.now()
  if (poll) poll.wake()
}

/* 3.20 (SPL-4810; owner HUM-10, t1 27162335): a row opens its lane in a
   dialog (lazy: never in the first chunk), the way an issue opens from the
   Issues sheet; the console is inside it. The minute's refresh updates it. */
const LaneDialog = defineAsyncComponent(() => import('~/components/monitoring/LaneDialog.vue'))
type Lane = LanesView['lanes'][number]
const opened = ref<Lane | null>(null)
const openedOwn = ref(false)
function openLane(l: Lane) {
  openedOwn.value = lanesRead.own
  opened.value = l
}
watch(view, (v) => {
  const o = opened.value
  const now = o && v ? v.lanes.find((l) => laneName(l) === laneName(o)) : null
  if (now) opened.value = now
})
const openedFields = computed(() => {
  const l = opened.value
  if (!l) return []
  const topic = l.topicTitle || l.topicId || DASH
  return [
    { test: 'box', label: t('monitoring.lanes.col_box'), value: l.box || DASH },
    { test: 'priority', label: t('issues.field_priority'), value: l.priority ? String(l.priority) : DASH },
    { test: 'vendor', label: t('monitoring.tokens.col_vendor'), value: l.vendor || DASH },
    { test: 'state', label: t('monitoring.lanes.col_state'), value: stateLabel(l.state) },
    { test: 'position', label: t('monitoring.lanes.col_position'), value: lanePositionText(l) || DASH },
    { test: 'scope', label: t('monitoring.lanes.col_scope'), value: l.scope || DASH },
    { test: 'topic', label: t('issues.discussion'), value: topic },
    { test: 'issues', label: t('issues.title'), value: issuesText(l) || DASH },
    { test: 'origin', label: t('monitoring.lanes.col_origin_issue'), value: l.originIssue ? l.originIssue.key : DASH },
    { test: 'landed', label: t('monitoring.lanes.col_landed'), value: l.landedSha ? l.landedSha.slice(0, 8) : DASH },
    { test: 'release', label: t('monitoring.lanes.col_release'), value: l.release || DASH },
    { test: 'updated', label: t('monitoring.lanes.col_updated'), value: ago(l.updatedAt) },
    { test: 'active', label: t('monitoring.tokens.col_last'), value: ago(l.lastActive) },
    { test: 'workspace', label: t('sidebar.tenant'), value: l.workspaceName || DASH },
  ]
})

onMounted(() => {
  poll = startLanesPoll({ load: () => { void load() }, visibility: () => document.visibilityState, forbidden: () => state.value === 'forbidden' })
  clock = setInterval(() => {
    if (document.visibilityState === 'visible') now.value = Date.now()
  }, 1000)
  document.addEventListener('visibilitychange', onVisibility)
})
onBeforeUnmount(() => {
  if (poll) poll.stop()
  if (clock) clearInterval(clock)
  document.removeEventListener('visibilitychange', onVisibility)
  seq++
})
</script>

<style scoped>
.monitoring-lanes { display: flex; flex-direction: column; gap: 14px; min-width: 0; }
.ln-ended { display: flex; align-items: center; gap: 8px; color: var(--color-muted); font-size: 0.875rem; }
.ln-head { display: flex; flex-wrap: wrap; align-items: center; gap: 8px 16px; }
.ln-age { color: var(--color-muted); font-size: 0.875rem; }
.ln-age[data-stale="amber"] { color: var(--color-warn); }
.ln-stale { padding: 0 8px; border-radius: var(--radius-pill); background: var(--color-danger); color: var(--color-danger-fg); font-size: 0.8125rem; font-weight: 600; }
.ln-error { color: var(--color-danger); display: flex; flex-wrap: wrap; align-items: center; gap: 8px; }
/* the table scrolls sideways inside itself, never the page (3.2, as .tk-table-wrap); a phone reads cards (3.25, below) */
.ln-table-wrap { overflow-x: auto; max-width: 100%; }
.ln-table { border-collapse: collapse; width: 100%; font-size: 0.875rem; }
.ln-table :deep(th), .ln-table td { padding: 6px 8px; border-bottom: 1px solid var(--color-border); text-align: start; vertical-align: top; }
.ln-table :deep(.num) { text-align: end; white-space: nowrap; font-variant-numeric: tabular-nums; }
.ln-row[data-selected="1"] > * { background: var(--color-selected); }
.ln-id { font-family: var(--font-mono); font-weight: 600; white-space: nowrap; }
/* the agent opens its lane's dialog (3.20): a link-like button, the cell's text kept */
.ln-open { padding: 0; border: 0; background: none; font: inherit; color: var(--color-accent); cursor: pointer; text-align: start; }
.ln-open:hover { text-decoration: underline; }
.ln-mono { font-family: var(--font-mono); }
/* the box name is short: one line, never dropped (phone too) */
.ln-box { font-family: var(--font-mono); white-space: nowrap; }
/* a long scope or topic stays on one line, its full text in the title (3.2) */
.ln-cut { max-width: 280px; white-space: nowrap; overflow: hidden; text-overflow: ellipsis; }
.ln-issue { margin-inline-end: 6px; white-space: nowrap; font-family: var(--font-mono); }
/* the filter row under the names is SheetHead.vue's, as the Event log's
   (SPL-5276); a filter keeps a usable width in the auto-width table */
.ln-table :deep(.sheet-filter) { min-width: 5rem; max-width: 16rem; }
/* the room under the last card for the phone's Refresh (PhoneDockButton) */
.ln-dock-room { height: calc(var(--tap, 44px) + 16px); }
/* the prio, coloured as on the Issues sheet (3.14) */
.ln-prio { font-weight: 600; font-variant-numeric: tabular-nums; }
.ln-prio--1 { color: var(--color-danger); }
.ln-prio--2 { color: var(--color-warn); }
.ln-prio--3 { color: var(--color-accent); }
.ln-prio--4, .ln-prio--5 { color: var(--color-muted); }
/* 3.31: a queued row's prio control, the cell's size; the note above the table */
.ln-prio-set { font: inherit; font-weight: 600; font-variant-numeric: tabular-nums; padding: 0 2px; border: 1px solid var(--color-border); border-radius: var(--radius-xs); background: var(--color-bg); }
.ln-state-set { font: inherit; padding: 0 2px; border: 1px solid var(--color-border); border-radius: var(--radius-xs); background: var(--color-bg); }
/* 3.41 (SPL-9611): a box that stopped reporting; "No window" and "No report", the reason under it once opened */
.ln-silent { color: var(--color-warn); font-size: 0.875rem; overflow-wrap: anywhere; }
.ln-silent p { margin: 0; }
.ln-why > summary { cursor: pointer; white-space: nowrap; }
.ln-why-text { display: block; max-width: 14rem; color: var(--color-muted); }
.ln-prio-note { margin: 0; font-size: 0.875rem; color: var(--color-muted); }
/* the workspace, the first column (3.36; 3.8: it may wrap, never dropped, phone too) */
.ln-ws { min-width: 6rem; overflow-wrap: anywhere; }
/* 3.36 (SPL-6996; owner HUM-10, t1 5b4dde68, msgs b7ef1f20 and 7e138740):
   no wide band between Box and prio, nor between State and pos. The cause:
   every filter under a name kept a 5rem minimum (above), so these short
   columns were as wide as their filter, and the prio and position numbers
   sat at the column's end (.num). Their filters take 3.5rem and the two
   numbers start at the column's start. */
.ln-table :deep([data-test=lanes-filter-box]),
.ln-table :deep([data-test=lanes-filter-priority]),
.ln-table :deep([data-test=lanes-filter-state]),
.ln-table :deep([data-test=lanes-filter-position]) { min-width: 0; width: 3.5rem; }
.ln-table :deep(.ln-tight) { white-space: nowrap; }
.ln-prio-cell, .ln-pos { white-space: nowrap; font-variant-numeric: tabular-nums; }
/* 3.36 (msg b44fd055): the Issues column at most 30 % of the screen; its keys wrap inside (desktop; the phone card keeps its 45 % line) */
.ln-issues { max-width: 30vw; }
/* the keys render with no space between them (one v-for): as inline blocks each one may start a new line (desktop; the phone card keeps its one cut line) */
@media (min-width: 821px) { .ln-issues .ln-issue { display: inline-block; } }
/* 3.36 (msg 642afed7): rows alternate as the Event log's (events/index.vue, --color-row-alt) */
.ln-table tbody tr:nth-child(even):not([data-selected="1"]) { background: var(--color-row-alt); }

/* 3.25 (SPL-5235; owner HUM-10, t1 389ad5fd, msg e3fad8e4): on a phone
   (the one 820 px breakpoint) the same table reads as a list of dense
   cards, the whole width, nothing scrolls sideways. The Event log's phone
   bar sorts and filters above it (SPL-5276); each row is a card of three short lines:
     1  prio  agent@box  vendor  state ............ updated
     2  discussion (cut) ................... issues  origin
     3  scope (cut) ......... box  workspace (cut)  last active
   Every cell, link, data-test and the row's click stay as on the desktop. */
@media (max-width: 820px) {
  .ln-table-wrap { overflow-x: visible; }
  .ln-table, .ln-table tbody { display: block; width: 100%; }
  /* SPL-5276: the names stay in the DOM for readers, visually hidden, as
     the Event log's cards; the bar above (SheetPhoneBar) sorts and filters */
  .ln-table thead {
    position: absolute;
    width: 1px;
    height: 1px;
    overflow: hidden;
    clip-path: inset(50%);
    white-space: nowrap;
  }
  .ln-table tbody tr { display: block; }
  .ln-table tbody .ln-row { display: flex; flex-wrap: wrap; align-items: baseline; gap: 2px 6px; padding: 6px 2px; font-size: 0.8125rem; border-bottom: 1px solid var(--color-border); }
  .ln-row > th, .ln-row > td { padding: 0; border: 0; min-width: 0; }
  .ln-row > td:empty { display: none; }
  .ln-row[data-selected="1"] { background: var(--color-selected); }
  /* the two line breaks between the card's three lines */
  .ln-row::before, .ln-row::after { content: ""; flex: 0 0 100%; height: 0; }
  .ln-row::before { order: 10; }
  .ln-row::after { order: 20; }
  .ln-row > [data-test=lanes-priority] { order: 1; }
  .ln-row > .ln-id { order: 2; }
  .ln-row > [data-test=lanes-vendor] { order: 3; color: var(--color-muted); }
  .ln-row > [data-test=lanes-state] { order: 4; }
  .ln-row > [data-test=lanes-position] { order: 4; color: var(--color-muted); }
  .ln-row > [data-test=lanes-updated] { order: 5; margin-inline-start: auto; color: var(--color-muted); }
  /* the two cut cells take what the line leaves, down to their basis */
  .ln-row > [data-test=lanes-topic] { order: 11; flex: 1 1 5rem; max-width: none; }
  /* the keys stay on line 2, on one line, at most 45 % of it; the rest is
     cut, every key in the cell's title and the LaneDialog (W1: they stacked
     one per line, 4..6 lines at 320 px with 3+ keys) */
  .ln-row > [data-test=lanes-issues] { order: 12; flex: 0 1 auto; max-width: 45%; white-space: nowrap; overflow: hidden; text-overflow: ellipsis; }
  .ln-row > [data-test=lanes-origin] { order: 13; }
  .ln-row .ln-issue { font-size: 0.75rem; }
  .ln-row .ln-issue:last-child { margin-inline-end: 0; }
  .ln-row > [data-test=lanes-scope] { order: 21; flex: 1 1 3rem; max-width: none; color: var(--color-muted); }
  .ln-row > .ln-box { order: 22; color: var(--color-muted); }
  .ln-row > .ln-ws { order: 23; flex: 0 1 auto; min-width: 0; max-width: 35%; white-space: nowrap; overflow: hidden; text-overflow: ellipsis; }
  .ln-row > [data-test=lanes-active] { order: 24; color: var(--color-muted); }
}
</style>
