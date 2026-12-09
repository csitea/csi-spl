/* SPL-7594 (owner HUM-10, msg 36181bd7): a click on a picture, a video, a
   diagram or a code block of a read Qto doc opens it full screen (DocZoom.vue,
   a lazy chunk). This holds what is open and where focus goes back on close.
   The press is caught before it focuses the read paragraph, so the click
   enlarges instead of turning the paragraph into its editor; Enter, Tab and
   the viewer's Edit button still edit. */
import { ZOOM_BUTTON, ZOOM_SKIP, ZOOM_TARGETS } from '~/utils/doc-zoom.mjs'
import { codeSourceOf } from '~/utils/code-source.mjs'

export type DocZoomCode = { text: string, lang: string, edit?: () => void }
export type DocZoomItem =
  | { kind: 'img', src: string, w: number, h: number, label: string }
  | { kind: 'video', src: string, w: number, h: number, label: string, time: number }
  | { kind: 'svg', node: SVGSVGElement, w: number, h: number, label: string }
  | ({ kind: 'code' } & DocZoomCode)

/** the element a click on `t` enlarges, else null */
function zoomTargetOf(t: EventTarget | null): Element | null {
  const el = t as Element | null
  if (!el?.closest) return null
  /* a media figure's enlarge button stands for its figure's video (a tap on the video itself goes to Chrome's controls) */
  const btn = el.closest(ZOOM_BUTTON)
  if (btn) return btn.closest('figure')?.querySelector('video') ?? null
  if (el.closest(ZOOM_SKIP)) return null
  return el.closest(ZOOM_TARGETS)
}

/* an svg's own drawing size: its viewBox, else its box on the page */
function svgSize(svg: SVGSVGElement): { w: number, h: number } {
  const vb = svg.viewBox?.baseVal
  if (vb && vb.width > 0 && vb.height > 0) return { w: vb.width, h: vb.height }
  const r = svg.getBoundingClientRect()
  return { w: r.width, h: r.height }
}

/** what the viewer shows for the media element `el` (code is the caller's: it knows the whole source) */
function zoomMediaOf(el: Element, label: string): DocZoomItem | null {
  const r = el.getBoundingClientRect()
  if (el instanceof HTMLImageElement) {
    return { kind: 'img', src: el.currentSrc || el.src, w: el.naturalWidth || r.width, h: el.naturalHeight || r.height, label: el.alt || label }
  }
  if (el instanceof HTMLVideoElement) {
    return { kind: 'video', src: el.currentSrc || el.src, w: el.videoWidth || r.width, h: el.videoHeight || r.height, label, time: el.currentTime }
  }
  if (el instanceof SVGSVGElement) {
    const node = el.cloneNode(true) as SVGSVGElement
    return { kind: 'svg', node, ...svgSize(el), label: el.getAttribute('aria-label') || label }
  }
  return null
}

/** the source of the fence `el` (a CodeBlock's <pre>): the whole of it, as the block was given it (the card shows only a preview) */
export function fenceOf(el: Element): { text: string, lang: string } {
  return codeSourceOf(el.closest('.code-block')) ?? { text: (el as HTMLElement).innerText, lang: el.getAttribute('data-lang') || '' }
}

export function useDocZoom() {
  const item = shallowRef<DocZoomItem | null>(null)
  let from: HTMLElement | SVGElement | null = null

  /* `back` takes focus on close: what was clicked (a video's enlarge button, else the element itself) */
  function open(el: Element, it: DocZoomItem, back: Element = el) {
    from = back as HTMLElement | SVGElement
    /* the page's own player stands still while the viewer plays the same file from where it was */
    if (el instanceof HTMLVideoElement) el.pause()
    item.value = it
  }
  /* focus goes back to what was clicked; a picture is made focusable for it (tabindex -1: never a Tab stop), while what
     is already a Tab stop (a video's enlarge button, a video with controls) stays one (N1 of the round-2 review).
     A code block given focus back also takes Enter, as its block does, to open its editor (N2 of the review) */
  function close() {
    const it = item.value
    item.value = null
    const el = from
    from = null
    if (!el?.isConnected) return
    if (el.tabIndex < 0) el.setAttribute('tabindex', '-1')
    el.focus({ preventScroll: true })
    if (it?.kind === 'code' && it.edit) enterEdits(el, it.edit)
  }
  /* Enter on the block that got focus back edits it, until focus leaves it */
  function enterEdits(el: HTMLElement | SVGElement, edit: () => void) {
    const done = () => {
      el.removeEventListener('keydown', onKey as EventListener)
      el.removeEventListener('blur', done)
    }
    const onKey = (e: KeyboardEvent) => {
      if (e.key !== 'Enter') return
      e.preventDefault()
      done()
      edit()
    }
    el.addEventListener('keydown', onKey as EventListener)
    el.addEventListener('blur', done)
  }
  /** the viewer's Edit: close it, then the code's own editor */
  function edit() {
    const it = item.value
    close()
    if (it?.kind === 'code') it.edit?.()
  }
  /** a press on what a click enlarges: no focus, so the read section does not open its editor under the viewer */
  function down(e: MouseEvent) {
    if (zoomTargetOf(e.target)) e.preventDefault()
  }
  /** a click: on a picture, video, diagram or code block it opens the viewer (true = handled); `code` gives a code block's whole source */
  function click(e: MouseEvent, label: string, code: (el: Element) => DocZoomCode): boolean {
    const el = zoomTargetOf(e.target)
    if (!el) return false
    e.preventDefault()
    const it = el.tagName === 'PRE' ? null : zoomMediaOf(el, label)
    open(el, it ?? { kind: 'code', ...code(el) }, (e.target as Element).closest(ZOOM_BUTTON) ?? el)
    return true
  }
  return { item, open, close, edit, down, click }
}
