/**
 * Slack-style ``` code blocks and `inline code` for message bodies.
 *
 * The wire stays plain text with Markdown fences (no new message field, no
 * v:1 change), so boxes and agents read the same fences a human typed. This
 * module only turns that text into a tree of plain strings; the WUI renders
 * the tree with Vue text interpolation (MessageBody.vue), never innerHTML, so
 * nothing in a body can become markup.
 *
 * Rules (Slack's, plus an optional language label):
 *   - a run of 3+ backticks opens a fence anywhere on a line; the next run of
 *     at least as many backticks closes it, on any line
 *   - ```lang<newline> labels the block (a short word, then a newline)
 *   - one newline right after the opener and one right before the closer are
 *     dropped, so ```\ncode\n``` holds exactly "code"
 *   - an unclosed fence that starts a line runs to the end of the body (an
 *     agent's truncated output still reads as code); one opened mid-line
 *     stays literal text, as in Slack
 *   - 1 or 2 backticks open inline code closed by the same run on the same
 *     line; a ``` inside such a span is content, not a fence
 *   - CRLF / CR are read as LF
 *   - a line that is exactly {{wiki}} opens a markdown region; a line that
 *     is exactly {{/wiki}} closes it. Inside, headings, lists, quotes and
 *     emphasis render. An unclosed opener stays ordinary text. A fence
 *     inside the region can hold the closer as code.
 *
 * Pure: node tests import this file directly.
 */
import { classifyHref, linkOpen } from './link-target.mjs'
import { BIDI_CLASS } from './bidi.mjs'
import { BOX_ID_SRC, PARTICIPANT_ID_SRC } from './agent-id.mjs'
import { activeIdIndex, linkifyBlocks, linkifyMarkdown, noteIds } from './id-link-gate.mjs'
import { phoneBlocks } from './contact-links.mjs'
import { activeCommitLinker } from './commit-link-hook.mjs'
import { activeDocPathLinker } from './doc-path-hook.mjs'
import { activeIssueLinker } from './issue-link-hook.mjs'
import { fenceWidth, normalizeNewlines, tokenize, wikiRegions } from './code-fence-core.mjs'

// SPL-7606: the tokenizer and the composer's fence helpers live in
// code-fence-core.mjs (the composer imports them there, without this
// renderer); named here too for every other importer.
export { closeOpenFence, exitFence, fenceStateAt, normalizeNewlines, tokenize, wikiRegions } from './code-fence-core.mjs'

/*
 * Links. Only plain text is scanned: ``` blocks and `inline code`
 * never reach here, and a mention or **bold** that starts first wins its run.
 * Three shapes, three schemes, nothing else:
 *   http:// https://   -> the text as written
 *   www.<host>         -> https://<text>
 *   a bare email       -> mailto:<text>
 * javascript:, data:, vbscript:, file: and the rest have no shape here, so
 * they stay text. A URL may not start glued to a word, a slash, a dot, a
 * colon or an @, so `javascript:https://…` and `x//www.…` stay text too.
 */
// Bidi controls (BIDI_CLASS, stripBidiControls) live in bidi.mjs so a
// first-paint caller (channel-feed.mjs) can strip a display name without
// pulling this whole markdown renderer into the initial chunk (027 budget).
// Re-exported here so existing importers of code-blocks keep working.
export { stripBidiControls } from './bidi.mjs'

/* an @mention: an id in either form (spec 061), with its @<box> (spec 058) */
const MENTION_ID_SRC = `${PARTICIPANT_ID_SRC}(?:@${BOX_ID_SRC})?`
const URL_SRC = String.raw`(?<![\w/.:@-])(?:[Hh][Tt][Tt][Pp][Ss]?:\/\/|[Ww][Ww][Ww]\.)[^\s<>\x60${BIDI_CLASS}]+`
const EMAIL_SRC = String.raw`(?<![\w.%+/:@-])[A-Za-z0-9._%+-]+@[A-Za-z0-9-]+(?:\.[A-Za-z0-9-]+)*\.[A-Za-z]{2,}`
const LINK_RE = new RegExp(`(${URL_SRC})|(${EMAIL_SRC})`, 'g')
const RICH_RE = new RegExp(
  String.raw`\*\*([^*\n]+)\*\*|@(${MENTION_ID_SRC})|(${URL_SRC})|(${EMAIL_SRC})`,
  'g',
)

