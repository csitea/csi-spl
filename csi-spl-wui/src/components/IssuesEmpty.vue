<!-- SPL-10440: the Issues list with no row, in the sheet and in the phone's
     card list alike. A workspace with no issue says so and offers New issue to
     who may file one; a filter with no match keeps its own line. -->
<template>
  <div v-if="none" class="issues-none" data-test="issues-none">
    <p class="muted">{{ t('issues.none_yet') }}</p>
    <button v-if="!creating && access.can('notes.send')" type="button" class="btn" data-test="issues-none-new" @click="$emit('create')">{{ t('issues.new') }}</button>
  </div>
  <p v-else class="muted" data-test="issues-empty">{{ t('issues.empty') }}</p>
</template>

<script setup lang="ts">
import { useAccessStore } from '~/stores/access'

/* none: no issue and no filter; creating: the new row is open, a second start would empty it */
defineProps<{ none: boolean, creating: boolean }>()
defineEmits<{ create: [] }>()
const { t } = useI18n({ useScope: 'global' })
const access = useAccessStore()
</script>

<style scoped>
.issues-none { display: flex; flex-direction: column; align-items: flex-start; gap: 8px; padding: 4px 0; }
.issues-none p { margin: 0; }
</style>
