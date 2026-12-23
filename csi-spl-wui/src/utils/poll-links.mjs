/**
 * SPL-9212 (owner HUM-10, csitea 4d6d2bf6, msg fe3f61d8): a poll form shows
 * every link in an option or question CLICKABLE, on the option's own line,
 * the checkbox and the link together (msg b97d8aff).
 *
 * pollTextParts(text) -> [{ text }, { text, href }, ...] in order: a
 * `[label](https://...)` markdown link becomes { text: label, href }, a bare
 * `http(s)://...` URL becomes { text: url, href }, the rest stays text.
 * Only http and https links: any other scheme (javascript:, data:, mailto:,
 * ...) stays text. The component renders the parts with text bindings only,
 * never v-html, so option text cannot inject markup.
 */
import { safeHref } from './markdown.mjs'

/* 1 label, 2 its url | 3 a bare url */
const LINK_RE = /\[([^\]\n]+)\]\((https?:\/\/[^\s)]+)\)|(https?:\/\/[^\s<>()[\]]+)/gi
/* a sentence's closing punctuation is not part of a bare url */
const TRAIL_RE = /[.,;:!?'"]+$/

function httpHref(raw) {
  const href = safeHref(raw)
  return /^https?:\/\//i.test(href) ? href : ''
}

/** Option or question text -> its text and http(s) link parts, in order. */
export function pollTextParts(text) {
  const s = String(text ?? '')
  const out = []
  const push = (part) => {
    if (!part.text) return
    const last = out[out.length - 1]
    if (!part.href && last && !last.href) last.text += part.text
    else out.push(part)
  }
  let at = 0
  for (const m of s.matchAll(LINK_RE)) {
    let whole = m[0]
    let href = ''
    let label = ''
    if (m[2]) {
      href = httpHref(m[2])
      label = m[1]
    } else {
      whole = whole.replace(TRAIL_RE, '')
      href = httpHref(whole)
      label = whole
    }
    if (!href) continue
    push({ text: s.slice(at, m.index) })
    push({ text: label, href })
    at = m.index + whole.length
  }
  push({ text: s.slice(at) })
  return out
}
