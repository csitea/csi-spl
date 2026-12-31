<!-- Spec 209 sections 4.4, 6 and 6.1 (row W3, SPL-8768; owner HUM-10, t1
     3d9033fa): column 2 of the Views section, the hits of a saved view or of a
     tag, every kind in one list. It is the search panel's list (SideHitList in
     `mode="search"`) with the search panel's walk (useHitCycle): a click or Up /
     Down resting previews the hit in column 3 and this list stays; Enter,
     Shift+O, a double-click or the row's Open opens it for real: a topic stays
     in column 3, any other kind jumps to its own section. `?hit=` keeps the
     chosen hit, so Back from a jump comes back to it. A phone has no column 3
     beside the list: a tap on a topic opens it at level 3, any other hit jumps
     (7.1). The answer is a query, not a stream: opening the view, Refresh and a
     reconnect run it again; a topic frame changes the topic's own row. -->
<template>
  <div ref="scrollEl" class="sidebar-scroll view-hits" data-testid="view-hits" :aria-busy="loading ? 'true' : undefined" @scroll.passive="noteScroll">
    <ul v-if="result && result.warnings.length" class="view-hits__note" data-testid="view-warnings">
      <li v-for="(w, i) in result.warnings" :key="i" class="muted"><code v-if="w.token" dir="ltr">{{ w.token }}</code> {{ w.detail }}</li>
    </ul>
    <template v-if="error">
      <ViewTokenForm v-if="error.status === 401" :detail="error.detail" @saved="refresh" />
      <p v-else-if="error.token === 'bad_query'" class="view-hits__note" role="alert" data-testid="view-bad-query">{{ t('search.bad_query', { detail: error.detail }) }}</p>
      <LazySearchErrorNotice v-else class="view-hits__note" :error="error" test-id="view-error" @retry="refresh" />
    </template>
    <p v-else-if="!result" class="muted view-hits__note" aria-live="polite" data-testid="view-loading">{{ t('search.loading') }}</p>
    <div v-else-if="!rows.length" class="view-hits__note" data-testid="view-zero-hits">
      <p class="muted">{{ zero }}</p>
      <button type="button" class="btn ghost" data-testid="view-zero-open-search" @click="emit('search')">{{ t('views.open_in_search') }}</button>
    </div>
    <SideHitList
      v-else
      ref="listRef"
      mode="search"
      list-test="view-hit-list"
      row-test="view-hit"
      row-menu
      :items="items"
      :active-key="activeKey"
      :label="t('search.results_label', { q: label })"
      @active="(k: string) => (activeKey = k)"
      @open="onOpen"
      @cycle="onCycle"
      @commit="onCommit"
      @menu="onMenu"
      @keydown="onMenuKey"
    >
      <template #group-end="{ group }">
        <button
          v-if="nextOf(group)"
          type="button"
          class="btn ghost view-hits__more"
          :data-testid="'view-more-' + typeOf(group)"
          :disabled="loadingMore === typeOf(group)"
          @click="more(typeOf(group))"
        >{{ loadingMore === typeOf(group) ? t('search.loading') : t('search.load_more') }}</button>
      </template>
    </SideHitList>
    <LazySearchRowMenu
      v-if="menu.row"
      :open="true"
      :x="menu.x"
      :y="menu.y"
      :items="viewHitMenu(menu.row)"
      testid="view-hit-menu"
      @close="menu.row = null"
      @escape="listRef?.focus()"
      @choose="onMenuChoose"
    />
  </div>
</template>

<script lang="ts">
/* each view's own scroll, for this page load: a jump unmounts the list and Back mounts it again */
const scrolls = new Map<string, number>()
</script>

<script setup lang="ts">
import { NavigationFailureType, isNavigationFailure } from 'vue-router'
import SideHitList from '~/components/SideHitList.vue'
import { useCopyText } from '~/composables/useCopyText'
import { useHitCycle } from '~/composables/useHitCycle'
import { type HitFocus, useHitTopic } from '~/composables/useHitTopic'
import { useHumanNames } from '~/composables/useHumanNames'
import { useLive } from '~/composables/useLive'
import { useMobileStack } from '~/composables/useMobileStack'
import { useSearchSideItems } from '~/composables/useSearchSideItems'
import { useAccessStore } from '~/stores/access'
import { useRosterStore } from '~/stores/roster'
import { useSearchRun } from '~/stores/search'
import type { SearchRow } from '~/utils/search.mjs'
import { hitLang, originalHref, searchTarget } from '~/utils/search-results.mjs'
import type { SideHitItem } from '~/utils/side-hit-list'
import { viewHitIcon, viewHitMenu, viewHitPath, withTopicFrame, withTopicMessage } from '~/utils/view-hits'

