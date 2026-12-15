<!-- The small +T that shows, hides and saves tags: at the left of an open
     topic's row 2 (TopicTagsBar.vue, SPL-7320 / SPL-7386) and in the docs
     page's bar (WorkspaceDocsPage.vue, SPL-8073, owner HUM-10, t1 3f348d54,
     msg 1f8f916a: "the same add tag as on the topics"). The look lives here;
     what a click does is the parent's. Title, aria-label, aria-controls, the
     test id and the click fall through. -->
<template>
  <button
    ref="el"
    type="button"
    class="tag-add"
    :class="{ 'tag-add--open': open }"
    :aria-expanded="open ? 'true' : 'false'"
  ><UiIcon name="plus" :size="10" :stroke-width="2.5" /><span aria-hidden="true">T</span></button>
</template>

<script setup lang="ts">
defineProps<{ open: boolean }>()
const el = ref<HTMLButtonElement | null>(null)
defineExpose({ focus: () => el.value?.focus() })
</script>

<style scoped>
/* SPL-7320 / SPL-7386: HeaderPlusButton.vue's fill, text colour, shadow and
   hover, as a compact pill (order 0: left of a topic's row 2); 1rem matches
   the 18 px desktop row 2 height so mounting causes zero shift. */
.tag-add {
  order: 0;
  flex-shrink: 0;
  position: relative;
  display: inline-flex;
  align-items: center;
  justify-content: center;
  gap: 1px;
  height: 1rem;
  padding: 0 6px 0 4px;
  border: 0;
  border-radius: var(--radius-pill);
  background: color-mix(in srgb, var(--color-accent) 55%, white);
  color: var(--color-on-accent);
  box-shadow: 0 1px 2px rgba(0, 0, 0, 0.25);
  cursor: pointer;
  font: inherit;
  font-size: 0.6875rem;
  font-weight: 700;
  line-height: 1;
  transition: box-shadow 0.15s ease, background-color 0.15s ease;
}
.tag-add:hover:not(:disabled),
.tag-add--open {
  background: color-mix(in srgb, var(--color-accent) 75%, white);
  box-shadow: 0 2px 4px rgba(0, 0, 0, 0.28);
}
:root[data-theme^="light"] .tag-add { color: var(--color-fg); }
@media (prefers-reduced-motion: reduce) {
  .tag-add { transition: none; }
}
.tag-add:disabled { cursor: not-allowed; opacity: 0.5; }
.tag-add:focus-visible {
  outline: var(--focus-ring-w) solid var(--focus-ring);
  outline-offset: 1px;
}
/* spec 043: it keeps its small pill; its 44 px tap box is an invisible ::before */
@media (max-width: 820px) {
  .tag-add::before {
    content: '';
    position: absolute;
    left: 50%;
    top: 50%;
    width: max(100%, var(--tap, 44px));
    height: max(100%, var(--tap, 44px));
    transform: translate(-50%, -50%);
  }
}
</style>
