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
/* A tick inside a code span is its text, never a mark left from a cut. */
const PARKED_TICK = String.fromCharCode(PARK + 96)

/** Inline marks: images, links, code ticks, emphasis, underline, strike, escapes. */
export function plainInline(text) {
  return unpark(pairedMarks(text))
}

/* The paired marks gone, escapes still parked. */
function pairedMarks(text) {
  return text
    .replace(/\\([\\`*_{}[\]()#+\-.!>~|])/g, (_, c) => String.fromCharCode(PARK + c.charCodeAt(0)))
    .replace(/!\[([^\]]*)\]\([^)]*\)/g, '$1')
    .replace(/\[([^\]]+)\]\([^)]*\)/g, '$1')
    .replace(/<((?:https?|mailto):[^>\s]+)>/g, '$1')
    .replace(/(`+)(.+?)\1/g, (_, _ticks, code) => code.replace(/`/g, PARKED_TICK))
    .replace(/(\*\*|__)(?=\S)(.+?)(?<=\S)\1/g, '$2')
    .replace(/(^|[^\w*])\*(?=\S)(.+?)(?<=\S)\*(?!\*)/g, '$1$2')
    .replace(/(^|[^\w])_(?=\S)(.+?)(?<=\S)_(?!\w)/g, '$1$2')
    .replace(/\+\+(?=\S)(.+?)(?<=\S)\+\+/g, '$1')
    .replace(/~~(?=\S)(.+?)(?<=\S)~~/g, '$1')
}

function unpark(text) {
  return text.replace(/[\ue000-\ue07f]/g, (c) => String.fromCharCode(c.charCodeAt(0) - PARK))
}

/* SPL-9798: an opening mark whose closing half was cut away (the hub's
   140-character subject is a cut first line) is left once the pairs are
   gone: `**Goal: when a discussion gets ...`. A mark that opens a word (at
   the start, after a space or an opening bracket or quote, a non-space
   after it) goes; `2 * 3` (a space after it) and `snake_case` (a letter
   before it) stay, and so does an escaped mark (still parked here). */
function danglingMarks(text) {
  return text.replace(/(^|[\s([{"'])(\*\*|__|~~|\*|_|`+)(?=[^\s*_~`])/g, '$1')
}

/**
 * `md` as plain text on one line, whitespace collapsed. With `max` > 0 a
 * longer result keeps `max` characters and ends with "…".
 */
export function plainText(md, max) {
  const lines = String(md ?? '').split('\n').map(plainLine)
  const flat = unpark(danglingMarks(pairedMarks(lines.join(' ')))).replace(/\s+/g, ' ').trim()
  const chars = Array.from(flat)
  if (!(max > 0) || chars.length <= max) return flat
  return chars.slice(0, max).join('') + ELLIPSIS
}
