<!-- Right-click menu on a message. Same panel as a channel row: icon plus
     the action name, Escape and a click outside close it, arrows move.
     SPL-991: at <= 820 px it is a bottom sheet (long-press or the ⋯ button),
     over a dimmed page a tap on which closes it.
     t1 7a6be5a3: that sheet opens WHOLE - see the style below. -->
<template>
  <UiPointMenu
    :open="open"
    :x="x"
    :y="y"
    :items="items"
    :over-modal="overModal"
    :label="t('feed.msg_menu.label')"
    block="msg-menu"
    testid="msg-menu"
    @choose="choose"
    @close="onClose"
    @escape="emit('escape')"
  />
</template>

<script setup lang="ts">
import { msgMenuItems } from '~/utils/msg-menu.mjs'
import { FREE_READY_KEY, withFreeItems } from '~/utils/topic-free.mjs'
import { runAiAction } from '~/utils/msg-ai-run'
import { useAiMenuGroup } from '~/composables/useAiMenuGroup'
import { useChannelStore } from '~/stores/channel'
import { useSpoolApi } from '~/composables/useSpoolApi'
import type { TopicMenuLocks } from '~/utils/topic-menu.mjs'
import type { SpoolMessage } from '~/types/spool'
import { useMsgShortcutsOn } from '~/composables/useMsgShortcuts'
import { useInModal } from '~/composables/useInModal'
import { shortcutHint } from '~/utils/msg-shortcuts.mjs'
import { useAddToNote, useScheduledTasksDialog } from '~/composables/useAddToNote'
import { msgNoteLink } from '~/utils/add-to-note.mjs'
import { useTopicLane } from '~/composables/useTopicLane'
import { JUMP_LANE_KEY, withJumpLane } from '~/utils/topic-lane.mjs'
import { useTopicBoxPins } from '~/composables/useTopicBoxPins'
import { isTopicCard } from '~/utils/topic-archive.mjs'

const props = defineProps<{
  open: boolean
  x: number
  y: number
  editable?: boolean
  mergePrev?: boolean
  mergeNext?: boolean
  /** a thread line: offer Open parent section */
  parent?: boolean
  /** HUM-10 (topic c15b557e): the place it names - 'dm' | 'channel' | 'issue' */
  parentKind?: 'dm' | 'channel' | 'issue' | ''
  /** SPL-983: a topic card the viewer may archive / delete (both) */
  topic?: boolean
  /** SPL-983 / CLE-77819: offer Archive (author, addressee, owner or admin) */
  topicArchive?: boolean
  /** HUM-10 (t1 bb0091f1): a topic pane's reply offers Archive; its message Delete stays */
  paneArchive?: boolean
  /** SPL-983: offer Delete the topic (author, owner or admin) */
  topicDelete?: boolean
  /** SPL-991: the viewer may re-type this message (the sheet's Kind item) */
  kind?: boolean
  /** SPL-1024: a card the viewer may move to another channel */
  moveChannel?: boolean
  /** SPL-1024: a reply the viewer may move to another topic */
  moveTopic?: boolean
  /** 714c7028: a card the viewer may merge into another topic */
  mergeTopic?: boolean
  /** 8f588edd: a reply the viewer may promote into a new topic of its own */
  promoteTopic?: boolean
  /** t1 5ea2e615 (owner db5ed497): a workspace owner may make an issue of this blocker */
  makeIssue?: boolean
  /** SPL-3344: a blocker the viewer may re-type: Make it a task (Kind -> Task in one step) */
  toTask?: boolean
  /** HUM-10 (t1 7d9faaad): a topic-view reply a left swipe may hide */
  hide?: boolean
  /** SPL-5888 (spec 005 FR-020): offer Export to PDF (desktop menu only) */
  pdf?: boolean
  /** spec 185 F3: offer Forward… (desktop menu only, every card) */
  forward?: boolean
  /** spec 185 F3 (plan H1 A): why Forward… is disabled ('' = offered) */
  forwardLock?: string
  /** SPL-6205: a topic card of a channel / lobby feed: Export topic to PDF (the whole topic), after Export to PDF */
  topicPdf?: boolean
  /** spec 186 4.6 (H4): a topic card the select phase may tick: "Select" heads the menu */
  topicSelect?: boolean
  /** spec 182 L3: a topic card the archive setting lets the viewer set loops on (Discussion loops…) */
  loops?: boolean
  /** spec 187 6.2 (D21): a channel topic card's Scheduled tasks (every member, desktop menu only) */
  tasks?: boolean
  /** spec 196 T6: a topic card offers Edit tags (any member who can read a channel topic; desktop and phone) */
  editTags?: boolean
  /** spec 179 B6: a topic card's Pause / Resume agents (desktop menu only); allowed = the archive setting */
  pause?: { paused: boolean, allowed: boolean }
  /** CLE-77891: a topic card's entries the viewer may not use, shown disabled with the reason */
  locks?: Partial<TopicMenuLocks>
  /** t1 b6c742f0: the message, for the AI actions group (a person's message only);
      spec 155 B8: also the one Add to note links */
  aiMsg?: unknown
  /** t1 b6c742f0: told the i18n key when an AI action fails (the menu is closed by then, so no emit) */
  aiFail?: (key: string) => void
  /** SPL-9447: a topic card with new messages: offer Mark as read */
  unread?: boolean
  /** spec 212 5.2 (SPL-9441): a mirrored comment: no Add emoji and no AI actions */
  readonly?: boolean
}>()

