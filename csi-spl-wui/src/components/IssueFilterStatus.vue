<!-- The Issues Status filter (spec 039 T017e, SPL-7364): one component for the
     desktop filter row (mode="row", a drop box that reads as the selects
     beside it, topic e00da93b) and the phone filter sheet (mode="sheet", one
     tappable radio chip per status). Each status keeps its hint. The per-epic
     view (SPL-7077) adds non-archived and 10-archived. Its styles stay in
     pages/issues.vue, the only page that mounts it. -->
<template>
  <div v-if="mode === 'row'" class="issues-status-dd" data-test="issues-filter-status">
    <button
      type="button"
      class="issues-status-dd__btn"
      data-test="issues-filter-status-btn"
      :aria-label="t('issues.filter_status')"
      :aria-expanded="open ? 'true' : 'false'"
      :title="statusFilterHint(status)"
      @click="emit('toggle')"
    >{{ statusFilterText(status) }}</button>
    <div v-if="open" class="issues-status-dd__list" role="listbox">
      <button type="button" class="issues-status-dd__opt" data-test="issues-filter-status-all" :aria-selected="status === '' ? 'true' : 'false'" @click="emit('pick', '')">
        {{ t('issues.filter_all') }}
      </button>
      <button
        v-if="perEpic"
        type="button"
        class="issues-status-dd__opt"
        data-test="issues-filter-status-non-archived"
        :data-value="ISSUE_STATUS_NON_ARCHIVED"
        :aria-selected="status === ISSUE_STATUS_NON_ARCHIVED ? 'true' : 'false'"
        :title="t('issues.filter_non_archived_hint')"
        @click="emit('pick', ISSUE_STATUS_NON_ARCHIVED)"
      >
        <span class="issues-status-code">{{ t('issues.filter_non_archived') }}</span>
        <span class="issues-status-tip" role="tooltip">{{ t('issues.filter_non_archived_hint') }}</span>
      </button>
      <button
        v-for="s in ISSUE_STATUSES"
        :key="s"
        type="button"
        class="issues-status-dd__opt"
        data-test="issues-filter-status-opt"
        :data-value="s"
        :aria-selected="status === s ? 'true' : 'false'"
        :title="t(statusHintKey(s))"
        @click="emit('pick', s)"
      >
        <span class="issues-status-code">{{ statusLabel(s) }}</span>
        <span class="issues-status-tip" role="tooltip">{{ t(statusHintKey(s)) }}</span>
      </button>
      <button
        v-if="perEpic"
        type="button"
        class="issues-status-dd__opt"
        data-test="issues-filter-status-opt"
        :data-value="ISSUE_STATUS_ARCHIVED"
        :aria-selected="status === ISSUE_STATUS_ARCHIVED ? 'true' : 'false'"
        :title="t(statusHintKey(ISSUE_STATUS_ARCHIVED))"
        @click="emit('pick', ISSUE_STATUS_ARCHIVED)"
      >
        <span class="issues-status-code">{{ statusLabel(ISSUE_STATUS_ARCHIVED) }}</span>
        <span class="issues-status-tip" role="tooltip">{{ t(statusHintKey(ISSUE_STATUS_ARCHIVED)) }}</span>
      </button>
    </div>
  </div>
  <!-- the status filter keeps its hints (topic e00da93b): one tappable row per status -->
  <div v-else class="issues-sheet__f" role="radiogroup" :aria-label="t('issues.filter_status')" data-test="issues-filter-status-m">
    <span>{{ t('issues.filter_status') }}</span>
    <div class="issues-sheet__st">
      <button type="button" role="radio" class="issues-chip" data-test="issues-filter-status-m-opt" data-value="" :aria-checked="status ? 'false' : 'true'" @click="emit('pick', '')">{{ t('issues.filter_all') }}</button>
      <button
        v-if="perEpic"
        type="button"
        role="radio"
        class="issues-chip"
        data-test="issues-filter-status-m-opt"
        :data-value="ISSUE_STATUS_NON_ARCHIVED"
        :aria-checked="status === ISSUE_STATUS_NON_ARCHIVED ? 'true' : 'false'"
        :title="t('issues.filter_non_archived_hint')"
        @click="emit('pick', ISSUE_STATUS_NON_ARCHIVED)"
      >{{ t('issues.filter_non_archived') }}</button>
      <button
        v-for="st in ISSUE_STATUSES"
        :key="'ms' + st"
        type="button"
        role="radio"
        class="issues-chip"
        data-test="issues-filter-status-m-opt"
        :data-value="st"
        :aria-checked="status === st ? 'true' : 'false'"
        :title="t(statusHintKey(st))"
        @click="emit('pick', st)"
      >{{ statusLabel(st) }}</button>
      <button
        v-if="perEpic"
        type="button"
        role="radio"
        class="issues-chip"
        data-test="issues-filter-status-m-opt"
        :data-value="ISSUE_STATUS_ARCHIVED"
        :aria-checked="status === ISSUE_STATUS_ARCHIVED ? 'true' : 'false'"
        :title="t(statusHintKey(ISSUE_STATUS_ARCHIVED))"
        @click="emit('pick', ISSUE_STATUS_ARCHIVED)"
      >{{ statusLabel(ISSUE_STATUS_ARCHIVED) }}</button>
    </div>
  </div>
</template>

<script setup lang="ts">
import { ISSUE_STATUSES, ISSUE_STATUS_ARCHIVED, ISSUE_STATUS_NON_ARCHIVED } from '~/utils/issues.mjs'
import { statusHintKey, statusLabel } from '~/utils/issues-view.mjs'

defineProps<{
  /** the status filter's value: '', a status, non-archived or archived */
  status: string
  /** row: the desktop filter row's drop box; sheet: the phone sheet's radio chips */
  mode: 'row' | 'sheet'
  /** the per-epic view (SPL-7077) also offers non-archived and 10-archived */
  perEpic: boolean
  /** row mode: the drop box's list is open */
  open?: boolean
}>()
const emit = defineEmits<{ pick: [status: string], toggle: [] }>()
const { t } = useI18n({ useScope: 'global' })

function statusFilterText(status: string): string {
  if (!status) return t('issues.filter_all')
  if (status === ISSUE_STATUS_NON_ARCHIVED) return t('issues.filter_non_archived')
  return statusLabel(status)
}
function statusFilterHint(status: string): string | undefined {
  if (!status) return undefined
  if (status === ISSUE_STATUS_NON_ARCHIVED) return t('issues.filter_non_archived_hint')
  return t(statusHintKey(status))
}
</script>
