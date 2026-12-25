<!-- SPL-8767 (spec 209 4.3): the place of Save as view (ViewSaveButton.vue),
     on every surface that has one. It holds the button's box from the first
     frame, so the button moves nothing when its chunk and its words arrive.
     Not suspensible: a page never waits for this button. As a Lazy component
     it kept the page before a tag page on the screen until its chunk was in. -->
<template>
  <span class="view-save-slot">
    <ViewSaveButton ref="button" :q="q" :sort="sort" :testid="testid" />
  </span>
</template>

<script setup lang="ts">
defineProps<{ q: string, sort?: string, testid: string }>()
const ViewSaveButton = defineAsyncComponent({ loader: () => import('@/components/ViewSaveButton.vue'), suspensible: false })
const button = ref<{ start: () => void } | null>(null)
defineExpose({ start: () => button.value?.start() })
</script>

<style scoped>
/* the .icon-btn box; a 44 px target on a phone */
.view-save-slot { display: inline-flex; flex: none; width: 32px; height: 32px; }
@media (max-width: 820px) {
  .view-save-slot { width: var(--tap); height: var(--tap); }
}
</style>