const emit = defineEmits<{
  close: []
  escape: []
  open: []
  'mark-read': []
  parent: []
  edit: []
  copy: []
  'merge-prev': []
  'merge-next': []
  delete: []
  archive: []
  'delete-topic': []
  reply: []
  react: []
  'copy-text': []
  kind: []
  'move-channel': []
  'move-topic': []
  'merge-topic': []
  'promote-topic': []
  'make-task': []
  'make-issue': []
  'hide-flow': []
  'export-pdf': []
  forward: []
  'export-topic-pdf': []
  'topic-loops': []
  'edit-tags': []
  'topic-pause': []
  'topic-resume': []
  /* spec 186 7.1.9: Free up resources (all) and Close lanes (lanes) */
  'topic-free': [scope: 'all' | 'lanes']
  /* spec 186 7.1.9: Close (archive + free up) and Discard (+ decline its spawn requests) */
  'topic-close': [act: 'close' | 'discard']
  'topic-select': []
}>()

const { t, te } = useI18n({ useScope: 'global' })
/* SPL-6480: inside a UiDialog (an issue's comment) the panel sits over the modal, not behind it */
const overModal = useInModal()
/* HUM-10 ae2e5093: each entry's Shift + letter on its right, while the setting is on */
const keysOn = useMsgShortcutsOn()
/* t1 b6c742f0: the AI actions group closes the list, on a person's message
   only (composables/useAiMenuGroup.ts). The phone sheet opens WHOLE
   (t1 7a6be5a3), Delete last: there the group is one "AI actions" entry
   before Delete that turns the same sheet into the seven actions.
   The item list differs on a phone (msgMenuItems `touch`). */
const ai = useAiMenuGroup(() => props.aiMsg)
const sheet = ai.sheet
function onClose() {
  if (ai.keep()) return
  emit('close')
}
/* the menu runs the pick itself: it outlives the close (the promise keeps it) */
const aiDeps = { api: useSpoolApi(), router: useRouter(), localePath: useLocalePath(), send: useChannelStore().send }
async function runAi(id: string) {
  const key = await runAiAction(id, props.aiMsg, aiDeps)
  if (key) props.aiFail?.(key)
}
/* spec 155 B8 (SPL-4578): Add to note while the person's notes are on; the
   menu mounts on open, so the one notes read happens here, never at boot */
