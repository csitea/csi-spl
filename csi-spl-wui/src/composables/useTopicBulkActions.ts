/*
 * Spec 186 section 7.1.8 (SPL-6983; owner HUM-10, t1 7058517f, msgs
 * 0783271e, db6305d6 and 918addfb): the selection bar runs, on every ticked
 * topic, the single-topic menu actions that ask nothing more: Archive,
 * Delete and Copy link. Close, Close lane and Discard have no single-topic
 * action (no menu entry, no hub route), so they have no button either.
 *
 * Archive and Delete are the card menu's calls (useCardTopicActions.ts), one
 * per topic, a few at once (runBulk through useTopicSelect runEach), each
 * on the topic's opening card. The hub re-checks every one: a topic it
 * refuses stays ticked and the bar's result line names it; the others leave
 * the selection. Delete asks first, as the single Delete does
 * (TopicBulkDeleteDialog.vue). Copy link puts each topic's /t/<task_id>
 * link on the clipboard, one per line. A run with no refusal empties the
 * selection, so the bar goes: its count shows in a status snackbar
 * (TopicBulkToast.vue) instead.
 */
import { ref } from 'vue'
import { useTopicSelect } from '~/composables/useTopicSelect'
import { useSpoolApi } from '~/composables/useSpoolApi'
import { useMessageEdit } from '~/composables/useMessageEdit'
import { openingCardId } from '~/utils/topic-archive.mjs'
import { messageLink } from '~/utils/msg-menu.mjs'
import { writeClipboard } from '~/utils/clipboard.mjs'
import { useTopicBulkNotice } from '~/composables/useTopicBulkNotice'
import type { TopicPick } from '~/stores/topicSelect'

/** What the Delete confirm answered: delete, archive instead, or cancel (null). */
export type TopicBulkDeleteAnswer = 'delete' | 'archive' | null

/* a module singleton: the bar asks, the dialog answers */
const deleteAsk = ref<{ count: number, answer: (how: TopicBulkDeleteAnswer) => void } | null>(null)
/** The bar's Delete confirm: open while set; `answer` says what the reader chose. */
export function useTopicBulkDeleteAsk() {
  return deleteAsk
}

/** The topic's opening card: the hub acts on it alone (spec 041 section 2, useCardTopicActions topicOpenerId). */
async function openerOf(api: ReturnType<typeof useSpoolApi>, taskId: string): Promise<string> {
  const page = await api.getTopic(taskId, { limit: 30 })
  const id = openingCardId(page?.messages, '')
  if (!id) throw Object.assign(new Error('no such topic'), { status: 404, token: 'not_found' })
  return id
}

/** The bar's Archive, Copy link and Delete (registered while the bar is mounted). */
export function useTopicBulkActions() {
  const { registerAction, runEach, store } = useTopicSelect()
  const api = useSpoolApi()
  const { dropEverywhere } = useMessageEdit()
  const localePath = useLocalePath()
  const { tell } = useTopicBulkNotice()

  /** each pick, a few at once; the refused ones stay ticked (result line), else the snackbar says `key` */
  async function each(key: string, fn: (p: TopicPick) => Promise<unknown>): Promise<boolean> {
    const total = store.count
    const out = await runEach(fn)
    if (!out.failed.length) {
      tell(key, out.done.length, total)
      return true
    }
    const keep = new Set(out.failed.map((f) => f.key))
    store.picks = store.picks.filter((p) => keep.has(p.task_id))
    return false
  }
  const archiveOne = async (p: TopicPick) => {
    const id = await openerOf(api, p.task_id)
    await api.archiveTopic(id, true)
    dropEverywhere(id)
  }
  const deleteOne = async (p: TopicPick) => {
    const out = await api.deleteTopic(await openerOf(api, p.task_id))
    for (const id of out?.msg_ids || []) dropEverywhere(String(id))
  }
  /** Delete confirms first, as the single Delete (whose dialog also offers Archive instead) */
  async function bulkDelete(): Promise<boolean> {
    const how = await new Promise<TopicBulkDeleteAnswer>((resolve) => {
      deleteAsk.value = { count: store.count, answer: resolve }
    })
    deleteAsk.value = null
    if (how === 'archive') return each('topic_select.bulk.archived', archiveOne)
    if (how === 'delete') return each('topic_select.bulk.deleted', deleteOne)
    return false
  }
  /** owner msg 918addfb: every selected topic's link, one per line */
  async function copyLinks(sel: TopicPick[]): Promise<boolean> {
    const origin = typeof window === 'undefined' ? '' : window.location.origin
    const links = sel.map((p) => messageLink({ task_id: p.task_id }, localePath)).filter(Boolean).map((path) => (origin ? new URL(path, origin).href : path))
    const copied = links.length > 0 && await writeClipboard(links.join('\n'))
    tell(copied ? 'topic_select.bulk.copied' : 'topic_select.bulk.copy_failed', copied ? links.length : 0, sel.length)
    return copied
  }

  registerAction({ id: 'archive', icon: 'archive', labelKey: 'topic_select.bulk.archive', local: true, run: () => each('topic_select.bulk.archived', archiveOne) })
  registerAction({ id: 'copy-link', icon: 'copy', labelKey: 'topic_select.bulk.copy_link', local: true, run: (sel) => copyLinks(sel) })
  registerAction({ id: 'delete', icon: 'delete', labelKey: 'topic_select.bulk.delete', local: true, run: () => bulkDelete() })
}
