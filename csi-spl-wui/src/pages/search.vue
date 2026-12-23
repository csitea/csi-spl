<!-- SPL-6675 (owner HUM-10, t1 bcfd15e1 msg b996a06b): "there MUST NOT BE any
     universal search separate page - it MUST be triggerable only from an
     actual search from the omnibox". The results are the search panel
     (components/SearchPanel.vue) beside whatever page is open; this route is
     no page any more. A /search?q=… link (a copied search, a bookmark)
     opens that panel on the home page. SPL-9203: the search goes along in
     the address (/?q=…, composables/useSearchUrl.ts). -->
<template>
  <div class="feed-col" data-test="search-redirect" />
</template>

<script setup lang="ts">
import { useSearchStore } from '~/stores/search'
import { queryWithSearch, searchOfQuery } from '~/utils/search-url'

const route = useRoute()
const localePath = useLocalePath()
const search = useSearchStore()

onMounted(() => {
  const ask = searchOfQuery(route.query)
  search.openPanel(ask?.q ?? '', ask?.sort ?? '')
  void navigateTo({ path: localePath('/'), query: queryWithSearch({}, ask) }, { replace: true })
})
</script>
