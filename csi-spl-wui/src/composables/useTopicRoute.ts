import type { SpoolMessage } from '~/types/spool'
import { useChannelStore } from '~/stores/channel'
import { useTopicStore, type TopicTarget } from '~/stores/topic'
import { useSpoolApi } from '~/composables/useSpoolApi'
import { usePaneCollapse } from '~/stores/pane-collapse'
import { belongsTo } from '~/utils/channel-feed.mjs'
import { withSessionRetry } from '~/utils/live-follow.mjs'
import { archiveStamp } from '~/utils/topic-archive.mjs'
import { keepsArchivedTopic, queryWithTopic, sameQuery, sameTarget, targetFromQuery, topicFeedRelease, topicTargetFor } from '~/utils/topic-open.mjs'

/**
 * the open topic and the URL, kept as one fact.
 *
 * The page says how to open a target (the two panes read different stores)
 * and this keeps `?topic=` / `?in=` in step with it both ways: a click
 * writes the URL, and the URL — a deep link, a reload, Back / Forward —
 * opens the pane. `replace` rather than `push`, so reading five messages in a
 * row does not bury the page the reader came from under five history entries.
 * The one entry of an open discussion over its list is useMobileStack's (SPL-9872).
 */
export function useTopicRoute(opts: {
  /** open this target; `root` is the clicked row when there was one */
  open: (target: TopicTarget, root: SpoolMessage | null) => void | Promise<void>
  close: () => void
  /** the task this feed itself shows (a lobby row's topic is the row, not the feed) */
  currentTaskId?: () => string
  /** where a deep link looks for the pinned root it was not handed */
  rowFor?: (msgId: string) => SpoolMessage | null | undefined
}) {
  const route = useRoute()
  const router = useRouter()
  const topic = useTopicStore()

  /* URL -> pane: the first render, a reload, Back and Forward */
  watch(() => [route.query.topic, route.query.in] as const, () => {
    const want = targetFromQuery(route.query) as TopicTarget | null
    if (sameTarget(want, topic.target)) return
    if (!want) return void opts.close()
    void opts.open(want, (opts.rowFor && opts.rowFor(want.rootMsgId)) || null)
  }, { immediate: true })

  /* the last write below, until vue-router has settled it */
  let writing: ReturnType<typeof queryWithTopic> | null = null

  /* pane -> URL. Only while this page IS the current route: during a
     navigation Nuxt keeps the old page mounted until the new one is ready,
     and the new page closing the topic would otherwise make the OLD page
     write its own query onto the NEW path (SPL-1005: `/search x` typed with
     a thread open landed on /search with no q) */
  watch(() => topic.target, (t) => {
    if (router.currentRoute.value.path !== route.path) return
    /* 022 §10: Back / Forward. The address bar already shows the
       entry popped to while vue-router has not committed it yet, and the
       mobile stack's popstate listener closes the topic in that gap. A write
       here would cancel the Back (the channel reached from a search result
       came back as the channel, and the search entry was lost). */
    if (import.meta.client && !samePath(window.location.pathname, route.path)) return
    /* SPL-9203: the same Back on one path: the entry popped to already names
       what the pane shows, and a write of this page's older query over it
       lost its other parameters (a phone's Back to a search lost ?q=) */
    const entry = router.resolve(router.options.history.location)
    const popped = entry.fullPath !== router.currentRoute.value.fullPath
    if (popped && sameTarget(targetFromQuery(entry.query), t)) return
    const query = queryWithTopic(route.query, t)
    /* SPL-9810: a discussion closed and opened again at once. route.query still
       names it while the drop of ?topic= (the write of the X, a phone's Back)
       is under way; that drop then closed the pane just opened. Writing the
       same query again, forced, cancels it. */
    const undone = writing ? !sameQuery(writing, query) : Boolean(t) && popped
    if (sameQuery(query, route.query) && !undone) return
    writing = query
    void router.replace({ query, force: true }).finally(() => { if (writing === query) writing = null })
  })

  /** A clicked row: which topic that is, then open it. */
  function openRow(msg: SpoolMessage) {
    const target = topicTargetFor(msg, { currentTaskId: opts.currentTaskId ? opts.currentTaskId() : '' }) as TopicTarget | null
    if (!target) return
    /* SPL-6889 (R7 re-review W1): a click is an explicit open, the open card
       included: it shows the pane even on the topic the reader collapsed on */
    usePaneCollapse().showThreads(target.taskId, true)
    void opts.open(target, msg)
  }

  return { openRow }
}

