/*
 * Spec 186 section 7.1.8 (SPL-6983; owner HUM-10, t1 7058517f, msgs
 * 0783271e, db6305d6 and 918addfb): the selection bar runs, on every ticked
 * topic, the single-topic menu actions that ask nothing more: Archive,
 * Delete and Copy link. Close, Close lane and Discard have no single-topic
 * action (no menu entry, no hub route) when this bar was built; Close lane
 * is now the Free up button's Close lanes (spec 186 7.1.9).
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
 *
 * The AI actions (owner poll 6b996ccc answer 2, msg 1dc95ac8: "Add them to
 * the bulk bar") are one bar button, AI actions, whose menu lists the card
 * menu's seven (TopicBulkAiMenu.vue): seven more buttons would not fit a
 * phone's one-row bar. A pick runs on each topic's opening message, as a
 * topic row's pick does (useAiListRun runTopic), but opens nothing
 * (msg-ai-run doAiAction): Debate, Spec, Implement, Check report status and
 * Find risks post in each topic; Add to calendar creates one event per
 * topic and the snackbar counts them. Turn into an issue is not offered
 * (SPL-8212: it opens one draft to Create, TopicBulkAiMenu.vue). A
 * message the single menu offers no AI actions on (no known author) is
 * refused. Check report status reads its Qto doc once per run (HUM-10
 * 274e8b18, msg 3edb96f3); a doc that cannot be read posts in no topic and
 * the snackbar says so.
 *
 * SPL-8048: the bar is on a tag listing (/tag/<a>,<b>) too. Its rows are
 * stores/topic-tags.ts, which dropEverywhere does not hold: an archived,
 * deleted or closed topic is dropped there here, by its task, so its card
 * does not wait for the hub's frame (which drops it again, a no-op).
 *
 * Spec 186 7.1.9 (SPL-7064; owner msgs 1dc95ac8 and 2f513dab): Free up
 * resources and Close lanes are one bar button, Free up, whose menu lists
 * the two (TopicBulkFreeMenu.vue), as the card menu does: one request per
 * topic (api.setTopicFree, scope all or lanes); a topic the hub refuses
 * (paused, archived, the policy) stays ticked and is counted. Close and
 * Discard (definitions 3-4) join that menu, confirmed once with the count.
 *
 * SPL-9430 (owner HUM-10, t1 3d115ea5, msg 98f26e83): an issue's discussion
 * (#issues) is ticked too. The hub archives and deletes it only with its
 * issue (409 issue_topic), so Archive and Delete run on the ISSUE, with the
 * Issues list's calls (archiveIssue / deleteIssue, cascade: useIssueBulk.ts)
 * and its rights; the Delete confirm counts the issues. Copy link and Mark
 * as read run as on any topic, and so do AI actions (each posts in the
 * issue's discussion; Re-incarnate, a new topic, is not offered while only
 * issue discussions are ticked, TopicBulkAiMenu.vue). Multicast, Pause and
 * Free up leave issue discussions out, counted as skipped (useTopicSelect
 * runAction): the hub refuses them there (multicast_no_topic; 404 while the
 * discussion has no comment; Close / Discard 409 issue_topic), and the card
 * menu offers no Pause on an issue's opening (MessageCard menuPause).
 */
import { ref } from 'vue'
import { useTopicSelect } from '~/composables/useTopicSelect'
import { useSpoolApi } from '~/composables/useSpoolApi'
import { useMessageEdit } from '~/composables/useMessageEdit'
import { openingCardId } from '~/utils/topic-archive.mjs'
import { messageLink } from '~/utils/msg-menu.mjs'
import { writeClipboard } from '~/utils/clipboard.mjs'
import { useTopicBulkNotice } from '~/composables/useTopicBulkNotice'
import { useChannelStore } from '~/stores/channel'
import { useTopicTagsStore } from '~/stores/topic-tags'
import { isIssuePick, type TopicPick, type TopicSelectAction } from '~/stores/topicSelect'
import { withSessionRetry } from '~/utils/live-follow.mjs'
import type { AiPrompt } from '~/utils/msg-ai-actions.mjs'
import { bulkFreeDoneKey, closeDoneKey } from '~/utils/topic-free-notice.mjs'
import { confirmTopicClose, type TopicCloseAct } from '~/composables/useTopicCloseAsk'
import { useTopicBulkPause } from '~/composables/useTopicBulkPause'
import { useTopicBulkRead } from '~/composables/useTopicBulkRead'

