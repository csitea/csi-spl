/*
 * Spec 209 section 6 (row W3, SPL-8768): the pure half of column 2 of a view
 * and of a tag - each kind's icon, where a hit opens for real, the row menu,
 * and what a live frame does to a listed topic.
 */
import type { SearchResult, SearchRow } from '~/utils/search.mjs'
import { isPlacedRow, searchTarget } from '~/utils/search-results.mjs'
import { hasEveryTag } from '~/utils/topic-tags'
import { topicFrameRows } from '~/utils/topic-archive.mjs'
import type { UiIconName } from '~/utils/uiIcons'

type Frame = Record<string, unknown>

const ICONS: Readonly<Record<string, UiIconName>> = {
  topics: 'hash',
  messages: 'messages',
  files: 'paperclip',
  issues: 'issues',
  docs: 'notes',
  calendars: 'calendar',
  channels: 'hash',
  users: 'user',
  robots: 'bot',
  boxes: 'server',
  contacts: 'user',
  events: 'activity',
  file_lines: 'activity',
}

/** The kind's icon (the table of section 6); undefined for a kind it does not name. */
export function viewHitIcon(type: string): UiIconName | undefined {
  return ICONS[type]
}

/** The section a hit jumps to: a person, an agent and a box have their own page here, not a DM or a new search. '' = none. */
export function viewHitPath(row: SearchRow): string {
  const id = String(row.id || '')
  if (row.type === 'users' && id) return '/people/' + encodeURIComponent(id)
  if (row.type === 'robots' && id) return '/monitoring/agents/' + encodeURIComponent(row.box ? `${id}@${row.box}` : id)
  if (row.type === 'boxes' && row.box_id) return '/monitoring/boxes/' + encodeURIComponent(String(row.box_id))
  const to = searchTarget(row)
  return to && 'path' in to ? to.path : ''
}

export type ViewHitMenuId = 'open' | 'copy' | 'tab'

const OPEN = { id: 'open', icon: 'messages', labelKey: 'feed.msg_menu.open' } as const

/** The row's menu: Open, Copy link, Open in a new tab. A hit with no address (another workspace) has Open only. */
export function viewHitMenu(row: SearchRow): { id: ViewHitMenuId, icon: UiIconName, labelKey: string }[] {
  if (!isPlacedRow(row) && !viewHitPath(row)) return [OPEN]
  return [
    OPEN,
    { id: 'copy', icon: 'copy', labelKey: 'search.menu.copy_link' },
    { id: 'tab', icon: 'open', labelKey: 'ws_doctree.doc_menu.new_tab' },
  ]
}

const taskOf = (row: SearchRow) => String(row.parent_task_id || row.task_id || '')

/** `result` with `change` run on each posted hit: null drops the row, the same row leaves it. */
function mapPosted(result: SearchResult, change: (row: SearchRow) => SearchRow | null): SearchResult {
  let touched = false
  const groups = result.groups.map((g) => {
    const items = g.items.flatMap((row) => {
      const next = isPlacedRow(row) ? change(row) : row
      if (next !== row) touched = true
      return next ? [next] : []
    })
    return { ...g, items }
  }).filter((g) => g.items.length || g.next)
  return touched ? { ...result, groups } : result
}

/**
 * A topic frame on the listed hits: an archived, deleted or merged topic's
 * leave, a moved one's take the new channel, a paused one's say so. On a tag's
 * page (`tags`) a topic that lost one of them leaves too.
 */
export function withTopicFrame(result: SearchResult, frame: Frame, tags: readonly string[] = []): SearchResult {
  const gone = new Set(topicFrameRows(frame))
  if (gone.size) return mapPosted(result, (row) => (gone.has(String(row.task_id)) || gone.has(taskOf(row)) ? null : row))
  const id = String(frame.task_id || '')
  if (!id) return result
  const ofTopic = (change: (row: SearchRow) => SearchRow | null) => mapPosted(result, (row) => (taskOf(row) === id ? change(row) : row))
  if (frame.type === 'topic_paused') return ofTopic((row) => ({ ...row, paused: frame.paused === true }))
  if (frame.type === 'topic_moved' && frame.channel) return ofTopic((row) => ({ ...row, channel: String(frame.channel) }))
  if (frame.type === 'topic_tags' && tags.length && Array.isArray(frame.tags) && !hasEveryTag(frame.tags.map(String), tags)) {
    return ofTopic((row) => (row.type === 'topics' ? null : row))
  }
  return result
}

/** A new message in a listed topic: one more, and its time. One already counted (not newer) changes nothing. */
export function withTopicMessage(result: SearchResult, msg: Frame): SearchResult {
  const id = String(msg.parent_task_id || msg.task_id || '')
  const ts = String(msg.ts || '')
  if (!id || !ts) return result
  return mapPosted(result, (row) => (row.type === 'topics' && String(row.task_id) === id && Date.parse(ts) > (Date.parse(String(row.last_ts || '')) || 0)
    ? { ...row, count: (Number(row.count) || 0) + 1, last_ts: ts }
    : row))
}
