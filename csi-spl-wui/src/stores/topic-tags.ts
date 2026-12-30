import { defineStore } from 'pinia'
import { ref } from 'vue'
import { useSpoolApi } from '~/composables/useSpoolApi'
import { useLive } from '~/composables/useLive'
import { noteBoxPins, topicBoxPins } from '~/utils/topic-box-pin-state.mjs'
import { currentPageSize } from '~/composables/usePageSize'
import { hasEveryTag, normalizeTopicTag } from '~/utils/topic-tags'
import type { TopicRow, TopicTagRow, TopicTagsChange } from '~/types/spool'

type TaggedTopic = TopicRow & { priority?: number }
type Frame = Record<string, unknown>

/* spec 196 3.3: one page of /tag/<a>,<b>, each topic with its newest line;
   a page is the reader's page size (SPL-6933, 30 when never picked) */

/**
 * The tag list after one topic's tags went from `before` to `after`: each
 * removed tag counts one topic less (gone at 0), each added one more (a new
 * tag at 1), most used first, then by slug (the hub's order, spec 196 2.4).
 * SPL-8193: with `taskId`, each row's topics lose or gain that topic; a
 * gained one keeps the line count another row held for it (else 0, until
 * the next read).
 */
export function recountTags(list: readonly TopicTagRow[], before: readonly string[], after: readonly string[], taskId = ''): TopicTagRow[] {
  const rows = new Map(list.map((t) => [t.slug, { ...t }]))
  const lines = list.flatMap((t) => t.topics || []).find((tp) => tp.task_id === taskId)?.count || 0
  const bump = (slug: string, by: number) => {
    const row = rows.get(slug) || { slug, count: 0, topics: [] }
    row.count += by
    if (taskId && row.topics) {
      const rest = row.topics.filter((tp) => tp.task_id !== taskId)
      row.topics = by > 0 ? [...rest, { task_id: taskId, count: lines }] : rest
    }
    rows.set(slug, row)
  }
  for (const s of before) if (!after.includes(s)) bump(s, -1)
  for (const s of after) if (!before.includes(s)) bump(s, 1)
  return [...rows.values()].filter((t) => t.count > 0)
    .sort((a, b) => (b.count - a.count) || (a.slug < b.slug ? -1 : a.slug > b.slug ? 1 : 0))
}

/**
 * SPL-8193: a new channel line of a tagged topic adds one to that topic's
 * line count on every row that holds it, so the tag rows' totals move live
 * as a channel's cards do. `null` when no row holds the topic.
 */
export function countLine(list: readonly TopicTagRow[], taskId: string): TopicTagRow[] | null {
  if (!taskId || !list.some((t) => t.topics?.some((tp) => tp.task_id === taskId))) return null
  return list.map((t) => (t.topics?.some((tp) => tp.task_id === taskId)
    ? { ...t, topics: t.topics.map((tp) => (tp.task_id === taskId ? { ...tp, count: tp.count + 1 } : tp)) }
    : t))
}

/** The frame's tag list, or null when the frame carries none. */
function frameTags(f: Frame): string[] | null {
  return Array.isArray(f.tags) ? f.tags.map(String) : null
}

type SpoolApi = ReturnType<typeof useSpoolApi>

/** The store's state (setup refs). */
function tagState() {
  return {
    tags: ref<TopicTagRow[]>([]),
    loaded: ref(false),
    /* spec 209 section 5: the same list over every kind (issues, Qto documents and calendar entries too), the Views section's */
    allTags: ref<TopicTagRow[]>([]),
    allLoaded: ref(false),
    tagsByTask: ref<Record<string, string[]>>({}),
    activeTags: ref<string[]>([]),
    topics: ref<TaggedTopic[]>([]),
    next: ref<string | null>(null),
  }
}
type TagState = ReturnType<typeof tagState>

