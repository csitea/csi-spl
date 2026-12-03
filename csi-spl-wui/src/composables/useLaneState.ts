import type { Ref } from 'vue'
import { laneDiscussionLanes } from '~/utils/monitoring-lanes.mjs'

/**
 * Spec 179 3.4 (SPL-7196; owner HUM-10, t1 8ed88c16: the status "available
 * to be changed from the status"; poll f2c4a1ff = A): a lane's State cell
 * sets paused <-> live. That is the discussion's Pause or Resume (PUT /
 * DELETE /v1/topics/{id}/pause, the hub stops or resumes every lane of the
 * discussion), so the confirm names the discussion and the lanes it moves.
 * The result shows on the prio note line; the table is read again.
 */
type StateLane = { discussion: string, topicTitle: string, topicId: string, state: string }
type StateApi = { setTopicPaused: (taskId: string, paused: boolean) => Promise<unknown> }
type StateOpts = {
  api: () => StateApi
  t: (key: string, params?: Record<string, unknown>) => string
  lanes: () => StateLane[]
  note: Ref<string>
  failed: Ref<boolean>
  refresh: () => void
}
type StateAsk = { discussion: string, topic: string, n: number, paused: boolean }

export function useLaneState(o: StateOpts) {
  const ask = ref<StateAsk | null>(null)
  const busy = ref(false)
  const error = ref('')
  /** the select's change: ask first; the select shows the row's state until the hub answers */
  function askState(l: StateLane, el: HTMLSelectElement) {
    const paused = el.value === 'paused'
    el.value = l.state
    if (paused === (l.state === 'paused') || !l.discussion) return
    error.value = ''
    ask.value = { discussion: l.discussion, topic: l.topicTitle || l.topicId || l.discussion, n: laneDiscussionLanes(o.lanes(), l.discussion), paused }
  }
  function cancel(open: boolean) {
    if (!open && !busy.value) ask.value = null
  }
  async function confirm() {
    const a = ask.value
    if (!a || busy.value) return
    busy.value = true
    try {
      await o.api().setTopicPaused(a.discussion, a.paused)
      o.failed.value = false
      o.note.value = o.t(a.paused ? 'monitoring.lanes.state_saved_paused' : 'monitoring.lanes.state_saved_live', { topic: a.topic })
      ask.value = null
      o.refresh()
    } catch (e) {
      error.value = o.t('monitoring.lanes.state_failed', { token: String((e as { token?: string })?.token || (e as { status?: number })?.status || '') })
    } finally {
      busy.value = false
    }
  }
  return { stateAsk: ask, stateBusy: busy, stateError: error, askState, cancelState: cancel, confirmState: confirm }
}
