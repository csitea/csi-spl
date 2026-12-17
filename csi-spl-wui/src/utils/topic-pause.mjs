// csi-spl-wui/src/utils/topic-pause.mjs
//
// Spec 179 row B6 (SPL-6969): the pure half of pausing the agents of a
// discussion (owner HUM-10: "Pause all agents on this discussion. No need to
// stand by"). The hub (row B2) decides every write: PUT / DELETE
// /v1/topics/{task_id}/pause, 403 not_allowed by the workspace's "Who can
// archive topics" setting. This file only decides what to OFFER; the
// client keeps each topic's pause (spool-client.mjs topicPauses).
// Pure: the Node tests import it.

import { mayArchiveTopic } from './topic-archive.mjs'

/** The disabled card-menu entry's reason (spec 179 3.2, CLE-77891). */
export const PAUSE_WHY = 'feed.msg_menu.why.pause'

/**
 * Spec 179 3.1 (owner Q1 C): who may pause and resume is who may archive,
 * on the topic's OPENING card (its author is the starter). Not a new rule:
 * mayArchiveTopic, following me.topicArchivePolicy ('everyone', 'admins',
 * 'starter'). The hub re-checks every write.
 *
 * @param {unknown} card the topic's opening card
 * @param {string} viewerId
 * @param {{ role?: string | null, tenantOwner?: boolean, topicArchivePolicy?: string } | null} me
 * @returns {boolean}
 */
export function mayPauseTopic(card, viewerId, me) {
  return mayArchiveTopic(card, viewerId, me)
}

/**
 * The hub's refusal of a pause or resume it always refuses, whoever asks
 * (B2, spec 179 3.1): the lobby task itself (409 lobby_task: pause one
 * topic, not the whole lobby) and an archived topic (409 topic_archived).
 * '' when the hub may take it. The mock answers with it (spool-client-mock.mjs).
 *
 * @param {string} taskId the topic
 * @param {string} lobbyTaskId the workspace's lobby task (useLive().lobbyTaskId)
 * @param {unknown} archivedAt the topic's archive stamp, '' when live
 * @returns {'' | 'lobby_task' | 'topic_archived'}
 */
export function pauseRefusal(taskId, lobbyTaskId, archivedAt) {
  if (taskId && lobbyTaskId && taskId === lobbyTaskId) return 'lobby_task'
  if (archivedAt) return 'topic_archived'
  return ''
}

/**
 * Whether a view offers Pause / Resume at all (R7 W1, W2 of SPL-6969): a
 * topic the hub would refuse whoever asks is offered nothing, neither the
 * header's button, the badge's Resume nor the card menu's entry. Who may
 * is mayPauseTopic, on top of this.
 *
 * @param {string} taskId
 * @param {string} lobbyTaskId
 * @param {unknown} archivedAt
 * @returns {boolean}
 */
export function pauseOffered(taskId, lobbyTaskId, archivedAt) {
  return Boolean(taskId) && pauseRefusal(taskId, lobbyTaskId, archivedAt) === ''
}

/**
 * SPL-8280 (owner HUM-10, csitea 410b14d2, msg 998212aa): the selection
 * bar's Pause (or Resume) skips a ticked topic the single button would not
 * offer, and counts it, never as a failure: the lobby task, an archived
 * topic (R7 W1, W2), a topic already in the wanted state, and one the
 * archive setting does not let the viewer pause (3.1). '' = act on it.
 *
 * @param {{ taskId: string, lobbyTaskId: string, archivedAt: unknown, paused: boolean, allowed: boolean, pausing: boolean }} t
 * @returns {'' | 'lobby_task' | 'topic_archived' | 'no_task' | 'paused' | 'live' | 'not_allowed'}
 */
export function bulkPauseSkip(t) {
  if (!t.taskId) return 'no_task'
  const refused = pauseRefusal(t.taskId, t.lobbyTaskId, t.archivedAt)
  if (refused) return refused
  if (Boolean(t.paused) === Boolean(t.pausing)) return t.pausing ? 'paused' : 'live'
  return t.allowed ? '' : 'not_allowed'
}

/**
 * The bar's button: Resume when every ticked topic is known paused, else
 * Pause (SPL-8280). `paused` holds one flag per ticked topic.
 *
 * @param {boolean[]} paused
 * @returns {'pause' | 'resume'}
 */
export function bulkPauseMode(paused) {
  return Array.isArray(paused) && paused.length > 0 && paused.every(Boolean) ? 'resume' : 'pause'
}

/**
 * A hub refusal the bar counts as a skip, not a failure: the lobby task or
 * an archived topic the client did not know of (409, as pauseRefusal).
 *
 * @param {unknown} err
 * @returns {boolean}
 */
export function bulkPauseSkipError(err) {
  const code = err && typeof err === 'object' ? String(/** @type {{ token?: unknown }} */ (err).token || '') : ''
  return code === 'lobby_task' || code === 'topic_archived'
}

/**
 * The card menu's pause entry for a topic card (desktop list; the phone
 * sheet is measured to fit whole, there the header's control does it):
 * Pause agents while live, Resume agents while paused. A viewer the policy
 * does not allow sees it disabled with PAUSE_WHY, never hidden.
 *
 * @param {boolean} paused
 * @param {boolean} allowed
 * @returns {{ id: 'topic-pause' | 'topic-resume', icon: 'pause' | 'play', labelKey: string, disabled?: boolean, hintKey?: string }}
 */
export function pauseMenuItem(paused, allowed) {
  /** @type {{ id: 'topic-pause' | 'topic-resume', icon: 'pause' | 'play', labelKey: string, disabled?: boolean, hintKey?: string }} */
  const item = paused
    ? { id: 'topic-resume', icon: 'play', labelKey: 'topic.pause.resume_agents' }
    : { id: 'topic-pause', icon: 'pause', labelKey: 'topic.pause.pause_agents' }
  return allowed ? item : { ...item, disabled: true, hintKey: PAUSE_WHY }
}

/**
 * The i18n key of a failed pause or resume: the hub's refusals of B2 (403
 * not_allowed, 409 topic_archived, 409 lobby_task), else the generic one.
 *
 * @param {unknown} err
 * @returns {string}
 */
export function pauseErrorKey(err) {
  /* the hub's refusal code (the error's .token field), not a credential */
  const code = err && typeof err === 'object' ? String(/** @type {{ token?: unknown }} */ (err).token || '') : ''
  switch (code) {
    case 'not_allowed': return 'topic.pause.err.not_allowed'
    case 'topic_archived': return 'topic.pause.err.archived'
    case 'lobby_task': return 'topic.pause.err.lobby'
    default: return 'topic.pause.err.failed'
  }
}

/* the clients whose frames are already bound */
const bound = new WeakSet()

/**
 * Bind the live `topic_paused` frames to the client's pause cache, once per
 * client however many cards and panes ask (MessageCard, the topic pane).
 *
 * @param {{ noteTopicPause: (taskId: string, raw: unknown) => unknown }} api
 * @param {(fn: (f: Record<string, unknown>) => void) => unknown} onTopic useLive().onTopic
 */
export function bindPauseFrames(api, onTopic) {
  if (!api || typeof api !== 'object' || bound.has(api)) return
  bound.add(api)
  onTopic((f) => {
    if (f && f.type === 'topic_paused') api.noteTopicPause(String(f.task_id || ''), f)
  })
}
