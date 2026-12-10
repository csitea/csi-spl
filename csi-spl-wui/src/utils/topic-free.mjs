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
// OFFER; how a done or refused request reads is topic-free-notice.mjs. Pure:
// the Node tests import it.

import { PAUSE_WHY } from './topic-pause.mjs'

/**
 * The entries as given, or each disabled with the pause's reason for a
 * viewer the policy does not allow (never hidden).
 *
 * @template T
 * @param {T[]} items
 * @param {boolean} allowed
 * @returns {(T & { disabled?: boolean, hintKey?: string })[]}
 */
function offered(items, allowed) {
  return allowed ? items : items.map((it) => ({ ...it, disabled: true, hintKey: PAUSE_WHY }))
}

/**
 * The key whose presence says the entries' strings are merged: this file is
 * on demand (i18n-first-screen.mjs), so its keys wait in the second
 * catalogue and the card menu adds the entries only once it holds. Never
 * name a topic.free key in a first-screen file: the split would keep them
 * in core (ci_home_gzip_kb).
 */
export const FREE_READY_KEY = 'topic.free.free_up'

/** The scope of each menu entry's request. */
export const FREE_SCOPE = { 'topic-free': 'all', 'topic-close-lanes': 'lanes' }

/**
 * The card menu's two entries after Pause agents (desktop list; the phone
 * sheet is measured to fit whole; withFreeItems places them): Free up
 * resources and Close lanes. None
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
  return offered(items, allowed)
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
  return offered(items, allowed)
}

/**
 * The card menu with the four entries after Pause agents (Resume agents):
 * Free up resources and Close lanes, none while paused, then Close and
 * Discard, offered while paused too. Only a desktop topic card's menu has
 * that entry (msgMenuItems `pause`), so a list without it is returned as
 * is. MessageMenu.vue adds them here, not msg-menu.mjs: the palette never
 * offers them (Shift + F maps only `topic-free` through `topic-pause`'s
 * gate), and this file stays off the first download (ci_home_gzip_kb).
 *
 * @template {{ id: string }} T
 * @param {T[]} items msgMenuItems(...)
 * @param {{ paused: boolean, allowed: boolean } | undefined} pause
 * @returns {(T | ReturnType<typeof freeMenuItems>[number] | ReturnType<typeof closeMenuItems>[number])[]}
 */
export function withFreeItems(items, pause) {
  const at = items.findIndex((it) => it.id === 'topic-pause' || it.id === 'topic-resume')
  if (!pause || at < 0) return items
  return [...items.slice(0, at + 1), ...freeMenuItems(pause.paused, pause.allowed), ...closeMenuItems(pause.allowed), ...items.slice(at + 1)]
}
