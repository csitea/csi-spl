<!-- 022 FR-001..003: the persistent top strip. Tenant drop box + theme
     (owner 2026-09-27: no brand text) | the Omnibox (the one
     MessageComposer, so the ``` code-block composer works in it; plain text
     goes to the page's send target, `/search <q>` opens the search panel,
     `/note <text>` makes a note, spec 155 2.5) | the
     user menu (the former .app-corner, CLE-3402 / spec 021). Spec 109
     FR-008: the language switcher left this bar for the avatar menu and
     Settings -> Language; its 171 px are the 107 timer's room.
     SPL-990 (<= 820 px, the mobile revamp): ONE compact row - the tenant
     switcher (SPL-995: a drop box opening a bottom sheet) ... the avatar
     menu (Back is M1's MobileBack in each pane header). The omnibox leaves
     the row: SPL-1005 (owner, topic 9b58a27b) retired E's floating GO at the
     middle of the right edge and its full-screen sheet - the composer is
     docked at the bottom on EVERY phone level, its bottom-right Send is the
     GO, and `/search` is typed there. The theme, language and notification
     controls live in the avatar menu's bottom sheet. Above 820 px nothing
     here renders differently. -->
<template>
  <header class="top-bar" :class="{ 'top-bar--bottom': atBottom }" data-test="top-bar">
    <div class="top-bar__start" data-test="top-bar-start">
      <!-- owner 2026-09-27: the spool-hub brand text is gone (topic d5504c2b).
           The logo (topic 38ba1dae: the owner's own image, a human and an
           AI in one glowing net) comes first, small; a click opens it at its
           true size in a centred dialog with the slogan (LogoDialog). Then
           the tenant drop box, just before the theme icon. -->
      <button type="button" class="top-bar__logo" data-test="top-bar-logo" :aria-label="t('logo.open')" :title="t('logo.open')" @click="logoOpen = true">
        <img src="/logo.webp" alt="" width="28" height="28" decoding="async">
      </button>
      <LazyLogoDialog v-if="logoOpen" v-model:open="logoOpen" />
      <!-- perf E14: not mounted on a phone (TopBarTenant is the switcher
           there), so its hidden subtree is not in the phone's DOM -->
      <template v-if="!phone"><TenantDropBox /></template>
      <ThemeToggle />
    </div>
    <!-- SPL-995: the tenant switcher, first in the phone row -->
    <TopBarTenant class="top-bar__tenant" />
    <!-- topic c6994436 (lane B): Settings -> Behaviour "at the bottom" moves
         this same box, not a copy, into the dock under the middle pane
         (layouts/default.vue). A Teleport keeps the draft, the picked files
         and the send error across the move. `defer`: the dock renders after
         this bar. The bar keeps one button that puts `/search ` in it.
         SPL-4905: on a desktop with the box at the top, the same button on a
         section with its own search type (docs, calendar, notes). -->
    <button
      v-if="barSearch"
      type="button"
      class="top-bar__search icon-btn"
      data-test="top-bar-search"
      :aria-label="t('search.title')"
      :title="t('search.title')"
      @click="openSearch"
    ><UiIcon name="search" :size="18" /></button>
    <Teleport :to="dockSelector" :disabled="!atBottom" defer>
    <div
      v-show="!(editMode.isEditing && stack.isMobile.value)"
      class="top-bar__omnibox"
      :class="{ 'top-bar__omnibox--bottom': atBottom }"
      data-test="top-bar-omnibox"
      :data-position="atBottom ? 'bottom' : undefined"
      @input="onBoxInput"
    >
      <MessageComposer
        v-show="!composerHidden"
        ref="composer"
        omnibox
        global
        :placeholder="placeholder"
        :busy="busy"
        :send-blocked="!access.can('notes.send') || (!omnibox.target && !noteLine && !multicastN)"
        :multicast="multicastN"
        :dock-target="dockTarget"
        :bottom="atBottom"
        :operators="search.operators"
        @send="onSend"
        @search="onSearch"
        @results="omnibox.focusResults++"
        @ready="onComposerReady"
        @clear-multicast="topicSelect.clear()"
      />
      <!-- SPL-4954: an archived topic takes no input; its header's badge unarchives -->
      <p v-if="composerHidden" class="top-bar__send-note" role="status" data-test="omnibox-topic-archived">{{ t('composer.topic_archived') }}</p>
      <p :id="slashHintId" class="sr-only" data-test="slash-shortcut-hint">{{ t('search.slash_shortcut') }}</p>
      <!-- a send that did not land says so HERE, next to the box
           that still holds the text, and offers the one action that helps -->
      <ErrorNotice
        v-if="sendError"
        class="top-bar__send-error"
        :message="sendError.away ? t('composer.send_failed_away', { place: sendError.at?.name }) : plainErrorDetail(sendError.err) || t(sendError.key, sendFailureParams(sendError.err))"
        :error="sendError.err"
        source="omnibox-send"
        test-id="omnibox-send-error"
        :debug="debugOn"
      >
        <template #detail>
          <button type="button" class="btn ghost" data-test="omnibox-send-retry" @click="retrySend">
            {{ t('composer.send_retry') }}
          </button>
        </template>
      </ErrorNotice>
      <!-- 014 §3.2 (t1 894678f1): the reply landed, in the topic, because the
           agent seat it answered is retired - a note, not an error -->
      <p v-else-if="channelStore.sendNote" class="top-bar__send-note" role="status" data-test="omnibox-send-note">
        {{ t(channelStore.sendNote.key, channelStore.sendNote.params) }}
      </p>
    </div>
    </Teleport>
    <!-- spec 186 4.9: the Omnibox's multicast shows its copies in the Multicast dialog -->
    <LazyMulticastDialog v-if="multicastOpen" />
    <div class="top-bar__end app-corner" data-test="app-corner">
      <!-- owner, t1 be316fdc: the clock sits right of the version; here only
           on a screen that draws no version (useClockHost) -->
      <LastDataClock v-if="clockHost.bar.value" />
      <!-- spec 107 Q7 = B: the hours timer. A plain button until it is
           first used; the timer chunk loads on that click, or at once when
           this device holds a running timer (027: none of it at first paint) -->
      <template v-if="session.claims?.hum">
        <LazyHoursTimer v-if="timerLoad" :ask="timerAsk" />
        <button v-else type="button" class="icon-btn" data-test="hours-timer-open" :aria-label="t('hours_timer.start')" :title="t('hours_timer.start')" @click="timerAsk = timerLoad = true"><UiIcon name="history" :size="18" /></button>
      </template>
      <UserMenu />
    </div>
    <!-- spec 155 2.5 (B9): "Note created" with Open, after a `/note` line -->
    <LazyUndoSnackbar
      v-if="noteMade"
      :key="noteMade.id"
      icon="notes"
      testid="omnibox-note-toast"
      :text="t('notes.created')"
      :undo-label="t('notes.open')"
      :close-label="t('common.close')"
      :duration="NOTE_TOAST_MS"
      @undo="openNote"
      @dismiss="noteMade = null"
    />
  </header>
</template>

<script lang="ts">
type McPick = { task_id: string, channel: string, title: string }

type McChunk = {
  sendNow: (picks: McPick[], text: string, files: File[]) => Promise<boolean>
}

export type OmniboxMulticastHost = {
  busy: boolean
  text: string
  files: File[]
  picks: McPick[]
  setBusy: (on: boolean) => void
  setOpen: (on: boolean) => void
  clear: () => void
  clearError: () => void
  restore: (text: string, files: File[]) => void
  showError: (err: unknown) => void
  load: () => Promise<McChunk>
}

/* SPL-6756: busy is set before the chunk loads. The chunk is the dynamic
   import the caller passes as load. A failed load, or a send that throws,
   puts the typed text back and reports the error. A second call while busy
   does nothing. sendNow returning false is the dialog still holding the
   text, not a lost send. */
export async function runOmniboxMulticast(h: OmniboxMulticastHost): Promise<void> {
  if (h.busy) return
  h.setBusy(true)
  h.clearError()
  try {
    const mc = await h.load()
    h.setOpen(true)
    if (await mc.sendNow(h.picks, h.text, h.files)) h.clear()
  } catch (err) {
    h.showError(err)
    h.restore(h.text, h.files)
  } finally {
    h.setBusy(false)
    h.setOpen(false)
  }
}
</script>

<script setup lang="ts">
import MessageComposer from '@/components/MessageComposer.vue'
import ThemeToggle from '@/components/ThemeToggle.vue'
import { useOmniboxStore } from '~/stores/omnibox'
import { useSearchStore } from '~/stores/search'
import { useEditModeStore } from '~/stores/editMode'
import { useAccessStore } from '~/stores/access'
import { noteTitleOf, omniboxMode, pageNoteLink, shouldLoadOperators } from '~/utils/search.mjs'
import { slashFocusAction, slashFocusContext } from '~/utils/slash-focus.mjs'
import { sendFailureKey, sendFailureParams } from '~/utils/send-failure-key.mjs'
/* SPL-7023 (alert SPL-6957): a 403 channel_box_mismatch says the hub's detail (the channel and its boxes) */
import { plainErrorDetail } from '~/utils/plain-error.mjs'
import { retryWith } from '~/utils/offline-queue.mjs'
import { useChannelStore } from '~/stores/channel'
import { productPath } from '~/utils/signed-out-redirect.mjs'
import ErrorNotice from '~/components/common/ErrorNotice.vue'
import { useSessionStore } from '~/stores/session'
import { debugPanelVisibleFor } from '~/composables/debugAudience.mjs'
import TopBarTenant from '~/components/TopBarTenant.vue'
import LastDataClock from '@/components/LastDataClock.vue'
import { useClockHost } from '~/composables/useClockHost'
import TenantDropBox from '~/components/TenantDropBox.vue'
import { useOmniboxDock } from '~/composables/useOmniboxDock'
import { DOCK_ID } from '~/utils/omnibox-dock.mjs'
import { sectionSearchLine, sectionSearchType } from '~/utils/section-search.mjs'
import { usePhone } from '~/composables/useTouchUi'
import { useMobileStack } from '~/composables/useMobileStack'
import { useTopicSelectStore } from '~/stores/topicSelect'

const { t } = useI18n({ useScope: 'global' })
const clockHost = useClockHost()
const localePath = useLocalePath()
const router = useRouter()
const route = useRoute()
const omnibox = useOmniboxStore()
/* topic 38ba1dae: the logo's true-size dialog, mounted only once asked for */
const logoOpen = ref(false)
const search = useSearchStore()
const session = useSessionStore()
/* SPL-1839: the send error's reference row only with the Debug pane on */
const debugOn = computed(() => session.state === 'in' && debugPanelVisibleFor(session.claims ?? null))
const api = useSpoolApi()
const composer = ref<InstanceType<typeof MessageComposer> | null>(null)
const slashHintId = useId()
const restoreEl = ref<HTMLElement | null>(null)
/* topic c6994436: the Omnibox's place (Settings -> Behaviour), never on a phone */
const editMode = useEditModeStore()
const access = useAccessStore() // 025 §14: a member without notes.send (a visitor) reads and searches
const atBottom = useOmniboxDock()
const phone = usePhone()
const stack = useMobileStack()
const dockSelector = `#${DOCK_ID}`
/* SPL-4905 (owner msg 3b5c61d9 "does not work on desktop"): at the top the
   box itself was the only search, its "?" only the operator help */
const barSearch = computed(() => atBottom.value || Boolean(omnibox.archivedTopic) || (!phone.value && sectionSearchType(route.path) !== ''))
/* SPL-4954: the search line still opens over an archived topic, the box does nothing else there */
const composerHidden = computed(() => Boolean(omnibox.archivedTopic) && !omnibox.searchOpen)
/* the bar's search button: the box is at the bottom now, `/search ` goes in it.
   SPL-4901: on the section's type (utils/section-search.mjs): Calendar and
   Notes open their own search, docs `/search type:doc ` */
function openSearch() {
  const type = sectionSearchType(route.path)
  if (omnibox.openOwnSearch(type)) return
  if (composerHidden.value) return omnibox.openSearch(sectionSearchLine(type))
  composer.value?.setText(sectionSearchLine(type))
  composer.value?.focus()
}

function onDocKey(ev: KeyboardEvent) {
  const root = document.querySelector('[data-test=top-bar-omnibox]')
  const ctx = slashFocusContext(ev, {
    omniboxRoot: root,
    document,
    viewportWidth: window.innerWidth,
    hasRestore: Boolean(restoreEl.value),
  })
  const act = slashFocusAction(ev, ctx)
  if (act === 'focus') {
    ev.preventDefault()
    const prev = document.activeElement
    restoreEl.value = prev instanceof HTMLElement ? prev : null
    if (composerHidden.value) omnibox.openSearch()
    else composer.value?.focus()
    return
  }
  if (act === 'restore') {
    ev.preventDefault()
    ev.stopImmediatePropagation()
    const prev = restoreEl.value
    restoreEl.value = null
    const ta = root?.querySelector('textarea')
    ta?.blur()
    if (prev && document.contains(prev) && prev !== document.body) prev.focus()
  }
}

const placeholder = computed(() => omnibox.target ? omnibox.target.placeholder() : t('search.placeholder_no_target'))
/* SPL-1003: the page's answer to "where does the next post go" (the dock's hint) */
const dockTarget = computed(() => (omnibox.target && omnibox.target.dock ? omnibox.target.dock() : null))
/*
 * Spec 186 4.9 (owner HUM-10, t1 ec411af3, msg f0a3b378): with 2+ topics
 * ticked in a topic list, open topic or not, the Omnibox's send multicasts
 * the text to exactly them; 0 or 1 ticked sends as before. The flow and its
 * dialog load on the first such send (027: not in the first paint).
 */
const topicSelect = useTopicSelectStore()
const multicastOn = Boolean((api as { canMulticastCheck?: () => boolean }).canMulticastCheck?.())
const multicastN = computed(() => (multicastOn && topicSelect.count >= 2 ? topicSelect.count : 0))
const multicastOpen = ref(false)
/* SPL-6756: the chunk loads after the busy guard, inside the handler.
   A failed load used to reject outside the try, after the composer had
   cleared the box on emit, so the text was gone and a second press
   passed the guard. The handler puts the text back and shows the
   send error, as onSend does. */
async function sendMulticast(text: string, files: File[]) {
  await runOmniboxMulticast({
    busy: topicSelect.busy,
    text,
    files,
    picks: [...topicSelect.picks],
    setBusy: (on: boolean) => { topicSelect.busy = on },
    setOpen: (on: boolean) => { multicastOpen.value = on },
    clear: () => topicSelect.clear(),
    clearError: () => { sendError.value = null },
    restore: (body: string, picked: File[]) => { composer.value?.restore(body, picked) },
    showError: (err: unknown) => {
      sendError.value = { key: sendFailureKey(err), err, text, files }
    },
    load: async () => {
      const { useMulticastSend } = await import('~/composables/useMulticastSend')
      return useMulticastSend()
    },
  })
}
const busy = computed(() => (multicastN.value ? topicSelect.busy : Boolean(omnibox.target && omnibox.target.busy && omnibox.target.busy())))

/* CLE-3433. This handler used to be `await target.send(...)` with no catch.
   Vue does not await an emit's listener, so a rejection here became an
   UNHANDLED promise rejection: the composer had already cleared the box on
   the same tick it emitted, and channel.sendLive had already rolled its
   optimistic row back - so a dropped frame left no text, no row and no
   error. That is how the owner's message disappeared on 2026-09-21.

   Now a failure puts the text back in the box, names the reason and offers a
   Retry. Nothing is cleared until the send has resolved. */
const sendError = ref<{ key: string, err: unknown, text: string, files: File[], topicId?: string, channelId?: string, msgId?: string, at?: SendPlace, away?: boolean, resend?: boolean } | null>(null)

/* SPL-10293: the place a message was written for. `feed` is what the channel
   store sends to when it is called (/lobby names its own): it follows the page
   a moment later, so the page's `place` alone does not say where a send goes. */
type SendPlace = { place: string, feed: string, name: string, path: string }
function sendPlace(): SendPlace {
  return {
    place: omnibox.target?.place?.() || '',
    feed: productPath(route.path) === '/lobby' ? '' : `${channelStore.active || ''}|${channelStore.peer || ''}`,
    name: dockTarget.value?.target || '',
    path: route.path,
  }
}
function isAt(at: SendPlace) {
  const now = sendPlace()
  return now.place === at.place && now.feed === at.feed
}

/* 080 T006: the msg_id the failed send carried (stores put it on the error) */
function msgIdOf(err: unknown) {
  const id = err && typeof err === 'object' ? (err as { msgId?: unknown }).msgId : ''
  return typeof id === 'string' ? id : ''
}

async function onSend(text: string, parent?: string, files?: File[], channelId?: string) {
  if (omniboxMode(text) === 'note') return sendNote(text)
  /* an `in: <title>` names its one topic: that stays a normal send */
  if (multicastN.value && !parent) return sendMulticast(text, files || [])
  await post(text, files || [], parent, channelId)
}

/* Retry passes the place it is for: just after a walk back `route` still names the page left */
async function post(text: string, sent: File[], parent?: string, channelId?: string, at = sendPlace()) {
  const target = omnibox.target
  if (!target) return
  /* the line about another place is the only copy of that message: a send here leaves it */
  if (!sendError.value?.away) sendError.value = null
  channelStore.sendNote = null
  try {
    await target.send(text, sent, parent, channelId)
  } catch (err) {
    const away = !isAt(at)
    sendError.value = { key: sendFailureKey(err), err, text, files: sent, topicId: parent, channelId, msgId: msgIdOf(err), at, away }
    /* SPL-10293: an upload may say so seconds later: a next line typed meanwhile stays, Retry holds this one */
    if (!away) composer.value?.restore(text, sent, true)
  }
}

/* spec 155 2.5 (B9): a `/note <text>` line is no post. It makes a note titled
   <text> whose first link is the object the page shows (an open topic, issue
   or calendar entry), then says "Note created" with Open. It needs no send
   target, so on a page with none (/issues) the box sends while it holds a
   `/note` line (noteLine, read from what is typed). The notes store loads
   only here, so it stays out of the first paint. */
const NOTE_TOAST_MS = 8000
const noteLine = ref(false)
const noteMade = ref<{ id: string } | null>(null)
function onBoxInput(ev: Event) {
  if (ev.target instanceof HTMLTextAreaElement) noteLine.value = omniboxMode(ev.target.value) === 'note'
}

/** The new note's id; a refusal is thrown, and a half-made note is deleted. */
async function createNote(title: string): Promise<string> {
  const { useNotesStore } = await import('~/stores/notes')
  const store = useNotesStore()
  const id = await store.create()
  if (!id) throw new Error('notes create')
  /* the address, not the route: a phone writes ?issue= with replaceState (useIssueOpen) */
  const here = new URL(window.location.href)
  const link = pageNoteLink(here.pathname, Object.fromEntries(here.searchParams))
  try {
    await store.patch(id, { title })
    if (link) await store.addLink(id, { ...link, workspace_id: hostTenant() || String(api.tenant || '') || String(session.claims?.t || ''), label: '' })
  } catch (err) {
    void store.remove(id)
    throw err
  }
  return id
}

async function sendNote(text: string) {
  sendError.value = null
  noteMade.value = null
  const title = noteTitleOf(text)
  if (!title) {
    composer.value?.restore(text, [])
    return
  }
  try {
    noteMade.value = { id: await createNote(title) }
    noteLine.value = false
  } catch (err) {
    sendError.value = { key: 'notes.create_failed', err, text, files: [] }
    composer.value?.restore(text, [])
  }
}

function openNote() {
  const id = noteMade.value?.id
  noteMade.value = null
  if (id) void router.push(localePath('/notes?note=' + encodeURIComponent(id)))
}

/* 080 T006 (FR-009): Retry sends the SAME msg_id, so a first copy that did
   reach the hub is de-duped instead of posted twice.
   SPL-10293: it goes only to the place the message was written for; from
   another one, Retry walks back there and the watch below sends it. */
async function retrySend() {
  const failed = sendError.value
  if (!failed) return
  const { at } = failed
  if (at && !isAt(at)) {
    Object.assign(failed, { away: true, resend: true })
    await router.push({ path: at.path, query: at.place.startsWith('t:') ? { topic: at.place.slice(2) } : {} })
    return
  }
  retryWith(failed.msgId || '', failed.text)
  try {
    await (at ? post(failed.text, failed.files, failed.topicId, failed.channelId, at) : onSend(failed.text, failed.topicId, failed.files, failed.channelId))
  } finally {
    retryWith('')
  }
}

/* a send held for the network that the hub then refused for good: its text
   comes back with the reason and a Retry, as a direct failure does */
const channelStore = useChannelStore()
watch(() => channelStore.queueFailure, (f) => {
  if (!f) return
  channelStore.queueFailure = null
  sendError.value = { key: sendFailureKey(f.err), err: f.err, text: f.text, files: [], topicId: f.topicId, channelId: f.channelId, msgId: f.msgId }
  /* SPL-9724: it comes back seconds later; a next line typed meanwhile stays, Retry holds this one */
  composer.value?.restore(f.text, [], true)
})

/* the reader edited the text, or moved on: the old failure is not about what
   is in the box any more. One about another place (SPL-10293) stays until the
   reader is back there: then its text and files are in the box again. */
watch(() => route.fullPath, () => {
  channelStore.sendNote = null
  const f = sendError.value
  const back = Boolean(f?.at && route.path === f.at.path)
  if (f?.away) f.resend = f.resend && back
  else if (!f?.at || !back || !isAt(f.at)) sendError.value = null
})
/* post: after the composer has brought in the place's own draft */
watch(() => Boolean(sendError.value?.away && sendError.value.at && isAt(sendError.value.at)), (back) => {
  const f = sendError.value
  if (!back || !f) return
  f.away = false
  if (f.resend) void retrySend()
  else composer.value?.restore(f.text, f.files, true)
}, { flush: 'post' })

/* SPL-6675 (owner HUM-10, t1 bcfd15e1 msg b996a06b): no results page - a
   search opens its own panel beside the page (SearchPanel) and the page
   stays; the panel keeps its query in the Omnibox, ready to refine */
function onSearch(q: string) {
  search.openPanel(q)
}

function showQuery(box: { setText: (s: string) => void } | null = composer.value) {
  if (search.panelOpen && search.q) box?.setText(`/search ${search.q}`)
}
watch(() => [search.panelOpen, search.q], () => showQuery(), { flush: 'post' })
/* topic c6994436: the Teleport is `defer`red (Vue 3.5 defers it even while
   disabled), so the composer mounts AFTER this bar's onMounted - and a
   re-render can mount it a second time before `composer` points at the new
   one. An open panel's query goes to the box that says it is ready. */
function onComposerReady(box: { setText: (s: string) => void }) {
  showQuery(box)
}
/* SPL-13: closing the search takes its query out of the Omnibox. Left there,
   the `/search …` line kept search mode on every page, and search mode has no
   Attach and no Send - the owner read that as "the attach button is gone". */
watch(() => search.panelOpen, (now, was) => { if (was && !now) composer.value?.leaveSearch() }, { flush: 'post' })

/* 022 catalogue: mock hydrates immediately; live waits for a member session
   so signed-out /channel/lobby does not GET /v1/view/search/operators (401).
   A human who signs in (and never opens /search) still gets autocomplete. */
watch(() => session.state, (st) => {
  if (shouldLoadOperators({ mock: api.mock, sessionState: st })) void search.loadOperators()
}, { immediate: true })

/* spec 107 Q7 = B: load the timer chunk at once only when a timer runs here
   (utils/hours-timer.mjs HOURS_TIMER_KEY, read inline to keep it lazy) */
const timerLoad = ref(false)
const timerAsk = ref(false)
onMounted(() => {
  try { timerLoad.value = !!localStorage.getItem('spool.hours-timer') } catch { /* no storage */ }
  showQuery()
  document.addEventListener('keydown', onDocKey, true)
})
onUnmounted(() => {
  document.removeEventListener('keydown', onDocKey, true)
})
</script>

<style scoped>
.top-bar {
  position: sticky;
  top: 0;
  z-index: var(--z-sticky, 40);
  display: flex;
  align-items: center;
  gap: 12px;
  /* This header is a column flex item of .app-frame. min-height:auto there
     is the content size and beats both height and max-height, so a tall
     omnibox would stretch the bar. Pin all three and do not grow. */
  height: var(--top-bar-h);
  min-height: var(--top-bar-h);
  max-height: var(--top-bar-h);
  flex: 0 0 var(--top-bar-h);
  /* 2px of this bar shows above the omnibox and 2px below it. The bottom
     1px of the bar is the border, so the bottom padding is 1px. */
  padding: var(--top-bar-inset-top) 12px var(--top-bar-inset-bottom);
  background: var(--color-sidebar);
  border-bottom: var(--top-bar-border) solid var(--color-border);
  max-width: 100%;
  min-width: 0;
  box-sizing: border-box;
  overflow: visible;
}
.top-bar__start {
  display: flex;
  align-items: center;
  gap: 4px;
  flex-shrink: 0;
  min-width: 0;
}
.top-bar__logo {
  display: inline-flex;
  flex: 0 0 auto;
  padding: 0;
  border: 0;
  background: none;
  cursor: pointer;
  border-radius: var(--radius-sm);
}
.top-bar__logo img { display: block; width: 28px; height: 28px; border-radius: var(--radius-sm); transition: transform 140ms ease-out, filter 140ms ease-out; }
/* SPL-1150: the logo answers the pointer - a small lift and glow; the
   keyboard ring is the one global :focus-visible rule (main.css) */
.top-bar__logo:hover img,
.top-bar__logo:focus-visible img { transform: scale(1.08); filter: brightness(1.12) drop-shadow(0 0 6px var(--color-accent)); }
.top-bar__logo:active img { transform: scale(0.96); }
@media (prefers-reduced-motion: reduce) {
  .top-bar__logo img { transition: none; }
  .top-bar__logo:hover img,
  .top-bar__logo:focus-visible img,
  .top-bar__logo:active img { transform: none; }
}
.top-bar__omnibox {
  flex: 1;
  min-width: 0;
  max-width: 960px;
  margin-inline: auto;
  position: relative;
  display: flex;
  flex-direction: column;
  align-items: stretch;
  justify-content: flex-start;
  gap: 0;
  /* One-line slot, centred in the bar. min-height:0 stops the composer's
     content minimum from beating max-height; the composer then overflows
     this slot downward, over the page, and the bar stays put. */
  max-height: 100%;
  min-height: 0;
  overflow: visible;
  align-self: center;
}
.top-bar__omnibox > .composer {
  flex: 1 1 auto;
  flex-shrink: 0;
  min-width: 0;
  min-height: 0;
}
.top-bar__send-error {
  position: static;
  margin-top: 4px;
  z-index: 60;
  flex: 0 0 auto;
}
.top-bar__send-note {
  margin: 4px 0 0;
  flex: 0 0 auto;
  font-size: 0.85em;
  color: var(--color-muted);
}
.top-bar__end {
  display: flex;
  align-items: center;
  gap: 6px;
  flex-shrink: 0;
  min-width: 0;
}
/* topic c6994436: the box moved to the bottom dock - the bar keeps its
   height (every offset under it stays), the end group keeps its corner */
.top-bar--bottom .top-bar__end { margin-inline-start: auto; }
.top-bar__search { flex: 0 0 auto; }
/* In the dock (teleported under the middle pane): no one-line slot, full
   pane width, and the send error sits ABOVE the box, next to the feed */
.top-bar__omnibox--bottom {
  flex: none;
  max-width: none;
  max-height: none;
  margin: 0;
  align-self: stretch;
}
.top-bar__omnibox--bottom .top-bar__send-error { order: -1; margin: 0 0 4px; }
.top-bar__omnibox--bottom .top-bar__send-note { order: -1; margin: 0 0 4px; }
/* SPL-990: phone-only parts; above 820 px they take no space at all */
.top-bar__tenant { display: none; }

/* SPL-990 (was FR-003 at 640 px): phones and small tablets. One compact
   row: tenant | search | avatar. The Omnibox is no longer in
   the row: with a send target the composer docks at the bottom (M3,
   MessageComposer `dock`), without one it is hidden; the search icon opens
   it as a full-screen sheet with the composer and its GO at the top. */
@media (max-width: 820px) {
  /* viewport-fit=cover: the bar reaches under the status bar / notch. The
     insets are 0 without a notch; M1's --top-bar-h carries the top one. */
  .top-bar {
    gap: 4px;
    padding-top: calc(var(--top-bar-inset-top) + env(safe-area-inset-top, 0px));
    padding-inline: calc(4px + env(safe-area-inset-left, 0px)) calc(8px + env(safe-area-inset-right, 0px));
  }
  /* SPL-1025 (owner, topic f8950b7f): [logo] [tenant ▾] ... [avatar]. Of the
     start group only the logo stays - the same 28 px image in a 44 px target;
     the desktop drop box hides itself here and the theme is in the avatar menu */
  .top-bar__start { flex: 0 0 auto; gap: 0; }
  .top-bar__start > .theme-picker { display: none; }
  .top-bar__logo { align-items: center; justify-content: center; min-width: var(--tap); min-height: var(--tap); }
  /* SPL-995: [tenant ▾] ... [avatar]; the box hugs the name and shrinks to
     an ellipsis before anything else moves */
  .top-bar__tenant {
    display: flex;
    flex: 0 1 auto;
    min-width: var(--tap);
    max-width: min(20rem, 100%);
  }
  .top-bar__end { margin-inline-start: auto; }
  .top-bar__omnibox { display: none; }
  /* display:contents, never none, while M3's composer is docked: a
     display:none ancestor would hide the fixed bottom dock too. Keyed on the
     composer's own class (SPL-1005: the composer docks on every phone level). */
  .top-bar__omnibox:has(> .composer--dock) { display: contents; }
  .top-bar__send-error {
    position: fixed;
    inset-inline: 8px;
    bottom: calc(var(--kb-inset, 0px) + var(--composer-dock-h, 0px) + 8px);
    margin: 0;
  }
}
</style>
