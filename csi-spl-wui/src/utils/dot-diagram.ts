import type { MdNode } from '~/utils/markdown.mjs'

/**
 * Graphviz diagrams in a Qto doc (SPL-7596, spec 190 section 10): a fenced
 * block tagged `dot` or `graphviz` renders as an SVG in the read view; the
 * editor keeps the source. The layout engine (@viz-js/viz, Graphviz compiled
 * to WASM) is a lazy chunk, loaded by DotDiagram.vue only when a doc holds
 * such a block. This file is pure: the fence tag test, the block detection
 * MarkdownBlock uses, and the SVG sanitiser run in node and in the browser.
 * TypeScript, not .mjs: the .mjs shim list may only shrink (mjs-shims-exist).
 */

/** A fence tag that draws a diagram: `dot` or `graphviz`, any case. */
export function isDotLang(lang: string | null | undefined): boolean {
  return /^(?:dot|graphviz)$/i.test(String(lang ?? '').trim())
}

/**
 * The dot source of one markdown.mjs node when it is a ```dot or
 * ```graphviz block (pre[data-lang] > code > text), else null.
 */
export function dotSourceOf(n: MdNode | null | undefined): string | null {
  if (!n || typeof n === 'string' || n.tag !== 'pre' || !isDotLang(n.attrs?.['data-lang'])) return null
  const code = n.children?.[0]
  if (typeof code === 'string') return code
  return (code?.children || []).filter((c): c is string => typeof c === 'string').join('')
}

/** How many ```dot / ```graphviz fences does a markdown text open? (SPL-7692: the diagrams a print waits for) */
export function dotBlockCount(text: string | null | undefined): number {
  const fence = /^[ \t]{0,3}(`{3,}|~{3,})[ \t]*([^\s`]*)[^\n]*$/gm
  return [...String(text ?? '').matchAll(fence)].filter((m) => isDotLang(m[2])).length
}

/** Does a markdown text hold at least one ```dot / ```graphviz fence? */
export function hasDotBlock(text: string | null | undefined): boolean {
  return dotBlockCount(text) > 0
}

/* What Graphviz's SVG output uses, nothing more: shapes, text, groups,
   gradients, and the links of a node's URL/href attribute (kept only as an
   in-page #fragment). Not here, so dropped with everything under it:
   script, foreignObject, style, use, image, animate*, set, iframe. */
const TAGS = new Set([
  'svg', 'g', 'title', 'desc', 'a', 'path', 'polygon', 'polyline', 'ellipse',
  'circle', 'rect', 'line', 'text', 'tspan', 'defs', 'lineargradient',
  'radialgradient', 'stop', 'clippath',
])

const ATTRS = new Set([
  'id', 'class', 'viewbox', 'width', 'height', 'x', 'y', 'x1', 'y1', 'x2', 'y2',
  'cx', 'cy', 'r', 'rx', 'ry', 'd', 'points', 'transform', 'fill', 'fill-opacity',
  'stroke', 'stroke-width', 'stroke-opacity', 'stroke-dasharray', 'stroke-linecap',
  'stroke-linejoin', 'font-family', 'font-size', 'font-weight', 'font-style',
  'text-anchor', 'text-decoration', 'dominant-baseline', 'opacity', 'offset',
  'stop-color', 'stop-opacity', 'gradientunits', 'gradienttransform',
  'preserveaspectratio', 'clip-path', 'xmlns', 'xmlns:xlink', 'version',
  'href', 'xlink:href', 'xlink:title', 'baseline-shift',
])

const SVG_NS = 'http://www.w3.org/2000/svg'
/* the one value each namespace declaration may carry */
const NS_VALUE: Record<string, string> = { 'xmlns': SVG_NS, 'xmlns:xlink': 'http://www.w3.org/1999/xlink' }
/* attributes that are plain text, never read as CSS: a backslash there is literal */
const TEXT_ATTRS = new Set(['xlink:title'])

/* a value that can run or fetch something: javascript:, data:, url(...) to another document */
const BAD_VALUE = /(?:javascript|vbscript|data)\s*:|url\s*\(\s*['"]?\s*(?!#)/i
/* a CSS escape: `u\72 l(` is url( to the browser, so a presentation value
   with a backslash goes (R7 W2); Graphviz never writes one there */
const CSS_ESCAPE = /\\/

/**
 * Sanitise a parsed SVG tree in place and say what went. `el` is a DOM
 * Element (or anything with tagName, attributes, children, removeAttribute
 * and remove). Drops every element outside the SVG namespace (an XHTML <a>
 * smuggled in by xmlns), every element not in TAGS (script, foreignObject,
 * style, image, use ...) with its subtree, every attribute not in ATTRS (all
 * on* handlers, style), any value that can run code or load a resource
 * (a CSS backslash escape included), an xmlns that is not SVG's, and
 * every link that is not an in-page #fragment (no external href).
 */
/** what sanitizeSvgTree touches of a DOM Element */
export type SvgNode = {
  tagName: string
  /** a DOM node's namespace; when present it must be SVG's */
  namespaceURI?: string | null
  attributes: ArrayLike<{ name: string, value: string }> & Iterable<{ name: string, value: string }>
  children: ArrayLike<SvgNode> & Iterable<SvgNode>
  removeAttribute(name: string): void
  remove(): void
}

export function sanitizeSvgTree(el: SvgNode): string[] {
  const dropped: string[] = []
  const walk = (node: SvgNode) => {
    const tag = String(node.tagName || '').toLowerCase()
    const foreign = node.namespaceURI !== undefined && node.namespaceURI !== SVG_NS
    if (!TAGS.has(tag) || foreign) {
      dropped.push(tag)
      node.remove()
      return
    }
    for (const a of [...node.attributes]) {
      const name = String(a.name).toLowerCase()
      const value = String(a.value ?? '')
      const link = name === 'href' || name === 'xlink:href'
      const nsBad = name in NS_VALUE && value !== NS_VALUE[name]
      const escaped = !TEXT_ATTRS.has(name) && CSS_ESCAPE.test(value)
      if (!ATTRS.has(name) || BAD_VALUE.test(value) || escaped || nsBad || (link && !value.startsWith('#'))) {
        dropped.push(`@${name}`)
        node.removeAttribute(a.name)
      }
    }
    for (const kid of [...node.children]) walk(kid)
  }
  walk(el)
  return dropped
}

/** The largest dot source drawn (characters): a bigger one fails with an error, no layout (R7 W3). */
export const MAX_DOT_CHARS = 64 * 1024

/** The class the rendered SVG carries, for the enlarge viewer (SPL-7594) to target. */
export const DIAGRAM_CLASS = 'qto-diagram'

/** The first error line Graphviz gave, trimmed, for the read view (never blank). */
export function dotErrorText(errors: { level?: string, message?: string }[] | null | undefined, fallback: string): string {
  const list = Array.isArray(errors) ? errors : []
  const e = list.find((x) => x && x.level !== 'warning') || list[0]
  const msg = String(e?.message ?? '').trim()
  return msg || String(fallback ?? '')
}
