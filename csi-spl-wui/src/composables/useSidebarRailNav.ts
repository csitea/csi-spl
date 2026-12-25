/*
 * ChannelSidebar's rail and section navigation (r19-01): a rail tab's click,
 * the Issues number. It writes the sidebar's `tab` and `holdFlow` and
 * moves the router; a rail click also closes the search panel (SPL-6675).
 */
import type { Ref } from 'vue'
import { useMobileStack } from '~/composables/useMobileStack'
import { useSectionExit } from '~/composables/useSectionExit'
import { useOperatorPane } from '~/stores/operator-pane'
import { useLiveFeed } from '~/stores/live'
import { useTopicStore } from '~/stores/topic'
import { useSearchStore } from '~/stores/search'
import { chatKind, isSectionPage, railLinkSection } from '~/utils/section-strip.mjs'
import { ARCHIVE_TAB, CALENDAR_TAB, EXPENSES_TAB, ISSUES_TAB, MONITORING_TAB, NOTES_TAB, PEOPLE_TAB, REPORTING_TAB, VIEWS_TAB, tabForPath } from '~/utils/sidebar-tabs.mjs'
import { productPath } from '~/utils/signed-out-redirect.mjs'

const PHONE_LIST_TABS = new Set<string>(['dm', 'channels', 'flow', 'people', 'views'])
const withoutQuery = (path: string) => path.split(/[?#]/)[0]
function railSwitchPath(next: string, kind: string, sectionExit: ReturnType<typeof useSectionExit>, localePath: ReturnType<typeof useLocalePath>) {
  if (next === 'dm' && kind === 'channel') return withoutQuery(sectionExit.target('dm')) || localePath('/dm')
  const back = next === 'channels' && kind === 'dm' ? withoutQuery(sectionExit.target('channels')) : ''
  return back.startsWith('/lobby') ? localePath(back) : back
}

/* a section with a page of its own opens it, unless the route is on it already */
async function openSectionPage(next: string, phoneList: boolean, query: Record<string, string> | undefined, route: { path: string }, localePath: ReturnType<typeof useLocalePath>) {
  if (next === ARCHIVE_TAB && tabForPath(route.path) !== ARCHIVE_TAB) await navigateTo(localePath('/archive'))
  if (next === ISSUES_TAB && query) await navigateTo({ path: localePath('/issues'), query })
  else if (next === ISSUES_TAB) await navigateTo(localePath('/issues'))
  /* CLE-77794: People lands on its index (the "pick someone" card in the
     middle pane); a click on a row then opens /people/<id>. */
  if (next === PEOPLE_TAB && !phoneList && tabForPath(route.path) !== PEOPLE_TAB) await navigateTo(localePath('/people'))
  if (next === CALENDAR_TAB && tabForPath(route.path) !== CALENDAR_TAB) await navigateTo(localePath('/calendar'))
  if (next === MONITORING_TAB && tabForPath(route.path) !== MONITORING_TAB) await navigateTo(localePath('/monitoring'))
  if (next === REPORTING_TAB && tabForPath(route.path) !== REPORTING_TAB) await navigateTo(localePath('/reporting'))
  if (next === NOTES_TAB && tabForPath(route.path) !== NOTES_TAB) await navigateTo(localePath('/notes'))
  if (next === EXPENSES_TAB && tabForPath(route.path) !== EXPENSES_TAB) await navigateTo(localePath('/expenses'))
  /* spec 209: like People, its list is the phone's level 1 */
  if (next === VIEWS_TAB && !phoneList && tabForPath(route.path) !== VIEWS_TAB) await navigateTo(localePath('/views'))
}

/* CLE-77886 (HUM-24, csitea 7930dfbf: no exit from Issues): on a desktop
   Channels / Direct messages / Flow picked over a section page (Issues,
   Event log, ...) also bring back the conversation the reader left - the
   list on the left alone kept the page and read as a dead end. Owner
   (t1 777d6c9a): on a rail-only page (Docs (Qto) /workspace/docs, a Help
   or Docs document) the sidebar hides its list, so the tab alone changed
   nothing and the rail read as frozen: leave it, to the lobby at least.
   SPL-5467 (owner HUM-10 msg d93462e4): no page has a close X now, so the
   rail leaves the pages that had one and are no section page: a Workspace
   settings section, Embed, Roadmap and a goal. */
const X_GONE_PAGE = /^\/(embed|roadmap|goals\/[^/]+)$/
const leavable = (path: string) => (isSectionPage(path) && productPath(path) !== '/') || railLinkSection(path) === 'settings' || X_GONE_PAGE.test(productPath(path))
function sectionLeavePath(next: string, railOnlyPage: boolean, route: { path: string }, sectionExit: ReturnType<typeof useSectionExit>, localePath: ReturnType<typeof useLocalePath>) {
  if (!(next === 'channels' || next === 'dm' || next === 'flow') || !(railOnlyPage || leavable(route.path))) return ''
  const back = withoutQuery(sectionExit.target(next)) || (railOnlyPage ? '/lobby' : '')
  return back.startsWith('/lobby') ? localePath(back) : back
}

/* SPL-8766: the last pick on the rail wins. A section's page takes a moment to
   load; a tab picked meanwhile that opens no page of its own (Channels after
   Views) started no navigation, so the older one still arrived and took the
   reader away. A pick over one still on its way ends it: the router drops a
   pending navigation once the address it is on is pushed. No await here: a
   click acts in its own tick (rail-nav-timing). begin() answers whether a newer
   pick came, for the older one to stop. */
function useLastPick(router: ReturnType<typeof useRouter>) {
  let last = 0, going = 0
  function begin() {
    const mine = ++last
    if (going > 0) void router.push(router.currentRoute.value.fullPath)
    return () => mine !== last
  }
  async function go(nav: () => Promise<unknown>) {
    going++
    try { await nav() } finally { going-- }
  }
  return { begin, go }
}

export function useSidebarRailNav<T extends string>(opts: {
  tab: Ref<T>
  holdFlow: Ref<boolean>
  stripOnly: Readonly<Ref<boolean>>
  onRailLink: Readonly<Ref<boolean>>
  helpRailOnly: Readonly<Ref<boolean>>
  docsRailOnly: Readonly<Ref<boolean>>
}) {
  const { tab, holdFlow, stripOnly, onRailLink, helpRailOnly, docsRailOnly } = opts
  /* the router's own address: useRoute() lags until the page is drawn */
  const router = useRouter()
  const { begin, go } = useLastPick(router)
  const mobileStack = useMobileStack()
  const sectionExit = useSectionExit()
  const localePath = useLocalePath()
  const livePane = useLiveFeed('pane'), topic = useTopicStore(), operatorPane = useOperatorPane()
  /* Flow stays on this page and mixes the
     lists. Direct messages and channels only swap the sidebar. */
  /* owner HUM-10 (t1 27b3ab77 msg 3aee57ba): "no way for me to find out what
     these three issues are" - the Issues number opens the list filtered to
     exactly the issues it counts (?unread=1); the rest of the tab stays the tab */
  function onCountClick(id: T, ev: Event) {
    if (id !== ISSUES_TAB) return
    ev.stopPropagation()
    void selectTab(id, { unread: '1' })
  }
  const selectTab = (next: T, query?: Record<string, string>) => pick(next, query, begin())
  async function pick(next: T, query: Record<string, string> | undefined, ended: () => boolean) {
    /* CLE-77886: on a phone, a tap on the section already selected above its
       own page shows that section's list at level 1 (the Issues epics, ...),
       where the page's Back chevron used to lead */
    if (!query && stripOnly.value && next === tab.value && !onRailLink.value) {
      mobileStack.home()
      return
    }
    holdFlow.value = next === 'flow'
    tab.value = next
    /* CLE-77886: on a phone a section whose content is this sidebar's list
       (Channels, Views, DMs, Flow, People) shows it at level 1 under
       the strip - from a section page's strip too - instead of a bare page */
    const phoneList = mobileStack.isMobile.value && PHONE_LIST_TABS.has(next)
    if (phoneList && mobileStack.level.value > 1) mobileStack.home()
    const railOnlyPage = helpRailOnly.value || docsRailOnly.value
    const leaveTo = mobileStack.isMobile.value ? '' : sectionLeavePath(next, railOnlyPage, router.currentRoute.value, sectionExit, localePath)
    if (leaveTo) await go(async () => navigateTo(leaveTo))
    if (!ended()) await go(() => openSectionPage(next, phoneList, query, router.currentRoute.value, localePath))
  }
  /* SPL-2765 (owner, 2026-10-21): every click on a leftmost section closes the
     reply panel and the list of the section left (a lobby topic left open on a
     DM took a person's note, prd msg 86530802). A way back drops ?topic=; on a
     phone the list is the screen. The panes close after the route: a topic
     closed first replaces ?topic=, which cancelled the navigation. A topic's
     page (/t/<id>) is the thread itself, no reply panel (spec 109 T007). */
  async function railClick(next: T) {
    /* SPL-6675: a section picked on the rail ends the search; its list shows */
    useSearchStore().closePanel()
    const { path } = router.currentRoute.value
    if (/^\/t\/[^/]+$/.test(productPath(path))) return selectTab(next)
    const ended = begin()
    const to = mobileStack.isMobile.value ? '' : railSwitchPath(next, chatKind(path), sectionExit, localePath)
    if (to) await go(async () => navigateTo(to))
    if (!ended()) await pick(next, undefined, ended)
    if (ended()) return
    livePane.close(); topic.close(); operatorPane.close()
  }
  return { selectTab, railClick, onCountClick }
}
