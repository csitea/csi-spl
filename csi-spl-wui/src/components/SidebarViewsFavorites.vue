<!-- Spec 209 4.4, 4.5 (row W2, SPL-8767; owner HUM-10, t1 3d9033fa: "on the
     first tabl eit would have the favorites - aka saved searches"): the
     person's saved views in their own order. A row opens /views/v/<view_id>;
     its ⋯ button, always shown, holds Rename, Edit search, Move up, Move down
     and Delete. A row is also dragged with a mouse or a pen, and moved with
     Alt + ArrowUp / ArrowDown. A phone moves it from the menu. The hub's
     built-in Unanswered polls (4.9, row W5, SPL-8770) is first, with no ⋯
     button, no drag and no Alt + arrow. Mounted lazily by SidebarViews.vue. -->
<template>
  <div class="views-fav" data-testid="views-favorites">
    <p v-if="failed" class="views-fav__note" role="alert" data-testid="views-failed">
      {{ t('views.load_failed') }}
      <button type="button" class="btn ghost" @click="load">{{ t('plain_err.retry') }}</button>
    </p>
    <p v-if="refused" class="views-fav__note views-fav__error" role="alert" data-testid="views-refused">{{ refused }}</p>
    <ul ref="listEl" class="views-fav__list">
      <li
        v-for="v in rows"
        :key="v.view_id"
        class="views-row"
        :class="{ 'views-row--dragging': drag.draggingId.value === v.view_id }"
        :data-view-id="v.view_id"
        :data-reorder-id="v.builtin ? undefined : v.view_id"
        data-testid="view-row"
      >
        <NuxtLink
          class="nav-item"
          draggable="false"
          :class="{ active: isOpen(v) }"
          :aria-current="isOpen(v) ? 'page' : undefined"
          :aria-keyshortcuts="v.builtin ? undefined : 'Alt+ArrowUp Alt+ArrowDown'"
          :title="v.q"
          :to="localePath(v.pending ? '/views' : '/views/v/' + v.view_id)"
          @pointerdown="onDown($event, v)"
          @keydown="onRowKey($event, v)"
        >
          <span class="label">{{ viewName(v, t) }}</span>
        </NuxtLink>
        <button
          v-if="!v.builtin"
          type="button"
          class="icon-btn views-row__more"
          data-testid="view-row-menu"
          aria-haspopup="menu"
          :aria-expanded="menu.view?.view_id === v.view_id"
          :aria-label="t('sidebar.row_menu.label', { name: v.name })"
          :title="t('sidebar.row_menu.label', { name: v.name })"
          :disabled="v.pending"
          @click="openMenu($event, v)"
        >
          <UiIcon name="more" :size="16" />
        </button>
      </li>
    </ul>
    <div v-if="!failed && views.loaded && !views.stored.length" class="views-fav__note views-empty" data-testid="views-empty">
      <p class="muted">{{ t('views.empty') }}</p>
      <button type="button" class="btn ghost" data-testid="views-empty-action" @click="search.openPanel('')">{{ t('views.empty_action') }}</button>
    </div>
    <p class="sr-only" role="status">{{ said }}</p>
    <LazyUiPointMenu
      v-if="menu.view"
      :open="true"
      :x="menu.x"
      :y="menu.y"
      :items="menuItems(menu.view)"
      :label="t('sidebar.row_menu.label', { name: menu.view.name })"
      block="msg-menu"
      testid="view-menu"
      @choose="onChoose"
      @close="menu.view = null"
      @escape="menu.from?.focus()"
    />
    <LazyViewSaveDialog v-if="dialog" :mode="dialog.mode" :view="dialog.view" @close="closeDialog" />
    <LazyUiConfirm
      v-if="doomed"
      :open="true"
      :title="t('views.delete_confirm', { name: doomed.name })"
      testid="view-delete"
      :confirm-label="t('views.delete')"
      :busy-label="t('views.delete')"
      :busy="busy"
      :error="deleteError"
      @update:open="doomed = null"
      @confirm="onDelete"
    >
      <p>{{ t('views.delete_body') }}</p>
    </LazyUiConfirm>
  </div>
</template>

<script setup lang="ts">
import type { PointMenuItem } from '~/components/UiPointMenu.vue'
import { useDragReorder } from '~/composables/useDragReorder'
import { useSearchStore } from '~/stores/search'
import { useViewsStore } from '~/stores/views'
import { stepView, viewName, viewRefusal } from '~/utils/saved-views'
import { productPath } from '~/utils/signed-out-redirect.mjs'
import type { SavedView } from '~/types/spool'

const { t } = useI18n({ useScope: 'global' })
const localePath = useLocalePath()
const route = useRoute()
const views = useViewsStore()
const search = useSearchStore()
const listEl = ref<HTMLElement | null>(null)

const failed = ref(false)
async function load() {
  failed.value = false
  try {
    await views.load()
  } catch {
    failed.value = !views.loaded
  }
}
onMounted(load)
/* a reconnect's own read may bring the list after a failed first one */
watch(() => views.loaded, (ok) => { if (ok) failed.value = false })

const isOpen = (v: SavedView) => productPath(route.path) === '/views/v/' + v.view_id

/* the order: a drag, the menu, or Alt + an arrow; each says where the row is now */
const refused = ref('')
const said = ref('')
function say(e: unknown): string {
  const r = viewRefusal(e)
  return t(r.key, r.params)
}
async function reorder(ids: string[], moved?: SavedView) {
  refused.value = ''
  try {
    await views.reorder(ids)
    if (moved) said.value = t('settings.rail_order.moved', { name: moved.name, n: views.list.findIndex((v) => v.view_id === moved.view_id) + 1 })
  } catch (e) {
    refused.value = say(e)
  }
}
const drag = useDragReorder<string>({
  order: () => views.stored.map((v) => v.view_id),
  items: () => [...(listEl.value?.querySelectorAll<HTMLElement>('[data-reorder-id]') || [])],
  onDrop: (ids) => { void reorder(ids) },
})
const rows = computed(() => {
  const order = drag.preview.value
  if (!order) return views.list
  return [...views.list.filter((v) => v.builtin), ...order.map((id) => views.stored.find((v) => v.view_id === id)).filter((v): v is SavedView => Boolean(v))]
})
/* no order holds a view the hub has not named yet */
const settled = computed(() => !views.list.some((v) => v.pending))
function onDown(e: PointerEvent, v: SavedView) {
  if (!v.builtin && e.pointerType !== 'touch' && settled.value) drag.down(e, v.view_id)
}
const rowEl = (id: string, sel: string) => listEl.value?.querySelector<HTMLElement>(`[data-view-id="${id}"] ${sel}`)
/* one step after another, each from the order the last one left: a second
   press before the hub answered is a second place, not the same one again */
let steps: Promise<unknown> = Promise.resolve()
function step(v: SavedView, delta: -1 | 1) {
  steps = steps.then(() => {
    const ids = settled.value ? stepView(views.stored, v.view_id, delta) : null
    return ids ? reorder(ids, v) : undefined
  })
}
/* a row that moves in the page drops its focus, whoever moved it (a key here,
   another tab's frame): the same row takes it back */
let held: HTMLElement | null = null
onBeforeUpdate(() => {
  const el = document.activeElement
  held = el instanceof HTMLElement && listEl.value?.contains(el) ? el : null
})
onUpdated(() => {
  if (held?.isConnected && document.activeElement === document.body) held.focus()
  held = null
})
function onRowKey(e: KeyboardEvent, v: SavedView) {
  if (v.builtin || !e.altKey || e.ctrlKey || e.metaKey || e.shiftKey || (e.key !== 'ArrowUp' && e.key !== 'ArrowDown')) return
  e.preventDefault()
  e.stopPropagation()
  step(v, e.key === 'ArrowUp' ? -1 : 1)
}

/* the ⋯ menu */
const menu = reactive<{ view: SavedView | null, x: number, y: number, from: HTMLElement | null }>({ view: null, x: 0, y: 0, from: null })
function openMenu(e: MouseEvent, v: SavedView) {
  menu.from = e.currentTarget as HTMLElement
  const r = menu.from.getBoundingClientRect()
  menu.x = r.left
  menu.y = r.bottom + 4
  menu.view = v
}
function menuItems(v: SavedView): PointMenuItem[] {
  return [
    { id: 'rename', icon: 'pencil', labelKey: 'views.rename' },
    { id: 'edit', icon: 'search', labelKey: 'views.edit' },
    { id: 'up', icon: 'chevron-up', labelKey: 'views.move_up', disabled: !stepView(views.stored, v.view_id, -1) },
    { id: 'down', icon: 'chevron-down', labelKey: 'views.move_down', disabled: !stepView(views.stored, v.view_id, 1) },
    { id: 'delete', icon: 'delete', labelKey: 'views.delete', danger: true },
  ]
}
const dialog = ref<{ mode: 'rename' | 'edit', view: SavedView } | null>(null)
const doomed = ref<SavedView | null>(null)
function onChoose(id: string) {
  const v = menu.view
  if (!v) return
  refused.value = ''
  menu.from?.focus() // where a dialog gives the focus back
  if (id === 'rename' || id === 'edit') dialog.value = { mode: id, view: v }
  else if (id === 'up' || id === 'down') step(v, id === 'up' ? -1 : 1)
  else if (id === 'delete') {
    deleteError.value = ''
    doomed.value = v
  }
}
function closeDialog() {
  dialog.value = null
}

const busy = ref(false)
const deleteError = ref('')
async function onDelete() {
  const v = doomed.value
  if (!v || busy.value) return
  const at = views.list.findIndex((x) => x.view_id === v.view_id)
  busy.value = true
  try {
    await views.remove(v.view_id)
    doomed.value = null
    said.value = t('views.deleted_status', { name: v.name })
    await nextTick()
    /* its button is gone: the row that took its place, else the tab */
    const next = views.list[Math.min(at, views.list.length - 1)]
    ;((next && rowEl(next.view_id, 'a')) || document.getElementById('views-tab-favorites'))?.focus()
  } catch (e) {
    deleteError.value = say(e)
  } finally {
    busy.value = false
  }
}
</script>

<style scoped>
.views-fav__list { list-style: none; margin: 0; padding: 0; }
.views-fav__note { margin: 0; padding: 8px 16px; }
.views-fav__note > p { margin: 0 0 8px; }
.views-fav__error { color: var(--color-danger); overflow-wrap: anywhere; }
.views-row { display: flex; align-items: center; gap: 2px; min-width: 0; }
.views-row > .nav-item { flex: 1 1 auto; min-width: 0; }
.views-row--dragging { background: var(--color-surface-hover); border-radius: var(--radius-sm); }
.views-row__more { flex: none; margin-inline-end: 6px; }
@media (max-width: 820px) {
  .views-row__more { width: var(--tap); height: var(--tap); }
}
</style>
