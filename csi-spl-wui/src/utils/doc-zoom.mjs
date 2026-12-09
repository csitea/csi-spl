/**
 * SPL-7594 (owner HUM-10, topic a07661cf, msg 36181bd7): a click on a
 * picture, a video, a diagram or a code block of a Qto doc "covers as much as
 * possible the screen area without distorting the relations in the picture".
 *
 * Pure: no DOM, no i18n. The viewer (DocZoom.vue) and the node tests import
 * the same functions, so the fit the test checks is the fit the page draws.
 */

/** the viewer's margins in CSS px: room for the close bar on top, the 16px phone gutter elsewhere */
export const ZOOM_PAD = Object.freeze({ top: 56, side: 16, bottom: 16 })

/** what a click may enlarge: a picture, a video, a diagram (SPL-7596 draws it as svg.qto-diagram), a code block's lines */
export const ZOOM_TARGETS = 'img, video, svg.qto-diagram, .code-block pre'

/** a click on one of these stays theirs: a caption, a button, a link, a field */
export const ZOOM_SKIP = 'button, a, input, textarea, select, figcaption, label'

/**
 * The largest width x height of a `w` x `h` box that fits a `vw` x `vh`
 * viewport less the pads, with the same w/h ratio. A box with no size yet
 * (0 or NaN) gets null: the viewer waits for its natural size.
 * @param {number} w @param {number} h @param {number} vw @param {number} vh
 * @returns {{ width: number, height: number } | null}
 */
export function zoomFit(w, h, vw, vh) {
  if (!(w > 0) || !(h > 0)) return null
  const aw = Math.max(1, vw - 2 * ZOOM_PAD.side)
  const ah = Math.max(1, vh - ZOOM_PAD.top - ZOOM_PAD.bottom)
  const k = Math.min(aw / w, ah / h)
  return { width: w * k, height: h * k }
}

const FENCE = /^ {0,3}(`{3,}|~{3,})[ \t]*([^\s`~]*)[^\n]*\n([\s\S]*?)\n {0,3}\1[`~]*[ \t]*$/gm

/**
 * The `n`-th (0-based) fenced code block of a markdown text, as written:
 * its source and its language ('' = none); null when there is no such block.
 * A read paragraph draws every fence as a CodeBlock whose card holds only a
 * preview (20 lines), so the viewer takes the whole source from here.
 * @param {string} body @param {number} n
 * @returns {{ text: string, lang: string } | null}
 */
export function nthFence(body, n) {
  if (!(n >= 0)) return null
  let i = 0
  for (const m of String(body || '').matchAll(FENCE)) {
    if (i++ === n) return { text: m[3] ?? '', lang: m[2] ?? '' }
  }
  return null
}
