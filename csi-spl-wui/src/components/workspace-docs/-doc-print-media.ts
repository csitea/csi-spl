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
   No import but vue, -doc-pics and -doc-file-card, so the unit test renders
   it with Vue's server renderer. The `-` prefix keeps Nuxt from registering
   this file as a component. */
import { defineComponent, h, type PropType, type VNode } from 'vue'
import type { DocItem, DocMediaUrl } from './-doctree-api'
import { mediaRuns, picRuns, type DocMediaShown } from './-doc-pics'
import { DocFileCard } from './-doc-file-card'

/** one run of a printed paragraph: its text, a numbered picture of the images route, or a file of the media route */
export type PrintRun = { kind: 'text', text: string }
  | { kind: 'pic', caption: string, path: string, n: number }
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

/** a paragraph as it prints: text, this doc's numbered pictures (from `first`), its media files */
export function printRuns(body: string, doc: string, first = 1): PrintRun[] {
  let n = first
  return picRuns(body, doc).flatMap((r): PrintRun[] => {
    if (r.kind === 'pic') return [{ ...r, n: n++ }]
    return mediaRuns(r.text, doc).flatMap((m): PrintRun[] => {
      if (m.kind === 'media') return [{ kind: 'media', caption: m.caption, name: m.name, ext: extOf(m.name), shown: m.shown }]
      if (m.kind === 'file') return [{ kind: 'file', caption: m.caption, name: m.name, ext: m.ext }]
      return m.kind === 'text' ? [m] : []
    })
  })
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
  },
  setup(p) {
    return () => p.runs.map((r) => {
      if (r.kind === 'text') return h('span', r.text)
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
