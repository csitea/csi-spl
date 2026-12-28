<!-- SPL-6675: a bare /search opens the search panel with this help - what the
     retired /search page showed with no query: the examples and the
     operators. SPL-9802 (owner HUM-10, t1 88cf7e74 msg e8c2ed6f: "All of those
     searches should be clickable"): every row of both lists is one button that
     runs its search; a row that is only a pattern (topic:<task id>) starts it
     in the box instead. Lazy: only a bare search mounts it. -->
<template>
  <section class="search-help" data-test="search-help">
    <p class="muted">{{ t('search.help_intro') }}</p>
    <ul>
      <li v-for="ex in examples" :key="ex">
        <button type="button" class="search-help__ex" @click="pick(ex)"><code dir="ltr">/search: {{ ex }}</code></button>
      </li>
    </ul>
    <p class="muted">{{ t('search.help_operators') }}</p>
    <ul data-test="search-operator-help">
      <li v-for="row in helpRows" :key="row.op">
        <button type="button" class="search-help__ex" @click="pick(row.example)">
          <code dir="ltr">/search: {{ row.example }}</code>
          <span v-if="te(row.hintKey)" class="muted"> · {{ t(row.hintKey) }}</span>
        </button>
      </li>
    </ul>
  </section>
</template>

<script setup lang="ts">
import { useSearchStore } from '~/stores/search'
import { operatorHelpRows } from '~/utils/search.mjs'

const emit = defineEmits<{ (e: 'search', q: string): void, (e: 'begin', start: string): void }>()
const { t, te } = useI18n({ useScope: 'global' })
const search = useSearchStore()
const examples = [
  'from:CLE-07 is:task',
  '"dry run" after:7d',
  'type:robot is:online',
  'title:migration',
  'type:file ext:pdf larger:1M',
  'has:code in:#lobby',
  'type:channel name:dev',
  'type:tenant name:ops',
  'type:tenant csitea',
  'type:event fetch',
  'type:calendar',
  'status:in_progress',
]
const helpRows = computed(() => operatorHelpRows(search.operators))

/** A tap runs the search; one with a <placeholder> or no value yet has nothing to search for: its start goes in the box */
function pick(q: string) {
  if (/<[^>]*>|:$/.test(q)) emit('begin', q.replace(/<.*$/, ''))
  else emit('search', q)
}
</script>

<style scoped>
.search-help { padding: 4px 10px; font-size: 0.8125rem; }
.search-help ul { list-style: none; padding: 0; margin: 0 0 12px; }
.search-help li { margin: 4px 0; overflow-wrap: anywhere; }
.search-help code { font-family: var(--font-mono); overflow-wrap: anywhere; }
.search-help__ex {
  all: unset;
  display: block;
  box-sizing: border-box;
  inline-size: 100%;
  cursor: pointer;
  overflow-wrap: anywhere;
}
.search-help__ex code { color: var(--color-accent); text-decoration: underline; text-underline-offset: 3px; }
.search-help__ex:hover { background: var(--color-surface-hover); }
.search-help__ex:focus-visible { outline: 2px solid var(--focus-ring); border-radius: var(--radius-sm); }
@media (max-width: 820px) {
  .search-help__ex { min-height: var(--tap, 44px); padding-block: 10px; }
}
</style>
