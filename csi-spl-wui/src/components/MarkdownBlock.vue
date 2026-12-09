<!-- Rendered markdown between the start and stop marker (SPL-73): a fence
     tagged md / markdown (isMarkdownLang, code-blocks.mjs).

     markdown.mjs turns the source into an allow-listed tree of plain nodes;
     this renders that tree with h(), never v-html, so nothing in a body can
     become markup. The engine is a lazy chunk: the first render (and the
     server's) is the source as plain text, which is also what stays when the
     chunk fails to load. Tables scroll inside the block, never the page.
     Show source flips to the text as written (spec 040 FR-MD-004).
     `bare` (SPL-975) is a whole message or description rendered as markdown:
     no Show source control (the editor shows the source), a single newline is
     a line break, an HTML table passes the allow-list, a ``` block is a
     CodeBlock and an @CLE-1 mention stays a mention. Until the tree exists it
     renders nothing and emits rendered=false, so its parent keeps showing the
     plain body.
     `anchors` (spec 137 T018) is a document page, not a message: headings
     and footnotes get their md- ids, and a #fragment link scrolls to its
     target inside whatever pane holds it.
     `diagrams` (SPL-7596) is a Qto doc: a ```dot / ```graphviz block is
     drawn by DotDiagram (lazy) instead of shown as code. Task items draw their box here
     (li[data-task]); the notes close the block (ol[data-footnotes]). -->
<template>
  <div class="md-block" :class="{ 'md-block--bare': bare }" data-testid="md-block" :data-rendered="tree ? 'true' : 'false'">
    <button
      v-if="!bare"
      type="button"
      class="md-block__toggle"
      data-testid="md-block-toggle"
      :aria-pressed="showSource"
      @click.stop="showSource = !showSource"
    >{{ showSource ? t('markdown.show_rendered') : t('markdown.show_source') }}</button>
    <MdNodes v-if="tree && !showSource" :nodes="tree" :stamp="labelStamp" />
    <p v-else-if="!bare" class="md-src" dir="auto">{{ text }}</p>
  </div>
</template>

<script setup lang="ts">
import { defineAsyncComponent, h, type FunctionalComponent, type VNodeChild } from 'vue'
import type { MdNode } from '~/utils/markdown.mjs'
import { linkOpen, messageLinkClick, messageLinkPointerCancel, messageLinkPointerDown, messageLinkPointerUp } from '~/utils/link-target.mjs'
import { mentionParts } from '~/utils/code-blocks.mjs'
import { dotSourceOf } from '~/utils/dot-diagram'
import { hasBodyTime } from '~/utils/body-times.mjs'
import { activeDocPathLinker } from '~/utils/doc-path-hook.mjs'
import { contactHref } from '~/utils/contact-links.mjs'
import { useSessionStore } from '~/stores/session'
import CodeBlock from '~/components/CodeBlock.vue'
import MessageRuns from '~/components/MessageRuns.vue'
import { appLinkText, useAppLinkLabel } from '~/composables/useAppLinkLabel'
import type MdTableComp from '~/components/MdTable.vue'

/* SPL-7596: `diagrams` (a Qto doc) draws a ```dot / ```graphviz block as an
   SVG; DotDiagram and its Graphviz engine are lazy chunks, so a message or a
   page without a diagram loads neither */
const DotDiagram = defineAsyncComponent(() => import('~/components/DotDiagram.vue'))

const props = defineProps<{ text: string, bare?: boolean, anchors?: boolean, diagrams?: boolean }>()
const emit = defineEmits<{ rendered: [on: boolean] }>()
const { t } = useI18n({ useScope: 'global' })
const router = useRouter()
const showSource = ref(false)
const labelMod = useAppLinkLabel()
const pub = useRuntimeConfig().public
const session = useSessionStore()
const requestURL = useRequestURL()
/* stamp changes when the lazy label chunk arrives, so the tree paints again */
const labelStamp = computed(() => (labelMod.value ? 1 : 0))

function pageHrefNow() {
  if (import.meta.client) return window.location.href
  return requestURL.href
}

function labelFor(href: string, written: string) {
  const m = labelMod.value
  if (!m || !m.linkTextIsAddress(written)) return null
  return m.appLinkLabel(href, m.appLinkLabelContext(pageHrefNow(), pub, session.claims))
}

const tree = shallowRef<MdNode[] | null>(null)
let tags: Set<string> = new Set()
/* SPL-2466 row 02: a table's hint classes, filtered again at the DOM (markdown.mjs safeTableClass) */
let tableClass: (v: unknown) => string = () => ''
/* SPL-2466 row 05: the sortable table, a lazy chunk loaded for a post that holds a table */
const mdTable = shallowRef<typeof MdTableComp | null>(null)
/* only the newest render may write; an older one that resolves late is dropped */
let seq = 0

/* SPL-1592: a doc path written as text links once the list of docs is in
   (doc-path-hook.mjs); the epoch it reads paints the tree again then */
watch(
  () => [props.text, activeDocPathLinker(props.text)] as const,
  async ([src, docs], was) => {
    const mine = ++seq
    /* the same text, only now with doc links: the old tree stays until the new one */
    if (!was || was[0] !== src) {
      tree.value = null
      emit('rendered', false)
    }
    if (!import.meta.client) return
    try {
      const { markdownTree, TAGS, safeTableClass } = await import('~/utils/markdown.mjs')
      if (mine !== seq) return
      tags = TAGS
      tableClass = safeTableClass
      /* SPL-1291: a doc link opens /docs/<path> (cnf repoWebUrl) */
      const docsRepo = String(pub.repoWebUrl || '')
      const next = markdownTree(src, { ...(props.bare ? { breaks: true, html: true } : {}), docsRepo, docPath: docs ? docs.resolve : null, anchors: props.anchors })
      if (!mdTable.value && next.some(holdsTable)) {
        /* a failed chunk leaves the table as written, unsortable */
        mdTable.value = await import('~/components/MdTable.vue').then((m) => m.default, () => null)
        if (mine !== seq) return
      }
      tree.value = next
      emit('rendered', true)
    } catch {
      /* the source stays readable */
    }
  },
  { immediate: true },
)


function holdsTable(n: MdNode): boolean {
  return typeof n !== 'string' && (n.tag === 'table' || n.children.some(holdsTable))
}

/* a link opens and the row under it does not also open its topic, select,
   or start an edit (the same rule as MessageBody's links). Internal links
   stay in this tab via the router; every other link is a new tab. */
const stop = (e: Event) => e.stopPropagation()

function openBlank(url: string) {
  const w = window.open(url, '_blank', 'noopener,noreferrer')
  if (w) w.opener = null
  return Boolean(w)
}

function go(path: string) { void router.push(path) }

/* same rule as MessageRuns: a phone tap opens on pointerup, because the
   click on a link inside the card is dropped. */
function onPointerDown(e: PointerEvent) { messageLinkPointerDown(e) }
function onPointerCancel(e: PointerEvent) { messageLinkPointerCancel(e) }
function onPointerUp(e: PointerEvent, href: string) {
  if (!import.meta.client) return
  messageLinkPointerUp(e, href, window.location.href, go, openBlank)
}

function onLink(e: MouseEvent, href: string) {
  stop(e)
  if (!import.meta.client) return
  /* spec 137 T018: a heading or a footnote of this page, in the pane that scrolls it */
  if (href.startsWith('#')) {
    e.preventDefault()
    document.getElementById(decodeURIComponent(href.slice(1)))?.scrollIntoView({ block: 'start' })
    return
  }
  messageLinkClick(e, href, window.location.href, go)
}

function text(s: string, inCode: boolean): VNodeChild {
  if (inCode) return s
  /* CLE-77908: a zoned ISO time reads in the viewer's zone (MessageRuns) */
  if (!props.bare) return hasBodyTime(s) ? h(MessageRuns, { parts: [{ type: 'text', text: s }] }) : s
  const parts = mentionParts(s)
  return parts.length === 1 && parts[0].type === 'text' && !hasBodyTime(s) ? s : h(MessageRuns, { parts })
}

function node(n: MdNode, inCode = false): VNodeChild {
  if (typeof n === 'string') return text(n, inCode)
  if (props.bare && n.tag === 'pre') {
    const dot = props.diagrams ? dotSourceOf(n) : null
    if (dot !== null) return h(DotDiagram, { src: dot })
    const code = n.children[0]
    const src = typeof code === 'string' ? code : (code?.children || []).filter((c) => typeof c === 'string').join('')
    return h(CodeBlock, { text: src, lang: n.attrs['data-lang'] || '' })
  }
  /* SPL-2466 row 05: MdTable draws the rows (in the sorted order) through node() */
  if (n.tag === 'table' && mdTable.value && tags.has('table')) return h(mdTable.value, { node: n, cls: tableClass(n.attrs.class), render: node })
  const kids = n.children.map((k) => node(k, inCode || n.tag === 'code'))
  // the tree is allow-listed already; the check here keeps it that way
  if (!tags.has(n.tag)) return kids
  if (n.tag === 'a') {
    const origin = import.meta.client ? window.location.origin : ''
    /* SPL-1609: an email / phone link opens the reader's chosen app */
    const wrote = contactHref(n.attrs.href, session.claims)
    const open = linkOpen(wrote, origin)
    if (!open) return kids
    // an internal link may be rewritten to its canonical https product URL
    // (SPL-951 regression: a www or http link to this site loads); an external
    // link keeps the href as written.
    const href = open.internal ? open.href : wrote
    const written = n.children.length === 1 && typeof n.children[0] === 'string' ? n.children[0] : ''
    const lab = written ? labelFor(href, written) : null
    /* owner t1 da98036e: a full hash (or a url ending in one) reads <8>... */
    const short = lab ? null : labelMod.value?.shortHashLabel(written)
    const anchor: Record<string, unknown> = {
      class: 'msg-link',
      href,
      draggable: 'false',
      title: (lab || short || n.attrs).title,
      onPointerdown: onPointerDown,
      onPointerup: (e: PointerEvent) => onPointerUp(e, href),
      onPointercancel: onPointerCancel,
      onClick: (e: MouseEvent) => onLink(e, href),
      onDblclick: stop,
      onKeydown: (e: KeyboardEvent) => { if (e.key === 'Enter') e.stopPropagation() },
    }
    if (!open.internal) {
      anchor.target = open.target
      anchor.rel = open.rel
    }
    if (lab) anchor['data-test'] = 'app-link'
    /* t1 9dec05c3: a calendar event link is a chip */
    if (lab && labelMod.value?.labelEvent(lab)) {
      anchor.class = 'msg-link msg-link--event'
      anchor['data-kind'] = 'event'
    }
    return h('a', anchor, lab && labelMod.value ? [appLinkText(labelMod.value, lab)] : short ? [short.text] : kids)
  }
  if (n.tag === 'table') return h('div', { class: ['md-table', tableClass(n.attrs.class)] }, [h('table', null, kids)])
  const attrs: Record<string, string> = {}
  for (const k of ['start', 'data-align', 'data-lang', 'colspan', 'rowspan', 'id', 'data-task', 'data-footnotes', 'data-cite']) if (n.attrs[k]) attrs[k] = n.attrs[k]
  return h(n.tag, attrs, kids)
}

const MdNodes: FunctionalComponent<{ nodes: MdNode[], stamp: number }> = (p) => {
  void p.stamp
  return p.nodes.map((n) => node(n))
}
MdNodes.props = ['nodes', 'stamp']
</script>

<style scoped>
.md-block {
  min-width: 0;
  max-width: 100%;
  overflow-wrap: anywhere;
  line-height: 1.45;
}
.md-src {
  margin: 0;
  white-space: pre-wrap;
}
.md-block__toggle {
  float: inline-end;
  margin: 0 0 0.25em 0.5em;
  font-size: 0.75rem;
  padding: 0.1em 0.4em;
  border: 1px solid var(--color-border);
  border-radius: var(--radius-sm);
  background: var(--color-surface);
  color: var(--color-muted);
  cursor: pointer;
}
.md-block__toggle:hover { color: var(--color-fg); }
.md-block :deep(p),
.md-block :deep(ul),
.md-block :deep(ol),
.md-block :deep(blockquote),
.md-block :deep(pre:not(.code-lines)),
.md-block :deep(.md-table),
.md-block :deep(h1),
.md-block :deep(h2),
.md-block :deep(h3),
.md-block :deep(h4),
.md-block :deep(h5),
.md-block :deep(h6) {
  margin: 0 0 0.4em;
}
.md-block > :deep(:last-child) { margin-bottom: 0; }
/* a table or quote never slides under the floated toggle */
.md-block :deep(.md-table),
.md-block :deep(pre:not(.code-lines)),
.md-block :deep(.code-block),
.md-block :deep(blockquote) { clear: both; }
.md-block :deep(h1),
.md-block :deep(h2),
.md-block :deep(h3),
.md-block :deep(h4),
.md-block :deep(h5),
.md-block :deep(h6) {
  color: var(--color-heading);
  font-weight: 600;
  line-height: 1.25;
}
/* a card is a glance: headings step up gently from the body size */
.md-block :deep(h1) { font-size: 1.3em; }
.md-block :deep(h2) { font-size: 1.2em; }
.md-block :deep(h3) { font-size: 1.1em; }
.md-block :deep(h4),
.md-block :deep(h5),
.md-block :deep(h6) { font-size: 1em; }
.md-block :deep(ul),
.md-block :deep(ol) { padding-left: 1.5em; }
.md-block :deep(li + li) { margin-top: 0.15em; }
.md-block :deep(blockquote) {
  padding: 0.5em 1em;
  border-left: 3px solid var(--color-accent);
  background: var(--color-bg-2);
  color: var(--color-muted);
  font-style: italic;
}
/* spec 137 T011: a quote's attribution line ("— Source"), upright and smaller */
.md-block :deep(blockquote > p[data-cite]) {
  font-style: normal;
  font-size: 0.875em;
  text-align: end;
}
/* spec 137 T018: a task item's box, drawn (no input: nothing here is a control) */
.md-block :deep(li[data-task]) { list-style: none; }
.md-block :deep(li[data-task])::before {
  content: "\2610";
  display: inline-block;
  width: 1.25em;
  margin-inline-start: -1.25em;
  color: var(--color-muted);
}
.md-block :deep(li[data-task="done"])::before { content: "\2611"; color: var(--color-accent); }
.md-block :deep(sup) { font-size: 0.75em; line-height: 0; }
.md-block :deep(ol[data-footnotes]) { font-size: 0.875em; color: var(--color-muted); }
.md-block :deep(hr) {
  border: 0;
  border-top: 1px solid var(--color-border);
  margin: 0.5em 0;
}
/* inline code: the global .code-inline look (main.css), here too */
.md-block :deep(:not(pre) > code) {
  font-family: var(--font-mono);
  font-size: 0.8125rem;
  color: var(--color-code-inline-fg);
  background: var(--color-code-inline-bg);
  border: 1px solid var(--color-code-inline-edge);
  padding: 0 0.25em;
  border-radius: var(--radius-sm);
}
.md-block :deep(pre:not(.code-lines)) {
  background: var(--color-bg-2);
  border: 1px solid var(--color-border);
  border-radius: var(--radius-sm);
  padding: 0.5em 0.75em;
  white-space: pre-wrap;
  overflow-wrap: anywhere;
}
.md-block :deep(pre:not(.code-lines) code) { background: none; padding: 0; }
.md-block :deep(.md-table) {
  max-width: 100%;
  overflow-x: auto;
}
.md-block :deep(table) {
  border-collapse: collapse;
  font-size: 0.95em;
}
.md-block :deep(th),
.md-block :deep(td) {
  border: 1px solid var(--color-border);
  padding: 0.4em 0.75em;
  text-align: left;
  vertical-align: top;
  overflow-wrap: normal;
}
.md-block :deep(th) { background: var(--color-bg-2); font-weight: 600; }
.md-block :deep(thead th) { border-bottom: 2px solid var(--color-border-strong); }
/* SPL-2466 row 01: zebra rows. --color-row-alt is a translucent veil (one
   value per theme family, variables.css), so the same step shows on an odd
   (clear) card and on an even (already veiled) one. A pipe table has a tbody;
   an HTML table may hold its rows straight under <table> (counted over the
   rows with a td, so a header row of th stays out). :where keeps these
   at the .md-block weight, so a modifier class or the hover below wins. */
.md-block :deep(:where(tbody > tr:nth-child(even), table > tr:nth-child(even of tr:has(> td)))) {
  background: var(--color-row-alt);
}
.md-block :deep(.md-table--no-zebra :where(tr)) { background: none; }
.md-block :deep(.md-table :where(tbody > tr:hover, table > tr:hover)) {
  background: color-mix(in srgb, var(--color-fg) 4%, transparent);
}
/* SPL-2466 row 05: a sortable header is a button that looks like the header
   (SheetSortButton's look); the sorted column shows its triangle, the
   others a faint one on hover or focus */
.md-block :deep(.md-th-sort) {
  display: inline;
  padding: 0;
  border: 0;
  background: transparent;
  color: inherit;
  font: inherit;
  text-align: inherit;
  cursor: pointer;
}
.md-block :deep(.md-th-sort__mark) {
  display: inline-block;
  min-width: 0.75em;
  margin-inline-start: 4px;
  font-size: 0.625rem;
  color: var(--color-fg);
}
.md-block :deep(.md-th-sort:not([data-sorted]):hover .md-th-sort__mark)::before,
.md-block :deep(.md-th-sort:not([data-sorted]):focus-visible .md-th-sort__mark)::before { content: '▲'; opacity: 0.35; }
.md-block :deep(.md-table--compact :where(th, td)) { padding: 0.2em 0.4em; }
.md-block :deep(.md-table--compact table) { font-size: 0.8125rem; }
.md-block :deep(.md-table--dense table) {
  font-family: var(--font-mono);
  font-variant-numeric: tabular-nums;
}
/* spec 137: a "Table: <desc>" line is the table's caption, read under it */
.md-block :deep(caption) {
  caption-side: bottom;
  padding-top: 0.35em;
  font-size: 0.875em;
  color: var(--color-muted);
  text-align: start;
}
.md-block :deep([data-align="center"]) { text-align: center; }
.md-block :deep([data-align="right"]) { text-align: right; }
.md-block :deep(.msg-link) {
  color: var(--color-accent);
  text-decoration: underline;
  text-underline-offset: 2px;
  unicode-bidi: isolate;
  touch-action: manipulation;
  -webkit-user-drag: none;
}
.md-block :deep(.msg-link:hover) { color: var(--color-accent-pressed); }
/* t1 9dec05c3: a calendar event link reads as a chip */
.md-block :deep(.msg-link--event) {
  display: inline-block;
  padding: 0 6px;
  border: 1px solid var(--color-border);
  border-radius: var(--radius-sm);
  background: var(--color-bg-2);
  text-decoration: none;
}
</style>
