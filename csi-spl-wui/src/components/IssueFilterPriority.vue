<!-- The Issues Priority filter (spec 039 T017e, SPL-7364): All, then 1..5.
     One component for the desktop filter row and the phone filter sheet;
     the host wraps it in its cell or its labelled sheet row. -->
<template>
  <select v-model="value" data-test="issues-filter-priority" :aria-label="t('issues.filter_priority')">
    <option value="">{{ t('issues.filter_all') }}</option>
    <option v-for="n in ISSUE_PRIORITIES" :key="n" :value="String(n)">{{ n }}</option>
  </select>
</template>

<script setup lang="ts">
import { ISSUE_PRIORITIES } from '~/utils/issues-view.mjs'

const props = defineProps<{ modelValue: string }>()
const emit = defineEmits<{ 'update:modelValue': [value: string] }>()
const { t } = useI18n({ useScope: 'global' })
/* v-model on the select itself, so it re-picks the value when its options arrive late */
const value = computed({ get: () => props.modelValue, set: (v: string) => emit('update:modelValue', v) })
</script>
