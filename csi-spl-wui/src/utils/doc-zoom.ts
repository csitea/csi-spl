/**
 * SPL-7594 (owner HUM-10, topic a07661cf, msg 36181bd7): a click on a
 * picture, a video, a diagram or a code block of a Qto doc "covers as much as
 * possible the screen area without distorting the relations in the picture".
 * Pictures and videos open the blog's viewer (BlogLightbox, owner msg
 * c844d92c: "clone it"); a diagram or a code block opens DocZoom.
 *
 * Pure: no DOM, no i18n. The viewer, the composable and the node tests import
 * the same functions, so the fit the test checks is the fit the page draws.
 * TypeScript, not .mjs: the .mjs shim list may only shrink (mjs-shims-exist).
 */
import type { MdNode } from '~/utils/markdown.mjs'

/** the viewer's margins in CSS px: room for the close bar on top, the 16px phone gutter elsewhere */
export const ZOOM_PAD = Object.freeze({ top: 56, side: 16, bottom: 16 })

/** what a click may enlarge: a picture, a video, a diagram (SPL-7596 draws it as svg.qto-diagram), a code block's lines */
export const ZOOM_TARGETS = 'img, video, svg.qto-diagram, .code-block pre'

/** a click on one of these stays theirs: a caption, a button, a link, a field */
export const ZOOM_SKIP = 'button, a, input, textarea, select, figcaption, label'

/** the height of a video's own control bar in CSS px: a click there plays, seeks or mutes it, never enlarges */
export const VIDEO_BAR_PX = 48

/** is a click at height `y` on a video whose box ends at `bottom` on its control bar? */
export function inVideoBar(bottom: number, y: number): boolean {
  return y >= bottom - VIDEO_BAR_PX
}

/**
 * The largest width x height of a `w` x `h` box that fits a `vw` x `vh`
 * viewport less the pads, with the same w/h ratio. A box with no size yet
 * (0 or NaN) gets null: the viewer waits for its natural size.
 */
export function zoomFit(w: number, h: number, vw: number, vh: number): { width: number, height: number } | null {
  if (!(w > 0) || !(h > 0)) return null
  const aw = Math.max(1, vw - 2 * ZOOM_PAD.side)
  const ah = Math.max(1, vh - ZOOM_PAD.top - ZOOM_PAD.bottom)
  const k = Math.min(aw / w, ah / h)
  return { width: w * k, height: h * k }
}

export type DocCode = { text: string, lang: string }

/**
 * The code blocks of a markdown tree (markdown.mjs markdownTree), in page
 * order, as MarkdownBlock draws them: every <pre> is one CodeBlock, an empty
 * fence too, except a diagram fence (`isDiagram(lang)`), which is drawn as an
 * svg. The card holds only a preview (20 lines), so the viewer takes the
 * whole source from here: the n-th .code-block of a run is entry n.
 */
export function codeBlocksOf(tree: MdNode[], isDiagram: (lang: string) => boolean): DocCode[] {
  const out: DocCode[] = []
  const walk = (n: MdNode) => {
    if (typeof n === 'string') return
    if (n.tag !== 'pre') return n.children.forEach(walk)
    const lang = n.attrs['data-lang'] || ''
    if (isDiagram(lang)) return
    const code = n.children[0]
    const text = typeof code === 'string' ? code : (code?.children || []).filter((c): c is string => typeof c === 'string').join('')
    out.push({ text: text.replace(/\n$/, ''), lang })
  }
  tree.forEach(walk)
  return out
}
