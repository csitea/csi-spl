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

/** an enlarge button: a click on it enlarges its figure's video, the one way that works on a phone or a short video */
export const ZOOM_BUTTON = '[data-doc-zoom]'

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
