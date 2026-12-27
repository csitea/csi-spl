/*
 * SPL-9447 (owner HUM-10, t1 5d3f3e22 msg 68d36b37): the selection bar's Mark
 * as read, over every ticked discussion, "Select all matching" included. One
 * with nothing new is left as it is and counted as skipped, never a failure
 * (as Pause does, useTopicBulkPause.ts); one whose reply total cannot be read
 * stays ticked and is named on the result line. SPL-9743 (owner HUM-10, t1
 * 894d83a8 msg 089cac8a): the bar's first button, always on screen (`first`).
 */
import type { useSpoolApi } from '~/composables/useSpoolApi'
import { useMessageEdit } from '~/composables/useMessageEdit'
import { useTopicBulkNotice } from '~/composables/useTopicBulkNotice'
import { useTopicSelect } from '~/composables/useTopicSelect'
import type { TopicSelectAction } from '~/stores/topicSelect'

/** The bar's Mark as read action (registered by useTopicBulkActions). */
export function useTopicBulkRead(api: ReturnType<typeof useSpoolApi>): TopicSelectAction {
  const { runEach, store } = useTopicSelect()
  const { viewerId } = useMessageEdit()
  const { tell } = useTopicBulkNotice()

  async function run(): Promise<boolean> {
    const total = store.count
    const { markTopicsRead, planReads } = await import('~/utils/topic-mark-read')
    const plan = await planReads(api, [...store.picks], viewerId.value)
    const out = await runEach(async (p) => {
      if (!plan.has(p.task_id)) throw Object.assign(new Error('no such topic'), { status: 404, token: 'not_found' })
    })
    const reads = [...plan.values()].filter((r) => r !== null)
    markTopicsRead(api, reads)
    const skipped = plan.size - reads.length
    if (store.result) store.result = { ...store.result, done: reads.length, skipped }
    if (!out.failed.length) {
      tell('topic_select.bulk.marked_read', reads.length, total, skipped)
      return true
    }
    store.picks = store.picks.filter((p) => !plan.has(p.task_id))
    return false
  }
  return { id: 'read', icon: 'check', labelKey: 'sidebar.row_menu.mark_read', local: true, issues: true, first: true, run }
}
