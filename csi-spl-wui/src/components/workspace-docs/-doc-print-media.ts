/* Media in a printed Qto doc, and in its PDF (spec 190 row W3; owner HUM-10,
   t1 bc3df46d, msg 653f9c91, Q7 A: "Pictures print inline; video and audio
   print as a card (caption, type, length); md export keeps the link").
   - A picture of the media route prints inline, from a signed URL the hub
     issues at print time (POST .../media/{name}/url, the doc read check on
     every call); the page waits for it to load before the browser prints.
   - A video or an audio file prints as the download card of row W4
     (DocFileCard, printed: no button): its caption, its type and its length.
     The length is read at print time from the file's metadata, by a media
     element that is never put in the page; no player is ever printed.
   - Any other file prints as the same card: caption and type (no size: no hub
     answer carries it, row W4).
   - The issue's 404 (not yours any more, or gone) prints "no longer
     available". A signed URL is never written into the text, the export or
     the print's words: it is only the src of a printed <img>, dropped after
     printing.
   SPL-7692 (owner HUM-10, csitea 55725d89, msgs c6c5b46d + ebfb39d2: the
   PDF printed "**bold**" as written; "ensure that the pictures are also
   exported"): a paragraph is split by the read view's own splitter
   (paraRuns), so a picture an md page brought in (kind 'asset') prints too,
   and its text runs are rendered by the component the page passes as
   `textRun`, the read view's MdRun (-doc-md-run): the same markdown, tables
   and Graphviz diagrams. printSettled holds the print until that markdown,
   every diagram and every picture is in (bounded).
   No import but vue, -doc-pics and -doc-file-card, so the unit test renders
   it with Vue's server renderer (text runs as plain spans, no textRun). The `-` prefix keeps Nuxt from registering
   this file as a component. */
import { defineComponent, h, type Component, type PropType, type VNode } from 'vue'
import type { DocItem, DocMediaUrl } from './-doctree-api'
import { assetRoute, imagePaths, paraRuns, type DocMediaShown } from './-doc-pics'
import { DocFileCard } from './-doc-file-card'

/** one run of a printed paragraph: its text, a numbered picture of the images route, a picture an md page
    brought in (`path` = its hub route), or a file of the media route */
export type PrintRun = { kind: 'text', text: string }
  | { kind: 'pic', caption: string, path: string, n: number }
  | { kind: 'asset', caption: string, path: string }
  | { kind: 'media', caption: string, name: string, ext: string, shown: DocMediaShown }
  | { kind: 'file', caption: string, name: string, ext: string }

/** what the print found for one media file: a picture's signed URL, a player's length in seconds, or gone */
export type PrintMedia = { url?: string, length?: number, gone?: boolean }

/** the words of a printed paragraph, in the reader's language */
export type PrintLabels = {
  figure: (n: number) => string, video: (ext: string) => string, audio: (ext: string) => string,
  file: (ext: string) => string, length: (len: string) => string, gone: string,
}

const extOf = (name: string) => name.slice(name.lastIndexOf('.') + 1)

/** a paragraph as it prints, split as the read view splits it (paraRuns): text, this doc's numbered
    pictures (from `first`), the pictures an md page brought in, its media files */
export function printRuns(body: string, doc: string, first = 1): PrintRun[] {
  return (paraRuns(body, doc, first) ?? []).map((r): PrintRun => {
    if (r.kind === 'pic') return { kind: 'pic', caption: r.caption, path: r.path, n: r.n }
    if (r.kind === 'asset') return { kind: 'asset', caption: r.caption, path: assetRoute(doc, r.path) }
    if (r.kind === 'media') return { kind: 'media', caption: r.caption, name: r.name, ext: extOf(r.name), shown: r.shown }
    if (r.kind === 'file') return { kind: 'file', caption: r.caption, name: r.name, ext: r.ext }
    return r
  })
}

/** every picture the print reads from the hub images and assets routes: each section image, each paragraph's figures and md-page pictures, once */
export function printImagePaths(items: DocItem[], doc: string): string[] {
  const out = new Set<string>()
  for (const it of items) {
    if (typeof it.attrs?.img_http_path === 'string' && it.attrs.img_http_path) out.add(it.attrs.img_http_path)
    for (const p of imagePaths(it.body, doc)) out.add(p)
  }
  return [...out]
}

/** the media files a print must ask for: each name once, with how it is shown */
export function printMediaNames(items: DocItem[], doc: string): { name: string, shown: DocMediaShown }[] {
  const out = new Map<string, DocMediaShown>()
  for (const it of items) {
    for (const r of printRuns(it.body, doc)) if (r.kind === 'media') out.set(r.name, r.shown)
  }
  return [...out].map(([name, shown]) => ({ name, shown }))
}

/** a length in seconds as m:ss, or h:mm:ss from one hour; '' when it is not known */
export function mediaLength(sec: number | undefined): string {
  if (sec === undefined || !Number.isFinite(sec) || sec < 0) return ''
  const s = Math.round(sec)
  const pad = (v: number) => String(v).padStart(2, '0')
  const hh = Math.floor(s / 3600)
  const mm = Math.floor((s % 3600) / 60)
  return hh ? `${hh}:${pad(mm)}:${pad(s % 60)}` : `${mm}:${pad(s % 60)}`
}

/** settles when `p` does or after `ms`, whichever is first; never rejects */
function within<T>(p: Promise<T>, ms: number): Promise<T | undefined> {
  return Promise.race([p.catch(() => undefined), new Promise<undefined>((r) => setTimeout(() => r(undefined), ms))])
}

