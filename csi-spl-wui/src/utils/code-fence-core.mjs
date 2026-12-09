/**
 * The composer's side of ``` code blocks: the tokenizer, the fence state at
 * the caret, closing a block on Esc or on send, and the send limit.
 *
 * SPL-7606 (spec 027, lazy-load study Batch 1 C2): the composer, its keys and
 * the message edit need only these, but importing them from code-blocks.mjs
 * and code-view.mjs pulled the whole body renderer (links, ids, phone
 * numbers, commit and doc path hooks) into every first download. They live
 * here, with no import; code-blocks.mjs and code-view.mjs re-export them, so
 * their other importers keep working. The rules: code-blocks.mjs.
 *
 * Pure: node tests import this file directly.
 */


const LANG_RE = /^([A-Za-z0-9_+#.-]{1,24})\n/

function runAt(s, i) {
  let n = 0
  while (s[i + n] === '`') n++
  return n
}

/** CRLF and lone CR as LF. */
export function normalizeNewlines(src) {
  return String(src ?? '').replace(/\r\n?/g, '\n')
}

/** The first run of >= `min` backticks at or after `from`, or null. */
function findCloser(s, from, min) {
  let i = from
  while (i < s.length) {
    const at = s.indexOf('`', i)
    if (at < 0) return null
    const n = runAt(s, at)
    if (n >= min) return { at, n }
    i = at + n
  }
  return null
}

/** Inline span closer: a run of exactly `n` backticks before the end of the line. */
function findInlineCloser(s, from, n) {
  const eol = s.indexOf('\n', from)
  const end = eol < 0 ? s.length : eol
  let i = from
  while (i < end) {
    const at = s.indexOf('`', i)
    if (at < 0 || at >= end) return -1
    const r = runAt(s, at)
    if (r === n) return at
    i = at + r
  }
  return -1
}

/**
 * Tokenise a body into top-level segments:
 *   { type: 'text', text }          plain text (bold / mentions still to split)
 *   { type: 'inline', text }        `inline code`
 *   { type: 'code', text, lang, closed }   a fenced block
 * `openAnywhere` (the composer) treats an unclosed fence opened mid-line as
 * open too.
 */
export function tokenize(src, { openAnywhere = false } = {}) {
  const s = normalizeNewlines(src)
  const out = []
  let buf = ''
  const flush = () => {
    if (buf) out.push({ type: 'text', text: buf })
    buf = ''
  }
  let i = 0
  while (i < s.length) {
    if (s[i] !== '`') {
      const next = s.indexOf('`', i)
      const end = next < 0 ? s.length : next
      buf += s.slice(i, end)
      i = end
      continue
    }
    const n = runAt(s, i)
    if (n >= 3) {
      let body = i + n
      let lang = ''
      const m = LANG_RE.exec(s.slice(body, body + 26))
      if (m) {
        lang = m[1]
        body += m[0].length
      } else if (s[body] === '\n') {
        body += 1
      }
      const close = findCloser(s, body, n)
      const lineStart = i === 0 || s[i - 1] === '\n'
      if (close) {
        // a longer closing run keeps its extra backticks as content
        let text = s.slice(body, close.at) + '`'.repeat(close.n - n)
        if (text.endsWith('\n')) text = text.slice(0, -1)
        flush()
        out.push({ type: 'code', text, lang, closed: true })
        i = close.at + close.n
        if (s[i] === '\n') i += 1
        continue
      }
      if (lineStart || openAnywhere) {
        flush()
        out.push({ type: 'code', text: s.slice(body), lang, closed: false })
        i = s.length
        continue
      }
      buf += s.slice(i, i + n)
      i += n
      continue
    }
    const close = findInlineCloser(s, i + n, n)
    if (close > i + n) {
      flush()
      out.push({ type: 'inline', text: s.slice(i + n, close) })
      i = close + n
      continue
    }
    buf += s.slice(i, i + n)
    i += n
  }
  flush()
  return out
}

/**
 * Is the caret inside an open ``` block? The composer is Slack's: typing ```
 * opens a block anywhere, typing ``` again closes it.
 * Returns { inCode, lang }.
 */
export function fenceStateAt(text, caret) {
  const s = String(text ?? '')
  const toks = tokenize(s.slice(0, caret ?? s.length), { openAnywhere: true })
  const last = toks[toks.length - 1]
  if (last && last.type === 'code' && !last.closed) return { inCode: true, lang: last.lang }
  return { inCode: false, lang: '' }
}

/**
 * Close the block the caret is in (Esc, Slack's exit): a closing fence on
 * its own line at the caret, the caret after it. Returns { text, cursor }.
 */
export function exitFence(text, caret) {
  const s = String(text ?? '')
  const c = caret ?? s.length
  const head = s.slice(0, c)
  const tail = s.slice(c)
  const pre = head === '' || head.endsWith('\n') ? '' : '\n'
  const post = tail.startsWith('\n') ? '' : '\n'
  const insert = pre + '```' + post
  return { text: head + insert + tail, cursor: c + insert.length }
}

/** On send: close a block the author left open, so the wire always balances. */
export function closeOpenFence(text) {
  const s = String(text ?? '')
  if (!fenceStateAt(s, s.length).inCode) return s
  // a one-line block closes on its line (```x``` — Slack's own form), so the
  // closer never turns its only word into a language label
  const opener = s.lastIndexOf('```')
  if (!s.slice(opener).includes('\n')) return s + '```'
  return s + (s.endsWith('\n') ? '' : '\n') + '```'
}

/* ---------- {{wiki}} regions and the code blocks of a body ---------- */

const WIKI_OPEN_RE = /^\{\{wiki\}\}[ \t]*$/i
const WIKI_CLOSE_RE = /^\{\{\/wiki\}\}[ \t]*$/i

/** The backtick run that opens a ``` line (3 or more), else 0. */
export function fenceWidth(line) {
  const m = /^(```+)/.exec(line)
  return m ? m[1].length : 0
}

/** Plain runs and closed {{wiki}} regions. An unclosed opener stays plain. */
export function wikiRegions(src) {
  const lines = normalizeNewlines(src).split('\n')
  const regions = []
  let plain = []
  let wiki = null
  let opener = ''
  let fence = 0
  const pushPlain = () => {
    if (!plain.length) return
    regions.push({ type: 'plain', text: plain.join('\n') })
    plain = []
  }
  for (const line of lines) {
    if (wiki) {
      if (fence) {
        wiki.push(line)
        if (line.startsWith('`'.repeat(fence))) fence = 0
        continue
      }
      const width = fenceWidth(line)
      if (width) {
        fence = width
        wiki.push(line)
        continue
      }
      if (WIKI_CLOSE_RE.test(line)) {
        regions.push({ type: 'wiki', text: wiki.join('\n') })
        wiki = null
        continue
      }
      wiki.push(line)
      continue
    }
    if (WIKI_OPEN_RE.test(line)) {
      pushPlain()
      opener = line
      wiki = []
      continue
    }
    plain.push(line)
  }
  if (wiki) plain.push(opener, ...wiki)
  pushPlain()
  return regions
}

