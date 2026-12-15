<!-- SPL-7796 (t1 14994187): 2+ topics ticked (a list's selection, kept when a
     topic opens) turn the Omnibox's send into a multicast. This line says so
     plainly, typed text or none, with one tap to clear the selection; GO then
     sends where the page says. MessageComposer places it (inside the field off
     the phone dock, a line on the dock) and styles it.

     Lazy (LazyComposerMulticastLine): its template stays out of the initial
     chunk (ci_initial_gzip_kb); it only renders while a selection is ticked.
     Its words are first-screen keys GO already uses. CSP: classes only. -->
<template>
  <p class="composer-multicast" role="status" data-test="composer-multicast" :data-count="n" :title="t('multicast.send', { n })">
    <UiIcon name="go" :size="14" />
    <span class="composer-multicast__words">{{ t('multicast.send', { n }) }}</span>
    <button
      type="button"
      class="composer-multicast__clear"
      data-test="composer-multicast-clear"
      :aria-label="t('topic_select.clear')"
      :title="t('topic_select.clear')"
      @mousedown.prevent
      @click="emit('clear')"
    ><UiIcon name="x" :size="16" /></button>
  </p>
</template>

<script setup lang="ts">
defineProps<{ n: number }>()
const emit = defineEmits<{ clear: [] }>()
const { t } = useI18n({ useScope: 'global' })
</script>
