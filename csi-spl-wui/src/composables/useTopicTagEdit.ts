/*
 * Spec 196 3.2 (row T6): the topic card menu's "Edit tags" opens the topic
 * and focuses its tag bar's input. The card asks here (requestTagEdit);
 * the open topic's TopicTagsBar takes the request for its task (takeTagEdit)
 * when it is already mounted or the moment it mounts. One shared ref, no
 * other state: this is the only part of the editor the card's chunk carries.
 */
import { ref } from 'vue'

const wanted = ref('')

/** The topic whose tag bar should open its editor next ('' = none). */
export const tagEditWanted = wanted

/** Ask the tag bar of topic `taskId` to open its editor and focus its input. */
export function requestTagEdit(taskId: string) {
  wanted.value = String(taskId || '')
}

/** True once, for the bar of the asked topic: the request is then cleared. */
export function takeTagEdit(taskId: string): boolean {
  if (!taskId || wanted.value !== taskId) return false
  wanted.value = ''
  return true
}