/** The two reads: the workspace's tags, and one page of the AND list. */
function tagReads(api: SpoolApi, s: TagState) {
  async function loadTags() {
    s.tags.value = await api.listTopicTags()
    s.loaded.value = true
  }
  async function loadAllTags() {
    s.allTags.value = await api.listTopicTags({ all: true })
    s.allLoaded.value = true
  }
  /** The lists on screen, read again. */
  function reread() {
    /* a failed read keeps the old counts; the next frame or reconnect reads again */
    if (s.loaded.value) void loadTags().catch(() => {}) // as above
    if (s.allLoaded.value) void loadAllTags().catch(() => {}) // as above
  }
  function noteRows(rows: readonly TaggedTopic[]) {
    const map = { ...s.tagsByTask.value }
    for (const r of rows) map[r.task_id] = r.tags ? r.tags.slice() : []
    s.tagsByTask.value = map
  }
  /** The topics carrying every tag of `active`; `before` = the next older page. */
  async function loadTagged(active: readonly string[], before?: string) {
    const want = active.slice()
    s.activeTags.value = want
    if (!want.length) {
      s.topics.value = []
      s.next.value = null
      return
    }
    const page = await api.listTopics({ tags: want, perTopic: 1, limit: currentPageSize(), before })
    if (s.activeTags.value.join(',') !== want.join(',')) return // a newer filter won
    noteRows(page.topics)
    const held = s.topics.value
    s.topics.value = before ? [...held, ...page.topics.filter((t) => !held.some((o) => o.task_id === t.task_id))] : page.topics
    s.next.value = page.next
  }
  return { loadTags, loadAllTags, reread, loadTagged }
}
type Reads = ReturnType<typeof tagReads>

/** SPL-8193: a live channel line (no loop prompt) counts once on its topic's tag rows. */
function lineCounter(s: TagState) {
  const counted = new Set<string>()
  return function onMessage(m: Frame) {
    const id = typeof m.msg_id === 'string' ? m.msg_id : ''
    if (!id || counted.has(id) || !m.channel || m.loop_id) return
    const next = countLine(s.tags.value, String(m.task_id || ''))
    if (!next) return
    counted.add(id)
    s.tags.value = next
  }
}

/** Live changes: a topic's new tags, a topic gone, and the frames that carry them. */
function tagSync(s: TagState, reads: Reads) {
  function recount(before: readonly string[], after: readonly string[], taskId: string) {
    s.tags.value = recountTags(s.tags.value, before, after, taskId)
    if (s.allLoaded.value) s.allTags.value = recountTags(s.allTags.value, before, after)
  }
  /** One topic's tags are now `now` (a write's answer or a `topic_tags` frame). */
  function applyTags(taskId: string, now: string[]) {
    const prev = s.tagsByTask.value[taskId]
    s.tagsByTask.value = { ...s.tagsByTask.value, [taskId]: now.slice() }
    if (prev) recount(prev, now, taskId)
    else reads.reread()
    const active = s.activeTags.value
    if (!active.length) return
    const held = s.topics.value.some((t) => t.task_id === taskId)
    if (!hasEveryTag(now, active)) {
      if (held) s.topics.value = s.topics.value.filter((t) => t.task_id !== taskId)
    } else if (held) {
      s.topics.value = s.topics.value.map((t) => (t.task_id === taskId ? { ...t, tags: now.slice() } : t))
    } else {
      void reads.loadTagged(active).catch(() => {}) // a failed re-read keeps the held cards; a reconnect reads again
    }
  }
  /**
   * A topic read or list row says the topic's tags (spec 196 T6, the client's
   * tapTopicReads; see noteRead): kept for the cards and the tag bar. A topic seen for the
   * first time changes no count (the list read counted it already); a known
   * one whose tags differ is a change missed while offline, counted as one.
   */
  function noteTags(taskId: string, now: string[]) {
    const prev = s.tagsByTask.value[taskId]
    if (!prev) {
      s.tagsByTask.value[taskId] = now.slice() // one key on the reactive map: a page of rows is not n copies of it
      return
    }
    if (prev.length !== now.length || prev.some((t) => !now.includes(t))) applyTags(taskId, now)
  }
  /**
   * One list row or topic read from the client. Only a read that also carries
   * `paused` (a list row, a read that is not an after= poll) says the whole
   * tag list (absent = untagged); a poll says nothing about tags.
   */
  function noteRead(taskId: string, raw: unknown) {
    const r = raw as { paused?: unknown, tags?: unknown, box_pins?: unknown } | null
    if (!taskId || !r || typeof r !== 'object' || typeof r.paused !== 'boolean') return
    noteTags(String(taskId), Array.isArray(r.tags) ? r.tags.map(String) : [])
    noteBoxPins(topicBoxPins, String(taskId), r.box_pins) // spec 164 11.7: the badge's
  }
  /** An archived or deleted topic leaves the AND list and the counts. */
  function dropTopic(taskId: string) {
    s.topics.value = s.topics.value.filter((t) => t.task_id !== taskId)
    const prev = s.tagsByTask.value[taskId]
    if (prev && prev.length) recount(prev, [], taskId)
    const { [taskId]: _gone, ...rest } = s.tagsByTask.value
    s.tagsByTask.value = rest
  }
  function onFrame(f: Frame) {
    const id = typeof f.task_id === 'string' ? f.task_id : ''
    if (!id) return
    const now = frameTags(f)
    if (f.type === 'topic_tags' && now) applyTags(id, now)
    else if ((f.type === 'topic_archived' && f.archived === true) || f.type === 'topic_deleted') dropTopic(id)
    else if (f.type === 'topic_archived' || f.type === 'topic_moved') reads.reread()
  }
  function onReconnected() {
    reads.reread()
    if (s.activeTags.value.length) void reads.loadTagged(s.activeTags.value).catch(() => {}) // offline again: the next reconnect retries
  }
  return { applyTags, noteTags, noteRead, dropTopic, onFrame, onMessage: lineCounter(s), onReconnected }
}

