// Spec 164 11.7 (SPL-10223): the types of topic-box-pin-state.mjs.
export const topicBoxPins: Map<string, string[]>
export const channelBoxPins: Map<string, string[]>
export function noteBoxPins(map: Map<string, string[]>, id: string, pins: unknown): void
