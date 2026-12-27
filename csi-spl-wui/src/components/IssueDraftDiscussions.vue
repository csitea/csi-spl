<!-- SPL-9548: the Discussions block of a phone's new-issue form. The form goes
     on without it: with Lazy, its script failing to load reloaded the page and
     the typed issue was lost. -->
<template>
  <Block :model-value="modelValue" :default-discussion="defaultDiscussion" @update:model-value="emit('update:modelValue', $event)" />
</template>

<script setup lang="ts">
import { quietChunk } from '~/utils/chunk-reload'

/* not defineModel: its helper would join the first-load JS */
defineProps<{
  /** the refs the new issue will link (topic ids, short ids) */
  modelValue?: string[]
  defaultDiscussion?: string
}>()
const emit = defineEmits<{ 'update:modelValue': [value: string[]] }>()

const Block = defineAsyncComponent(async () => (await quietChunk(import('~/components/IssueDiscussions.vue')))?.default ?? { render: () => null })
</script>
