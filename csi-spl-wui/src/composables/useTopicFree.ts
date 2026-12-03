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
import { closeDoneKey, freeDoneKey, freeErrorKey } from '~/utils/topic-free-notice.mjs'
import { confirmTopicClose, type TopicCloseAct } from '~/composables/useTopicCloseAsk'
import { useMessageEdit } from '~/composables/useMessageEdit'

/*
 * Close and Discard (spec 186 7.1.9 definitions 3-4): confirmed once, then
 * one request (api.closeTopic); the topic is archived, so its opening card
 * (msgId) leaves the lists as after Archive.
 */
let cards = 0

export function useTopicFree(taskId: () => string, msgId: () => string = () => '') {
  const api = useSpoolApi()
  /* this card's name on a Close / Discard ask: the card mounts the confirm (one card may render twice) */
  const where = `card-${++cards}`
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
  const { dropEverywhere } = useMessageEdit()
  async function close(act: TopicCloseAct): Promise<boolean> {
    const id = taskId()
    if (!id || busy.value || !(await confirmTopicClose(act, 1, where))) return false
    busy.value = true
    try {
      await api.closeTopic(id, act, msgId())
      if (msgId()) dropEverywhere(msgId())
      tell(closeDoneKey(act), 1, 1)
      return true
    } catch (e) {
      const key = freeErrorKey(e)
      tell(key, 0, 1)
      noteError({ source: 'topic-free', name: 'useTopicFree.close', message: key, error: e })
      return false
    } finally {
      busy.value = false
    }
  }
  return { busy, run, close, where }
}
