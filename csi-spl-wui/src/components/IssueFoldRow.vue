<!-- SPL-9794 (owner HUM-10, t1 4e487bde, msg 136a81ae: "on mobile, the
     description collapsible the same way it is on the desktop ... place the
     controls for collapsing in a different place, in a way which is the best
     practice for this type of UI on mobile. Have the same collapsible buttons
     for the attributes"): a phone's fold control is the part's heading row
     itself, the disclosure pattern of a mobile accordion. The whole row is
     the button, 44 px high: the name at its start, the triangle at its end,
     pointing up while the part is open (it folds up) and down while it is
     folded, as the Attachments heading's does (IssueFoldToggle). The state
     is useIssueFolds' `phoneFolded`. The name is the slot. Enter stays
     the button's: on a phone the page's list keys (useIssueKeys) would take
     it to open the cursor's issue. -->
<template>
  <h3 class="issue-fold-row">
    <button
      type="button"
      class="issue-fold-row__btn"
      :data-test="'issues-foldrow-' + part"
      :aria-expanded="collapsed ? 'false' : 'true'"
      :aria-controls="controls"
      @click="emit('toggle', part)"
      @keydown.enter.stop
    >
      <span :id="nameId" class="issue-fold-row__name"><slot /></span>
      <span class="issue-fold-row__tri" :class="{ 'issue-fold-row__tri--down': collapsed }" aria-hidden="true" />
    </button>
  </h3>
</template>

<script setup lang="ts">
import type { IssueFold } from '~/composables/useIssueFolds'

defineProps<{ part: IssueFold, collapsed: boolean, controls: string, nameId?: string }>()
const emit = defineEmits<{ toggle: [part: IssueFold] }>()
</script>

<style scoped>
.issue-fold-row { margin: 0; font-size: 0.875rem; }
.issue-fold-row__btn {
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 8px;
  width: 100%;
  min-height: var(--tap, 44px);
  padding: 0;
  border: 0;
  background: none;
  color: var(--color-fg);
  font: inherit;
  text-align: start;
  cursor: pointer;
}
.issue-fold-row__name { min-width: 0; overflow-wrap: anywhere; }
/* a triangle of borders, as the panes' (.pane-collapse__tri) */
.issue-fold-row__tri {
  flex: 0 0 auto;
  width: 0;
  height: 0;
  margin-inline-end: 8px;
  border-inline: 6px solid transparent;
  border-block-end: 8px solid currentColor;
}
.issue-fold-row__tri--down { border-block-end: 0; border-block-start: 8px solid currentColor; }
</style>