export type ViewHit = { row: SearchRow, item: SideHitItem, path: string }

const props = defineProps<{
  /** the search line this list runs, and its order ('' = the hub's own) */
  q: string
  sort: string
  /** the page is a tag's (or an AND of tags') */
  tags: string[]
  /** the view's name, or the tags */
  label: string
  /** what the list says when nothing is found */
  zero: string
}>()
const emit = defineEmits<{
  /** the hit column 3 shows; null = a topic is there, or nothing */
  preview: [hit: ViewHit | null]
  /** Open in search */
  search: []
}>()

const { t, te } = useI18n({ useScope: 'global' })
const localePath = useLocalePath()
const route = useRoute()
const router = useRouter()
const access = useAccessStore()
const roster = useRosterStore()
const live = useLive()
const stack = useMobileStack()
const { copy } = useCopyText()
const { showTopic, closeTopic } = useHitTopic()

const { sort: runSort, result, loading, loadingMore, error, run, more } = useSearchRun()
const { rows, byKey, items: plainItems, typeOf, nextOf } = useSearchSideItems({
  search: { get result() { return result.value } }, t, te, names: useHumanNames().names,
})
const items = computed(() => plainItems.value.map((i) => ({ ...i, icon: viewHitIcon(i.type || '') })))
const hitInUrl = () => String(route.query.hit || '')
const activeKey = ref(hitInUrl())
const scrollEl = ref<HTMLElement | null>(null)
const listRef = ref<{ focus: () => void, rowEl: (key: string) => HTMLElement | null } | null>(null)

function noteScroll() {
  if (scrollEl.value) scrolls.set(route.path, scrollEl.value.scrollTop)
}
function refresh() {
  runSort.value = props.sort
  return run(props.q)
}

/* the hit this list wrote to the address last: any other one there is Back, Forward or a click on the view's own row */
let written = activeKey.value
/** The chosen hit in the address: the first one is a new history entry, the next ones replace it. */
async function keepInUrl(key: string) {
  written = key
  if (hitInUrl() === key) return
  const to = { query: { ...route.query, hit: key }, hash: route.hash }
  await (stack.isMobile.value || hitInUrl() ? router.replace(to) : router.push(to))
}
async function show(row: SearchRow, how: HitFocus = '') {
  const to = searchTarget(row)
  if (to && 'topic' in to) {
    emit('preview', null)
    return showTopic(to.topic, to.focus, how)
  }
  const item = items.value.find((i) => i.key === row.key)
  closeTopic()
  if (item) emit('preview', { row, item, path: viewHitPath(row) })
}
/** A click or a key step: the focus stays in the list. A topic's open puts it in column 3 (SPL-8771). */
async function preview(row: SearchRow, how: HitFocus = 'preview') {
  activeKey.value = row.key
  await keepInUrl(row.key)
  if (activeKey.value === row.key) await show(row, how)
}
/** Open for real: a topic in column 3, any other kind in its own section. */
async function commit(row: SearchRow) {
  const to = searchTarget(row)
  if (to && 'topic' in to) return preview(row, 'open')
  activeKey.value = row.key
  await keepInUrl(row.key)
  const path = viewHitPath(row)
  if (path) return void router.push(localePath(path, hitLang(row)))
  if (to && 'tenant' in to) return openTenant(row, to.tenant)
}
async function openTenant(row: SearchRow, tenant: string) {
  if (row.current) return void router.push(localePath('/'))
  const href = await tenantHostUrl(tenant, localePath('/'))
  if (href) window.location.assign(href)
}
const { onOpen, onCycle, onCommit } = useHitCycle<SearchRow>({
  rowOf: (key) => byKey.value.get(key),
  activeKey: () => activeKey.value,
  isMobile: () => stack.isMobile.value,
  preview,
  commit,
  tap: commit,
})
defineExpose({ refresh, open: onCommit })