function samePath(a: string, b: string) {
  const d = (p: string) => { try { return decodeURIComponent(p) } catch { return p } }
  return d(a).replace(/\/+$/, '') === d(b).replace(/\/+$/, '')
}

/**
 * SPL-10407: a link to a form in an older discussion closed that discussion.
 * While older pages are left, a card missing from the pages read proves
 * nothing for the topic the address names: the hub says where it lives.
 * Another place's, a deleted or an archived one still closes.
 */
function useOlderPageTopic() {
  const channel = useChannelStore()
  const api = useSpoolApi()
  /* the topic (and place) the hub said is this feed's, its card on an older page */
  let kept = ''
  return async function onOlderPage(id: string, parent: string): Promise<boolean> {
    const place = { channel: channel.active, peer: channel.peer }
    const key = `${place.channel}|${place.peer}|${id}`
    if (kept === key) return true
    try {
      const page = await withSessionRetry(api, () => api.getTopic(parent || id, { limit: 1 })) as { messages?: unknown[] }
      if (archiveStamp(page) || !(page.messages || []).some((m) => belongsTo(m, place))) return false
    } catch (e) {
      /* no answer is no proof either; gone or not the reader's is */
      return ![400, 403, 404, 410].includes(Number((e as { status?: number })?.status))
    }
    kept = key
    return true
  }
}

/**
 * Close the topic pane when the feed now on screen does not contain its task.
 *
 * `ready` stays false until that feed has loaded. Judging earlier would
 * compare the new person or channel with the previous list and close a deep
 * link that does belong here. A card click still opens through openRow;
 * this only closes a task the loaded list does not name.
 */
export function useTopicFeedClose(opts: {
  ready: () => boolean
  messages: () => readonly unknown[]
}) {
  const route = useRoute()
  const router = useRouter()
  const topic = useTopicStore()
  const channel = useChannelStore()
  const onOlderPage = useOlderPageTopic()
  let releasing = false

  /* The store's task, or the URL's ?topic= when the store is already clear,
     so a stale deep link is dropped with the pane. */
  function openTopicId(): string {
    const fromStore = topic.parentTaskId || (topic.target ? topic.target.taskId : '')
    const raw = route.query.topic
    const fromUrl = Array.isArray(raw) ? raw[0] : raw
    return String(fromStore || fromUrl || '')
  }

  function releaseStaleTopic() {
    const id = openTopicId()
    if (!mayRelease() || !topicFeedRelease(id, opts.messages(), route.query).close) return
    const asked = targetFromQuery(route.query) as TopicTarget | null
    if (!channel.olderLeft || !asked || asked.taskId !== id) return release()
    void onOlderPage(id, asked.parentTaskId).then((stays) => { if (!stays && openTopicId() === id && mayRelease()) release() })
  }

  function mayRelease() {
    if (releasing || !opts.ready()) return false
    /* CLE-77882: only while this page IS the current route. During a
       navigation Nuxt keeps the old page mounted, still `ready` over its own
       list, and the new place's ?topic= opening would make it close that
       topic and strip the query of the NEW route (lane B repro: #alerts,
       then a #lobby reply from Flow). The new page judges its own list. */
    if (router.currentRoute.value.path !== route.path) return false
    /* HUM-10 (t1 89b0200d): an archived topic opened from its link is in no feed */
    return !keepsArchivedTopic(topic.target, route.path)
  }

  function release() {
    const plan = topicFeedRelease(openTopicId(), opts.messages(), route.query)
    if (!plan.close) return
    releasing = true
    try {
      topic.close()
      if (plan.query) void router.replace({ query: plan.query })
    } finally {
      releasing = false
    }
  }

  /* A stale ?topic= can reopen the pane after the feed loaded (the route
     watcher applies the query). Close that task again before it paints. */
  watch(() => topic.parentTaskId, () => releaseStaleTopic(), { flush: 'sync' })

  return { releaseStaleTopic }
}
