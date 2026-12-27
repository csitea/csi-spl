<!-- SPL-9793 (owner HUM-10, t1 4e487bde msg a46665ca: "apply the same style for
     the title of the issue, which is for the title of the topics"): the open
     issue's title. Its look is .topic-heading__title (main.css), the open
     discussion's, 2 lines at most; no second copy of it here.
     A text area cannot cut its text with an ellipsis, so the drawn title is the
     span, and the field lies over it, see-through until it has the focus. With
     the focus the whole title shows, so the field is as high as its text. -->
<template>
  <label class="issue-title" :title="value || undefined">
    <span class="topic-heading__title issue-title__box" :class="{ 'is-whole': whole }">
      <textarea
        ref="el"
        class="issue-title__in"
        data-test="issues-detail-title"
        rows="1"
        enterkeyhint="done"
        :value="value"
        :placeholder="t('issues.title_placeholder')"
        :aria-label="t('issues.title_placeholder')"
        @beforeinput="onBefore"
        @input="onInput"
        @change="commit"
        @focus="onFocus"
        @blur="onBlur"
      />
      <span class="issue-title__text" :class="{ 'issue-title__text--none': !value }" aria-hidden="true">{{ value || t('issues.title_placeholder') }}</span>
    </span>
  </label>
</template>

<script setup lang="ts">
defineProps<{ value: string }>()
/* the field's own events, as a one-line input sends them */
const emit = defineEmits<{ input: [ev: Event], change: [ev: Event] }>()
const { t } = useI18n({ useScope: 'global' })
const el = ref<HTMLTextAreaElement | null>(null)
const whole = ref(false)
let cut: ReturnType<typeof setTimeout> | undefined
/* the text Enter has saved: the browser's own change event follows on leaving */
let sent: string | null = null

function commit(ev: Event) {
  const { value } = ev.target as HTMLTextAreaElement
  if (value === sent) return
  sent = value
  emit('change', ev)
}
/* a title is one line: Enter saves it and the focus stays, as in an input */
function onBefore(ev: Event) {
  if ((ev as InputEvent).inputType !== 'insertLineBreak') return
  ev.preventDefault()
  commit(ev)
}
function onInput(ev: Event) {
  const box = ev.target as HTMLTextAreaElement
  if (box.value.includes('\n')) { /* pasted lines */
    const at = box.selectionStart
    box.value = box.value.replace(/\n/g, ' ')
    box.setSelectionRange(at, at)
  }
  sent = null
  emit('input', ev)
}
function onFocus() {
  clearTimeout(cut)
  whole.value = true
}
/* cut again only after the press that took the focus has ended: a long title
   shrinking under it would move the pressed control away from the pointer */
function onBlur() {
  cut = setTimeout(() => { whole.value = false }, 300)
}
onBeforeUnmount(() => clearTimeout(cut))
defineExpose({ focus: () => el.value?.focus() })
</script>

<style scoped>
.issue-title { display: grid; align-content: center; flex: 1 1 0; min-width: 0; cursor: text; }
.issue-title__box { position: relative; }
.issue-title__in {
  --focus-ring: var(--color-on-accent);
  --focus-offset: calc(-1 * var(--focus-ring-w));
  position: absolute;
  inset: 0;
  box-sizing: border-box;
  width: 100%;
  height: 100%;
  margin: 0;
  padding: inherit;
  border: 0;
  background: none;
  color: inherit;
  font: inherit;
  overflow: hidden;
  overflow-wrap: anywhere;
  resize: none;
  opacity: 0;
}
.issue-title__in:focus { opacity: 1; }
.issue-title__in:focus + .issue-title__text { visibility: hidden; }
.issue-title__in::placeholder { color: inherit; opacity: 1; font-style: italic; }
.issue-title__text--none { font-style: italic; }
/* while it is edited the drawn text breaks where the field's does */
.is-whole > .issue-title__text { white-space: pre-wrap; }
/* the issue modal's heading keeps its size (issues-06); a phone has the discussion's */
@media (min-width: 821px) {
  .issue-title__box { font-size: 1.25rem; font-weight: 600; }
}
@media (max-width: 820px) {
  .issue-title { min-height: var(--tap, 44px); }
}
</style>
