/**
 * SPL-7594 (W2 of the a-098 review): the whole source a CodeBlock was given,
 * keyed by its root element (the `.code-block` figure). The card shows only a
 * preview (20 lines); the Qto doc viewer asks here for the rest. Reading what
 * the block itself holds, not counting fences in the text, is what keeps an
 * empty fence, a quoted or listed fence, CRLF line ends or a fence drawn as
 * something else (a ```md block, SPL-7596's diagrams) from shifting the
 * blocks after it. A WeakMap: a removed block takes its entry with it.
 */

/** @type {WeakMap<Element, { text: string, lang: string }>} */
const sources = new WeakMap()

/**
 * @param {Element | null | undefined} el the CodeBlock's root
 * @param {string} text @param {string} lang
 */
export function setCodeSource(el, text, lang) {
  if (el) sources.set(el, { text: String(text ?? ''), lang: String(lang ?? '') })
}

/**
 * @param {Element | null | undefined} el the CodeBlock's root
 * @returns {{ text: string, lang: string } | undefined}
 */
export function codeSourceOf(el) {
  return el ? sources.get(el) : undefined
}
