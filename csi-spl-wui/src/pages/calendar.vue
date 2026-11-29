<!-- spec 089 T007: the Calendar section. One sheet like Issues (spec 2.1):
     the left rail stays (the sidebar keeps the icon rail only, ChannelSidebar
     calendarRailOnly), the channel / topic / thread panes are closed, and the
     page is two columns - the year strip (CalendarYearStrip, 36 mini-months)
     and the main view. The main view loads as its own chunk on route entry
     (defineAsyncComponent); T008 builds the Day / Week / Month grid there.
     The shown day lives in the URL (?d=YYYY-MM-DD, UTC), so a link or a
     reload keeps the week.
     spec 106 T011: at <= 820 px the page is CalendarPhone (its own lazy
     chunk, spec 106 T004) for everyone; above 820 px nothing changes. The
     089 T009 phone branch (the strip as a sheet, the main view's Day / Week
     list) is retired.
     SPL-4060 (owner HUM-10, t1 080e1f77 msg a62b3dce): no header bar on the
     desktop: the Hours toggle moved into the main
     view's vertical tab group (CalendarViewTabs), the title stays the
     document title and a heading for assistive tech. The view is in the URL
     too (?v=day|3day|month; Week has none), so a link keeps it.
     Spec 170 row B2 (SPL-5595): ?k=todo is the To-do view (calTodoKind);
     the range moves keep it, the switch in the tabs sets or clears it. -->
<template>
  <div class="feed-col calendar-page" :class="{ 'calendar-page--desk': !phone }" data-test="calendar-page">
    <!-- SPL-5719: a broken Google Calendar connection says so here, with Reconnect -->
    <CalendarGcalBanner v-if="session.state === 'in'" />
    <CalendarPhone v-if="phone" :focus="focus" :today="today" @move="show" />
    <template v-else>
    <h2 class="sr-only" data-test="calendar-heading">{{ t('calendar.title') }}</h2>
    <div class="calendar-body" :class="{ 'calendar-body--hours': hoursPanel, 'calendar-body--alone': searchStore.panelOpen }" :data-alone="searchStore.panelOpen ? '1' : undefined">
      <!-- SPL-6675 (owner HUM-10 msg 6cb72656): a search hit previewed here
           shows the calendar alone - its months strip is its left menu,
           back once the hit is opened for real or the search closes -->
      <CalendarYearStrip v-if="!searchStore.panelOpen" class="calendar-body__strip"
        :focus="focus"
        :today="today"
        @pick="show"
      />
      <!-- SPL-6821 (owner HUM-10, t1 e4fea77d): the months strip is Calendar's
           left panel; its width is the section's own, kept like Channels' -->
      <PaneDivider v-if="!searchStore.panelOpen && sectionPane"
        class="calendar-body__divider"
        pane="sidebar"
        :value="sectionPane.value.value"
        :min="sectionPane.bounds.value.min"
        :max="sectionPane.bounds.value.max"
        @input="sectionPane.set"
        @reset="sectionPane.reset"
      />
      <div class="calendar-body__main">
        <!-- spec 107 v1.2 T011 (owner R11): its Hours tab shows or hides the hours panel -->
        <CalendarMainView ref="mainView" :focus="focus" :today="today" :view="view" :kind="kind" :hours-open="hoursPanel" @move="show" @view="pickView" @hours="toggleHours" @kind="pickKind" />
      </div>
      <CalendarHoursPanel v-if="hoursPanel" class="calendar-body__hours" :focus="focus" :today="today" closable @open-day="openHoursDay" @close="toggleHours" />
    </div>
    <!-- SPL-4901: the top bar's search button on Calendar opens the phone
         calendar's search (spec 106 T010, GET /v1/calendar/search), the same
         component; a result opens its day and the entry (?d=&event=) -->
    <CalendarPhoneSearch v-if="deskSearch" class="calendar-search" :today="today" @open="openFound" @close="deskSearch = false" />
    </template>
  </div>
