import { recentRowsOf, visitTaskId } from '~/utils/recent-topics.mjs'

/*
 * SPL-7385 (owner HUM-10, t1 4aebdaf5): the Recent tab's rows, "the last 24
 * hours' most visited topics" of this reader. One list for the page: a pane
 * that opens a topic records the open (POST /v1/me/visits) and the hub's
 * answer, the fresh list, replaces it, so the tab moves without a reload.
 */
export type RecentRow = { task_id: string, visits: number, last_at: string }

const rows = ref<RecentRow[]>([])
const loaded = ref(false)
/* the same topic opened again within this window is one open (a re-render, a reconnect) */
const SAME_OPEN_MS = 2000
let lastOpen = { id: '', at: 0 }

function take(data: unknown) {
  rows.value = recentRowsOf(data) as RecentRow[]
  loaded.value = true
}

/** A pane opened this topic: count one open for the reader (never throws). */
export async function noteTopicVisit(taskId: string) {
  const id = visitTaskId(taskId)
  if (!id || !import.meta.client) return
  const now = Date.now()
  if (lastOpen.id === id && now - lastOpen.at < SAME_OPEN_MS) return
  lastOpen = { id, at: now }
  try {
    take(await useSpoolApi().recordTopicVisit(id))
  } catch { /* an open the hub missed only leaves Recent a count short */ }
}

/** The Recent rows and their load (GET /v1/me/visits). */
export function useRecentTopics() {
  async function load() {
    try {
      take(await useSpoolApi().recentTopics())
    } catch {
      loaded.value = true
    }
  }
  return { rows, loaded, load }
}
