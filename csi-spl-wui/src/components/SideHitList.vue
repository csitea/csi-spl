<!-- CLE-77884 (Flow + Search rework, topic 635f8072): the compact list of the
     LEFT panel - Search results (lane C) and Flow entries (lane B). Purely
     presentational: the caller owns the items and which one is active, so
     the list and its selection survive the route change an open causes.
     One listbox (ArrowUp/Down wrap, Home/End, Enter opens), each entry one
     scannable block: where-badge, who, where, when, a short snippet with the
     match marked. Item shape: utils/side-hit-list.mjs. Load it lazily - it is
     not part of the first paint (027 budget). Hooks the lane D acceptance
     suite drives: data-testid left-list / left-entry, data-mode, data-msg-id. -->
<template>
  <div
    ref="listEl"
    class="side-hits"
    role="listbox"
    tabindex="0"
    data-testid="left-list"
    :data-test="listTest || undefined"
    :data-mode="mode"
    :aria-label="label"
    :aria-activedescendant="activeIndex >= 0 ? rowId(activeIndex) : undefined"
    @keydown="onKey"
    @focus="onFocus"
  >
    <section v-for="(run, ri) in runs" :key="run.group + ':' + ri" class="side-hits__group" :data-group="run.group || undefined">
      <h3 v-if="run.group" class="side-hits__title">{{ run.group }}</h3>
      <div
        v-for="{ item, index } in run.items"
        :id="rowId(index)"
        :key="item.key"
        role="option"
        class="side-hit"
        :class="{ active: item.key === activeKey, unread: item.unread, 'side-hit--ai': item.ai }"
        :aria-selected="item.key === activeKey ? 'true' : 'false'"
        data-testid="left-entry"
        :data-test="rowTest || undefined"
        :data-key="item.key"
        :data-type="item.type || undefined"
        :data-ai="item.ai ? 'true' : undefined"
        :data-ts="item.ts || undefined"
        :data-msg-id="item.msgId || item.key"
        :title="item.title || undefined"
        @click="onClick($event, item)"
        @dblclick="mode === 'search' && commit(item.key)"
        @contextmenu="emit('menu', item.key, $event)"
        @pointerdown="emit('press', item.key, $event)"
      >
        <div class="side-hit__head">
          <UiIcon v-if="item.icon" class="side-hit__icon" :name="item.icon" :size="14" :data-icon="item.icon" />
          <span v-else-if="item.badge" class="side-hit__badge" aria-hidden="true">{{ item.badge }}</span>
          <HumanName v-if="item.who && item.who.id" class="side-hit__who" :id="item.who.id" :box="item.who.box || ''" />
          <span v-if="item.where" class="side-hit__where muted">{{ item.where }}</span>
          <LazyTopicBoxPinsBadge v-if="item.pinned" :task-id="item.pinned.task" :channel="item.pinned.channel" />
          <span v-if="item.when" class="side-hit__when muted">{{ item.when }}</span>
          <span v-if="item.unread" class="side-hit__dot unread-dot" data-testid="left-entry-unread" aria-hidden="true" />
          <!-- SPL-6675: the chosen search hit's Open - the hit opened for real, the search closed -->
          <button
            v-if="mode === 'search' && item.key === activeKey"
            type="button"
            class="btn ghost side-hit__open"
            tabindex="-1"
            data-testid="search-hit-open"
            @click.stop="commit(item.key)"
          >{{ $t('feed.msg_menu.open') }}</button>
          <!-- SPL-6937 (owner HUM-10, form 527e1073: "a visible menu button on
               each Flow line on a phone, same menu"): the row's menu, the one a
               long press or a right-click opens (the caller's `menu`); the
               message card's menu label, so no new text -->
          <button
            v-if="rowMenu"
            type="button"
            class="icon-btn side-hit__menu"
            tabindex="-1"
            data-testid="left-entry-menu"
            :aria-label="$t('feed.msg_menu.label')"
            :title="$t('feed.msg_menu.label')"
            @pointerdown.stop
            @contextmenu.stop.prevent="emit('menu', item.key, $event)"
            @click.stop="emit('menu', item.key, $event)"
          ><UiIcon name="menu" :size="16" /></button>
        </div>
        <p v-if="segsOf(item).length" class="side-hit__text" :class="{ 'side-hit__text--fold': item.fold }">
          <template v-for="(s, i) in segsOf(item)" :key="i"><mark v-if="s.mark">{{ s.text }}</mark><template v-else>{{ s.text }}</template></template>
        </p>
      </div>
      <slot name="group-end" :group="run.group" />
    </section>
  </div>
</template>

<script setup lang="ts">
import HumanName from '~/components/HumanName.vue'
import { cycleIndex, groupRuns, itemSegments, type SideHitItem } from '~/utils/side-hit-list'
import { scrollRowIntoPane } from '~/utils/pane-scroll.mjs'

const props = defineProps<{
  items: SideHitItem[]
  activeKey: string
  label: string
  mode: 'flow' | 'search'
  /** an extra data-test on the listbox / each row, for older suites */
  listTest?: string
  rowTest?: string
  /** SPL-6937: each row shows a menu button that opens its menu (the Flow on a phone) */
  rowMenu?: boolean
}>()
const emit = defineEmits<{
  active: [key: string]
  open: [key: string]
  /* SPL-6675, search mode: Up / Down / Home / End moved to this hit (its preview); Enter, a double-click or Open = open it for real */
  cycle: [key: string]
  commit: [key: string]
  menu: [key: string, ev: MouseEvent]
  press: [key: string, ev: PointerEvent]
  keydown: [ev: KeyboardEvent, key: string]
}>()

const listEl = ref<HTMLElement | null>(null)
const runs = computed(() => groupRuns(props.items))
const activeIndex = computed(() => props.items.findIndex((i) => i.key === props.activeKey))
const uid = Math.random().toString(36).slice(2, 8)

function rowId(i: number) { return `side-hit-${uid}-${i}` }
function segsOf(item: SideHitItem) { return itemSegments(item) }

function reveal(i: number) {
  nextTick(() => {
    const el = document.getElementById(rowId(i))
    const scroller = el?.closest<HTMLElement>('.sidebar-scroll') || listEl.value
    if (el && scroller) scrollRowIntoPane(scroller, el)
  })
}

function onFocus() {
  if (activeIndex.value < 0 && props.items.length) emit('active', props.items[0].key)
}

/* CLE-77884 (owner: browse the list fast with the keyboard): an open from
   the list leaves the focus ON the list, so Up/Down keep cycling. The place
   it opens focuses its own line (LiveFeed's #<msg> rule, a thread row) a
   moment later; until then any such move is handed back, unless the
   reader presses somewhere else first. Not after a tap: a phone has no keys.
   SPL-2904: on a slow page that line comes after the old 2 s window (6x CPU:
   3.4 s), so the keep lasts up to KEEP_MS and ends KEEP_AFTER_LINE_MS after
   the line's own focus has been handed back.
   SPL-10409: the line in the feed takes the focus first, the one in the
   thread pane later (5x CPU: over 600 ms), so only the pane's line ends the
   keep. Each is handed back within its own focusin: a timer left 50-140 ms in
   which Enter went to the message, or its composer, and the panel stayed. */
const KEEP_MS = 8000
const KEEP_AFTER_LINE_MS = 600
let releaseKeep: (() => void) | null = null
function keepFocus() {
  releaseKeep?.()
  const list = listEl.value
  if (!list || typeof document === 'undefined') return
  let until = Date.now() + KEEP_MS
  const back = () => {
    if (Date.now() > until) return release()
    if (!list.isConnected) return release()
    /* Shift + K opens the kind menu (teleported). Leave its focus alone. */
    if (document.querySelector('.kind-picker')) return
    const a = document.activeElement
    if (!a || a === document.body || !list.contains(a)) {
      if (a instanceof HTMLElement && a.closest('aside.live-pane') && a.matches('[data-msg-id]')) until = Math.min(until, Date.now() + KEEP_AFTER_LINE_MS)
      list.focus({ preventScroll: true })
    }
  }
  const onIn = (ev: FocusEvent) => {
    if (ev.target instanceof Node && list.contains(ev.target)) return
    back()
  }
  const timers = [0, 150, 400, 900, 1600, 3000, 5000].map((ms) => setTimeout(back, ms))
  const release = () => {
    document.removeEventListener('focusin', onIn, true)
    document.removeEventListener('pointerdown', onPress, true)
    document.removeEventListener('keydown', onKeyAny, true)
    timers.forEach(clearTimeout)
    clearTimeout(stop)
    if (releaseKeep === release) releaseKeep = null
  }
  const onPress = (ev: PointerEvent) => {
    if (!(ev.target instanceof Node && list.contains(ev.target))) release()
  }
  /* a key that is not the list's own walk (/, a letter, Tab) is the reader
     going elsewhere */
  const onKeyAny = (ev: KeyboardEvent) => {
    if (!['ArrowDown', 'ArrowUp', 'Home', 'End', 'Enter'].includes(ev.key)) release()
  }
  const stop = setTimeout(release, KEEP_MS)
  document.addEventListener('focusin', onIn, true)
  document.addEventListener('pointerdown', onPress, true)
  document.addEventListener('keydown', onKeyAny, true)
  releaseKeep = release
}
onBeforeUnmount(() => releaseKeep?.())

/* SPL-8771: an open puts the focus where it opens, so the keeper lets go first */
function commit(key: string) {
  releaseKeep?.()
  emit('commit', key)
}

function onClick(ev: MouseEvent, item: SideHitItem) {
  emit('active', item.key)
  emit('open', item.key)
  if ((ev as PointerEvent).pointerType !== 'touch') keepFocus()
}

function onKey(ev: KeyboardEvent) {
  if (['ArrowDown', 'ArrowUp', 'Home', 'End'].includes(ev.key)) {
    ev.preventDefault()
    const i = cycleIndex(activeIndex.value, props.items.length, ev.key)
    if (i < 0) return
    emit('active', props.items[i].key)
    emit('cycle', props.items[i].key)
    reveal(i)
    /* SPL-6675: a search hit previews in its place, which focuses its own line; the keys stay here, so Enter opens it */
    if (props.mode === 'search') keepFocus()
    return
  }
  /* SPL-6675 (owner HUM-10, msg 22c8a872): Shift+O opens the chosen hit for real, as Enter does */
  if (props.mode === 'search' && ev.key === 'O' && ev.shiftKey && !ev.ctrlKey && !ev.metaKey && !ev.altKey && activeIndex.value >= 0) {
    ev.preventDefault()
    return commit(props.activeKey)
  }
  if (ev.key === 'Enter' && activeIndex.value >= 0) {
    ev.preventDefault()
    if (props.mode === 'search') return commit(props.activeKey)
    emit('open', props.activeKey)
    keepFocus()
    return
  }
  emit('keydown', ev, props.activeKey)
}

/** the caller may hand the focus here (Omnibox ArrowDown, a phone Back) */
function focus() {
  listEl.value?.focus({ preventScroll: true })
  if (activeIndex.value >= 0) reveal(activeIndex.value)
}
defineExpose({ focus, rowEl: (key: string) => {
  const i = props.items.findIndex((x) => x.key === key)
  return i >= 0 ? document.getElementById(rowId(i)) : null
} })
</script>

<style scoped>
.side-hits { outline: none; min-width: 0; max-width: 100%; padding: 2px 0; }
.side-hits:focus-visible { outline: 2px solid var(--color-accent); outline-offset: -2px; border-radius: var(--radius); }
.side-hits__group { margin: 0 0 8px; min-width: 0; }
.side-hits__title {
  font-size: 0.6875rem;
  letter-spacing: 0.12em;
  text-transform: uppercase;
  color: var(--color-muted);
  margin: 4px 8px 2px;
}
.side-hit {
  padding: 6px 8px;
  border-radius: var(--radius);
  cursor: pointer;
  min-width: 0;
  max-width: 100%;
}
/* SPL-2120 (owner HUM-10, t1 28559e83 msg 68dd229e): the entries alternate a
   lighter and a darker shade; hover and the chosen entry paint over it.
   SPL-2173: an AI agent's entry carries no left bar */
.side-hit:where(:nth-child(even of .side-hit)) { background: var(--color-row-alt); }
.side-hit:hover { background: var(--color-hover, var(--color-surface-2)); }
/* the chosen entry: the shared SELECTED treatment (fill + 3px marker bar) */
.side-hit.active { background: var(--color-selected); box-shadow: inset var(--select-bar-w) 0 0 var(--focus-ring); }
.side-hit__head { display: flex; align-items: baseline; gap: 6px; min-width: 0; font-size: 0.8125rem; }
.side-hit__badge { flex: none; color: var(--color-muted); font-weight: 600; }
.side-hit__icon { flex: none; align-self: center; color: var(--color-muted); }
.side-hit__who { font-weight: 600; min-width: 0; overflow: hidden; text-overflow: ellipsis; white-space: nowrap; flex: 0 1 auto; }
.side-hit__where { min-width: 0; overflow: hidden; text-overflow: ellipsis; white-space: nowrap; flex: 0 1 auto; font-size: 0.75rem; }
.side-hit__when { flex: none; margin-inline-start: auto; font-size: 0.6875rem; }
/* SPL-10321: a date of another year (`2026-12-30 00:19`, SPL-1000) leaves the
   place and the box badge ~50 px on a desktop Flow line; the badge keeps room
   for its words and the place gives way. The floor shrinks with the column
   (the rest of the head is ~8rem), so a narrow column is no wider than before */
@media (min-width: 821px) {
  .side-hit__head > .box-pins { min-width: clamp(14px, 100% - 8.5rem, 2.5rem); }
}
.side-hit__open { flex: none; padding: 0 8px; min-height: 0; font-size: 0.75rem; }
/* SPL-6937: a 44 px target at the row's end that does not grow the row */
.side-hit__menu { flex: none; align-self: center; width: var(--tap, 44px); height: var(--tap, 44px); min-width: var(--tap, 44px); margin-block: -12px; margin-inline-end: -8px; }
.side-hit.unread .side-hit__who { font-weight: 700; }
/* a short snippet: two lines at most, the match marked */
.side-hit__text {
  margin: 2px 0 0;
  font-size: 0.8125rem;
  line-height: 1.35;
  overflow-wrap: anywhere;
  display: -webkit-box;
  -webkit-box-orient: vertical;
  -webkit-line-clamp: 2;
  line-clamp: 2;
  overflow: hidden;
}
/* spec 130 (owner, t1 da98036e a34aa111): a folded Flow line's summary is
   ONE line on a desktop and at most three on a phone, an ellipsis beyond */
.side-hit__text--fold { -webkit-line-clamp: 1; line-clamp: 1; }
.side-hit mark { background: var(--color-glow); color: inherit; border-radius: var(--radius-sm); padding: 0 1px; }
/* phones: every entry is a 44 px touch target */
@media (max-width: 820px) {
  .side-hit { min-height: var(--tap, 44px); padding-block: 8px; -webkit-touch-callout: none; }
  .side-hit__text--fold { -webkit-line-clamp: 3; line-clamp: 3; }
}
</style>
