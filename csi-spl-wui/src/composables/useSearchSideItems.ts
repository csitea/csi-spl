import type { Ref } from 'vue'
import type { SearchResult, SearchRow } from '~/utils/search.mjs'
import { flattenGroups, highlightSegments, isPlacedRow, rowAt } from '~/utils/search-results.mjs'
import type { SideHitItem } from '~/utils/side-hit-list'
import { ISSUE_CHANNEL } from '~/utils/parent-section.mjs'
import { isoDateTime } from '~/utils/date-iso.mjs'
import { namedText, shownPerson } from '~/utils/channel-feed.mjs'

/**
 * The left search panel's hit rows (CLE-77884): the result flattened, each
 * row shaped for SideHitList (snippet with the match marked, who, where,
 * when). Pure computeds of `search.result`; moved out of the left
 * panel's SFC (r18-03), which keeps the scroll, menu and open. Reached
 * only through that lazy SFC (027 first-paint budget).
 */
export type SearchSideItemsOpts = {
  search: { readonly result: SearchResult | null }
  t: (key: string, named?: Record<string, unknown>, plural?: number) => string
  te: (key: string) => boolean
  names: Ref<Record<string, string>>
}

function groupLabel(c: SearchSideItemsOpts, type: string) { return c.t('search.group.' + type) }

function when(ts: unknown): string {
  if (!ts) return ''
  return isoDateTime(new Date(String(ts)))
}
function label(c: SearchSideItemsOpts, id: unknown, box: unknown) {
  const s = id ? String(id) : ''
  return s ? shownPerson(s, box ? String(box) : undefined, c.names.value) : ''
}
/** Where a hit lives: #channel, the Issues label for an issue's discussion (SPL-68), or a DM. */
function place(c: SearchSideItemsOpts, channel: unknown): string {
  const ch = String(channel || '')
  if (!ch) return c.t('search.in_dm')
  return ch === ISSUE_CHANNEL ? c.t('search.group.issues') : '#' + ch
}
function badgeOf(r: Record<string, unknown>): string {
  if (!isPlacedRow(r)) return ''
  if (r.type === 'messages' && r.parent_task_id && r.parent_task_id !== r.task_id) return '↳'
  return r.channel ? '#' : '@'
}

/** A hit from an in:archive search (the hub marks it archived, SPL-7280): its place says so. */
function withArchived(c: SearchSideItemsOpts, r: Record<string, unknown>, where: string): string {
  return r.archived === true ? [where, c.t('search.archived')].filter(Boolean).join(' · ') : where
}

/** SPL-7627: a paused topic or a paused or on-hold issue (the hub marks it paused): its place says so. */
function withPaused(c: SearchSideItemsOpts, r: Record<string, unknown>, where: string): string {
  return r.paused === true ? [where, c.t('search.paused')].filter(Boolean).join(' · ') : where
}

/** The meta of a non-posted hit, as the search page wrote it. */
function metaOf(c: SearchSideItemsOpts, row: SearchRow): string {
  const { t, te } = c
  const r: Record<string, unknown> = row
  switch (row.type) {
    case 'robots': return r.revoked ? t('search.revoked') : ''
    case 'channels': return r.count != null ? t('search.count_messages', { n: Number(r.count) || 0 }, Number(r.count) || 0) : ''
    case 'boxes': return Array.isArray(r.agents) ? r.agents.join(', ') : ''
    case 'tenants': {
      const role = String(r.role || '')
      const roleLabel = role && te('role.' + role) ? t('role.' + role) : ''
      return [String(r.tenant_id || ''), roleLabel, r.current ? t('search.current_tenant') : ''].filter(Boolean).join(' · ')
    }
    case 'events': return String(r.code || r.path || r.error_id || '')
    case 'issues': return [r.status, r.priority, r.assignee].filter((x) => x != null && x !== '').map(String).join(' · ')
    default: return ''
  }
}

