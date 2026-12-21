<!-- SPL-8867, spec 078 section 3.6 (owner HUM-10, t1 5cf02e4f, msgs
     5b961e39, 0871962b: "the topic card msgs pane should have bene on the top
     and the topics list pane on the bottom", "there should be the
     possibility to switch those panes"): in the stacked arrangement, swap
     which pane is on top, for the view it is used in. One icon button beside
     the arrangement toggle, no text (owner poll d2a776f4, answer C); its
     label says what a press does. Renders nothing unless stacked. Desktop
     only: the pane rows mount it with v-if="!phone". -->
<template>
  <button
    v-if="arr.stacked.value"
    type="button"
    class="icon-btn pane-stack-btn"
    data-test="pane-stack-swap"
    :data-stack-order="arr.order.value"
    :aria-label="label"
    :title="label"
    @click.stop="arr.swap()"
  >
    <svg viewBox="0 0 16 16" width="16" height="16" aria-hidden="true" focusable="false">
      <path d="M5 13V3M2.5 5.5 5 3l2.5 2.5M11 3v10M8.5 10.5 11 13l2.5-2.5" fill="none" stroke="currentColor" stroke-width="1.2" stroke-linecap="round" stroke-linejoin="round" />
    </svg>
  </button>
</template>

<script setup lang="ts">
import { usePaneArrange } from '~/composables/usePaneArrange'

const { t } = useI18n({ useScope: 'global' })
const arr = usePaneArrange()
/* the action a press takes: topic on top -> list on top, and back */
const label = computed(() => t(arr.topicTop.value ? 'pane.arrange.to_list_top' : 'pane.arrange.to_topic_top'))
</script>

<style scoped>
.pane-stack-btn {
  display: inline-flex;
  align-items: center;
  justify-content: center;
  flex: 0 0 auto;
  color: var(--color-muted);
}
.pane-stack-btn:hover { color: var(--color-accent); }
</style>
