<!-- A VS Code-like file tree (owner HUM-10, t1 efde25bb: "qto files file
     system visual studio code like"). Presentational only: the caller owns
     the data and passes the visible rows in order; this draws them, keeps a
     roving focus and answers the keys a tree has (WAI-ARIA tree pattern):
     Up / Down move, Right opens a closed node or steps into it, Left closes
     an open node or steps to its parent, Home / End jump, Enter and Space
     select. A click on the chevron toggles, a click on the row selects.
     A row with `menu` set asks for its menu (`menu` event, at a point):
     right-click, a touch long press, or Shift+F10 / the context-menu key
     on the focused row; the caller draws the menu. Other rows keep the
     browser's own.
     A row with `drag` set re-orders (SPL-1873, owner t1 1a9a14b6 msg
     32d5ea87: "drag and drop aka re-order of files within folders"): a mouse
     drags it, a finger long-presses (the menu opens) and then drags it. A
     line marks the gap it lands in; over a row with `into` set, its middle
     marks the row itself (a folder: in it). The caller's `canDrop` says
     which places it takes; the drop emits `move` (row, target row, before /
     after / into). Escape cancels. Alt+Up / Alt+Down move the focused row
     before its previous or after its next sibling.
     Built so the Docs explorer (DocsWorkspaceTree) can share it when the
     two doc sources merge (owner: "later on"). -->
<template>
  <ul role="tree" class="ftree" :class="{ 'ftree--dragging': Boolean(dragKey) }" :aria-label="label" data-test="file-tree" @keydown="onKey" @wheel.passive="stopSettle" @pointerdown="stopSettle">
    <li
      v-for="(row, i) in rows"
      :key="row.key"
      :ref="(el) => setEl(row.key, el)"
      role="treeitem"
      class="ftree__row"
      :class="{ 'ftree__row--active': row.active, 'ftree__row--drag': row.key === dragKey, [`ftree__row--drop-${dropAt?.where}`]: dropAt?.key === row.key }"
      :style="{ '--depth': row.depth }"
      :aria-level="row.depth + 1"
      :aria-expanded="row.expandable ? (row.open ? 'true' : 'false') : undefined"
      :aria-selected="row.active ? 'true' : 'false'"
      :tabindex="row.key === focusKey ? 0 : -1"
      :title="row.title || row.name"
      data-test="file-tree-row"
      :data-key="row.key"
      :data-kind="row.kind"
      :data-drop="dropAt?.key === row.key ? dropAt.where : undefined"
      @focus="focusKey = row.key"
      @click="onRowClick(i)"
      @contextmenu="onContext(i, $event)"
      @pointerdown="(row.menu || row.drag) && press(i, $event)"
      @pointermove="gesture.move($event)"
      @pointerup="gesture.up($event)"
      @pointercancel="gesture.cancel()"
      @touchmove="onTouchMove"
    >
      <span
        class="ftree__chev"
        :data-test="row.expandable ? 'file-tree-toggle' : undefined"
        aria-hidden="true"
        @click.stop="row.expandable ? toggleAt(i) : select(i)"
      >
        <UiIcon v-if="row.expandable" :name="row.open ? 'chevron-down' : 'chevron-right'" :size="14" />
      </span>
      <UiIcon :name="row.icon" :size="16" class="ftree__icon" />
      <span class="ftree__name">{{ row.name }}</span>
      <span v-if="row.badge" class="ftree__badge" data-test="file-tree-badge"><UiIcon :name="row.badge.icon" :size="14" /><span class="sr-only">{{ row.badge.label }}</span></span>
    </li>
  </ul>
</template>

<script setup lang="ts">
import { computed, nextTick, onBeforeUnmount, ref, watch, type ComponentPublicInstance } from 'vue'
import type { UiIconName } from '~/utils/uiIcons'
import { siblingAt } from '~/utils/tree-drag'
import { scrollRowIntoPane } from '~/utils/pane-scroll.mjs'
import { useFileTreeDrag } from '~/composables/useFileTreeDrag'

export type FileTreeRow = {
  key: string
  depth: number
  name: string
  icon: UiIconName
  kind: string
  expandable: boolean
  open?: boolean
  active?: boolean
  title?: string
  /** the row has a menu: right-click, long press and Shift+F10 emit `menu` */
  menu?: boolean
  /** the row re-orders: drag, or Alt+Up / Alt+Down */
  drag?: boolean
  /** a dragged row may drop into this one (a folder) */
  into?: boolean
  /** a sign after the name (SPL-9823: a locked document), its text for screen readers */
  badge?: { icon: UiIconName, label: string }
}

export type FileTreeDrop = 'before' | 'after' | 'into'

const props = defineProps<{ rows: FileTreeRow[], label: string, canDrop?: (key: string, target: string, where: FileTreeDrop) => boolean }>()
const emit = defineEmits<{ toggle: [key: string], select: [key: string], menu: [key: string, x: number, y: number], move: [key: string, target: string, where: FileTreeDrop], lift: [key: string] }>()

/* the one row in the tab order: the active row, else the first */
const focusKey = ref('')
/* a row moved by the keys: re-ordering the list moves its element, which
   drops the focus, so it is focused again while the new order lands */
let refocus = ''
let refocusTimer: ReturnType<typeof setTimeout> | undefined
watch(() => props.rows, (rows) => {
  const j = refocus ? rows.findIndex((r) => r.key === refocus) : -1
  if (j >= 0) focusAt(j)
  if (rows.some((r) => r.key === focusKey.value)) return
  focusKey.value = (rows.find((r) => r.active) || rows[0])?.key || ''
}, { immediate: true })

const els = new Map<string, HTMLElement>()
function setEl(key: string, el: Element | ComponentPublicInstance | null) {
  if (el instanceof HTMLElement) els.set(key, el)
  else els.delete(key)
}

function scrollParent(el: HTMLElement): HTMLElement | null {
  for (let p = el.parentElement; p; p = p.parentElement) {
    if (/(auto|scroll)/.test(getComputedStyle(p).overflowY) && p.scrollHeight > p.clientHeight) return p
  }
  return null
}

let settlingKey = ''
let settleTimer: ReturnType<typeof setTimeout> | undefined
function stopSettle() {
  settlingKey = ''
  clearTimeout(settleTimer)
}
function scrollActiveIntoView(key: string) {
  const el = key ? els.get(key) : undefined
  const sp = el ? scrollParent(el) : null
  if (el && sp) scrollRowIntoPane(sp, el)
}
const activeRowKey = computed(() => props.rows.find((r) => r.active)?.key || '')
watch(activeRowKey, (key) => {
  stopSettle()
  if (!key) return
  settlingKey = key
  settleTimer = setTimeout(stopSettle, 2000)
  scrollActiveIntoView(key)
}, { immediate: true, flush: 'post' })
watch(() => props.rows, () => {
  if (settlingKey && settlingKey === activeRowKey.value) scrollActiveIntoView(settlingKey)
}, { flush: 'post' })

function focusAt(i: number) {
  const row = props.rows[Math.max(0, Math.min(i, props.rows.length - 1))]
  if (!row) return
  focusKey.value = row.key
  void nextTick(() => els.get(row.key)?.focus())
}

function select(i: number) {
  const row = props.rows[i]
  if (!row) return
  focusKey.value = row.key
  emit('select', row.key)
}

function openMenu(i: number, x: number, y: number) {
  const row = props.rows[i]
  if (!row?.menu) return
  focusKey.value = row.key
  els.get(row.key)?.focus({ preventScroll: true })
  emit('menu', row.key, x, y)
}

function onContext(i: number, e: MouseEvent) {
  if (!props.rows[i]?.menu) return
  e.preventDefault()
  openMenu(i, e.clientX, e.clientY)
}

/* the SPL-1873 long-press menu and drag re-order */
const { dragKey, dropAt, gesture, press, onTouchMove, onRowClick, dispose } = useFileTreeDrag({
  rows: () => props.rows,
  canDrop: () => props.canDrop,
  els,
  focusKey,
  openMenu,
  select,
  emit,
})
onBeforeUnmount(() => {
  dispose()
  clearTimeout(refocusTimer)
  stopSettle()
})

/** Alt+Up / Alt+Down: before the previous sibling, after the next one */
function nudge(i: number, dir: -1 | 1) {
  const row = props.rows[i]
  const j = siblingAt(props.rows, i, dir)
  if (!row?.drag || j < 0) return
  const where = dir < 0 ? 'before' : 'after'
  if (props.canDrop && !props.canDrop(row.key, props.rows[j].key, where)) return
  refocus = row.key
  clearTimeout(refocusTimer)
  refocusTimer = setTimeout(() => { refocus = '' }, 2000)
  emit('move', row.key, props.rows[j].key, where)
}

/** the keyboard's menu: just under the focused row */
function menuFromKey(i: number) {
  const r = els.get(props.rows[i]?.key ?? '')?.getBoundingClientRect()
  if (r) openMenu(i, r.left + 16, r.bottom)
}

function toggleAt(i: number) {
  stopSettle()
  const row = props.rows[i]
  if (!row) return
  focusKey.value = row.key
  emit('toggle', row.key)
}

/** the row's parent: the nearest row above it one level up */
function parentOf(i: number): number {
  const d = props.rows[i]?.depth ?? 0
  for (let j = i - 1; j >= 0; j--) if (props.rows[j].depth < d) return j
  return -1
}

function onKey(e: KeyboardEvent) {
  const i = props.rows.findIndex((r) => r.key === focusKey.value)
  if (i < 0) return
  const row = props.rows[i]
  let done = true
  if (e.altKey && (e.key === 'ArrowUp' || e.key === 'ArrowDown')) {
    e.preventDefault()
    return nudge(i, e.key === 'ArrowUp' ? -1 : 1)
  }
  switch (e.key) {
    case 'ArrowDown': focusAt(i + 1); break
    case 'ArrowUp': focusAt(i - 1); break
    case 'Home': focusAt(0); break
    case 'End': focusAt(props.rows.length - 1); break
    case 'ArrowRight':
      if (row.expandable && !row.open) toggleAt(i)
      else if (row.expandable && (props.rows[i + 1]?.depth ?? -1) > row.depth) focusAt(i + 1)
      break
    case 'ArrowLeft':
      if (row.expandable && row.open) toggleAt(i)
      else if (parentOf(i) >= 0) focusAt(parentOf(i))
      break
    case 'Enter':
    case ' ':
      select(i)
      break
    case 'ContextMenu':
      done = Boolean(row.menu)
      menuFromKey(i)
      break
    case 'F10':
      done = e.shiftKey && Boolean(row.menu)
      if (done) menuFromKey(i)
      break
    default: done = false
  }
  if (done) e.preventDefault()
}
</script>

<style scoped>
.ftree { list-style: none; margin: 0; padding: 0; text-align: start; }
.ftree__row {
  display: flex;
  align-items: center;
  gap: 4px;
  min-height: 28px;
  padding: 2px 8px;
  padding-inline-start: calc(4px + var(--depth, 0) * 14px);
  border-radius: var(--radius-sm, 8px);
  color: var(--color-fg);
  cursor: pointer;
  user-select: none;
}
.ftree__row:hover { background: var(--color-bg-2); }
.ftree__row--active { background: var(--color-selected); font-weight: 600; }
.ftree--dragging, .ftree--dragging .ftree__row { cursor: grabbing; }
.ftree__row--drag { opacity: 0.45; }
.ftree__row--drop-before { box-shadow: inset 0 2px 0 var(--color-accent); }
.ftree__row--drop-after { box-shadow: inset 0 -2px 0 var(--color-accent); }
.ftree__row--drop-into { background: var(--color-selected); box-shadow: inset 0 0 0 1px var(--color-accent); }
.ftree__chev { flex: none; display: inline-flex; align-items: center; justify-content: center; width: 18px; height: 18px; }
.ftree__icon { flex: none; color: var(--color-muted); }
.ftree__name { min-width: 0; overflow: hidden; text-overflow: ellipsis; white-space: nowrap; }
.ftree__badge { flex: 0 0 auto; display: inline-flex; margin-inline-start: 4px; color: var(--color-muted); }
:global([dir="rtl"]) .ftree__chev [data-icon="chevron-right"] { transform: scaleX(-1); }
@media (max-width: 820px) {
  .ftree__row { min-height: 44px; }
  .ftree__chev { width: 32px; height: 44px; }
}
</style>
