<!-- SPL-9423 (owner HUM-10, t1 c9da6a6a, msg 86d2312b: "as well as deadline
     as well as all of the single settable attribute values"): the bulk bar's
     Deadline, in the page's one picker. The row's own deadline field
     (DeadlinePicker) picks the date and time; Set puts it on every checked
     row, No deadline clears it on all. `pick` carries the hub's RFC 3339
     UTC, '' for none. -->
<template>
  <div class="issues-bulk-dl" data-test="issues-bulk-deadline">
    <DeadlinePicker
      v-model="local"
      :label="t('issues.field_deadline')"
      test-id="issues-bulk-deadline-input"
      time-test-id="issues-bulk-deadline-time"
      @draft="typed = $event"
    />
    <div class="issues-bulk-dl__acts">
      <button type="button" class="btn" data-test="issues-bulk-deadline-set" :disabled="!valid" @click="emit('pick', valid)">{{ t('issues_crud.set_deadline') }}</button>
      <button type="button" class="btn ghost" data-test="issues-bulk-deadline-clear" @click="emit('pick', '')">{{ t('issues_bulk.no_deadline') }}</button>
    </div>
  </div>
</template>

<script setup lang="ts">
import { localInputToDeadline } from '~/utils/issues-view.mjs'

const emit = defineEmits<{ (e: 'pick', value: string): void }>()
const { t } = useI18n({ useScope: 'global' })
const local = ref('')
/* what the field shows now, typed or picked, so Set needs no Enter first */
const typed = ref('')
/* the RFC 3339 of a complete local date and time, '' while there is none */
const valid = computed(() => localInputToDeadline(typed.value) || '')
</script>

<style scoped>
.issues-bulk-dl { display: flex; flex-direction: column; gap: 8px; padding: 8px; }
.issues-bulk-dl__acts { display: flex; gap: 8px; flex-wrap: wrap; }
</style>
