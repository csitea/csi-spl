// The blog picture viewer's pure parts (SPL-6881, BlogLightbox.vue), kept
// out of the component so the unit test runs them in node.

/** The px a finger must travel sideways before a swipe turns the picture. */
export const LIGHTBOX_SWIPE_PX = 40

/**
 * The index `delta` steps from `i` in a ring of `n` pictures (wraps both
 * ways); 0 when there are none. nextIndex(i, 0, n) clamps a start index.
 * @param {number} i
 * @param {number} delta
 * @param {number} n
 * @returns {number}
 */
export function nextIndex(i, delta, n) {
  if (!(n > 0)) return 0
  const at = Number.isFinite(i) ? Math.trunc(i) : 0
  if (delta === 0) return Math.min(Math.max(at, 0), n - 1)
  return (((at + delta) % n) + n) % n
}

/**
 * A finger's sideways travel as a step: -1 (swiped right: the previous
 * picture), 1 (swiped left: the next), 0 (too short, or no start).
 * @param {number | null} x0
 * @param {number | null} x1
 * @returns {-1 | 0 | 1}
 */
export function swipeStep(x0, x1) {
  if (x0 === null || x1 === null) return 0
  const dx = x1 - x0
  if (Math.abs(dx) < LIGHTBOX_SWIPE_PX) return 0
  return dx < 0 ? 1 : -1
}

/**
 * The pictures of one post in page order: the cover, then the gallery.
 * @param {{ image?: string, image_alt?: string, gallery?: { image: string, alt: string }[] } | null | undefined} entry
 * @param {string} [base]
 * @returns {{ src: string, alt: string }[]}
 */
export function postPictures(entry, base = '/blog/img/') {
  if (!entry) return []
  const out = []
  if (entry.image) out.push({ src: `${base}${entry.image}`, alt: entry.image_alt || '' })
  for (const g of entry.gallery || []) if (g?.image) out.push({ src: `${base}${g.image}`, alt: g.alt || '' })
  return out
}