const note = useAddToNote()
/* spec 187 6.2 (D21): the topic's Scheduled tasks; a new task binds topic:<task_id> in its channel */
const tasksDialog = useScheduledTasksDialog()
function openTopicTasks() {
  const m = props.aiMsg as SpoolMessage | undefined
  const id = String(m?.task_id || '')
  if (id) tasksDialog.open({ kind: 'topic', id, channel: String(m?.channel || ''), title: String(m?.body || '').split('\n')[0]!.replace(/[*_`#>]/g, '').trim().slice(0, 60) || id.slice(0, 8) })
}
note.probe()
/* SPL-7228: Jump to lane after Open on a topic card (its menu carries the
   topic locks), desktop only; the lanes are read on open. Its words are in
   the second catalogue (utils/i18n-first-screen.mjs), so it is listed once
   they are merged, never as a raw key (ci_home_gzip_kb unchanged). */
const laneTopic = props.locks && isTopicCard(props.aiMsg) ? String((props.aiMsg as SpoolMessage).task_id || '') : ''
const lane = useTopicLane()
if (laneTopic && !sheet.value) void lane.probe(laneTopic)
/* spec 164 11.7 (SPL-10183): Pin to box… / Unpin on a topic card, desktop and phone */
const boxPins = useTopicBoxPins(laneTopic)
const laneItems = computed(() => boxPins.items(withJumpLane(topicItems.value, laneTopic && !sheet.value && te(JUMP_LANE_KEY) ? lane.state.value : '')))
const items = computed(() => withKeys(props.readonly ? withSelect(laneItems.value) : ai.items(withSelect(laneItems.value))))
/* spec 186 4.6 (H4): "Select" ticks this topic card and starts the select
   phase. It heads the desktop menu; on the phone sheet it follows Archive,
   which the owner moved up to the sheet's sixth place (t1 7a6be5a3,
   phone-card-menu.test.mjs: Archive at index <= 6) */
const SELECT_ITEM = { id: 'topic-select', icon: 'check' as const, labelKey: 'topic_select.select' }
function withSelect<T extends { id: string }>(list: T[]): (T | typeof SELECT_ITEM)[] {
  if (!props.topicSelect) return list
  if (!sheet.value) return [SELECT_ITEM, ...list]
  const at = list.findIndex((it) => it.id === 'archive')
  return at < 0 ? [...list, SELECT_ITEM] : [...list.slice(0, at + 1), SELECT_ITEM, ...list.slice(at + 1)]
}
/* spec 186 7.1.9 (SPL-7064): Free up resources, Close lanes, Close and Discard after Pause agents,
   once their strings are merged (the second catalogue, FREE_READY_KEY) */
const topicItems = computed(() => withFreeItems(msgMenuItems({
  touch: sheet.value,
  readonly: props.readonly,
  unread: props.unread,
  kind: props.kind,
  editable: props.editable,
  mergePrev: props.mergePrev,
  mergeNext: props.mergeNext,
  parent: props.parent,
  parentKind: props.parentKind,
  topic: props.topic,
  topicArchive: props.topicArchive,
  topicDelete: props.topicDelete,
  paneArchive: props.paneArchive,
  moveChannel: props.moveChannel,
  moveTopic: props.moveTopic,
  mergeTopic: props.mergeTopic,
  promoteTopic: props.promoteTopic,
  makeIssue: props.makeIssue,
  toTask: props.toTask,
  hide: props.hide,
  note: note.offered.value,
  pdf: props.pdf,
  forward: props.forward,
  topicPdf: props.topicPdf,
  loops: props.loops,
  tasks: props.tasks,
  editTags: props.editTags,
  pause: props.pause,
  locks: props.forwardLock ? { ...props.locks, forward: props.forwardLock } : props.locks,
}), te(FREE_READY_KEY) ? props.pause : undefined))
function withKeys<T extends { id: string }>(list: T[]): (T & { keyHint?: string })[] {
  return keysOn.value ? list.map((it) => ({ ...it, keyHint: shortcutHint(it.id) || undefined })) : list
}
/* UiPointMenu skips a disabled entry and emits close after this */
function choose(id: string) {
  if (id === 'open') emit('open')
  else if (id === 'mark-read') emit('mark-read')
  else if (id === 'jump-lane') { if (lane.link.value) void aiDeps.router.push(aiDeps.localePath(lane.link.value)) }
  else if (id === 'parent') emit('parent')
  else if (id === 'edit') emit('edit')
  else if (id === 'copy') emit('copy')
  else if (id === 'merge-prev') emit('merge-prev')
  else if (id === 'merge-next') emit('merge-next')
  else if (id === 'delete') emit('delete')
  else if (id === 'archive') emit('archive')
  else if (id === 'delete-topic') emit('delete-topic')
  else if (id === 'reply') emit('reply')
  else if (id === 'react') emit('react')
  else if (id === 'copy-text') emit('copy-text')
  else if (id === 'kind') emit('kind')
  else if (id === 'move-channel') emit('move-channel')
  else if (id === 'move-topic') emit('move-topic')
  else if (id === 'merge-topic') emit('merge-topic')
  else if (id === 'promote-topic') emit('promote-topic')
  else if (id === 'make-task') emit('make-task')
  else if (id === 'make-issue') emit('make-issue')
  else if (id === 'hide-flow') emit('hide-flow')
  else if (id === 'export-pdf') emit('export-pdf')
  else if (id === 'forward') emit('forward')
  else if (id === 'export-topic-pdf') emit('export-topic-pdf')
  else if (id === 'topic-loops') emit('topic-loops')
  else if (id === 'edit-tags') emit('edit-tags')
  else if (id === 'topic-pause') emit('topic-pause')
  else if (id === 'topic-resume') emit('topic-resume')
  else if (id === 'topic-free') emit('topic-free', 'all')
  else if (id === 'topic-close-lanes') emit('topic-free', 'lanes')
  else if (id === 'topic-close') emit('topic-close', 'close')
  else if (id === 'topic-discard') emit('topic-close', 'discard')
  else if (id === 'topic-select') emit('topic-select')
  /* a topic card (its menu carries the topic locks) adds its topic, any other line the message */
  else if (id === 'topic-tasks') openTopicTasks()
  else if (id === 'add-to-note') note.open(msgNoteLink(props.aiMsg as SpoolMessage, { topic: Boolean(props.locks), workspace: note.workspace() }))
  else if (boxPins.run(id)) { /* the dialog opens, or the pin is cleared */ }
  else if (ai.more(id)) { /* the sheet now shows the seven actions */ }
  else if (id.startsWith('ai-')) void runAi(id)
}
</script>

<style>
/* t1 7a6be5a3 (owner: "the menu not appearing whole and one having to slide
   it up"): the shared sheet stops at 70dvh, and a topic card's sheet is 11
   rows, some with a reason line - taller than 70dvh on most phones, so its
   last rows sat under the fold. This sheet may use the whole visual viewport
   above the keyboard bar (the sheet still grows only as tall as its rows);
   on a short screen the rows tighten so it fits without scrolling.
   (0,4,0) beats SheetBackdrop's :root .touch-sheet.touch-sheet (0,3,0).
   SPL-4578: with Add to note a locked card's sheet is 12 rows; up to 760 px the
   rows keep 44 px and tighten, and up to 700 px a reason keeps one line (cut
   with an ellipsis), so it still fits and leaves dimmed page to tap on.
   SPL-6110: Export to PDF makes it 13 rows; the locked card's sheet at 360x740
   then left 35 px of dimmed page, so up to 760 px a reason keeps one line too
   (a row stays 44 px, mobile-messages.test.mjs). */
:root .msg-menu.touch-sheet.touch-sheet {
  max-height: calc(100dvh - var(--kb-inset, 0px) - 8px);
}
@media (max-height: 760px) {
  :root .msg-menu.touch-sheet.touch-sheet [role="menuitem"] { padding-block: 4px; }
  :root .msg-menu.touch-sheet.touch-sheet .point-menu__why { white-space: nowrap; overflow: hidden; text-overflow: ellipsis; max-width: 100%; }
}
@media (max-height: 700px) {
  :root .msg-menu.touch-sheet.touch-sheet { padding-top: 6px; }
  :root .msg-menu.touch-sheet.touch-sheet::before { margin-bottom: 4px; }
  :root .msg-menu.touch-sheet.touch-sheet [role="menuitem"] { min-height: 40px; padding-block: 4px; }
}
/* spec 186 (row M3): a topic card's sheet carries one more row, "Select";
   on a short phone (360x640, a locked card's reasons) the rows tighten
   once more so the sheet still fits whole above a 44 px strip of dimmed
   page (phone-card-menu.test.mjs) */
@media (max-height: 700px) {
  :root .msg-menu.touch-sheet.touch-sheet:has([data-testid="msg-menu-topic-select"]) [role="menuitem"] { min-height: 36px; padding-block: 2px; }
}
/* spec 164 11.7 (SPL-10183): an admin's sheet carries Pin to box…, and Unpin
   on a pinned discussion. The sheet must open whole (t1 7a6be5a3) and a row stays
   44 px, so the new entries get their height from short ones that share a row:
   Reply | Add emoji, Edit tags | Copy link and Select | Add to note, pinned or
   not, as Unpin can come a moment after the menu opens
   (phone-card-menu, mobile-messages, topic-box-pins e2e case 6) */
:root .msg-menu.touch-sheet.touch-sheet:has([data-testid="msg-menu-topic-box-pins"]) .point-menu__items { display: grid; grid-template-columns: 1fr 1fr; }
:root .msg-menu.touch-sheet.touch-sheet:has([data-testid="msg-menu-topic-box-pins"]) .point-menu__items > li { grid-column: 1 / -1; }
:root .msg-menu.touch-sheet.touch-sheet:has([data-testid="msg-menu-topic-box-pins"]) .point-menu__items > li:has(> [data-testid="msg-menu-reply"], > [data-testid="msg-menu-react"], > [data-testid="msg-menu-edit-tags"], > [data-testid="msg-menu-copy"], > [data-testid="msg-menu-topic-select"], > [data-testid="msg-menu-add-to-note"]) { grid-column: auto; line-height: 1.15; }
:root .msg-menu.touch-sheet.touch-sheet:has([data-testid="msg-menu-topic-box-pins"]) [role="menuitem"] { padding-block: 4px; }
:root .msg-menu.touch-sheet.touch-sheet:has([data-testid="msg-menu-topic-box-pins"]) .point-menu__why { white-space: nowrap; overflow: hidden; text-overflow: ellipsis; max-width: 100%; }
</style>
