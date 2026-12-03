<!-- Owner HUM-10 (t1 efde25bb): on the Docs (Qto) page the left panel is a
     file tree of the workspace documents instead of the channel list. The
     sidebar keeps its icon rail only (railLinkSection: /workspace/docs is a
     docs section, as /docs is), and this is the two panes: the tree
     (QtoFileTree) left, the page (WorkspaceDocsPage) right, each scrolling
     on its own. At <= 820 px the tree is not drawn: the page itself is the
     phone's drill-down (WorkspaceDocsPage, t1 8bf89f96).
     Spec 137 T023: the tree's Repository branch opens a repository doc in
     the right pane (?repo=<path>, WorkspaceRepoDoc) while the Qto page
     stays mounted behind it; a workspace row drops ?repo= and opens the
     document as before.
     SPL-1857: the tree | page bar is the shell's PaneDivider, so it drags,
     takes the keys and resets on a double click like the channel sidebar's,
     on the same clamp; the width is kept on this device (useDocsTreeWidth
     in usePaneWidths). Not drawn at <= 820 px (main.css hides a sidebar
     divider there), as the tree is not.
     SPL-7178 (owner HUM-10, csitea ef232b15, msg ea77c668: "I would expect
     to be able to hide the left panel and see the whole document in the
     center"): the tree's own triangle (spec 050's look) in its bottom corner
     folds it to a strip and back; the page takes the width. The layout's
     messages triangle is not drawn on this route (layouts/default). -->
<template>
  <div class="wsdocs-layout" data-test="ws-docs-layout" tabindex="-1" @keydown="onKey">
    <div
      class="wsdocs-layout__tree"
      :class="{ 'wsdocs-layout__tree--shut': shut }"
      :style="shut ? undefined : { flexBasis: `${tree.width.value}px` }"
      data-test="ws-docs-tree"
    >
      <div v-show="!shut" id="qto-file-tree" class="wsdocs-layout__scroll">
        <QtoFileTree
          v-if="page"
          ref="treeView"
          :docs="page.docs"
          :active="repoPath ? '' : page.docId"
          :rev="page.session?.rev.value ?? 0"
          :client="client"
          :repo="repoPath"
          @repo="openRepo"
          @open="openFromTree"
          @moved="(doc, rev) => page?.docMoved(doc, rev)"
          @renamed="renamedFromTree"
          @deleted="deletedFromTree"
          @new-doc="page.newOpen = true"
          @refresh="page.refreshDocs()"
        />
      </div>
      <button
        type="button"
        class="pane-collapse"
        :class="[`pane-collapse--${side}`, shut ? 'pane-collapse--collapsed pane-collapse--point-end' : 'pane-collapse--point-start']"
        data-test="ws-docs-tree-collapse"
        :aria-expanded="shut ? 'false' : 'true'"
        :aria-label="t(shut ? 'ws_doctree.expand' : 'ws_doctree.collapse')"
        :title="t(shut ? 'ws_doctree.expand' : 'ws_doctree.collapse')"
        @click="toggleTree"
      >
        <span class="pane-collapse__tri" aria-hidden="true" />
      </button>
    </div>
    <PaneDivider
      v-if="!shut"
      pane="sidebar"
      :value="tree.width.value"
      :min="tree.bounds.value.min"
      :max="tree.bounds.value.max"
      @input="tree.set"
      @reset="tree.reset"
    />
    <WorkspaceRepoDoc v-if="repoPath" :path="repoPath" class="wsdocs-layout__page" />
    <WorkspaceDocsPage v-show="!repoPath" ref="page" class="wsdocs-layout__page" />
  </div>
</template>

<script setup lang="ts">
import { computed, defineAsyncComponent, nextTick, onMounted, ref } from 'vue'
import WorkspaceDocsPage from './WorkspaceDocsPage.vue'
import QtoFileTree from './QtoFileTree.vue'
import { useDocTree } from './-doctree-api'
import { useDocsTreeWidth } from '~/composables/usePaneWidths'
import { useMsgShortcutsOn } from '~/composables/useMsgShortcuts'
import { OVERLAY_OPEN } from '~/utils/msg-shortcuts-dom.mjs'
import { inTypingOrOverlay } from '~/utils/msg-shortcuts.mjs'
import { inTextField } from '~/utils/pane-close'
import { qtoShortcutFor } from '~/utils/qto-copy.mjs'
import { copyWorkspaceDoc, type QtoCopyKind } from './-doctree-copy'
import { useSessionStore } from '~/stores/session'
import { collapseSide } from '~/utils/pane-collapse.mjs'

/* T023: the repo doc pane loads when a repo doc is first opened */
const WorkspaceRepoDoc = defineAsyncComponent(() => import('./WorkspaceRepoDoc.vue'))

const route = useRoute()
const router = useRouter()
/** the repository doc open in the right pane ('' = the Qto page) */
const repoPath = computed(() => (typeof route.query.repo === 'string' ? route.query.repo : ''))
const client = useDocTree()
const tree = useDocsTreeWidth()
const page = ref<InstanceType<typeof WorkspaceDocsPage> | null>(null)
const treeView = ref<InstanceType<typeof QtoFileTree> | null>(null)
const { t } = useI18n({ useScope: 'global' })
const keysOn = useMsgShortcutsOn()
const session = useSessionStore()

/* SPL-7178: the tree folded to its strip, kept on this device; the corner
   follows the close-buttons rule as spec 050's triangles do */
const TREE_SHUT_KEY = 'spool.docs-tree-collapsed'
const shut = ref(false)
const side = computed(() => collapseSide(session.claims?.close_buttons))
function toggleTree() {
  shut.value = !shut.value
  try { localStorage.setItem(TREE_SHUT_KEY, shut.value ? '1' : '0') } catch { /* private mode: not kept */ }
}
onMounted(() => {
  try { shut.value = localStorage.getItem(TREE_SHUT_KEY) === '1' } catch { /* private mode: open */ }
})

/** the tree's Rename: the list (and the open document's title and rev) take the hub's answer */
function renamedFromTree(doc: string, title: string, rev: number) {
  const p = page.value
  if (!p) return
  p.docs = p.docs.map((d) => (d.id === doc ? { ...d, title, rev } : d))
  if (doc === p.docId && p.session) p.session.rev.value = rev
}

/** the tree's Delete: the list drops it; the open document gone, the first one left opens */
function deletedFromTree(doc: string) {
  const p = page.value
  if (!p) return
  p.docs = p.docs.filter((d) => d.id !== doc)
  if (doc === p.docId) void p.pick(p.docs[0]?.id ?? '')
}

/** a Repository row: its doc in the right pane, the Qto page kept as it was */
function openRepo(path: string) {
  void router.push({ query: { ...route.query, repo: path }, hash: '' })
}

/** a tree row: the open document's section scrolls into view; anything else opens through the page */
async function openFromTree(doc: string, item: string) {
  if (repoPath.value) {
    const { repo: _repo, ...rest } = route.query
    await router.push({ query: rest })
    await nextTick()
  }
  const p = page.value
  if (!p) return
  const here = doc === p.docId && route.query.view !== 'grid'
  if (here && item) {
    const id = 'ws-doc-' + item
    document.getElementById(id)?.scrollIntoView({ block: 'start' })
    history.replaceState(history.state, '', '#' + id)
  } else if (item) void p.openAt(doc, item)
  else if (doc !== p.docId || route.query.view === 'grid') void p.pick(doc)
}

function focusedTreeDoc(): string {
  const row = document.activeElement?.closest?.('#qto-file-tree [data-test=file-tree-row]')
  const key = row?.getAttribute('data-key') || ''
  return key.startsWith('d:') || key.startsWith('i:') ? key.split(':')[1] || '' : ''
}

function targetDoc(): { doc: string, fromTree: boolean } | null {
  const fromTree = focusedTreeDoc()
  if (fromTree) return { doc: fromTree, fromTree: true }
  if (repoPath.value || !page.value?.docId) return null
  return { doc: page.value.docId, fromTree: false }
}

async function copyShortcut(doc: string, kind: QtoCopyKind, fromTree: boolean) {
  const ok = await copyWorkspaceDoc({ doc, kind, docs: page.value?.docs ?? [], client, t }).catch(() => false)
  const key = ok ? (kind === 'copy_md' ? 'ws_doctree.doc_menu.md_copied' : 'ws_doctree.doc_menu.text_copied') : 'common.copy_failed'
  if (fromTree) treeView.value?.say(key)
  else page.value?.sayStatus(t(key))
}

function onKey(ev: KeyboardEvent) {
  if (inTextField(ev.target) || inTextField(document.activeElement)) return
  const overlayOpen = Boolean(document.querySelector(OVERLAY_OPEN)) || inTypingOrOverlay(ev.target)
  const act = qtoShortcutFor(ev, { enabled: keysOn.value, overlayOpen })
  if (!act) return
  const hit = targetDoc()
  if (!hit) return
  ev.preventDefault()
  void copyShortcut(hit.doc, act, hit.fromTree)
}
</script>

<style scoped>
.wsdocs-layout {
  flex: 1 1 auto;
  display: flex;
  min-width: 0;
  min-height: 0;
  height: 100%;
}
.wsdocs-layout__tree {
  position: relative;
  display: flex;
  flex: 0 0 260px;
  min-width: 0;
  min-height: 0;
  border-inline-end: 1px solid var(--color-border);
  /* the width comes from useDocsTreeWidth (inline flex-basis) */
  background: var(--color-bg);
}
/* the tree scrolls inside, so the triangle stays in the bottom corner */
.wsdocs-layout__scroll {
  flex: 1 1 auto;
  min-width: 0;
  min-height: 0;
  overflow-x: clip;
  overflow-y: auto;
}
/* SPL-7178: folded, the tree is spec 050's strip */
.wsdocs-layout__tree--shut { flex: 0 0 var(--pane-strip-w, 26px); }
.wsdocs-layout__page { flex: 1 1 auto; }
@media (max-width: 820px) {
  .wsdocs-layout__tree { display: none; }
}
</style>