const count = (s, c) => s.split(c).length - 1

/** Sentence punctuation after a URL is not part of it; a balanced ( ) is. */
function trimUrl(u) {
  for (;;) {
    const c = u[u.length - 1]
    if ('.,;:!?*'.includes(c)) u = u.slice(0, -1)
    else if (c === ')' && count(u, '(') < count(u, ')')) u = u.slice(0, -1)
    else if (c === ']' && count(u, '[') < count(u, ']')) u = u.slice(0, -1)
    else if (c === '}' && count(u, '{') < count(u, '}')) u = u.slice(0, -1)
    else if ((c === "'" || c === '"') && count(u, c) % 2 === 1) u = u.slice(0, -1)
    else return u
  }
}

const SCHEMES = new Set(['http:', 'https:', 'mailto:'])

/** The link part of a URL / www / email match, or null when it is not one. */
function toLink(url, email) {
  if (email !== undefined) return { type: 'link', text: email, href: 'mailto:' + email }
  const text = trimUrl(url)
  const www = /^www\./i.test(text)
  if (!/^(?:https?:\/\/|www\.)[A-Za-z0-9]/i.test(text)) return null
  const href = www ? 'https://' + text : text
  try {
    const u = new URL(href)
    if (!SCHEMES.has(u.protocol) || !u.hostname) return null
  } catch {
    return null
  }
  return { type: 'link', text, href }
}

function splitRuns(s, re, part) {
  const parts = []
  let last = 0
  for (const m of s.matchAll(re)) {
    const p = part(m)
    if (!p) continue
    const len = p.len ?? (p.type === 'link' ? p.text.length : m[0].length)
    if (m.index > last) parts.push({ type: 'text', text: s.slice(last, m.index) })
    parts.push(p.len !== undefined ? { type: p.type, text: p.text, href: p.href } : p)
    last = m.index + len
  }
  if (last < s.length) parts.push({ type: 'text', text: s.slice(last) })
  return parts
}

/** Split plain text into text / link parts. */
export function linkParts(text) {
  return splitRuns(String(text), LINK_RE, (m) => toLink(m[1], m[2]))
}

/** Split plain text into text / strong / mention / link parts. */
export function richParts(text) {
  return splitRuns(String(text), RICH_RE, (m) => {
    if (m[1] !== undefined) return { type: 'strong', text: m[1] }
    if (m[2] !== undefined) return { type: 'mention', text: '@' + m[2] }
    return toLink(m[3], m[4])
  })
}

function trimPara(p) {
  const parts = p.parts.slice()
  if (parts[0]?.type === 'text') parts[0] = { ...parts[0], text: parts[0].text.replace(/^\n+/, '') }
  const k = parts.length - 1
  if (parts[k]?.type === 'text') parts[k] = { ...parts[k], text: parts[k].text.replace(/\n+$/, '') }
  return { type: 'para', parts: parts.filter((x) => x.text !== '') }
}

/**
 * The render tree of a body: blocks of
 *   { type: 'code', text, lang, closed }
 *   { type: 'para'|'quote', parts }
 *   { type: 'heading', level, parts }
 *   { type: 'list', ordered, items: [{ parts }] }
 * parts are { type: 'text'|'strong'|'em'|'mention'|'inline', text }
 *         or { type: 'link', text, href }
 * Every `text` is a raw string for text interpolation — never HTML.
 */
/* Matches inline markdown inside a line (not full-string anchored because
   plain text, mentions and URLs sit side by side on the same line). */
const WIKI_RE = new RegExp(
  String.raw`\[([^\]\n]{1,200})\]\(([^)\s]+)\)|\*\*([^*\n]+)\*\*|(?<![\w*\\])\*(?![\s*])([^*\n]*[^\s*\\]|[^\s*])\*(?![\w*])|(?<![\w_\\])__(?![\s_])([^_\n]*[^\s_\\]|[^\s_])__(?![\w_])|(?<![\w_\\])_(?![\s_])([^_\n]*[^\s_\\]|[^\s_])_(?![\w_])|@(${MENTION_ID_SRC})|` + `(${URL_SRC})|(${EMAIL_SRC})`,
  'g',
)

