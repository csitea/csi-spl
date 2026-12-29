<!-- SPL-9355 (spec 135 section 14, owner HUM-10, t1 3bd6710e msg 6b5d6f36): the
     open issue's 11 fields, the five required attributes and the six Definition
     of Done items, under the description. An unset one says so. A value is
     markdown, like the description. Not on an epic or a feature.
     A click on a value (or Enter) opens its input; leaving it saves that field
     alone. A save that fails keeps the input and the text, and says so; an issue
     closed over a changed text saves it. Read only for a reader whom the hub
     would refuse, and on an archived issue. -->
<template>
  <dl class="issue-fields" data-test="issues-fields">
    <div v-for="r in rows" :key="r.field" class="issue-fields__row" :data-field="r.field">
      <dt :id="`${uid}-${r.field}`">{{ t(`issues.field_${r.field}`) }}</dt>
      <dd v-if="r.edit" class="is-open" @focusout="commit(r.field)">
        <IssueAttrInput
          v-model="r.edit.text"
          :field="r.field"
          :labelledby="`${uid}-${r.field}`"
          @update:model-value="r.field === 'attr_type' && commit(r.field)"
          @submit="submit(r.field)"
        />
        <p v-if="r.edit.failed" class="issue-fields__error" role="alert">{{ t('issues.save_failed') }}</p>
      </dd>
      <dd v-else dir="auto" :class="{ 'is-unset': !r.text }">
        <div
          :id="`${uid}-${r.field}-v`"
          :class="{ 'issue-fields__view': mayEdit }"
          v-bind="mayEdit ? { role: 'button', tabindex: 0, 'aria-labelledby': `${uid}-${r.field} ${uid}-${r.field}-v` } : {}"
          @click="onView($event, r.field)"
          @keydown.enter.self.prevent="open(r.field)"
        >
          <MessageBody v-if="r.text" :body="r.text" markdown no-previews />
          <template v-else>{{ t('issues.field_unset') }}</template>
        </div>
      </dd>
    </div>
  </dl>
</template>

<script setup lang="ts">
import { useAccessStore } from '~/stores/access'
import { ISSUE_FIELDS, issueFieldText, type Issue, type IssueField } from '~/utils/issues.mjs'

/* from: the text the input opened with, or the last one saved; sent: the one on its way */
type Edit = { text: string, from: string, sent?: string, failed?: boolean }
const props = defineProps<{
  issue: Issue
  /* resolves true when the text is stored; false keeps the input open */
  save: (key: string, field: IssueField, value: string, before: string) => Promise<boolean>
}>()
/* a save failed: the page opens the part again if it is folded */
const emit = defineEmits<{ failed: [] }>()
const { t } = useI18n({ useScope: 'global' })
const access = useAccessStore()
const uid = useId()
const edits = reactive<Partial<Record<IssueField, Edit>>>({})
const rows = computed(() => ISSUE_FIELDS.map((field) => ({ field, text: issueFieldText(props.issue[field]), edit: edits[field] })))
/* what the hub asks of PATCH /v1/issues/{ref} (issueWriter) */
const mayEdit = computed(() => access.can('notes.send') && access.can('topics.manage') && !props.issue.archived_at)

function open(field: IssueField) {
  if (!mayEdit.value) return
  const from = issueFieldText(props.issue[field])
  edits[field] = { text: from, from }
}
/* a link in the value opens, a selection stays; any other click edits */
function onView(ev: MouseEvent, field: IssueField) {
  if ((ev.target as Element).closest('a, button') || window.getSelection()?.type === 'Range') return
  open(field)
}

/* An input closes once the pointer is up: the value may be of another height,
   and the click that left the input would land beside its target. */
let pressed = false
const listeners = new AbortController()
onMounted(() => {
  const opts = { capture: true, signal: listeners.signal }
  document.addEventListener('pointerdown', () => { pressed = true }, opts)
  for (const up of ['pointerup', 'pointercancel']) document.addEventListener(up, () => { pressed = false }, opts)
})
function close(field: IssueField) {
  const done = () => { delete edits[field] }
  if (pressed) document.addEventListener('pointerup', () => setTimeout(done, 0), { once: true, capture: true })
  else done()
}
const hasFocus = (field: IssueField) => Boolean(document.activeElement?.closest(`[data-field=${field}] .is-open`))

/* one save of a field at a time; what was typed meanwhile goes after it */
async function commit(field: IssueField, leave = false) {
  const e = edits[field]
  if (!e || e.sent !== undefined) return
  const value = issueFieldText(e.text)
  if (value !== e.from) {
    e.sent = value
    e.failed = !(await props.save(props.issue.key, field, value, e.from).catch(() => false))
    e.sent = undefined
    if (e.failed) return emit('failed')
    e.from = value
  }
  if (!leave && hasFocus(field)) return
  if (issueFieldText(e.text) === e.from) close(field)
  else await commit(field)
}
/* the submit key: saved, and the keyboard is back on the value */
async function submit(field: IssueField) {
  await commit(field, true)
  await nextTick()
  document.getElementById(`${uid}-${field}-v`)?.focus()
}

onBeforeUnmount(() => {
  listeners.abort()
  for (const field of ISSUE_FIELDS) {
    const e = edits[field]
    delete edits[field] /* the input's own focusout comes next: nothing left to save */
    if (e && issueFieldText(e.text) !== (e.sent ?? e.from)) void props.save(props.issue.key, field, issueFieldText(e.text), e.from)
  }
})
</script>

<style scoped>
.issue-fields { display: flex; flex-direction: column; gap: 6px; margin: 0; min-width: 0; }
/* a value that needs the width takes a line of its own; "to be defined" stays beside its name */
.issue-fields__row { display: flex; flex-wrap: wrap; align-items: baseline; gap: 2px 10px; min-width: 0; }
.issue-fields dt { flex: 0 1 10rem; font-size: 0.8125rem; color: var(--color-muted); }
.issue-fields dd { flex: 1 1 16rem; min-width: 0; margin: 0; overflow-wrap: anywhere; }
.issue-fields .is-unset { flex-basis: 6rem; font-size: 0.8125rem; color: var(--color-muted); }
.issue-fields__view { min-height: 1.5rem; border-radius: var(--radius-sm); cursor: text; }
.issue-fields__view:hover { background: var(--color-bg-2); }
.issue-fields__error { margin: 4px 0 0; font-size: 0.8125rem; color: var(--color-danger); }
</style>
