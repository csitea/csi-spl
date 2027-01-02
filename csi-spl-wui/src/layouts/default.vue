<!-- App frame, shaped like the donor WUI's layouts/default.vue: one contained
     .layout box (no document x-scroll), the page content, and the gated
     diagnostics panel LAST so the most recent technical error is literally the
     bottom-most content of the page. The spool shell (sidebar, feed, topic
     panes) stays client-only: it reads sessionStorage/localStorage and opens
     the live socket. Vertical pane dividers are pointer+keyboard resizers.
     022: the persistent top bar (Omnibox, language switcher, user menu) sits
     above the 3-pane shell, which fills the rest of the viewport.
     CLE-3429: exactly ONE topic section at a time (1..1) — see below.
     SPL-989: at <= 820 px ONE panel of the three shows (useMobileStack);
     data-mobile-level is what main.css reads, above 820 px nothing does. -->
<template>
  <div class="layout">
    <!-- 081 T006 (FR-007): the first Tab stop; Enter puts the focus in the
         middle pane (its selected card, else its first). The live region
         says the page after a navigation moved the focus (FR-009). -->
    <a class="skip-link" href="#" data-testid="skip-link" @click.prevent="skipToMsgs">{{ $t('pane.skip_to_msgs') }}</a>
    <div class="sr-only" role="status" aria-live="polite" data-testid="route-announce">{{ routeAnnounce }}</div>
    <ClientOnly>
      <!-- SPL-4264: on a phone the logo bar (TopBar, header.top-bar) goes
           and comes with the section strip - one state, stripAway -->
      <div class="app-frame" :data-mobile-bars-hidden="stripAway ? '1' : undefined">
      <!-- spec 109 T006: on a desktop load of /lobby the feed's first rows
           paint first; the top bar, the rail and panel 1 mount in a later
           task (utils/feed-first.mjs). Until then a box of their size holds
           their place, so nothing moves when they come. -->
      <TopBar v-if="shellIn" />
      <div v-else class="shell-late shell-late--bar" aria-hidden="true" />
      <div
        class="spool-shell"
        ref="shellEl"
        style="max-width:100%;min-width:0"
        :style="[shellStyle, stackStyle]"
        :data-pane-arrange="stack.isMobile.value ? undefined : arrange.arrangement.value"
        :data-pane-stack="stackedOn ? arrange.order.value : undefined"
        :data-pane-focus="stackFocus"
        :data-mobile-level="stack.level.value"
        :data-mobile-topic="topicPaneOpen ? '1' : undefined"
        :data-topic-browse="topicPage ? '1' : undefined"
        :data-mobile-section="sectionStrip ? '1' : undefined"
        :data-mobile-section-page="sectionPage ? '1' : undefined"
        :data-mobile-kbd="kbdFold ? '1' : undefined"
        :data-mobile-strip-hidden="stripAway ? '1' : undefined"
        :data-collapse-channels="collapse.collapsed.channels ? '1' : undefined"
        :data-collapse-topic="mainCollapsed ? '1' : undefined"
        :data-collapse-threads="collapse.collapsed.threads ? '1' : undefined"
        :data-filler="filler"
        @pointerdown.capture="paneFocus.noteEvent"
        @focusin="paneFocus.noteEvent"
        @touchstart.passive="stack.swipe.onTouchStart"
        @touchend.passive="stack.swipe.onTouchEnd"
      >
        <ChannelSidebar v-if="sidebarIn" :inert="(stripAway && sectionStrip) || undefined" />
        <div v-else-if="!shellIn" class="shell-late" aria-hidden="true" :style="{ flex: `0 0 var(${collapse.collapsed.channels ? '--pane-strip-w' : '--sidebar-w'})` }" />
        <!-- 050: a collapsed panel is a strip, so resizing it makes no sense -
             hide the divider that would grow it (also while the middle is a
             strip, which overrides the widths). CLE-35099 owns show*Divider.
             SPL-6675: none while the search panel shrinks the sidebar to its rail. -->
        <PaneDivider
          v-if="shellIn && showSidebarDivider && !paneRailOnly && !collapse.collapsed.channels && !mainCollapsed && !searchStore.panelOpen"
          pane="sidebar"
          :value="displayed.sidebar"
          :min="sidebarBounds.min"
          :max="sidebarBounds.max"
          @input="setSidebar"
          @reset="resetSidebar"
        />
        <!-- SPL-6675 (owner HUM-10, t1 bcfd15e1): the search results, their own
             slide-in panel beside the rail (the sidebar's list hides meanwhile);
             the page right of it shows the previewed hit -->
        <LazySearchPanel v-if="shellIn && searchStore.panelOpen" />
        <template v-if="mountMain">
        <main class="spool-main">
          <slot />
          <!-- topic c6994436 (lane B): the bottom Omnibox dock - under the
               MIDDLE pane only. TopBar teleports its one composer here when
               Settings -> Behaviour says "at the bottom" (never on a phone).
               In the tree whenever this pane is mounted, so the Teleport
               has a target; it takes no room while empty. Phone level 1
               unmounts the pane (mountMain); a phone never docks here. -->
          <div
            :id="DOCK_ID"
            ref="dockEl"
            class="omnibox-dock"
            data-test="omnibox-dock"
            :data-on="dockOn ? 'true' : undefined"
          />
          <!-- 050: the middle (topic/messages) panel's collapse triangle, in its
               bottom corner. Kept a DIRECT child of .spool-main so the collapse
               CSS can hide every sibling and leave only this strip.
               SPL-7178: not on /workspace/docs, where the middle pane is the
               tree and the document: the tree has its own triangle there
               (WorkspaceDocsLayout), and the document never collapses. -->
          <PaneCollapseToggle v-if="!docsTreePage" pane="topic" />
        </main>
        </template>
        <!-- SPL-8708 (spec 078 3.6): stacked, pane 3 sits below pane 2 (or
             above it, SPL-8867 data-pane-stack="topic-top") and this divider
             is horizontal: its value is pane 3's height -->
        <PaneDivider
          v-if="topicPaneOpen && stackedOn && !collapse.collapsed.threads && !mainCollapsed"
          pane="topic"
          orientation="horizontal"
          :topic-top="arrange.topicTop.value"
          :value="arrange.topicH.value"
          :min="arrange.bounds.value.min"
          :max="arrange.bounds.value.max"
          @input="arrange.setTopicH"
          @reset="arrange.resetTopicH"
        />
        <PaneDivider
          v-else-if="topicPaneOpen && !stackedOn && showTopicDivider && !collapse.collapsed.threads && !mainCollapsed"
          pane="topic"
          :value="displayed.topic"
          :min="topicBounds.min"
          :max="topicBounds.max"
          @input="setTopic"
          @reset="resetTopic"
        />
        <!-- (1..1): ONE topic section, whichever store holds it.
             This v-if / v-else chain is the structural half of the invariant —
             the two panes can never both be in the tree, on any route, theme or
             width. Do NOT mount either of them a second time: utils/topic-pane
             is the only place allowed to decide which one renders. -->
        <LiveTopicPane v-if="section === LIVE" />
        <TopicPane v-else-if="section === CHANNEL" />
        <!-- spec 074 T008: the operator console, the third kind of the one section;
             SPL-7577: its words wait in the second catalogue, the pane renders once they are merged -->
        <OperatorPane v-else-if="section === OPERATOR" />
      </div>
      <!-- CLE-77888 (owner, t1 topic 1701ae89): on a phone, the desktop
           footer's dot, bell, note and version as a ~5 mm strip at the very
           bottom, under the docked composer -->
      <MobileStatusStrip v-if="stack.isMobile.value && !docsReading" />
      <!-- SPL-2785: the bouncing dots after a Back, while the screen loads -->
      <MobileBackWait v-if="stack.isMobile.value" />
      <!-- SPL-2516 (qto reading panel row 02): on a phone's docs routes the
           dock and the strip are collapsed; this keeps search one tap away
           (the omnibox store's openSearch brings the dock back in search
           mode) until the docs pages carry their own search icon.
           SPL-4901: Notes collapses the same way, and the button opens the
           section's type (utils/section-search.mjs): `type:doc` on docs,
           the Notes filter on Notes -->
      <button
        v-if="docsReading"
        type="button"
        class="docs-search-open"
        data-test="docs-search-open"
        :aria-label="$t('search.title')"
        :title="$t('search.title')"
        @click="omnibox.openSectionSearch(route.path)"
      ><UiIcon name="search" :size="20" /></button>
      </div>
      <template #fallback>
        <!-- 047 W2: the prerendered shell is the document a stranger's first
             request gets, so the way in to /checkout rides in it.
             SPL-1749 (ui panel item 3): in the outline of the shell - the
             top bar and the sidebar boxes of spec 109, the sidebar at
             --sidebar-w and gone at <= 820 px as in 200.html's skeleton -
             so neither the prerender nor the frame between that skeleton
             and the shell moves anything when the shell mounts. -->
        <div class="app-frame">
          <div class="shell-late shell-late--bar" aria-hidden="true" />
          <div class="spool-shell">
            <div class="shell-late shell-late--side" aria-hidden="true" />
            <div class="login"><p class="muted">{{ $t('app.loading') }}</p><BuyWorkspaceLink /><p class="muted" data-test="shell-about-links"><a href="/about">{{ $t('auth.login.links.about') }}</a> · <a href="/privacy">{{ $t('auth.login.links.privacy') }}</a></p></div>
          </div>
        </div>
      </template>
    </ClientOnly>
    <!-- Renders only for a human who ticked "Debug pane" in Settings →
         Appearance (session claim `diagnostics_enabled`). SPL-1201: the gate is
         the outer v-if below, so everyone else neither downloads the async
         chunk nor mounts the panel. <ClientOnly> keeps it out of the prerender. -->
    <ClientOnly>
      <ErrorSnackbar />
    </ClientOnly>
    <!-- SPL-1024: "Moved to ... · Undo". CLE-77840: EAGER, like the archive
         one below - a lazy chunk is gone on a tab older than the last deploy,
         and chunk-reload then reloads the page instead of showing it -->
    <ClientOnly>
      <MoveUndoToast v-if="move.toast.value" />
    </ClientOnly>
    <!-- SPL-1264: "Archived · Undo". CLE-77840: EAGER, not Lazy - a lazy chunk
         is fetched on the first archive, and on a tab older than the last
         deploy that chunk is gone, so chunk-reload reloaded the page instead
         of showing it (owner: "cannot see this snackbar at all") -->
    <ClientOnly>
      <ArchiveUndoToast v-if="archiveUndo.toast.value" />
    </ClientOnly>
    <!-- SPL-6983: a selection-bar run's count, once the bar is gone (spec 186 7.1.8) -->
    <ClientOnly>
      <LazyTopicBulkToast v-if="topicBulk.notice.value" />
    </ClientOnly>
    <!-- HUM-10 ae2e5093: Shift + ? lists the message keyboard shortcuts; the
         chunk loads on the first Shift + ? only. perf round 6 row 11
         (SPL-2439): Shift + K is off on a phone (KindKeyHost returns on
         usePhone(), the same isMobile ref), so a phone neither fetches the
         host's chunk nor runs its setup -->
    <ClientOnly>
      <LazyKindKeyHost v-if="!stack.isMobile.value" />
      <LazyMsgShortcutsHelp v-if="shortcutsHelp" />
    </ClientOnly>
    <!-- 081 T004: Ctrl + K, the command palette; its chunk loads on the first open -->
    <ClientOnly><LazyCommandPalette v-if="globalKeys.paletteOpen.value" /></ClientOnly>
    <!-- spec 096: "Set a status"; its chunk loads on the first open -->
    <ClientOnly><LazyStatusPicker v-if="statusPicker.open.value" /></ClientOnly>
    <!-- CLE-77840: "Deleted · Undo" after Delete on a reply; eager like the archive one -->
    <ClientOnly>
      <DeleteUndoToast v-if="deleteUndo.toast.value" />
    </ClientOnly>
    <!-- CLE-77852: "Sent to <agent> as a direct message: not a member of
         this channel" after an @-mention of a seated non-member agent; eager
         for the same reason (CLE-77840) -->
    <ClientOnly>
      <MentionDirectToast v-if="mentionDirect.note.value" />
    </ClientOnly>
    <!-- 714c7028: "Merge topic (N messages) into Y?" when a topic is dropped
         on a topic; eager for the same reason (CLE-77840) -->
    <ClientOnly>
      <MergeConfirmDialog v-if="move.mergeAsk.value" />
    </ClientOnly>
    <!-- CLE-77882: "This message is gone or not yours to see" after an open-in-place; eager (CLE-77840) -->
    <ClientOnly>
      <OpenMessageToast v-if="openNotice.notice.value" />
    </ClientOnly>
    <ClientOnly>
      <DebugPanel v-if="debugAllowed" />
    </ClientOnly>
  </div>
</template>

<script setup lang="ts">
import { useStatusPicker } from '~/composables/useStatusPicker'
import { usePaneFocus } from '~/stores/pane-focus'
/* which pane the reader selected last decides where the Omnibox line goes */
const paneFocus = usePaneFocus()
const searchStore = useSearchStore()
/* SPL-1201: the debug pane is off for all but the rare human who ticked
   "Debug pane" (session claim diagnostics_enabled). Statically imported it
   rode in the shell chunk every reader downloads; async + gated on the same
   claim useErrorJournal reads, its chunk loads only for that human. */
const DebugPanel = defineAsyncComponent(() => import('@/components/common/DebugPanel.vue'))
import ErrorSnackbar from '@/components/common/ErrorSnackbar.vue'
import { useSessionStore } from '~/stores/session'
import { debugPanelVisibleFor } from '~/composables/debugAudience.mjs'
import TopBar from '@/components/TopBar.vue'
import BuyWorkspaceLink from '@/components/BuyWorkspaceLink.vue'
/* CLE-77888: phones only, so its chunk is fetched only there */
const MobileStatusStrip = defineAsyncComponent(() => import('@/components/MobileStatusStrip.vue'))
const MobileBackWait = defineAsyncComponent(() => import('@/components/MobileBackWait.vue'))
import PaneCollapseToggle from '@/components/PaneCollapseToggle.vue'
import TopicPaneWait from '@/components/TopicPaneWait.vue'
import { usePaneCollapse } from '~/stores/pane-collapse'
import { fillerPane } from '~/utils/pane-collapse.mjs'
import { isSectionPage, stripScroll } from '~/utils/section-strip.mjs'
import { productPath } from '~/utils/signed-out-redirect.mjs'
import { useTopicStore } from '~/stores/topic'
import { useLiveFeed } from '~/stores/live'
import { usePaneRailOnly, usePaneWidths } from '~/composables/usePaneWidths'
import { usePaneArrange } from '~/composables/usePaneArrange'
import { CHANNEL, LIVE, NONE, OPERATOR, closes, operatorCloses, topicSection } from '~/utils/topic-pane.mjs'
import { useOperatorPane } from '~/stores/operator-pane'
/* spec 074 T008: the operator console's chunk loads on its first open only */
const OperatorPane = defineAsyncComponent(() => import('@/components/OperatorPane.vue'))
/* perf round 6 row 02 (SPL-2363): the two topic panes load on their first
   open too. Auto-imported they rode index.html's modulepreload set (~43 KB
   gzip of home JS) for a reader who never opens a topic. SPL-2817: on a
   phone their place, with its Back, shows from the first frame (not
   suspensible: under the app's Suspense the loading component is ignored). */
const PANE_WAIT = { loadingComponent: TopicPaneWait, delay: 0, suspensible: false }
const LiveTopicPane = defineAsyncComponent({ loader: () => import('@/components/LiveTopicPane.vue'), ...PANE_WAIT })
const TopicPane = defineAsyncComponent({ loader: () => import('@/components/TopicPane.vue'), ...PANE_WAIT })
import { useLive } from '~/composables/useLive'
import { useMessageEdit } from '~/composables/useMessageEdit'
import { topicFrameDrops, topicFrameRows, topicFrameTasks } from '~/utils/topic-archive.mjs'
import { useViewerStore } from '~/stores/viewer'
import { useMobileStack } from '~/composables/useMobileStack'
import { useKeyboardOpen } from '~/composables/useTouchUi'
import { MOBILE_STACK_QUERY, isMobileFrontDoor } from '~/utils/mobile-stack.mjs'
import { isLobbyPath } from '~/utils/lobby-warm.mjs'
import { useSpoolApi } from '~/composables/useSpoolApi'
import { shouldOpenHubSocket } from '~/utils/shell-bootstrap.mjs'
import { useOmniboxDock } from '~/composables/useOmniboxDock'
import { useOmniboxStore } from '~/stores/omnibox'
import { useSearchStore } from '~/stores/search'
import { isDockCollapsedPath } from '~/utils/section-search.mjs'
import { DOCK_ID } from '~/utils/omnibox-dock.mjs'
import { useMove } from '~/composables/useMove'
import { closeArchivedPane, useArchiveUndo } from '~/composables/useArchiveUndo'
import { useTopicBulkNotice } from '~/composables/useTopicBulkNotice'
import { useMsgShortcutsHelp } from '~/composables/useMsgShortcutsHelp'
import { useGlobalKeys } from '~/composables/useGlobalKeys'
import { useShellRouteFocus } from '~/composables/useShellRouteFocus'
import { useDeleteUndo } from '~/composables/useDeleteUndo'
import { useMentionDirectNote } from '~/composables/useMentionPoke'
import { useOpenMessageNotice } from '~/composables/useOpenMessage'

const topic = useTopicStore()
/* SPL-1201: gate the (async) debug pane on the same claim it checks internally,
   so its chunk is fetched only for a human who turned it on. */
const session = useSessionStore()
const debugAllowed = computed(() => session.state === 'in' && debugPanelVisibleFor(session.claims ?? null))
/* 050: the collapsed state of the 3 vertical panels (shared Pinia store, also
   read by each panel's PaneCollapseToggle). Hydrated from localStorage on mount
   below; the shell is ClientOnly so there is no SSR read. */
const collapse = usePaneCollapse()
/* spec 109 T006: on a desktop load of /lobby the top bar, the rail and panel 1
   wait for the feed's first rows (pages/lobby.vue lets them in), SHELL_CAP_MS
   at most. Decided once per document: a later mount finds the state true. */
const SHELL_CAP_MS = 2500
const shellIn = useState('shell-in', () => !(import.meta.client && isLobbyPath(window.location.pathname) && !window.matchMedia(MOBILE_STACK_QUERY).matches))
if (!shellIn.value) setTimeout(() => { shellIn.value = true }, SHELL_CAP_MS)
/* topic c6994436: the bottom dock under the middle pane is on */
const dockOn = useOmniboxDock()
/* its height, for the panes that overlay the middle one (main.css). A ref,
   not onMounted: <ClientOnly> renders the shell after this layout mounts. */
const dockEl = ref<HTMLElement | null>(null)
let dockObserver: ResizeObserver | null = null
function dockHeight() {
  const el = dockEl.value
  const px = dockOn.value && el ? Math.round(el.getBoundingClientRect().height) : 0
  document.documentElement.style.setProperty('--omnibox-dock-h', `${px}px`)
}
watch(dockEl, (el) => {
  dockObserver?.disconnect()
  dockObserver = null
  if (el && typeof ResizeObserver !== 'undefined') {
    dockObserver = new ResizeObserver(dockHeight)
    dockObserver.observe(el)
  }
  dockHeight()
})
watch(dockOn, () => { void nextTick(dockHeight) })
onUnmounted(() => {
  dockObserver?.disconnect()
  document.documentElement.style.removeProperty('--omnibox-dock-h')
})
const livePane = useLiveFeed('pane')
const operatorPane = useOperatorPane()
/* A delete from another tab drops the row from every store this shell holds. */
const live = useLive()
const { dropEverywhere } = useMessageEdit()
/* SPL-1024: another tab's topic_moved / message_moved frame moves the rows here too */
const move = useMove()
/* SPL-1264: the "Archived · Undo" snackbar this tab shows after archiving a card */
const archiveUndo = useArchiveUndo()
const topicBulk = useTopicBulkNotice()
const deleteUndo = useDeleteUndo()
/* HUM-10 ae2e5093: Shift + ? opens the shortcuts list (useMsgShortcuts) */
const shortcutsHelp = useMsgShortcutsHelp()
/* 081 T004: the always-on keys (Ctrl + K) */
const globalKeys = useGlobalKeys()
/* spec 096: the status picker's open state (self row + avatar menu) */
const statusPicker = useStatusPicker()
const mentionDirect = useMentionDirectNote()
const openNotice = useOpenMessageNotice()
let offDeleted = () => {}
let offTopic = () => {}
/* t1 5108d85d: archiving a topic closes the right pane open on it */
const onArchived = (ev: Event) => closeArchivedPane((ev as CustomEvent).detail, live.lobbyTaskId.value)
/* SPL-996: a focusin chooses a pane only right after the reader's own
   navigation key (stores/pane-focus.ts); capture, so a handler that stops
   the key cannot hide it */
const noteKey = (ev: KeyboardEvent) => paneFocus.noteKey(ev)
onMounted(() => {
  collapse.load() /* 050: read the remembered collapsed state on the client */
  document.addEventListener('keydown', noteKey, true)
  window.addEventListener('spool:topic-archived', onArchived)
  offDeleted = live.onDeleted((m) => dropEverywhere(String(m.msg_id || '')))
  /* SPL-983: an archived card leaves the feeds; a deleted topic takes every
     row, and a pane open on one of its tasks has nothing left to show. */
  offTopic = live.onTopic((f) => {
    for (const id of topicFrameDrops(f)) dropEverywhere(id)
    /* SPL-986: and its row leaves the Topics / Flow lists */
    useViewerStore().dropTopics(topicFrameRows(f, live.lobbyTaskId.value))
    const gone = topicFrameTasks(f, live.lobbyTaskId.value)
    if (livePane.taskId && gone.includes(String(livePane.taskId))) livePane.close()
    if (topic.open && gone.includes(String(topic.parentTaskId || ''))) topic.close()
    move.dispatch(f)
  })
})
onUnmounted(() => { offDeleted(); offTopic(); window.removeEventListener('spool:topic-archived', onArchived); document.removeEventListener('keydown', noteKey, true) })
/* the single source of truth for which topic section is on screen. */
/* /t/:id mounts TopicPane inside the page. This shell must not open a
   third column or a second copy of that pane. route is declared here,
   before topicPaneOpen: stack.install reads it during setup. */
const route = useRoute()
/* SPL-9203: the address carries the open search; its code loads with the
   first search, opened or named by the address (composables/useSearchUrl.ts) */
const router = useRouter()
const searchMock = useSpoolApi().mock
let offSearchUrl: (() => void) | null = null
let searchUrlAsked = false
let shellGone = false
watch(() => searchStore.panelOpen || Boolean(route.query.q), async (on) => {
  if (!on || searchUrlAsked || !import.meta.client) return
  searchUrlAsked = true
  const m = await import('~/composables/useSearchUrl').catch(() => null) /* a chunk gone after a deploy: the address stays as it is */
  if (m && !shellGone) offSearchUrl = m.installSearchUrl({ router, mock: searchMock })
}, { immediate: true })
onUnmounted(() => { shellGone = true; offSearchUrl?.() })
const topicPage = computed(() => /^\/t\/[^/]+$/.test(productPath(route.path)))
const section = computed(() => topicPage.value ? NONE : topicSection({ paneTaskId: livePane.taskId, topicOpen: topic.open, operatorOpen: operatorPane.open }))
const topicPaneOpen = computed(() => section.value !== NONE)
/* 050: which panel absorbs the slack the fixed/collapsed panels leave, as a
   data-filler attribute the collapse CSS reads. Normally the middle feed. */
/* SPL-7178 (owner HUM-10, csitea ef232b15): on /workspace/docs the middle
   pane holds the tree and the open document, so a remembered collapse of the
   messages pane never blanks it (the tree collapses on its own there) */
const docsTreePage = computed(() => productPath(route.path) === '/workspace/docs')
const mainCollapsed = computed(() => collapse.collapsed.topic && !docsTreePage.value)
const filler = computed(() => fillerPane({ ...collapse.collapsed, topic: mainCollapsed.value }, topicPaneOpen.value))

/* SPL-989: the phone stack. Level 3 follows either topic store; Back from it
   closes whichever is open, exactly as the pane's own Close does. */
const stack = useMobileStack()
/* SPL-8708 (spec 078 3.6): panes 2 and 3 side by side or stacked; above
   820 px only. Stacked, pane 3 takes no width, so the widths clamp as if it
   were closed, and its height (--topic-h) follows the shell's height. */
const arrange = usePaneArrange()
const stackedOn = computed(() => !stack.isMobile.value && arrange.stacked.value)
const shellEl = ref<HTMLElement | null>(null)
const stackStyle = computed(() => (stackedOn.value ? { '--topic-h': `${arrange.topicH.value}px` } : {}))
const measureShell = () => arrange.measureShell(shellEl.value)
watch([stackedOn, topicPaneOpen], ([on, open]) => { if (on && open) void nextTick(measureShell) })
/* SPL-8990 (spec 078 3.6, owner HUM-10, t1 5cf02e4f, msg a96a6713): stacked,
   the section the reader chose last (stores/pane-focus: a click, a keyboard
   move, a topic opened) is active and the other one is blurred (main.css).
   A choice of pane 1 keeps the last section; nothing chosen yet blurs none. */
const stackActive = ref<'' | 'list' | 'topic'>('')
watch(() => paneFocus.last, (pane) => {
  if (pane === 'middle') stackActive.value = 'list'
  else if (pane === 'right') stackActive.value = 'topic'
}, { immediate: true })
const stackFocus = computed(() => (topicPaneOpen.value && stackedOn.value && !collapse.collapsed.threads && !mainCollapsed.value && stackActive.value) || undefined)
onMounted(() => { window.addEventListener('resize', measureShell); if (stackedOn.value) measureShell() })
onUnmounted(() => window.removeEventListener('resize', measureShell))
stack.install({
  topicOpen: topicPaneOpen,
  closeTopic: () => { livePane.close(); topic.close(); operatorPane.close() },
})
/* SPL-2516: a phone reading /docs or /workspace/docs, with search not open;
   SPL-4901 (owner msg 1497d676): Notes too */
const omnibox = useOmniboxStore()
const docsReading = computed(() => stack.isMobile.value && isDockCollapsedPath(route.path) && !omnibox.searchOpen)
/* E08 (perf 20261004): phone level 1 CSS-hides this pane (main.css,
   data-mobile-level="1") and the reader never sees its ~120 nodes. Unmount
   it. Levels 2 and 3, and every width above 820 px, keep it: level 3 hides
   the page with CSS so Back does not rebuild it, and a page's own right
   panel lives inside main. While the page is unmounted, this watch holds
   the topic-list follow the front door used to start. It returns at once
   while main is mounted, so a desktop leave still unfollows from the page. */
const mountMain = computed(() => !(stack.isMobile.value && stack.level.value === 1))
/* A cold load of /?topic= hydrates against the query-less prerender, so
   the first level is 1 and this pane is unmounted. The page that would
   open the right pane never mounts, and the pane never appears. Open it
   from here; level 3 then mounts the page. A phone home with no topic
   id stays unmounted. */
const frontTopic = useSettledQuery('topic')
watch(frontTopic.value, (id) => {
  if (!import.meta.client || !stack.isMobile.value) return
  if (!isMobileFrontDoor(route.path)) return
  if (!/^[0-9a-f-]{36}$/i.test(id)) return
  if (String(livePane.taskId || '') === id) return
  void livePane.open(id)
}, { immediate: true })
const frontApi = useSpoolApi()
const frontViewer = useViewerStore()
let frontStarted = false
watch([mountMain, () => frontApi.mock || String(session.state) === 'in'], ([mounted, ready]) => {
  if (mounted || !ready || !import.meta.client || frontStarted) return
  frontStarted = true
  void frontViewer.loadTopics().then(() => {
    if (shouldOpenHubSocket(session.state, frontApi.mock)) frontViewer.follow()
  })
}, { immediate: true, flush: 'post' })
/* the route-change close, focus and live region, the skip link and the vim
   keys (composables/useShellRouteFocus.ts) */
const { routeAnnounce, skipToMsgs, startVim, dispose: disposeRouteFocus } = useShellRouteFocus({
  session, isMobile: stack.isMobile, topicPaneOpen, livePane, topic, operatorPane,
})
onMounted(startVim)
onUnmounted(disposeRouteFocus)
/* SPL-3785 (owner HUM-10, t1 c3e53990 msg 1f55e7e1: "whenever one has
   entered the first level of it, it should always be shown"; pick B, msg
   323d03f6): on a phone the section strip is on top at EVERY level past 1 -
   a channel, a topic, a reply, a person, an agent, a settings section - and a
   drill-down's own header and Back sit under it. Only a section's own page
   (sectionPage) gives up its header: the selected control names it. */
const sectionStrip = computed(() => stack.isMobile.value && stack.level.value !== 1)
const sectionPage = computed(() => sectionStrip.value && stack.level.value === 2 && isSectionPage(route.path))
/* SPL-3785 slice 3 (spec 043 strip behaviour, section 5): while the
   on-screen keyboard is up the strip folds away, so the field and the
   composer keep the room; it is back at the same place when the keyboard
   goes. useKeyboardOpen is the signal: --kb-inset (the visualViewport, iOS)
   or, on Android (owner, t1 c3e53990 msg d4459f4c), the page itself shorter
   than before a field took the focus (utils/touch-ui layoutKeyboardStep). */
const kbOpen = import.meta.client ? useKeyboardOpen() : ref(false)
const kbdFold = computed(() => sectionStrip.value && kbOpen.value)
/* SPL-3785 slice 6 (owner pick B, t1 c3e53990 poll 12414c26): the strip
   slides away while the reader scrolls a pane down and comes back on a scroll
   up, at the top (utils/section-strip stripScroll), on any route or level
   change (Back, a tab) and when focus goes into it; inert while away. One
   capture listener on the document sees every pane's scroll. Only a scroll
   within STRIP_INPUT_MS of the reader's own touch, wheel or key counts, so a
   feed that jumps to its newest row by itself never hides it. Each change
   waits STRIP_QUIET_MS: the pane grows by the strip's height, and the
   browser clamping scrollTop at the end must not bring it straight back. */
/* SPL-4264 (owner HUM-10, t1 9b62ee09 msg d9d12c8c): the logo bar above
   it follows the same state, so both bars go and come together (main.css,
   .app-frame[data-mobile-bars-hidden]). */
/* SPL-4264: a touch counts only while the finger is down and moved at once
   (a swipe; a fling starts then). A finger held STRIP_HOLD_MS before it moves
   is a hold-drag (a card, a calendar event): the bars stay as they are, so
   nothing shifts under it. A scroll by code after the finger is up never
   counts: both bars are 119 px, enough to move a card from under a press. */
/* SPL-5407: a pane scrolled to its end grows when the bars go, so the browser
   pulls its scrollTop back to the new end. On a slow phone that lands after
   STRIP_QUIET_MS and read as a scroll up (6x CPU: 4/10 came back). A move up
   that stops exactly at the end is that pull-back: the reader's own scroll up
   always leaves it. At the top (y 0) the strip still comes back, so a pane
   that no longer scrolls never keeps the bars away. */
const STRIP_INPUT_MS = 600
const STRIP_QUIET_MS = 400
const STRIP_HOLD_MS = 250
const stripHidden = ref(false)
/* SPL-8659 (owner HUM-10, t1 dfa6d90c msg 2ea9d305): the Qto doc view
   (/workspace/docs) slides the bars away on scroll like a topic does; it
   replaces SPL-7384's persistent bars there.
   SPL-9840 (owner HUM-10, t1 88cf7e74 msg 870c3145): at level 1 too, over any
   section's list (.sidebar-scroll). There the strip is one part of the sidebar
   on screen, so only it goes (main.css): the list and its head stay, live */
const stripAway = computed(() => stack.isMobile.value && stripHidden.value)
const stripAnchor = new WeakMap<object, number>()
/* SPL-9840 W1: the list the bars went away over; a resize may leave it unable to scroll */
let stripEl: Element | null = null
let stripInputAt = -Infinity
let stripQuietTill = 0
let stripTouch: '' | 'down' | 'swipe' | 'hold' = ''
let stripTouchAt = 0
const stripInput = () => { stripInputAt = performance.now() }
const stripTouchStart = () => { stripTouch = 'down'; stripTouchAt = performance.now() }
const stripTouchMove = () => {
  if (stripTouch === 'down') stripTouch = performance.now() - stripTouchAt >= STRIP_HOLD_MS ? 'hold' : 'swipe'
}
const stripTouchEnd = () => { stripTouch = '' }
const STRIP_TOUCH: [string, () => void][] = [
  ['touchstart', stripTouchStart], ['touchmove', stripTouchMove], ['touchend', stripTouchEnd], ['touchcancel', stripTouchEnd],
]
/** the reader's own scroll: a swipe under the finger, or a wheel or key just now */
const stripByReader = (now: number) => stripTouch === 'swipe' || (stripTouch === '' && now - stripInputAt <= STRIP_INPUT_MS)
/* SPL-9713: what goes away gives its height to the pane. A list no longer than
   that (16 px: the rows' gaps) would stop scrolling, and no scroll could
   bring the bars and an open topic's rows back: they stay. */
const STRIP = '.spool-shell > .sidebar .sidebar-rail'
const STRIP_GOES = `.app-frame > header.top-bar, ${STRIP}, .feed-header__row2, .topic-band, .topic-head__row2`
const stripFits = (el: Element) => el.scrollHeight - el.clientHeight
  <= [...document.querySelectorAll<HTMLElement>(STRIP_GOES)].reduce((h, e) => h + e.offsetHeight, 16)
function onStripScroll(e: Event) {
  if (!stack.isMobile.value) return
  const el = e.target instanceof Element ? e.target : document.scrollingElement
  /* SPL-6106 (owner HUM-10 t1 b08c3fa8, "as soon as I scroll, the dropdown
     list disappears"): a modal's own list (the top bar's tenant sheet) is
     not a pane; hiding the bars there hid the sheet with its header */
  if (!el || el.closest('[aria-modal="true"]')) return
  if (stack.level.value === 1 ? !el.matches('.spool-shell > .sidebar .sidebar-scroll') : el.closest('.spool-shell > .sidebar')) return
  stripEl = el
  const y = el.scrollTop
  const next = stripScroll(stripAnchor.get(el) ?? y, y, stripHidden.value)
  stripAnchor.set(el, next.anchor)
  const now = performance.now()
  if (next.hidden === stripHidden.value || now < stripQuietTill || !stripByReader(now)) return
  if (next.hidden ? stripFits(el) : y > 0 && y >= el.scrollHeight - el.clientHeight - 1) return
  const strip = document.querySelector<HTMLElement>(STRIP)
  if (next.hidden && strip) strip.closest<HTMLElement>('.sidebar')?.style.setProperty('--mobile-strip-h', `${strip.offsetHeight}px`)
  stripHidden.value = next.hidden
  stripQuietTill = now + STRIP_QUIET_MS
}
/* SPL-9840: a tab or a filter over a level-1 list too (Channels | Tags, People):
   the list it shows may be too short to scroll the bars back */
function onStripFocus(e: Event) {
  if (e.target instanceof Element && e.target.closest(`${STRIP}, .spool-shell > .sidebar :is([role="tab"], [aria-pressed], .sidebar-filter)`)) stripHidden.value = false
}
/* SPL-9840 W1: a phone turned (or any resize) can leave the list the bars went
   away over unable to scroll, and only a scroll brings them back: then the
   resize does. A phone also fires resize when its own address bar slides away
   or its keyboard opens, in the middle of a scroll: a list that still scrolls
   keeps the bars as they are, so only a list that cannot scroll at all counts */
function onStripResize() {
  if (stripHidden.value && stripEl && stripEl.scrollHeight - stripEl.clientHeight <= 1) stripHidden.value = false
}
const STRIP_INPUTS = ['wheel', 'keydown'] as const
const STRIP_BACK = ['focusin', 'click', 'input'] as const
onMounted(() => {
  document.addEventListener('scroll', onStripScroll, { capture: true, passive: true })
  window.addEventListener('resize', onStripResize)
  for (const t of STRIP_BACK) document.addEventListener(t, onStripFocus)
  for (const t of STRIP_INPUTS) document.addEventListener(t, stripInput, { capture: true, passive: true })
  for (const [t, f] of STRIP_TOUCH) document.addEventListener(t, f, { capture: true, passive: true })
})
onUnmounted(() => {
  document.removeEventListener('scroll', onStripScroll, { capture: true })
  window.removeEventListener('resize', onStripResize)
  for (const t of STRIP_BACK) document.removeEventListener(t, onStripFocus)
  for (const t of STRIP_INPUTS) document.removeEventListener(t, stripInput, { capture: true })
  for (const [t, f] of STRIP_TOUCH) document.removeEventListener(t, f, { capture: true })
})
watch(() => [route.fullPath, stack.level.value], () => { stripHidden.value = false })
/* SPL-3785 retires two phone rules that only held while the strip left at
   level 2 and 3: the tablet's channel strip beside the one panel (SPL-2145,
   TabletStrip) and the sidebar's idle mount at a level-2/3 boot (SPL-2436,
   perf round 6 row 07). The sidebar IS the strip there now, so it mounts with
   the shell, as on a desktop. */
const sidebarIn = shellIn

/* CLE-3429, the state half of 1..1: opening one section closes the other, so
   the section the reader opened LAST is the one they see. Without this a stale
   live pane would outrank a freshly opened channel topic and the click would
   look dead. `flush: 'sync'` so the losing store is cleared before the render
   that would otherwise show the wrong pane for one frame. Neither watcher can
   re-trigger the other: closing only ever writes the falsy side. */
watch(() => livePane.taskId, (id) => {
  if (id && closes(LIVE, { topicOpen: topic.open }) === CHANNEL) topic.close()
}, { flush: 'sync' })
watch(() => topic.open, (open) => {
  if (open && closes(CHANNEL, { paneTaskId: livePane.taskId }) === LIVE) livePane.close()
}, { flush: 'sync' })
/* spec 074 T008: the operator console takes the same slot, both ways */
watch(() => [Boolean(livePane.taskId), topic.open] as const, ([live, chan], [wasLive, wasChan]) => {
  const opened = (live && !wasLive) ? LIVE : (chan && !wasChan) ? CHANNEL : ''
  if (opened && operatorCloses(opened, { operatorOpen: operatorPane.open }).length) operatorPane.close()
}, { flush: 'sync' })
watch(() => operatorPane.open, (open) => {
  if (!open) return
  for (const s of operatorCloses(OPERATOR, { paneTaskId: livePane.taskId, topicOpen: topic.open })) {
    if (s === LIVE) livePane.close()
    if (s === CHANNEL) topic.close()
  }
}, { flush: 'sync' })

const {
  displayed,
  sidebarBounds,
  topicBounds,
  showSidebarDivider,
  showTopicDivider,
  shellStyle,
  setSidebar,
  setTopic,
  resetSidebar,
  resetTopic,
} = usePaneWidths({ topicOpen: computed(() => topicPaneOpen.value && !stackedOn.value) })
/* SPL-6821: on a rail-only page the sidebar is the icon rail and its divider
   would move nothing; a page with a left panel of its own draws one (SECTION_PANE) */
const paneRailOnly = usePaneRailOnly()
</script>

<style scoped>
/* 081 T006: off screen until it holds the focus */
.skip-link {
  position: absolute;
  left: 0.5rem;
  top: -10rem;
  z-index: var(--z-overlay);
  padding: 0.5rem 0.75rem;
  border-radius: var(--radius-sm);
  background: var(--color-bg);
  color: var(--color-fg);
  box-shadow: var(--focus-3d);
}
.skip-link:focus {
  top: 0.5rem;
}
/* spec 109 T006: the place of the top bar / the rail until they mount */
.shell-late {
  align-self: stretch;
  background: var(--color-sidebar);
}
.shell-late--bar {
  flex: 0 0 var(--top-bar-h);
}
.shell-late--side {
  flex: 0 0 var(--sidebar-w);
}
.shell-late--side + .login {
  flex: 1 1 auto;
  min-width: 0;
}
@media (max-width: 820px) {
  .shell-late--side {
    display: none;
  }
}
/* SPL-2516: the compact search button on a phone's docs routes, the bottom
   start corner (the page's own + sits at the end corner), a 48 px target */
.docs-search-open {
  position: fixed;
  inset-inline-start: 16px;
  bottom: calc(16px + env(safe-area-inset-bottom, 0px));
  z-index: 15;
  display: inline-flex;
  align-items: center;
  justify-content: center;
  width: 48px;
  height: 48px;
  padding: 0;
  border: 1px solid var(--color-border);
  border-radius: 50%;
  background: var(--color-sidebar);
  color: var(--color-fg);
  cursor: pointer;
  box-shadow: 0 3px 5px rgba(0, 0, 0, 0.2), 0 6px 10px rgba(0, 0, 0, 0.14);
}
.layout {
  max-width: 100%;
  min-width: 0;
  height: 100%;
  max-height: 100%;
  display: flex;
  flex-direction: column;
  overflow: hidden;
}
</style>
