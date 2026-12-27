/**
 * Markdown to plain text for one-line rows (spec 082 FR-001, FR-006)
 * and plain-text document copy (SPL-7067).
 * Pure: list rows (Topics, Flow) and their aria text show what a person
 * reads, never the marks. Mentions and channel names stay as text.
 */

const ELLIPSIS = '…'

/** Line-start marks: fences, headings, block quotes, list bullets. */
export function plainLine(line) {
  if (/^\s*(```|~~~)/.test(line)) return ''
  return line
    .replace(/^\s*(>\s?)+/, '')
    .replace(/^\s{0,3}#{1,6}\s+/, '')
    .replace(/\s+#+\s*$/, '')
    .replace(/^\s*([-*+]|\d+[.)])\s+(\[[ xX]\]\s+)?/, '')
}

/* An escaped mark (`\*`) is literal text: park it on a private-use
   character so the emphasis rules never see it, then put it back. */
const PARK = 0xe000

const unpark = (text) => text.replace(/[\ue000-\ue07f]/g, (c) => String.fromCharCode(c.charCodeAt(0) - PARK))

/* the pairs go, also one that spans lines; an escaped mark stays parked */
function dropPairs(text) {
  return text
    .replace(/\\([\\`*_{}[\]()#+\-.!>~|])/g, (_, c) => String.fromCharCode(PARK + c.charCodeAt(0)))
    .replace(/!\[([^\]]*)\]\([^)]*\)/g, '$1')
    .replace(/\[([^\]]+)\]\([^)]*\)/g, '$1')
    .replace(/<((?:https?|mailto):[^>\s]+)>/g, '$1')
    .replace(/(`+)(.+?)\1/gs, '$2')
    .replace(/(\*\*|__)(?=\S)(.+?)(?<=\S)\1/gs, '$2')
    .replace(/(^|[^\w*])\*(?=[^\s*])(.+?)(?<=\S)\*(?!\*)/gs, '$1$2')
    .replace(/(^|[^\w])_(?=\S)(.+?)(?<=\S)_(?!\w)/gs, '$1$2')
    .replace(/\+\+(?=\S)(.+?)(?<=\S)\+\+/gs, '$1')
    .replace(/~~(?=\S)(.+?)(?<=\S)~~/gs, '$1')
}

/* Half a mark, of a text that was cut or never closed (SPL-9574): a link
   without its ")" at a line's end, an opening mark at a line's start. */
function dropHalves(text) {
  return text
    .replace(/!?\[([^\]\n]+)\]\((?:https?:|mailto:|\/)[^)\n]*$/gm, '$1')
    .replace(/^([ \t]*)(?:\*|_|~~|\+\+|`)+(?=[^\s*_~+`])/gm, '$1')
}

/** Inline marks: images, links, code ticks, emphasis, underline, strike, escapes. */
export function plainInline(text) {
  return unpark(dropPairs(text))
}

/** The non-empty lines of `md` as plain text, trimmed. */
export function plainRows(md) {
  const text = String(md ?? '').split('\n').map(plainLine).filter((l) => l.trim()).join('\n')
  return unpark(dropHalves(dropPairs(text))).split('\n').map((l) => l.trim()).filter(Boolean)
}

/**
 * `md` as plain text on one line, whitespace collapsed. With `max` > 0 a
 * longer result keeps `max` characters and ends with "…".
 */
export function plainText(md, max) {
  const lines = String(md ?? '').split('\n').map(plainLine)
  const flat = unpark(dropHalves(dropPairs(lines.join(' ')))).replace(/\s+/g, ' ').trim()
  const chars = Array.from(flat)
  if (!(max > 0) || chars.length <= max) return flat
  return chars.slice(0, max).join('') + ELLIPSIS
}

/* ---- topic titles (SPL-9574): the markdown goes first, the cut comes after.
   Here, not in view-api.mjs: that one is in the entry chunk, plainText is not. */

/** How much of the first message a title shows. */
export const TOPIC_TITLE_CHARS = 100
/* a title needs its first 100 visible characters, never a whole long post */
const TITLE_RAW_MAX = 4000

/**
 * First 100 visible characters of a topic's first message, as plain text on
 * one line. A longer message keeps those 100 and ends with "...".
 */
export function topicOpening(text) {
  const flat = plainText(String(text || '').slice(0, TITLE_RAW_MAX))
  const chars = Array.from(flat)
  if (chars.length <= TOPIC_TITLE_CHARS) return flat
  return chars.slice(0, TOPIC_TITLE_CHARS).join('') + '...'
}

/**
 * The title of an open topic: the pinned root when the click was one
 * message, otherwise the oldest row (the starter). Empty when there is
 * no text yet.
 */
export function topicTitleFromRows(rows, pinnedRoot) {
  const pinned = pinnedRoot && String(pinnedRoot.body || '').trim()
  if (pinned) return topicOpening(pinnedRoot.body)
  const list = Array.isArray(rows) ? rows : []
  let root = null
  for (const m of list) {
    if (!m) continue
    if (!root || String(m.ts || '') < String(root.ts || '')) root = m
  }
  return topicOpening(root && root.body)
}
