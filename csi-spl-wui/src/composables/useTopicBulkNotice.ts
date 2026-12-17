/*
 * Spec 186 7.1.8 (SPL-6983): the selection bar's run count, once the run
 * emptied the selection and the bar went. The shell (layouts/default.vue)
 * mounts TopicBulkToast while it is set; only this small state rides in the
 * shell's chunk, the bar's actions stay in the bar's (useTopicBulkActions.ts).
 */
import { ref } from 'vue'

/** The snackbar's line: an i18n key and its numbers; `skipped` = topics the run left as they were (SPL-8280 Pause). */
export type TopicBulkNotice = { id: number, key: string, done: number, total: number, skipped?: number }

const notice = ref<TopicBulkNotice | null>(null)
let seq = 0

export function useTopicBulkNotice() {
  return {
    notice,
    tell(key: string, done: number, total: number, skipped = 0) { notice.value = { id: ++seq, key, done, total, skipped } },
    dismiss() { notice.value = null },
  }
}
