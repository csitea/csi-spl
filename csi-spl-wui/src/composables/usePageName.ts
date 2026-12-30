/**
 * SPL-10214 (owner HUM-10, t1 6a249c48, msg e5a70a0a): "the browser tab shows
 * the name of the open channel, discussion or issue". A page says its name
 * here; app.vue's titleTemplate puts the unread number before it and the
 * workspace after it (utils/tab-title.mjs, spec 079 FR-006 and FR-015).
 */
const NAME_MAX = 100

/* line breaks and controls would break the one line; a bidi control in a
   user's title would turn the rest of the tab around */
const UNSAFE = /[\p{Cc}\u2028-\u202e\u2066-\u2069]+/gu

export type PageName = string | null | undefined | (string | null | undefined)[]

/** One clean line, the parts joined by " · ", cut at 100 characters; '' = no name. */
export function pageName(name: PageName): string {
  const line = [name].flat()
    .map((part) => String(part || '').replace(UNSAFE, ' ').replace(/\s+/g, ' ').trim())
    .filter(Boolean).join(' · ')
  const chars = [...line]
  return chars.length > NAME_MAX ? chars.slice(0, NAME_MAX - 1).join('').trimEnd() + '…' : line
}

/** The head entry of a name; {} while there is none, so the name below shows. */
export function pageNameHead(name: PageName, open = false) {
  const textContent = pageName(name)
  if (!textContent) return {}
  /* of two titles unhead keeps the higher priority, whichever came first */
  return { title: open ? { textContent, tagPriority: 'high' as const } : textContent }
}

/** The page's own name: a channel, a person, an issue, a section. */
export function usePageName(name: () => PageName) {
  useHead(() => pageNameHead(name()))
}

/** The discussion open beside a page: its title wins over the page's while it is open. */
export function useOpenTopicName(title: () => PageName) {
  useHead(() => pageNameHead(title(), true))
}
