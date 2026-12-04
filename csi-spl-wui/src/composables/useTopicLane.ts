/*
 * SPL-7228 (owner HUM-10, t1 6731a275, msgs fa73f592 + b255805e): a topic
 * card's "Jump to lane". When the card's desktop menu opens, the lanes are
 * read once, as Monitoring -> Lanes reads them with no ended lane (the fleet
 * route, else the workspace's own: /v1/view/me picks it), and the topic's
 * lane is picked by utils/topic-lane.mjs (live first).
 *
 *   state  'loading' until the read answers, then 'ready' (a lane to jump
 *          to), 'missing' (no lane for this topic), 'hidden' (the reader
 *          may not read lanes: /v1/view/me or the hub's 403) or 'error'
 *          (the read failed). The menu lists the entry in every state
 *          (CLE-77891: the same entries for every viewer), usable only
 *          when 'ready', else disabled with its reason (utils/topic-lane.mjs).
 *   link   the Lanes page's deep link to that row (?lane=<id@box>).
 *
 * The gate and the lanes code (utils/read-gates.mjs, monitoring-lanes.mjs)
 * load on demand, in utils/topic-lane.mjs readTopicLane, never from here: an
 * import named in this file would put the lanes page's keys in the first
 * screen's catalogue (ci_home_gzip_kb).
 */
import { useSpoolApi } from '~/composables/useSpoolApi'
import { useOperatorPane } from '~/stores/operator-pane'
import { useAccessStore } from '~/stores/access'
import { readTopicLane } from '~/utils/topic-lane.mjs'

export type TopicLaneState = 'loading' | 'ready' | 'missing' | 'hidden' | 'error'
type LanesApi = { getFleetLanes: (own?: boolean, ended?: string) => Promise<unknown> }
type LaneLink = { path: string, query: Record<string, string> }

export function useTopicLane() {
  const state = ref<TopicLaneState>('loading')
  const link = ref<LaneLink | null>(null)
  const api = useSpoolApi() as unknown as LanesApi
  const operator = useOperatorPane()
  const access = useAccessStore()

  /** Read the lanes and pick the topic's; '' (not a topic card) leaves it hidden. */
  async function probe(taskId: string) {
    if (!taskId) {
      state.value = 'hidden'
      return
    }
    state.value = 'loading'
    try {
      const got = await readTopicLane(api, access, operator.visible, taskId)
      link.value = got.link
      state.value = got.state
    } catch (e) {
      state.value = (e as { status?: number })?.status === 403 ? 'hidden' : 'error'
    }
  }
  return { state, link, probe }
}
