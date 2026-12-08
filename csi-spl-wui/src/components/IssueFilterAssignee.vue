<!-- The Issues Assignee filter (spec 039 T017e, SPL-7364): All, Me,
     Unassigned, then the people. SPL-2213: a keyboard drop box - type,
     Up / Down, Enter. mode="row" keeps the filter row's width class and the
     hover title; mode="sheet" makes each row a full tap target tall. -->
<template>
  <PersonPicker
    :model-value="modelValue"
    :input-class="mode === 'row' ? 'issues-filter-assignee' : undefined"
    test="issues-filter-assignee"
    option-test="issues-filter-assignee-opt"
    :tall="mode === 'sheet'"
    :label="t('issues.filter_assignee')"
    :title="mode === 'row' ? title : undefined"
    :options="[{ id: '', label: t('issues.filter_all') }, { id: 'me', label: t('issues.filter_me') }, { id: 'none', label: t('issues.filter_unassigned') }, ...people]"
    @update:model-value="emit('update:modelValue', $event)"
  />
</template>

<script setup lang="ts">
defineProps<{
  modelValue: string
  /** row: the desktop filter row; sheet: the phone filter sheet */
  mode: 'row' | 'sheet'
  /** the people to pick from, after All / Me / Unassigned */
  people: { id: string, label: string, group?: string }[]
  /** row mode: the hover text naming the current pick */
  title?: string
}>()
const emit = defineEmits<{ 'update:modelValue': [value: string] }>()
const { t } = useI18n({ useScope: 'global' })
</script>
