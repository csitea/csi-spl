/*
 * The Qto file tree's folders and their expansion (QtoFileTree, split out in
 * r14-03). Spec 120 (owner t1 3b8891e0): the tree's top level is the hub's
 * /nodes, in the hub's order (folders and documents mixed, SPL-7489); a
 * folder row expands into its own /nodes. The `/`
 * row (owner t1 f6bec016) holds the top level and starts open. `opened`
 * holds every expanded row key of the tree, folders and documents alike.
 * A hub without /nodes (an older hub, a mock without folders) keeps the
 * flat list: `nodesOff`.
 */
import { ref, watch } from 'vue'
import type { FileTreeRow } from '~/components/UiFileTree.vue'
import { useQtoFolder, type DocHead, type DocNode, type DocTreeClient } from '~/components/workspace-docs/-doctree-api'

/* row keys: / the root, f:<node> for a folder, d:<doc> for a document, i:<doc>:<item> for a section */
export const QTO_ROOT = '/'
export const folderKey = (id: string) => 'f:' + id
export const docKey = (doc: string) => 'd:' + doc
export const itemKey = (doc: string, item: string) => `i:${doc}:${item}`

export interface QtoTreeFoldersOpts {
  client: () => DocTreeClient
  docs: () => DocHead[]
  active: () => string
}

/** the tree's folder state: the expanded rows, the loaded listings, the current folder */
function folderState() {
  return {
    /* the root starts open */
    opened: ref<Set<string>>(new Set([QTO_ROOT])),
    /* each loaded folder's children ('' = the top level), and each folder's
       name and parent (the phone's path, the reveal) */
    nodesAt: ref<Record<string, DocNode[]>>({}),
    folderOf: ref<Record<string, { name: string, parent: string }>>({}),
    nodesOff: ref(false),
    folder: useQtoFolder(),
    /* the last row picked on the desktop was a folder: it is the marked row */
    folderPicked: ref(false),
  }
}
type FolderState = ReturnType<typeof folderState>

/** reading the folders: the listings, where a document sits, the open rows */
function folderNav(st: FolderState, opts: QtoTreeFoldersOpts) {
  const { opened, nodesAt, folderOf, nodesOff } = st
  function setOpen(key: string, on: boolean) {
    const s = new Set(opened.value)
    if (on) s.add(key)
    else s.delete(key)
    opened.value = s
  }

  async function loadNodes(parent: string) {
    try {
      const r = await opts.client().nodes(parent)
      const info = { ...folderOf.value }
      for (const n of r.nodes) if (n.kind === 'folder') info[n.id] = { name: n.name, parent }
      folderOf.value = info
      nodesAt.value = { ...nodesAt.value, [parent]: r.nodes }
      nodesOff.value = false
    } catch {
      if (!parent) nodesOff.value = true
    }
  }

  /** the folder a document's node sits in, '' = the top (or not loaded) */
  function folderOfDoc(doc: string): string {
    for (const [parent, list] of Object.entries(nodesAt.value)) if (list.some((n) => n.doc === doc)) return parent
    return ''
  }

  /** a document's node id, '' = none (an older hub's document, or not loaded) */
  function nodeOfDoc(doc: string): string {
    for (const list of Object.values(nodesAt.value)) for (const n of list) if (n.doc === doc && n.id) return n.id
    return ''
  }

  /** the folder's path from the top: Plans / 2026 */
  function folderPath(id: string): string {
    const names: string[] = []
    for (let f = folderOf.value[id]; f; f = folderOf.value[f.parent]) names.unshift(f.name)
    return names.join(' / ')
  }

  /** every folder up from a document's open, so it shows where it landed */
  function reveal(doc: string) {
    const s = new Set(opened.value).add(QTO_ROOT)
    for (let p = folderOfDoc(doc); p; p = folderOf.value[p]?.parent || '') s.add(folderKey(p))
    opened.value = s
  }

  return { setOpen, loadNodes, folderOfDoc, nodeOfDoc, folderPath, reveal }
}

