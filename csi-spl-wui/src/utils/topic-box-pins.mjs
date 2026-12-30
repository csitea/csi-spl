// csi-spl-wui/src/utils/topic-box-pins.mjs
//
// Spec 164 11.7 (row D6, SPL-10183; owner HUM-10, t1 5457039c msg 7fa8874d:
// "add the right click and pin to box for a discussion"): the pure half of a
// discussion's own box pins. The hub decides every write (PUT
// /v1/topics/{task_id}/box-pins, spec 164 11.3); this file only says what the
// menus offer, what the dialog lists and how a refusal reads.
// i18n-first-screen.mjs lists it on demand: name its keys in no first-screen
// file, or the split keeps them in core. Pure: the Node tests import it.

import { boxIdsOf, channelBoxChoices } from './tenant-settings.mjs'

/** The key whose presence says the menu items' strings are merged. */
export const PIN_READY_KEY = 'topic.box_pins.menu'

/** The snackbar's lines: a saved list, and a cleared one (Unpin). */
export const PIN_SAVED_KEY = 'channels.properties.boxes_saved'
export const PIN_CLEARED_KEY = 'topic.box_pins.unpinned'

/**
 * A menu's entries with "Pin to box…", and on a pinned discussion "Unpin",
 * right after Discussion loops / Scheduled tasks (a topic card, desktop and
 * phone), else at the end (a Flow line).
 *
 * @template {{ id: string }} T
 * @param {T[]} items
 * @param {boolean} pinned
 */
export function withBoxPinItems(items, pinned) {
  const at = items.findLastIndex((it) => it.id === 'topic-loops' || it.id === 'topic-tasks')
  const cut = at < 0 ? items.length : at + 1
  /** @type {{ id: 'topic-box-pins' | 'topic-box-unpin', icon: 'server' | 'x', labelKey: string }[]} */
  const add = [{ id: 'topic-box-pins', icon: 'server', labelKey: PIN_READY_KEY }]
  if (pinned) add.push({ id: 'topic-box-unpin', icon: 'x', labelKey: 'sidebar.row_menu.unpin' })
  return [...items.slice(0, cut), ...add, ...items.slice(cut)]
}

/** A GET / PUT box-pins body: the discussion's boxes, its channel and the channel's boxes. */
export function normalizeTopicBoxPins(body) {
  const b = body && typeof body === 'object' ? body : {}
  return { channel: String(b.channel || ''), boxPins: boxIdsOf(b.box_pins), channelPins: boxIdsOf(b.channel_box_pins) }
}

/**
 * The dialog's boxes: every box of the workspace, plus a pinned one that left
 * it (`gone`). `outside`: the channel is pinned and this box is not in its
 * list, so the hub would refuse it (owner QD2: "Only on boxes that are in
 * both lists").
 */
export function topicBoxChoices(workspace, boxPins, channelPins) {
  return channelBoxChoices(workspace, boxPins).map((box) => ({
    box,
    gone: !workspace.includes(box),
    outside: channelPins.length > 0 && !channelPins.includes(box),
  }))
}

/** True when both lists are set and share no box: the discussion runs on no box (spec 164 11.1). */
export function sharesNoBox(boxPins, channelPins) {
  return boxPins.length > 0 && channelPins.length > 0 && !boxPins.some((b) => channelPins.includes(b))
}

/** The boxes a pinned discussion runs on: its own, less those its pinned channel leaves out (spec 164 11.1). */
export function runsOnBoxes(boxPins, channelPins) {
  return channelPins.length ? boxPins.filter((b) => channelPins.includes(b)) : boxPins
}

const ERR = {
  unknown_box: 'channels.properties.boxes_error.unknown_box',
  forbidden: 'channels.properties.boxes_error.forbidden',
  topic_box_outside_channel: 'topic.box_pins.err.outside',
  unknown_topic: 'topic.box_pins.err.unknown_topic',
}

/** The i18n key of a refused call: the hub's reason, else "could not be saved" (`load`: "loaded"). */
export function topicBoxPinsErrorKey(err, load = false) {
  /* the hub's refusal code (the error's .token field), not a credential */
  const code = err && typeof err.token === 'string' ? err.token : ''
  return Object.hasOwn(ERR, code) ? ERR[code] : 'channels.properties.boxes_error.' + (load ? 'load' : 'generic')
}
