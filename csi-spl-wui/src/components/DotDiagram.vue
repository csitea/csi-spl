<!-- One ```dot / ```graphviz block of a Qto doc, drawn as an SVG (SPL-7596,
     spec 190 section 10).

     The layout engine is @viz-js/viz 3.31.0 (Graphviz compiled to WASM; the
     wrapper is MIT, the Graphviz inside it EPL-1.0, used unmodified). It runs
     in a dedicated Web Worker (src/workers/graphviz-worker.ts), started the
     first time a block is drawn: only that worker's script carries the CSP
     source 'wasm-unsafe-eval', never a page. MarkdownBlock loads this
     component itself lazily, only for a Qto doc (its `diagrams` prop).

     The worker returns SVG text. It is parsed with DOMParser, sanitised
     (dot-diagram.ts: no script, no foreignObject, no handler, no external
     href) and attached as a DOM node, never v-html. It carries the class
     `qto-diagram` and keeps its viewBox: the enlarge viewer (SPL-7594)
     targets that class.

     Until the drawing is in, and whenever the engine cannot load, the source
     shows as a code block. A syntax error shows the source and Graphviz's
     error text, never a blank. -->
<template>
  <figure
    class="dot-diagram"
    data-test="qto-dot"
    :data-state="state"
    :aria-label="label('ws_doctree.diagram_label')"
  >
    <div v-show="state === 'ok'" ref="host" class="dot-diagram__svg" />
    <p v-if="state === 'error'" class="dot-diagram__error" role="alert" data-test="qto-dot-error">
      <strong v-if="label('ws_doctree.diagram_error')">{{ label('ws_doctree.diagram_error') }}</strong> <span data-test="qto-dot-error-text">{{ error }}</span>
    </p>
    <pre v-if="state !== 'ok'" class="dot-diagram__src" data-test="qto-dot-src"><code>{{ src }}</code></pre>
  </figure>
</template>

<script setup lang="ts">
import { onMounted, ref, watch } from 'vue'
import { DIAGRAM_CLASS, dotErrorText, sanitizeSvgTree } from '~/utils/dot-diagram'
import { layout } from '~/workers/graphviz-client'

const props = defineProps<{ src: string }>()
const { t, te } = useI18n({ useScope: 'global' })
/* the labels live in the second catalogue (i18n-first-screen.mjs
   ON_DEMAND_COMPONENTS): until it is merged they are left out, never the key */
const label = (k: string) => (te(k) ? t(k) : '')
const host = ref<HTMLElement | null>(null)
const state = ref<'loading' | 'ok' | 'error'>('loading')
const error = ref('')
/* only the newest draw may write; an older one that resolves late is dropped */
let seq = 0

/** the sanitised <svg> of a Graphviz SVG string, or null when it does not parse */
function svgOf(text: string): SVGSVGElement | null {
  const parsed = new DOMParser().parseFromString(text, 'image/svg+xml')
  const root = parsed.documentElement
  if (!root || root.nodeName.toLowerCase() !== 'svg' || root.namespaceURI !== 'http://www.w3.org/2000/svg' || parsed.querySelector('parsererror')) return null
  sanitizeSvgTree(root)
  const svg = document.importNode(root, true) as unknown as SVGSVGElement
  svg.classList.add(DIAGRAM_CLASS)
  svg.setAttribute('role', 'img')
  /* the viewBox keeps the shape; CSS sizes it to the column */
  svg.removeAttribute('width')
  svg.removeAttribute('height')
  return svg
}

async function draw(src: string) {
  const mine = ++seq
  state.value = 'loading'
  const r = await layout(src)
  if (mine !== seq) return
  const svg = r.ok ? svgOf(r.svg) : null
  if (!svg) {
    /* the label is the line's prefix already: the fallback text never repeats it (R7 N3) */
    error.value = dotErrorText(r.ok ? [] : r.errors, 'Graphviz')
    state.value = 'error'
    return
  }
  host.value?.replaceChildren(svg)
  state.value = 'ok'
}

onMounted(() => { void draw(props.src) })
watch(() => props.src, (s) => { void draw(s) })
</script>

<style scoped>
.dot-diagram {
  margin: 0 0 0.4em;
  clear: both;
  max-width: 100%;
}
.dot-diagram__svg {
  overflow-x: auto;
  padding: 0.5em;
  border: 1px solid var(--color-border);
  border-radius: var(--radius-sm);
  background: var(--color-surface);
}
.dot-diagram__svg :deep(svg.qto-diagram) {
  display: block;
  max-width: 100%;
  height: auto;
  margin: 0 auto;
}
.dot-diagram__error {
  margin: 0 0 0.25em;
  color: var(--color-danger, var(--color-fg));
  font-size: 0.875rem;
  white-space: pre-wrap;
}
.dot-diagram__src {
  margin: 0;
  background: var(--color-bg-2);
  border: 1px solid var(--color-border);
  border-radius: var(--radius-sm);
  padding: 0.5em 0.75em;
  white-space: pre-wrap;
  overflow-wrap: anywhere;
  font-family: var(--font-mono);
  font-size: 0.8125rem;
}
</style>
