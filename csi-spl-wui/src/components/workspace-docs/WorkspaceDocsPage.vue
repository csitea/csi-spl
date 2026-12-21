<!-- Spec 113 T006: the body of /workspace/docs (pages/workspace/docs.vue
     loads it on demand): workspace documents, an outline and a grid over one
     tree (?doc=<id>&view=doc|grid). The DB is the source of truth
     (spec 0); every edit is one of the hub's ops (T004, /v1/workspace/doctree)
     with the doc rev this page read, so neither view can break the tree. A
     412 (someone else changed the document) shows the reload prompt.
     On a phone (owner t1 8bf89f96, msgs dfe000c1, c09ae88e, d8a12bb3) the
     page drills down as Channels -> channel -> topic does: with no ?doc= it
     lists one level of the documents' tree (QtoFileTree `drill`, the node in
     ?in=), its path as the title; a tap on a row with rows under it pushes
     the next level, any other row opens the document there. Every step is a
     route push, so the Back chevron (MobileBack), a swipe and browser Back
     walk back up the same way they leave a channel. A level loaded fresh
     (t1 3b8891e0) has none of those entries: Back steps up in place
     (utils/docs-drill-up.mjs) until the top. -->
<template>
  <div class="feed-col wsdocs-page" data-test="ws-docs-page">
    <!-- qto reading panel row 01 (owner t1 a1b42c34, msg 02749694: one small
         bar at the top): a phone with a document open draws one row -->
    <header class="feed-header wsdocs-head" :class="{ 'wsdocs-head--doc': docId && !phoneList }">
      <MobileBack />
      <!-- SPL-6083 (owner t1 60bf4e56, msg ce88082a): a document open, the
           Documents label, the + and the document picker leave the header;
           the explorer tree's / and folder menus make a document, its rows
           open one. The heading stays for screen readers. The list (a phone,
           or no document yet) keeps all of it. -->
      <!-- SPL-7384 (owner HUM-10, t1 f516f9d9): no Edit button on mobile;
           the title sits next to Back (5 mm / 19 px after it) and a double-tap
           or double-click on a drilled doc/section title opens it for editing -->
      <h2
        data-test="ws-docs-heading"
        :class="{ 'sr-only': docOpen, 'wsdocs-head__drill-title': drillEditable }"
        @click="onHeadingClick"
      >{{ phoneList && drillTitle ? drillTitle : t('ws_doctree.title') }}</h2>
      <!-- owner t1 889e15d9: a new document is made through the + and its
           modal, the issues page's pattern (SPL-978 round +; SPL-992 on a
           phone it floats bottom right) -->
      <button v-if="showNew" type="button" class="wsdocs-fab" data-test="ws-docs-new" aria-haspopup="dialog" :aria-label="t('ws_doctree.new_doc')" :title="t('ws_doctree.new_doc')" @click="newOpen = true">
        <UiIcon name="plus" :size="22" :stroke-width="2.5" />
      </button>
      <!-- SPL-2094 / SPL-3233: the doc view's bar (its contents toggle) teleports
           here on every width; SPL-6083 (msg 55440858): right of it the one
           file menu, in both views, holds Outline / Grid -->
      <div class="wsdocs-head__tools" data-test="ws-docs-head-tools">
        <div id="wsdocs-head-tools" class="wsdocs-head__slot" />
        <WorkspaceDocFileMenu v-if="docOpen && session" :items="fileItems" @choose="chooseFile" />
      </div>
    </header>
    <!-- SPL-7178 (owner HUM-10, csitea ef232b15, msg 5de11ee4: "it should be
         only white - no line in the middle of the doc with changing
         background"): with the document view open the scroller wears the
         page's theme too, so its colour fills the pane at any scroll -->
    <div class="feed-body wsdocs-body" :class="sheet ? ['wsdocs-body--sheet', 'wsdoc--bg-' + docBg] : undefined" data-test="ws-docs-body">
      <p v-if="state === 'loading'" class="muted wsdocs-note">{{ t('ws_doctree.loading') }}</p>
      <p v-else-if="state === 'off'" class="muted wsdocs-note" data-test="ws-docs-off">{{ t('ws_doctree.off') }}</p>
      <div v-else-if="state === 'failed'" class="wsdocs-note" role="alert">
        <p>{{ t('ws_doctree.load_failed') }}</p>
        <button type="button" class="btn ghost" @click="loadDocs">{{ t('ws_doctree.retry') }}</button>
      </div>
      <p v-else-if="!docs.length" class="muted wsdocs-note" data-test="ws-docs-none">{{ t('ws_doctree.empty_docs') }}</p>

      <div v-if="session?.stale.value" class="wsdocs-stale" role="alert" data-test="ws-docs-stale">
        <UiIcon name="alert-triangle" :size="18" />
        <span>{{ t('ws_doctree.stale') }}</span>
        <button type="button" class="btn" data-test="ws-docs-reload" @click="reopen">{{ t('ws_doctree.reload') }}</button>
      </div>
      <p v-else-if="session?.error.value" class="wsdocs-error" role="alert" data-test="ws-docs-error">{{ t(session.error.value) }}</p>

      <QtoFileTree
        v-if="phoneList && state === 'ready'"
        :docs="docs"
        active=""
        :rev="0"
        :client="client"
        :drill="drillAt"
        @drill="drillTo"
        @open="openFromList"
        @renamed="renamedInList"
        @deleted="deletedInList"
        @new-doc="newOpen = true"
        @refresh="refreshDocs"
        @title="(v) => { drillTitle = v }"
      />
      <template v-if="session && root && !phoneList">
        <!-- spec 196 section 9: the document's workspace tags, a lazy chunk.
             Its slot is in this chunk and one fixed row tall, so the chunk
             and the tags arriving after a deep link landed move nothing
             (R7 of SPL-7830: the heading ended 39.6 px under the header) -->
        <div v-if="view === 'doc'" class="wsdocs-tags" data-test="ws-docs-tags-slot">
          <DocTagsBar :doc="session.doc" :client="client" />
        </div>
        <WorkspaceDocView v-if="view === 'doc'" ref="docView" :key="'doc' + mount" :changed="changed" :session="session" :root="root" :title="docTitle" :docs="docs" :background="docBg" :read-only="docReadOnly" @print="printBranch" @list="openList" @open="openAt" @renamed="renamed" />
        <WorkspaceGridView v-else :key="'grid' + mount" :session="session" :filter="String(route.query.q || '')" @print="printBranch" />
      </template>
    </div>
    <WorkspaceDocPrint :title="docTitle" :items="printItems" :toc="!printPdf" :doc="session?.doc ?? ''" :srcs="printSrcs" :media="printMedia" />
    <WorkspaceDocNewDialog v-model:open="newOpen" :create="createDoc" />
    <WorkspaceDocBackgroundDialog v-model:open="bgOpen" :model-value="docBg" @update:model-value="pickBg" />
  </div>
</template>

<script setup lang="ts">
import { computed, defineAsyncComponent, nextTick, onBeforeUnmount, onMounted, ref, shallowRef, watch } from 'vue'
import WorkspaceDocView from './WorkspaceDocView.vue'
import WorkspaceGridView from './WorkspaceGridView.vue'
import WorkspaceDocPrint from './WorkspaceDocPrint.vue'
import WorkspaceDocNewDialog from './WorkspaceDocNewDialog.vue'
import WorkspaceDocFileMenu from './WorkspaceDocFileMenu.vue'
import WorkspaceDocBackgroundDialog from './WorkspaceDocBackgroundDialog.vue'
import { DOC_BG_DEFAULT, readDocBg, writeDocBg, type DocBg } from './-doc-background'
import type { PointMenuItem } from '~/components/UiPointMenu.vue'
import QtoFileTree from './QtoFileTree.vue'
/* spec 196 section 9 (SPL-7830): the open document's tags, off the page's own chunk */
const DocTagsBar = defineAsyncComponent(() => import('./DocTagsBar.vue'))
import { createDocSession, DocTreeError, seedStarterDoc, useDocTree, useQtoFolder, type DocHead, type DocItem, type DocSession } from './-doctree-api'
import { printImagePaths, printSettled, resolvePrintMedia, type PrintMedia } from './-doc-print-media'
import { dotBlockCount } from '~/utils/dot-diagram'
import { docFileItems } from './-doc-file-items'
import { useSpoolApi } from '~/composables/useSpoolApi'
import { useMobileStack } from '~/composables/useMobileStack'
import { drillParent } from '~/utils/docs-drill-up.mjs'

type View = 'doc' | 'grid'

const { t } = useI18n({ useScope: 'global' })
const route = useRoute()
const router = useRouter()
const client = useDocTree()

const docs = ref<DocHead[]>([])
const state = ref<'loading' | 'ready' | 'off' | 'failed'>('loading')
const session = shallowRef<DocSession | null>(null)
const root = ref('')
const mount = ref(0)
/* the tree moved a section of the open document: the doc view reads it again (SPL-1892) */
const changed = ref(0)
const newOpen = ref(false)
const printItems = ref<DocItem[]>([])
/* the printed images' sources, resolved before the browser prints */
const printSrcs = ref<Record<string, string>>({})
/* the printed media files (spec 190 W3): a picture's fresh signed URL, a player's length, asked at print time */
const printMedia = ref<Record<string, PrintMedia>>({})
/* SPL-7119: Export to PDF prints the document alone (no contents list) under a file name of its title */
const printPdf = ref(false)
let restoreTitle = ''
/* removes the listeners that end a print (armAfterPrint) */
let disarmPrint: (() => void) | null = null

const docId = computed(() => String(route.query.doc || '') || docs.value[0]?.id || '')
/* the phone's drill-down: no document asked for, the list; ?in= the node on screen */
const stack = useMobileStack()
const phoneList = computed(() => stack.isMobile.value && !route.query.doc)
const drillAt = computed(() => String(route.query.in || ''))
const drillTitle = ref('')
const view = computed<View>(() => (route.query.view === 'grid' ? 'grid' : 'doc'))
/* SPL-7215: the open document's title is its head's, read on open: the list is the
   hub's 200 most recently changed (docTreeListMax), so an older document is not
   in it and its title read "Untitled document" (prd csitea: 411 docs) */
/* readOnly (SPL-8920): the hub's head said read_only, a prompt doc this reader may not write */
const openHead = ref<{ id: string, title: string, readOnly?: boolean }>({ id: '', title: '' })
const docTitle = computed(() => (openHead.value.id === docId.value ? openHead.value.title : ''))
const docReadOnly = computed(() => openHead.value.id === docId.value && openHead.value.readOnly === true)
/* SPL-6083: a document on screen (not the phone's list): the header is its bar alone */
const docOpen = computed(() => Boolean(docId.value) && !phoneList.value)
/* the + makes a document from the list (a phone) or when there is none yet; with one open, the tree's menus do */
const showNew = computed(() => (phoneList.value ? state.value === 'ready' || state.value === 'loading' : state.value === 'ready' && !docs.value.length))
const docView = ref<InstanceType<typeof WorkspaceDocView> | null>(null)

async function setQuery(q: Record<string, string>) {
  const next: Record<string, unknown> = { ...route.query, ...q }
  for (const k of Object.keys(next)) if (next[k] === '') delete next[k] /* an empty value leaves the URL */
  /* SPL-6083: a replace, but through push: on a phone a menu's sheet that just
     closed (the file menu's Outline / Grid) still has its Back entry, and the
     mobile stack holds a push until that entry is gone (useMobileStack);
     router.replace would write the entry its Back then drops */
  await router.push({ query: next as Record<string, string>, replace: true })
}
function setView(v: View) {
  void setQuery({ view: v, q: '' })
}

/* SPL-3233 / SPL-6083 / SPL-7119: the header's file menu (-doc-file-items.ts) */
const fileItems = computed<PointMenuItem[]>(() => docFileItems(view.value, docView.value?.empty ?? true))
function chooseFile(id: string) {
  if (id === 'print') void printBranch(null)
  else if (id === 'export_pdf') void printBranch(null, { pdf: true })
  else if (id === 'export_md') void docView.value?.exportDoc()
  else if (id === 'background') bgOpen.value = true
  else if (id === 'view_doc' || id === 'view_grid') setView(id === 'view_doc' ? 'doc' : 'grid')
}

/* SPL-6139: the doc view's page background, this viewer's (-doc-background.ts);
   read on mount, as the generated page has no localStorage */
const docBg = ref<DocBg>(DOC_BG_DEFAULT)
const bgOpen = ref(false)
/* SPL-7178: the document view on screen: the scroller is its sheet */
const sheet = computed(() => Boolean(session.value && root.value) && !phoneList.value && view.value === 'doc')
function pickBg(bg: DocBg) {
  docBg.value = bg
  writeDocBg(bg)
}

/** Qto's "open as list": the grid, filtered to one branch's number */
function openList(outline: string) {
  void setQuery({ view: 'grid', q: outline })
}

/** a search hit in another document: open it, then its heading */
async function openAt(doc: string, item: string) {
  const { q: _q, ...rest } = route.query
  await router.replace({ query: { ...rest, doc, view: 'doc' }, hash: '#ws-doc-' + item })
  await open()
}

/* SPL-7277: the document the last open() was for, and its run while it reads the head */
let opening: { id: string, run: Promise<void> | null } = { id: '', run: null }

/** open (or reopen) the current document: its head, a fresh session, the view remounted.
    A second call for the document already opening joins that run. */
async function open() {
  const id = docId.value
  if (opening.run && opening.id === id) return opening.run
  const run = openDoc(id)
  opening = { id, run }
  try {
    await run
  } finally {
    if (opening.run === run) opening.run = null
  }
}

async function openDoc(id: string) {
  session.value = null
  openHead.value = { id: '', title: '' }
  root.value = ''
  if (!id || phoneList.value) return
  const s = createDocSession(client, id)
  const h = await s.run(() => client.head(id))
  if (!h || id !== docId.value) return
  s.rev.value = h.rev
  openHead.value = { id, title: h.title, readOnly: h.read_only === true }
  root.value = h.root
  session.value = s
  mount.value++
}

/* SPL-7277 (owner HUM-10, csitea 9123e196): the route is the doc id's one source, so
   the page opens what it names. A ?doc= that changed with no open() after it (a
   navigation that never reached its open(), Back / Forward) kept the previous
   document's body under "Untitled document" (docTitle reads only the open head),
   and every later click on that document's rows took it for the open one */
watch(docId, (id) => {
  if (state.value === 'ready' && id !== opening.id) void open()
})

/* the route is the doc id's one source: open only once the navigation has landed */
async function pick(id: string) {
  await setQuery({ doc: id })
  await open()
}

/** the doc view renamed the open document: the tree and the print title show the new one, the view stays mounted */
function renamed(title: string) {
  retitle(docId.value, title)
}

/** a document renamed (the doc view, the list, the tree): the list and the open head take the hub's title.
    SPL-7215 W1: a document past the 200-doc list is not in it, so the list is read again: the
    rename made it the newest (updated_at), it joins the list and the tree's folders read again */
function retitle(doc: string, title: string, rev?: number) {
  if (openHead.value.id === doc) openHead.value = { ...openHead.value, title }
  if (!docs.value.some((d) => d.id === doc)) {
    void client.list().then((l) => { docs.value = l }).catch(() => undefined)
    return
  }
  docs.value = docs.value.map((d) => (d.id === doc ? { ...d, title, ...(rev === undefined ? {} : { rev }) } : d))
}

/** a phone row with rows under it: the next level, one history entry deeper */
async function drillTo(key: string) {
  const { in: _in, ...rest } = route.query
  await router.push({ query: key ? { ...rest, in: key } : rest })
}

/* t1 3b8891e0: a level loaded fresh (a new tab, a reload, a shared ?in=)
   has no entry of ours below it. Back steps up to the level above in place,
   one a tap, to the top of Documents; only from the top does it leave */
stack.up(() => {
  const key = drillAt.value
  if (!phoneList.value || !key) return false
  void drillParent(key, { nodes: (p) => client.nodes(p), subtree: (d) => client.subtree(d) })
    .then((up) => (drillAt.value === key ? setQuery({ in: up ?? '' }) : undefined))
  return true
})

/** a phone row without rows under it (or a level's Edit): the document there, one entry deeper */
async function openFromList(doc: string, item: string) {
  const { in: _in, q: _q, ...rest } = route.query
  await router.push({ query: { ...rest, doc, view: 'doc' }, hash: item ? '#ws-doc-' + item : '' })
  await open()
}

const drillEditable = computed(() => Boolean(phoneList.value && drillAt.value && !drillAt.value.startsWith('f:')))
const DBL_TAP_MS = 350
let headingTapAt = 0
function openDrilled() {
  const [kind, doc, item] = drillAt.value.split(':')
  if (doc) void openFromList(doc, kind === 'i' ? item : '')
}
function onHeadingClick(ev: MouseEvent) {
  if (!drillEditable.value) return
  const now = performance.now()
  if (ev.detail >= 2 || (headingTapAt > 0 && now - headingTapAt <= DBL_TAP_MS)) {
    headingTapAt = 0
    openDrilled()
    return
  }
  headingTapAt = now
}

/** the list's Rename and Delete (its menu) */
function renamedInList(doc: string, title: string, rev: number) {
  retitle(doc, title, rev)
}
function deletedInList(doc: string) {
  docs.value = docs.value.filter((d) => d.id !== doc)
  if (drillAt.value.split(':')[1] === doc) void setQuery({ in: '' })
}

/** the tree deleted a folder with its documents: the list read again; the open one gone, the first left opens */
async function refreshDocs() {
  try {
    docs.value = await client.list()
  } catch { return }
  if (docId.value && !docs.value.some((d) => d.id === docId.value)) await pick(docs.value[0]?.id ?? '')
}

function reopen() {
  void open()
}

async function loadDocs() {
  state.value = 'loading'
  try {
    docs.value = await client.list()
    state.value = 'ready'
    await open()
  } catch (e) {
    const status = e instanceof DocTreeError ? e.status : 0
    state.value = status === 401 || status === 403 || status === 404 ? 'off' : 'failed'
  }
}

/* the explorer's current folder (QtoFileTree): a new document lands in it */
const folder = useQtoFolder()

/** the modal's create: the typed title (required there) and meta description, in the explorer's current folder; the new document starts with the starter outline and opens */
async function createDoc(title: string, description: string) {
  const r = await client.create(title, description, folder.value)
  await seedStarterDoc(client, r.id, r.rev)
  docs.value = await client.list()
  state.value = 'ready'
  /* a phone opens it as its list does, one history entry deeper: Back returns to the level it was made in */
  if (phoneList.value) await openFromList(r.id, '')
  else await pick(r.id)
}

function afterPrint() {
  disarmPrint?.()
  disarmPrint = null
  document.documentElement.classList.remove('ws-doc-printing')
  printItems.value = []
  printSrcs.value = {}
  printMedia.value = {}
  printPdf.value = false
  if (restoreTitle) document.title = restoreTitle
  restoreTitle = ''
}

/*
 * SPL-7119 (R7 W3, as the feed's SPL-6110 in utils/msg-print-run): a desktop's
 * print returns when its dialog closes and afterprint ends the print there. A
 * phone's (a coarse pointer) may return at once and fire afterprint before the
 * page is laid out for print, which took the block away first: there the block
 * (print-only, never on screen) and the file-name title stay until the reader
 * touches the page again, the next print, or the page unmounts.
 */
function armAfterPrint() {
  const phone = typeof window.matchMedia === 'function' && window.matchMedia('(pointer: coarse)').matches
  const events: readonly string[] = phone ? ['pointerdown', 'keydown'] : ['afterprint']
  for (const e of events) window.addEventListener(e, afterPrint, { capture: true, once: true })
  disarmPrint = () => { for (const e of events) window.removeEventListener(e, afterPrint, { capture: true }) }
}

/**
 * print (D-Q2): one subtree read (no item = the whole document), the browser's print.
 * SPL-7119 `pdf`: Export to PDF, the same print engine as the feed's (spec 005
 * FR-020): the print block alone, never the explorer tree, the contents pane or
 * the header, with no contents list, and the page titled with the file name
 * Save as PDF offers (utils/msg-print printFileName of the document's title).
 * SPL-7692: the bodies print through the read view's markdown (MdRun), and
 * the browser's print waits until that markdown, every diagram and every
 * picture is in.
 */
async function printBranch(item: DocItem | null, o: { pdf?: boolean } = {}) {
  const s = session.value
  if (!s) return
  const r = await s.run(() => client.subtree(s.doc, item?.id))
  if (!r) return
  /* SPL-7692: the md page's pictures too (the assets route), as the read view shows them */
  const paths = printImagePaths(r.items, s.doc)
  const [srcs, media] = await Promise.all([
    Promise.all(paths.map(async (p) => [p, await client.imageSrc(p)])), resolvePrintMedia(client, s.doc, r.items)])
  afterPrint()
  printSrcs.value = Object.fromEntries(srcs)
  printMedia.value = media
  printItems.value = r.items
  printPdf.value = Boolean(o.pdf)
  if (o.pdf) {
    const { printFileName } = await import('~/utils/msg-print')
    if (!restoreTitle) restoreTitle = document.title
    document.title = printFileName(docTitle.value || t('ws_doctree.untitled'))
  }
  await nextTick()
  /* SPL-7692: the print waits for its markdown, its Graphviz diagrams and its pictures, as the read view shows them (bounded) */
  await printSettled(document.querySelector('[data-test=ws-doc-print]'), r.items.reduce((n, it) => n + dotBlockCount(it.body), 0))
  document.documentElement.classList.add('ws-doc-printing')
  armAfterPrint()
  window.print()
}

onMounted(() => {
  docBg.value = readDocBg()
  /* test hook (mock tenant only): another writer moves the doc rev on */
  if (useSpoolApi().mock) {
    const w = window as unknown as Record<string, unknown>
    w.__wsDocTreeBump = () => client.bumpForTest(docId.value)
    w.__wsDocTreeCall = (method: string, path: string, body?: Record<string, unknown>) => client.callForTest(method, path, body)
  }
  void loadDocs()
})
onBeforeUnmount(afterPrint)

/* the Qto file tree (WorkspaceDocsLayout, t1 efde25bb) reads the list and drives the page */
/** the tree moved a section: the open document takes the hub's rev and shows the new order (the grid remounts) */
function docMoved(doc: string, rev: number) {
  const s = session.value
  if (!s || doc !== s.doc) return
  s.rev.value = rev
  s.stale.value = false
  if (view.value === 'doc') changed.value++
  else mount.value++
}

function sayStatus(text: string) {
  docView.value?.say(text)
}

defineExpose({ docs, docId, session, newOpen, pick, openAt, refreshDocs, docMoved, sayStatus, retitle })
</script>

<style scoped>
.wsdocs-head { gap: 12px; flex-wrap: wrap; }
.wsdocs-head__tools { display: flex; align-items: center; gap: 4px; margin-inline-start: auto; min-width: 0; }
.wsdocs-head__slot { display: flex; min-width: 0; }
.wsdocs-head__tools:not(:has(button)) { display: none; }
.wsdocs-body { display: grid; align-content: start; gap: 8px; }
/* spec 196 section 9: the tags row, reserved before its lazy chunk loads */
.wsdocs-tags { height: 2rem; min-width: 0; }
/* SPL-7178: the page colour of the doc view's theme (.wsdoc--bg-<id>, -doc-background.css) */
.wsdocs-body--sheet { background: var(--color-bg); color: var(--color-fg); }
/* the issues page's + (issues.vue .issues-fab, SPL-978 / SPL-992), same size and look */
.wsdocs-fab {
  position: relative;
  flex: 0 0 auto;
  display: inline-flex;
  align-items: center;
  justify-content: center;
  width: 2.5rem;
  height: 2.5rem;
  padding: 0;
  border: 0;
  border-radius: 50%;
  overflow: hidden;
  background: var(--color-accent);
  color: var(--color-on-accent);
  cursor: pointer;
  box-shadow: 0 1px 3px rgba(0, 0, 0, 0.3), 0 1px 2px rgba(0, 0, 0, 0.2);
  transition: box-shadow 0.15s ease, background-color 0.15s ease, transform 0.1s ease;
}
.wsdocs-fab:hover {
  background: var(--color-accent-pressed);
  box-shadow: 0 3px 6px rgba(0, 0, 0, 0.3), 0 2px 4px rgba(0, 0, 0, 0.22);
}
.wsdocs-fab:active { transform: scale(0.96); }
@media (prefers-reduced-motion: reduce) {
  .wsdocs-fab { transition: none; }
  .wsdocs-fab:active { transform: none; }
}
@media (max-width: 820px) {
  .wsdocs-fab {
    position: fixed;
    inset-inline-end: 16px;
    bottom: calc(16px + max(var(--composer-dock-h, 0px), env(safe-area-inset-bottom, 0px)));
    z-index: 15;
    width: 56px;
    height: 56px;
    box-shadow: 0 3px 5px rgba(0, 0, 0, 0.2), 0 6px 10px rgba(0, 0, 0, 0.14), 0 1px 18px rgba(0, 0, 0, 0.12);
  }
  /* a document open: one strip (<= 46 px), no wrap: the Back chevron, then
     the contents toggle and the file menu (two 44 px taps) at the end
     (SPL-3233, SPL-6083). The heading is for screen readers only. */
  /* SPL-7384: drill-down title sits on the top row, ~5 mm (19 px) after Back */
  .wsdocs-head:not(.wsdocs-head--doc) { flex-wrap: nowrap; gap: 19px; }
  .wsdocs-head:not(.wsdocs-head--doc) h2 { flex: 1 1 0; min-width: 0; }
  .wsdocs-head__drill-title { touch-action: manipulation; }
  .wsdocs-head--doc { flex-wrap: nowrap; min-height: 45px; padding-block: 0; gap: 8px; }
  .wsdocs-head--doc .wsdocs-head__tools { flex: 0 0 auto; gap: 0; }
  /* SPL-7384: the open doc sheet owns its 2:1 left/right white space (WorkspaceDocView) */
  .wsdocs-body--sheet { padding-inline: 0; }
}
.wsdocs-note { padding: 12px 16px; }
.wsdocs-stale {
  display: flex;
  align-items: center;
  gap: 8px;
  margin: 0 12px;
  padding: 8px 12px;
  border: 1px solid var(--color-danger);
  border-radius: var(--radius-sm);
  flex-wrap: wrap;
}
.wsdocs-error { margin: 0 12px; color: var(--color-danger); }
</style>
