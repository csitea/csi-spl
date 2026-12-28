<!-- spec 106 T004: the phone calendar's shell (<= 820 px), its own lazy chunk
     (pages/calendar.vue mounts it through defineAsyncComponent). Spec 4.1:
     one header row (Back, the title = month picker, search, menu), the view
     between, one bottom bar (Today, Month | Week | Day, < >) and the round
     + button in the thumb corner. Spec 4.3: a sideways swipe turns the
     period like a page - the page follows the finger 1:1 and flat, and only
     the release snap tilts it (rotateY <= 8deg, scale 0.98, 220 ms); the
     view clips sideways (overflow-x: clip), so nothing ever scrolls
     sideways (H3). Neighbour periods are prefetched once a period settles;
     a newer settle aborts the older fetches.
     The three views are placeholder slots until T005 (Month), T006 (Week)
     and T007 (Day) replace them; the title picker, search, menu and the +
     sheet open T008..T010's parts (`panel`). Gestures and dates are T002's
     utils/calendar-swipe.mjs and utils/calendar-phone-nav.mjs.
     Spec 170 row B3 (SPL-5873): the header's To-do switch sets ?k=todo, and
     the view is then CalendarTodoView (B2's, its own chunk) with four
     ranges, 3 days added for this kind only. `?k=todo&v=<range>` sets the
     range for the visit (calPhoneTodoView), the stored event-view range
     untouched; a range picked here goes to ?v=, never to the storage, and
     the switch off puts back the ?v= of before the switch-on (none when
     the page opened on ?k=todo). -->
<template>
  <section
    class="calphone"
    data-test="calendar-phone"
    :data-view="view"
    :data-day="shownDay"
    :data-period="period"
    :data-state="state"
  >
    <header class="calphone__head" data-test="calphone-head">
      <!-- SPL-9800 (owner HUM-10, t1 88cf7e74 msg 2bde4c41: "In the calendar, this should be the title of the
           day"): on Day, Back and the title stand in the open discussion's box (.topic-head__bar, main.css);
           on Month and Week the wrapper draws nothing (display: contents) -->
      <div class="calphone__titlebar" :class="{ 'topic-head__bar': view === 'day' }" data-test="calphone-title-bar">
        <MobileBack />
        <button
          type="button"
          class="calphone__title"
          data-test="calphone-title"
          :aria-label="`${title} - ${t('calendar_phone.pick_month')}`"
          :title="t('calendar_phone.pick_month')"
          @click="openPanel('picker')"
        >
          <span class="calphone__title-text">{{ title }}</span>
          <UiIcon name="chevron-down" :size="16" />
        </button>
      </div>
      <button
        type="button"
        class="calphone__icon"
        data-test="calphone-kind-todo"
        :aria-pressed="kind === 'todo' ? 'true' : 'false'"
        :aria-label="t('calendar_todo.kind')"
        :title="t('calendar_todo.kind')"
        @click="toggleKind"
      >
        <UiIcon name="kind-task" :size="20" />
      </button>
      <button
        type="button"
        class="calphone__icon"
        data-test="calphone-search"
        :aria-label="t('calendar_phone.search')"
        :title="t('calendar_phone.search')"
        @click="openPanel('search')"
      >
        <UiIcon name="search" :size="20" />
      </button>
      <button
        type="button"
        class="calphone__icon"
        data-test="calphone-menu"
        :aria-label="t('calendar_phone.menu')"
        :title="t('calendar_phone.menu')"
        @click="openPanel('menu')"
      >
        <UiIcon name="more" :size="20" />
      </button>
      <!-- the one period announcement (S4-2), outside the turning pages -->
      <span class="sr-only" aria-live="polite" data-test="calphone-live">{{ announced }}</span>
    </header>
    <p v-if="notice" class="calphone__notice" role="status" data-test="calendar-notice" :data-key="notice">
      {{ t(notice) }}
      <template v-if="issueMiss && notice === issueMiss.key">
        <NuxtLink v-if="!issueMiss.denied" :to="localePath(issuePageHref(issueMiss.issue))" class="btn ghost calphone__open" data-test="calendar-notice-open-issue">{{ t('calendar_event.open_issue') }}</NuxtLink>
        <button v-else type="button" class="btn ghost calphone__open" data-test="calendar-notice-open-issue" disabled :title="t('calendar_event.open_issue_denied')">{{ t('calendar_event.open_issue') }}</button>
      </template>
    </p>

    <div
      ref="viewEl"
      class="calphone__view"
      data-test="calphone-view"
      @touchstart.passive="onTouchStart"
      @touchmove.passive="onTouchMove"
      @touchend.passive="onTouchEnd"
      @touchcancel.passive="onTouchCancel"
    >
      <div ref="trackEl" class="calphone__track" :class="{ 'calphone__track--moving': moving }" data-test="calphone-track">
        <div
          v-for="pg in pages"
          :key="pg.key"
          class="calphone__page"
          :class="{ 'calphone__page--side': pg.dir !== 0 }"
          :style="pg.dir !== 0 ? { insetInlineStart: `${pg.dir * 100}%` } : undefined"
          :inert="pg.inert"
          :aria-hidden="pg.inert ? 'true' : undefined"
          data-test="calphone-page"
          :data-dir="pg.dir"
          :data-period="pg.period"
        >
          <!-- T005 / T006 / T007 replace these slots with CalendarPhoneMonth,
               CalendarPhoneWeek and CalendarPhoneDay (each async on first show) -->
          <div class="calphone__scroll">
            <!-- spec 107 E3, T083: "N days to approve · [Approve]" on top of the
                 current page while the period holding today has open closed
                 days; one tap approves them (T013). Inside the scroll, so the
                 view keeps its height (spec 106 H8) and nothing is covered:
                 a row above the view broke H8, an overlay over it took taps -->
            <LazyCalendarHoursWeekStrip v-if="pg.dir === 0" :today="today" class="calphone__strip" />
            <template v-if="kind === 'todo'">
              <CalendarTodoView v-if="pg.dir === 0" :focus="pg.day" :today="today" :view="view" />
            </template>
            <CalendarPhoneWeek
              v-else-if="view === 'week'"
              :day="pg.period"
              :today="today"
              :items="pg.dir === 0 ? items : []"
              :state="pg.dir === 0 ? state : 'loading'"
              @add="openSheet({ day: $event })"
              @open="openPeek"
            />
            <LazyCalendarPhoneMonth
              v-else-if="view === 'month'"
              :day="pg.day"
              :today="today"
              :items="pg.dir === 0 ? items : []"
              :state="pg.dir === 0 ? state : 'loading'"
              :interactive="pg.dir === 0 && !turning"
              @select="pick"
              @open-day="openDay"
              @open="openPeek"
              @add="addOn"
            />
            <div v-else class="calphone__slot" :data-test="`calphone-slot-${view}`" :data-period="pg.period">
              <CalendarPhoneDay v-if="view === 'day'" :day="pg.period" :today="today" :items="pg.dir === 0 ? items : []" @create="onCreate" @peek="openPeek" />
              <template v-else>
                <p class="calphone__slot-title">{{ pg.title }}</p>
                <p class="calphone__slot-note">{{ t('calendar_phone.placeholder') }}</p>
                <ul v-if="pg.dir === 0 && state === 'ready'" class="calphone__slot-list">
                  <li v-for="ev in items" :key="ev.id" class="calphone__slot-row" data-test="calphone-slot-row" :data-id="ev.id" @click="openPeek(ev)">
                    {{ ev.title }}
                  </li>
                </ul>
                <p v-else-if="pg.dir === 0 && state === 'failed'" class="calphone__slot-note">{{ t('calendar.load_failed') }}</p>
              </template>
            </div>
          </div>
        </div>
      </div>
      <button
        v-if="kind !== 'todo'"
        type="button"
        class="calphone__add"
        data-test="calphone-add"
        :aria-label="t('calendar_phone.add')"
        :title="t('calendar_phone.add')"
        @click="openSheet()"
      >
        <UiIcon name="plus" :size="26" />
      </button>
    </div>

    <nav class="calphone__bar" data-test="calphone-bar">
      <button
        type="button"
        class="calphone__btn calphone__today"
        data-test="calphone-today"
        :aria-label="t('calendar_phone.today')"
        @click="goToday"
      >
        <span class="calphone__long">{{ t('calendar_phone.today') }}</span>
        <span class="calphone__short calphone__today-num" aria-hidden="true">{{ Number(today.slice(8)) }}</span>
      </button>
      <div
        class="calphone__seg"
        role="radiogroup"
        data-test="calphone-views"
        :aria-label="t('calendar_phone.views')"
        @keydown="onSegKey"
      >
        <button
          v-for="v in VIEWS"
          :key="v"
          type="button"
          role="radio"
          class="calphone__btn calphone__seg-btn"
          :class="{ 'calphone__seg-btn--on': v === view }"
          :data-test="`calphone-view-${v}`"
          :data-view="v"
          :aria-checked="v === view ? 'true' : 'false'"
          :aria-label="t(`calendar_phone.view_${v}`)"
          :tabindex="v === view ? 0 : -1"
          @click="setView(v)"
        >
          <span class="calphone__long">{{ t(`calendar_phone.view_${v}`) }}</span>
          <span class="calphone__short" aria-hidden="true">{{ t(`calendar_phone.view_short_${v}`) }}</span>
        </button>
      </div>
      <button
        type="button"
        class="calphone__btn calphone__step"
        data-test="calphone-prev"
        :aria-label="t(`calendar_phone.prev_${view}`)"
        :title="t(`calendar_phone.prev_${view}`)"
        @click="turn(-1)"
      >
        <UiIcon name="chevron-left" :size="20" class="calphone__glyph" />
      </button>
      <button
        type="button"
        class="calphone__btn calphone__step"
        data-test="calphone-next"
        :aria-label="t(`calendar_phone.next_${view}`)"
        :title="t(`calendar_phone.next_${view}`)"
        @click="turn(1)"
      >
        <UiIcon name="chevron-right" :size="20" class="calphone__glyph" />
      </button>
    </nav>
    <!-- T008 (add sheet), T009 (peek), T010 (picker, search) open here -->
    <div v-if="panel" hidden data-test="calphone-panel" :data-panel="panel" :data-at-day="panelAt.day" :data-at="addAt?.at" />
    <CalendarPhoneSheet
      v-if="sheetUsed || panel === 'add'"
      :open="panel === 'add'"
      :event="sheetFor.event"
      :day="sheetFor.day || shownDay"
      :today="today"
      :hour="sheetFor.hour"
      :copy="sheetFor.copy"
      :hours="sheetHours"
      @update:open="(v: boolean) => { if (!v && panel === 'add') panel = '' }"
    />
    <!-- T009: an event's peek, its own chunk on the first tap (openPeek is provided to the views) -->
    <LazyCalendarPhonePeek v-if="peekOn" :event="peekEv" :today="today" @close="closePeek" @open-issue="openIssue" @edit="fromPeek($event, false)" @duplicate="fromPeek($event, true)" />
    <!-- spec 107 v1.2 T011 (owner R11): the menu's Hours opens the hours tabs as a sheet -->
    <div v-if="panel === 'menu'" class="calphone-menu-back" data-test="calphone-menu-backdrop" @click.self="panel = ''">
      <div class="calphone-menu" role="menu" data-test="calphone-menu-panel">
        <button type="button" role="menuitem" class="calphone-menu__item" data-test="calphone-menu-hours" @click="panel = 'hours'">
          <UiIcon name="history" :size="18" />{{ t('hours_cal.panel_title') }}
        </button>
      </div>
    </div>
    <div v-if="panel === 'hours'" class="calphone-hours" role="dialog" aria-modal="true" :aria-label="t('hours_cal.panel_title')" data-test="calphone-hours-sheet">
      <LazyCalendarHoursPanel :focus="shownDay" :today="today" closable @open-day="openHoursFromPanel" @close="panel = ''" />
    </div>
    <CalendarPhoneYear v-if="panel === 'picker'" :day="shownDay" :today="today" @pick="jump('month', $event)" @close="panel = ''" />
    <CalendarPhoneSearch v-if="panel === 'search'" :today="today" @open="(day, ev) => { jump('day', day); openPeek(ev) }" @close="panel = ''" />
  </section>
</template>

<script setup lang="ts">
import { useSpoolApi } from '~/composables/useSpoolApi'
import { useMobileStack } from '~/composables/useMobileStack'
import type { CalendarItem } from '~/utils/calendar-mock.mjs'
import { calDeadline } from '~/utils/calendar-event-form.mjs'
import { issuePageHref } from '~/utils/issue-calendar-link.mjs'
import { CAL_PHONE_TODO_VIEWS, CAL_PHONE_VIEWS, calPhoneRange, calPhoneTitle, calPhoneTodoView } from '~/utils/calendar-phone-nav.mjs'
import { calTodoKind } from '~/utils/calendar-desktop-view.mjs'
import { calAddDays } from '~/utils/calendar-year.mjs'
import { useCalendarHours } from '~/composables/useCalendarHours'
import { useCalendarPhoneTurn } from '~/composables/useCalendarPhoneTurn'
import { useCalendarPhoneEvents } from '~/composables/useCalendarPhoneEvents'
import type { CalPhoneCreate } from './CalendarPhoneDay.vue'

const CalendarPhoneWeek = defineAsyncComponent(() => import('./CalendarPhoneWeek.vue'))
/* spec 170 B3: the To-do view, B2's chunk, loaded on the first ?k=todo */
const CalendarTodoView = defineAsyncComponent(() => import('./CalendarTodoView.vue'))

type View = 'month' | 'week' | '3day' | 'day'

const props = defineProps<{ focus: string, today: string }>()
const emit = defineEmits<{ move: [iso: string] }>()

const { t } = useI18n({ useScope: 'global' })
const api = useSpoolApi()
const stack = useMobileStack()
const route = useRoute()
const router = useRouter()

/* FR-002: Week first, then the view last used in this browser */
const VIEW_KEY = 'spool-calendar-phone-view'
function storedView(): View {
  try {
    const v = window.localStorage.getItem(VIEW_KEY)
    return v === 'month' || v === 'day' ? v : 'week'
  } catch { return 'week' }
}
/* SPL-2034: a deadline link (?issue=) opens Day, the stored view untouched */
const eventView = ref<View>(route.query.issue ? 'day' : storedView())
/* spec 170 B3: ?k=todo is the To-do kind; its range is ?v= for this visit,
   else the stored one (the reminder's ?k=todo&v=day opens Day on any phone) */
const kind = computed(() => calTodoKind(route.query))
const view = computed(() => (kind.value === 'todo' ? calPhoneTodoView(route.query.v, eventView.value) as View : eventView.value))
const VIEWS = computed(() => (kind.value === 'todo' ? CAL_PHONE_TODO_VIEWS : CAL_PHONE_VIEWS) as View[])
function setView(v: View) {
  if (v === view.value) return
  if (kind.value === 'todo') {
    void router.replace({ query: { ...route.query, v } })
    return
  }
  eventView.value = v
  try { window.localStorage.setItem(VIEW_KEY, v) } catch { /* storage off: Week next time */ }
}
/* the ?v= before the switch-on: the switch off puts it back, so a range
   picked in the To-do kind outlives neither the kind nor a widened page */
let vBefore: string | undefined
function toggleKind() {
  if (kind.value === 'todo') {
    void router.replace({ query: { ...route.query, k: undefined, v: vBefore } })
    vBefore = undefined
    return
  }
  vBefore = route.query.v ? String(route.query.v) : undefined
  void router.replace({ query: { ...route.query, k: 'todo' } })
}
function onSegKey(e: KeyboardEvent) {
  const steps: Record<string, number> = { ArrowRight: 1, ArrowDown: 1, ArrowLeft: -1, ArrowUp: -1 }
  const step = steps[e.key]
  if (!step) return
  e.preventDefault()
  /* rtl: the row runs right to left, so Left is forward */
  const dir = isRtl() && (e.key === 'ArrowLeft' || e.key === 'ArrowRight') ? -step : step
  const views = VIEWS.value
  const n = views.length
  setView(views[(views.indexOf(view.value) + dir + n) % n]!)
  void nextTick(() => (e.currentTarget as HTMLElement | null)?.querySelector<HTMLElement>('[aria-checked="true"]')?.focus())
}

/* the shown day: follows the route, but a finished page turn shows its
   target at once instead of waiting for the router's round trip */
const shownDay = ref(props.focus)
watch(() => props.focus, (d) => { shownDay.value = d })

/* ---- events: useCalendarPhoneEvents (the shown range, neighbours prefetched) ---- */
const { items, state } = useCalendarPhoneEvents({ api, view, shownDay, today: () => props.today, off: () => kind.value === 'todo' })

const names = computed(() => ({
  months: Array.from({ length: 12 }, (_, i) => t(`calendar.months.m${i + 1}`)),
  weekdays: Array.from({ length: 7 }, (_, i) => t(`calendar.weekdays.d${i + 1}`)),
}))
const titleOf = (day: string) => calPhoneTitle(view.value, day, names.value)
const title = computed(() => titleOf(shownDay.value))
const period = computed(() => calPhoneRange(view.value, shownDay.value)?.from || '')

/* S4-2: the new period is announced once, never on first paint */
const announced = ref('')
watch(title, (v) => { announced.value = v })

const panel = ref<'' | 'picker' | 'search' | 'menu' | 'add' | 'hours'>('')
/* the day a panel opens on (T005: Month's empty state adds on its day) */
const panelAt = ref<{ day?: string }>({})
/* spec 107 v1.2 T011: Back closes the hours sheet */
useMobileStack().overlay(() => panel.value === 'hours', () => { panel.value = '' })
function openPanel(kind: 'picker' | 'search' | 'menu' | 'add', at: { day?: string } = {}) {
  panel.value = kind
  panelAt.value = at
}

/* T005: Month selects a day in place; a second tap opens it in Day */
function pick(day: string) {
  if (day === shownDay.value) return
  shownDay.value = day
  emit('move', day)
}
function openDay(day: string) {
  pick(day)
  setView('day')
}
/* T007: a tap on empty time in Day opens the add sheet on that hour (AC-04) */
const CalendarPhoneDay = defineAsyncComponent(() => import('./CalendarPhoneDay.vue'))
const addAt = shallowRef<CalPhoneCreate | null>(null)
function onCreate(slot: CalPhoneCreate) {
  openSheet({ day: slot.date, hour: Number(slot.start.slice(0, 2)) })
  addAt.value = slot
}
watch(panel, (v) => { if (!v) addAt.value = null })

/* T008: the add / edit sheet, its own chunk on first open. The views and
   the peek open it with inject('calphone-sheet'): a new event on a day (at a
   tapped hour), or an event to edit */
const CalendarPhoneSheet = defineAsyncComponent(() => import('~/components/CalendarPhoneSheet.vue'))
type SheetFor = { event: CalendarItem | null, day: string, hour: number, copy: CalendarItem | null, hours?: string }
const sheetFor = shallowRef<SheetFor>({ event: null, day: '', hour: -1, copy: null })
const sheetUsed = ref(false)
function openSheet(o: Partial<SheetFor> = {}) {
  sheetFor.value = { event: o.event ?? null, day: o.day ?? '', hour: o.hour ?? -1, copy: o.copy ?? null, hours: o.hours ?? '' }
  sheetUsed.value = true
  panel.value = 'add'
}
provide('calphone-sheet', openSheet)

/* spec 107 v1.2 T011 (owner R8, R9): the member's hours of the shown period
   (GET /v1/me/hours); each view draws a Working hours line per working day
   through inject('calphone-hours'), and a tap opens the sheet as the entry
   of type Working hours for that day */
const hoursRange = computed(() => {
  const r = calPhoneRange(view.value, shownDay.value)
  return r ? { first: r.from, last: calAddDays(r.to, -1) } : { first: '', last: '' }
})
const hours = useCalendarHours(() => hoursRange.value, () => props.today)
function openHours(day: string) {
  openSheet({ day, hours: day })
}
provide('calphone-hours', { index: hours.index, open: openHours })
const sheetHours = computed(() => (sheetFor.value.hours ? hours.entryFor(sheetFor.value.hours) : null))
function openHoursFromPanel(day: string) {
  pick(day)
  openHours(day)
}
/* T005: Month's empty state adds on its day */
function addOn(day: string) {
  openSheet({ day })
  panelAt.value = { day }
}

/* T009: a tap on an event opens its peek; the views reach it by inject('calphone-peek').
   Edit hands the event to T008's sheet; Duplicate opens a new event filled from it */
const peekEv = shallowRef<CalendarItem | null>(null)
const peekOn = ref(false)
function openPeek(ev: CalendarItem) {
  peekOn.value = true
  peekEv.value = ev
  /* SPL-2034: a deadline's peek is in the URL (replace, no history entry) */
  if (calDeadline(ev) && route.query.issue !== ev.id) {
    askedIssue = ev.id
    void router.replace({ query: { ...route.query, issue: ev.id, event: undefined } })
  }
}
/* Open issue: one history entry, the day left behind without issue= */
async function openIssue(to: string) {
  peekEv.value = null
  askedIssue = ''
  if (route.query.issue) await router.replace({ query: { ...route.query, issue: undefined } })
  await router.push(to)
}
function closePeek() {
  peekEv.value = null
  if (!route.query.issue) return
  askedIssue = ''
  void router.replace({ query: { ...route.query, issue: undefined } })
}
provide('calphone-peek', openPeek)
function fromPeek(ev: CalendarItem, copy: boolean) {
  peekEv.value = null
  openSheet(copy ? { copy: ev } : { event: ev })
}

/* T010: the month picker and search are async on first open (spec 9.4 #8) */
const CalendarPhoneYear = defineAsyncComponent(() => import('~/components/CalendarPhoneYear.vue'))
const CalendarPhoneSearch = defineAsyncComponent(() => import('~/components/CalendarPhoneSearch.vue'))
/** a picked month opens Month on it, a search result Day on its day (and its peek) */
function jump(v: View, day: string) {
  panel.value = ''
  setView(v)
  if (day === shownDay.value) return
  shownDay.value = day
  emit('move', day)
}

function goToday() {
  if (shownDay.value === props.today) return
  shownDay.value = props.today
  emit('move', props.today)
}

/* 089 T006: /calendar?event=<id> (a reminder's Open) peeks that event once
   the shown range holds it (spec 106 T011, as the desktop's main view) */
const localePath = useLocalePath()
let askedEvent = ''
watch([items, state, () => route.query.event], () => {
  const id = String(route.query.event || '')
  if (!id || id === askedEvent) return
  const ev = items.value.find((x) => x.id === id)
  if (!ev) {
    if (state.value === 'ready') void linkMissing(id, String(route.query.d || ''))
    return
  }
  askedEvent = id
  openPeek(ev)
})
/* t1 9dec05c3 part 3, as the desktop's main view: a linked event the reader
   may not see says "not available to you" on its day, never its title */
const notice = ref('')
let noticeTimer: ReturnType<typeof setTimeout> | undefined
async function linkMissing(id: string, day: string) {
  if (!day) return
  askedEvent = id
  try {
    const { eventSeen } = await import('~/utils/event-link-titles')
    if (await eventSeen(id, day) !== false || String(route.query.event || '') !== id) return
    notice.value = 'calendar_event.not_available'
    clearTimeout(noticeTimer)
    noticeTimer = setTimeout(() => { notice.value = '' }, 6000)
  } catch { /* nothing to say */ }
}
/* SPL-2034: /calendar?d=<day>&issue=<KEY> peeks that deadline once the
   shown day holds it; a miss reads the issue once and says why, beside
   Open issue (disabled when not available), or turns to its day */
let askedIssue = ''
const issueMiss = shallowRef<{ issue: string, key: string, denied: boolean } | null>(null)
watch([items, state, () => route.query.issue], () => {
  const key = String(route.query.issue || '')
  if (!key) { askedIssue = ''; return }
  if (key === askedIssue) return
  const ev = items.value.find((x) => calDeadline(x) && x.id === key)
  if (!ev) {
    if (state.value === 'ready') void issueLinkMissing(key)
    return
  }
  askedIssue = key
  openPeek(ev)
})
async function issueLinkMissing(key: string) {
  askedIssue = key
  const r = calPhoneRange(view.value, shownDay.value)
  if (!r) return
  const { deadlineLinkMiss } = await import('~/utils/issue-calendar-miss.mjs')
  const miss = await deadlineLinkMiss(api, key, r.from, r.to)
  if (String(route.query.issue || '') !== key) return
  if (miss.moveTo) {
    askedIssue = ''
    shownDay.value = miss.moveTo
    emit('move', miss.moveTo)
    return
  }
  issueMiss.value = { issue: key, key: miss.notice, denied: miss.denied }
  clearTimeout(noticeTimer)
  notice.value = miss.notice
}
/* SPL-2034 (D5): on a phone, Back closes an open peek first, then leaves.
   The peek adds no history entry, so the Back that would leave is refused
   (the router puts the URL back) and closes the peek instead. The router
   runs this guard inside its popstate handler, so the event in flight tells
   a Back from an in-app link (Open issue closes the peek before it goes);
   issue= is dropped once the router's own revert (another popstate) landed,
   never while the history still stands on the page Back went to. */
onBeforeRouteLeave(() => {
  if (!peekEv.value || globalThis.event?.type !== 'popstate') return true
  peekEv.value = null
  window.addEventListener('popstate', () => setTimeout(closePeek, 0), { once: true })
  return false
})
onBeforeUnmount(() => clearTimeout(noticeTimer))

/* ---- the page turn (spec 4.3, H2, H6): useCalendarPhoneTurn ---- */
const viewEl = ref<HTMLElement | null>(null)
const trackEl = ref<HTMLElement | null>(null)
const { turning, moving, pages, isRtl, onTouchStart, onTouchMove, onTouchEnd, onTouchCancel, turn } =
  useCalendarPhoneTurn({ view, shownDay, period, title, titleOf, viewEl, trackEl, stack, onMove: (target) => emit('move', target) })
</script>

<style scoped>
.calphone {
  position: relative;
  display: flex;
  flex-direction: column;
  flex: 1 1 auto;
  min-width: 0;
  min-height: 0;
  max-width: 100%;
  overflow-x: clip;
  /* the page ends where the composer dock starts (H8 measures to it) */
  padding-bottom: var(--composer-dock-h, 0px);
  box-sizing: border-box;
  background: var(--color-bg);
}

/* ---- header: one row, <= 48 px at level 3 ---- */
.calphone__open { min-height: 48px; margin-inline-start: 8px; text-decoration: none; }
.calphone__notice {
  margin: 4px 16px;
  padding: 6px 10px;
  border: 1px solid var(--color-warn);
  border-radius: var(--radius-sm);
  background: var(--color-surface);
  font-size: 0.875rem;
  overflow-wrap: anywhere;
}
.calphone__head {
  display: flex;
  align-items: center;
  gap: 2px;
  min-height: 48px;
  padding: 1px 4px;
  box-sizing: border-box;
  min-width: 0;
  border-bottom: 1px solid var(--color-border);
}
.calphone__head :deep(.mobile-back) {
  min-width: var(--tap);
  min-height: var(--tap);
  flex: 0 0 auto;
}
.calphone__title {
  display: inline-flex;
  align-items: center;
  gap: 4px;
  flex: 1 1 auto;
  min-width: 0;
  min-height: var(--tap);
  padding: 0 8px;
  border: 0;
  border-radius: var(--radius);
  background: transparent;
  color: var(--color-heading);
  font: inherit;
  font-size: 1rem;
  font-weight: 600;
  text-align: start;
  cursor: pointer;
}
.calphone__title-text {
  min-width: 0;
  overflow: hidden;
  text-overflow: ellipsis;
  white-space: nowrap;
}
/* SPL-9800: Day's title box. The box, Back's round glyph and its line are the open discussion's
   (.topic-head__bar, main.css); here only its place and its text. It fills the row beside the three
   icon buttons, 1 mm from the edges; the day's name wraps inside it, cut at 2 lines as a discussion's
   title is: a day's name fits them at 360 px in every locale, and two lines fit the 44 px row, so the
   buttons keep their place and the header its one row (spec 106 H8) */
.calphone__titlebar:not(.topic-head__bar) { display: contents; }
.calphone__head:has(> .topic-head__bar) { padding-inline: 1mm; }
.calphone__titlebar.topic-head__bar { flex: 1 1 0; min-height: var(--tap); }
.calphone__titlebar.topic-head__bar > .calphone__title { padding-inline: 4px; color: var(--color-on-accent); line-height: 1.2; }
.calphone__titlebar.topic-head__bar .calphone__title-text { display: -webkit-box; -webkit-box-orient: vertical; -webkit-line-clamp: 2; line-clamp: 2; white-space: normal; overflow-wrap: anywhere; }
.calphone-menu-back { position: fixed; inset: 0; z-index: var(--z-modal); }
.calphone-menu {
  position: absolute;
  inset-block-start: calc(var(--tap) + 8px);
  inset-inline-end: 8px;
  min-inline-size: 180px;
  padding: 4px;
  border: 1px solid var(--color-border);
  border-radius: var(--radius-md);
  background: var(--color-bg);
}
.calphone-menu__item {
  display: flex;
  align-items: center;
  gap: 8px;
  inline-size: 100%;
  min-block-size: var(--tap);
  padding: 0 12px;
  border: 0;
  border-radius: var(--radius-sm);
  background: transparent;
  color: var(--color-fg);
  font: inherit;
  text-align: start;
  cursor: pointer;
}
.calphone-hours {
  position: fixed;
  inset: 0;
  z-index: var(--z-modal);
  display: flex;
  flex-direction: column;
  background: var(--color-bg);
  overflow: auto;
  overscroll-behavior: contain;
}
.calphone__icon {
  display: inline-grid;
  place-items: center;
  flex: 0 0 auto;
  width: var(--tap);
  height: var(--tap);
  border: 0;
  border-radius: var(--radius-pill);
  background: transparent;
  color: var(--color-fg);
  cursor: pointer;
}

/* ---- the view: vertical scroll only, a page turn clips sideways ---- */
.calphone__view {
  position: relative;
  flex: 1 1 auto;
  min-height: 0;
  overflow-x: clip;
  overflow-y: hidden;
  touch-action: pan-y;
  overscroll-behavior: contain;
}
.calphone__track {
  position: relative;
  height: 100%;
}
.calphone__track--moving { will-change: transform; }
.calphone__page {
  position: absolute;
  inset-block: 0;
  inset-inline-start: 0;
  width: 100%;
  backface-visibility: hidden;
}
.calphone__scroll {
  height: 100%;
  overflow-x: hidden;
  overflow-y: auto;
  overscroll-behavior-y: contain;
  box-sizing: border-box;
  /* the + button (56 px) and its 16 px never cover the last row (S4-9) */
  padding: 12px 16px 72px;
}
.calphone__icon[aria-pressed='true'] { background: var(--color-selected); color: var(--color-heading); }
/* spec 107 T083: the week strip, first in the page's scroll */
.calphone__strip { margin-bottom: 12px; }
/* spec 170 B3: the To-do view takes the phone page's own padding */
.calphone__scroll :deep(.cal-todo) { max-width: none; padding: 0; }
.calphone__slot { min-width: 0; }
.calphone__slot-title {
  margin: 0 0 4px;
  font-size: 1rem;
  font-weight: 600;
  color: var(--color-heading);
  overflow-wrap: anywhere;
}
.calphone__slot-note {
  margin: 0 0 12px;
  font-size: 0.875rem;
  color: var(--color-muted);
}
.calphone__slot-list {
  margin: 0;
  padding: 0;
  list-style: none;
}
.calphone__slot-row {
  min-height: var(--tap);
  display: flex;
  align-items: center;
  padding: 0 12px;
  margin-bottom: 6px;
  border-radius: var(--radius-md);
  background: var(--color-surface);
  box-shadow: var(--cal-card-shadow);
  font-size: 0.875rem;
  overflow: hidden;
  text-overflow: ellipsis;
  white-space: nowrap;
}

/* ---- the round + : 56 px, thumb corner, outside the turning pages ---- */
.calphone__add {
  position: absolute;
  inset-inline-end: 16px;
  bottom: calc(16px + env(safe-area-inset-bottom, 0px));
  z-index: 2;
  display: inline-grid;
  place-items: center;
  width: 56px;
  height: 56px;
  padding: 0;
  border: 0;
  border-radius: var(--radius-pill);
  background: var(--color-accent);
  color: var(--color-on-accent);
  box-shadow: var(--cal-card-shadow);
  cursor: pointer;
}
.calphone__add:active { background: var(--color-accent-pressed); }

/* ---- bottom bar: one row, <= 48 px at level 3 ---- */
.calphone__bar {
  display: flex;
  align-items: center;
  gap: 6px;
  min-height: 48px;
  padding: 1px 16px;
  box-sizing: border-box;
  min-width: 0;
  border-top: 1px solid var(--color-border);
  background: var(--color-bg-2);
}
.calphone__btn {
  display: inline-flex;
  align-items: center;
  justify-content: center;
  flex: 0 0 auto;
  min-width: var(--tap);
  min-height: var(--tap);
  padding: 0 10px;
  box-sizing: border-box;
  border: 1px solid var(--color-border);
  border-radius: var(--radius);
  background: var(--color-surface);
  color: var(--color-fg);
  font: inherit;
  font-size: 0.875rem;
  line-height: 1.2;
  white-space: nowrap;
  cursor: pointer;
}
.calphone__today { box-shadow: var(--cal-card-shadow); }
.calphone__btn:active { background: var(--color-selected); }
.calphone__seg {
  display: inline-flex;
  flex: 1 1 auto;
  justify-content: center;
  min-width: 0;
  gap: 2px;
}
.calphone__seg-btn { flex: 1 1 0; min-width: var(--tap); padding: 0 6px; }
.calphone__seg-btn--on {
  background: var(--color-selected);
  color: var(--color-heading);
  font-weight: 600;
  border-color: var(--color-border-strong);
  box-shadow: var(--cal-card-shadow);
}
.calphone__step { padding: 0; }
[dir="rtl"] .calphone__glyph { transform: scaleX(-1); }

.calphone__short { display: none; }
.calphone__today-num {
  min-width: 1.6em;
  padding: 1px 2px;
  border: 1px solid currentColor;
  border-radius: var(--radius);
  font-weight: 600;
  text-align: center;
}
/* S4-1: under 400 px, or at font level 4 and 5, Today is its day number in a
   frame and the segments are M / W / D (the full word stays the name) */
@media (max-width: 399.98px) {
  .calphone__long { display: none; }
  .calphone__short { display: inline-block; }
  .calphone__today { padding: 0; }
}
:root[data-font-size="4"] .calphone__long,
:root[data-font-size="5"] .calphone__long { display: none; }
:root[data-font-size="4"] .calphone__short,
:root[data-font-size="5"] .calphone__short { display: inline-block; }

.calphone button:focus-visible {
  outline: var(--focus-ring-w) solid var(--focus-ring);
  outline-offset: var(--focus-offset);
}

/* S4-7: no tilt, no scale, no smooth scroll; the swipe still swaps pages */
@media (prefers-reduced-motion: reduce) {
  .calphone__scroll { scroll-behavior: auto; }
}
</style>