/** What the Delete confirm answered: delete, archive instead, or cancel (null). */
export type TopicBulkDeleteAnswer = 'delete' | 'archive' | null

/* a module singleton: the bar asks, the dialog answers */
const deleteAsk = ref<{ count: number, issues: number, answer: (how: TopicBulkDeleteAnswer) => void } | null>(null)
/** The bar's Delete confirm: open while set; `answer` says what the reader chose. */
export function useTopicBulkDeleteAsk() {
  return deleteAsk
}

/* the bar asks, the AI menu answers: the point it opens at and the picked action id (null = closed) */
const aiAsk = ref<{ x: number, y: number, answer: (id: string | null) => void } | null>(null)
/** The bar's AI actions menu: open while set. */
export function useTopicBulkAiAsk() {
  return aiAsk
}

/* the bar asks, the Free up menu answers: the point it opens at and the picked scope (null = closed) */
const freeAsk = ref<{ x: number, y: number, answer: (pick: 'all' | 'lanes' | 'close' | 'discard' | null) => void } | null>(null)
/** The bar's Free up menu (spec 186 7.1.9): open while set. */
export function useTopicBulkFreeAsk() {
  return freeAsk
}

/** The topic's opening card: the hub acts on it alone (spec 041 section 2, useCardTopicActions topicOpenerId). */
async function openerOf(api: ReturnType<typeof useSpoolApi>, taskId: string): Promise<string> {
  const page = await api.getTopic(taskId, { limit: 30 })
  const id = openingCardId(page?.messages, '')
  if (!id) throw Object.assign(new Error('no such topic'), { status: 404, token: 'not_found' })
  return id
}

/** SPL-9430: an issue discussion's issue key: the card's, else its topic read's. */
async function issueKeyOf(api: ReturnType<typeof useSpoolApi>, p: TopicPick): Promise<string> {
  const key = p.issue || String(((await api.getTopic(p.task_id, { limit: 1 })) as { issue?: { key?: string } } | null)?.issue?.key || '')
  if (!key) throw Object.assign(new Error('no such issue'), { status: 404, token: 'not_found' })
  return key
}

/** SPL-9430: an issue's Archive or Delete, as the Issues list runs it; its card and its sub-issues' cards leave the feed. */
async function issueAct(api: ReturnType<typeof useSpoolApi>, p: TopicPick, del: boolean, drop: (id: string) => void) {
  const key = await issueKeyOf(api, p)
  let gone = new Set<string>()
  try {
    const res = await withSessionRetry(api, () => (del ? api.deleteIssue(key, { cascade: true }) : api.archiveIssue(key, { cascade: true })))
    gone = new Set((res?.descendants || []).map(String))
  } catch (e) {
    /* gone with a parent ticked in the same run, as on the Issues list */
    if (Number((e as { status?: number })?.status) !== 404) throw e
  }
  drop(p.task_id)
  const held = useChannelStore().messages.filter((m) => m.opening && gone.has(String(m.issue_key || '')))
  for (const m of held) drop(String(m.msg_id))
}

