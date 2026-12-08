<!-- The Issues Deadline filter (spec 039 T017e, SPL-7364; owner, topic
     778ad161): the calendar control, YYYY-MM-DD HH:MM; issues due on or
     before that minute. One component for the desktop filter row and the
     phone filter sheet; the host keeps the labelled group around it. -->
<template>
  <DeadlinePicker
    :model-value="modelValue"
    :label="t('issues.field_deadline')"
    test-id="issues-filter-deadline-date"
    time-test-id="issues-filter-deadline-time"
    default-time="23:59"
    @update:model-value="emit('update:modelValue', $event)"
  />
</template>

<script setup lang="ts">
defineProps<{ modelValue: string }>()
const emit = defineEmits<{ 'update:modelValue': [value: string] }>()
const { t } = useI18n({ useScope: 'global' })
</script>
