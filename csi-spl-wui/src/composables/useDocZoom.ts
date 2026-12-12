/* SPL-7594 (owner HUM-10, msg 36181bd7): a click or tap on a picture, a
   video, a diagram or a code block of a read Qto doc opens it full screen.
   A picture or a video opens the blog's viewer (BlogLightbox, owner msg
   c844d92c: "clone it"), with the doc's pictures and videos as its set; a
   diagram or a code block opens DocZoom.vue. Both are lazy chunks. This holds
   what is open and where focus goes back on close. The press is caught before
   it focuses the read paragraph, so the click enlarges instead of turning the
   paragraph into its editor; Enter, Tab and DocZoom's Edit button still edit
   (a diagram's Edit opens its paragraph's text, as a click on it did before). */
import type { Ref } from 'vue'
import type { LightboxPicture } from '~/components/BlogLightbox.vue'
import { ZOOM_SKIP, ZOOM_TARGETS, codeBlocksOf, inVideoBar, type DocCode } from '~/utils/doc-zoom'
import { isDotLang } from '~/utils/dot-diagram'

export type DocZoomItem =
  | { kind: 'svg', node: SVGSVGElement, w: number, h: number, label: string, edit?: () => void }
  | ({ kind: 'code', edit?: () => void } & DocCode)
export type DocLightbox = { pictures: LightboxPicture[], start: number }

/** a click at `y` on a video's own control bar plays, seeks or mutes it: it is the player's, not the viewer's */
export function onVideoBar(el: Element, y: number): boolean {
  return el instanceof HTMLVideoElement && inVideoBar(el.getBoundingClientRect().bottom, y)
}

/** the element a click on `t` at height `y` enlarges, else null */
function zoomTargetOf(t: EventTarget | null, y: number): Element | null {
  const el = t as Element | null
  if (!el?.closest || el.closest(ZOOM_SKIP)) return null
  const hit = el.closest(ZOOM_TARGETS)
  return hit && !onVideoBar(hit, y) ? hit : null
}

/* an svg's own drawing size: its viewBox, else its box on the page */
function svgSize(svg: SVGSVGElement): { w: number, h: number } {
  const vb = svg.viewBox?.baseVal
  if (vb && vb.width > 0 && vb.height > 0) return { w: vb.width, h: vb.height }
  const r = svg.getBoundingClientRect()
  return { w: r.width, h: r.height }
}

/** one picture or video of the viewer's set, as the page shows it now (a video resumes where it was) */
function lightboxPicture(el: HTMLImageElement | HTMLVideoElement, label: string): LightboxPicture {
  if (el instanceof HTMLImageElement) return { src: el.currentSrc || el.src, alt: el.alt || label }
  return { src: el.currentSrc || el.src, alt: el.getAttribute('aria-label') || label, video: true, time: el.currentTime }
}

/** the pictures and videos of the read doc under `root` that a click enlarges, in page order */
function lightboxSet(root: Element | null, clicked: Element): Element[] {
  const all = [...(root?.querySelectorAll('img, video') ?? [])]
  const shown = all.filter((el) => !el.closest(ZOOM_SKIP) && (el.getAttribute('src') || '') !== '')
  return shown.includes(clicked) ? shown : [clicked]
}

/**
 * The whole source of the code block `el` (a CodeBlock's <pre>) of a read
 * paragraph whose text runs are `runs`: its MdRun's markdown, drawn again as
 * MarkdownBlock draws it, so an empty fence or a diagram fence never shifts
 * which block is meant (review W2). The card holds only a preview.
 */
export async function fenceOf(el: Element, runs: string[]): Promise<DocCode> {
  const fallback = { text: (el as HTMLElement).innerText, lang: el.closest('.code-block')?.querySelector('.code-lang')?.textContent || '' }
  const para = el.closest('[data-test=ws-doc-para]')
  const run = el.closest('[data-test=ws-doc-md]')
  const at = [...(para?.querySelectorAll('[data-test=ws-doc-md]') ?? [])].indexOf(run as Element)
  if (!run || at < 0 || at >= runs.length) return fallback
  const n = [...run.querySelectorAll('.code-block')].indexOf(el.closest('.code-block') as Element)
  const { markdownTree } = await import('~/utils/markdown.mjs')
  return codeBlocksOf(markdownTree(runs[at] ?? '', { breaks: true, html: true }), isDotLang)[n] ?? fallback
}

export function useDocZoom(root: Ref<HTMLElement | null>) {
  const item = shallowRef<DocZoomItem | null>(null)
  const pics = shallowRef<DocLightbox | null>(null)
  let from: HTMLElement | SVGElement | null = null

  function open(el: Element, it: DocZoomItem) {
    from = el as HTMLElement | SVGElement
    item.value = it
  }
  /** a picture or video: the blog's viewer, the doc's pictures and videos as its set; the page's own video pauses */
  function openPictures(el: HTMLImageElement | HTMLVideoElement, label: string) {
    from = el
    const set = lightboxSet(root.value, el)
    for (const v of set) if (v instanceof HTMLVideoElement) v.pause()
    pics.value = { pictures: set.map((m) => lightboxPicture(m as HTMLImageElement | HTMLVideoElement, label)), start: set.indexOf(el) }
  }
  /* focus goes back to what was clicked, once the viewer is gone (a modal dialog keeps the page inert until then);
     a picture is made focusable for it (tabindex -1: never a Tab stop) */
  function close() {
    item.value = null
    pics.value = null
    const el = from
    from = null
    if (!el?.isConnected) return
    if (!el.hasAttribute('tabindex')) el.setAttribute('tabindex', '-1')
    void nextTick(() => el.focus({ preventScroll: true }))
  }
  /** DocZoom's Edit: close it, then the editor of the code or of the diagram's paragraph (which takes the focus) */
  function edit() {
    const it = item.value
    from = null
    close()
    it?.edit?.()
  }
  /** a press on what a click enlarges: no focus, so the read section does not open its editor under the viewer */
  function down(e: MouseEvent) {
    if (zoomTargetOf(e.target, e.clientY)) e.preventDefault()
  }
  /** a click or tap: on a picture, video, diagram or code block it opens a viewer (true = handled); `code` gives a
      code block's whole source, `edit` opens the editor DocZoom's Edit stands for */
  function click(e: MouseEvent, label: string, code: (el: Element) => DocCode | Promise<DocCode>, edit?: () => void): boolean {
    const el = zoomTargetOf(e.target, e.clientY)
    if (!el) return false
    e.preventDefault()
    if (el instanceof HTMLImageElement || el instanceof HTMLVideoElement) {
      openPictures(el, label)
    } else if (el instanceof SVGSVGElement) {
      open(el, { kind: 'svg', node: el.cloneNode(true) as SVGSVGElement, ...svgSize(el), label: el.getAttribute('aria-label') || label, edit })
    } else {
      void Promise.resolve(code(el)).then((c) => open(el, { kind: 'code', ...c, edit }))
    }
    return true
  }
  return { item, pics, open, close, edit, down, click }
}
