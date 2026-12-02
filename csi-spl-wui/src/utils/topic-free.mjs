// csi-spl-wui/src/utils/topic-free.mjs
//
// Spec 186 7.1.9 (SPL-7064): the pure half of Free up resources and Close
// lanes on a discussion (owner HUM-10, t1 9eef3919, msg 2f513dab: "an
// explicit - free-up resources ... whatever there is an opened agent it will
// be prompted to stop and save the discussion, but exit immediately and if
// he is not within a reasonable time - killed"). The hub decides every
// write: PUT /v1/topics/{task_id}/free {"scope": "all" | "lanes"}, with the
// pause's doors (403 not_allowed by "Who can archive topics", 409
// lobby_task, topic_archived, topic_paused). This file only decides what to
// OFFER and how a refusal reads. Pure: the Node tests import it.

import { PAUSE_WHY } from './topic-pause.mjs'

/** The scope of each menu entry's request. */
export const FREE_SCOPE = { 'topic-free': 'all', 'topic-close-lanes': 'lanes' }

/**
 * The card menu's two entries after Pause agents (desktop list; the phone
 * sheet is measured to fit whole): Free up resources and Close lanes. None
 * while the topic is paused (the pause frees its agents already; the hub
 * answers 409 topic_paused). A viewer the policy does not allow sees them
 * disabled with the pause's reason, never hidden.
 *
 * @param {boolean} paused
 * @param {boolean} allowed
 * @returns {{ id: 'topic-free' | 'topic-close-lanes', icon: 'log-out' | 'ban', labelKey: string, disabled?: boolean, hintKey?: string }[]}
 */
export function freeMenuItems(paused, allowed) {
  if (paused) return []
  /** @type {{ id: 'topic-free' | 'topic-close-lanes', icon: 'log-out' | 'ban', labelKey: string, disabled?: boolean, hintKey?: string }[]} */
  const items = [
    { id: 'topic-free', icon: 'log-out', labelKey: 'topic.free.free_up' },
    { id: 'topic-close-lanes', icon: 'ban', labelKey: 'topic.free.close_lanes' },
  ]
  return allowed ? items : items.map((it) => ({ ...it, disabled: true, hintKey: PAUSE_WHY }))
}

/**
 * The i18n key of a refused or failed request: the hub's refusals, else the
 * generic one.
 *
 * @param {unknown} err
 * @returns {string}
 */
export function freeErrorKey(err) {
  /* the hub's refusal code (the error's .token field), not a credential */
  const code = err && typeof err === 'object' ? String(/** @type {{ token?: unknown }} */ (err).token || '') : ''
  switch (code) {
    case 'not_allowed': return 'topic.free.err.not_allowed'
    case 'topic_archived': return 'topic.free.err.archived'
    case 'lobby_task': return 'topic.free.err.lobby'
    case 'topic_paused': return 'topic.free.err.paused'
    case 'issue_topic': return 'topic.free.err.issue_topic'
    default: return 'topic.free.err.failed'
  }
}

/**
 * The snackbar key of a done request.
 *
 * @param {'all' | 'lanes'} scope
 * @returns {string}
 */
export function freeDoneKey(scope) {
  return scope === 'lanes' ? 'topic.free.lanes_closed' : 'topic.free.freed'
}

/**
 * Close and Discard (spec 186 7.1.9 definitions 3 and 4; owner form
 * 2aa904ee, msg be784a9c): PUT /v1/topics/{task_id}/close | discard. Close
 * archives the topic and frees its agents now; Discard first declines its
 * open and queued spawn requests. The menu id of each and its act.
 */
export const CLOSE_ACT = { 'topic-close': 'close', 'topic-discard': 'discard' }

/**
 * The card menu's Close and Discard, after Close lanes. Offered while the
 * topic is paused too (the archive lifts the pause); disabled with the
 * pause's reason for a viewer the archive setting does not allow.
 *
 * @param {boolean} allowed
 * @returns {{ id: 'topic-close' | 'topic-discard', icon: 'archive' | 'trash', labelKey: string, disabled?: boolean, hintKey?: string }[]}
 */
export function closeMenuItems(allowed) {
  /** @type {{ id: 'topic-close' | 'topic-discard', icon: 'archive' | 'trash', labelKey: string, disabled?: boolean, hintKey?: string }[]} */
  const items = [
    { id: 'topic-close', icon: 'archive', labelKey: 'topic.free.close' },
    { id: 'topic-discard', icon: 'trash', labelKey: 'topic.free.discard' },
  ]
  return allowed ? items : items.map((it) => ({ ...it, disabled: true, hintKey: PAUSE_WHY }))
}

/**
 * The snackbar key of a done Close or Discard: one topic (card) or the
 * bar's count.
 *
 * @param {'close' | 'discard'} act
 * @param {boolean} [bulk]
 * @returns {string}
 */
export function closeDoneKey(act, bulk = false) {
  if (bulk) return act === 'discard' ? 'topic_select.bulk.discarded' : 'topic_select.bulk.closed'
  return act === 'discard' ? 'topic.free.discarded' : 'topic.free.closed'
}