const REVEAL_BATCH = 6
const REVEAL_LIMIT = 120

function hasLoadedDoc(nodesAt: Record<string, DocNode[]>, doc: string): boolean {
  return Object.values(nodesAt).some((list) => list.some((n) => n.doc === doc))
}

function unloadedFolders(nodesAt: Record<string, DocNode[]>, tried: Set<string>): string[] {
  const out: string[] = []
  for (const list of Object.values(nodesAt)) {
    for (const n of list) {
      if (n.kind === 'folder' && n.child_count > 0 && !tried.has(n.id)) out.push(n.id)
    }
  }
  return out
}

type CrawlState = {
  tried: Set<string>
  crawled: Record<string, DocNode[]>
  parentOf: Record<string, string>
  frontier: string[]
}

function stepCrawl(res: PromiseSettledResult<{ id: string, nodes: DocNode[] }>[], doc: string, cs: CrawlState): string {
  for (const r of res) {
    if (r.status !== 'fulfilled') continue
    const { id, nodes } = r.value
    cs.crawled[id] = nodes
    for (const n of nodes) {
      if (n.doc === doc) return id
      if (n.kind !== 'folder') continue
      cs.parentOf[n.id] = id
      if (n.child_count > 0 && !cs.tried.has(n.id)) cs.frontier.push(n.id)
    }
  }
  return ''
}

function commitAncestors(st: FolderState, foundAt: string, cs: CrawlState) {
  const nextNodes = { ...st.nodesAt.value }
  const nextInfo = { ...st.folderOf.value }
  for (let p = foundAt; p && p in cs.crawled; p = cs.parentOf[p] || '') {
    const list = cs.crawled[p]
    nextNodes[p] = list
    for (const n of list) if (n.kind === 'folder') nextInfo[n.id] = { name: n.name, parent: p }
  }
  st.folderOf.value = nextInfo
  st.nodesAt.value = nextNodes
}

type RevealOpts = {
  doc: string
  active: () => string
  docs: () => DocHead[]
  st: FolderState
  client: () => DocTreeClient
  loadNodes: (parent: string) => Promise<void>
  stale: () => boolean
}

async function findDocInFolders(opts: RevealOpts): Promise<boolean> {
  const { st, doc } = opts
  if (!st.nodesOff.value && !('' in st.nodesAt.value)) await opts.loadNodes('')
  if (opts.stale() || opts.active() !== doc || st.nodesOff.value) return false
  if (hasLoadedDoc(st.nodesAt.value, doc)) return true
  const docs = opts.docs()
  if (docs.length && !docs.some((d) => d.id === doc)) return false
  const cs: CrawlState = { tried: new Set<string>(Object.keys(st.nodesAt.value)), crawled: {}, parentOf: {}, frontier: [] }
  cs.frontier = unloadedFolders(st.nodesAt.value, cs.tried)
  let reads = 0
  while (cs.frontier.length && reads < REVEAL_LIMIT && !opts.stale() && opts.active() === doc) {
    const batch = cs.frontier.splice(0, REVEAL_BATCH).filter((id) => !cs.tried.has(id))
    if (!batch.length) continue
    for (const id of batch) cs.tried.add(id)
    reads += batch.length
    const res = await Promise.allSettled(batch.map((id) => opts.client().nodes(id).then((r) => ({ id, nodes: r.nodes }))))
    if (opts.stale() || opts.active() !== doc) return false
    const found = stepCrawl(res, doc, cs)
    if (!found) continue
    commitAncestors(st, found, cs)
    return true
  }
  return false
}

