<!-- Owner HUM-10 (t1 efde25bb): the Docs (Qto) left panel is a VS Code-like
     file tree of the workspace documents, not the channel list. Each
     document is a top row; opened, it shows its sections (the spec 113
     nested-set tree, read with one subtree call per document) as nested
     rows, a section with sections under it expanding and collapsing. The
     open document is highlighted and opens expanded; a click (or Enter)
     on a document opens it, on a section opens its document at that
     section. The rows are drawn by the shared UiFileTree. No visible
     heading above the tree (msg 8471b818: "Remove the documents label,
     not needed."); its name stays on the aria-labels.
     Each document row has a menu (msgs 635c2125, 500ca8f5: "a right-click
     menu on each of the documents ... Delete, Edit, figure out something
     else"): right-click, a long press on a phone, or Shift+F10 / the
     context-menu key. Edit opens it; Rename is the hub's PATCH
     /v1/workspace/doctree/{doc}; Copy link and Open in a new tab use the
     page's own URL. Delete confirms first, then the hub's DELETE
     /v1/workspace/doctree/{doc} under a fresh head rev.
     On a phone (owner t1 8bf89f96, msgs dfe000c1, c09ae88e, d8a12bb3: "drill
     down" as from Channels to a channel to a topic) the page passes `drill`,
     the node on screen ('' = the top level): the rows are that node's
     children only. A row with rows under it drills one level deeper
     (`drill`), any other opens (`open`); `title` names the node's path.
     Folders (spec 120, owner t1 3b8891e0): the tree's top level is the
     hub's /nodes, folders first; a folder row expands (desktop) or drills
     (phone, `f:<node>`) into its own /nodes. The page's + New document lands
     in the current folder (useQtoFolder): the last folder picked on the
     desktop, the level shown on a phone. A hub without /nodes keeps the
     flat list.
     The root (owner t1 f6bec016, msg 9663760c: "remove the + button on the
     file explorer on the left side of the qto view, also add the root dir -
     which / , the creation of the files and dirs should happen only via the
     right click"; msg b06f13ad: "but keep the + button of the creae new
     document"): no + at the top of the tree; one `/` row at depth 0 holds
     the top level, open by default, expanding and collapsing like a folder,
     and on a phone it tops the first drill level the same way. Its menu
     has New document and New folder, landing at the top level (no Rename,
     no Delete), so every creation in the explorer goes through a row's
     menu, and an empty workspace still makes its first one from `/`. The
     page's + New document stays.
     A folder row and a section row have a menu too (owner t1 ed2e3583, msg
     407fc16f: a right-click in the Qto file system opens a matching menu
     for the directories as well), the same
     UiPointMenu, keys and long press. A folder's: New document and New
     folder in it, Rename (PATCH /folders/{folder}), Copy path, Delete
     (confirmed; a folder that holds anything shows its counts and goes
     with them, DELETE /folders/{folder}?recursive=1). A section's: Open,
     Copy link, Open in a new tab.
     Spec 137 T023 (§4.1, owner t1 bed3ed0a msg 0e9d17b5: "one spool-hub
     file system"): on the desktop, under the workspace's documents, one
     Repository row holds the repository's docs (the /docs tree.json) as
     folders and files in the same tree, the same keys; a file opens in the
     explorer's right pane (`repo`, WorkspaceRepoDoc), a workspace row opens
     the Qto document again. The layout passes `repo` (the open repo doc's
     path, '' = none); without it (the phone's drill list) there is no such
     row.
     Re-order (SPL-1873, owner t1 1a9a14b6 msg 32d5ea87: "enable drag and
     drop aka re-order of files within folders in the qto file explorer"):
     a document or folder row drags onto the gap before or after a row of
     its kind (folders stay first), in its own folder or another, or onto a
     folder row or `/` to go into it; the hub's nodes/{node}/move with
     before / after keeps the order. Escape cancels; Alt+Up / Alt+Down move
     the focused row within its folder; on a phone, a long press opens the
     menu and a drag after it moves the row.
     Sections (SPL-1892, owner t1 089630f7 msg fcf24997: "enable drag and
     drop of sections of documents in the qto view in a single document"):
     a section row drags the same way within its own document only: onto
     the gap by a section (a re-order, or onto that section's level), onto
     a section (its last child) or onto its document's row (the top level,
     last). Another document or a folder refuses it. The drop is the hub's
     items/{item}/move {rev, parent, ord} under the rev the tree read; a
     stale rev (412) reads the document again and says so, it never
     overwrites. `moved` tells the page, so the open document shows the
     new order and numbers.
     Lock (SPL-9823, owner t1 82af69da): a document row's menu has "Lock to
     me", or "Unlock" when it is locked (WorkspaceDocLock); a locked row shows
     a lock sign. Not for a folder's page (its row is a folder's), a reader
     without docs.write or an act-as session (-doc-lock.ts). `locked` tells
     the page. -->
<template>
  <nav class="qto-tree" :class="{ 'qto-tree--sub': Boolean(props.drill && !props.drill.startsWith('f:')) }" data-test="qto-file-tree" :aria-label="t('ws_doctree.title')">
    <WorkspaceDocNewDialog v-model:open="folderOpen" folder :create="makeFolder" />
    <UiFileTree :rows="rows" :label="t('ws_doctree.title')" :can-drop="canDrop" @toggle="toggle" @select="select" @menu="openMenu" @move="moveRow" @lift="menu = null" />
    <UiPointMenu
      :open="Boolean(menu)"
      :x="menu?.x ?? 0"
      :y="menu?.y ?? 0"
      :items="menuItems"
      :label="t(`ws_doctree.${menu?.kind === 'root' ? 'folder' : menu?.kind ?? 'doc'}_menu.label`)"
      :block="`qto-${menu?.kind ?? 'doc'}-menu`"
      :testid="`qto-${menu?.kind ?? 'doc'}-menu`"
      @choose="choose"
      @close="menu = null"
    />
    <UiDialog :open="Boolean(renaming)" :title="t(renaming?.startsWith('f:') ? 'ws_doctree.folder_menu.rename_title' : 'ws_doctree.edit_doc_title')" size="sm" @update:open="(v) => { if (!v) renaming = null }">
      <form class="qto-rename" data-test="qto-rename-form" @submit.prevent="rename">
        <input
          v-model="renameTo"
          type="text"
          maxlength="500"
          data-autofocus
          data-test="qto-rename-title"
          :aria-label="t(renaming?.startsWith('f:') ? 'ws_doctree.folder_name' : 'ws_doctree.col_title')"
          :placeholder="renaming?.startsWith('f:') ? '' : t('ws_doctree.default_doc_title')"
          :disabled="busy"
        >
        <p v-if="renameError" class="qto-rename__error" role="alert" data-test="qto-rename-error">{{ t(renameError) }}</p>
        <div class="qto-rename__actions">
          <button type="button" class="btn ghost" :disabled="busy" @click="renaming = null">{{ t('common.cancel') }}</button>
          <button type="submit" class="btn" data-test="qto-rename-save" :disabled="busy || (renaming?.startsWith('f:') && !renameTo.trim())">{{ t('ws_doctree.doc_menu.rename') }}</button>
        </div>
      </form>
    </UiDialog>
    <UiConfirm
      :open="Boolean(deleting)"
      :title="t('ws_doctree.doc_menu.delete_title')"
      testid="qto-delete"
      :confirm-label="t('ws_doctree.delete_confirm')"
      :busy-label="t('ws_doctree.deleting')"
      :busy="busy"
      :error="deleteError ? t(deleteError) : ''"
      @update:open="(v) => { if (!v) deleting = null }"
      @confirm="removeDoc"
    >
      <p>{{ t('ws_doctree.doc_menu.delete_body', { title: deletingTitle }) }}</p>
    </UiConfirm>
    <UiConfirm
      :open="Boolean(dropping)"
      :title="t('ws_doctree.folder_menu.delete_title')"
      testid="qto-folder-delete"
      :confirm-label="t('ws_doctree.delete_confirm')"
      :busy-label="t('ws_doctree.deleting')"
      :busy="busy"
      :error="deleteError ? t(deleteError) : ''"
      @update:open="(v) => { if (!v) dropping = null }"
      @confirm="removeFolder"
    >
      <p>{{ t('ws_doctree.folder_menu.delete_body', { name: dropping?.name ?? '' }) }}</p>
      <p v-if="dropping?.held" data-test="qto-folder-delete-held">{{ t('ws_doctree.folder_menu.delete_held', { folders: dropping.held.folders, documents: dropping.held.documents }) }}</p>
    </UiConfirm>
    <WorkspaceDocLock ref="lockDlg" :client="props.client" @done="onLocked" @failed="say" />
    <p class="qto-tree__status" role="status" data-test="qto-tree-status">{{ status }}</p>
  </nav>
</template>

<script setup lang="ts">
import { computed, onBeforeUnmount, reactive, ref, watch } from 'vue'
import UiFileTree, { type FileTreeRow } from '~/components/UiFileTree.vue'
import UiPointMenu, { type PointMenuItem } from '~/components/UiPointMenu.vue'
import UiDialog from '~/components/UiDialog.vue'
import UiConfirm from '~/components/UiConfirm.vue'
import { writeClipboard } from '~/utils/clipboard.mjs'
import { docLink } from './-doc-anchor'
import WorkspaceDocNewDialog from './WorkspaceDocNewDialog.vue'
import { type DocHead, type DocItem, type DocNode, type DocTreeClient } from './-doctree-api'
import { docHeadOf, readRoot } from './-doc-head'
import { QTO_ROOT as ROOT, docKey, folderKey, itemKey, useQtoTreeFolders } from '~/composables/useQtoTreeFolders'
import { useQtoTreeDrop } from '~/composables/useQtoTreeDrop'
import { useQtoTreeRepo } from '~/composables/useQtoTreeRepo'
import { useQtoTreeEdits } from '~/composables/useQtoTreeEdits'
import { useMsgShortcutsOn } from '~/composables/useMsgShortcuts'
import { copyWorkspaceDoc, type QtoCopyKind } from './-doctree-copy'
import WorkspaceDocLock from './WorkspaceDocLock.vue'
import { docLockEntry, docLockItems, docLocked, type DocLockEntry } from './-doc-lock'
import { canWriteDocs } from '~/utils/ws-docs.mjs'
import { useAccessStore } from '~/stores/access'

const props = defineProps<{ docs: DocHead[], active: string, rev: number, client: DocTreeClient, drill?: string | null, repo?: string }>()
const emit = defineEmits<{ locked: [doc: string, locked: boolean], open: [doc: string, item: string], moved: [doc: string, rev: number], renamed: [doc: string, title: string, rev: number], deleted: [doc: string], drill: [key: string], title: [path: string], newDoc: [], refresh: [], repo: [path: string] }>()
const { t } = useI18n({ useScope: 'global' })

/* row keys (useQtoTreeFolders): / the root, f:<node> a folder, d:<doc> a document, i:<doc>:<item> a section;
   the Repository branch (T023): r: itself, rd:<path> a repo folder, rf:<path> a repo doc */
/* each loaded document's items grouped by parent, in outline order */
const kids = ref<Record<string, Map<string, DocItem[]>>>({})
/* each loaded document's rev and root item, as its subtree read them: a section move's precondition and top level;
   rootOf is reactive: a document past the 200-doc list has no other root, and the tree's head of it reads it (SPL-7286) */
const revOf: Record<string, number> = {}
const rootOf = reactive<Record<string, string>>({})
const activeItem = ref('')

async function load(doc: string) {
  try {
    const r = await props.client.subtree(doc)
    const m = new Map<string, DocItem[]>()
    revOf[doc] = r.rev
    rootOf[doc] = readRoot(r.items)
    for (const it of r.items) {
      if (!it.parent) continue
      const list = m.get(it.parent) || []
      list.push(it)
      m.set(it.parent, list)
    }
    for (const list of m.values()) list.sort((a, b) => a.ord - b.ord)
    kids.value = { ...kids.value, [doc]: m }
  } catch { /* the document row stays, without sections */ }
}

/* an empty title reads as the document view's placeholder (Heading 1.1) */
const itemName = (it: DocItem) => it.title.trim() || t('ws_doctree.heading_placeholder', { n: it.outline })
const docName = (d: DocHead) => d.title || t('ws_doctree.default_doc_title')

function sectionRow(doc: string, it: DocItem, m: Map<string, DocItem[]>, depth: number): FileTreeRow {
  const key = itemKey(doc, it.id)
  const sub = (m.get(it.id) || []).length > 0
  const name = itemName(it)
  return { key, depth, name, title: it.title.trim() ? `${it.outline} ${name}` : name, icon: sub ? 'plus' : 'list', kind: 'section', menu: true, drag: true, into: true, expandable: sub, open: sub && opened.value.has(key), active: doc === props.active && it.id === activeItem.value }
}

function docRow(d: DocHead, depth = 0): FileTreeRow {
  const m = kids.value[d.id]
  const badge = lockedOf(d.id) ? { icon: 'lock' as const, label: t('ws_doctree.lock.sign') } : undefined
  return { key: docKey(d.id), depth, name: docName(d), icon: 'file-text', kind: 'doc', badge, menu: true, drag: Boolean(nodeOfDoc(d.id)), into: true, expandable: !m || (m.get(d.root) || []).length > 0, open: opened.value.has(docKey(d.id)), active: d.id === props.active && !activeItem.value && !folderPicked.value }
}

/* the folders and the expanded rows (useQtoTreeFolders) */
const folders = useQtoTreeFolders({ client: () => props.client, docs: () => props.docs, active: () => props.active })
const { opened, setOpen, nodesAt, folderOf, nodesOff, folder, folderPicked, loadNodes, folderOfDoc, nodeOfDoc, folderRow, rootRow, folderPath, makeFolder, pickRoot } = folders
const folderOpen = ref(false)

/** a document node as the list's head (the list carries the live title), else as the node says, rooted where its subtree read found */
function headOf(n: DocNode): DocHead {
  return docHeadOf(props.docs, n, rootOf[n.doc] || '')
}

/** a document's folder node, as loaded so far */
function nodeByDoc(doc: string): DocNode | undefined {
  for (const list of Object.values(nodesAt.value)) for (const n of list) if (n.doc === doc) return n
  return undefined
}

/** a document is locked to the reader: the list's head says so, else its node (SPL-9823; an older hub: neither) */
function lockedOf(doc: string): boolean {
  const h = props.docs.find((d) => d.id === doc)
  return h ? docLocked(h) : docLocked(nodeByDoc(doc))
}

/** a document's node kind: 'folder' for a folder's page, else 'doc' */
function kindOf(doc: string): string {
  return nodeByDoc(doc)?.kind ?? 'doc'
}

/** a document's head by id: the list's, else its folder node's; null when neither has it */
function headFor(doc: string): DocHead | null {
  const n = nodeByDoc(doc)
  return props.docs.find((d) => d.id === doc) || (n ? headOf(n) : null)
}

const drilling = computed(() => typeof props.drill === 'string')

/** the phone's node on screen: its document and the parent its rows hang from */
const drillNode = computed(() => {
  const [kind, doc, item] = (props.drill || '').split(':')
  const d = doc ? headFor(doc) : null
  if (!d) return null
  return { doc: d, parent: kind === 'i' ? item : d.root }
})

/** one level of folders and documents, as phone rows */
function levelRows(parent: string, depth = 0): FileTreeRow[] {
  return (nodesAt.value[parent] || []).map((n) => ({ ...(n.kind === 'folder' ? folderRow(n, depth) : docRow(headOf(n), depth)), expandable: n.kind === 'folder' || docRow(headOf(n)).expandable, open: false, active: false }))
}

/** the phone's first level: the `/` row, the top level under it while it is open */
function topRows(): FileTreeRow[] {
  const root = { ...rootRow(), active: false }
  if (!root.open) return [root]
  if (nodesOff.value) return [root, ...props.docs.map((d) => ({ ...docRow(d, 1), open: false, active: false }))]
  return [root, ...levelRows('', 1)]
}

/** the phone's drill-down: the rows of one node, one level */
const drillRows = computed<FileTreeRow[]>(() => {
  if (!props.drill) return topRows()
  if (props.drill.startsWith('f:')) return levelRows(props.drill.slice(2))
  const n = drillNode.value
  const m = n && kids.value[n.doc.id]
  if (!n || !m) return []
  return (m.get(n.parent) || []).map((it) => ({ ...sectionRow(n.doc.id, it, m, 0), open: false, active: false }))
})

/** the node's path, document first: Handbook / Introduction / Scope */
const drillTitle = computed(() => {
  if (props.drill?.startsWith('f:')) return folderPath(props.drill.slice(2))
  const n = drillNode.value
  if (!n) return ''
  const names: string[] = []
  const byId = new Map<string, DocItem>()
  for (const list of kids.value[n.doc.id]?.values() || []) for (const it of list) byId.set(it.id, it)
  for (let it = byId.get(n.parent); it; it = byId.get(it.parent)) names.unshift(itemName(it))
  return [docName(n.doc), ...names].join(' / ')
})
/* SPL-7384: on mobile drill-down a double-tap / double-click on a doc or
   section row opens it for editing; a single tap still drills when it has kids */
const DRILL_DBL_MS = 300
let drillTap: { key: string, at: number, timer: ReturnType<typeof setTimeout> } | null = null
function clearDrillTap() {
  if (!drillTap) return
  clearTimeout(drillTap.timer)
  drillTap = null
}
watch(drillTitle, (v) => emit('title', v), { immediate: true })
watch(() => props.drill, (key) => {
  clearDrillTap()
  if (typeof key !== 'string') return
  if (key.startsWith('f:')) {
    folder.value = key.slice(2)
    if (!nodesAt.value[folder.value]) void loadNodes(folder.value)
    return
  }
  const doc = key.split(':')[1]
  folder.value = doc ? folderOfDoc(doc) : ''
  if (doc && !kids.value[doc]) void load(doc)
}, { immediate: true })

/* the Repository branch (T023, useQtoTreeRepo): r: itself, rd:<path> a repo folder, rf:<path> a repo doc */
const status = ref('')
const { REPO, repoDocs, toggleRepo, repoRows } = useQtoTreeRepo({ repo: () => props.repo, opened, setOpen, status, t })

const rows = computed<FileTreeRow[]>(() => {
  if (drilling.value) return drillRows.value
  const tail = repoDocs ? repoRows() : []
  const out: FileTreeRow[] = []
  const walk = (doc: string, m: Map<string, DocItem[]>, parent: string, depth: number) => {
    for (const it of m.get(parent) || []) {
      const row = sectionRow(doc, it, m, depth)
      out.push(row)
      if (row.open) walk(doc, m, it.id, depth + 1)
    }
  }
  const pushDoc = (d: DocHead, depth: number) => {
    const row = docRow(d, depth)
    out.push(row)
    const m = kids.value[d.id]
    if (row.open && m) walk(d.id, m, d.root, depth + 1)
  }
  const level = (parent: string, depth: number) => {
    for (const n of nodesAt.value[parent] || []) {
      if (n.kind === 'doc') {
        pushDoc(headOf(n), depth)
        continue
      }
      const row = folderRow(n, depth)
      out.push(row)
      if (row.open) level(n.id, depth + 1)
    }
  }
  out.push(rootRow())
  if (!out[0].open) return [...out, ...tail]
  if (nodesOff.value || !nodesAt.value['']) for (const d of props.docs) pushDoc(d, 1)
  else level('', 1)
  return [...out, ...tail]
})

function drillTapRow(key: string) {
  if (key.startsWith('f:')) return void emit('drill', key)
  const [kind, doc, item] = key.split(':')
  const now = performance.now()
  if (drillTap && drillTap.key === key && now - drillTap.at <= DRILL_DBL_MS) {
    clearDrillTap()
    emit('open', doc, kind === 'i' ? item : '')
    return
  }
  clearDrillTap()
  const timer = setTimeout(() => {
    drillTap = null
    void drillSelect(key)
  }, DRILL_DBL_MS)
  drillTap = { key, at: now, timer }
}

/** a phone row: one with rows under it drills, any other opens */
async function drillSelect(key: string) {
  if (key.startsWith('f:')) return void emit('drill', key)
  const [kind, doc, item] = key.split(':')
  if (!kids.value[doc]) await load(doc)
  const m = kids.value[doc]
  const parent = kind === 'i' ? item : headFor(doc)?.root || rootOf[doc]
  if (m && parent && (m.get(parent) || []).length) emit('drill', key)
  else emit('open', doc, kind === 'i' ? item : '')
}

function toggle(key: string) {
  if (key === ROOT) return setOpen(ROOT, !opened.value.has(ROOT))
  if (drilling.value) return void drillTapRow(key)
  if (key === REPO || key.startsWith('rd:')) return toggleRepo(key)
  const on = !opened.value.has(key)
  setOpen(key, on)
  if (on && key.startsWith('d:') && !kids.value[key.slice(2)]) void load(key.slice(2))
  if (on && key.startsWith('f:') && !nodesAt.value[key.slice(2)]) void loadNodes(key.slice(2))
}

/** a folder row: it becomes the current folder (+ New document creates in it) and opens */
function pickFolder(key: string) {
  folder.value = key.slice(2)
  folderPicked.value = true
  if (!opened.value.has(key)) toggle(key)
  else if (!nodesAt.value[folder.value]) void loadNodes(folder.value)
}

function select(key: string) {
  if (key === ROOT) return drilling.value ? toggle(ROOT) : pickRoot()
  if (drilling.value) return void drillTapRow(key)
  if (key === REPO || key.startsWith('rd:')) return toggleRepo(key)
  if (key.startsWith('rf:')) {
    folderPicked.value = false
    activeItem.value = ''
    return void emit('repo', key.slice(3))
  }
  if (key.startsWith('f:')) return pickFolder(key)
  folderPicked.value = false
  if (key.startsWith('d:')) {
    const doc = key.slice(2)
    folder.value = folderOfDoc(doc)
    activeItem.value = ''
    if (!opened.value.has(key)) toggle(key)
    emit('open', doc, '')
    return
  }
  const [, doc, item] = key.split(':')
  activeItem.value = item
  if (opened.value.has(key) === false && rows.value.find((r) => r.key === key)?.expandable) setOpen(key, true)
  emit('open', doc, item)
}

/* the re-order (useQtoTreeDrop): where a dragged row may land, and the hub's move there */
const { canDrop, moveRow } = useQtoTreeDrop({ client: () => props.client, active: () => props.active, folders, kids, revOf, rootOf, load, say, moved: (doc, rev) => emit('moved', doc, rev) })

/* the row edit dialogs (useQtoTreeEdits): folder delete, document delete, rename; the menus below open them */
/** a document's title as its row shows it: the list's head, else its folder node's (SPL-7249: the list is the 200 newest) */
function titleOf(doc: string): string {
  return props.docs.find((d) => d.id === doc)?.title ?? nodeByDoc(doc)?.title ?? ''
}
const { dropping, deleting, deleteError, deletingTitle, renaming, renameTo, renameError, busy, askRename, removeFolder, removeDoc, rename } = useQtoTreeEdits({ client: () => props.client, titleOf, listed: (doc) => props.docs.some((d) => d.id === doc), folders, t, refresh: () => emit('refresh'), deleted: (doc) => emit('deleted', doc), renamed: (doc, title, rev) => emit('renamed', doc, title, rev) })

/* each row kind's menu (UiPointMenu, the WUI's one menu at a point) */
type MenuKind = 'doc' | 'folder' | 'section' | 'root'
const NEW_DOC: PointMenuItem = { id: 'new_doc', icon: 'plus', labelKey: 'ws_doctree.folder_menu.new_doc' }
const NEW_FOLDER: PointMenuItem = { id: 'new_folder', icon: 'folder', labelKey: 'ws_doctree.folder_menu.new_folder' }
const MENUS: Record<MenuKind, PointMenuItem[]> = {
  doc: [
    { id: 'edit', icon: 'edit', labelKey: 'ws_doctree.doc_menu.edit' },
    { id: 'rename', icon: 'pencil', labelKey: 'ws_doctree.doc_menu.rename' },
    { id: 'copy_link', icon: 'copy', labelKey: 'ws_doctree.doc_menu.copy_link' },
    { id: 'copy_text', icon: 'file-text', labelKey: 'ws_doctree.doc_menu.copy_text' },
    { id: 'copy_md', icon: 'file-code', labelKey: 'ws_doctree.doc_menu.copy_md' },
    { id: 'new_tab', icon: 'open', labelKey: 'ws_doctree.doc_menu.new_tab' },
    { id: 'delete', icon: 'delete', labelKey: 'ws_doctree.doc_menu.delete', danger: true },
  ],
  folder: [
    NEW_DOC,
    NEW_FOLDER,
    { id: 'rename', icon: 'pencil', labelKey: 'ws_doctree.doc_menu.rename' },
    { id: 'copy_path', icon: 'copy', labelKey: 'ws_doctree.folder_menu.copy_path' },
    { id: 'delete', icon: 'delete', labelKey: 'ws_doctree.folder_menu.delete', danger: true },
  ],
  section: [
    { id: 'open', icon: 'go', labelKey: 'ws_doctree.section_menu.open' },
    { id: 'copy_link', icon: 'copy', labelKey: 'ws_doctree.doc_menu.copy_link' },
    { id: 'new_tab', icon: 'open', labelKey: 'ws_doctree.doc_menu.new_tab' },
  ],
  /* the root: create only; a hub without folders has no New folder */
  root: [NEW_DOC, NEW_FOLDER],
}
const KINDS: Record<string, MenuKind> = { d: 'doc', f: 'folder', i: 'section', [ROOT]: 'root' }
const keysOn = useMsgShortcutsOn()
const docHints: Partial<Record<string, string>> = { copy_text: '⇧T', copy_md: '⇧C' }
const menu = ref<{ kind: MenuKind, key: string, x: number, y: number } | null>(null)
const menuItems = computed(() => {
  if (menu.value?.kind === 'root' && nodesOff.value) return [NEW_DOC]
  const list = menu.value?.kind === 'doc' ? withLock(MENUS.doc, menu.value.key.slice(2)) : MENUS[menu.value?.kind ?? 'doc']
  if (menu.value?.kind !== 'doc' || !keysOn.value) return list
  return list.map((it) => (docHints[it.id] ? { ...it, keyHint: docHints[it.id] } : it))
})
let statusTimer: ReturnType<typeof setTimeout> | undefined
const router = useRouter()
const localePath = useLocalePath()

/* SPL-9823: Lock to me / Unlock, before Delete, where the hub takes it */
const access = useAccessStore()
const lockDlg = ref<{ run: (doc: string, entry: DocLockEntry) => void } | null>(null)
function withLock(list: PointMenuItem[], doc: string): PointMenuItem[] {
  const entry = docLockEntry({ kind: kindOf(doc), locked: lockedOf(doc), canWrite: canWriteDocs(access.me), actingAs: Boolean(access.me?.actAs) })
  return [...list.slice(0, -1), ...docLockItems(entry), ...list.slice(-1)]
}
/** the lock changed: the node shows it now, the page updates its list and the open head */
function onLocked(doc: string, locked: boolean) {
  const n = nodeByDoc(doc)
  if (n) n.restricted = locked
  emit('locked', doc, locked)
  say(locked ? 'ws_doctree.lock.locked' : 'ws_doctree.lock.unlocked')
}

function openMenu(key: string, x: number, y: number) {
  clearDrillTap()
  const kind = KINDS[key.split(':')[0]]
  if (kind) menu.value = { kind, key, x, y }
}

/** a document's own address, at a section when item is set: the page that opens it */
function docHref(doc: string, item = ''): string {
  return docLink((to) => router.resolve(localePath(to)), location.origin, doc, item)
}

/** a short line under the tree (the copy's answer, a refused move), gone after 3 s */
function say(key: string) {
  status.value = t(key)
  clearTimeout(statusTimer)
  statusTimer = setTimeout(() => { status.value = '' }, 3000)
}

async function copied(text: string, okKey: string) {
  status.value = ''
  say(await writeClipboard(text) ? okKey : 'common.copy_failed')
}

async function copyDoc(doc: string, kind: QtoCopyKind) {
  status.value = ''
  const ok = await copyWorkspaceDoc({ doc, kind, docs: props.docs, client: props.client, t }).catch(() => false)
  say(ok ? (kind === 'copy_md' ? 'ws_doctree.doc_menu.md_copied' : 'ws_doctree.doc_menu.text_copied') : 'common.copy_failed')
}

async function choose(id: string) {
  const m = menu.value
  if (!m) return
  if (m.kind === 'folder') return chooseFolder(id, m.key.slice(2))
  if (m.kind === 'root') return chooseFolder(id, '')
  const [, doc, item = ''] = m.key.split(':')
  if (id === 'open' && drilling.value) emit('open', doc, item)
  else if (id === 'open') select(m.key)
  else if (id === 'edit' && drilling.value) emit('open', doc, '')
  else if (id === 'edit') select(docKey(doc))
  else if (id === 'rename') askRename(m.key, titleOf(doc))
  else if (id === 'copy_link') await copied(docHref(doc, item), 'ws_doctree.doc_menu.link_copied')
  else if (id === 'copy_text' || id === 'copy_md') await copyDoc(doc, id)
  else if (id === 'new_tab') window.open(docHref(doc, item), '_blank', 'noopener')
  else if (id === 'lock' || id === 'unlock') lockDlg.value?.run(doc, id)
  else if (id === 'delete') {
    deleteError.value = ''
    deleting.value = doc
  }
}

/** a folder's menu (node '' = the root's): New document / New folder land in it (the current folder) */
async function chooseFolder(id: string, node: string) {
  if (id === 'new_doc' || id === 'new_folder') {
    folder.value = node
    if (id === 'new_doc') emit('newDoc')
    else folderOpen.value = true
  } else if (id === 'rename') askRename(folderKey(node), folderOf.value[node]?.name || '')
  else if (id === 'copy_path') await copied(folderPath(node), 'ws_doctree.folder_menu.path_copied')
  else if (id === 'delete') {
    deleteError.value = ''
    dropping.value = { node, name: folderOf.value[node]?.name || '' }
  }
}

/* the open document opens expanded; another document clears the section mark */
watch(() => props.active, (doc, was) => {
  if (doc !== was) folderPicked.value = false
  if (doc !== was && was) activeItem.value = ''
  if (!doc) return
  if (!opened.value.has(docKey(doc))) setOpen(docKey(doc), true)
  if (!kids.value[doc]) void load(doc)
}, { immediate: true })

/* an edit in the open document (its rev moved on): read its sections again, once the edits settle */
let timer: ReturnType<typeof setTimeout> | undefined
watch(() => props.rev, () => {
  clearTimeout(timer)
  if (props.active) timer = setTimeout(() => { void load(props.active) }, 400)
})
onBeforeUnmount(() => {
  clearDrillTap()
  clearTimeout(timer)
  clearTimeout(statusTimer)
})
defineExpose({ say, kindOf })
</script>

<style scoped>
.qto-tree { padding: 8px 4px; text-align: start; }
.qto-tree__status { margin: 4px 8px 0; font-size: 0.75rem; color: var(--color-muted); }
.qto-tree__status:empty { display: none; }
.qto-rename { display: grid; gap: 12px; }
.qto-rename input {
  font: inherit;
  padding: 8px 10px;
  border: 1px solid var(--color-border);
  border-radius: var(--radius-sm);
  background: var(--color-bg);
  color: var(--color-fg);
}
.qto-rename__error { margin: 0; color: var(--color-danger); }
.qto-rename__actions { display: flex; justify-content: flex-end; gap: 8px; }
/* SPL-7384 (owner HUM-10, t1 f516f9d9): on mobile drill-down align every
   subsection row (with or without children) at ~5 mm (~19 px: .feed-body 6 px
   + row 13 px) from the start edge; expandable rows place their chevron at
   the trailing edge so parent and leaf icons share the same column */
@media (max-width: 820px) {
  .qto-tree--sub { min-width: 0; padding-inline: 0 4px; }
  .qto-tree--sub :deep(.ftree__row) { padding-inline-start: 13px; touch-action: manipulation; }
  .qto-tree--sub :deep(.ftree__name) { flex: 1 1 auto; }
  .qto-tree--sub :deep(.ftree__chev) { order: 1; }
  .qto-tree--sub :deep(.ftree__chev:not([data-test="file-tree-toggle"])) { display: none; }
}
</style>
