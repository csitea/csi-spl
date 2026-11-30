/* A file of a Qto doc that is not a picture, a video or an audio file: its
   download card (spec 190 row W4, contract C10; owner HUM-10, t1 bc3df46d,
   msg 653f9c91, Q4 B: "A, plus any other file shown as a download card").
   - The card shows the file's name (the token's caption, the uploader's file
     stem; else the stored name) and its type (the stored extension). Its size
     is not shown: no hub answer carries it today (C2's upload answer is not
     kept in the text, and C5's issue answer is {url, expires_at} only).
   - It never shows the file: no <iframe>, <object>, <embed>, <img> or other
     preview, whatever the type, so a .pdf, .html or .svg never renders in any
     origin. The signed URL's response is `attachment` +
     `application/octet-stream` (C5, C10); the card only starts the download.
   - Every click asks the hub for a fresh signed URL (POST .../media/{name}/url,
     the doc read check on every call) and hands it to a download link that is
     clicked at once and removed. The URL is never kept, shown or written back.
   - The issue's 404 (the doc is no longer yours, the file is gone) shows
     "no longer available" and the card stays; any other refusal shows the
     failed line and the next click tries again.
   No import but vue, so the unit test renders it with Vue's server renderer.
   The `-` prefix keeps Nuxt from registering this file as a component. */
import { defineComponent, h, ref, type PropType } from 'vue'
import type { DocSession } from './-doctree-api'

type State = 'idle' | 'loading' | 'gone' | 'failed'

/** the words the card shows, in the reader's language */
export type DocFileCardText = { type: string, download: string, gone: string, failed: string }

/** the name a download link offers (a same-origin URL, e.g. the mock's blob:, takes it; the store's own
    `attachment; filename=` wins for a signed URL): the caption, else the stored name, with its extension */
export function fileCardSaveAs(caption: string, name: string, ext: string): string {
  const stem = [...caption].filter((c) => c >= ' ' && !'\\/:*?"<>|'.includes(c)).join('').trim().slice(0, 200)
  if (!stem) return name
  return stem.toLowerCase().endsWith(`.${ext}`) ? stem : `${stem}.${ext}`
}

/** start a download of `url`: a link clicked at once and removed, the page never leaves */
function startDownload(url: string, saveAs: string) {
  const a = document.createElement('a')
  a.href = url
  a.download = saveAs
  a.rel = 'noopener noreferrer'
  a.style.display = 'none'
  document.body.appendChild(a)
  a.click()
  a.remove()
}

export const DocFileCard = defineComponent({
  name: 'DocFileCard',
  props: {
    session: { type: Object as PropType<DocSession>, required: true },
    /* the stored name, <sha256>.<ext> */
    name: { type: String, required: true },
    ext: { type: String, required: true },
    caption: { type: String, default: '' },
    text: { type: Object as PropType<DocFileCardText>, required: true },
  },
  setup(p) {
    const state = ref<State>('idle')

    async function download(e: Event) {
      /* a click on the card must not open the paragraph's text */
      e.stopPropagation()
      if (state.value === 'loading') return
      state.value = 'loading'
      try {
        const r = await p.session.client.mediaUrl(p.session.doc, p.name)
        startDownload(r.url, fileCardSaveAs(p.caption, p.name, p.ext))
        state.value = 'idle'
      } catch (err) {
        state.value = (err as { status?: number })?.status === 404 ? 'gone' : 'failed'
      }
    }
    const stop = (e: Event) => e.stopPropagation()

    return () => h('div', {
      class: 'wsdoc__file', 'data-test': 'ws-doc-file', 'data-name': p.name, 'data-ext': p.ext, 'data-state': state.value,
      role: 'group', 'aria-label': `${p.caption || p.name} (${p.text.type})`, onClick: stop,
    }, [
      h('span', { class: 'wsdoc__file-ext', 'aria-hidden': 'true' }, p.ext.toUpperCase()),
      h('span', { class: 'wsdoc__file-meta' }, [
        h('span', { class: 'wsdoc__file-name', 'data-test': 'ws-doc-file-name' }, p.caption || p.name),
        h('span', { class: 'wsdoc__file-type', 'data-test': 'ws-doc-file-type' }, p.text.type),
      ]),
      h('button', {
        type: 'button', class: 'wsdoc__file-get', 'data-test': 'ws-doc-file-download',
        disabled: state.value === 'loading', onClick: download,
      }, p.text.download),
      state.value === 'gone' || state.value === 'failed'
        ? h('p', { class: 'wsdoc__file-note', 'data-test': `ws-doc-file-${state.value}`, role: 'status' }, state.value === 'gone' ? p.text.gone : p.text.failed)
        : null,
    ])
  },
})