function mdLink(label, href) {
  const text = String(label || '').trim()
  const raw = String(href || '').trim()
  if (!text || !raw) return null
  if (/^mailto:/i.test(raw)) {
    const addr = raw.slice(7)
    if (!/^[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}$/.test(addr)) return null
    return { type: 'link', text, href: 'mailto:' + addr }
  }
  const c = classifyHref(raw)
  if (!c || c.href.startsWith('mailto:')) return null
  return { type: 'link', text, href: c.href }
}

/** Emphasis and markdown links, only inside a wiki region or inline title. */
function wikiRich(text) {
  return splitRuns(String(text), WIKI_RE, (m) => {
    if (m[1] !== undefined) {
      const link = mdLink(m[1], m[2])
      return link && { ...link, len: m[0].length }
    }
    if (m[3] !== undefined) return { type: 'strong', text: m[3] }
    if (m[4] !== undefined) return { type: 'em', text: m[4] }
    if (m[5] !== undefined) return { type: 'strong', text: m[5] }
    if (m[6] !== undefined) return { type: 'em', text: m[6] }
    if (m[7] !== undefined) return { type: 'mention', text: '@' + m[7] }
    return toLink(m[8], m[9])
  })
}

function wikiParts(text) {
  const parts = []
  for (const t of tokenize(text)) {
    if (t.type === 'inline') parts.push({ type: 'inline', text: t.text })
    else if (t.type === 'code') parts.push({ type: 'text', text: t.text })
    else parts.push(...wikiRich(t.text))
  }
  return parts.filter((p) => p.text !== '')
}