/** The ``` blocks of a {{wiki}} region, as code-blocks.mjs wikiBlocks reads them. */
function wikiCode(src) {
  const lines = normalizeNewlines(src).replace(/^\n+|\n+$/g, '').split('\n')
  const out = []
  let i = 0
  while (i < lines.length) {
    const width = fenceWidth(lines[i])
    if (!width) { i += 1; continue }
    let lang = lines[i].slice(width).trim()
    if (!/^[A-Za-z0-9_+#.-]{1,24}$/.test(lang)) lang = ''
    const body = []
    i += 1
    let closed = false
    while (i < lines.length) {
      if (lines[i].startsWith('`'.repeat(width))) { closed = true; i += 1; break }
      body.push(lines[i])
      i += 1
    }
    out.push({ type: 'code', text: body.join('\n'), lang, closed })
  }
  return out
}

/**
 * The code blocks of a body, `{ type: 'code', text, lang, closed }` in order:
 * exactly the `code` blocks that code-blocks.mjs parseBody renders, without the
 * rest of its work (tests/unit/code-fence-core.test.mjs holds the two equal).
 */
export function codeBlocksOf(src) {
  const out = []
  for (const region of wikiRegions(src)) {
    if (region.type === 'wiki') out.push(...wikiCode(region.text))
    else for (const t of tokenize(region.text)) if (t.type === 'code') out.push({ type: 'code', text: t.text, lang: t.lang, closed: t.closed })
  }
  return out
}

/* ---------- the send limit (the owner's order: code-view.mjs) ---------- */

/**
 * One A4 page of monospace source, printed: 50 lines of up to ~60 effective
 * columns. Deliberately a round, explainable pair rather than a typographic
 * calculation — the user-facing promise is "about three printed pages", and
 * whichever of the two runs out first ends the page.
 */
export const A4_PAGE = Object.freeze({ lines: 50, chars: 3000 })

/** The owner's cut: a snippet bigger than this is a file, not a message. */
export const MAX_SEND_PAGES = 3

/** The send limit in the units a message is measured in. */
export const SEND_LIMIT = Object.freeze({
  lines: A4_PAGE.lines * MAX_SEND_PAGES,
  chars: A4_PAGE.chars * MAX_SEND_PAGES,
})

/** Lines in `text` (a trailing newline does not open a new line). */
export function countLines(text) {
  const s = normalizeNewlines(text)
  if (s === '') return 0
  const body = s.endsWith('\n') ? s.slice(0, -1) : s
  return body.split('\n').length
}

/**
 * How big a snippet is: `{ lines, chars, pages }`.
 * `pages` is the worse of the two ratios, so 300 short lines and one
 * 9000-character line both read as three pages.
 */
export function measureCode(text) {
  const s = normalizeNewlines(text)
  const lines = countLines(s)
  const chars = s.length
  const pages = Math.max(lines / A4_PAGE.lines, chars / A4_PAGE.chars)
  return { lines, chars, pages }
}

/** Is this snippet past the send limit? (exactly at the limit is allowed) */
export function overSendLimit(text) {
  const m = measureCode(text)
  return m.lines > SEND_LIMIT.lines || m.chars > SEND_LIMIT.chars
}

/**
 * The fenced code blocks of a body that are too big to send.
 * Returns `[{ index, lang, lines, chars, pages }]`, `index` counting code
 * blocks (not all blocks), so a caller can name "the 2nd code block".
 */
export function oversizeBlocks(body) {
  const out = []
  let i = 0
  for (const b of codeBlocksOf(body)) {
    if (b.type !== 'code') continue
    i += 1
    if (!overSendLimit(b.text)) continue
    const m = measureCode(b.text)
    out.push({ index: i, lang: b.lang, lines: m.lines, chars: m.chars, pages: m.pages })
  }
  return out
}

/**
 * The refusal a composer shows instead of sending, or null when the body is
 * fine. i18n-ready by construction: a key plus its parameters, never a
 * sentence — the 19 catalogues own the wording.
 */
export function sendLimitError(body) {
  const over = oversizeBlocks(body)
  if (over.length === 0) return null
  const worst = over.reduce((a, b) => (b.pages > a.pages ? b : a))
  return {
    key: 'code.too_big',
    params: {
      pages: MAX_SEND_PAGES,
      lines: SEND_LIMIT.lines,
      chars: SEND_LIMIT.chars,
      actual_lines: worst.lines,
      actual_chars: worst.chars,
    },
    blocks: over,
  }
}
