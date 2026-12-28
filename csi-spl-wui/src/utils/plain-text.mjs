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
    .replace(/(?<!\s)\s+#+\s*$/, '')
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

/* The paired marks gone, also a pair that spans lines, escapes still parked. */
function pairedMarks(text) {
  let s = text.replace(/\\([\\`*_{}[\]()#+\-.!>~|])/g, (_, c) => String.fromCharCode(PARK + c.charCodeAt(0)))
  s = dropLinks(dropLinks(s, '!['), '[')
  s = dropTicks(dropAutolinks(s))
  for (const marks of [['**', '__'], ['*'], ['_'], ['++'], ['~~']]) s = dropPairs(s, marks)
  return s
}

/* The first place at or after `from` where `hit` holds, text.length when
   there is none. Asked with a rising `from`, it reads the text once in all: a
   mark that never closes costs one pass, not one per mark (SPL-9574). The
   regexes this replaces took seconds on 60 KB of `*a `. */
function finder(text, hit) {
  let at = -1
  return (from) => {
    if (at < from) for (at = from; at < text.length && !hit(at); at++);
    return at
  }
}

/* `[words](address)` is its words; `![` the same for an image. The address
   ends on its line. With `cut`, the links that lost their ")" instead. */
function dropLinks(text, open, cut = false) {
  const label = finder(text, (i) => text[i] === ']')
  const stop = finder(text, (i) => text[i] === ')' || text[i] === '\n')
  const eol = finder(text, (i) => text[i] === '\n')
  let out = ''
  let done = 0
  for (let i = text.indexOf(open); i >= 0; i = text.indexOf(open, i)) {
    const from = i + open.length
    const close = label(from)
    if (close >= text.length) break
    const end = text[close + 1] === '(' ? stop(close + 2) : -1
    const whole = text[end] === ')'
    const drop = end >= 0 && (cut ? !whole && eol(from) > close && /^(?:https?:|mailto:|\/)/.test(text.slice(close + 2, close + 9)) : whole)
    if (!drop || (close === from && open === '[')) {
      i = from
      continue
    }
    out += text.slice(done, cut && text[i - 1] === '!' && i > done ? i - 1 : i) + text.slice(from, close)
    i = done = whole ? end + 1 : end
  }
  return out + text.slice(done)
}

/* `<https://...>` is its address. */
function dropAutolinks(text) {
  const stop = finder(text, (i) => /[>\s]/.test(text[i]))
  let out = ''
  let done = 0
  for (const m of text.matchAll(/<(?:https?|mailto):(?=[^>\s])/g)) {
    const end = m.index < done ? -1 : stop(m.index + m[0].length)
    if (text[end] !== '>') continue
    out += text.slice(done, m.index) + text.slice(m.index + 1, end)
    done = end + 1
  }
  return out + text.slice(done)
}

/* Code spans: the longest run of ticks that closes later. */
function dropTicks(text) {
  const run = new Uint32Array(text.length + 1) // the ticks from i on
  const longest = new Uint32Array(text.length + 1) // the longest run at or after i
  for (let i = text.length - 1; i >= 0; i--) {
    if (text[i] === '`') run[i] = run[i + 1] + 1
    longest[i] = Math.max(run[i], longest[i + 1])
  }
  let out = ''
  let done = 0
  for (let i = text.indexOf('`'); i >= 0; i = text.indexOf('`', i)) {
    const k = run[i]
    const inner = (k - 1) >> 1 // a run closes itself around one tick or more
    const n = Math.max(Math.min(k, longest[i + k]), inner)
    if (!n) {
      i++
      continue
    }
    let end = i + n + 1
    if (n > inner) for (end = i + k; run[end] < n; end++);
    out += text.slice(done, i) + text.slice(i + n, end).replace(/`/g, PARKED_TICK)
    i = done = end + n
  }
  return out + text.slice(done)
}

/* Each of `marks` that opens and closes later, left to right. */
function dropPairs(text, marks) {
  const next = marks.map((m) => finder(text, (j) => closes(text, j, m)))
  let out = ''
  let done = 0
  for (let i = 0; i < text.length; i++) {
    const k = marks.findIndex((m, x) => opens(text, i, m) && next[x](i + m.length + 1) < text.length)
    if (k < 0) continue
    const n = marks[k].length
    const end = next[k](i + n + 1)
    out += text.slice(done, i) + text.slice(i + n, end)
    done = end + n
    i = done - 1
  }
  return out + text.slice(done)
}

/* A non-space follows; a single mark is not beside its twin, nor after a word character. */
function opens(text, i, mark) {
  const n = mark.length
  if (!text.startsWith(mark, i) || !/\S/.test(text[i + n] || ' ')) return false
  return n > 1 || !(i > 0 && (/\w/.test(text[i - 1]) || text[i - 1] === mark) || (mark === '*' && text[i + 1] === '*'))
}

/* A non-space comes before; a single * is not before a second one, a single _ not before a word character. */
function closes(text, j, mark) {
  if (!text.startsWith(mark, j) || /\s/.test(text[j - 1])) return false
  const after = text[j + 1] || ' '
  return mark.length > 1 || !(mark === '*' ? after === '*' : /\w/.test(after))
}

function unpark(text) {
  return text.replace(/[\ue000-\ue07f]/g, (c) => String.fromCharCode(c.charCodeAt(0) - PARK))
}

/* SPL-9798: an opening mark whose closing half was cut away (the hub's
   140-character subject is a cut first line) is left once the pairs are
   gone: `**Goal: when a discussion gets ...`. A mark that opens a word (at
   the start, after a space or an opening bracket or quote, a non-space
   after it) goes; `2 * 3` (a space after it) and `snake_case` (a letter
   before it) stay, and so does an escaped mark (still parked here). A link
   whose ")" was cut away is its words (SPL-9574). */
function danglingMarks(text) {
  return dropLinks(text, '[', true).replace(/(^|[\s([{"'])(?:[*_`]|~~)+(?=[^\s*_~`])/g, '$1')
}

/** The non-empty lines of `md` as plain text, trimmed. */
export function plainRows(md) {
  const text = String(md ?? '').split('\n').map(plainLine).filter((l) => l.trim()).join('\n')
  return unpark(danglingMarks(pairedMarks(text))).split('\n').map((l) => l.trim()).filter(Boolean)
}

/**
 * `md` as plain text on one line, whitespace collapsed. With `max` > 0 a
 * longer result keeps `max` characters and ends with "…".
 */
export function plainText(md, max) {
  const lines = String(md ?? '').split('\n').map(plainLine)
  const flat = unpark(danglingMarks(pairedMarks(lines.join('\n')))).replace(/\s+/g, ' ').trim()
  const chars = Array.from(flat)
  if (!(max > 0) || chars.length <= max) return flat
  return chars.slice(0, max).join('') + ELLIPSIS
}
