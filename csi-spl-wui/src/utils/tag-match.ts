// csi-spl-wui/src/utils/tag-match.ts
//
// Spec 196 3.2 (row T6), owner poll bdbd5ee3 #2 A (msg 1ca8f2d4): "Suggest
// the existing tag first; Create is explicit". The tag editor's matcher,
// written like the universal search: the typed text and every tag are
// folded (lower case, accents off, as the hub's search.Fold,
// api/internal/search/fold.go) and matched by prefix while typing. A tag
// whose near key (folded, '-' '_' '.' removed, a final 's' / 'es' dropped)
// meets the typed slug's is the top row; a new tag is made only by the
// explicit "Create tag x" row. Client-only: the hub refuses no near-duplicate.
//
// Only the lazy TopicTagsBar.vue and the /tag/ page import this module, so
// it never rides the entry chunk (tag UX panel 2.7). The fold parity test
// (tests/unit/tag-match.test.mjs) runs the Go TestFold cases through it.
import { goLower, normalizeTopicTag } from '~/utils/topic-tags'

/** At most this many existing tags are suggested (tag UX panel 2.3 B). */
const TAG_SUGGESTIONS_MAX = 8

const MARK = /\p{Mn}/u
const LATIN = /\p{Script=Latin}/u
const GREEK = /\p{Script=Greek}/u
/** unaccent.rules letters that do not decompose (search.foldLigatures). */
const LIGATURES: Readonly<Record<string, string>> = Object.freeze({
  'ß': 'ss', 'æ': 'ae', 'œ': 'oe', 'ø': 'o', 'đ': 'd', 'ð': 'd', 'ł': 'l', 'ı': 'i', 'ħ': 'h', 'ŧ': 't',
})

/** A mark after this base is dropped: Latin and Greek letters, and the diaeresis of 'е' (ё). */
function dropsMark(base: string, mark: string): boolean {
  return LATIN.test(base) || GREEK.test(base) || (base === 'е' && mark === '̈')
}

/**
 * The language-neutral match form of a word, as the hub's search.Fold:
 * lower case (Go's one rune to one rune), marks off Latin and Greek letters
 * and ё only (й, Hangul, Devanagari keep theirs), ligatures expanded, NFC.
 */
export function foldTag(raw: string): string {
  const s = goLower(String(raw ?? ''))
  if (!/[^\x00-\x7f]/.test(s)) return s
  let out = ''
  let base = ''
  for (const ch of s.normalize('NFD')) {
    if (MARK.test(ch)) {
      if (!(base && dropsMark(base, ch))) out += ch
      continue
    }
    base = ch
    out += LIGATURES[ch] ?? ch
  }
  return out.normalize('NFC')
}

/** The near keys of a tag: folded with '-' '_' '.' removed, and that with a final 's' or 'es' dropped. */
function nearKeys(slug: string): string[] {
  const k = foldTag(slug).replace(/[-_.]/g, '')
  const out = k ? [k] : []
  if (k.length > 1 && k.endsWith('s')) out.push(k.slice(0, -1))
  if (k.length > 2 && k.endsWith('es')) out.push(k.slice(0, -2))
  return out
}

/** `a` and `b` are near-duplicates (`bug` / `bugs`, `release-notes` / `release_notes`, `cafe` / `café`). */
export function nearDuplicate(a: string, b: string): boolean {
  const ka = nearKeys(a)
  return nearKeys(b).some((k) => ka.includes(k))
}

/** `slug` starts with the folded query `q`, or one of its '-' '_' '.' parts does. */
function prefixHit(slug: string, q: string): boolean {
  const f = foldTag(slug)
  return f.startsWith(q) || f.split(/[-_.]/).some((part) => part.startsWith(q))
}

export interface TagCount {
  slug: string
  count: number
}

export interface TagSuggestions {
  /** Existing tags to offer, the near-duplicate (or the exact tag) first, then by use. */
  rows: TagCount[]
  /** The slug the "Create tag x" row makes, '' when there is none to offer. */
  create: string
  /** The row Enter picks: an index into rows, or rows.length for the Create row. */
  active: number
}

/** The typed text as a fold-match query: no leading '#', spaces as '-'. */
function queryOf(input: string): string {
  return foldTag(String(input ?? '').trim().replace(/^#+/, '').replace(/\s+/g, '-'))
}

/**
 * What the editor offers for `input` (tag UX panel 2.3 B): the workspace's
 * tags (`tags`, most used first) not in `exclude`, matched by fold + prefix,
 * at most TAG_SUGGESTIONS_MAX; an exact or near-duplicate tag first and
 * active, so Enter picks it; then a "Create tag x" row for a new valid slug.
 * Empty input: the most used tags, no Create row.
 */
export function tagSuggestions(input: string, tags: readonly TagCount[], exclude: readonly string[] = [], max = TAG_SUGGESTIONS_MAX): TagSuggestions {
  const free = tags.filter((t) => !exclude.includes(t.slug))
  const q = queryOf(input)
  if (!q) return { rows: free.slice(0, max), create: '', active: 0 }
  const slug = normalizeTopicTag(input)
  const near = slug ? free.filter((t) => t.slug === slug || nearDuplicate(t.slug, slug)) : []
  near.sort((a, b) => Number(b.slug === slug) - Number(a.slug === slug))
  const rest = free.filter((t) => !near.includes(t) && prefixHit(t.slug, q))
  const rows = [...near, ...rest].slice(0, max)
  const known = Boolean(slug) && (exclude.includes(slug) || tags.some((t) => t.slug === slug))
  const create = slug && !known ? slug : ''
  return { rows, create, active: near.length || !create ? 0 : rows.length }
}

/** A pasted or typed `a, b, c`: each part's slug once, the invalid ones dropped (',' is never in a slug, spec 196 D3). */
export function splitTagInput(input: string): string[] {
  const out: string[] = []
  for (const part of String(input ?? '').split(',')) {
    const s = normalizeTopicTag(part)
    if (s && !out.includes(s)) out.push(s)
  }
  return out
}
