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

/** Does a markdown text hold at least one ```dot / ```graphviz fence? */
export function hasDotBlock(text: string | null | undefined): boolean {
  const fence = /^[ \t]{0,3}(`{3,}|~{3,})[ \t]*([^\s`]*)[^\n]*$/gm
  for (const m of String(text ?? '').matchAll(fence)) if (isDotLang(m[2])) return true
  return false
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
  'href', 'xlink:href', 'xlink:title', 'target', 'baseline-shift',
])

/* a value that can run or fetch something: javascript:, data:, url(...) to another document */
const BAD_VALUE = /(?:javascript|vbscript|data)\s*:|url\s*\(\s*['"]?\s*(?!#)/i

/**
 * Sanitise a parsed SVG tree in place and say what went. `el` is a DOM
 * Element (or anything with tagName, attributes, children, removeAttribute
 * and remove). Drops every element not in TAGS (script, foreignObject,
 * style, image, use ...) with its subtree, every attribute not in ATTRS (all
 * on* handlers, style), any value that can run code or load a resource, and
 * every link that is not an in-page #fragment (no external href).
 */
/** what sanitizeSvgTree touches of a DOM Element */
export type SvgNode = {
  tagName: string
  attributes: ArrayLike<{ name: string, value: string }> & Iterable<{ name: string, value: string }>
  children: ArrayLike<SvgNode> & Iterable<SvgNode>
  removeAttribute(name: string): void
  remove(): void
}

export function sanitizeSvgTree(el: SvgNode): string[] {
  const dropped: string[] = []
  const walk = (node: SvgNode) => {
    const tag = String(node.tagName || '').toLowerCase()
    if (!TAGS.has(tag)) {
      dropped.push(tag)
      node.remove()
      return
    }
    for (const a of [...node.attributes]) {
      const name = String(a.name).toLowerCase()
      const value = String(a.value ?? '')
      const link = name === 'href' || name === 'xlink:href'
      if (!ATTRS.has(name) || BAD_VALUE.test(value) || (link && !value.startsWith('#'))) {
        dropped.push(`@${name}`)
        node.removeAttribute(a.name)
      }
    }
    for (const kid of [...node.children]) walk(kid)
  }
  walk(el)
  return dropped
}

/** The class the rendered SVG carries, for the enlarge viewer (SPL-7594) to target. */
export const DIAGRAM_CLASS = 'qto-diagram'

/** The first error line Graphviz gave, trimmed, for the read view (never blank). */
export function dotErrorText(errors: { level?: string, message?: string }[] | null | undefined, fallback: string): string {
  const list = Array.isArray(errors) ? errors : []
  const e = list.find((x) => x && x.level !== 'warning') || list[0]
  const msg = String(e?.message ?? '').trim()
  return msg || String(fallback ?? '')
}
