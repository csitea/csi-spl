<!-- Spec 187 4.1 (row S8, SPL-7559): the common conditions as fields (from,
     in channel, has a file, kind, status, priority, label, idle for), the
     way Outlook's rule wizard writes its conditions. "Add to the query"
     writes them as search terms (conditionTerms) the person may still edit;
     only the fields that apply to the object type are offered. -->
<template>
  <details class="sched-cond" data-test="sched-editor-conditions">
    <summary>{{ t('tasks.cond.title') }}</summary>
    <div class="sched-cond__grid">
      <label v-if="object !== 'issue'">
        <span>{{ t('tasks.cond.from') }}</span>
        <input v-model="c.from" type="text" data-test="sched-cond-from">
      </label>
      <label v-if="object !== 'issue'">
        <span>{{ t('tasks.cond.channel') }}</span>
        <input v-model="c.channel" type="text" data-test="sched-cond-channel">
      </label>
      <label v-if="object === 'message'" class="sched-cond__check">
        <input v-model="c.file" type="checkbox" data-test="sched-cond-file">
        <span>{{ t('tasks.cond.file') }}</span>
      </label>
      <label v-if="object === 'message' || object === 'topic'">
        <span>{{ t('tasks.cond.kind') }}</span>
        <input v-model="c.kind" type="text" data-test="sched-cond-kind">
      </label>
      <label v-if="object === 'issue'">
        <span>{{ t('tasks.cond.status') }}</span>
        <input v-model="c.status" type="text" data-test="sched-cond-status">
      </label>
      <label v-if="object === 'issue' || object === 'topic'">
        <span>{{ t('tasks.cond.priority') }}</span>
        <input v-model="c.priority" type="text" data-test="sched-cond-priority">
      </label>
      <label v-if="object !== 'channel'">
        <span>{{ t('tasks.cond.label') }}</span>
        <select v-model="c.label" data-test="sched-cond-label">
          <option value="">{{ t('tasks.cond.any') }}</option>
          <option v-for="l in labels" :key="l.id" :value="l.name">{{ l.name }}</option>
        </select>
      </label>
      <label v-if="object === 'topic' || object === 'issue'">
        <span>{{ t('tasks.cond.idle') }}</span>
        <input v-model="c.idle" type="text" :placeholder="t('tasks.cond.idle_hint')" data-test="sched-cond-idle">
      </label>
    </div>
    <button type="button" class="btn ghost" data-test="sched-cond-add" @click="add">{{ t('tasks.cond.add') }}</button>
  </details>
</template>

<script setup lang="ts">
import { conditionTerms } from '~/utils/scheduled-tasks.mjs'
import type { IssueLabel } from '~/utils/issues.mjs'

defineProps<{ object: string, labels: IssueLabel[] }>()
const emit = defineEmits<{ (e: 'add', terms: string): void }>()
const { t } = useI18n({ useScope: 'global' })

const blank = () => ({ from: '', channel: '', file: false, kind: '', status: '', priority: '', label: '', idle: '' })
const c = reactive(blank())

function add() {
  emit('add', conditionTerms(c))
  Object.assign(c, blank())
}
</script>

<style scoped>
.sched-cond { border: 1px dashed var(--color-border); border-radius: var(--radius-sm); padding: 4px 10px; }
.sched-cond summary { cursor: pointer; }
.sched-cond__grid { display: grid; grid-template-columns: repeat(auto-fill, minmax(min(100%, 11rem), 1fr)); gap: 8px; margin: 8px 0; }
.sched-cond__grid label { display: flex; flex-direction: column; gap: 4px; min-width: 0; }
.sched-cond__grid .sched-cond__check { flex-direction: row; align-items: center; }
.sched-cond :is(input, select) { font-size: var(--omnibox-fs); }
</style>
