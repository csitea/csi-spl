/*
 * Spec 186 7.1.9 (SPL-7064): a topic card menu's Free up resources and
 * Close lanes (owner HUM-10, t1 9eef3919, msg 2f513dab). One request to the
 * hub (api.setTopicFree); the box frees the agents, so the WUI only says
 * what happened, in the shell's status snackbar (TopicBulkToast through
 * useTopicBulkNotice), done or the hub's refusal. Who may is the pause's
 * (mayPauseTopic on the opening card); the hub re-checks.
 */
import { useSpoolApi } from '~/composables/useSpoolApi'
import { useTopicBulkNotice } from '~/composables/useTopicBulkNotice'
import { noteError } from '~/composables/errorJournal.mjs'
import { freeDoneKey, freeErrorKey } from '~/utils/topic-free.mjs'

export function useTopicFree(taskId: () => string) {
  const api = useSpoolApi()
  const { tell } = useTopicBulkNotice()
  const busy = ref(false)
  async function run(scope: 'all' | 'lanes'): Promise<boolean> {
    const id = taskId()
    if (!id || busy.value) return false
    busy.value = true
    try {
      await api.setTopicFree(id, scope)
      tell(freeDoneKey(scope), 1, 1)
      return true
    } catch (e) {
      const key = freeErrorKey(e)
      tell(key, 0, 1)
      noteError({ source: 'topic-free', name: 'useTopicFree', message: key, error: e })
      return false
    } finally {
      busy.value = false
    }
  }
  return { busy, run }
}
