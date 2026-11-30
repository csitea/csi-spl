// csi-spl-wui/src/utils/topic-tags.ts
//
// Spec 196 row T4 (SPL-6898): the pure rules of topic tags in the WUI.
// The hub decides every write (spec 196 2.5); this file only previews the
// slug a tag becomes, reads and writes the multi-tag AND route
// (/tag/<slug1>,<slug2>, form 115fd5b2 #4B), orders the sidebar list by the
// reader's Message order, and decides whether to OFFER the tag editor.
import { typedByAuthor } from '~/utils/typed-by.mjs'
import { displayOrder } from '~/utils/view-prefs.mjs'

/** A tag is 1..40 runes and at most 128 UTF-8 bytes (store.NormalizeTopicTag). */
const TOPIC_TAG_MAX_RUNES = 40
const TOPIC_TAG_MAX_BYTES = 128
/** At most 10 tags on a topic, and at most 10 in one AND filter (spec 196 2.3, 2.4). */
const TOPIC_TAGS_MAX = 10

/** Roles, besides the author, that may change any topic's tags (form dece6b4a #1B). */
const TAG_ADMIN_ROLES: readonly string[] = Object.freeze(['biz_owner', 'admin'])

const LETTER = /\p{L}/u
const NUMBER = /\p{N}/u
const MARK = /\p{Mn}/u
/** Go's unicode.IsSpace, not JS \s: U+0085 is space, U+FEFF is not. */
const SPACE = /[\t\n\v\f\r \u0085\u00A0\u1680\u2000-\u200A\u2028\u2029\u202F\u205F\u3000]/u
const EDGE_SPACE = new RegExp(`^${SPACE.source}+|${SPACE.source}+$`, 'gu')

/** Go's strings.TrimSpace (unicode.IsSpace at both ends). */
function trimSpace(s: string): string {
  return s.replace(EDGE_SPACE, '')
}

/**
 * Go's strings.ToLower: one rune to one rune (unicode.ToLower), so 'İ' is
 * 'i' (not JS's 'i' + U+0307) and 'Σ' is 'σ' (no final-sigma 'ς').
 */
function goLower(s: string): string {
  let out = ''
  for (const ch of s) out += ch === '\u0130' ? 'i' : ch.toLowerCase()
  return out
}

/** Each run of whitespace and '-' as one '-' (the hub's dashRuns). */
function dashRuns(s: string): string {
  let out = ''
  let dash = false
  for (const ch of s) {
    if (SPACE.test(ch) || ch === '-') {
      dash = true
      continue
    }
    if (dash) out += '-'
    dash = false
    out += ch
  }
  return dash ? out + '-' : out
}

/** Only allowed runes, a mark only after a letter or a mark, one letter or digit at least. */
function tagRunesOk(s: string): boolean {
  let word = false
  let prevLetter = false
  for (const ch of s) {
    if (LETTER.test(ch) || NUMBER.test(ch)) {
      word = true
      prevLetter = LETTER.test(ch)
    } else if (MARK.test(ch) && prevLetter) {
      continue
    } else if (ch === '-' || ch === '_' || ch === '.') {
      prevLetter = false
    } else {
      return false
    }
  }
  return word
}

/**
 * The slug a typed tag becomes, as the hub's store.NormalizeTopicTag makes
 * it (spec 196 2.3, form 115fd5b2 #2A): NFC, trimmed, leading '#' stripped,
 * lowercase, NFC again, whitespace and '-' runs one '-', no edge '-'.
 * '' when the hub would refuse it (400 bad_tag), a ',' included.
 */
