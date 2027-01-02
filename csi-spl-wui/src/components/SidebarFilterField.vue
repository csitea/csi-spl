<!-- SPL-10439: the quick filter above the Channels and the Direct messages
     list (ChannelSidebar.vue). Only for a list of more than 10 rows. Escape
     empties it, Enter opens the first row left; no row left: one short line. -->
<template>
  <div v-if="filterOffered(total, query)" class="sidebar-filter">
    <input
      v-model="query"
      type="search"
      class="sidebar-filter__input"
      data-testid="sidebar-filter"
      autocomplete="off"
      :placeholder="t('feed.move.filter')"
      :aria-label="t('feed.move.filter') + ': ' + list"
      @keydown.esc="query && onEscape($event)"
      @keydown.enter.prevent="$event.isComposing || emit('first')"
    >
    <p class="sidebar-filter__none muted" role="status" data-testid="sidebar-filter-none">{{ none ? t('search.no_results') : '' }}</p>
  </div>
</template>

<script setup lang="ts">
import { filterOffered } from '~/utils/sidebar-filter'

/** `list`: the list's name in words; `total`: its rows before the filter; `none`: no row is left */
defineProps<{ list: string, total: number, none: boolean }>()
const query = defineModel<string>({ required: true })
const emit = defineEmits<{ first: [] }>()
const { t } = useI18n({ useScope: 'global' })

/* an empty field leaves Escape to the page */
function onEscape(e: KeyboardEvent) {
  e.preventDefault()
  e.stopPropagation()
  query.value = ''
}
</script>

<style scoped>
.sidebar-filter { flex: none; padding: 6px 10px; }
.sidebar-filter__input {
  width: 100%;
  box-sizing: border-box;
  padding: 0.3rem 0.5rem;
  border: 1px solid var(--color-border);
  border-radius: var(--radius-sm);
  background: var(--color-bg);
  color: var(--color-fg);
  font-family: inherit;
  font-size: 0.8125rem;
}
.sidebar-filter__input:focus-visible { outline: var(--focus-ring-w) solid var(--focus-ring); outline-offset: var(--focus-offset); }
.sidebar-filter__none { margin: 0; padding: 0 6px; }
/* a phone: a 44 px target, and 16 px text so the browser does not zoom in */
@media (max-width: 820px) {
  .sidebar-filter__input { min-height: var(--tap); font-size: 1rem; }
}
</style>
