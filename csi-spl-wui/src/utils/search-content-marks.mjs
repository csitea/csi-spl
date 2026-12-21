/**
 * SPL-8860 (owner HUM-10, t1 81589015 msg bde25cb7): while the search panel is
 * open, the searched words are marked in the opened content on the right too,
 * not only in the results pane. Pure helpers, no Vue and no global DOM:
 *
 * - searchMarkTerms(query): the free-text terms of a search-v1 query (spec 003
 *   contracts/search-v1.md section 2): words and "phrases"; operators
 *   (`in:x`, `from:"a b"`), negated terms (`-x`, `NOT x`), `OR` / `AND` and
 *   parentheses mark nothing.
 * - termRanges(text, terms): [start, end) UTF-16 offsets of every match in one
 *   string, merged. A word matches as the search matches it: a whole word,
 *   case-insensitively (the `simple` FTS configuration, no stemming); `word*`
 *   makes it a prefix; a phrase matches its words adjacent and in order.
 * - contentMarkSpans(root, terms): walks the TEXT NODES under `root` and
 *   returns { node, start, end } per match. It never reads an attribute (a
 *   link's href is not text) and skips fenced code (`pre`, `.code-block`),
 *   editable fields, script and style. Inline `code` and a link's visible text
 *   are text the reader sees, so they are marked.
 *
 * Nothing here changes the DOM: the caller paints the spans with the CSS
 * Custom Highlight API, so markup in a body stays text and the nodes stay the
 * renderer's (composables/useSearchContentMarks.ts).
 */

const WORD_CH = '[\\p{L}\\p{N}_]'
const EDGE_BEFORE = `(?<!${WORD_CH})`
const EDGE_AFTER = `(?!${WORD_CH})`
const RUN_RX = /[\p{L}\p{N}_]+/gu
const OPERATOR_RX = /^-?[A-Za-z]+:/

function escapeRx(s) {
  return s.replace(/[.*+?^${}()|[\]\\]/g, '\\$&')
}

/** query → raw tokens; a quoted run is one token { phrase: true } */
function tokensOf(query) {
  const out = []
  const s = String(query ?? '')
  let i = 0
  while (i < s.length) {
    const ch = s[i]
    if (/\s/.test(ch) || ch === '(' || ch === ')') { i++; continue }
    if (ch === '"') {
      const end = s.indexOf('"', i + 1)
      const stop = end < 0 ? s.length : end
      out.push({ text: s.slice(i + 1, stop), phrase: true })
      i = stop + 1
      continue
    }
    let j = i
    while (j < s.length && !/\s/.test(s[j]) && s[j] !== '(' && s[j] !== ')') {
      if (s[j] === '"') { /* an operator's quoted value: one token */
        const end = s.indexOf('"', j + 1)
        j = end < 0 ? s.length : end + 1
      } else j++
    }
    out.push({ text: s.slice(i, j), phrase: false })
    i = j
  }
  return out
}

/** the free-text terms of a query: [{ words: string[], prefix: boolean }] */
export function searchMarkTerms(query) {
  const terms = []
  let negateNext = false
  for (const tok of tokensOf(query)) {
    if (!tok.phrase && (tok.text === 'OR' || tok.text === 'AND')) continue
    if (!tok.phrase && tok.text === 'NOT') { negateNext = true; continue }
    if (negateNext) { negateNext = false; continue }
    if (!tok.phrase && (tok.text.startsWith('-') || OPERATOR_RX.test(tok.text))) continue
    const words = tok.text.match(RUN_RX) || []
    if (!words.length) continue
    const prefix = !tok.phrase && tok.text.endsWith('*')
    terms.push({ words, prefix })
  }
  return terms
}

function termRx(term) {
  const body = term.words.map(escapeRx).join(`[^\\p{L}\\p{N}_]+`)
  return new RegExp(EDGE_BEFORE + body + (term.prefix ? '' : EDGE_AFTER), 'giu')
}

/** compiled once per term list; termRanges and contentMarkSpans take either */
export function compileTerms(terms) {
  if (terms && terms.compiled) return terms
  const list = (Array.isArray(terms) ? terms : []).filter((t) => t && Array.isArray(t.words) && t.words.length)
  return { compiled: true, rxs: list.map(termRx) }
}

/** [start, end) offsets of every match of the terms in `text`, sorted and merged */
export function termRanges(text, terms) {
  const s = String(text ?? '')
  const { rxs } = compileTerms(terms)
  const spans = []
  for (const rx of rxs) {
    rx.lastIndex = 0
    for (const m of s.matchAll(rx)) {
      if (m[0].length) spans.push([m.index, m.index + m[0].length])
    }
  }
  spans.sort((a, b) => a[0] - b[0])
  const merged = []
  for (const [a, b] of spans) {
    const last = merged.at(-1)
    if (last && a <= last[1]) last[1] = Math.max(last[1], b)
    else merged.push([a, b])
  }
  return merged
}

const SKIP_TAGS = new Set(['PRE', 'SCRIPT', 'STYLE', 'TEXTAREA', 'INPUT', 'SELECT', 'NOSCRIPT', 'TEMPLATE'])

/** an element whose text is not marked: fenced code, an editable field, script */
export function skipsElement(el) {
  const tag = String(el.nodeName || '').toUpperCase()
  if (SKIP_TAGS.has(tag)) return true
  const cls = typeof el.getAttribute === 'function' ? String(el.getAttribute('class') || '') : ''
  if (/(^|\s)code-block(\s|$)/.test(cls)) return true
  const ce = typeof el.getAttribute === 'function' ? el.getAttribute('contenteditable') : null
  return ce !== null && ce !== undefined && ce !== 'false'
}

/** every match under `root`, in document order: [{ node, start, end }] */
export function contentMarkSpans(root, terms) {
  const compiled = compileTerms(terms)
  const out = []
  if (!root || !compiled.rxs.length) return out
  const walk = (node) => {
    for (const child of Array.from(node.childNodes || [])) {
      if (child.nodeType === 3) {
        for (const [start, end] of termRanges(child.nodeValue, compiled)) out.push({ node: child, start, end })
      } else if (child.nodeType === 1 && !skipsElement(child)) {
        walk(child)
      }
    }
  }
  walk(root)
  return out
}
