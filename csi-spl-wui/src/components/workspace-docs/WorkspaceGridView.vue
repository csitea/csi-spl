<!-- Spec 113 T006: the grid view, spreadsheet-like rows over the same items
     as the doc view (number, level, title, text, meta). The hub filters and sorts the
     whole document (its grid read, 413 above 20,000 items); a cell is edited
     in place as one text edit under the item's rev; the row menu runs the
     same structural ops as the doc view. A 412 sets the session stale.
     Level is the item's depth ("1.1" = 2, the hub's depth sort) and meta its
     own attrs as key: value lines (t1 504fe47d); level is read-only, meta is
     edited in place like a text cell (SPL-7512, -grid-meta.ts: one attrs
     edit, an emptied line drops its key); on a phone the meta column is
     hidden, level stays narrow. Rows alternate by their visible position in
     `rows` (SPL-7507), so a sort or a filter re-shades.
     SPL-7509 (owner HUM-10, csitea #laskut bad383ac, poll answer C): a filter
     row under the column names (SheetFilterField, as Monitoring's sheets): a
     contains text box for Number, Title, Text and Meta, a Level select; and a
     value select per Meta key status, category and tag, offered only while
     the document holds values for it (the hub's facets). The hub narrows
     (f.<col>, level, a.<key>); on a phone SheetPhoneBar's Filters sheet holds
     the same fields.
     SPL-7584 (owner HUM-10, csitea #laskut a221b6c4, msg 47b589aa): the Meta
     column sorts by one key, picked among the keys the rows hold; the hub
     reads the rows in document order and -grid-meta-sort.ts sorts them here
     (numbers as numbers, rows without the key last). The filters still narrow
     on the hub, and the shades follow the sorted rows. -->
<template>
  <div class="wsgrid" data-test="ws-grid-view">
    <div class="wsgrid__tools">
      <label class="wsgrid__filter">
        <span class="sr-only">{{ t('ws_doctree.filter') }}</span>
        <UiIcon name="search" :size="16" />
        <input
          v-model="filter"
          type="search"
          data-test="ws-grid-filter"
          :placeholder="t('ws_doctree.filter_placeholder')"
          :aria-label="t('ws_doctree.filter')"
        >
      </label>
      <label v-for="c in pickCols" v-show="!phone" :key="c.col" class="wsgrid__pick">
        <span>{{ c.label }}</span>
        <SheetFilterField :column="c" :value="picks[c.col] || ''" prefix="ws-grid-pick" @filter="setFilter" />
      </label>
      <button v-if="filtersOn && !phone" type="button" class="btn ghost" data-test="ws-grid-filter-clear" @click="clearFilters">{{ t('issues.filter_clear') }}</button>
      <span class="muted" data-test="ws-grid-total">{{ t('ws_doctree.grid_total', { n: rows.length }) }}</span>
    </div>
    <SheetPhoneBar
      v-if="phone"
      :columns="phoneCols"
      :sort-cols="[...COLS]"
      :sort="{ col: sort, dir: desc ? 'desc' : 'asc' }"
      :filters="{ ...cols, ...picks }"
      prefix="ws-grid"
      :sort-words="sortWords"
      :filters-on="filtersOn"
      @sort="(c: string) => sortBy(c as Col)"
      @filter="setFilter"
      @clear="clearFilters"
    />
    <p v-if="state === 'loading'" class="wsgrid__note muted">{{ t('ws_doctree.loading') }}</p>
    <p v-else-if="state === 'failed'" class="wsgrid__note" role="alert">{{ t('ws_doctree.load_failed') }}</p>
    <div v-else class="wsgrid__scroll">
      <table class="wsgrid__table">
        <thead>
          <tr>
            <th v-for="c in COLS" :key="c" scope="col" :aria-sort="sort === c ? (desc ? 'descending' : 'ascending') : 'none'">
              <button type="button" class="wsgrid__sort" :data-test="'ws-grid-sort-' + c" :aria-label="t('ws_doctree.sort_by', { col: t('ws_doctree.col_' + c) })" @click="sortBy(c)">
                <span>{{ t('ws_doctree.col_' + c) }}</span>
                <UiIcon v-if="sort === c" :name="desc ? 'chevron-down' : 'chevron-up'" :size="14" />
              </button>
            </th>
            <th scope="col" class="wsgrid__metacol" data-test="ws-grid-col-meta" :aria-sort="sort === 'meta' ? (desc ? 'descending' : 'ascending') : 'none'">
              <span class="wsgrid__metasort">
                <button type="button" class="wsgrid__sort" data-test="ws-grid-sort-meta" :disabled="!metaKey" :aria-label="t('ws_doctree.sort_by', { col: t('ws_doctree.col_meta') })" @click="sortBy('meta')">
                  <span>{{ t('ws_doctree.col_meta') }}</span>
                  <UiIcon v-if="sort === 'meta'" :name="desc ? 'chevron-down' : 'chevron-up'" :size="14" />
                </button>
                <select v-model="metaKey" class="wsgrid__metakey" data-test="ws-grid-sort-meta-key" :aria-label="t('ws_doctree.sort_by', { col: t('ws_doctree.col_meta') })" @change="pickMetaKey">
                  <option value="">—</option>
                  <option v-for="k in keyChoices" :key="k" :value="k">{{ k }}</option>
                </select>
              </span>
            </th>
            <th scope="col"><span class="sr-only">{{ t('ws_doctree.actions') }}</span></th>
          </tr>
          <tr v-if="!phone" class="wsgrid__frow" data-test="ws-grid-filters">
            <th v-for="c in colFilters" :key="'f-' + c.col" :class="c.cls">
              <SheetFilterField :column="c" :value="cols[c.col] ?? picks[c.col] ?? ''" prefix="ws-grid" @filter="setFilter" />
            </th>
            <th />
          </tr>
        </thead>
        <tbody>
          <tr
            v-for="(it, i) in rows"
            :key="it.id"
            class="wsgrid__row"
            :class="{ 'wsgrid__row--alt': i % 2 === 1 }"
            data-test="ws-grid-row"
            :data-id="it.id"
            :data-outline="it.outline"
            @contextmenu.prevent="openMenu(it, $event.clientX, $event.clientY)"
          >
            <td class="wsgrid__num" data-test="ws-grid-num">{{ it.outline }}</td>
            <td class="wsgrid__num" data-test="ws-grid-level">{{ it.depth }}</td>
            <td v-for="f in FIELDS" :key="f" class="wsgrid__cell" :class="'wsgrid__cell--' + f">
              <textarea
                v-if="cell && cell.id === it.id && cell.field === f"
                ref="cellInput"
                v-model="draft"
                class="wsgrid__input"
                :rows="f === 'body' ? 3 : 1"
                :data-test="'ws-grid-input-' + f"
                :aria-label="t('ws_doctree.col_' + f)"
                @keydown.enter.exact.prevent="commit(it)"
                @keydown.esc.prevent="cell = null"
                @blur="commit(it)"
              />
              <button
                v-else
                type="button"
                class="wsgrid__text"
                :data-test="'ws-grid-' + f"
                :title="t('ws_doctree.edit_cell')"
                @click="startEdit(it, f)"
              >{{ it[f] || (f === 'title' ? t('ws_doctree.untitled') : '') }}</button>
            </td>
            <td class="wsgrid__metacol">
              <textarea
                v-if="cell && cell.id === it.id && cell.field === 'meta'"
                ref="cellInput"
                v-model="draft"
                class="wsgrid__input"
                rows="3"
                data-test="ws-grid-input-meta"
                :aria-label="t('ws_doctree.col_meta')"
                @keydown.enter.exact.prevent="commit(it)"
                @keydown.esc.prevent="cell = null"
                @blur="commit(it)"
              />
              <button
                v-else
                type="button"
                class="wsgrid__text wsgrid__meta"
                data-test="ws-grid-meta"
                :title="metaText(it.attrs) || t('ws_doctree.edit_cell')"
                @click="startEdit(it, 'meta')"
              >{{ metaText(it.attrs) }}</button>
            </td>
            <td class="wsgrid__act">
              <button
                type="button"
                class="icon-btn"
                data-test="ws-grid-menu-btn"
                :aria-label="t('ws_doctree.actions')"
                aria-haspopup="menu"
                @click="openMenuAt(it, $event)"
              >
                <UiIcon name="more" :size="16" />
              </button>
            </td>
          </tr>
        </tbody>
      </table>
      <p v-if="!rows.length && filtersOn" class="wsgrid__note muted" data-test="ws-grid-none">{{ t('ws_doctree.grid_none') }}</p>
      <div v-else-if="!rows.length" class="wsgrid__note">
        <button type="button" class="btn" data-test="ws-grid-add-first" :disabled="busy" @click="addFirst">
          <UiIcon name="plus" :size="16" /><span>{{ t('ws_doctree.add_first') }}</span>
        </button>
      </div>
    </div>
    <UiPointMenu
      :open="Boolean(menu)"
      :x="menu?.x ?? 0"
      :y="menu?.y ?? 0"
      :items="menuItems"
      :label="t('ws_doctree.actions')"
      block="wsgrid-menu"
      testid="ws-grid-menu"
      data-test="ws-grid-menu"
      wide
      @close="menu = null"
      @escape="menu = null"
      @choose="choose"
    />
    <UiConfirm
      :open="Boolean(doomed)"
      :title="t('ws_doctree.delete_title')"
      testid="ws-grid-delete"
      :confirm-label="t('ws_doctree.delete_confirm')"
      :busy-label="t('ws_doctree.deleting')"
      :busy="busy"
      @update:open="(v: boolean) => { if (!v) doomed = null }"
      @confirm="confirmDelete"
    >
      <p>{{ t('ws_doctree.delete_body', { title: doomed?.title || t('ws_doctree.untitled') }) }}</p>
    </UiConfirm>
  </div>
</template>

<script setup lang="ts">
import { computed, nextTick, onBeforeUnmount, onMounted, ref, watch } from 'vue'
import UiPointMenu from '~/components/UiPointMenu.vue'
import UiConfirm from '~/components/UiConfirm.vue'
import SheetFilterField, { type SheetHeadColumn } from '~/components/SheetFilterField.vue'
import SheetPhoneBar from '~/components/SheetPhoneBar.vue'
import { usePhone } from '~/composables/useTouchUi'
import {
  docMenuItems, editDocAttrs, editDocItem, removeDocItem, runDocOp, moveTarget,
  type DocItem, type DocMenuId, type DocSession, type DocShape,
} from './-doctree-api'
import { metaEdits, metaText } from './-grid-meta'
import { metaKeys, sortByMeta } from './-grid-meta-sort'

const COLS = ['outline', 'level', 'title', 'body'] as const
const FIELDS = ['title', 'body'] as const
type Col = typeof COLS[number]
type Field = typeof FIELDS[number]
/* the contains filters (f.<col>) and the value pickers (level, a.<key>); facets asks the hub which values each picker may offer */
const TEXT_COLS = ['outline', 'title', 'body', 'meta'] as const
const PICK_KEYS = ['status', 'category', 'tag'] as const
const FACETS = ['level', ...PICK_KEYS]

const props = defineProps<{ session: DocSession, filter?: string }>()
const emit = defineEmits<{ print: [item: DocItem] }>()
const { t } = useI18n({ useScope: 'global' })

const rows = ref<DocItem[]>([])
/* the whole document in outline order: what a structural op is planned on
   (a filtered or sorted grid does not show every sibling) */
const whole = ref<DocItem[]>([])
const state = ref<'loading' | 'ready' | 'failed'>('loading')
/* Qto's "open as list": the doc view opens the grid on one branch's number */
const filter = ref(props.filter ?? '')
/* 'meta' = by the Meta key metaKey, sorted here (SPL-7584) */
type SortCol = Col | 'meta'
const sort = ref<SortCol>('outline')
const metaKey = ref('')
const desc = ref(false)
const busy = ref(false)
/* a cell edited in place: a text field, or the meta lines (SPL-7512) */
type CellField = Field | 'meta'
const cell = ref<{ id: string, field: CellField } | null>(null)
const draft = ref('')
const cellInput = ref<HTMLTextAreaElement[] | HTMLTextAreaElement | null>(null)
const menu = ref<{ x: number, y: number, item: DocItem, shape: DocShape } | null>(null)
const doomed = ref<DocItem | null>(null)
const phone = usePhone()
const cols = ref<Record<string, string>>(Object.fromEntries(TEXT_COLS.map((c) => [c, ''])))
const picks = ref<Record<string, string>>(Object.fromEntries(FACETS.map((k) => [k, ''])))
const facets = ref<Record<string, string[]>>({})
let seq = 0
let filterTimer: ReturnType<typeof setTimeout> | undefined

const filtersOn = computed(() => [filter.value, ...Object.values(cols.value), ...Object.values(picks.value)].some((v) => v.trim()))
const plain = () => !filtersOn.value && sort.value === 'outline' && !desc.value

/* the Meta keys to sort by: those the rows hold, and the one picked */
const keyChoices = computed(() => {
  const keys = metaKeys(rows.value)
  return metaKey.value && !keys.includes(metaKey.value) ? [...keys, metaKey.value].sort((a, b) => a.localeCompare(b)) : keys
})
const choices = (k: string) => (facets.value[k] ?? []).map((v) => ({ value: v, label: v }))
/* the filter row, one cell per column in the table's order */
const colFilters = computed<SheetHeadColumn[]>(() => [
  { col: 'outline', label: t('ws_doctree.col_outline'), kind: 'text' },
  { col: 'level', label: t('ws_doctree.col_level'), kind: 'choice', choices: choices('level') },
  { col: 'title', label: t('ws_doctree.col_title'), kind: 'text' },
  { col: 'body', label: t('ws_doctree.col_body'), kind: 'text' },
  { col: 'meta', label: t('ws_doctree.col_meta'), kind: 'text', cls: 'wsgrid__metacol' },
])
/* a Meta key's picker shows while the document holds a value for it, or while it is set */
const pickCols = computed<SheetHeadColumn[]>(() => PICK_KEYS
  .filter((k) => choices(k).length || picks.value[k])
  .map((k) => ({ col: k, label: k, kind: 'choice', choices: choices(k) })))
const phoneCols = computed(() => [...colFilters.value.map(({ cls: _, ...c }) => c), ...pickCols.value])
const sortWords = computed(() => t('issues_mobile.sort_now', {
  col: t('ws_doctree.col_' + sort.value),
  dir: t(`issues_mobile.dir_${sort.value === 'outline' || sort.value === 'level' ? 'num' : 'text'}_${desc.value ? 'desc' : 'asc'}`),
}))

function setFilter(col: string, v: string) {
  if (col in cols.value) cols.value[col] = v
  else {
    picks.value[col] = v
    void load()
  }
}
function clearFilters() {
  filter.value = ''
  for (const k of Object.keys(cols.value)) cols.value[k] = ''
  for (const k of Object.keys(picks.value)) picks.value[k] = ''
  void load()
}

async function load(): Promise<boolean> {
  const s = props.session
  const mine = ++seq
  const f = { cols: cols.value, picks: picks.value, facets: FACETS }
  const byMeta = sort.value === 'meta'
  const col = byMeta ? 'outline' : sort.value === 'level' ? 'depth' : sort.value
  const r = await s.run(() => s.client.grid(s.doc, filter.value, col, !byMeta && desc.value, f))
  if (mine !== seq) return true
  if (!r) return false
  rows.value = byMeta ? sortByMeta(r.items, metaKey.value, desc.value) : r.items
  if (r.facets) facets.value = r.facets
  if (plain()) whole.value = r.items
  s.rev.value = r.rev
  return true
}

async function shapeOf(it: DocItem): Promise<DocShape | null> {
  if (!plain()) {
    const s = props.session
    const r = await s.run(() => s.client.grid(s.doc, '', 'outline', false))
    if (!r) return null
    whole.value = r.items
    s.rev.value = r.rev
  }
  const sib = whole.value.filter((x) => x.parent === it.parent)
  const i = sib.findIndex((x) => x.id === it.id)
  return { prev: i > 0 ? sib[i - 1] : undefined, parent: whole.value.find((x) => x.id === it.parent), count: sib.length }
}

function sortBy(c: SortCol) {
  if (sort.value === c) desc.value = !desc.value
  else {
    sort.value = c
    desc.value = false
  }
  void load()
}

/* a key picked sorts by it, ascending; the empty choice goes back to document order */
function pickMetaKey() {
  sort.value = metaKey.value ? 'meta' : 'outline'
  desc.value = false
  void load()
}

watch([filter, cols], () => {
  clearTimeout(filterTimer)
  filterTimer = setTimeout(() => void load(), 250)
}, { deep: true })

const menuItems = computed(() => {
  const m = menu.value
  if (!m) return []
  const can = (k: 'indent' | 'outdent' | 'up' | 'down') => Boolean(moveTarget(k, m.item, m.shape.prev, m.shape.parent, m.shape.count))
  return docMenuItems({ indent: can('indent'), outdent: can('outdent'), up: can('up'), down: can('down') })
})

async function openMenu(item: DocItem, x: number, y: number) {
  const shape = await shapeOf(item)
  if (shape) menu.value = { x, y, item, shape }
}
function openMenuAt(item: DocItem, e: MouseEvent) {
  const r = (e.currentTarget as HTMLElement).getBoundingClientRect()
  void openMenu(item, r.left, r.bottom)
}

async function choose(id: string) {
  const m = menu.value
  menu.value = null
  if (!m) return
  const op = id as DocMenuId
  if (op === 'print') return emit('print', m.item)
  if (op === 'delete') {
    doomed.value = m.item
    return
  }
  busy.value = true
  try {
    const r = await runDocOp(props.session, op, m.item, m.shape, t('ws_doctree.untitled'))
    if (!r) return
    await load()
    const made = r.item ? rows.value.find((x) => x.id === r.item) : undefined
    if (made) startEdit(made, 'title')
  } finally {
    busy.value = false
  }
}

async function addFirst() {
  const s = props.session
  busy.value = true
  try {
    const r = await s.run(() => s.client.add(s.doc, s.rev.value, '', 'child', t('ws_doctree.untitled')))
    if (!r) return
    s.rev.value = r.rev
    await load()
    const made = rows.value.find((x) => x.id === r.item)
    if (made) startEdit(made, 'title')
  } finally {
    busy.value = false
  }
}

async function confirmDelete() {
  const it = doomed.value
  if (!it) return
  busy.value = true
  try {
    if (await removeDocItem(props.session, it)) await load()
  } finally {
    busy.value = false
    doomed.value = null
  }
}

function startEdit(it: DocItem, field: CellField) {
  cell.value = { id: it.id, field }
  draft.value = field === 'meta' ? metaText(it.attrs) : it[field]
  void nextTick(() => {
    const el = Array.isArray(cellInput.value) ? cellInput.value[0] : cellInput.value
    el?.focus()
    el?.select()
  })
}

async function commit(it: DocItem) {
  const c = cell.value
  if (!c || c.id !== it.id) return
  /* the meta edit is worked out while the editor is still open: if it
     cannot be, the editor stays with the typed text and the error shows,
     so the edit is never dropped unseen (SPL-7512 R7 W1) */
  if (c.field === 'meta') {
    let set: Record<string, string>
    try {
      set = metaEdits(it.attrs, draft.value)
    } catch {
      props.session.error.value = 'ws_doctree.err_failed'
      return
    }
    cell.value = null
    await editDocAttrs(props.session, it, set)
    return
  }
  cell.value = null
  await editDocItem(props.session, it, c.field, c.field === 'title' ? draft.value.trim() : draft.value)
}

onMounted(async () => {
  state.value = (await load()) ? 'ready' : 'failed'
})
onBeforeUnmount(() => clearTimeout(filterTimer))
</script>

<style scoped>
.wsgrid { display: grid; gap: 8px; padding: 8px 0; min-width: 0; }
.wsgrid__tools { display: flex; align-items: center; gap: 12px; padding: 0 12px; flex-wrap: wrap; }
.wsgrid__filter {
  display: flex;
  align-items: center;
  gap: 6px;
  padding: 4px 8px;
  border: 1px solid var(--color-border);
  border-radius: var(--radius-sm);
  flex: 1 1 14rem;
  max-width: 24rem;
}
.wsgrid__filter input { flex: 1; min-width: 0; border: 0; background: none; color: var(--color-fg); font: inherit; outline: none; }
.wsgrid__pick { display: inline-flex; align-items: center; gap: 6px; font-size: 0.8125rem; color: var(--color-muted); }
.wsgrid__pick :deep(.sheet-filter) { width: auto; min-width: 7rem; }
.wsgrid__frow th { padding: 2px 4px 6px; font-weight: 400; }
.wsgrid__note { padding: 12px 16px; }
.wsgrid__scroll { overflow-x: auto; }
.wsgrid__table { width: 100%; border-collapse: collapse; table-layout: fixed; }
.wsgrid__table th, .wsgrid__table td { border-bottom: 1px solid var(--color-border); text-align: start; vertical-align: top; padding: 2px 4px; }
.wsgrid__table th:nth-child(1) { width: 5.5rem; }
.wsgrid__table th:nth-child(2) { width: 4.5rem; }
.wsgrid__table th:nth-child(3) { width: 26%; }
.wsgrid__table th:nth-child(5) { width: 18%; }
.wsgrid__table th:nth-child(6) { width: 2.75rem; }
@media (max-width: 640px) {
  .wsgrid__metacol { display: none; }
  .wsgrid__table th:nth-child(1) { width: 4rem; }
  .wsgrid__table th:nth-child(2) { width: 3.25rem; }
}
.wsgrid__head { display: inline-block; padding: 6px 4px; font-weight: 600; }
.wsgrid__metasort { display: inline-flex; align-items: center; gap: 4px; max-width: 100%; }
.wsgrid__metakey { min-width: 0; max-width: 9rem; font: inherit; font-size: 0.8125rem; }
.wsgrid__sort:disabled { cursor: default; }
.wsgrid__sort { display: inline-flex; align-items: center; gap: 4px; background: none; border: 0; padding: 6px 4px; font: inherit; font-weight: 600; color: var(--color-fg); cursor: pointer; }
.wsgrid__num { color: var(--color-muted); font-variant-numeric: tabular-nums; padding-top: 8px !important; }
.wsgrid__text {
  display: block;
  width: 100%;
  min-height: 32px;
  text-align: start;
  background: none;
  border: 0;
  padding: 6px 4px;
  font: inherit;
  color: var(--color-fg);
  cursor: text;
  white-space: pre-wrap;
  overflow-wrap: anywhere;
  border-radius: var(--radius-sm);
}
.wsgrid__text:hover { background: var(--color-selected); }
/* the meta cell is a .wsgrid__text button (SPL-7512): muted, clamped lines */
.wsgrid__text.wsgrid__meta {
  padding: 6px 4px;
  color: var(--color-muted);
  font-size: 0.875rem;
  white-space: pre-line;
  overflow-wrap: anywhere;
  display: -webkit-box;
  -webkit-box-orient: vertical;
  -webkit-line-clamp: 4;
  line-clamp: 4;
  overflow: hidden;
}
.wsgrid__input {
  width: 100%;
  box-sizing: border-box;
  font: inherit;
  padding: 5px 3px;
  border: 1px solid var(--color-accent);
  border-radius: var(--radius-sm);
  background: var(--color-bg);
  color: var(--color-fg);
  resize: vertical;
}
.wsgrid__act { text-align: end; }
/* SPL-7507: zebra rows by visible position (the v-for index), never by item:
   the hub's sorted or filtered `rows` re-shade from the first row shown.
   --color-row-alt is a translucent veil per theme family, so hover
   (--color-selected) and the edit box (--color-bg) still read over it. */
.wsgrid__row--alt { background: var(--color-row-alt); }
</style>
