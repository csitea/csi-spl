/** SPL-10436: the last searches of the signed-in member in this workspace (utils/recent-searches.ts). */
import { useSearchStore } from '~/stores/search'
import { useSessionStore } from '~/stores/session'
import { useSpoolApi } from '~/composables/useSpoolApi'
import { clearRecentSearches, keepRecentSearch, recentSearches, recentSearchOwner } from '~/utils/recent-searches'

function useOwner() {
  const session = useSessionStore()
  const api = useSpoolApi()
  return computed(() => recentSearchOwner(session.claims?.t || api.tenant, session.claims?.hum))
}

/** The panel keeps each search that got an answer; a refused one (a bad query, no sign-in) is not kept. */
export function useKeepRecentSearch() {
  const search = useSearchStore()
  const owner = useOwner()
  watch([() => search.result, owner] as const, ([result, who], [, was]) => {
    /* another member or workspace: the answer on screen is not theirs */
    if (result && !(was && was !== who)) keepRecentSearch(who, search.q)
  }, { immediate: true })
}

export function useRecentSearches() {
  const owner = useOwner()
  const list = ref<string[]>([])
  watch(owner, (who) => { list.value = recentSearches(who) }, { immediate: true })
  function clear() {
    clearRecentSearches(owner.value)
    list.value = []
  }
  return { list, clear }
}
