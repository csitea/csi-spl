import { shallowRef } from 'vue'

/*
 * SPL-7385: a topic open counts for the left panel's Recent tab. The stores
 * that open topics are on the home page, so they load this module with
 * import() (owner form 90ead457 answer B) and hand it their spool client,
 * resolved before the await, where the Nuxt context still holds. The call goes
 * through the spool client's lazy half (recordTopicVisit, which also drops
 * an id that is not a topic uuid), and the hub's answer, the fresh Recent
 * list, waits here for the lazy Recent panel (useRecentTopics) to read it
 * (perf-budgets.json ci_home_gzip_kb).
 */
export const visitAnswer = shallowRef<unknown>(null)

/* the same topic opened again within this window is one open (a re-render, a reconnect) */
let last = { id: '', at: 0 }

type VisitApi = { recordTopicVisit(taskId: string): Promise<unknown> }

/** A pane opened this topic: count one open for the reader (never throws). */
export function noteTopicVisit(taskId: string, api: VisitApi): void {
  if (!import.meta.client || !taskId) return
  const now = Date.now()
  if (last.id === taskId && now - last.at < 2000) return
  last = { id: taskId, at: now }
  api.recordTopicVisit(taskId).then((d) => { if (d) visitAnswer.value = d }, () => null)
}
