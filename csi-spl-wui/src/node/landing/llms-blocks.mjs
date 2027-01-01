/**
 * The "For AI bots" section of the landing page (spec 116 section 9) is
 * src/public/llms.txt, parsed here at build time (nuxt.config
 * llmsSectionModule), so the page and the file cannot differ. Only the
 * markdown that file uses: `#` and `##` headings, a `>` quote, `-` and `1.`
 * lists and paragraphs, one line each; inside a line `code`, **bold** and
 * [text](url). tests/unit/llms-txt.test.mjs fails on anything left over.
 */

/** @typedef {{ s: string, code?: true, bold?: true, href?: string }} Part */
/** @typedef {{ tag: 'h3' | 'h4' | 'blockquote' | 'p' | 'ul' | 'ol', lines: Part[][] }} Block */

/** line start -> the element it makes; the page's own h1 and h2 stand above */
const LINE = [['h3', /^# /], ['h4', /^## /], ['blockquote', /^> /], ['ul', /^- /], ['ol', /^\d+\. /]]
const INLINE = /`([^`]+)`|\*\*([^*]+)\*\*|\[([^\]]+)\]\(([^)\s]+)\)/g

/** @param {string} line @returns {Part[]} */
function parts(line) {
  /** @type {Part[]} */
  const out = []
  let at = 0
  for (const m of line.matchAll(INLINE)) {
    if (m.index > at) out.push({ s: line.slice(at, m.index) })
    if (m[1]) out.push({ s: m[1], code: true })
    else if (m[2]) out.push({ s: m[2], bold: true })
    else out.push({ s: m[3], href: m[4] })
    at = m.index + m[0].length
  }
  if (at < line.length) out.push({ s: line.slice(at) })
  return out
}

/** @param {string} text @returns {Block[]} */
export function llmsBlocks(text) {
  /** @type {Block[]} */
  const out = []
  let open = ''
  for (const line of text.split('\n')) {
    const [tag, mark] = LINE.find(([, re]) => re.test(line)) || ['p', /^/]
    if (line.trim() && (tag === 'ul' || tag === 'ol') && open === tag) out.at(-1).lines.push(parts(line.replace(mark, '')))
    else if (line.trim()) out.push({ tag, lines: [parts(line.replace(mark, ''))] })
    open = line.trim() ? tag : ''
  }
  return out
}