/**
 * Spec 196 row T4 (SPL-6898): the workspace's topic tags and the
 * cross-channel AND list of /tag/<a>,<b>. `tags` is GET /v1/view/topic-tags
 * (the Topic tags sub-panel, T5a); `topics` the channel topics carrying
 * EVERY tag of `activeTags` (T5b). Live: a `topic_tags` frame updates the
 * topic's tags and the counts, keeps or adds its card while it carries every
 * active tag and drops it the moment one is missing (form 115fd5b2 #4B);
 * an archived or deleted topic leaves both; a moved topic or a reconnect
 * reads the list again (a stamped read, 304 when unchanged). Row T6: a
 * topic read or list row notes the topic's tags too (noteTags).
 */
export const useTopicTagsStore = defineStore('topic-tags', () => {
  const api = useSpoolApi()
  const s = tagState()
  const reads = tagReads(api, s)
  const sync = tagSync(s, reads)

  /** POST a tag on a topic (the slug as the hub makes it); 400 bad_tag before the request when it is not one. */
  async function addTag(taskId: string, raw: string): Promise<TopicTagsChange> {
    const slug = normalizeTopicTag(raw)
    if (!slug) throw Object.assign(new Error('bad_tag'), { status: 400, token: 'bad_tag' })
    const out = await api.addTopicTag(taskId, slug)
    sync.applyTags(taskId, out.tags)
    return out
  }
  async function removeTag(taskId: string, slug: string): Promise<TopicTagsChange> {
    const out = await api.removeTopicTag(taskId, slug)
    sync.applyTags(taskId, out.tags)
    return out
  }

  /* spec 196 T6: the topic reads and list rows say each topic's tags (no extra round trip) */
  api.tapTopicReads?.(sync.noteRead) // a client without it (a test stub) notes nothing
  if (import.meta.client) {
    const live = useLive()
    live.onTopic(sync.onFrame)
    live.onMessage?.(sync.onMessage) // SPL-8193; a stubbed live without it counts no line
    live.onReconnected(sync.onReconnected)
  }

  return { ...s, ...reads, ...sync, addTag, removeTag }
})
