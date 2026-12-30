// csi-spl-wui/src/utils/topic-box-pin-state.mjs
//
// Spec 164 11.7 (row D6 part 2, SPL-10223): what this tab knows of box pins, a
// discussion's own and its channel's. In the first download, so only the two
// maps: a card asks "is it pinned?" here before the badge's code loads
// (TopicBoxPinsBadge.vue, lazy).
//
// The topic lists carry each discussion's pins (box_pins, 11.3), so a list
// costs no read; a menu, a save and the dialogs note theirs here too, and the
// last one noted wins.
import { shallowReactive } from 'vue'

/** task id -> the discussion's own boxes ([] = none of its own) */
export const topicBoxPins = shallowReactive(new Map())
/** channel id -> the channel's boxes ([] = any box) */
export const channelBoxPins = shallowReactive(new Map())

/** One list row's or answer's pins; a row that carries none (an older hub) says nothing. */
export function noteBoxPins(map, id, pins) {
  if (!id || !Array.isArray(pins)) return
  if (map.get(id)?.join() !== pins.join()) map.set(id, pins.map(String))
}
