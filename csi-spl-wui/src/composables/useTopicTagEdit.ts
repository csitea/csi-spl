/*
 * Spec 196 3.2 (row T6): the topic card menu's "Edit tags" opens the topic
 * and focuses its tag bar's input. The card asks here (requestTagEdit);
 * the open topic's TopicTagsBar takes the request for its task (takeTagEdit)
 * when it is already mounted or the moment it mounts. One shared ref, no
 * other state: this is the only part of the editor the card's chunk carries.
 */
import { ref } from 'vue'
import { mobileOverlayOf } from '~/utils/mobile-stack.mjs'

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

/*
 * On a phone the card menu is a sheet with its own history entry, and closing
 * it steps Back. A topic opened before that Back lands lost it: the stack put
 * the route back on the sheet's URL (no ?topic=), which closed the topic again
 * (topic-tags-editor e2e at 390 px, 7 of 8 runs). Opened after it, it stays.
 */
const SHEET_BACK_WAIT_MS = 1000

/** Run `fn` once the history entry on top is no sheet's (at once when it is none). */
export function afterSheetBack(fn: () => void) {
  const t0 = Date.now()
  const step = () => {
    if (mobileOverlayOf(window.history.state) === null || Date.now() - t0 > SHEET_BACK_WAIT_MS) return void fn()
    requestAnimationFrame(step)
  }
  step()
}