/** a folder's row and the `/` row */
function folderRows({ opened, nodesOff, folder, folderPicked }: FolderState) {
  function folderRow(n: DocNode, depth: number): FileTreeRow {
    const key = folderKey(n.id)
    return { key, depth, name: n.name, icon: 'folder', kind: 'folder', menu: true, drag: true, into: true, expandable: n.child_count > 0, open: n.child_count > 0 && opened.value.has(key), active: folderPicked.value && folder.value === n.id }
  }

  /** the `/` row: the top level's folder, open unless closed */
  function rootRow(): FileTreeRow {
    return { key: QTO_ROOT, depth: 0, name: '/', icon: 'folder', kind: 'root', menu: true, into: !nodesOff.value, expandable: true, open: opened.value.has(QTO_ROOT), active: folderPicked.value && !folder.value }
  }

  return { folderRow, rootRow }
}

/** changing the folders: a new one, the root picked, one gone */
function folderEdits(st: FolderState, nav: ReturnType<typeof folderNav>, opts: QtoTreeFoldersOpts) {
  const { folderOf, folder, folderPicked } = st
  const { setOpen, loadNodes } = nav
  /** New folder (a folder's or the root's menu): a folder in the current one, then its listing read again */
  async function makeFolder(name: string) {
    const parent = folder.value
    await opts.client().createFolder(parent, name)
    await loadNodes(parent)
    const up = folderOf.value[parent]
    if (up) await loadNodes(up.parent)
    setOpen(parent ? folderKey(parent) : QTO_ROOT, true)
  }

  /** the `/` row: the top level becomes the current folder, and it opens */
  function pickRoot() {
    folder.value = ''
    folderPicked.value = true
    setOpen(QTO_ROOT, true)
  }

  /** a folder went: its listing read again, the current folder moved up out of it */
  async function folderGone(node: string) {
    const parent = folderOf.value[node]?.parent ?? ''
    for (let f: string = folder.value; f; f = folderOf.value[f]?.parent || '') {
      if (f === node) {
        folder.value = parent
        folderPicked.value = false
        break
      }
    }
    setOpen(folderKey(node), false)
    await loadNodes(parent)
  }

  return { makeFolder, pickRoot, folderGone }
}

export function useQtoTreeFolders(opts: QtoTreeFoldersOpts) {
  const st = folderState()
  const nav = folderNav(st, opts)
  let revealSeq = 0
  let refreshWait: Promise<void> | null = null
  let lastMiss = ''

  async function refreshLoaded() {
    const p = Promise.all([...new Set(['', ...Object.keys(st.nodesAt.value)])].map(nav.loadNodes)).then(() => {})
    refreshWait = p
    await p
    if (refreshWait === p) refreshWait = null
  }

  async function revealDoc(doc: string) {
    const mine = ++revealSeq
    if (refreshWait) await refreshWait
    if (mine !== revealSeq || opts.active() !== doc) return
    if (hasLoadedDoc(st.nodesAt.value, doc)) {
      nav.reveal(doc)
      return
    }
    const missKey = doc + ':' + opts.docs().map((d) => d.id).sort().join('|')
    if (missKey === lastMiss) return
    const found = await findDocInFolders({
      doc, active: opts.active, docs: opts.docs, st, client: opts.client, loadNodes: nav.loadNodes, stale: () => mine !== revealSeq,
    })
    if (mine !== revealSeq || opts.active() !== doc) return
    if (found) nav.reveal(doc)
    else if (!st.nodesOff.value && '' in st.nodesAt.value) lastMiss = missKey
  }

  /* the list changed (a create, a rename, a delete): the loaded folders read again */
  watch(() => opts.docs().map((d) => d.id + d.title).join('|'), async () => {
    await refreshLoaded()
    if (opts.active()) await revealDoc(opts.active())
  }, { immediate: true })

  /* the active document changed (in-app navigation): load and expand its folders */
  watch(() => opts.active(), (doc) => {
    if (doc) void revealDoc(doc)
  })

  return { ...st, ...nav, ...folderRows(st), ...folderEdits(st, nav, opts) }
}

export type QtoTreeFolders = ReturnType<typeof useQtoTreeFolders>
