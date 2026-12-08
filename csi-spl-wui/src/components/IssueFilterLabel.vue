<!-- The Issues Label filter (spec 039 T017e, SPL-7364): All, then the
     workspace's labels by name. One component for the desktop filter row and
     the phone filter sheet; the host wraps it in its cell or its sheet row. -->
<template>
  <select v-model="value" data-test="issues-filter-label" :aria-label="t('issues.filter_label')">
    <option value="">{{ t('issues.filter_all') }}</option>
    <option v-for="l in labels" :key="l.id" :value="l.id">{{ l.name }}</option>
  </select>
</template>

<script setup lang="ts">
import type { IssueLabel } from '~/utils/issues.mjs'

const props = defineProps<{ modelValue: string, labels: IssueLabel[] }>()
const emit = defineEmits<{ 'update:modelValue': [value: string] }>()
const { t } = useI18n({ useScope: 'global' })
/* v-model on the select itself, so it re-picks the value when its options arrive late */
const value = computed({ get: () => props.modelValue, set: (v: string) => emit('update:modelValue', v) })
</script>