</template>

<script setup lang="ts">
import { calDayMs, calToday } from '~/utils/calendar-year.mjs'
import { useTopicStore } from '~/stores/topic'
import { useLiveFeed } from '~/stores/live'
import { useMobileStack } from '~/composables/useMobileStack'
import { useSessionStore } from '~/stores/session'
import { SECTION_PANE } from '~/composables/usePaneWidths'
import { useSpoolApi } from '~/composables/useSpoolApi'
import { PUBLIC_CALENDAR_PATH, signedOutCalendarTarget } from '~/utils/public-calendar.mjs'
import { wasSignedIn } from '~/utils/session-recover.mjs'
import { calDeskView, calTodoKind } from '~/utils/calendar-desktop-view.mjs'
import { useOmniboxStore } from '~/stores/omnibox'
import { useSearchStore } from '~/stores/search'
import type { CalendarItem } from '~/utils/calendar-mock.mjs'

/* the main view is its own chunk, fetched on route entry (spec 3, AC-02) */
const CalendarMainView = defineAsyncComponent(() => import('~/components/CalendarMainView.vue'))
/* spec 106 T004 (FR-001, FR-012): the phone calendar, a chunk of its own */
const CalendarPhone = defineAsyncComponent(() => import('~/components/CalendarPhone.vue'))
/* SPL-4901: the calendar search, on the search button only */
const CalendarPhoneSearch = defineAsyncComponent(() => import('~/components/CalendarPhoneSearch.vue'))
/* spec 107 v1.2 T011 (owner R11): the hours tabs on the right, a chunk of their own */
const CalendarHoursPanel = defineAsyncComponent(() => import('~/components/CalendarHoursPanel.vue'))
/* SPL-5719: the broken Google Calendar connection banner, a chunk of its own
   with utils/gcal-client.mjs (spec 149 C27) */
const CalendarGcalBanner = defineAsyncComponent(() => import('~/components/CalendarGcalBanner.vue'))

const { t } = useI18n({ useScope: 'global' })
const route = useRoute()
const router = useRouter()

/* the viewer's day, the one the grid draws on: the UTC day opened last
   week at local Monday 00:30 east of UTC */
const today = calToday()
/* SPL-6821: Calendar's left width, the shell's per-section store */
const sectionPane = inject(SECTION_PANE, null)
const focus = computed(() => {
  const d = String(route.query.d || '')
  return Number.isNaN(calDayMs(d)) ? today : d
})

/* spec 106 T011: a phone (<= 820 px) gets CalendarPhone, everyone */
const stack = useMobileStack()
const phone = computed(() => stack.isMobile.value)

/* SPL-4060: the desktop view, ?v= (Week when absent) */
const view = computed(() => calDeskView(route.query.v))
/* a view tab opens that view on the period holding today, a month's day
   number that day in Day */
async function pickView(v: string, iso = today) {
  const next = calDeskView(v)
  await router.replace({ query: { ...route.query, v: next === 'week' ? undefined : next, d: iso === today ? undefined : iso } })
}

/* spec 170 B2: the view kind, ?k=todo (the event views when absent) */
const kind = computed(() => calTodoKind(route.query))
async function pickKind(k: string) {
  await router.replace({ query: { ...route.query, k: k === 'todo' ? 'todo' : undefined } })
}

/* a day picked in the strip, or the main view's Today / previous / next */
async function show(iso: string) {
  if (Number.isNaN(calDayMs(iso)) || iso === focus.value) return
  await router.replace({ query: { ...route.query, d: iso === today ? undefined : iso } })
}

/* SPL-4901 (owner t1 7da30ebd msg 5af63dee): the search button opens the
   calendar's own search; a phone has it in CalendarPhone's header */
