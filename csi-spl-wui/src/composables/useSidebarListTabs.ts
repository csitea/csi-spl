import type { Ref } from 'vue'
import { LIST_TABS, listTabOf, restoresListTab } from '~/utils/list-tabs.mjs'
import { productPath } from '~/utils/signed-out-redirect.mjs'

/*
 * SPL-7385 (owner HUM-10, t1 4aebdaf5, poll 325d9800 answer A): the left
 * panel's three list tabs, "Channels | Tags | Recent", the Channels
 * section's sub-panels. The tab last picked is remembered per user and
 * workspace (the hub's list_tab preference) and opens again on the next
 * load, unless the page names its own place (a /channel/ or /tag/ page).
 */
export type ChannelsSub = 'channels' | 'tags' | 'recent'

type Opts = {
  tab: Ref<string>
  channelsSub: Ref<ChannelsSub>
  /* late-bound: the rail navigation is set up after the sub-tab state */
  railClick: (id: 'channels') => Promise<unknown>
}

const LABELS: Record<ChannelsSub, string> = {
  channels: 'sidebar.channels',
  tags: 'sidebar.topic_tags',
  recent: 'sidebar.recent',
}

export function useSidebarListTabs(o: Opts) {
  const session = useSessionStore()
  const auth = useAuthClient()
  const route = useRoute()
  const mock = String(useRuntimeConfig().public.useMock) !== '0'

  /* the remembered tab is restored once, when the session's claims arrive */
  let restored = false

  const listTabs = (LIST_TABS as readonly ChannelsSub[]).map((id) => ({ id, labelKey: LABELS[id] }))

  /* The save lives here, in the sidebar's chunk, not in the auth client or
     the session store: both are on the first screen, whose budget has no
     room (ci_initial_gzip_kb). saveViewPref PUTs any one preference key;
     the e2e mock keeps the pick in its session claims, so a reload reads it. */
  function remember(id: ChannelsSub) {
    if (!session.claims || session.claims.list_tab === id) return
    session.claims = { ...session.claims, list_tab: id }
    const saved = mock
      ? import('~/utils/act-as-mock.mjs').then((m) => m.mockSaveClaims({ list_tab: id }))
      : auth.saveViewPref('list_tab', id)
    void saved.catch(() => null)
  }

  async function pickListTab(id: ChannelsSub) {
    /* a click before the claims arrive is never overwritten by the restore (a-135 R7 W3) */
    restored = true
    remember(id)
    if (o.tab.value !== 'channels') await o.railClick('channels')
    o.channelsSub.value = id
  }

  /* WAI-ARIA tabs: Left / Right step (wrapping), Home / End the ends; focus follows */
  function onListTabKey(e: KeyboardEvent) {
    if (e.ctrlKey || e.metaKey || e.altKey) return
    const ids = listTabs.map((x) => x.id)
    const i = ids.indexOf(o.channelsSub.value)
    const el = e.currentTarget as HTMLElement | null
    const rtl = Boolean(el && getComputedStyle(el).direction === 'rtl')
    const step = { ArrowLeft: rtl ? 1 : -1, ArrowRight: rtl ? -1 : 1 }[e.key as 'ArrowLeft' | 'ArrowRight']
    const to = e.key === 'Home' ? ids[0] : e.key === 'End' ? ids[ids.length - 1] : step ? ids[(i + step + ids.length) % ids.length] : undefined
    if (!to) return
    e.preventDefault()
    void pickListTab(to).then(() => nextTick(() => document.getElementById('channels-subtab-' + to)?.focus()))
  }

  watch(() => session.claims?.list_tab, (v) => {
    const pick = listTabOf(v) as ChannelsSub | null
    if (restored || !pick) return
    restored = true
    if (!restoresListTab(productPath(route.path))) return
    o.channelsSub.value = pick
  }, { immediate: true })

  return { listTabs, pickListTab, onListTabKey }
}
