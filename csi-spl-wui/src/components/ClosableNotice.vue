<!-- SPL-6905 (owner HUM-10, t1 c0593572, msgs 60459fa2 and af77e50f):
     "cannot close this error msg without actually refreshing the page" -
     "it should be possible to close it from a small x on the left or right
     of the error msg based on the either windows or mac settings for the
     current user".

     The one in-page notice with a close X: the composer's "No file attached"
     and size notices, and the issue page's copies. The X is the WUI's one
     close X (UiCloseButton) at BOTH ends, exactly one renders: on the left
     with Settings -> Behaviour -> close_buttons 'mac' (the default), on the
     right with 'windows'; so the X sits in the DOM where it is drawn and Tab
     reaches it in reading order. Attributes (class, role, data-testid) fall
     through to the <p>; Esc with focus on the X closes it too. -->
<template>
  <p class="closable-notice" @keydown.esc.stop.prevent="emit('close')">
    <UiCloseButton
      side="start"
      class="closable-notice__x"
      data-testid="notice-close"
      :size="14"
      :label="t('snackbar.dismiss')"
      @click="emit('close')"
    />
    <span class="closable-notice__body"><slot /></span>
    <UiCloseButton
      side="end"
      class="closable-notice__x closable-notice__x--end"
      data-testid="notice-close"
      :size="14"
      :label="t('snackbar.dismiss')"
      @click="emit('close')"
    />
  </p>
</template>

<script setup lang="ts">
const emit = defineEmits<{ close: [] }>()
const { t } = useI18n({ useScope: 'global' })
</script>

<style scoped>
.closable-notice {
  display: flex;
  align-items: flex-start;
  gap: 6px;
}
.closable-notice__body {
  display: inline-flex;
  align-items: flex-start;
  gap: 6px;
  min-width: 0;
  flex: 1 1 auto;
}
.closable-notice__x {
  display: inline-flex;
  flex: none;
  align-items: center;
  justify-content: center;
  padding: 2px;
  border: 0;
  border-radius: var(--radius);
  background: transparent;
  color: inherit;
  cursor: pointer;
}
.closable-notice__x:hover { background: var(--color-bg-3); }
.closable-notice__x--end { margin-inline-start: auto; }
</style>
