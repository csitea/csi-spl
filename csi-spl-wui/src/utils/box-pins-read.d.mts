// Spec 164 11.7 (SPL-10223): the types of box-pins-read.mjs.
type PinsApi = {
  getChannelBoxPins(channel: string): Promise<{ box_pins?: string[] }>
  getTopicBoxPins(taskId: string): Promise<{ channel?: string, box_pins?: string[], channel_box_pins?: string[] }>
}
export const CHANNEL_PINS_MS: number
export function needChannelBoxPins(api: PinsApi, channel: string, now?: number): Promise<void>
export function needTopicBoxPins(api: PinsApi, taskId: string): Promise<void>
