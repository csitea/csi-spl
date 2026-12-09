import { visitAnswer } from '~/utils/topic-visit'

/*
 * SPL-7385 (owner HUM-10, t1 4aebdaf5): the Recent tab's rows, "the last 24
 * hours' most visited topics" of this reader. One list for the page: a pane
 * that opens a topic records the open (POST /v1/me/visits) and the hub's
 * answer, the fresh list, replaces it, so the tab moves without a reload.
 */
export type RecentRow = { task_id: string, visits: number, last_at: string }

const rows = ref<RecentRow[]>([])
const loaded = ref(false)
function take(data: unknown) {
  /* the lazy client answers the rows already (spool-client-lazy.mjs recentRowsOf) */
  rows.value = Array.isArray(data) ? data as RecentRow[] : []
  loaded.value = true
}

/* a topic open answers the fresh list (utils/topic-visit.ts): the tab moves without a reload */
watch(visitAnswer, (d) => { if (d) take(d) })

/** The Recent rows and their load (GET /v1/me/visits). */
export function useRecentTopics() {
  async function load() {
    try {
      take(await useSpoolApi().tasks('recent'))
    } catch {
      loaded.value = true
    }
  }
  return { rows, loaded, load }
}