function wikiBlocks(src) {
  const lines = normalizeNewlines(src).replace(/^\n+|\n+$/g, '').split('\n')
  const blocks = []
  let i = 0
  while (i < lines.length) {
    const line = lines[i]
    if (line.trim() === '') { i += 1; continue }
    const width = fenceWidth(line)
    if (width) {
      let lang = line.slice(width).trim()
      if (!/^[A-Za-z0-9_+#.-]{1,24}$/.test(lang)) lang = ''
      const body = []
      i += 1
      let closed = false
      while (i < lines.length) {
        if (lines[i].startsWith('`'.repeat(width))) { closed = true; i += 1; break }
        body.push(lines[i])
        i += 1
      }
      blocks.push({ type: 'code', text: body.join('\n'), lang, closed })
      continue
    }
    const heading = /^(#{1,3})[ \t]+(\S.*)$/.exec(line)
    if (heading) {
      blocks.push({ type: 'heading', level: heading[1].length, parts: wikiParts(heading[2].trim()) })
      i += 1
      continue
    }
    const ul = /^[-*] /.test(line)
    const ol = /^\d+\. /.test(line)
    if (ul || ol) {
      const items = []
      while (i < lines.length && (ol ? /^\d+\. /.test(lines[i]) : /^[-*] /.test(lines[i]))) {
        const item = lines[i].replace(ol ? /^\d+\. / : /^[-*] /, '')
        items.push({ parts: wikiParts(item) })
        i += 1
      }
      blocks.push({ type: 'list', ordered: ol, items })
      continue
    }
    if (line.startsWith('>')) {
      const quoted = []
      while (i < lines.length && lines[i].startsWith('>')) {
        quoted.push(lines[i].replace(/^>[ \t]?/, ''))
        i += 1
      }
      blocks.push({ type: 'quote', parts: wikiParts(quoted.join('\n')) })
      continue
    }
    const para = []
    while (i < lines.length && lines[i].trim() !== '' && !fenceWidth(lines[i]) && !/^(#{1,3})[ \t]+\S/.test(lines[i]) && !/^[-*] /.test(lines[i]) && !/^\d+\. /.test(lines[i]) && !lines[i].startsWith('>')) {
      para.push(lines[i])
      i += 1
    }
    const parts = wikiParts(para.join('\n'))
    if (parts.length) blocks.push({ type: 'para', parts })
  }
  return blocks
}

function plainBlocks(src) {
  const blocks = []
  let para = null
  for (const t of tokenize(src)) {
    if (t.type === 'code') {
      para = null
      blocks.push({ type: 'code', text: t.text, lang: t.lang, closed: t.closed })
      continue
    }
    if (!para) {
      para = { type: 'para', parts: [] }
      blocks.push(para)
    }
    if (t.type === 'inline') para.parts.push({ type: 'inline', text: t.text })
    else para.parts.push(...richParts(t.text))
  }
  return blocks
    .map((b) => (b.type === 'para' ? trimPara(b) : b))
    .filter((b) => b.type === 'code' || b.parts.length > 0)
}

/**
 * isId for the commit linker: an 8-hex token that is (the start of) a known
 * topic or message stays an id, never a commit (owner read msg ids as commits).
 */
function idTokenOf(index) {
  if (!index || index.empty) return () => false
  return (tok) => {
    const k = String(tok || '').toLowerCase()
    return k.length === 8 && (index.topicsByPrefix.has(k) || index.messagesByPrefix.has(k))
  }
}

function enrichBlocks(src, blocks) {
  // Ids link from the catalog the front layer registered. Empty in a unit
  // test, so this returns the same tree it always did.
  const index = activeIdIndex()
  if (!index.empty) noteIds(src, index)
  // SPL-1609: phone numbers first, so no id / hash linker reads their digits
  const phoned = phoneBlocks(blocks)
  const linked = index.empty ? phoned : linkifyBlocks(phoned, index)
  // Commit hashes after the ids (commit-links.ts): null until it loads.
  const commits = activeCommitLinker()
  const hashed = commits ? commits.blocks(linked, idTokenOf(index)) : linked
  // SPL-1592: a repo doc path written as text opens /docs (doc-paths.mjs)
  const docs = activeDocPathLinker(src)
  const pathed = docs ? docs.blocks(hashed) : hashed
  // Issue keys last (issue-key-links.mjs): null until the prefix is known.
  const issues = activeIssueLinker()
  return issues ? issues.blocks(pathed) : pathed
}

export function parseBody(src) {
  const blocks = []
  for (const region of wikiRegions(src)) {
    blocks.push(...(region.type === 'wiki' ? wikiBlocks(region.text) : plainBlocks(region.text)))
  }
  return enrichBlocks(src, blocks)
}

function flattenTitleLine(body) {
  const head = normalizeNewlines(String(body ?? '')).slice(0, 4096)
  return head
    .split('\n')
    .map((line) => {
      if (/^\s*(```|~~~)/.test(line)) return ''
      if (/^\s*\{\{\/?wiki\}\}\s*$/.test(line)) return ''
      return line
        .replace(/```[^\s`]*/g, ' ')
        .replace(/^\s*(>\s?)+/, '')
        .replace(/^\s{0,3}#{1,6}[ \t]+/, '')
        .replace(/[ \t]+#+\s*$/, '')
        .replace(/^\s*(?:[-*+]|\d+[.)])[ \t]+(?:\[[ xX]\][ \t]+)?/, '')
    })
    .join(' ')
    .replace(/\s+/g, ' ')
    .trim()
}

function truncateParts(parts, max) {
  if (!(max > 0)) return parts
  const total = parts.reduce((n, p) => n + Array.from(String(p.text || '')).length, 0)
  if (total <= max) return parts
  const out = []
  let left = max
  for (const p of parts) {
    if (left <= 0) break
    const chars = Array.from(String(p.text || ''))
    if (chars.length <= left) {
      out.push(p)
      left -= chars.length
    } else {
      out.push({ ...p, text: chars.slice(0, left).join('') })
      break
    }
  }
  while (out.length) {
    const last = out[out.length - 1]
    const trimmed = String(last.text || '').replace(/\s+$/, '')
    if (trimmed) { out[out.length - 1] = { ...last, text: trimmed }; break }
    out.pop()
  }
  if (out.length && out[out.length - 1].type === 'text') {
    out[out.length - 1] = { ...out[out.length - 1], text: out[out.length - 1].text + '…' }
  } else {
    out.push({ type: 'text', text: '…' })
  }
  return out
}

/**
 * Inline-only parts for a collapsed topic title (MessageRuns): strips block
 * markers, parses inline bold/italic/code/links/mentions, and cuts visible
 * text at `max` code points (90) plus an ellipsis.
 */
export function titleInlineParts(body, max = 90) {
  const flat = flattenTitleLine(body)
  if (!flat) return []
  const parts = wikiParts(flat)
  if (!parts.length) return []
  const enriched = enrichBlocks(flat, [{ type: 'para', parts }])
  return truncateParts(enriched[0]?.parts || [], max)
}

/**
 * The start/stop marker for rendered markdown (SPL-73): a fence tagged `md`
 * or `markdown`, any case. Its text renders as markdown (markdown.mjs,
 * MarkdownBlock.vue); every other fence stays a code block. Tag the fence
 * `text` to show markdown source instead.
 */
export function isMarkdownLang(lang) {
  return /^(?:md|markdown)$/i.test(String(lang ?? ''))
}

/** Does the text hold at least one markdown block or {{wiki}} region? */
export function hasMarkdownBlock(src) {
  return wikiRegions(src).some((r) => r.type === 'wiki') ||
    tokenize(src).some((t) => t.type === 'code' && isMarkdownLang(t.lang))
}

function esc(s) {
  return String(s).replace(/&/g, '&amp;').replace(/</g, '&lt;').replace(/>/g, '&gt;').replace(/"/g, '&quot;')
}

function partsHtml(parts, origin) {
  return (parts || []).map((p) => {
    if (p.type === 'inline') return `<code>${esc(p.text)}</code>`
    if (p.type === 'strong') return `<strong>${esc(p.text)}</strong>`
    if (p.type === 'em') return `<em>${esc(p.text)}</em>`
    if (p.type === 'mention') return `<span class="mention">${esc(p.text)}</span>`
    if (p.type === 'link') {
      const open = linkOpen(p.href, origin)
      if (!open) return esc(p.text)
      const extra = open.internal ? '' : ` target="_blank" rel="${open.rel}"`
      // an internal link may be rewritten to its canonical https product URL
      // (SPL-951 regression: a www or http link to this site); an external
      // link keeps the href exactly as written.
      const href = open.internal ? open.href : p.href
      const text = p.code ? `<code>${esc(p.text)}</code>` : esc(p.text)
      return `<a class="msg-link" href="${esc(href)}"${extra}>${text}</a>`
    }
    return esc(p.text).replace(/\n/g, '<br>')
  }).join('')
}

/**
 * Escaped HTML of a body, for callers that need a string (tests, previews).
 * The WUI itself renders parseBody through MessageBody.vue, not this.
 */
export function bodyToHtml(src, origin) {
  return parseBody(src).map((b) => {
    if (b.type === 'code') {
      const label = b.lang ? ` data-lang="${esc(b.lang)}"` : ''
      return `<pre${label}><code>${esc(b.text)}</code></pre>`
    }
    if (b.type === 'heading') return `<h${b.level + 1}>${partsHtml(b.parts, origin)}</h${b.level + 1}>`
    if (b.type === 'list') {
      const tag = b.ordered ? 'ol' : 'ul'
      return `<${tag}>${b.items.map((item) => `<li>${partsHtml(item.parts, origin)}</li>`).join('')}</${tag}>`
    }
    if (b.type === 'quote') return `<blockquote>${partsHtml(b.parts, origin)}</blockquote>`
    return partsHtml(b.parts, origin)
  }).join('')
}

/* ---------- composer state ---------- */

/**
 * What Enter does in the message composer.
 *
 * Owner, 2026-09-23: a bare Enter always inserts a newline, inside a ```
 * block and outside it. Ctrl+Enter and Cmd+Enter send. Shift and Alt do not.
 * `inCode`, `shift` and `alt` stay in the argument so a caller can still pass
 * the key state; they do not change the answer.
 *
 * Message edit does not use this. Enter still commits an edit (msg-edit.mjs,
 * the owner's order of 2026-09-22).
 *
 * SPL-976: the composer no longer calls this either; every text field reads
 * Enter through utils/submit-key.mjs (Settings -> Behaviour -> "Text fields"),
 * whose 'ctrl-enter' mode is exactly this rule.
 */
export function enterAction({ mod = false } = {}) {
  return mod ? 'send' : 'newline'
}

/* ---------- markdown without a fence (SPL-975) ---------- */

/*
 * Owner, 2026-09-26 (topic 467d6325): markdown renders WITHOUT a fence, all
 * of the major syntax plus GFM and HTML tables. A body whose text outside
 * ``` blocks holds block or emphasis markdown renders whole as markdown
 * (markdownSource -> markdown.mjs, lazily); every other body keeps parseBody,
 * so a plain line, a **bold** word, a link or a code block renders as before.
 */
const MD_LINE_RES = [
  /^ {0,3}#{1,6}[ \t]+\S/m, // heading
  /^[ \t]*(?:[-*+]|\d{1,9}[.)])[ \t]+\S/m, // bulleted / numbered list
  /^ {0,3}>/m, // quote
]
const MD_SPAN_RES = [
  /(?<![\w*\\])\*(?![\s*])[^*\n]*[^\s*\\]\*(?![\w*])|(?<![\w*\\])\*[^\s*]\*(?![\w*])/, // *em*
  /(?<![\w_\\])_(?![\s_])[^_\n]*[^\s_\\]_(?![\w_])|(?<![\w_\\])_[^\s_]_(?![\w_])/, // _em_
  /~~[^~\n]+~~/, // strike
  /\[[^\]\n]+\]\([^)\s]+\)/, // [link](url)
  /<table[\s>]/i, // HTML table
]
const CELL_SEP = String.raw`[ \t]*:?-+:?[ \t]*`
/* a GFM delimiter row: |---|:-:| or ---|--- or a one-column |---| */
const TABLE_SEP_RE = new RegExp(String.raw`^[ \t]*(?:\|?${CELL_SEP}(?:\|${CELL_SEP})+\|?|\|${CELL_SEP}\|)[ \t]*$`)

function hasPipeTable(s) {
  const lines = s.split('\n')
  return lines.some((l, i) => i > 0 && lines[i - 1].includes('|') && TABLE_SEP_RE.test(l))
}

/** The body's text outside code, `inline code` as a placeholder word. */
function proseOf(src) {
  return tokenize(src).map((t) => (t.type === 'text' ? t.text : t.type === 'inline' ? 'x' : '\n')).join('')
}

/** Does the text outside ``` blocks hold markdown that parseBody would show raw? */
export function looksLikeMarkdown(src) {
  const s = proseOf(src)
  if (MD_LINE_RES.some((re) => re.test(s)) || MD_SPAN_RES.some((re) => re.test(s))) return true
  return hasPipeTable(s)
}

function longestRun(s) {
  let best = 0
  for (const m of String(s).matchAll(/`+/g)) best = Math.max(best, m[0].length)
  return best
}

/**
 * The body as one CommonMark source. The body's own fences stay Slack's
 * (tokenize): a code block is re-fenced on its own lines with a fence longer
 * than any backtick run inside it, a ```md / ```markdown block is unwrapped
 * (its text IS the markdown), and a {{wiki}} / {{/wiki}} line is dropped.
 */
export function markdownSource(src) {
  const index = activeIdIndex()
  if (!index.empty) noteIds(src, index)
  const commits = activeCommitLinker()
  const issues = activeIssueLinker()
  const isId = idTokenOf(index)
  const ids = (s) => (index.empty ? s : linkifyMarkdown(s, index))
  const hashed = (s) => (commits ? commits.markdown(ids(s), isId) : ids(s))
  const plain = (s) => (issues ? issues.markdown(hashed(s)) : hashed(s))
  /* t1 0f2ed820: a code span that is only an issue key or a commit hash links */
  const codeHref = (s, before) => (issues && issues.inline(s)) || (commits && commits.inline ? commits.inline(s, isId, before) : '')
  let out = ''
  const block = (s) => {
    if (out && !out.endsWith('\n')) out += '\n'
    if (out && !out.endsWith('\n\n')) out += '\n'
    out += s + '\n\n'
  }
  for (const region of wikiRegions(src)) {
    if (region.type === 'wiki') { block(plain(region.text)); continue }
    for (const t of tokenize(region.text)) {
      if (t.type === 'text') out += plain(t.text)
      else if (t.type === 'inline') {
        const fence = '`'.repeat(longestRun(t.text) + 1)
        const pad = t.text.startsWith('`') || t.text.endsWith('`') ? ' ' : ''
        const code = fence + pad + t.text + pad + fence
        const href = codeHref(t.text, out)
        out += href ? '[' + code + '](' + href + ')' : code
      } else if (isMarkdownLang(t.lang)) block(plain(t.text))
      else {
        const fence = '`'.repeat(Math.max(3, longestRun(t.text) + 1))
        block(fence + (t.lang || '') + '\n' + t.text + '\n' + fence)
      }
    }
  }
  return out.replace(/\n+$/, '')
}

const MENTION_RE = new RegExp(String.raw`(?<![\w@])@(${MENTION_ID_SRC})`, 'g')

/** Split rendered markdown text into text / mention parts (MessageRuns). */
export function mentionParts(text) {
  return splitRuns(String(text), MENTION_RE, (m) => ({ type: 'mention', text: '@' + m[1] }))
}