/** The bar's Archive, Copy link and Delete (registered while the bar is mounted). */
export function useTopicBulkActions() {
  const { registerAction, runEach, store } = useTopicSelect()
  const api = useSpoolApi()
  const { dropEverywhere } = useMessageEdit()
  const localePath = useLocalePath()
  const { tell } = useTopicBulkNotice()
  const tagged = useTopicTagsStore()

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
    if (isIssuePick(p)) return issueAct(api, p, false, dropEverywhere)
    const id = await openerOf(api, p.task_id)
    await api.archiveTopic(id, true)
    dropEverywhere(id)
    tagged.dropTopic(p.task_id)
  }
  const deleteOne = async (p: TopicPick) => {
    if (isIssuePick(p)) return issueAct(api, p, true, dropEverywhere)
    const out = await api.deleteTopic(await openerOf(api, p.task_id))
    for (const id of out?.msg_ids || []) dropEverywhere(String(id))
    tagged.dropTopic(p.task_id)
  }
  /** Delete confirms first, as the single Delete (whose dialog also offers Archive instead) */
  async function bulkDelete(): Promise<boolean> {
    const how = await new Promise<TopicBulkDeleteAnswer>((resolve) => {
      deleteAsk.value = { count: store.count, issues: store.picks.filter(isIssuePick).length, answer: resolve }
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

  registerAction({ id: 'archive', icon: 'archive', labelKey: 'topic_select.bulk.archive', local: true, issues: true, run: () => each('topic_select.bulk.archived', archiveOne) })
  /* SPL-8280: Pause (Resume while every ticked topic is paused), after Archive */
  registerAction(useTopicBulkPause(api))
  /* SPL-9447: Mark as read; SPL-9743: shown first (`first`) */
  registerAction(useTopicBulkRead(api))
  registerAction({ id: 'copy-link', icon: 'copy', labelKey: 'topic_select.bulk.copy_link', local: true, issues: true, run: (sel) => copyLinks(sel) })
  registerAction({ id: 'delete', icon: 'delete', labelKey: 'topic_select.bulk.delete', local: true, issues: true, run: () => bulkDelete() })
  registerAction(useTopicBulkAi(api, each, () => store.count))
  registerAction(useTopicBulkFree(api, each, async (act, p) => {
    const id = await openerOf(api, p.task_id)
    await api.closeTopic(p.task_id, act, id)
    dropEverywhere(id)
    tagged.dropTopic(p.task_id)
  }, () => store.count))
}

/** The Free up button (spec 186 7.1.9): its menu opens under it; a pick asks the hub once per ticked topic. */
function useTopicBulkFree(
  api: ReturnType<typeof useSpoolApi>,
  each: (key: string, fn: (p: TopicPick) => Promise<unknown>) => Promise<boolean>,
  closeOne: (act: TopicCloseAct, p: TopicPick) => Promise<void>,
  count: () => number,
): TopicSelectAction {
  async function run(): Promise<boolean> {
    const r = document.querySelector('[data-test=topic-select-act-free]')?.getBoundingClientRect()
    const pick = await new Promise<'all' | 'lanes' | 'close' | 'discard' | null>((resolve) => {
      freeAsk.value = { x: r ? r.left : 0, y: r ? r.bottom : 0, answer: resolve }
    })
    freeAsk.value = null
    if (!pick) return false
    if (pick === 'close' || pick === 'discard') {
      /* destructive: one confirm with the count (spec 186 7.1.9) */
      if (!(await confirmTopicClose(pick, count(), 'bar'))) return false
      return each(closeDoneKey(pick, true), (p) => closeOne(pick, p))
    }
    return each(bulkFreeDoneKey(pick), (p) => api.setTopicFree(p.task_id, pick))
  }
  return { id: 'free', icon: 'log-out', labelKey: 'topic_select.bulk.free_up', local: true, run }
}

/** The AI actions button: its menu opens under it; a pick runs on every ticked topic's opening message. */
function useTopicBulkAi(api: ReturnType<typeof useSpoolApi>, each: (key: string, fn: (p: TopicPick) => Promise<unknown>) => Promise<boolean>, count: () => number): TopicSelectAction {
  const deps = { api, localePath: useLocalePath(), send: useChannelStore().send }
  const { tell } = useTopicBulkNotice()
  async function aiOne(id: string, p: TopicPick, prompt?: AiPrompt) {
    const root = ((await api.getTopic(p.task_id, { limit: 1 }))?.messages || [])[0]
    if (!root) throw Object.assign(new Error('no such topic'), { status: 404, token: 'not_found' })
    const { doAiAction } = await import('~/utils/msg-ai-run')
    await doAiAction(id, root, { ...deps, prompt })
  }
  /** a promptDoc action's prompt, read once for every ticked topic; undefined = none needed, null = unreadable */
  async function promptFor(id: string): Promise<AiPrompt | null | undefined> {
    const [{ aiAction }, run] = await Promise.all([import('~/utils/msg-ai-actions.mjs'), import('~/utils/msg-ai-run')])
    if (!aiAction(id)?.promptDoc) return undefined
    try {
      return await run.readPromptDoc(api)
    } catch {
      tell(run.PROMPT_MISSING_KEY, 0, count())
      return null
    }
  }
  async function run(): Promise<boolean> {
    const r = document.querySelector('[data-test=topic-select-act-ai]')?.getBoundingClientRect()
    const id = await new Promise<string | null>((resolve) => {
      aiAsk.value = { x: r ? r.left : 0, y: r ? r.bottom : 0, answer: resolve }
    })
    aiAsk.value = null
    if (!id) return false
    const prompt = await promptFor(id)
    return prompt === null ? false : each('issues_bulk.result_ok', (p) => aiOne(id, p, prompt))
  }
  return { id: 'ai', icon: 'bot', labelKey: 'feed.msg_menu.ai.group', local: true, issues: true, run }
}
