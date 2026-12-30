// Spec 164 11.7 (SPL-10183): the types of topic-box-pins.mjs.
export type BoxPinItem = { id: 'topic-box-pins' | 'topic-box-unpin', icon: 'server' | 'x', labelKey: string }
export type TopicBoxChoice = { box: string, gone: boolean, outside: boolean }

export const PIN_READY_KEY: string
export const PIN_SAVED_KEY: string
export const PIN_CLEARED_KEY: string
export function withBoxPinItems<T extends { id: string }>(items: T[], pinned: boolean): (T | BoxPinItem)[]
export function normalizeTopicBoxPins(body: unknown): { channel: string, boxPins: string[], channelPins: string[] }
export function topicBoxChoices(workspace: string[], boxPins: string[], channelPins: string[]): TopicBoxChoice[]
export function sharesNoBox(boxPins: string[], channelPins: string[]): boolean
export function runsOnBoxes(boxPins: string[], channelPins: string[]): string[]
export function topicBoxPinsErrorKey(err: unknown, load?: boolean): string
