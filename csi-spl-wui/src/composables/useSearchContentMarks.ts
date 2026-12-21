/**
 * SPL-8860 (owner HUM-10, t1 81589015 msg bde25cb7): "when searching the
 * searched words should be not only hightlighted in the search results pane,
 * but also on the right where the actual content is".
 *
 * While the search panel is open with a query, every match of its free-text
 * terms in the text under `root` is painted with the results pane's mark
 * colour; closing or clearing the search takes the marks away.
 *
 * The marks are CSS Custom Highlight ranges (`::highlight(spl-search)`, the
 * style in assets/css/search-content-marks.css), not `<mark>` elements: a body's text nodes
 * belong to Vue (MessageRuns re-renders on its own when the member names
 * load), and splitting them would leave Vue patching detached nodes. A range
 * changes no node, so markup stays text and nothing re-renders. A browser
 * without the API shows no marks and nothing else changes.
 *
 * The walk (utils/search-content-marks.mjs) reads text nodes only: never an
 * attribute, never fenced code or an editable field. A MutationObserver
 * re-scans, once per frame, when the content under `root` changes.
 *
 * Bounded (SPL-8860 W1): each root's scan stops at MARK_LIMITS (spans, nodes
 * walked, ms) and the page paints at most MARK_MAX_TOTAL ranges in all
 * (firstOf), both in utils/search-content-marks.mjs, so a long document or a
 * broad query (`a*`) marks the first hits and never freezes the page.
 */
import type { Ref } from 'vue'
import { useSearchStore } from '~/stores/search'
import { compileTerms, firstOf, contentMarkSpans, searchMarkTerms } from '~/utils/search-content-marks.mjs'
import '~/assets/css/search-content-marks.css'

const SEARCH_HIGHLIGHT = 'spl-search'

type HighlightCtor = new (...ranges: Range[]) => unknown
type HighlightRegistry = { set: (name: string, h: unknown) => void, delete: (name: string) => void }

/* one highlight for the whole page: every mounted body adds its ranges */
const owned = new Map<symbol, Range[]>()
let paintFrame = 0

function registry(): { reg: HighlightRegistry, Ctor: HighlightCtor } | null {
  if (typeof window === 'undefined') return null
  const reg = (globalThis.CSS as unknown as { highlights?: HighlightRegistry } | undefined)?.highlights
  const Ctor = (globalThis as unknown as { Highlight?: HighlightCtor }).Highlight
  return reg && typeof Ctor === 'function' ? { reg, Ctor } : null
}

function paint() {
  paintFrame = 0
  const api = registry()
  if (!api) return
  const all: Range[] = firstOf(owned.values())
  if (all.length) api.reg.set(SEARCH_HIGHLIGHT, new api.Ctor(...all))
  else api.reg.delete(SEARCH_HIGHLIGHT)
}

function schedulePaint() {
  if (!paintFrame) paintFrame = requestAnimationFrame(paint)
}

function rangesOf(el: HTMLElement, terms: ReturnType<typeof compileTerms>): Range[] {
  return contentMarkSpans(el, terms).map(({ node, start, end }: { node: Node, start: number, end: number }) => {
    const r = document.createRange()
    r.setStart(node, start)
    r.setEnd(node, end)
    return r
  })
}

export function useSearchContentMarks(root: Ref<HTMLElement | null>) {
  const search = useSearchStore()
  const id = Symbol('search-marks')
  const terms = computed(() => (search.panelOpen ? compileTerms(searchMarkTerms(search.q)) : null))
  let observer: MutationObserver | null = null
  let frame = 0
  let live = false

  function drop() {
    if (owned.delete(id)) schedulePaint()
  }
  function unobserve() {
    observer?.disconnect()
    observer = null
  }
  function scan() {
    frame = 0
    const t = terms.value
    const el = root.value
    if (!live || !t || !t.rxs.length || !el) {
      unobserve()
      drop()
      return
    }
    const ranges = rangesOf(el, t)
    if (ranges.length) owned.set(id, ranges)
    else owned.delete(id)
    schedulePaint()
    if (!observer && typeof MutationObserver === 'function') {
      observer = new MutationObserver(schedule)
      observer.observe(el, { childList: true, subtree: true, characterData: true })
    }
  }
  function schedule() {
    if (!frame) frame = requestAnimationFrame(scan)
  }

  onMounted(() => {
    live = true
    schedule()
  })
  watch([terms, root], () => {
    if (!live) return
    unobserve() /* a new root, or no search: observe again from scan */
    schedule()
  })
  onBeforeUnmount(() => {
    live = false
    if (frame) cancelAnimationFrame(frame)
    frame = 0
    unobserve()
    drop()
  })
}
