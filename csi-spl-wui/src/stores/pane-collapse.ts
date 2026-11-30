// Spec 050: the shared collapsed state of the 3 vertical panels (channels,
// topic, threads). A Pinia store, not a composable return, because the toggles
// live inside three sibling components (ChannelSidebar, the middle main in
// layouts/default, the thread pane) and the layout also reads it to size the
// panes — they all need the SAME reactive state, not one instance threaded
// through props. Persistence is localStorage today (key `spool.pane-collapsed`);
// CLE-35099's SPL-1182 lifts the same {channels,topic,threads} shape to the
// account under `pane_collapsed`. See utils/pane-collapse.mjs.
import { defineStore } from 'pinia'
import { ref } from 'vue'
import {
  PANES,
  loadCollapsed,
  saveCollapsed,
  normalizeCollapsed,
} from '~/utils/pane-collapse.mjs'

export type PaneName = 'channels' | 'topic' | 'threads'
type CollapsedMap = Record<PaneName, boolean>

export const usePaneCollapse = defineStore('pane-collapse', () => {
  const collapsed = ref<CollapsedMap>({ channels: false, topic: false, threads: false })
  let loaded = false

  function storage(): Storage | null {
    return typeof window !== 'undefined' ? window.localStorage : null
  }

  /** Hydrate from localStorage once, on the client (the shell is ClientOnly). */
  function load() {
    if (loaded || typeof window === 'undefined') return
    collapsed.value = normalizeCollapsed(loadCollapsed(storage())) as CollapsedMap
    loaded = true
  }

  function set(pane: PaneName, val: boolean) {
    if (!PANES.includes(pane)) return
    collapsed.value = { ...collapsed.value, [pane]: !!val }
    saveCollapsed(storage(), collapsed.value)
  }

  /* SPL-6889 (R7 W1): the topic the reader collapsed the thread pane on, kept
     per tab (sessionStorage, so a reload keeps it and a new tab does not). A
     re-open of THAT topic (a reload with ?topic=, a reconnect re-read) keeps
     the strip; opening any other topic shows the pane. */
  const COLLAPSED_ON = 'spool.pane-collapsed-on'
  function collapsedOn(): string {
    try { return typeof window !== 'undefined' ? window.sessionStorage.getItem(COLLAPSED_ON) || '' : '' } catch { return '' }
  }
  function noteCollapsedOn(id: string) {
    try {
      if (typeof window === 'undefined') return
      if (id) window.sessionStorage.setItem(COLLAPSED_ON, id)
      else window.sessionStorage.removeItem(COLLAPSED_ON)
    } catch { /* private mode: a reload then shows the pane */ }
  }

  /** The triangle. topicId: the topic on screen when the thread pane collapses. */
  function toggle(pane: PaneName, topicId = '') {
    set(pane, !collapsed.value[pane])
    if (pane === 'threads') noteCollapsedOn(collapsed.value.threads ? topicId : '')
  }

  /* SPL-6889 (owner HUM-10, csitea #spool-hub 486aae0a): a topic the reader
     opens (a card, a link, ?topic=) is shown. A thread pane collapsed by its
     triangle stayed a 24 px strip, so every later open drew nothing on the
     right. load() first: an open at boot must not be undone by the hydrate.
     id: the topic being opened; the one the reader collapsed on stays a strip. */
  function showThreads(id = '') {
    load()
    if (!collapsed.value.threads) return
    if (id && id === collapsedOn()) return
    set('threads', false)
    noteCollapsedOn('')
  }

  return { collapsed, load, set, toggle, showThreads }
})
