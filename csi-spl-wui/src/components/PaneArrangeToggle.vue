<!-- SPL-8708, spec 078 section 3.6 (owner HUM-10, t1 5cf02e4f, msg
     6d26728c: "there should be some kind of view swticher small control"):
     the topic pane beside the list or below it, for the view it is used in.
     One icon button in pane 3's control row; its label says what a press
     does, its icon draws the layout a press gives, aria-pressed is true while
     stacked. Desktop only: the pane rows mount it with v-if="!phone". -->
<template>
  <button
    type="button"
    class="icon-btn pane-arrange-btn"
    data-test="pane-arrange-toggle"
    :data-arrangement="arr.arrangement.value"
    :aria-pressed="arr.stacked.value ? 'true' : 'false'"
    :aria-label="label"
    :title="label"
    @click.stop="arr.toggle()"
  >
    <svg viewBox="0 0 16 16" width="16" height="16" aria-hidden="true" focusable="false">
      <rect x="1.5" y="2.5" width="13" height="11" rx="1.5" fill="none" stroke="currentColor" stroke-width="1.2" />
      <line v-if="arr.stacked.value" x1="9" y1="2.5" x2="9" y2="13.5" stroke="currentColor" stroke-width="1.2" />
      <line v-else x1="1.5" y1="8" x2="14.5" y2="8" stroke="currentColor" stroke-width="1.2" />
    </svg>
  </button>
</template>

<script setup lang="ts">
import { usePaneArrange } from '~/composables/usePaneArrange'

const { t } = useI18n({ useScope: 'global' })
const arr = usePaneArrange()
/* the action a press takes: stacked -> side, side -> stacked */
const label = computed(() => t(arr.stacked.value ? 'pane.arrange.to_side' : 'pane.arrange.to_stacked'))
</script>

<style scoped>
.pane-arrange-btn {
  display: inline-flex;
  align-items: center;
  justify-content: center;
  flex: 0 0 auto;
  color: var(--color-muted);
}
.pane-arrange-btn:hover,
.pane-arrange-btn[aria-pressed="true"] { color: var(--color-accent); }
</style>