function itemOf(c: SearchSideItemsOpts, row: SearchRow): SideHitItem {
  const r: Record<string, unknown> = row
  const segs = highlightSegments(row.display.text, row.display.highlights)
    .map((s: { text: string, mark: boolean }) => ({ text: row.type === 'messages' ? namedText(s.text, c.names.value) : s.text, mark: s.mark }))
  const base: SideHitItem = { key: row.key, type: row.type, group: groupLabel(c, row.type), segs, title: row.display.text, ts: rowAt(row) }
  if (r.msg_id && (row.type === 'messages' || row.type === 'files')) base.msgId = String(r.msg_id)
  switch (row.type) {
    case 'messages':
      return { ...base, badge: badgeOf(r), who: r.from ? { id: String(r.from), box: r.from_box ? String(r.from_box) : '' } : undefined, where: withArchived(c, r, place(c, r.channel)), when: when(r.received_at || r.created_at) }
    case 'topics':
      return { ...base, badge: badgeOf(r), where: withPaused(c, r, withArchived(c, r, [place(c, r.channel), c.t('search.count_messages', { n: Number(r.count) || 0 }, Number(r.count) || 0)].join(' · '))), when: when(r.last_ts) }
    case 'files':
      return { ...base, badge: '📎', where: withArchived(c, r, label(c, r.from, r.from_box)), when: when(r.received_at) }
    case 'users': {
      const n = typeof r.display_name === 'string' ? r.display_name.trim() : ''
      return { ...base, who: { id: String(r.id || ''), box: r.box ? String(r.box) : '' }, segs: n ? [{ text: n, mark: false }] : [], where: metaOf(c, row) }
    }
    case 'robots':
      return { ...base, who: { id: String(r.id || ''), box: r.box ? String(r.box) : '' }, where: metaOf(c, row) }
    case 'channels':
      return { ...base, badge: '#', where: metaOf(c, row) }
    case 'events':
      return { ...base, where: metaOf(c, row), when: when(r.received_at) }
    case 'calendars':
      /* a calendar entry: its place, and when it starts (spec 100 section 15) */
      return { ...base, badge: '📅', where: String(r.location || ''), when: when(r.starts_at) }
    case 'contacts':
      /* the reader's own contact: how to reach it (spec 154 2.3) */
      return { ...base, badge: '👤', where: String(r.email || r.phone || '') }
    case 'file_lines':
      /* a box file stream line: the box and its stream key (spec 160 3.6) */
      return { ...base, badge: '📜', where: [String(r.box_id || ''), String(r.stream_key || '')].filter(Boolean).join(' · '), when: when(r.at) }
    case 'docs': {
      /* a section: the document it is in; the document's own top: the section name */
      const dt = r.doc_title && typeof r.doc_title === 'object' ? String((r.doc_title as { text?: unknown }).text ?? '') : ''
      return { ...base, badge: '📄', where: r.top || !dt ? c.t('search.group.docs') : dt, when: when(r.updated_at) }
    }
    case 'issues':
      return { ...base, where: withPaused(c, r, metaOf(c, row)) }
    default:
      return { ...base, where: metaOf(c, row) }
  }
}

export function useSearchSideItems(c: SearchSideItemsOpts) {
  const rows = computed(() => (c.search.result ? flattenGroups(c.search.result.groups) : []))
  const byKey = computed(() => new Map(rows.value.map((r) => [r.key, r])))
  function typeOf(label: string) {
    const g = c.search.result?.groups.find((x) => groupLabel(c, x.type) === label)
    return g ? g.type : ''
  }
  function nextOf(label: string) {
    const g = c.search.result?.groups.find((x) => groupLabel(c, x.type) === label)
    return !!(g && g.next)
  }
  const items = computed(() => rows.value.map((row) => itemOf(c, row)))
  return { rows, byKey, items, typeOf, nextOf }
}
