<!-- SPL-9230: one collapse control of the issue dialog (composables/
     useIssueFolds.ts): the spec 050 triangle (.pane-collapse, main.css) with
     the glyph of the part it folds, in the dialog's header. The triangle
     points the way the part moves, as the panes' do: the description up, the
     fields and the buttons to the end; back again while collapsed. The
     Attachments section (SPL-9233) has it in its own heading and folds up. -->
<template>
  <button
    type="button"
    class="pane-collapse issue-fold"
    :class="[collapsed === toEnd ? 'pane-collapse--point-start' : 'pane-collapse--point-end', { 'issue-fold--collapsed': collapsed, 'issue-fold--up': !toEnd }]"
    :data-test="'issues-fold-' + part"
    :aria-expanded="collapsed ? 'false' : 'true'"
    :aria-controls="'issues-part-' + part"
    :aria-label="label"
    :title="label"
    @click="emit('toggle', part)"
  >
    <UiIcon :name="ICON[part]" :size="16" />
    <span class="pane-collapse__tri" aria-hidden="true" />
  </button>
</template>

<script setup lang="ts">
import type { UiIconName } from '@/utils/uiIcons'
import type { IssueFold } from '~/composables/useIssueFolds'

const props = defineProps<{ part: IssueFold, collapsed: boolean }>()
const emit = defineEmits<{ toggle: [part: IssueFold] }>()
const { t } = useI18n({ useScope: 'global' })

const ICON: Record<IssueFold, UiIconName> = { desc: 'file-text', fields: 'list', actions: 'more', files: 'folder' }
const toEnd = computed(() => props.part === 'fields' || props.part === 'actions')
const label = computed(() => t(`issues_view.${props.collapsed ? 'expand' : 'collapse'}_${props.part}`))
</script>

<style scoped>
/* in the header's row, not at a pane's bottom corner; the size of the
   buttons beside it */
.issue-fold { position: relative; inset: auto; flex: 0 0 auto; width: auto; min-width: 40px; height: 32px; gap: 5px; padding: 0 6px; opacity: 1; }
/* collapsed: the control is the only way back, so it is drawn as pressed out */
.issue-fold--collapsed { color: var(--color-text); background: var(--color-surface); border: 1px solid var(--color-border-strong); }
.issue-fold .pane-collapse__tri { border-block-width: 5px; }
/* the description folds up: start is turned to the top, end to the bottom */
.issue-fold--up .pane-collapse__tri { rotate: 90deg; }
.issue-fold--up .pane-collapse__tri:dir(rtl) { rotate: -90deg; }
</style>
