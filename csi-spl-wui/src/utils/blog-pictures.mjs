// The pictures of a blog post, for the picture viewer (SPL-7028). A module of
// its own, apart from blog-lightbox.mjs: blog.vue reads only this one, so the
// viewer's chunk shares no module with the page and the page's first load
// does not pull in the bundler's export helper (measured: +432 B gzip shared).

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
