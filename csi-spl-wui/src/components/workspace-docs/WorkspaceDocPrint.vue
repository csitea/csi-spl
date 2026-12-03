<!-- Spec 113 T006, print (D-Q2 = standard print CSS), Qto's print-doc: one
     subtree read (a branch, or the whole document) rendered here, under body,
     and the browser's own print. The numbered contents come first, then a
     page break, then the document. While the page prints, html carries
     ws-doc-printing and the print stylesheet hides everything else; on
     screen this block is never shown. A paragraph's pictures and the section
     image print with their "Figure N:" captions (t1 46d9c236), their sources
     resolved by the page before it prints. A file of the media route (spec
     190 row W3, owner Q7 A): a picture prints inline from a signed URL issued
     at print time, a video, an audio file or any other file prints as the
     download card (caption, type, length), never a player (-doc-print-media).
     SPL-7119: Export to PDF prints with toc=false: the title and the
     document, no contents list and no page break before it. Either print
     runs past page 1 and prints white in the dark theme too. -->
<template>
  <Teleport to="body">
    <article v-if="items.length" class="ws-doc-print" data-test="ws-doc-print">
      <h1 class="ws-doc-print__doc">{{ title }}</h1>
      <ol v-if="toc" class="ws-doc-print__toc" data-test="ws-doc-print-toc">
        <li
          v-for="it in items"
          :key="it.id"
          data-test="ws-doc-print-toc-item"
          :style="{ '--ws-print-depth': it.depth - base }"
        >
          <span class="ws-doc-print__num">{{ it.outline }}</span> {{ it.title }}
        </li>
      </ol>
      <div v-if="toc" class="ws-doc-print__break" data-test="ws-doc-print-break" />
      <section
        v-for="it in items"
        :key="it.id"
        class="ws-doc-print__item"
        data-test="ws-doc-print-item"
      >
        <p class="ws-doc-print__head" role="heading" :aria-level="Math.min(6, it.depth - base + 2)">
          <span class="ws-doc-print__num">{{ it.outline }}</span> {{ it.title }}
        </p>
        <div v-if="it.body" class="ws-doc-print__body">
          <DocPrintBody :runs="runsOf(it)" :srcs="srcs" :media="media" :labels="labels" />
        </div>
        <pre v-if="typeof it.attrs?.src === 'string' && it.attrs.src" class="ws-doc-print__src">{{ it.attrs.src }}</pre>
        <figure v-if="imgOf(it)" class="ws-doc-print__fig" data-test="ws-doc-print-img">
          <img v-if="srcs[imgOf(it)]" :src="srcs[imgOf(it)]" :alt="nameOf(it)">
          <figcaption>{{ t('ws_doctree.figure', { n: figs.get(it.id)?.image ?? 0 }) }} {{ nameOf(it) }}</figcaption>
        </figure>
      </section>
    </article>
  </Teleport>
</template>

<script setup lang="ts">
import { computed } from 'vue'
import type { DocItem } from './-doctree-api'
import { figureNumbers } from './-doc-pics'
import { DocPrintBody, printRuns, type PrintLabels, type PrintMedia } from './-doc-print-media'

/* doc: whose picture tokens count; srcs: an image's hub path -> the URL the <img> shows;
   media: a media file's name -> what the page found for it at print time (spec 190 W3) */
const props = withDefaults(defineProps<{ title: string, items: DocItem[], doc: string, srcs: Record<string, string>, media: Record<string, PrintMedia>, toc?: boolean }>(), { toc: true })
const { t } = useI18n({ useScope: 'global' })
const base = computed(() => Math.min(...props.items.map((it) => it.depth)))
const figs = computed(() => figureNumbers(props.items, props.doc))
const imgOf = (it: DocItem) => (typeof it.attrs?.img_http_path === 'string' ? it.attrs.img_http_path : '')
const nameOf = (it: DocItem) => (typeof it.attrs?.img_name === 'string' ? it.attrs.img_name : '')