/* the row's menu: its button, a right-click, the menu key or Shift+F10 */
const menu = reactive<{ row: SearchRow | null, x: number, y: number }>({ row: null, x: 0, y: 0 })
function openMenu(key: string, x: number, y: number) {
  activeKey.value = key
  Object.assign(menu, { row: byKey.value.get(key) || null, x, y })
}
function onMenu(key: string, ev: MouseEvent) {
  ev.preventDefault()
  openMenu(key, ev.clientX, ev.clientY)
}
function onMenuKey(ev: KeyboardEvent, key: string) {
  const el = ev.key === 'ContextMenu' || (ev.key === 'F10' && ev.shiftKey) ? listRef.value?.rowEl(key) : null
  if (!el) return
  ev.preventDefault()
  const r = el.getBoundingClientRect()
  openMenu(key, r.left + 16, r.top + 24)
}
/** the hit's own address: a posted one where it was posted, any other its section */
function hrefOf(row: SearchRow): string {
  const path = viewHitPath(row)
  if (path) return new URL(localePath(path, hitLang(row)), window.location.origin).href
  const self = String(access.me?.humanId || live.identity.value || roster.me?.id || '')
  const href = originalHref(row, { self, pathFor: localePath })
  return href && new URL(href, window.location.origin).href
}
async function onMenuChoose(id: string) {
  const row = menu.row
  menu.row = null
  if (!row) return
  if (id === 'open') return void commit(row)
  const href = hrefOf(row)
  if (id === 'copy' && href) await copy(href)
  else if (id === 'tab' && href) window.open(href, '_blank', 'noopener')
}

/** The first answer after a mount: the scroll and the hit the address names, as they were left. */
async function restore() {
  await nextTick()
  if (scrollEl.value) scrollEl.value.scrollTop = scrolls.get(route.path) || 0
  const row = byKey.value.get(activeKey.value)
  if (!row) return
  if (!document.activeElement || document.activeElement === document.body) listRef.value?.focus()
  if (!stack.isMobile.value) await show(row)
}
function clear() {
  activeKey.value = ''
  emit('preview', null)
  closeTopic()
}
onMounted(async () => {
  await refresh()
  await restore()
})
/* the line was edited */
watch(() => [props.q, props.sort], () => {
  result.value = null
  clear()
  void refresh()
})
watch(() => route.query.hit, () => {
  const key = hitInUrl()
  if (key === written) return
  written = key
  const row = byKey.value.get(key)
  if (!row) return clear()
  activeKey.value = key
  if (!stack.isMobile.value) void show(row)
})
/* 4.4: a click on the view's own row in column 1 runs it again */
const offNav = router.afterEach((to, from, failure) => {
  if (to.path !== route.path || from.path !== to.path) return
  const again = failure ? isNavigationFailure(failure, NavigationFailureType.duplicated) : Boolean(from.query.hit && !to.query.hit)
  if (again) void refresh()
})
const offLive = [
  live.onReconnected(() => { void refresh() }),
  live.onTopic((f: Record<string, unknown>) => { if (result.value) result.value = withTopicFrame(result.value, f, props.tags) }),
  live.onMessage((m) => { if (result.value) result.value = withTopicMessage(result.value, { ...m }) }),
]
onBeforeUnmount(() => {
  offNav()
  for (const off of offLive) off()
})
</script>

<style scoped>
.view-hits { padding: 4px 8px calc(var(--composer-dock-h, 0px) + var(--kb-inset, 0px)); }
.view-hits__note { margin: 0; padding: 12px 8px; list-style: none; }
.view-hits__note > p { margin: 0 0 8px; }
.view-hits__more { margin: 2px 8px 0; }
@media (max-width: 820px) {
  .view-hits__more { min-height: var(--tap); }
  /* 7.1: the chosen hit's Open is a 44 px target that does not grow the row, as
     the ⋯ is, with no outline: it would cross the text. The ⋯ of a hit with no
     time is at the row's end too, so it stays where it is when Open comes, and
     off the text a finger taps */
  .view-hits :deep(.side-hit__open) { min-width: var(--tap); min-height: var(--tap); margin-block: -12px; align-self: center; border-color: transparent; }
  .view-hits :deep(.side-hit__head:not(:has(> .side-hit__when)) > .side-hit__menu) { margin-inline-start: auto; }
}
</style>
