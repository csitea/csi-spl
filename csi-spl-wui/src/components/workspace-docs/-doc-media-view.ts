/* A media file in a Qto doc's read view (spec 190 row W2, contracts C5 and
   C8; owner HUM-10, t1 bc3df46d, msg 653f9c91, Q2 B: "A short-lived signed
   URL (5 min) issued after the doc check"). The token names the hub path; the
   view asks the hub for a signed URL of the file (POST .../media/{name}/url,
   the doc read check on every call) and gives it to an <img>, a <video> or an
   <audio> as is: no crossorigin attribute and no fetch(), the signature is the
   credential, and the store answers Range itself. The URL is never written
   back into the text.
   - Before expires_at - 60 s it asks again and swaps the src, keeping a
     player's currentTime and paused state.
   - A load error (the store's 403: expired, or a seek after a sleep) asks once
     more, into a new element (Chrome does not load a new src into a <video>
     that failed: no request, no second error event); a second error in a row
     gives up (data-state="failed").
   - The issue's 404 (the doc is no longer yours, the file is gone) shows
     "no longer available" in place of the player.
   The `-` prefix keeps Nuxt from registering this file as a component. */
import { defineComponent, h, onBeforeUnmount, onMounted, ref, type PropType } from 'vue'
import { DocTreeError, type DocSession } from './-doctree-api'
import type { DocMediaShown } from './-doc-pics'
import UiIcon from '~/components/UiIcon.vue'

/** how long before its expiry a signed URL is replaced (C8) */
export const DOC_MEDIA_RENEW_MS = 60_000
/** the shortest wait before the next issue, so a URL that is already short never makes a loop */
export const DOC_MEDIA_RENEW_MIN_MS = 5_000

/** ms from `now` until the URL that expires at `expiresAt` (RFC 3339) is asked for again; -1 = never (no expiry read) */
export function mediaRenewIn(expiresAt: string, now: number): number {
  const at = Date.parse(expiresAt)
  return Number.isFinite(at) ? Math.max(DOC_MEDIA_RENEW_MIN_MS, at - DOC_MEDIA_RENEW_MS - now) : -1
}

type State = 'loading' | 'ready' | 'failed' | 'gone'
/** where a player was when its src was swapped: put back once the new src has its metadata (C8) */
type Resume = { at: number, paused: boolean }

/** a player's position and paused state, before its src is swapped (null: not a player, or nothing loaded yet) */
function resumeOf(el: HTMLElement | null): Resume | null {
  return el instanceof HTMLMediaElement && el.readyState > 0 ? { at: el.currentTime, paused: el.paused } : null
}

export const DocMediaFigure = defineComponent({
  name: 'DocMediaFigure',
  props: {
    session: { type: Object as PropType<DocSession>, required: true },
    name: { type: String, required: true },
    shown: { type: String as PropType<DocMediaShown>, required: true },
    caption: { type: String, default: '' },
    /* the "no longer available" line, in the reader's language */
    gone: { type: String, required: true },
    /* the video's enlarge button label, in the reader's language (round 2 W1 of the SPL-7594 review) */
    zoom: { type: String, default: '' },
  },
  setup(p) {
    const src = ref('')
    const state = ref<State>('loading')
    const el = ref<HTMLElement | null>(null)
    /* the element's generation: a new one after a load error */
    const gen = ref(0)
    let resume: Resume | null = null
    let timer: ReturnType<typeof setTimeout> | undefined
    let retried = false
    let alive = true

    async function issue() {
      clearTimeout(timer)
      try {
        const r = await p.session.client.mediaUrl(p.session.doc, p.name)
        if (!alive) return
        resume = resumeOf(el.value) ?? resume
        src.value = r.url
        const wait = mediaRenewIn(r.expires_at, Date.now())
        if (wait >= 0) timer = setTimeout(() => void issue(), wait)
      } catch (e) {
        if (alive) state.value = e instanceof DocTreeError && e.status === 404 ? 'gone' : 'failed'
      }
    }
    function onError() {
      if (retried || !src.value) {
        clearTimeout(timer)
        state.value = 'failed'
        return
      }
      retried = true
      resume = resumeOf(el.value) ?? resume
      gen.value += 1
      void issue()
    }
    function onLoaded() {
      retried = false
      state.value = 'ready'
      const m = el.value
      if (!resume || !(m instanceof HTMLMediaElement)) return
      m.currentTime = resume.at
      /* the reader's own player, resumed after the swap; a refused play() leaves it paused, which the reader can undo */
      if (!resume.paused) void m.play().catch(() => {})
      resume = null
    }
    onMounted(() => void issue())
    onBeforeUnmount(() => {
      alive = false
      clearTimeout(timer)
    })

    /* a click on an audio player's controls must not open the paragraph's text; a picture's or a video's click
       goes on to the read paragraph, which enlarges it (SPL-7594, useDocZoom) */
    const stop = (e: Event) => e.stopPropagation()
    function player() {
      const common = { key: gen.value, ref: el, src: src.value, 'data-test': `ws-doc-media-${p.shown === 'image' ? 'img' : p.shown}`, onError, ...(p.shown === 'audio' ? { onClick: stop } : {}) }
      if (p.shown === 'image') return h('img', { ...common, alt: p.caption, loading: 'lazy', onLoad: onLoaded })
      return h(p.shown, { ...common, controls: true, preload: 'metadata', 'aria-label': p.caption || undefined, onLoadedmetadata: onLoaded })
    }
    /* Chrome's own controls take every tap on a phone and every click on a short video: this button is the way that
       always works (keyboard too). Its click bubbles to the read paragraph, which enlarges the figure's video (useDocZoom) */
    const zoomButton = () => h('button', { type: 'button', class: 'wsdoc__media-zoom', 'data-test': 'ws-doc-media-zoom', 'data-doc-zoom': '', 'aria-label': p.zoom || undefined, title: p.zoom || undefined }, [h(UiIcon, { name: 'open', size: 16 })])
    return () => h('figure', { class: 'wsdoc__pic wsdoc__media', 'data-test': 'ws-doc-media', 'data-name': p.name, 'data-state': state.value }, [
      state.value === 'gone'
        ? h('p', { class: 'wsdoc__media-gone', 'data-test': 'ws-doc-media-gone' }, p.gone)
        : (src.value ? (p.shown === 'video' ? h('span', { class: 'wsdoc__media-box' }, [player(), zoomButton()]) : player()) : null),
      p.caption ? h('figcaption', { class: 'wsdoc__figcap' }, p.caption) : null,
    ])
  },
})