/** a picture's bytes loaded from its signed URL, so the print has them (at most `ms`) */
async function loadPicture(url: string, ms: number): Promise<void> {
  const img = new Image()
  img.src = url
  await within(img.decode(), ms)
}

/** a video's or audio file's length from its metadata, read by an element never put in the page (at most `ms`) */
async function readLength(url: string, shown: 'video' | 'audio', ms: number): Promise<number | undefined> {
  const el = document.createElement(shown)
  el.preload = 'metadata'
  el.muted = true
  const meta = new Promise<number>((resolve, reject) => {
    el.addEventListener('loadedmetadata', () => resolve(el.duration), { once: true })
    el.addEventListener('error', () => reject(new Error('media')), { once: true })
  })
  el.src = url
  const sec = await within(meta, ms)
  el.removeAttribute('src')
  el.load()
  return sec
}

/** each media file of the printed items, asked for at print time: a picture's fresh URL (loaded), a player's length */
export async function resolvePrintMedia(
  client: { mediaUrl: (doc: string, name: string) => Promise<DocMediaUrl> }, doc: string, items: DocItem[], ms = 8000,
): Promise<Record<string, PrintMedia>> {
  const one = async ({ name, shown }: { name: string, shown: DocMediaShown }): Promise<[string, PrintMedia]> => {
    try {
      const { url } = await client.mediaUrl(doc, name)
      if (shown === 'image') {
        await loadPicture(url, ms)
        return [name, { url }]
      }
      return [name, { length: await readLength(url, shown, ms) }]
    } catch (e) {
      return [name, (e as { status?: number })?.status === 404 ? { gone: true } : {}]
    }
  }
  return Object.fromEntries(await Promise.all(printMediaNames(items, doc).map(one)))
}

/** one media-route run as it prints: a picture inline, else the card (caption, type, length) */
function mediaNode(r: Extract<PrintRun, { kind: 'media' | 'file' }>, found: PrintMedia, l: PrintLabels): VNode {
  if (r.kind === 'media' && r.shown === 'image') {
    return h('figure', { class: 'ws-doc-print__fig', 'data-test': 'ws-doc-print-media-pic', 'data-name': r.name }, [
      found.gone ? h('p', { class: 'ws-doc-print__gone' }, l.gone) : (found.url ? h('img', { src: found.url, alt: r.caption }) : null),
      r.caption ? h('figcaption', r.caption) : null,
    ])
  }
  const type = r.kind === 'file' ? l.file(r.ext.toUpperCase()) : l[r.shown === 'video' ? 'video' : 'audio'](r.ext.toUpperCase())
  const len = r.kind === 'media' ? mediaLength(found.length) : ''
  return h(DocFileCard, {
    printed: true, name: r.name, ext: r.ext, caption: r.caption, gone: Boolean(found.gone), length: len ? l.length(len) : '',
    text: { type, download: '', gone: l.gone, failed: '' },
  })
}

/** a printed paragraph: its text, its numbered pictures, its media pictures inline and the cards */
export const DocPrintBody = defineComponent({
  name: 'DocPrintBody',
  props: {
    runs: { type: Array as PropType<PrintRun[]>, required: true },
    /* an images-route picture's hub path -> the URL the <img> shows */
    srcs: { type: Object as PropType<Record<string, string>>, required: true },
    /* a media file's name -> what the print found for it */
    media: { type: Object as PropType<Record<string, PrintMedia>>, required: true },
    labels: { type: Object as PropType<PrintLabels>, required: true },
    /* SPL-7692: renders a text run (the read view's MdRun, prop `text`); without it the run is its plain text */
    textRun: { type: Object as PropType<Component>, default: null },
  },
  setup(p) {
    return () => p.runs.map((r) => {
      if (r.kind === 'text') return p.textRun ? h(p.textRun, { text: r.text }) : h('span', r.text)
      if (r.kind === 'asset') {
        return h('figure', { class: 'ws-doc-print__fig', 'data-test': 'ws-doc-print-asset' }, [
          p.srcs[r.path] ? h('img', { src: p.srcs[r.path], alt: r.caption }) : null,
          r.caption ? h('figcaption', r.caption) : null,
        ])
      }
      if (r.kind === 'pic') {
        return h('figure', { class: 'ws-doc-print__fig', 'data-test': 'ws-doc-print-pic' }, [
          p.srcs[r.path] ? h('img', { src: p.srcs[r.path], alt: r.caption }) : null,
          h('figcaption', `${p.labels.figure(r.n)} ${r.caption}`),
        ])
      }
      return mediaNode(r, p.media[r.name] ?? {}, p.labels)
    })
  },
})

/** is the print block laid out as the doc view shows it (`dots` = the diagrams its text holds, utils/dot-diagram dotBlockCount): every markdown run rendered, every diagram drawn (or failed), every picture loaded (or failed) */
export function printReady(root: ParentNode, dots: number): boolean {
  if (root.querySelector('[data-testid=md-block][data-rendered=false]')) return false
  const drawn = root.querySelectorAll('[data-test=qto-dot]')
  if (drawn.length < dots || root.querySelector('[data-test=qto-dot][data-state=loading]')) return false
  return [...root.querySelectorAll('img')].every((img) => img.complete)
}

/** SPL-7692: waits (at most `ms`) until the print block is ready (printReady); a part that never settles prints as it is */
export async function printSettled(root: ParentNode | null, dots: number, ms = 15000): Promise<boolean> {
  const until = Date.now() + ms
  while (root && !printReady(root, dots)) {
    if (Date.now() >= until) return false
    await new Promise((r) => setTimeout(r, 50))
  }
  return true
}