/** the paragraph as text runs, its numbered pictures and its media files */
const runsOf = (it: DocItem) => printRuns(it.body, props.doc, figs.value.get(it.id)?.first ?? 1)
const labels = computed<PrintLabels>(() => ({
  figure: (n) => t('ws_doctree.figure', { n }),
  video: (ext) => t('ws_doctree.print_video_type', { ext }),
  audio: (ext) => t('ws_doctree.print_audio_type', { ext }),
  file: (ext) => t('ws_doctree.file_type', { ext }),
  length: (len) => t('ws_doctree.print_length', { len }),
  gone: t('ws_doctree.media_gone'),
}))
</script>

<style>
.ws-doc-print { display: none; }
@media print {
  /* a named page: this print's A4 and margins never reach another print of the WUI */
  @page ws-doc-print { margin: 1.6cm; size: A4; }
  html.ws-doc-printing body > *:not(.ws-doc-print) { display: none !important; }
  html.ws-doc-printing .ws-doc-print { display: block; page: ws-doc-print; color: black; background: white; font: 11pt/1.45 serif; }
  /* SPL-7119 (R7 W2): the page and its margins are white in either theme, as
     the feed's export (MessagePrint): the dark theme's color-scheme and body
     canvas never reach the print */
  html.ws-doc-printing { color-scheme: light !important; }
  html.ws-doc-printing, html.ws-doc-printing body { background: white !important; }
  /* SPL-7119 (R7 W1, as SPL-6023 for the feed): the screen keeps html and body
     at the viewport's height with overflow hidden (assets/css/base.css), which
     clipped a long document to page 1; the print block's only ancestors are
     html and body, so these let it run on */
  html.ws-doc-printing, html.ws-doc-printing body {
    overflow: visible !important;
    height: auto !important;
    max-height: none !important;
  }
  /* SPL-7119: the title in the print's black, not the app theme's heading colour (base.css h1) */
  .ws-doc-print__doc { font-size: 18pt; margin: 0 0 12pt; color: inherit; }
  .ws-doc-print__toc { list-style: none; margin: 0; padding: 0; }
  .ws-doc-print__toc li { margin-inline-start: calc(var(--ws-print-depth, 0) * 12pt); line-height: 1.5; }
  .ws-doc-print__break { break-after: page; }
  .ws-doc-print__item { break-inside: avoid-page; }
  .ws-doc-print__head { font-weight: 700; margin: 10pt 0 3pt; }
  .ws-doc-print__num { font-variant-numeric: tabular-nums; }
  .ws-doc-print__body { margin: 0 0 6pt; white-space: pre-wrap; }
  .ws-doc-print__fig { margin: 6pt 0; break-inside: avoid; }
  .ws-doc-print__fig img { display: block; max-width: 100%; height: auto; }
  .ws-doc-print__fig figcaption { font-size: 9pt; font-weight: 700; margin-top: 2pt; }
  .ws-doc-print__gone { margin: 0; font-style: italic; }
  /* a video, audio file or other file: the download card's markup (DocFileCard, printed), no button */
  .ws-doc-print .wsdoc__file { display: flex; align-items: center; gap: 8pt; max-width: 12cm; margin: 6pt 0; padding: 5pt 8pt; border: 1px solid currentColor; border-radius: 4pt; break-inside: avoid; white-space: normal; }
  .ws-doc-print .wsdoc__file-ext { flex: none; min-width: 1.4cm; padding: 2pt 4pt; border: 1px solid currentColor; border-radius: 3pt; font: 700 8pt/1.2 sans-serif; text-align: center; }
  .ws-doc-print .wsdoc__file-meta { display: flex; flex-direction: column; min-width: 0; }
  .ws-doc-print .wsdoc__file-name { font-weight: 700; }
  .ws-doc-print .wsdoc__file-type, .ws-doc-print .wsdoc__file-note { font-size: 9pt; }
  .ws-doc-print .wsdoc__file-note { margin: 0; font-style: italic; }
  .ws-doc-print__src { margin: 0 0 6pt; padding: 6pt; border: 1px solid currentColor; font: 9pt/1.4 monospace; white-space: pre-wrap; }
}
</style>
