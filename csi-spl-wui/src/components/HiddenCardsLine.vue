<!-- HUM-10 (owner, t1 topics 6fc56905 / 3e073a95): replies or issue comments
     this member hid by a swipe left (this device only). One thicker line
     stands where a run of them was; a tap shows them again. -->
<template>
  <button
    type="button"
    class="hidden-cards-line"
    data-testid="hidden-cards-line"
    :data-hidden-ids="ids.join(' ')"
    :aria-label="t('feed.hidden_show', { n: ids.length }, ids.length)"
    :title="t('feed.hidden_show', { n: ids.length }, ids.length)"
  >
    <span class="hidden-cards-line__bar" aria-hidden="true" />
  </button>
</template>

<script setup lang="ts">
defineProps<{ ids: string[] }>()
const { t } = useI18n({ useScope: 'global' })
</script>

<style scoped>
/* the whole strip is the tap target (a phone thumb), the bar inside it is
   what shows */
.hidden-cards-line {
  display: flex;
  align-items: center;
  width: 100%;
  min-height: 24px;
  padding: 0 12px;
  border: 0;
  background: transparent;
  cursor: pointer;
}
.hidden-cards-line__bar {
  flex: 1;
  height: 4px;
  border-radius: var(--radius-pill);
  background: var(--color-muted);
}
.hidden-cards-line:hover .hidden-cards-line__bar,
.hidden-cards-line:focus-visible .hidden-cards-line__bar { background: var(--color-accent); }
.hidden-cards-line:focus-visible { outline: 2px solid var(--color-accent); outline-offset: -2px; }
</style>
