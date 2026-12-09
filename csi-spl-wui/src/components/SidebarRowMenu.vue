<!-- Per-object menu on a left-pane row (not the icon tab rail).
     Three horizontal lines, which become an X while the menu is open.
     Click or Enter on the focused button toggles it. A click outside,
     Escape, or the X closes it. The panel is position:fixed and kept inside the viewport,
     so it cannot scroll the page.
     SPL-991: at <= 820 px the panel is a bottom sheet over a dimmed page,
     moved to <body> so no row's stacking context can sit on top of it.
     CLE-35062: the panel exists only while open (v-if, not v-show). Every row
     of every rail tab has one of these, and the closed panels - an item list
     with an icon per item - were 60 % of the whole page's DOM (3 172 of 5 304
     nodes on /lobby, 5 422 of 8 550 on /, prd e2e). focusItem() waits a tick
     before it places and focuses, so the panel is there by then.
     Spec 155 B8 (SPL-4578): a channel row adds Add to note right after Copy
     link while the person's notes are on; it opens the note picker with that
     channel (its route id, labelled by its name).
     Spec 169 8.5.1, 8.5.2 (row T18, SPL-6684): a channel row adds Move to
     workspace after Properties, only once the hub's probe, sent when the menu
     opens, answered allowed (the operator workspace's biz owner); it emits
     moveWorkspace with the probe's targets for T19's dialog. Off until that
     dialog lands (WORKSPACE_MOVE_BUILT). -->
<template>
  <div
    ref="root"
    class="sidebar-row-menu"
    :class="{ 'sidebar-row-menu--open': open }"
  >
    <button
      ref="trigger"
      type="button"
      class="icon-btn sidebar-row-menu__btn"
      data-testid="sidebar-row-menu"
      :data-menu-id="menuId"
      :data-open="open ? 'true' : 'false'"
      aria-haspopup="menu"
      :aria-expanded="open ? 'true' : 'false'"
      :aria-controls="open ? panelId : undefined"
      :aria-label="buttonLabel"
      :title="buttonLabel"
      @click.stop="emit('toggle')"
      @keydown="onTriggerKey"
    >
      <UiIcon :name="open ? 'x' : 'menu'" :size="16" />
    </button>
    <Teleport to="body" :disabled="!sheet">
      <SheetBackdrop v-if="open && sheet" @close="emit('close')" />
      <div
        v-if="open"
        :id="panelId"
        ref="panel"
        class="sidebar-row-menu__panel"
        :class="{ 'touch-sheet': sheet }"
        data-testid="sidebar-row-menu-panel"
        @keydown="onMenuKey"
      >
        <ul role="menu" class="sidebar-row-menu__items" :aria-label="buttonLabel">
          <li v-for="item in items" :key="item.id" role="none" :class="{ 'sidebar-row-menu__grouped': item.groupKey }">
            <span v-if="item.groupKey" class="sidebar-row-menu__group" :data-testid="'sidebar-row-menu-group-' + item.id">{{ t(item.groupKey) }}</span>
            <button
              type="button"
              role="menuitem"
              tabindex="-1"
              class="sidebar-row-menu__item"
              :data-testid="'sidebar-row-menu-' + item.id"
              @click.stop="choose(item.id)"
            >
              <UiIcon :name="item.icon" :size="16" />
              <span>{{ t(item.labelKey) }}</span>
            </button>
          </li>
        </ul>
      </div>
    </Teleport>
  </div>
</template>

<script setup lang="ts">
import { writeClipboard } from '~/utils/clipboard.mjs'
import { WORKSPACE_MOVE_BUILT, rowMenuItems, workspaceMoveMenu } from '~/utils/sidebar-row-menu.mjs'
import { isPublicChannel } from '~/utils/spool-client.mjs'
import { useSpoolApi } from '~/composables/useSpoolApi'
import { nextMenuIndex } from '~/utils/user-menu'
import { applyPopover, focusWithoutScroll, readViewport } from '~/utils/place-popover'
import { usePhone } from '~/composables/useTouchUi'
import type { UiIconName } from '~/utils/uiIcons'
import { useAddToNote } from '~/composables/useAddToNote'
import { ADD_TO_NOTE_ID, channelNoteLink } from '~/utils/add-to-note.mjs'
import { useScheduledTasksDialog } from '~/composables/useScheduledTasksDialog'

const props = defineProps<{
  menuId: string
  name: string
  href: string
  unread?: boolean
  open: boolean
  person?: boolean
  admin?: boolean
  blocked?: boolean
  muted?: boolean
  pinned?: boolean
  channel?: boolean
  properties?: boolean
  deletable?: boolean
  /** rdb 0092: a channel its creator may archive (hide + reserve the name) */
  archivable?: boolean
  /** SPL-1034: a Channels row that may go up / down one place */
  moveUp?: boolean
  moveDown?: boolean
}>()

const emit = defineEmits<{
  toggle: []
  close: []
  open: []
  markRead: []
  block: []
  mute: []
  remove: []
  hide: []
  pin: []
  properties: []
  delete: []
  archiveChannel: []
  moveWorkspace: [targets: { slug: string, name: string }[]]
  moveUp: []
  moveDown: []
}>()

const { t } = useI18n({ useScope: 'global' })
const root = ref<HTMLElement | null>(null)
const trigger = ref<HTMLButtonElement | null>(null)
const panel = ref<HTMLElement | null>(null)
const focused = ref(-1)
const sheet = usePhone()
/* SPL-994: on a phone the sheet is the top level while open - Back closes it first */
useMobileStack().overlay(() => props.open, () => emit('close'))

const panelId = computed(() => 'sidebar-row-menu-' + props.menuId.replace(/[^A-Za-z0-9_-]/g, '-'))
const buttonLabel = computed(() => (props.open ? t('common.close') : t('sidebar.row_menu.label', { name: props.name })))
/* spec 169 8.5.2: the probe's answer; hidden until it said allowed */
const move = ref(workspaceMoveMenu(null))
let moveSeq = 0
const baseItems = computed(() => rowMenuItems(!!props.unread, {
  person: props.person,
  admin: props.admin,
  blocked: props.blocked,
  muted: props.muted,
  pinned: props.pinned,
  channel: props.channel,
  properties: props.properties,
  deletable: props.deletable,
  archivable: props.archivable,
  moveUp: props.moveUp,
  moveDown: props.moveDown,
  workspaceMove: move.value.allowed,
  /* spec 187 D21: every member; the dialog lists this channel's tasks */
  tasks: Boolean(channelId.value),
}))
type RowItem = { id: string, icon: UiIconName, labelKey: string, groupKey?: string }
/* spec 155 B8: the row's channel id is its menu id after 'ch:' (ChannelSidebar) */
const note = useAddToNote()
const tasksDialog = useScheduledTasksDialog()
const channelId = computed(() => (props.channel && props.menuId.startsWith('ch:') ? props.menuId.slice(3) : ''))
const items = computed<RowItem[]>(() => {
  const list: RowItem[] = [...baseItems.value]
  if (!channelId.value || !note.offered.value) return list
  const at = list.findIndex((i) => i.id === 'copy')
  list.splice(at + 1, 0, { id: ADD_TO_NOTE_ID, icon: 'notes', labelKey: 'notes.add_to_note' })
  return list
})
watch(() => props.open, (v) => { if (v && channelId.value) note.probe() })
/* spec 169 8.5.2: asked when the menu opens, never at page load; a default
   channel never moves (the hub answers 400), so it is not asked */
async function probeMove() {
  if (!WORKSPACE_MOVE_BUILT || !channelId.value || isPublicChannel(channelId.value)) return
  const seq = ++moveSeq
  let answer: unknown = null
  try {
    answer = await useSpoolApi().channelWorkspaceMoveProbe(channelId.value)
  } catch {
    answer = null
  }
  if (seq === moveSeq) move.value = workspaceMoveMenu(answer)
}
watch(() => props.open, (v) => { if (v) probeMove() })

function itemEls(): HTMLElement[] {
  const host = panel.value || root.value
  return [...(host?.querySelectorAll<HTMLElement>('[role="menuitem"]') ?? [])]
}

function place() {
  const el = panel.value
  const btn = trigger.value
  if (!el || !btn || sheet.value) return
  const r = btn.getBoundingClientRect()
  applyPopover(el, {
    left: r.left,
    right: r.right,
    top: r.top,
    bottom: r.bottom,
    align: 'end',
    gap: 4,
  }, readViewport())
}

async function focusItem(i: number) {
  focused.value = i
  await nextTick()
  place()
  /* a finger follows no focus ring: the sheet does not move the focus */
  if (sheet.value) return
  focusWithoutScroll(itemEls()[i])
}

function onDocPointer(e: PointerEvent) {
  const target = e.target
  if (!(target instanceof Node)) return
  if (root.value?.contains(target) || panel.value?.contains(target)) return
  if (target instanceof Element && target.closest('.touch-sheet-backdrop')) return
  emit('close')
}

watch(() => props.open, (v) => {
  if (v) {
    document.addEventListener('pointerdown', onDocPointer, true)
    void focusItem(0)
  } else {
    document.removeEventListener('pointerdown', onDocPointer, true)
    focused.value = -1
  }
})
/* keep a grown panel inside the viewport */
watch(() => items.value.length, async () => {
  if (!props.open) return
  await nextTick()
  place()
})
onBeforeUnmount(() => document.removeEventListener('pointerdown', onDocPointer, true))

function onTriggerKey(e: KeyboardEvent) {
  if (e.key === 'ArrowDown') {
    e.preventDefault()
    if (!props.open) emit('toggle')
    else void focusItem(0)
  } else if (e.key === 'ArrowUp') {
    e.preventDefault()
    if (!props.open) emit('toggle')
    else void focusItem(itemEls().length - 1)
  } else if (e.key === 'Escape' && props.open) {
    e.preventDefault()
    emit('close')
    focusWithoutScroll(trigger.value)
  }
}

function onMenuKey(e: KeyboardEvent) {
  const n = itemEls().length
  const next = nextMenuIndex(focused.value, e.key, n)
  if (next === -1) {
    if (e.key === 'Escape') e.preventDefault()
    emit('close')
    if (e.key === 'Escape') focusWithoutScroll(trigger.value)
    return
  }
  if (next !== focused.value) {
    e.preventDefault()
    void focusItem(next)
  }
}

async function copyLink() {
  await writeClipboard(new URL(props.href, window.location.origin).href)
}

function choose(id: string) {
  if (id === 'copy') {
    void copyLink()
  } else if (id === 'read') {
    emit('markRead')
  } else if (id === 'block') {
    emit('block')
  } else if (id === 'mute') {
    emit('mute')
  } else if (id === 'remove') {
    emit('remove')
  } else if (id === 'hide') {
    emit('hide')
  } else if (id === 'pin') {
    emit('pin')
  } else if (id === 'properties') {
    emit('properties')
  } else if (id === 'delete') {
    emit('delete')
  } else if (id === 'archive-channel') {
    emit('archiveChannel')
  } else if (id === 'move-workspace') {
    emit('moveWorkspace', move.value.targets)
  } else if (id === 'move-up') {
    emit('moveUp')
  } else if (id === 'move-down') {
    emit('moveDown')
  } else if (id === 'scheduled-tasks') {
    tasksDialog.open({ kind: 'channel', id: channelId.value, title: props.name })
  } else if (id === ADD_TO_NOTE_ID) {
    note.open(channelNoteLink({ id: channelId.value, name: props.name }, note.workspace()))
  } else {
    emit('open')
  }
  emit('close')
  focusWithoutScroll(trigger.value)
}
</script>

<style scoped>
.sidebar-row-menu {
  position: absolute;
  inset-inline-end: 6px;
  top: 0;
  bottom: 0;
  display: flex;
  align-items: center;
  z-index: 1;
}
.sidebar-row-menu--open { z-index: 5; }
.sidebar-row-menu__btn[data-open="true"] {
  background: var(--color-surface-hover);
  border-color: var(--color-border);
}
.sidebar-row-menu__panel {
  position: fixed;
  top: 0;
  left: 0;
  visibility: hidden;
  min-width: 10rem;
  max-width: min(16rem, 70vw);
  max-height: calc(100dvh - 16px);
  overflow-y: auto;
  overscroll-behavior: contain;
  background: var(--color-bg-2, var(--color-surface));
  border: 1px solid var(--color-border-strong, var(--color-border));
  border-radius: var(--radius-md, 12px);
  box-shadow: 0 12px 32px rgb(0 0 0 / .35);
  padding: 4px 0;
  z-index: var(--z-overlay, 1000);
}
.sidebar-row-menu__items { list-style: none; margin: 0; padding: 0; }
.sidebar-row-menu__item {
  appearance: none;
  display: flex;
  align-items: center;
  justify-content: flex-start;
  gap: 8px;
  width: 100%;
  text-align: start;
  background: transparent;
  border: 0;
  color: var(--color-fg);
  font: inherit;
  font-size: 0.875rem;
  padding: 8px 12px;
  cursor: pointer;
  min-height: 36px;
}
.sidebar-row-menu__item .ui-icon { flex: 0 0 auto; }
.sidebar-row-menu__grouped { border-top: 1px solid var(--color-border); margin-top: 4px; padding-top: 4px; }
.sidebar-row-menu__group {
  display: block;
  padding: 2px 12px;
  font-size: 0.75rem;
  color: var(--color-muted);
}
@media (max-width: 820px) {
  .sidebar-row-menu__btn { width: var(--tap); height: var(--tap); min-width: var(--tap); min-height: var(--tap); }
}
.sidebar-row-menu__item:hover,
.sidebar-row-menu__item:focus-visible {
  background: var(--color-surface-hover);
  outline: none;
}
</style>
