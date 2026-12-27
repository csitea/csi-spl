<!-- CLE-77854 (owner, topic 643330e5): "convert those right-click menu options
     [to] separate buttons, but at the end of the existing right side
     controls". The open issue's Copy link / Archive / Delete are three icon
     buttons in the dialog header (and the phone's top bar), no ☰ menu. The
     page owns the actions; this only draws the buttons.
     Spec 155 B8 (SPL-4578): Add to note, right before Archive, when the page
     hands the issue in (`note`) and the person's notes are on. It opens the
     note picker itself (composables/useAddToNote.ts); the page sees nothing.
     Spec 187 6.2 (D23, row S8): Scheduled tasks, after Copy link (Add to note
     stays right before Archive, add-to-note.test.mjs C27): the one
     dialog through useScheduledTasksDialog, so the page wires nothing; an
     epic or feature (level 1) binds epic:<KEY>, an issue key:<KEY>. -->
<template>
  <div class="issue-actions" :class="{ 'issue-actions--tap': tap }" data-test="issues-detail-actions" role="group" :aria-label="t('issues_menu.label')">
    <!-- SPL-9232 (spec 039): the open issue's ONE link to its own topic in #issues;
         a phone's top bar has no room for it (Back and six 44 px buttons leave 28 px
         for the key at 360 px), issues.vue shows it under the bar -->
    <IssueTopicLink v-if="topicTask && !tap" variant="tool" :task-id="topicTask" :issue-key="props.note?.key" />
    <button
      v-for="b in buttons"
      :key="b.id"
      type="button"
      class="issue-actions__btn"
      :class="{ 'issue-actions__btn--danger': b.danger, 'issue-actions__btn--tap': tap }"
      :ref="b.id === 'copy' ? copyRef : undefined"
      :data-test="'issues-detail-' + b.id"
      :data-copied="b.id === 'copy' && copied ? 'true' : undefined"
      :aria-label="t(label(b))"
      :title="t(label(b))"
      @click="onClick(b.id)"
    >
      <UiIcon :name="b.id === 'copy' && copied ? 'check' : b.icon" :size="tap ? 20 : 18" />
    </button>
  </div>
</template>

<script setup lang="ts">
import type { UiIconName } from '@/utils/uiIcons'
import { playTapAnim } from '~/composables/useTapAnim'
import { useAddToNote, useScheduledTasksDialog } from '~/composables/useAddToNote'
import { issueNoteLink } from '~/utils/add-to-note.mjs'

const props = defineProps<{
  /** the phone's top bar: 44 px tap targets */
  tap?: boolean
  /** the link was just copied: the copy button shows a check and says so */
  copied?: boolean
  /** spec 155 B8: the open issue, for Add to note */
  note?: { key: string, title: string, level?: number, task_id?: string } | null
}>()
const emit = defineEmits<{ (e: 'copy' | 'archive' | 'delete'): void }>()
const { t } = useI18n({ useScope: 'global' })

/* the order the owner's menu had: Copy link, Archive, Delete (the destructive
   one last, nearest the edge) */
type ActionButton = { id: 'copy' | 'note' | 'tasks' | 'archive' | 'delete', icon: UiIconName, labelKey: string, danger?: boolean }
const ALL: ActionButton[] = [
  { id: 'copy', icon: 'copy', labelKey: 'issues_menu.copy_link' },
  { id: 'tasks', icon: 'calendar', labelKey: 'tasks.menu' },
  { id: 'note', icon: 'notes', labelKey: 'issues_menu.add_to_note' },
  { id: 'archive', icon: 'archive', labelKey: 'issues_menu.archive' },
  { id: 'delete', icon: 'delete', labelKey: 'issues_menu.delete', danger: true },
]
const note = useAddToNote()
/* SPL-9232: the open issue's own topic in #issues */
const topicTask = computed(() => String(props.note?.task_id || ''))
onMounted(() => { if (props.note) note.probe() })
const buttons = computed(() => ALL.filter((b) => {
  if (b.id === 'note') return Boolean(props.note?.key) && note.offered.value
  return b.id !== 'tasks' || Boolean(props.note?.key)
}))
const tasksDialog = useScheduledTasksDialog()
function onClick(id: ActionButton['id']) {
  if (id === 'note') note.open(issueNoteLink(props.note, note.workspace()))
  else if (id === 'tasks') tasksDialog.openIssue(props.note)
  else emit(id)
}
function label(b: ActionButton) {
  return b.id === 'copy' && props.copied ? 'common.copied' : b.labelKey
}

/* SPL-2479 plan row 02: the copy's check draws itself once when it appears;
   the page's own timeout turns it back into the copy glyph */
let copyBtn: HTMLElement | null = null
function copyRef(el: unknown) { copyBtn = el as HTMLElement | null }
watch(() => props.copied, (on) => {
  if (on) void nextTick(() => { if (copyBtn) playTapAnim(copyBtn, 'draw') })
})
</script>

<style scoped>
.issue-actions { display: inline-flex; align-items: center; gap: 6px; flex: 0 0 auto; }
/* a phone's bar: five 44 px targets side by side, at its end, also on a row of their own */
.issue-actions--tap { gap: 0; margin-inline-start: auto; }
.issue-actions__btn {
  display: inline-flex;
  align-items: center;
  justify-content: center;
  min-width: 32px;
  min-height: 32px;
  padding: 0;
  border: 1px solid transparent;
  border-radius: var(--radius-sm);
  background: transparent;
  color: var(--color-muted);
  cursor: pointer;
}
.issue-actions__btn:hover, .issue-actions__btn:focus-visible { color: var(--color-fg); border-color: var(--color-border); outline: none; }
.issue-actions__btn--danger:hover, .issue-actions__btn--danger:focus-visible { color: var(--color-danger); }
.issue-actions__btn--tap { min-width: var(--tap, 44px); min-height: var(--tap, 44px); }
</style>
