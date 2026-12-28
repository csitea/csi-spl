<!-- The small round plus of a pane header: "new topic" beside a channel's name
     (FeedHeader.vue, SPL-6883) and "new document" first in the docs page's
     bar (WorkspaceDocsPage.vue, SPL-8073, owner HUM-10, t1 3f348d54, msg
     2eefa6bc: "the add new doc should look the same as the add new topic with
     the same size"). One component, so the two cannot drift apart. The place
     (margins) is the parent's; data-test and the click fall through.
   SPL-9801: on a coloured title bar (main.css .topic-head__bar) it takes the
   bar's --bar-btn-* colours, those of the round Back button. -->
<template>
  <button type="button" class="header-plus" :aria-label="label" :title="label">
    <UiIcon name="plus" :size="11" :stroke-width="2.5" />
  </button>
</template>

<script setup lang="ts">
defineProps<{ label: string }>()
</script>

<style scoped>
/* SPL-6883: half the round + of CalendarMainView.vue (.cal-main__new, 2.5rem; icon 22 -> 11),
   the same round shape and elevation, a lighter accent fill, centred on its
   line. A phone keeps the 20 px look and a 44 px tap box.
   `white` is the lightening operand of color-mix (a tint of the theme accent,
   in every theme), not a colour of its own. */
.header-plus {
  position: relative;
  flex: 0 0 auto;
  align-self: center;
  display: inline-flex;
  align-items: center;
  justify-content: center;
  width: 1.25rem;
  height: 1.25rem;
  padding: 0;
  border: var(--bar-btn-edge, 0px) solid var(--color-on-accent);
  border-radius: 50%;
  background: var(--bar-btn-bg, color-mix(in srgb, var(--color-accent) 55%, white));
  color: var(--bar-btn-fg, var(--color-on-accent));
  cursor: pointer;
  box-shadow: 0 1px 2px rgba(0, 0, 0, 0.25);
  transition: box-shadow 0.15s ease, background-color 0.15s ease, transform 0.1s ease;
}
.header-plus:hover {
  background: var(--bar-btn-bg, color-mix(in srgb, var(--color-accent) 75%, white));
  box-shadow: 0 2px 4px rgba(0, 0, 0, 0.28);
}
.header-plus:active { transform: scale(0.96); }
/* SPL-6883 R7 W1: a light theme's --color-on-accent is near white, 1.8..2.4:1
   on the tinted fill; its --color-fg is dark: 9.4..6.9:1 on the fill and
   7.3..4.6:1 on the hover fill, above WCAG 1.4.11's 3:1 in every light theme.
   The dark theme keeps --color-on-accent (14.3:1). */
:root[data-theme^="light"] .header-plus { color: var(--bar-btn-fg, var(--color-fg)); }
@media (prefers-reduced-motion: reduce) {
  .header-plus { transition: none; }
  .header-plus:active { transform: none; }
}
@media (max-width: 820px) {
  .header-plus::before {
    content: '';
    position: absolute;
    /* from inside the edge */
    inset: calc((var(--tap, 44px) - 1.25rem) / -2 - var(--bar-btn-edge, 0px));
  }
}
</style>
