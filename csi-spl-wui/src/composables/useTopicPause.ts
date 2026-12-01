/*
 * Spec 179 row B6 (SPL-6969): one topic's pause for a view (PausedBadge,
 * TopicPauseControl, the pane's notice, a topic card's menu). The value is
 * the client's (api.topicPauseOf: a list row, a topic read, a set, a live
 * `topic_paused` frame), so nothing here reads the hub. Who may pause and
 * resume is mayPauseTopic on the opening card (3.1); the hub re-checks.
 * `offered` is false where the hub refuses whoever asks: the lobby task
 * itself and an archived topic (pauseOffered; R7 W1, W2).
 */
import { useSpoolApi } from '~/composables/useSpoolApi'
import { useLive } from '~/composables/useLive'
import { useAccessStore } from '~/stores/access'
import { useMessageEdit } from '~/composables/useMessageEdit'
import { noteError } from '~/composables/errorJournal.mjs'
import { bindPauseFrames, mayPauseTopic, pauseErrorKey, pauseOffered } from '~/utils/topic-pause.mjs'

export type TopicPause = { by: string, at: string, reason: string }

/* archivedAt: the topic's archive stamp ('' while live), when the view knows it */
export function useTopicPause(taskId: () => string, card: () => unknown, archivedAt: () => unknown = () => '') {
  const api = useSpoolApi()
  const access = useAccessStore()
  const { viewerId } = useMessageEdit()
  const { t } = useI18n({ useScope: 'global' })
  const live = useLive()
  if (import.meta.client && !api.mock) bindPauseFrames(api, live.onTopic)
  const tick = ref(0)
  const off = api.onTopicPause((id) => { if (id === taskId()) tick.value++ })
  onUnmounted(off)
  const pause = computed<TopicPause | null>(() => {
    void tick.value
    return api.topicPauseOf(taskId()) || null
  })
  const offered = computed(() => pauseOffered(taskId(), live.lobbyTaskId.value, archivedAt()))
  const allowed = computed(() => mayPauseTopic(card(), viewerId.value, access.me))
  const busy = ref(false)
  /* the last change's sentence for a role="status" line; an error keeps its line */
  const status = ref('')
  const failed = ref(false)
  async function set(paused: boolean): Promise<boolean> {
    const id = taskId()
    if (!id || busy.value) return false
    busy.value = true
    try {
      await api.setTopicPaused(id, paused)
      failed.value = false
      status.value = t(paused ? 'topic.pause.paused' : 'topic.pause.resumed')
      return true
    } catch (e) {
      failed.value = true
      status.value = t(pauseErrorKey(e))
      noteError({ source: 'topic-pause', name: 'useTopicPause', message: status.value, error: e })
      return false
    } finally {
      busy.value = false
    }
  }
  return { pause, offered, allowed, busy, status, failed, set }
}
