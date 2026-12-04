/**
 * SPL-7228 (owner HUM-10, t1 6731a275, msgs fa73f592 + b255805e: "there
 * should be the "jump to lane" option in the right click menu of the topics
 * which will open the lanes view with the lane of the topic selected ( if it
 * exists )"): which row of Monitoring -> Lanes is a topic's lane.
 *
 * The rows are the Lanes page's own read (utils/monitoring-lanes.mjs
 * fleetLanesOf), so no hub route is added. A row belongs to the topic when
 * its topic or its discussion is the topic's task id, or its topic is the
 * spool dispatch task of it, `dispatch-<topic8>`.
 *
 * The rule when several match: a live lane first, else the first other row
 * that has an agent, each in the hub's order (newest write first). A queued
 * request has no agent yet, so it names no row the page's ?lane=<id@box>
 * deep link can select: it is not a lane to jump to.
 *
 * The menu entry: Jump to lane, right after Open (and Open parent section),
 * on a topic card's desktop menu only (the phone sheet is measured to fit
 * whole, phone-card-menu.test.mjs). It is listed in every state, as a topic
 * card's entries are (CLE-77891), usable when 'ready', else disabled with
 * its reason: 'missing' "No lane for this topic"; 'loading', 'hidden' (the
 * reader may not read lanes) and 'error' reuse the Lanes page's own words.
 *
 * Only the message menu (MessageMenu.vue, mounted on open) and its lane
 * lookup import this file; utils/msg-menu.mjs is eager and stays without it.
 * The file is on-demand for the catalogue split (utils/i18n-first-screen.mjs):
 * the keys it names wait in the second catalogue, and the menu lists the
 * entry once te(JUMP_LANE_KEY) holds, so the first download is
 * unchanged (ci_home_gzip_kb, owner t1 2b61230c: no raise for features).
 */

const str = (v) => (typeof v === 'string' ? v : '')

/**
 * True when the row works on the topic `taskId`.
 * @param {{ topicId?: string, discussion?: string }} lane
 * @param {string} taskId
 */
export function laneOnTopic(lane, taskId) {
  const id = str(taskId).trim().toLowerCase()
  if (!id || !lane) return false
  const topic = str(lane.topicId).trim().toLowerCase()
  const disc = str(lane.discussion).trim().toLowerCase()
  return topic === id || disc === id || (id.length >= 8 && topic === 'dispatch-' + id.slice(0, 8))
}

/**
 * The topic's lane to select, null for none (see the rule above).
 * @template {{ agentId: string, state?: string, topicId?: string, discussion?: string }} T
 * @param {T[]} lanes
 * @param {string} taskId
 * @returns {T | null}
 */
export function topicLane(lanes, taskId) {
  const mine = (Array.isArray(lanes) ? lanes : []).filter((l) => l && str(l.agentId) && laneOnTopic(l, taskId))
  return mine.find((l) => (str(l.state) || 'live') === 'live') || mine[0] || null
}

/**
 * Read the lanes as Monitoring -> Lanes reads them with no ended lane and
 * pick the topic's. /v1/view/me picks the read (utils/read-gates.mjs): the
 * fleet route, else the workspace's own (monitoring-lanes.mjs readLanes),
 * or none: 'hidden'. Else 'ready' with the Lanes page's deep link to the
 * row (?lane=<id@box>), or 'missing'. Both modules load here, on demand:
 * this file is outside the catalogue split's walk, so the lanes page's keys
 * stay off the first download too.
 * @param {{ getFleetLanes: (own?: boolean, ended?: string) => Promise<unknown> }} api
 * @param {{ me: unknown, load: () => Promise<void> }} access
 * @param {boolean} operatorVisible
 * @param {string} taskId
 * @returns {Promise<{ state: 'ready' | 'missing' | 'hidden', link: { path: string, query: Record<string, string> } | null }>}
 */
export async function readTopicLane(api, access, operatorVisible, taskId) {
  const [gates, ml] = await Promise.all([import('./read-gates.mjs'), import('./monitoring-lanes.mjs')])
  const plan = gates.lanesReadPlan(await gates.gateMe(/** @type {any} */ (access)))
  if (plan === 'none') return { state: 'hidden', link: null }
  const lane = topicLane(ml.fleetLanesOf(await ml.readLanes(api, { own: plan === 'own', operatorVisible }, '0')).lanes, taskId)
  return lane ? { state: 'ready', link: ml.laneDeepLink(lane) } : { state: 'missing', link: null }
}

/** The entry's label key; the menu's te() gate reads it from here, so no first-screen file names it. */
export const JUMP_LANE_KEY = 'feed.msg_menu.jump_lane'

/** Jump to lane's reason per lookup state; 'ready' has none (usable). */
const JUMP_LANE_WHY = {
  loading: 'common.loading',
  missing: 'feed.msg_menu.no_lane',
  hidden: 'monitoring.lanes.forbidden',
  error: 'monitoring.lanes.error',
}

/**
 * The Jump to lane entry for a lookup state (an unknown state reads as loading).
 * @param {string} state
 * @returns {{ id: 'jump-lane', icon: 'activity', labelKey: string, disabled?: boolean, hintKey?: string }}
 */
export function jumpLaneItem(state) {
  const item = { id: /** @type {const} */ ('jump-lane'), icon: /** @type {const} */ ('activity'), labelKey: JUMP_LANE_KEY }
  if (state === 'ready') return item
  return { ...item, disabled: true, hintKey: JUMP_LANE_WHY[/** @type {keyof typeof JUMP_LANE_WHY} */ (state)] || JUMP_LANE_WHY.loading }
}

/**
 * `list` (utils/msg-menu.mjs msgMenuItems) with Jump to lane right after Open
 * parent section, else after Open; unchanged when `state` is '' (no lookup).
 * @template {{ id: string }} T
 * @param {T[]} list
 * @param {string} state
 * @returns {(T | ReturnType<typeof jumpLaneItem>)[]}
 */
export function withJumpLane(list, state) {
  if (!state) return list
  const at = Math.max(list.findIndex((it) => it.id === 'parent'), list.findIndex((it) => it.id === 'open'))
  if (at < 0) return list
  return [...list.slice(0, at + 1), jumpLaneItem(state), ...list.slice(at + 1)]
}
