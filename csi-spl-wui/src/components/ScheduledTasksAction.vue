<!-- Spec 187 4.3 (row S8, SPL-7559): the editor's "What it does" step. A
     fixed action with its argument (move: a channel; label: one of the
     workspace's catalogue, the issues' labels, D19; set priority: 1..5;
     notify: members to mention and, D22, each matched object's assignee),
     or the agent action's prompt and the agent (D11: a pick of the
     workspace's agents; offline -> the hub picks an online one). Only the
     actions that apply to the object type are offered (4.3's table). -->
<template>
  <fieldset class="sched-act" data-test="sched-editor-does">
    <legend>{{ t('tasks.editor.step_does') }}</legend>
    <label class="sched-act__field">
      <span>{{ t('tasks.editor.action') }}</span>
      <select v-model="form.action" data-test="sched-editor-action">
        <option v-for="a in actions" :key="a" :value="a">{{ t(`tasks.action.${a}`) }}</option>
      </select>
    </label>
    <label v-if="form.action === 'move'" class="sched-act__field">
      <span>{{ t('tasks.editor.move_to') }}</span>
      <input v-model="form.channel" type="text" data-test="sched-editor-channel">
    </label>
    <label v-if="form.action === 'label'" class="sched-act__field">
      <span>{{ t('tasks.editor.label') }}</span>
      <select v-model="form.label" data-test="sched-editor-label">
        <option value="" disabled>{{ t('tasks.editor.label_pick') }}</option>
        <option v-for="l in labels" :key="l.id" :value="l.id">{{ l.name }}</option>
      </select>
    </label>
    <label v-if="form.action === 'set_priority'" class="sched-act__field">
      <span>{{ t('tasks.editor.priority') }}</span>
      <select v-model.number="form.priority" data-test="sched-editor-priority">
        <option v-for="p in 5" :key="p" :value="p">{{ t('tasks.editor.priority_n', { n: p }) }}</option>
      </select>
    </label>
    <template v-if="form.action === 'notify'">
      <label class="sched-act__field">
        <span>{{ t('tasks.editor.mention') }}</span>
        <input v-model="form.mention" type="text" :placeholder="t('tasks.editor.mention_hint')" data-test="sched-editor-mention">
      </label>
      <label class="sched-act__check">
        <input v-model="form.mentionAssignee" type="checkbox" data-test="sched-editor-mention-assignee">
        <span>{{ t('tasks.editor.mention_assignee') }}</span>
      </label>
    </template>
    <template v-if="form.action === 'agent'">
      <label class="sched-act__field">
        <span>{{ t('tasks.editor.prompt') }}</span>
        <textarea v-model="form.prompt" rows="4" :maxlength="TASK_PROMPT_MAX" data-test="sched-editor-prompt" />
      </label>
      <label class="sched-act__field">
        <span>{{ t('tasks.editor.agent') }}</span>
        <select v-model="form.agent" data-test="sched-editor-agent">
          <option value="">{{ t('tasks.editor.agent_any') }}</option>
          <option v-for="a in agentOptions" :key="a" :value="a">{{ a }}</option>
        </select>
      </label>
    </template>
  </fieldset>
</template>

<script setup lang="ts">
import { TASK_PROMPT_MAX, taskActionsFor } from '~/utils/scheduled-tasks.mjs'
import type { WritableComputedRef } from 'vue'
import type { TaskForm } from '~/utils/scheduled-tasks'
import { SCHED_TASK_FORM } from '~/utils/scheduled-tasks.mjs'
import type { IssueLabel } from '~/utils/issues.mjs'

const props = defineProps<{ labels: IssueLabel[], agents: string[] }>()
/* the editor's form (ScheduledTasksEditor provides it; R7 W1: no defineModel) */
const form = inject(SCHED_TASK_FORM) as WritableComputedRef<TaskForm>
const { t } = useI18n({ useScope: 'global' })

const actions = computed(() => taskActionsFor(form.value.object))
/* a stored agent no longer on the roster stays pickable */
const agentOptions = computed(() => [...new Set([...props.agents, ...(form.value.agent ? [form.value.agent] : [])])])

watch(actions, (list) => {
  if (!list.includes(form.value.action)) form.value.action = list[0] || 'archive'
}, { immediate: true })
</script>

<style scoped>
.sched-act { display: flex; flex-direction: column; gap: 8px; border: 1px solid var(--color-border); border-radius: var(--radius-sm); padding: 6px 12px 10px; min-width: 0; }
.sched-act :is(input, select, textarea) { font-size: var(--omnibox-fs); }
.sched-act__field { display: flex; flex-direction: column; gap: 4px; min-width: 0; }
.sched-act__field textarea { width: 100%; resize: vertical; }
.sched-act__check { display: inline-flex; align-items: center; gap: 6px; }
</style>