export function normalizeTopicTag(raw: unknown): string {
  let s = trimSpace(String(raw ?? '').normalize('NFC'))
  s = trimSpace(s.replace(/^#+/, ''))
  s = goLower(s).normalize('NFC')
  s = dashRuns(s).replace(/^-+|-+$/g, '')
  if (!tagRunesOk(s)) return ''
  const runes = [...s].length
  if (runes < 1 || runes > TOPIC_TAG_MAX_RUNES) return ''
  return new TextEncoder().encode(s).length > TOPIC_TAG_MAX_BYTES ? '' : s
}

/** Valid slugs of `list`, each once, in first-seen order, at most TOPIC_TAGS_MAX. */
function uniqueSlugs(list: readonly unknown[]): string[] {
  const out: string[] = []
  for (const raw of list) {
    const slug = normalizeTopicTag(raw)
    if (slug && !out.includes(slug)) out.push(slug)
    if (out.length === TOPIC_TAGS_MAX) break
  }
  return out
}

function decodeToken(token: string): string {
  try {
    return decodeURIComponent(token)
  } catch {
    return token
  }
}

/**
 * The active AND filter of a /tag/[slug] route param: `billing` or
 * `billing,q4-plan` (or vue-router's array), split on ',', each token
 * decoded and normalized, invalid ones dropped, deduplicated in URL order,
 * capped at TOPIC_TAGS_MAX.
 */
export function parseTagSlugsParam(param: string | readonly string[] | null | undefined): string[] {
  const parts: readonly unknown[] = Array.isArray(param) ? param : [param ?? '']
  const tokens = parts.flatMap((p) => String(p ?? '').split(','))
  return uniqueSlugs(tokens.map(decodeToken))
}

/** The route param for `slugs`: each slug encoded, joined by a literal ','. */
export function formatTagSlugsParam(slugs: readonly string[]): string {
  return uniqueSlugs(slugs).map((s) => encodeURIComponent(s)).join(',')
}

/**
 * The AND filter after the sidebar's +/✓ toggle of `slug`: removed when
 * active, else added at the end; a full filter (TOPIC_TAGS_MAX) is kept as
 * it is, and an invalid slug changes nothing.
 */
export function toggleTagSlug(active: readonly string[], slug: unknown): string[] {
  const list = uniqueSlugs(active)
  const s = normalizeTopicTag(slug)
  if (!s) return list
  if (list.includes(s)) return list.filter((x) => x !== s)
  return list.length >= TOPIC_TAGS_MAX ? list : [...list, s]
}

/** A topic carrying every active tag stays on /tag/<a>,<b> (form 115fd5b2 #4B: AND). */
export function hasEveryTag(tags: readonly string[] | null | undefined, active: readonly string[]): boolean {
  const own = Array.isArray(tags) ? tags : []
  return active.every((t) => own.includes(t))
}

export interface TopicTagCount {
  slug: string
  count: number
}

/**
 * The Topic tags list in reading order (spec 196 D5): most used first, ties
 * by slug (the hub's canonical order), reversed for Message order
 * newest-last so the most used sits at the bottom, where new lines land.
 */
export function orderTopicTags(tags: readonly TopicTagCount[], newestLast: boolean): TopicTagCount[] {
  const sorted = tags.slice().sort((a, b) => (b.count - a.count) || (a.slug < b.slug ? -1 : a.slug > b.slug ? 1 : 0))
  return displayOrder(sorted, newestLast ? 'newest-last' : 'newest-first')
}

export interface TagOpener {
  task_id?: string
  channel?: string | null
  from?: string
  from_box?: string
  typed_by?: string
  archived_at?: string
  archivedAt?: string
}

export interface TagEditorMe {
  tenantOwner?: boolean
  role?: string | null
  roles?: readonly string[]
}

/** The opener's channel topic may carry tags: not a DM, not the lobby, not archived. */
function taggableTopic(opener: TagOpener, lobbyTaskId: string): boolean {
  if (!opener.channel) return false
  if (opener.archived_at || opener.archivedAt) return false
  return !(lobbyTaskId && opener.task_id === lobbyTaskId)
}

/**
 * Whether to offer the tag editor on this topic (spec 196 3.2): the topic's
 * author, who is the human who typed it at an agent's terminal when one did
 * (typed_by, form 115fd5b2 #6A), the tenant owner, or a member holding
 * biz_owner or admin among ALL their roles (me.roles, spec 153). Never on a
 * DM, the lobby, an archived topic or for a demo visitor. The hub re-checks.
 */
export function mayEditTopicTags(opener: TagOpener | null | undefined, viewerId: string, me: TagEditorMe | null | undefined, lobbyTaskId = '', demo = false): boolean {
  if (!opener || demo || !taggableTopic(opener, lobbyTaskId)) return false
  const self = String(viewerId || '').split('@')[0]
  const author = typedByAuthor(opener).id.split('@')[0]
  if (self && author === self) return true
  if (!me) return false
  if (me.tenantOwner === true) return true
  return [me.role, ...(me.roles || [])].some((r) => TAG_ADMIN_ROLES.includes(String(r || '')))
}
