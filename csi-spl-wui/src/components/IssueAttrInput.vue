<!-- SPL-9355 (spec 135 section 14.6, rows P2-06b and P2-06c): one required attribute
     of a new issue, named as on the open issue (IssueFields); there, `labelledby`
     is the id of the name already shown, and the input takes the focus. The type
     is a pick, the hub takes three words; the others are text with the @ picker,
     as the description. `required` marks the label and the input. -->
<template>
  <div class="issue-attr mention-anchor" :class="{ 'issue-attr--open': labelledby }">
    <label v-if="!labelledby" :for="id" :class="{ 'issue-attr__req': required }">{{ t(`issues.field_${field}`) }}</label>
    <select v-if="field === 'attr_type'" :id="id" ref="area" :data-test="testId" :aria-labelledby="labelledby" :value="modelValue" @keydown.stop @change="emit('update:modelValue', ($event.target as HTMLSelectElement).value)">
      <option value="">{{ t('issues.field_unset') }}</option>
      <option v-for="v in ISSUE_TYPES" :key="v" :value="v">{{ v }}</option>
    </select>
    <template v-else>
      <textarea
        :id="id"
        ref="area"
        v-model="text"
        :data-test="testId"
        :aria-labelledby="labelledby"
        :required="required"
        rows="2"
        dir="auto"
        @input="emit('update:modelValue', mp.encode(text)); mp.sync()"
        @click="mp.sync"
        @keyup="mp.sync"
        @keydown="mp.onKeydown($event) || onSubmitKey($event, () => emit('submit'))"
        @blur="mp.close()"
      />
      <MentionList :picker="mp" />
    </template>
  </div>
</template>

<script setup lang="ts">
import { useSubmitKey } from '~/composables/useSubmitKey'
import { useMentionPicker } from '~/composables/useMentionPicker'
import { ISSUE_TYPES } from '~/utils/issue-attrs'
import type { IssueField } from '~/utils/issues.mjs'

const props = defineProps<{ field: IssueField, modelValue: string, labelledby?: string, required?: boolean }>()
const emit = defineEmits<{ 'update:modelValue': [value: string], submit: [] }>()
const { t } = useI18n({ useScope: 'global' })
const { onKeydown: onSubmitKey } = useSubmitKey()
const id = useId()
const testId = `issues-${props.labelledby ? 'edit' : 'new'}-${props.field}`
const area = ref<HTMLTextAreaElement | null>(null)
const text = ref('')
const mp = useMentionPicker({ text, el: area, onPick: (v) => emit('update:modelValue', mp.encode(v)) })
text.value = mp.decode(props.modelValue)
onMounted(() => { if (props.labelledby) area.value?.focus() })
</script>

<style scoped>
.issue-attr { position: relative; display: flex; flex-direction: column; gap: 4px; min-width: 0; }
.issue-attr label { font-size: 0.8125rem; color: var(--color-muted); }
.issue-attr__req::after { content: ' *'; color: var(--color-danger); }
.issue-attr textarea, .issue-attr select {
  width: 100%;
  min-width: 0;
  box-sizing: border-box;
  padding: 6px 8px;
  border: 1px solid var(--color-border);
  border-radius: var(--radius-sm);
  background: var(--color-bg-2);
  color: var(--color-fg);
  font: inherit;
  resize: vertical;
}
@supports (field-sizing: content) {
  .issue-attr--open textarea { max-height: 20rem; field-sizing: content; }
}
/* a phone: one line, growing with the text where the browser can */
@media (max-width: 820px) {
  .issue-attr textarea { height: 2.5rem; }
  @supports (field-sizing: content) {
    .issue-attr textarea { height: auto; min-height: 2.5rem; max-height: 12rem; field-sizing: content; }
  }
}
</style>