const omnibox = useOmniboxStore()
const searchStore = useSearchStore()
const deskSearch = ref(false)
watch(() => omnibox.calendarSearchAsk, () => { if (!phone.value) deskSearch.value = true })
async function openFound(day: string, ev: CalendarItem) {
  deskSearch.value = false
  await router.replace({ query: { ...route.query, d: day === today ? undefined : day, event: ev.id } })
}

/* spec 107 v1.2 T011: the hours panel is open unless the member closed it in
   this browser; a day picked there moves the week and opens its dialog */
const HOURS_PANEL_KEY = 'spool.calendar.hours-panel'
const hoursPanel = ref(true)
onMounted(() => {
  try { hoursPanel.value = localStorage.getItem(HOURS_PANEL_KEY) !== 'off' } catch { /* private mode: open */ }
})
function toggleHours() {
  hoursPanel.value = !hoursPanel.value
  try { localStorage.setItem(HOURS_PANEL_KEY, hoursPanel.value ? 'on' : 'off') } catch { /* kept for this page */ }
}
const mainView = ref<{ openHours: (day: string) => void } | null>(null)
async function openHoursDay(day: string) {
  await show(day)
  mainView.value?.openHours(day)
}

/* spec 2.1: no third pane - a topic panel open beside the channel the reader
   came from closes when the Calendar opens, whichever store holds it */
const topic = useTopicStore()
const livePane = useLiveFeed('pane')
function closeTopicPanel() {
  if (livePane.taskId) livePane.close()
  if (topic.open) topic.close()
}
watch(() => [livePane.taskId, topic.open], closeTopicPanel)
onMounted(closeTopicPanel)

/* HUM-10 t1 ef57739c: signed out, the public calendar (releases and feature
   posts, no tenant entry) instead. A real navigation: while hydrating, the
   workspace shell is pinned under a client one. Here, not in the global
   middleware, so it rides this lazy chunk (ci_initial_gzip_kb).
   HUM-24 71e852ab: a sign-out here is not a visitor. Once this tab was
   signed in, a sign-out by hand stays for logout() to land on /login, and a
   session that ended goes to /login, which says so. */
const session = useSessionStore()
const spoolApi = useSpoolApi()
const localePath = useLocalePath()
let hadSession = false
onMounted(() => {
  if (session.state === 'loading') void session.probe()
  watch(() => session.state, (s) => {
    if (s === 'in') hadSession = true
    const to = signedOutCalendarTarget(s, spoolApi.mock, { hadSession, ended: wasSignedIn(), from: route.fullPath })
    if (to?.path === PUBLIC_CALENDAR_PATH) window.location.replace(localePath(to.path))
    else if (to) void navigateTo({ path: localePath(to.path), query: to.query }, { replace: true })
  }, { immediate: true })
})
useHead(() => ({ title: t('calendar.title') }))
</script>

<style scoped>
.calendar-page { min-height: 0; }
/* SPL-4901: the search over the year strip and the main view's start */
.calendar-page--desk { position: relative; }
.calendar-page--desk > .calendar-search {
  inset: 0 auto 0 0;
  width: min(100%, 480px);
  border-inline-end: 1px solid var(--color-border);
}
.calendar-body {
  display: grid;
  /* SPL-6821: the strip takes the section's width (--sidebar-w on the shell) */
  grid-template-columns: var(--sidebar-w, 240px) 6px minmax(0, 1fr);
  flex: 1 1 auto;
  min-height: 0;
  overflow: hidden;
}
.calendar-body--hours { grid-template-columns: var(--sidebar-w, 240px) 6px minmax(0, 1fr) 300px; }
.calendar-body--alone { grid-template-columns: minmax(0, 1fr); }
.calendar-body--alone.calendar-body--hours { grid-template-columns: minmax(0, 1fr) 300px; }
.calendar-body__strip { min-height: 0; }
.calendar-body__hours {
  min-height: 0;
  overflow: auto;
  border-inline-start: 1px solid var(--border, #8883);
}
.calendar-body__main {
  min-width: 0;
  min-height: 0;
  overflow: auto;
}
</style>
