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
      <!-- owner t1 889e15d9: a new document is made through a + and its
           modal, the issues page's pattern. SPL-8073 (owner HUM-10, t1
           3f348d54, msgs 44842c70, 2eefa6bc): it is first on the left, the
           new-topic plus itself (HeaderPlusButton), also with a document
           open; then the topics' +T (msg 1f8f916a). A phone's list keeps
           its floating + (SPL-992). -->
      <button v-if="showNew && phoneList" type="button" class="wsdocs-fab" data-test="ws-docs-new" aria-haspopup="dialog" :aria-label="t('ws_doctree.new_doc')" :title="t('ws_doctree.new_doc')" @click="newOpen = true">
        <UiIcon name="plus" :size="22" :stroke-width="2.5" />
      </button>
      <HeaderPlusButton v-else-if="showNew" class="wsdocs-head__new" data-test="ws-docs-new" aria-haspopup="dialog" :label="t('ws_doctree.new_doc')" @click="newOpen = true" />
      <TagAddButton
        v-if="showTags"
        ref="tagAdd"
        class="wsdocs-head__tag"
        data-test="ws-docs-tag-add"
        :open="tagsOpen"
        aria-controls="ws-docs-tags"
        :title="tagsBar?.full ? t('doc_tags.limit_reached') : t('topic_tags.add')"
        :aria-label="t('topic_tags.add')"
        @click="onTagAdd"
      />
      <!-- SPL-6083 (owner t1 60bf4e56, msg ce88082a): a document open, the
           Documents label and the document picker leave the header; the
           explorer tree's rows open one. The heading stays for screen
           readers. The list (a phone, or no document yet) keeps it. -->
      <!-- SPL-7384 (owner HUM-10, t1 f516f9d9): no Edit button on mobile;
           the title sits next to Back (5 mm / 19 px after it) and a double-tap
           or double-click on a drilled doc/section title opens it for editing -->
      <h2
        data-test="ws-docs-heading"
        :class="{ 'sr-only': docOpen, 'wsdocs-head__drill-title': drillEditable }"
        @click="onHeadingClick"
      >{{ phoneList && drillTitle ? drillTitle : t('ws_doctree.title') }}</h2>
      <!-- SPL-2094 / SPL-3233: the doc view's bar (its contents toggle) teleports
           here on every width; SPL-6083 (msg 55440858): right of it the one
           file menu, in both views, holds Outline / Grid -->
      <div class="wsdocs-head__tools" data-test="ws-docs-head-tools">
        <!-- spec 202 section 4.1: the languages the document can be read in -->
        <DocLangMenu v-if="docOpen && session && openHead.lang" :key="session.doc" :client="client" :source="session.source" :lang="openHead.lang" :translated="session.doc !== session.source" :translations="openHead.translations ?? []" />
        <div id="wsdocs-head-tools" class="wsdocs-head__slot" />
        <WorkspaceDocFileMenu v-if="docOpen && session" :items="fileItems" @choose="chooseFile" />
      </div>
      <!-- spec 196 section 9: the document's workspace tags, a lazy chunk,
           hidden until +T (SPL-8073). Their slot is one fixed row hung under
           the bar, outside the document's flow: opening them, the chunk and
           the tags arriving move nothing (SPL-7830's landing rule), and they
           show wherever the document is scrolled -->
      <div v-if="showTags && tagsOpen && session" id="ws-docs-tags" class="wsdocs-tags" data-test="ws-docs-tags-slot">
        <DocTagsBar ref="tagsBar" :doc="session.source" :client="client" @close="closeTags" />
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
      <!-- spec 202 section 5: no translation in the page's language, the source is shown -->
      <p v-if="session && textLang && !phoneList" class="muted wsdocs-note" role="note" data-test="ws-docs-untranslated">{{ t('ws_doctree.not_translated') }}</p>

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
        @locked="relock"
        @title="(v) => { drillTitle = v }"
      />
      <template v-if="session && root && !phoneList">
        <WorkspaceDocView v-if="view === 'doc'" ref="docView" :key="'doc' + mount" :changed="changed" :session="session" :root="root" :title="docTitle" :text-lang="textLang" :docs="docs" :background="docBg" :read-only="docReadOnly" :locked="docLockedNow" @print="printBranch" @list="openList" @open="openAt" @renamed="renamed" />
        <WorkspaceGridView v-else :key="'grid' + mount" :session="session" :filter="String(route.query.q || '')" @print="printBranch" />
      </template>
    </div>
    <WorkspaceDocPrint :title="docTitle" :items="printItems" :toc="!printPdf" :doc="session?.source ?? ''" :srcs="printSrcs" :media="printMedia" />
    <WorkspaceDocNewDialog v-model:open="newOpen" :create="createDoc" />
    <WorkspaceDocBackgroundDialog v-model:open="bgOpen" :model-value="docBg" @update:model-value="pickBg" />
    <WorkspaceDocLock ref="lockDlg" :client="client" @done="onLocked" @failed="(key) => sayStatus(t(key))" />
  </div>
</template>

<script setup lang="ts">
import { computed, defineAsyncComponent, nextTick, onBeforeUnmount, onMounted, ref, shallowRef, watch } from 'vue'
import WorkspaceDocView from './WorkspaceDocView.vue'
import WorkspaceGridView from './WorkspaceGridView.vue'
import WorkspaceDocPrint from './WorkspaceDocPrint.vue'
import WorkspaceDocNewDialog from './WorkspaceDocNewDialog.vue'
import WorkspaceDocFileMenu from './WorkspaceDocFileMenu.vue'
import DocLangMenu from './DocLangMenu.vue'
import WorkspaceDocBackgroundDialog from './WorkspaceDocBackgroundDialog.vue'
import { DOC_BG_DEFAULT, readDocBg, writeDocBg, type DocBg } from './-doc-background'
import type { PointMenuItem } from '~/components/UiPointMenu.vue'
import QtoFileTree from './QtoFileTree.vue'
import WorkspaceDocLock from './WorkspaceDocLock.vue'
import { docLockEntry, docLockItems, docLocked, type DocLockEntry } from './-doc-lock'
import { canWriteDocs } from '~/utils/ws-docs.mjs'
import { useAccessStore } from '~/stores/access'
/* spec 196 section 9 (SPL-7830): the open document's tags, off the page's own chunk */
const DocTagsBar = defineAsyncComponent(() => import('./DocTagsBar.vue'))
import { createDocSession, DocTreeError, seedStarterDoc, useDocTree, useQtoFolder, type DocHead, type DocItem, type DocSession, type DocTranslation } from './-doctree-api'
import { printImagePaths, printSettled, resolvePrintMedia, type PrintMedia } from './-doc-print-media'
import { dotBlockCount } from '~/utils/dot-diagram'
import { docFileItems } from './-doc-file-items'
import { docLangOf } from './-doc-anchor'
import { useSpoolApi } from '~/composables/useSpoolApi'
import { useMobileStack } from '~/composables/useMobileStack'
import { drillParent } from '~/utils/docs-drill-up.mjs'

type View = 'doc' | 'grid'

/* docKind (SPL-9823): the open document's node kind as the layout's tree read it ('folder' = a folder's page) */
const props = defineProps<{ docKind?: (doc: string) => string }>()

const { t } = useI18n({ useScope: 'global' })
const route = useRoute()
const router = useRouter()
const client = useDocTree()
const defaultLocale = String(useRuntimeConfig().public.defaultLocale || '')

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
/* locked (SPL-9823): the head's restricted_to_human, the open document is locked to the reader */
/* textLang (spec 202): the source's language when it stands in for a missing translation, else '' */
const openHead = ref<{ id: string, title: string, readOnly?: boolean, locked?: boolean, textLang?: string, lang?: string, translations?: DocTranslation[] }>({ id: '', title: '' })
const docTitle = computed(() => (openHead.value.id === docId.value ? openHead.value.title : ''))
const textLang = computed(() => (openHead.value.id === docId.value && openHead.value.textLang) || '')
/* SPL-10214: the browser tab's name */
usePageName(() => docTitle.value || t('ws_doctree.title'))
const docReadOnly = computed(() => openHead.value.id === docId.value && openHead.value.readOnly === true)
const docLockedNow = computed(() => openHead.value.id === docId.value && openHead.value.locked === true)
/* SPL-6083: a document on screen (not the phone's list): the header is its bar alone */
const docOpen = computed(() => Boolean(docId.value) && !phoneList.value)
/* the + makes a document: from a phone's list, with none yet, and (SPL-8073) with one open */
const showNew = computed(() => state.value === 'ready' || (phoneList.value && state.value === 'loading'))
/* SPL-8073: +T shows the open document's tags, saves a typed one, else hides them, as on a topic (TopicTagsBar onPlusClick) */
const showTags = computed(() => docOpen.value && Boolean(session.value) && view.value === 'doc')
const tagsOpen = ref(false)
const tagsBar = ref<{ full: boolean, save: () => boolean } | null>(null)
const tagAdd = ref<{ focus: () => void } | null>(null)
function onTagAdd() {
  if (!tagsOpen.value) tagsOpen.value = true
  else if (!tagsBar.value?.save()) tagsOpen.value = false
}
/** Escape in the tags: hidden, the focus back on +T */
function closeTags() {
  tagsOpen.value = false
  tagAdd.value?.focus()
}
watch([docId, view], () => { tagsOpen.value = false })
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
/* SPL-9823: then Lock to me / Unlock, where the hub takes it (-doc-lock.ts) */
const access = useAccessStore()
const lockDlg = ref<{ run: (doc: string, entry: DocLockEntry) => void } | null>(null)
const fileItems = computed<PointMenuItem[]>(() => [...docFileItems(view.value, docView.value?.empty ?? true), ...docLockItems(docLockEntry({
  kind: props.docKind?.(docId.value) ?? 'doc', locked: docLockedNow.value, canWrite: canWriteDocs(access.me), actingAs: Boolean(access.me?.actAs),
}))])
function chooseFile(id: string) {
  if (id === 'lock' || id === 'unlock') return lockDlg.value?.run(docId.value, id)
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
  const lang = docLangOf(route.path)
  const h = await s.run(() => client.head(id, lang, defaultLocale))
  if (!h || id !== docId.value) return
  s.doc = h.id
  s.source = h.source_doc_id || id
  if (lang && s.source !== id && !await toSource(id, s.source)) return
  s.rev.value = h.rev
  openHead.value = { id: docId.value, title: h.title, readOnly: h.read_only === true, locked: docLocked(h), textLang: h.fallback ? h.lang : '', lang: h.lang, translations: h.translations }
  root.value = h.root
  session.value = s
  mount.value++
}

/** spec 202 section 4.1: a translation's id never stays in the address: its source's takes
    its place under the same prefix; false = the reader has moved on meanwhile */
async function toSource(id: string, source: string): Promise<boolean> {
  const at = router.currentRoute.value
  if (at.path !== route.path || at.query.doc !== id) return false
  opening.id = source /* this run opens it: the watch below starts no second one */
  await router.replace({ path: at.path, query: { ...at.query, doc: source }, hash: at.hash })
  return docId.value === source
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
  if (translated()) openHead.value = { ...openHead.value, title }
  else retitle(docId.value, title)
}
/** a translation is on screen: its title and rev are not the source's, which the list and the tree show */
const translated = () => Boolean(session.value && session.value.doc !== session.value.source)

/** a document renamed (the doc view, the list, the tree): the list and the open head take the hub's title.
    SPL-7215 W1: a document past the 200-doc list is not in it, so the list is read again: the
    rename made it the newest (updated_at), it joins the list and the tree's folders read again */
function retitle(doc: string, title: string, rev?: number) {
  if (openHead.value.id === doc && !translated()) openHead.value = { ...openHead.value, title }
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
  const paths = printImagePaths(r.items, s.source)
  const [srcs, media] = await Promise.all([
    Promise.all(paths.map(async (p) => [p, await client.imageSrc(p)])), resolvePrintMedia(client, s.source, r.items)])
  afterPrint()
  printSrcs.value = Object.fromEntries(srcs)
  printMedia.value = media
  printItems.value = r.items
  printPdf.value = Boolean(o.pdf)
  await nextTick()
  /* SPL-7692: the print waits for its markdown, its Graphviz diagrams and its pictures, as the read view shows them (bounded) */
  await printSettled(document.querySelector('[data-test=ws-doc-print]'), r.items.reduce((n, it) => n + dotBlockCount(it.body), 0))
  /* after the last wait: a head update in between would put the page title back (SPL-9968) */
  if (o.pdf) {
    const { printFileName } = await import('~/utils/msg-print')
    if (!restoreTitle) restoreTitle = document.title
    document.title = printFileName(docTitle.value || t('ws_doctree.untitled'))
  }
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

/** a document's lock changed (the file menu, the tree): the list and the open head show it */
function relock(doc: string, locked: boolean) {
  const to = locked ? access.me?.humanId || 'me' : ''
  docs.value = docs.value.map((d) => (d.id === doc ? { ...d, restricted_to_human: to } : d))
  if (openHead.value.id === doc) openHead.value = { ...openHead.value, locked }
}
function onLocked(doc: string, locked: boolean) {
  relock(doc, locked)
  sayStatus(t(locked ? 'ws_doctree.lock.locked' : 'ws_doctree.lock.unlocked'))
}

defineExpose({ docs, docId, session, newOpen, pick, openAt, refreshDocs, docMoved, sayStatus, retitle, relock })
</script>

<style scoped>
/* SPL-8073 (owner HUM-10, t1 3f348d54, msg 58425d50: "20% less high than
   now"): 69 px -> 55 px, the 44 px buttons and the 1 px line inside it */
.wsdocs-head { position: relative; z-index: 2; gap: 12px; flex-wrap: wrap; min-height: 55px; padding-block: 5px; }
.wsdocs-head__tools { display: flex; align-items: center; gap: 4px; margin-inline-start: auto; min-width: 0; }
.wsdocs-head__slot { display: flex; min-width: 0; }
.wsdocs-head__tools:not(:has(button)) { display: none; }
.wsdocs-body { display: grid; align-content: start; gap: 8px; }
/* spec 196 section 9: the tags row, its box there before its lazy chunk loads */
.wsdocs-tags {
  position: absolute;
  top: 100%;
  inset-inline: 0;
  height: 2rem;
  border-bottom: 1px solid var(--color-border);
  background: var(--color-surface);
}
/* SPL-7178: the page colour of the doc view's theme (.wsdoc--bg-<id>, -doc-background.css) */
.wsdocs-body--sheet { background: var(--color-bg); color: var(--color-fg); }
/* a phone's list: the issues page's floating + (issues.vue .issues-fab, SPL-978 / SPL-992), same size and look */
.wsdocs-fab {
  position: fixed;
  inset-inline-end: 16px;
  bottom: calc(16px + max(var(--composer-dock-h, 0px), env(safe-area-inset-bottom, 0px)));
  z-index: 15;
  display: inline-flex;
  align-items: center;
  justify-content: center;
  width: 56px;
  height: 56px;
  padding: 0;
  border: 0;
  border-radius: 50%;
  overflow: hidden;
  background: var(--color-accent);
  color: var(--color-on-accent);
  cursor: pointer;
  box-shadow: 0 3px 5px rgba(0, 0, 0, 0.2), 0 6px 10px rgba(0, 0, 0, 0.14), 0 1px 18px rgba(0, 0, 0, 0.12);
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
  /* SPL-7384: drill-down title sits on the top row, ~5 mm (19 px) after Back */
  .wsdocs-head:not(.wsdocs-head--doc) { z-index: auto; flex-wrap: nowrap; gap: 19px; min-height: calc(var(--tap) + 8px); padding-block: 4px; }
  .wsdocs-head:not(.wsdocs-head--doc) h2 { flex: 1 1 0; min-width: 0; }
  .wsdocs-head__drill-title { touch-action: manipulation; }
  /* a document open: one strip, no wrap: the Back chevron, +, +T, then the
     contents toggle and the file menu at the end (SPL-3233, SPL-6083,
     SPL-8073). The heading is for screen readers only. The strip was 45 px,
     now 36 (0.8x), lower than a 44 px tap: each button keeps its 44 px box,
     which hangs 9 px under the strip, over the document, its icon centred in
     the strip (the page clips above it, so none hangs there). */
  .wsdocs-head--doc { flex-wrap: nowrap; height: 36px; min-height: 36px; padding-block: 0; gap: 8px; }
  .wsdocs-head--doc :deep(:is(.mobile-back, .wsdoc__tool, .wsdoc-filemenu__btn, .wsdoc-langs__btn)) { margin-bottom: -9px; padding-bottom: 9px; }
  /* the two small ones: 44 px from one's centre to the next, so no two tap
     boxes overlap; the boxes start at the strip's top as well */
  .wsdocs-head__new { margin-inline-start: 4px; }
  .wsdocs-head__tag { margin-inline-start: 14px; }
  .wsdocs-head--doc :is(.wsdocs-head__new, .wsdocs-head__tag)::before { translate: 0 4.5px; }
  .wsdocs-tags { height: calc(var(--tap) + 4px); }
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
