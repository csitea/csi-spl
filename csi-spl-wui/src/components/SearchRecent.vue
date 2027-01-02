<!-- SPL-10436 (owner HUM-10, t1 6a249c48 msg 7c8d3706; PH-18): on a phone a
     bare search starts with the last five searches, newest first. A tap runs
     one; Clear all removes them. They live in this browser only. -->
<template>
  <section v-if="list.length" class="search-recent" data-test="search-recent" :aria-label="t('search.recent')">
    <div class="search-recent__head">
      <h3>{{ t('search.recent') }}</h3>
      <button type="button" class="search-recent__clear" data-test="search-recent-clear" @click="clear">{{ t('search.recent_clear') }}</button>
    </div>
    <ul>
      <li v-for="q in list" :key="q">
        <button type="button" class="search-recent__row" data-test="search-recent-row" @click="emit('search', q)">
          <UiIcon name="search" :size="16" />
          <span dir="auto">{{ q }}</span>
        </button>
      </li>
    </ul>
  </section>
</template>

<script setup lang="ts">
import { useRecentSearches } from '~/composables/useRecentSearches'

const emit = defineEmits<{ (e: 'search', q: string): void }>()
const { t } = useI18n({ useScope: 'global' })
const { list, clear } = useRecentSearches()
</script>

<style scoped>
.search-recent { padding: 4px 10px; font-size: 0.8125rem; }
.search-recent ul { list-style: none; padding: 0; margin: 0 0 12px; }
.search-recent__head { display: flex; align-items: center; justify-content: space-between; gap: 8px; }
.search-recent__head h3 { margin: 0; min-width: 0; font-size: inherit; overflow-wrap: anywhere; }
.search-recent button { all: unset; box-sizing: border-box; min-height: var(--tap, 44px); cursor: pointer; }
.search-recent button:focus-visible { outline: 2px solid var(--focus-ring); border-radius: var(--radius-sm); }
.search-recent .search-recent__clear { display: flex; align-items: center; flex: 0 0 auto; padding-inline: 8px; color: var(--color-accent); }
.search-recent .search-recent__row { display: flex; align-items: center; gap: 8px; inline-size: 100%; }
/* a very long search is one line; the tap still runs all of it */
.search-recent__row span { flex: 1 1 auto; min-width: 0; overflow: hidden; text-overflow: ellipsis; white-space: nowrap; }
</style>
