// csi-spl-wui/src/utils/box-pins-read.mjs
//
// Spec 164 11.7 (row D6 part 2, SPL-10223): the reads behind
// TopicBoxPinsBadge.vue. The discussion's pins come with the lists
// (topic-box-pin-state.mjs); the badge also needs the channel's, to say when
// the two lists share no box.
//
//   needChannelBoxPins   one GET per channel for every badge of a page, kept
//                        CHANNEL_PINS_MS: a channel's list is one read, however
//                        many of its discussions are pinned
//   needTopicBoxPins     the open discussion only, and only when no list told
//                        its pins (a /t/ link opened directly)
//
// A refused or failed read (a private channel's 404, no network) leaves the
// badge as the discussion's own pins say, with no warning form: it never says
// "no box" on a guess. A channel is asked again after CHANNEL_PINS_MS.
import { withSessionRetry } from './live-follow-core.mjs'
import { channelBoxPins, noteBoxPins, topicBoxPins } from './topic-box-pin-state.mjs'

export const CHANNEL_PINS_MS = 60_000
const askedAt = new Map()

/** Reads `channel`'s own pins into channelBoxPins, at most once per CHANNEL_PINS_MS; never throws. */
export async function needChannelBoxPins(api, channel, now = Date.now()) {
  if (!channel || now - (askedAt.get(channel) ?? -Infinity) < CHANNEL_PINS_MS) return
  askedAt.set(channel, now)
  try {
    noteBoxPins(channelBoxPins, channel, (await withSessionRetry(api, () => api.getChannelBoxPins(channel))).box_pins)
  } catch { /* the last known pins stand (above) */ }
}

/** Reads an open discussion's pins, and its channel's with them, when no list told them; never throws. */
export async function needTopicBoxPins(api, taskId) {
  if (!taskId || topicBoxPins.has(taskId)) return
  try {
    const got = await withSessionRetry(api, () => api.getTopicBoxPins(taskId))
    /* a list row or a save that landed meanwhile is newer */
    if (!topicBoxPins.has(taskId)) noteBoxPins(topicBoxPins, taskId, got.box_pins)
    if (!got.channel) return
    askedAt.set(got.channel, Date.now())
    noteBoxPins(channelBoxPins, got.channel, got.channel_box_pins)
  } catch { /* no badge: a discussion that cannot be read says nothing of its boxes */ }
}
