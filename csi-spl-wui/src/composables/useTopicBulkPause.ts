/*
 * SPL-8280 (owner HUM-10, csitea 410b14d2, msg 998212aa: "add the pause
 * topic button in this view"; spec 179 6.3): the selection bar's Pause,
 * after Archive. It pauses the agents of every ticked topic with the call
 * of the open topic's button (TopicPauseControl.vue): PUT
 * /v1/topics/{task_id}/pause, no reason, one per topic, a few at once
 * (useTopicSelect runEach: the bar's progress and result lines). While
 * every ticked topic is known paused (the client's pause cache), the
 * button reads Resume and resumes them (DELETE).
 *
 * The single button's rules hold per topic (3.1; R7 W1, W2 of SPL-6969),
 * on its opening card as Archive reads it: the lobby task, an archived
 * topic, one already in the wanted state and one the archive setting does
 * not let the viewer pause are skipped and counted, never failures
 * (bulkPauseSkip). The hub re-checks every write; a 409 lobby_task or
 * topic_archived it answers is a skip too.
 */
import { computed, getCurrentScope, onScopeDispose, ref } from 'vue'
import type { useSpoolApi } from '~/composables/useSpoolApi'
import { useTopicSelect } from '~/composables/useTopicSelect'
import { useTopicBulkNotice } from '~/composables/useTopicBulkNotice'
import { useMessageEdit } from '~/composables/useMessageEdit'
import { useLive } from '~/composables/useLive'
import { useAccessStore } from '~/stores/access'
import type { TopicPick, TopicSelectAction } from '~/stores/topicSelect'
import { openingCardId } from '~/utils/topic-archive.mjs'
import { bulkPauseMode, bulkPauseSkip, bulkPauseSkipError, mayPauseTopic } from '~/utils/topic-pause.mjs'

/** The bar's Pause / Resume action (registered by useTopicBulkActions, after Archive). */
export function useTopicBulkPause(api: ReturnType<typeof useSpoolApi>): TopicSelectAction {
  const { runEach, store } = useTopicSelect()
  const access = useAccessStore()
  const { viewerId } = useMessageEdit()
  const live = useLive()
  const { tell } = useTopicBulkNotice()
  /* the pause cache is no ref: its listener re-reads the mode */
  const tick = ref(0)
  const off = api.onTopicPause(() => { tick.value++ })
  if (getCurrentScope()) onScopeDispose(off)
  const mode = computed(() => {
    void tick.value
    return bulkPauseMode(store.picks.map((p) => Boolean(api.topicPauseOf(p.task_id))))
  })

  /** one ticked topic: skipped (counted in `skipped`) or paused / resumed; a refusal throws */
  async function one(p: TopicPick, pausing: boolean, skipped: Set<string>) {
    const page = await api.getTopic(p.task_id, { limit: 30 })
    const id = openingCardId(page?.messages, '')
    const card = (page?.messages || []).find((m) => String(m?.msg_id || '') === id)
    if (!card) throw Object.assign(new Error('no such topic'), { status: 404, token: 'not_found' })
    const skip = bulkPauseSkip({
      taskId: p.task_id,
      lobbyTaskId: live.lobbyTaskId.value,
      archivedAt: page?.archived_at || (card as { archived_at?: string }).archived_at || '',
      paused: Boolean(api.topicPauseOf(p.task_id)),
      allowed: mayPauseTopic(card, viewerId.value, access.me),
      pausing,
    })
    if (skip) {
      skipped.add(p.task_id)
      return
    }
    try {
      await api.setTopicPaused(p.task_id, pausing)
    } catch (e) {
      if (!bulkPauseSkipError(e)) throw e
      skipped.add(p.task_id)
    }
  }
  /** every ticked topic; no refusal: the snackbar counts it, else the refused stay ticked (result line) */
  async function run(): Promise<boolean> {
    const pausing = mode.value === 'pause'
    const total = store.count
    const skipped = new Set<string>()
    const out = await runEach((p) => one(p, pausing, skipped))
    const done = out.done.length - skipped.size
    if (store.result) store.result = { ...store.result, done, skipped: skipped.size }
    if (!out.failed.length) {
      tell(pausing ? 'topic_select.bulk.paused' : 'topic_select.bulk.resumed', done, total, skipped.size)
      return true
    }
    const keep = new Set(out.failed.map((f) => f.key))
    store.picks = store.picks.filter((p) => keep.has(p.task_id))
    return false
  }
  /* the label and icon follow the selection: the bar reads them through the store's reactive copy */
  return {
    id: 'pause',
    get icon() { return mode.value === 'resume' ? 'play' : 'pause' },
    get labelKey() { return mode.value === 'resume' ? 'topic_select.bulk.resume' : 'topic_select.bulk.pause' },
    local: true,
    run,
  }
}
