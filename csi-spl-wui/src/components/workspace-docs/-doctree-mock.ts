/* The mock tenant's doctree (spec 113 T006): /v1/workspace/doctree answered
   in memory, the same routes, wire shapes and four outcomes as the hub
   (csi-spl-api internal/hub/wsdoc_tree.go): committed (200 + the doc rev it
   produced), 412 stale_rev, 404 not_found, 422 refused. CI's e2e runs on the
   mock bundle, so this is what the doc and grid views are driven against.
   A write is kept in the tab's sessionStorage (SPL-1873: a re-order survives
   a reload, as on the hub); a new tab starts from the seed again.
   The `-` prefix keeps Nuxt from registering this file as a component. */
import { normalizeTopicTag } from '~/utils/topic-tags'
import { readDataUrl } from '~/utils/file-preview'
import { authorOutline, outlineOf, siblingNumbers } from './-doc-outline'
import { DOC_MEDIA_DENY, DOC_MEDIA_MAX, DOC_MEDIA_TYPES, docMediaExt } from './-doc-media'

export type MockReply = { status: number, body: unknown }

type Item = { id: string, parent: string, ord: number, title: string, body: string, attrs: Record<string, unknown>, rev: number }
/* locked (SPL-9823): locked to the mock's one reader, the hub's restricted_to_human */
type Doc = { id: string, title: string, description: string, rev: number, root: string, items: Map<string, Item>, updated: string, tags?: string[], locked?: boolean, tr?: { source: string, lang: string, state: string } }
type Wire = { id: string, parent: string, ord: number, outline: string, depth: number, title: string, body: string, attrs: Record<string, unknown>, rev: number }
type Body = Record<string, unknown>

const docs = new Map<string, Doc>()
let seq = 0

/* the Qto tree's folders (spec 120 section 7, the hub's workspace_doc_nodes.go):
   a folder's parent and each document's folder, '' = the workspace's root */
type Folder = { id: string, parent: string, name: string }
const folders = new Map<string, Folder>()
const docIn = new Map<string, string>()
const DOC_NODE = 'dn-'
/* each node's place among its siblings (the hub's lft order): made last, moved by nodes/{node}/move */
const place = new Map<string, number>()
let placeSeq = 0
const placeOf = (node: string) => place.get(node) ?? 0

/* the first 8 hex differ per id, as the hub's random uuids do: a spec 138
   section anchor resolves by them (an odd multiplier is a bijection mod 2^32) */
function uuid(): string {
  seq++
  return `${(Math.imul(seq, 0x9e3779b1) >>> 0).toString(16).padStart(8, '0')}-0000-4000-8000-${seq.toString(16).padStart(12, '0')}`
}

function fail(status: number, code: string, message: string): MockReply {
  return { status, body: { error: code, message } }
}

const STALE = (): MockReply => fail(412, 'stale_rev', 'the document changed since you read it: reload')
const GONE = (): MockReply => fail(404, 'not_found', 'no such document or item')

function kids(d: Doc, parent: string): Item[] {
  return [...d.items.values()].filter((it) => it.parent === parent).sort((a, b) => a.ord - b.ord)
}

/** the item's ord path (the hub's children route `path`), or its number path when `num` (spec 137 T012a) */
function pathOf(d: Doc, it: Item, num = false): number[] {
  const path: number[] = []
  let cur: Item | undefined = it
  while (cur && cur.parent) {
    path.unshift(num ? siblingNumbers(kids(d, cur.parent)).get(cur.id) ?? 0 : cur.ord)
    cur = d.items.get(cur.parent)
  }
  return path
}

/** item with its outline (1 / 1.1 / 1.1.1, '' when unnumbered, the author's attrs.outline_author when set) and depth, as the hub's docTreeItem */
function wire(d: Doc, it: Item): Wire {
  const path = pathOf(d, it, true)
  return { id: it.id, parent: it.parent, ord: it.ord, outline: authorOutline(outlineOf(path), it.attrs), depth: path.length, title: it.title, body: it.body, attrs: it.attrs, rev: it.rev }
}

/** item and everything under it, in document order */
function subtree(d: Doc, id: string): Item[] {
  const it = d.items.get(id)
  if (!it) return []
  const out = [it]
  for (const k of kids(d, id)) out.push(...subtree(d, k.id))
  return out
}

/* SPL-8920, the hub's prompt docs guard (wsdoc_prompt_guard.go): a document under
   /prompts/sys reads read_only on its head and refuses a write, 403
   prompt_docs_admin_only, to a reader who is no admin. The mock's reader is an
   admin unless a test sets sessionStorage[MOCK_NOT_ADMIN] = '1' */
export const MOCK_NOT_ADMIN = 'wsdoc-mock-not-admin'
const mockNotAdmin = () => flagged(MOCK_NOT_ADMIN, '1')
function flagged(key: string, value: string): boolean {
  try {
    return sessionStorage.getItem(key) === value
  } catch {
    return false
  }
}
function folderPath(id: string): string[] {
  const out: string[] = []
  for (let f = folders.get(id); f; f = folders.get(f.parent)) out.unshift(f.name.toLowerCase())
  return out
}
function promptReadOnly(doc: string): boolean {
  if (!docs.has(doc) || !mockNotAdmin()) return false
  const p = folderPath(docIn.get(doc) ?? '')
  return p[0] === 'prompts' && p[1] === 'sys'
}

/* a document in several languages (spec 202, hub/wsdoc_translation.go): a translation is a
   document of its own (tr), in no list, its items naming the source's in attrs.translation_of.
   Every language is on unless a test sets sessionStorage['wsdoc-mock-locale-off'] = its code;
   the sources are in English unless it sets 'wsdoc-mock-source-lang' */
const SOURCE_LANGS = ['et', 'he']
const sourceLang = () => SOURCE_LANGS.find((c) => flagged('wsdoc-mock-source-lang', c)) ?? 'en'
const sources = () => [...docs.values()].filter((d) => !d.tr)
/** the translation of source in lang the reader sees: a draft shows to its editors only */
const inLang = (source: string, lang: string) => [...docs.values()].find((d) => d.tr?.source === source && d.tr.lang === lang && (d.tr.state === 'published' || !mockNotAdmin()))

/** POST {doc}/translations: a draft, the source's structure with empty text */
function translate(d: Doc, lang: string): MockReply {
  const x = create('')
  x.tr = { source: d.id, lang, state: 'draft' }
  const ids = new Map([...d.items.keys()].map((id) => [id, id === d.root ? x.root : uuid()]))
  for (const it of d.items.values()) {
    const id = ids.get(it.id) ?? ''
    x.items.set(id, { ...it, id, parent: ids.get(it.parent) ?? '', title: '', body: '', attrs: { ...it.attrs, translation_of: it.id }, rev: 1 })
  }
  return { status: 201, body: { doc_id: x.id, lang, state: 'draft' } }
}

/** the head's translations: all of them to an editor, the published ones in a turned-on language to a reader */
const translationsSeen = (source: string) => [...docs.values()].flatMap((d) => {
  if (d.tr?.source !== source) return []
  const on = !flagged('wsdoc-mock-locale-off', d.tr.lang)
  return mockNotAdmin() && !(on && d.tr.state === 'published') ? [] : [{ lang: d.tr.lang, state: d.tr.state, made_by: 'gct', confirmed: false, stale: false, on }]
})

/** a head in ?locale=: the translation's, else the source's with fallback */
function headIn(d: Doc, lang: string): MockReply {
  if (lang && flagged('wsdoc-mock-locale-off', lang)) return fail(400, 'locale_not_on', 'this workspace has not turned that document language on')
  const source = d.tr?.source ?? d.id
  const x = (lang && (inLang(source, lang) ?? docs.get(source))) || d
  const is = x.tr?.lang ?? sourceLang()
  return { status: 200, body: { ...head(x), ...(promptReadOnly(source) ? { read_only: true } : {}), source_doc_id: source, lang: is, fallback: Boolean(lang) && lang !== is, translations: translationsSeen(source) } }
}

function head(d: Doc) {
  const root = d.items.get(d.root)
  return { id: d.id, title: d.title, description: d.description, rev: d.rev, items: d.items.size - 1, root: d.root, topic_id: String(root?.attrs.topic_id ?? ''), updated_at: d.updated, restricted_to_human: d.locked ? MOCK_HUMAN : '' }
}

/* the mock's reader: the hub names the lock's human; the mock tenant's admin is HUM-1 (tenant-users-mock) */
const MOCK_HUMAN = 'HUM-1'

/** PUT {doc}/lock (wsdoc_lock.go): lock to the reader or lift it under the doc rev */
function lockDoc(d: Doc, b: Body): MockReply {
  if (typeof b.restricted !== 'boolean') return fail(400, 'bad_request', 'restricted is true (lock to you) or false (lift)')
  if (stale(d, num(b.rev))) return STALE()
  d.locked = b.restricted
  return { status: 200, body: { doc: d.id, rev: bump(d), restricted_to_human: d.locked ? MOCK_HUMAN : '' } }
}

/* the hub's list is its LIST_MAX most recently changed documents (docTreeListMax,
   wsdoc_tree.go); an older one is only in the tree and its own head (SPL-7215).
   The mock keeps its own order, it only drops the oldest past the cap */
const LIST_MAX = 200
function listed(): Doc[] {
  const all = sources()
  if (all.length <= LIST_MAX) return all
  const keep = new Set([...all].sort((a, b) => b.updated.localeCompare(a.updated)).slice(0, LIST_MAX))
  return all.filter((d) => keep.has(d))
}

function bump(d: Doc): number {
  d.rev++
  d.updated = new Date().toISOString()
  return d.rev
}

/** close the gaps: 1..n under parent */
function renumber(d: Doc, parent: string) {
  kids(d, parent).forEach((k, i) => { k.ord = i + 1 })
}

function create(title: string, description = ''): Doc {
  const d: Doc = { id: uuid(), title, description, rev: 1, root: uuid(), items: new Map(), updated: new Date().toISOString() }
  d.items.set(d.root, { id: d.root, parent: '', ord: 1, title: '', body: '', attrs: {}, rev: 1 })
  docs.set(d.id, d)
  place.set(DOC_NODE + d.id, ++placeSeq)
  return d
}

/** a slot under parent at ord (0 or past the end = last), siblings shifted */
function slot(d: Doc, parent: string, ord: number): number {
  const sib = kids(d, parent)
  const at = ord < 1 || ord > sib.length + 1 ? sib.length + 1 : ord
  for (const s of sib) if (s.ord >= at) s.ord++
  return at
}

function insert(d: Doc, parent: string, ord: number, title: string, body = ''): Item {
  const it: Item = { id: uuid(), parent, ord: slot(d, parent, ord), title, body, attrs: {}, rev: 1 }
  d.items.set(it.id, it)
  return it
}

/* the tab's copy of the state: every write saves it, the first call of a load reads it back */
const SAVE_KEY = 'spool.mock.doctree'

function save() {
  try {
    globalThis.sessionStorage?.setItem(SAVE_KEY, JSON.stringify({
      seq, placeSeq, folders: [...folders.values()], docIn: [...docIn], place: [...place],
      docs: [...docs.values()].map((d) => ({ ...d, items: [...d.items.values()] })),
    }))
  } catch { /* storage full or off: the state lasts this load */ }
}

function restore(): boolean {
  try {
    const s = JSON.parse(globalThis.sessionStorage?.getItem(SAVE_KEY) || 'null')
    if (!s) return false
    for (const d of s.docs as (Omit<Doc, 'items'> & { items: Item[] })[]) docs.set(d.id, { ...d, items: new Map(d.items.map((it) => [it.id, it])) })
    for (const f of s.folders as Folder[]) folders.set(f.id, f)
    for (const [k, v] of s.docIn as [string, string][]) docIn.set(k, v)
    for (const [k, v] of s.place as [string, number][]) place.set(k, v)
    seq = s.seq
    placeSeq = s.placeSeq
    return true
  } catch {
    return false
  }
}

let restored = false
function seed() {
  if (docs.size) return
  if (!restored) {
    restored = true
    if (restore() && docs.size) return
  }
  const d = create('Handbook')
  const a = insert(d, d.root, 0, 'Introduction', 'Why this document exists: one place for how the team works, read top to bottom or by section.')
  const sc = insert(d, a.id, 0, 'Scope', 'What the handbook covers and what it leaves to other documents.')
  insert(d, sc.id, 0, 'In scope', 'Day-to-day operations, releases and the on-call rota.')
  insert(d, sc.id, 0, 'Out of scope', 'Contracts, pricing and anything a customer signs.')
  insert(d, a.id, 0, 'Audience', 'Everyone in the workspace; new members start here.')
  const b = insert(d, d.root, 0, 'Operations', 'How a change goes from a commit to production.')
  const dep = insert(d, b.id, 0, 'Deploy', 'Every deploy is one command, first to dev and then to prd.')
  dep.attrs = { src: 'ENV=dev ./run -a do_deploy\nENV=prd ./run -a do_deploy' }
  insert(d, d.root, 0, 'Glossary', 'The words this handbook uses, in one list.')
}

/** the structural precondition: 0 = none, else the doc rev the caller read */
const stale = (d: Doc, rev: number) => rev !== 0 && rev !== d.rev
const str = (v: unknown) => (typeof v === 'string' ? v : '')
const num = (v: unknown) => (typeof v === 'number' && Number.isFinite(v) ? v : 0)

function add(d: Doc, b: Body): MockReply {
  if (stale(d, num(b.rev))) return STALE()
  const anchor = d.items.get(str(b.anchor) || d.root)
  if (!anchor) return GONE()
  const where = str(b.where)
  let it: Item
  if (where === 'child') it = insert(d, anchor.id, num(b.ord), str(b.title), str(b.body))
  else if (where === 'sibling') {
    if (!anchor.parent) return fail(422, 'refused', 'refused: the root has no siblings')
    it = insert(d, anchor.parent, anchor.ord + 1, str(b.title), str(b.body))
  } else if (where === 'parent') {
    if (!anchor.parent) return fail(422, 'refused', 'refused: the root has no parent')
    /* in the anchor's place; the anchor becomes its only child */
    it = { id: uuid(), parent: anchor.parent, ord: anchor.ord, title: str(b.title), body: str(b.body), attrs: {}, rev: 1 }
    anchor.parent = it.id
    anchor.ord = 1
    d.items.set(it.id, it)
  } else return fail(422, 'refused', 'refused: where is sibling, parent or child')
  return { status: 200, body: { rev: bump(d), item: it.id } }
}

function move(d: Doc, id: string, b: Body): MockReply {
  if (stale(d, num(b.rev))) return STALE()
  const it = d.items.get(id)
  const parent = d.items.get(str(b.parent) || d.root)
  if (!it || !parent) return GONE()
  if (!it.parent) return fail(422, 'refused', 'refused: the root does not move')
  if (subtree(d, id).some((x) => x.id === parent.id)) return fail(422, 'refused', 'refused: a move into its own subtree')
  const from = it.parent
  it.parent = ''
  it.ord = 0
  renumber(d, from)
  it.ord = slot(d, parent.id, num(b.ord))
  it.parent = parent.id
  return { status: 200, body: { rev: bump(d), item: id } }
}

function remove(d: Doc, id: string, rev: number): MockReply {
  if (stale(d, rev)) return STALE()
  const it = d.items.get(id)
  if (!it) return GONE()
  if (!it.parent) return fail(422, 'refused', 'refused: the root is not deleted')
  for (const x of subtree(d, id)) d.items.delete(x.id)
  renumber(d, it.parent)
  return { status: 200, body: { rev: bump(d), item: id } }
}

/** a text edit: the item rev is the precondition, the doc rev does not move */
function edit(d: Doc, id: string, b: Body): MockReply {
  const it = d.items.get(id)
  if (!it) return GONE()
  if (num(b.rev) !== it.rev) return STALE()
  const field = str(b.field)
  const value = str(b.value)
  if (field === 'title') it.title = value
  else if (field === 'body') it.body = value
  else if (field === 'attrs') {
    const attrs = parseAttrs(value)
    if (!attrs) return fail(422, 'refused', 'refused: attrs is not a JSON object the hub takes')
    it.attrs = attrs
  } else return fail(422, 'refused', `refused: field "${field}" is not editable`)
  it.rev++
  return { status: 200, body: { item_rev: it.rev } }
}

/** the hub's attrs gate (store.docAttrsCheck): an object, kind code | image,
    string keys, img_http_path an https URL or a hub image path */
function parseAttrs(value: string): Record<string, unknown> | null {
  let m: unknown
  try { m = JSON.parse(value) } catch { return null }
  if (!m || typeof m !== 'object' || Array.isArray(m)) return null
  const a = m as Record<string, unknown>
  if ('kind' in a && a.kind !== 'code' && a.kind !== 'image') return null
  for (const k of ['kind', 'src', 'lang', 'img_name', 'img_http_path']) if (k in a && typeof a[k] !== 'string') return null
  const p = str(a.img_http_path)
  if (p && !p.startsWith('https://') && !p.startsWith('/v1/workspace/doctree/')) return null
  return a
}

/** rename: the doc rev is the precondition; '' or blanks give the default */
function rename(d: Doc, b: Body): MockReply {
  if (stale(d, num(b.rev))) return STALE()
  const title = str(b.title).trim() || UNTITLED
  if (title.length > 500) return fail(400, 'bad_request', 'title is at most 500 characters')
  d.title = title
  return { status: 200, body: { rev: bump(d), title } }
}

/** the whole document: its items go with it, as the hub's FK cascade does */
function removeDoc(d: Doc, rev: number): MockReply {
  if (stale(d, rev)) return STALE()
  docs.delete(d.id)
  docIn.delete(d.id)
  return { status: 200, body: { rev: d.rev, doc: d.id, deleted: true } }
}

const UNTITLED = 'Untitled document'

/** a parent the hub refuses: 404 unknown, 400 a document's node; null = a folder or the root */
function folderRefused(parent: string): MockReply | null {
  if (!parent || folders.has(parent)) return null
  if (parent.startsWith(DOC_NODE) && docs.has(parent.slice(DOC_NODE.length))) return fail(400, 'parent_is_document', 'the parent is a document, not a folder')
  return fail(404, 'not_found', 'no such document or item')
}

/** one folder's children: the folders, then the documents, each in the folder's order */
function nodes(parent: string): MockReply {
  const bad = folderRefused(parent)
  if (bad) return bad
  const count = (id: string) => [...folders.values()].filter((f) => f.parent === id).length + [...docIn.values()].filter((p) => p === id).length
  const fs = [...folders.values()].filter((f) => f.parent === parent).sort((a, b) => placeOf(a.id) - placeOf(b.id))
    .map((f) => ({ id: f.id, kind: 'folder', name: f.name, title: '', description: '', doc: '', child_count: count(f.id), restricted: false }))
  const ds = sources().filter((d) => (docIn.get(d.id) || '') === parent).sort((a, b) => placeOf(DOC_NODE + a.id) - placeOf(DOC_NODE + b.id))
    .map((d) => ({ id: DOC_NODE + d.id, kind: 'doc', name: '', title: d.title, description: d.description, doc: d.id, child_count: 0, restricted: Boolean(d.locked) }))
  return { status: 200, body: { parent, nodes: [...fs, ...ds] } }
}

/** a node's folder ('' = the top), undefined = no such node */
function parentOfNode(node: string): string | undefined {
  if (folders.has(node)) return folders.get(node)?.parent
  if (node.startsWith(DOC_NODE) && docs.has(node.slice(DOC_NODE.length))) return docIn.get(node.slice(DOC_NODE.length)) || ''
  return undefined
}

/** nodes/{node}/move (the hub's DocNodeMoveAt): under parent, last or before / after one of its children */
function moveNode(node: string, b: Body): MockReply {
  const parent = str(b.parent)
  const before = str(b.before)
  const after = str(b.after)
  if (before && after) return fail(400, 'bad_request', 'before or after, not both')
  if (parentOfNode(node) === undefined) return GONE()
  const bad = folderRefused(parent)
  if (bad) return bad
  for (let p = parent; p; p = folders.get(p)?.parent || '') if (p === node) return fail(409, 'move_into_own_subtree', 'conflict: move_into_own_subtree')
  const sib = before || after
  if (sib && parentOfNode(sib) !== parent) return fail(409, 'not_a_sibling', 'conflict: not_a_sibling')
  const f = folders.get(node)
  if (f && f.parent !== parent && [...folders.values()].some((x) => x.parent === parent && x.name.toLowerCase() === f.name.toLowerCase())) return fail(409, 'name_taken', 'conflict: name_taken')
  if (f) f.parent = parent
  else docIn.set(node.slice(DOC_NODE.length), parent)
  const order = [...place.keys()].filter((k) => k !== node && parentOfNode(k) === parent).sort((x, y) => placeOf(x) - placeOf(y))
  const at = sib ? order.indexOf(sib) + (after ? 1 : 0) : order.length
  order.splice(at, 0, node)
  order.forEach((k, i) => place.set(k, i + 1))
  return { status: 200, body: { id: node, parent, ...(sib ? { before, after } : {}) } }
}

/** a folder as parent's last child: 409 name_taken for a sibling of the same name */
function makeFolder(b: Body): MockReply {
  const parent = str(b.parent)
  const name = str(b.name).trim()
  if (!name || name.length > 255) return fail(400, 'bad_request', 'a folder name is 1 to 255 characters')
  const bad = folderRefused(parent)
  if (bad) return bad
  if ([...folders.values()].some((f) => f.parent === parent && f.name.toLowerCase() === name.toLowerCase())) return fail(409, 'name_taken', 'conflict: name_taken')
  const f: Folder = { id: uuid(), parent, name }
  folders.set(f.id, f)
  place.set(f.id, ++placeSeq)
  return { status: 201, body: { id: f.id, kind: 'folder', name, parent } }
}

/** a folder's rename: 409 name_taken for a sibling of the same name */
function renameFolder(id: string, b: Body): MockReply {
  const f = folders.get(id)
  if (!f) return GONE()
  const name = str(b.name).trim()
  if (!name || name.length > 255) return fail(400, 'bad_request', 'a folder name is 1 to 255 characters')
  if ([...folders.values()].some((x) => x !== f && x.parent === f.parent && x.name.toLowerCase() === name.toLowerCase())) return fail(409, 'name_taken', 'conflict: name_taken')
  f.name = name
  return { status: 200, body: { id, name } }
}

/** a folder's delete: 409 folder_not_empty {folders, documents} unless recursive, which takes its subtree */
function removeFolder(id: string, recursive: boolean): MockReply {
  if (!folders.has(id)) return GONE()
  const under = new Set([id])
  for (let grew = true; grew;) {
    grew = false
    for (const f of folders.values()) if (under.has(f.parent) && !under.has(f.id)) { under.add(f.id); grew = true }
  }
  const held = [...docIn.entries()].filter(([, p]) => under.has(p)).map(([d]) => d)
  if (!recursive && (under.size > 1 || held.length)) return { status: 409, body: { error: 'folder_not_empty', detail: 'the folder is not empty: delete it with recursive=1', folders: under.size - 1, documents: held.length } }
  for (const d of held) {
    docs.delete(d)
    docIn.delete(d)
  }
  for (const f of under) folders.delete(f)
  return { status: 200, body: { id, deleted: true, folders: under.size, documents: held.length } }
}

/* the uploaded images: hub path -> the bytes (read as a data: URL, as the hub client does) */
const images = new Map<string, Blob>()
const IMAGE_EXT: Record<string, string> = { 'image/png': 'png', 'image/jpeg': 'jpg', 'image/gif': 'gif', 'image/webp': 'webp' }

/** test hook and the upload's mock twin: the hub's types and 5 MiB cap; the
    name is a stand-in for the hub's sha256 (unique per upload here) */
export function mockDocTreeImage(doc: string, file: Blob): MockReply {
  seed()
  if (!docs.has(doc)) return GONE()
  const ext = IMAGE_EXT[file.type]
  if (!ext) return fail(415, 'bad_image', 'an image is png, jpeg, gif or webp')
  if (file.size > 5 << 20) return fail(413, 'too_large', 'an image is at most 5242880 bytes')
  if (!file.size) return fail(400, 'bad_body', 'the image bytes did not arrive')
  const name = uuid().replace(/-/g, '').padEnd(64, '0') + '.' + ext
  const path = `/v1/workspace/doctree/${doc}/images/${name}`
  images.set(path, file)
  return { status: 200, body: { name, bytes: file.size, img_http_path: path } }
}

/** the media route's mock twin (spec 190 C2/C3, the hub's own checks, not the editor's): the sent type's
    kind and cap, any other type kind 'file' with the deny list by its name. Every upload that reaches it is
    logged on globalThis.__wsDocMediaPuts (test hook): the e2e reads what the editor let through. */
export function mockDocTreeMedia(doc: string, file: File, type: string): MockReply {
  seed()
  const g = globalThis as unknown as { __wsDocMediaPuts?: { name: string, type: string, bytes: number }[] }
  ;(g.__wsDocMediaPuts ??= []).push({ name: file.name, type, bytes: file.size })
  if (!docs.has(doc)) return GONE()
  const media = DOC_MEDIA_TYPES[type]
  const ext = media?.ext ?? docMediaExt(file.name)
  if (!media && DOC_MEDIA_DENY.includes(ext)) return fail(415, 'denied_type', 'this file type is not allowed in a document: .' + ext)
  if (file.size > (media?.max ?? DOC_MEDIA_MAX)) return fail(413, 'too_large', 'this type is at most ' + (media?.max ?? DOC_MEDIA_MAX) + ' bytes')
  if (!file.size) return fail(400, 'bad_body', 'the file bytes did not arrive')
  const name = uuid().replace(/-/g, '').padEnd(64, '0') + '.' + (media || (/^[a-z0-9]{1,16}$/.test(ext) && ![...Object.values(DOC_MEDIA_TYPES).map((m) => m.ext), 'jpeg'].includes(ext)) ? ext : 'bin')
  mediaFiles.set(`${doc}/${name}`, { file })
  return { status: 201, body: { name, bytes: file.size, kind: media?.kind ?? 'file', http_path: `/v1/workspace/doctree/${doc}/media/${name}` } }
}

/* the uploaded media: <doc>/<name> -> the bytes, and the blob: URL that stands in for a signed one (made once) */
const mediaFiles = new Map<string, { file: Blob, url?: string }>()

/** The issue route's mock twin (spec 190 C5, row W2): {url, expires_at} for a file of this doc, 404 not_found for
    anything else. A test answers it itself through globalThis.__wsDocMediaSign(doc, name) (test hook: the e2e's Dir
    signer); else the URL is a blob: URL of the uploaded bytes, "valid" 300 s. */
export async function mockDocTreeMediaUrl(doc: string, name: string): Promise<MockReply> {
  seed()
  const g = globalThis as unknown as { __wsDocMediaSign?: (doc: string, name: string) => Promise<MockReply> | MockReply }
  if (g.__wsDocMediaSign) return g.__wsDocMediaSign(doc, name)
  const m = docs.has(doc) ? mediaFiles.get(`${doc}/${name}`) : undefined
  if (!m) return GONE()
  m.url ??= URL.createObjectURL(m.file)
  return { status: 200, body: { url: m.url, expires_at: new Date(Date.now() + 300_000).toISOString() } }
}

/** an uploaded image as a data: URL ('' = none). A picture the mock never stored (an imported page's
    <page>.assets/ file) a test may answer itself through globalThis.__wsDocImageUrl(path) (test hook, SPL-7594). */
export function mockDocTreeImageUrl(path: string): Promise<string> {
  const b = images.get(path)
  if (b) return readDataUrl(b)
  const g = globalThis as unknown as { __wsDocImageUrl?: (path: string) => string }
  return Promise.resolve(g.__wsDocImageUrl?.(path) ?? '')
}

const SORTS: Record<string, (a: Wire, b: Wire) => number> = {
  title: (a, b) => a.title.toLowerCase().localeCompare(b.title.toLowerCase()),
  body: (a, b) => a.body.toLowerCase().localeCompare(b.body.toLowerCase()),
  rev: (a, b) => a.rev - b.rev,
  depth: (a, b) => a.depth - b.depth,
}

/** the hub's column filter text: lower case, no space around a colon (status:open finds "status: open") */
const fold = (s: string) => s.toLowerCase().replace(/ *: */g, ':')
const META_SPACES = /\s+/g
const attrText = (v: unknown) => (v === null || v === undefined ? '' : typeof v === 'string' ? v : JSON.stringify(v))
/** the item's own attrs value under key ('' = none): never one Object.prototype lends (toString) */
const attrOf = (r: Wire, k: string) => (Object.hasOwn(r.attrs, k) ? attrText(r.attrs[k]) : '')
/** the hub's rune count, not UTF-16 units */
const runes = (s: string) => [...s].length
function metaText(r: Wire): string {
  return Object.keys(r.attrs).sort()
    .map((k) => [k, attrText(r.attrs[k]).replace(META_SPACES, ' ').trim()] as const)
    .filter(([, v]) => v !== '')
    .map(([k, v]) => `${k}: ${v}`)
    .join('\n')
}
const COL_TEXT: Record<string, (r: Wire) => string> = {
  outline: (r) => r.outline, level: (r) => String(r.depth), title: (r) => r.title, body: (r) => r.body, meta: metaText,
}

/** the hub's f.<col> filters: each a case-insensitive contains, all must hold; null = a 400 */
function colFilter(rows: Wire[], q: URLSearchParams): Wire[] | null {
  for (const k of new Set(q.keys())) {
    if (!k.startsWith('f.')) continue
    const text = Object.hasOwn(COL_TEXT, k.slice(2)) ? COL_TEXT[k.slice(2)] : undefined
    const vals = q.getAll(k)
    if (!text || vals.length !== 1 || runes(vals[0]) > 200) return null
    const needle = fold(vals[0].trim())
    if (needle) rows = rows.filter((r) => fold(text(r)).includes(needle))
  }
  return rows
}

const KEY_RX = /^[A-Za-z0-9_.-]{1,64}$/
/* the hub's docTreeLevelRx (a depth: no sign, point or leading zero) and docTreeDigitsRx */
const LEVEL_RX = /^[1-9][0-9]*$/
const DIGITS_RX = /^[0-9]+$/
const FACET_VALUES_MAX = 200
const pickOf = (r: Wire, k: string) => (k === 'level' ? String(r.depth) : attrOf(r, k.slice(2)).trim().toLowerCase())

/** the hub's level= and a.<key>= pickers: an equal value, any case; null = a 400 */
function pick(rows: Wire[], q: URLSearchParams): Wire[] | null {
  for (const k of new Set(q.keys())) {
    if (k !== 'level' && !k.startsWith('a.')) continue
    const vals = q.getAll(k)
    if (vals.length !== 1 || runes(vals[0]) > 200 || (k !== 'level' && !KEY_RX.test(k.slice(2)))) return null
    const want = vals[0].trim().toLowerCase()
    if (k === 'level' && want && !LEVEL_RX.test(want)) return null
    if (want) rows = rows.filter((r) => pickOf(r, k) === want)
  }
  return rows
}

const byText = (a: string, b: string) => (a < b ? -1 : a > b ? 1 : 0)
/** the hub's docTreeFacetOrder, a total order: numbers first, by value then text ("01" before "1"); then text without case, then as is */
export function facetOrder(a: string, b: string): number {
  const da = DIGITS_RX.test(a)
  const db = DIGITS_RX.test(b)
  if (da !== db) return da ? -1 : 1
  if (da) {
    const ta = a.replace(/^0+/, '')
    const tb = b.replace(/^0+/, '')
    const c = ta.length - tb.length || byText(ta, tb)
    if (c) return Math.sign(c)
  } else {
    const c = byText(a.toLowerCase(), b.toLowerCase())
    if (c) return c
  }
  return byText(a, b)
}

/** the hub's facets=: per key, the first 200 distinct values in document order (one per case-folded value), sorted by facetOrder */
function facets(rows: Wire[], keys: string[]): Record<string, string[]> {
  const out: Record<string, string[]> = {}
  for (const k of keys) {
    const seen = new Map<string, string>()
    for (const r of rows) {
      const v = k === 'level' ? String(r.depth) : attrOf(r, k).trim()
      if (v && !seen.has(v.toLowerCase()) && seen.size < FACET_VALUES_MAX) seen.set(v.toLowerCase(), v)
    }
    out[k] = [...seen.values()].sort(facetOrder)
  }
  return out
}

function grid(d: Doc, q: URLSearchParams): MockReply {
  const sort = q.get('sort') || 'outline'
  const cmp = SORTS[sort]
  if (sort !== 'outline' && !cmp) return fail(400, 'bad_query', 'sort is outline, title, body, rev, depth or attr:<key>')
  const needle = (q.get('q') || '').trim().toLowerCase()
  let rows = subtree(d, d.root).slice(1).map((it) => wire(d, it))
  const raw = (q.get('facets') || '').trim()
  const keys = raw ? raw.split(',').map((k) => k.trim()) : []
  if (keys.length > 10 || keys.some((k) => !KEY_RX.test(k))) return fail(400, 'bad_query', 'facets at most 10 keys')
  const present = facets(rows, keys)
  if (needle) rows = rows.filter((r) => r.title.toLowerCase().includes(needle) || r.body.toLowerCase().includes(needle) || r.outline.startsWith(needle))
  const cut = colFilter(rows, q)
  const picked = cut && pick(cut, q)
  if (!picked) return fail(400, 'bad_query', 'f.<col>, level=<n> and a.<key> are each one value of at most 200 characters')
  rows = picked
  const desc = q.get('desc') === '1'
  if (cmp) rows = rows.map((r, i) => ({ r, i })).sort((a, b) => (desc ? cmp(b.r, a.r) : cmp(a.r, b.r)) || a.i - b.i).map((x) => x.r)
  else if (desc) rows.reverse()
  return { status: 200, body: { doc: d.id, rev: d.rev, total: rows.length, items: rows, ...(keys.length ? { facets: present } : {}) } }
}

function reads(d: Doc, sub: string, q: URLSearchParams): MockReply {
  if (!sub) return headIn(d, q.get('locale') || '')
  if (sub === 'children') {
    const parent = d.items.get(q.get('parent') || d.root)
    if (!parent) return GONE()
    return { status: 200, body: { doc: d.id, rev: d.rev, parent: parent.id, path: pathOf(d, parent), outline: wire(d, parent).outline, items: kids(d, parent.id).map((k) => wire(d, k)) } }
  }
  if (sub === 'subtree') {
    const from = q.get('item') || ''
    if (from && !d.items.has(from)) return GONE()
    const rows = subtree(d, from || d.root)
    return { status: 200, body: { doc: d.id, rev: d.rev, items: (from ? rows : rows.slice(1)).map((it) => wire(d, it)) } }
  }
  if (sub === 'grid') return grid(d, q)
  return fail(404, 'not_found', 'no such route')
}

/**
 * One hub call: the method, the path after /v1/workspace/doctree (with its
 * query) and the JSON body. Same status codes and bodies as the hub.
 */
export function mockDocTree(method: string, path: string, body: Body = {}): MockReply {
  seed()
  /* test hook: the calls the page made, when a test keeps a list of them */
  ;(globalThis as unknown as { __wsDocTreeCalls?: string[] }).__wsDocTreeCalls?.push(`${method} ${path}`)
  const r = route(method, path, body)
  if (method !== 'GET' && r.status < 300) save()
  return r
}

function route(method: string, path: string, body: Body): MockReply {
  const url = new URL(path || '/', 'http://mock.invalid')
  const [docId, sub = '', id = '', verb = ''] = url.pathname.split('/').filter(Boolean)
  if (method !== 'GET' && promptReadOnly(docId)) {
    return fail(403, 'prompt_docs_admin_only', "the prompt documents (folder /prompts/sys) are written by this workspace's admins only; you can read them")
  }
  if (!docId && method === 'GET') return { status: 200, body: { docs: listed().map(head) } }
  if (docId === 'nodes' && method === 'GET') return nodes(url.searchParams.get('parent') || '')
  if (docId === 'nodes' && method === 'POST' && sub && id === 'move') return moveNode(sub, body)
  if (docId === 'folders' && method === 'POST' && !sub) return makeFolder(body)
  if (docId === 'folders' && method === 'PATCH' && sub) return renameFolder(sub, body)
  if (docId === 'folders' && method === 'DELETE' && sub) return removeFolder(sub, url.searchParams.get('recursive') === '1')
  if (docId === 'search' && method === 'GET') {
    const q = (url.searchParams.get('q') || '').trim().toLowerCase()
    if (!q) return fail(400, 'bad_query', 'q is 1..200 characters')
    const only = url.searchParams.get('doc') || ''
    const hits: { doc: string, item: string, title: string, rank: number }[] = []
    for (const d of sources()) {
      if (only && d.id !== only) continue
      for (const it of d.items.values()) {
        if (it.parent && (it.title.toLowerCase().includes(q) || it.body.toLowerCase().includes(q))) hits.push({ doc: d.id, item: it.id, title: it.title, rank: it.title.toLowerCase().includes(q) ? 1 : 0.5 })
      }
    }
    hits.sort((a, b) => b.rank - a.rank)
    return { status: 200, body: { hits: hits.slice(0, 100) } }
  }
  if (!docId && method === 'POST') {
    const title = str(body.title).trim() || UNTITLED
    const description = str(body.description).trim()
    if (title.length > 500 || description.length > 1000) return fail(400, 'bad_request', 'title is at most 500 characters, description at most 1000')
    const parent = str(body.parent)
    const bad = folderRefused(parent)
    if (bad) return bad
    const d = create(title, description)
    docIn.set(d.id, parent)
    return { status: 200, body: { id: d.id, root: d.root, rev: 1 } }
  }
  const d = docs.get(docId || '')
  if (!d) return GONE()
  if (sub === 'tags') return docTags(d, method, decodeURIComponent(id), body)
  if (sub === 'translations' && method === 'POST') return translate(d, str(body.lang))
  if (sub === 'translations' && method === 'PATCH') {
    const x = inLang(d.id, id)
    if (!x?.tr) return GONE()
    x.tr.state = str(body.state)
    return { status: 200, body: x.tr }
  }
  if (method === 'GET') return reads(d, sub, url.searchParams)
  if (!sub && method === 'PATCH') return rename(d, body)
  if (sub === 'lock' && method === 'PUT') return lockDoc(d, body)
  if (!sub && method === 'DELETE') return removeDoc(d, Number(url.searchParams.get('rev') || 0))
  if (sub === 'items' && method === 'POST' && !id) return add(d, body)
  if (sub === 'items' && method === 'POST' && verb === 'move') return move(d, id, body)
  if (sub === 'items' && method === 'DELETE' && id) return remove(d, id, Number(url.searchParams.get('rev') || 0))
  if (sub === 'items' && method === 'PATCH' && id) return edit(d, id, body)
  return fail(404, 'not_found', 'no such route')
}

/** The mock tenant's search-v1 `docs` group (spec 100 section 14, SPL-3337):
    each section whose heading and body hold every free word of q (case-
    insensitive), the root's heading being the document's title; operators
    are left to the hub. The hub's row shape, last edited first. */
/** the tag routes' mock twin (spec 196 section 9, hub/wsdoc_tags.go): the slug rule, at most 10, sorted */
function docTags(d: Doc, method: string, slug: string, body: Body): MockReply {
  const tags = d.tags ?? []
  const answer = (key: string, s: string) => ({ status: 200, body: { doc: d.id, tags: [...(d.tags ?? [])], [key]: s, set_by: 'HUM-1', set_at: new Date().toISOString() } })
  if (method === 'GET') return { status: 200, body: { doc: d.id, tags: [...tags] } }
  const s = normalizeTopicTag(method === 'POST' ? str(body.tag) : slug)
  if (!s) return fail(400, 'bad_tag', "a tag is 1..40 letters, digits, '-', '_' or '.'")
  if (method === 'POST') {
    if (!tags.includes(s) && tags.length >= 10) return fail(400, 'too_many_tags', 'a document has at most 10 tags')
    d.tags = [...new Set([...tags, s])].sort()
    return answer('added', s)
  }
  if (method === 'DELETE') {
    d.tags = tags.filter((x) => x !== s)
    return answer('removed', s)
  }
  return fail(405, 'method_not_allowed', 'GET, POST or DELETE')
}

/** the tag: terms of q, each as its slug ('' for one the rule refuses: it matches nothing) */
function tagTerms(q: string): string[] {
  return (String(q || '').match(/(?:^|\s)tag:(\S+)/gi) || []).map((m) => normalizeTopicTag(m.trim().slice(4)))
}

/** a hit's language, and whether its source has a translation this reader may find (search-v1 section 4.10); only sources are searched here */
const hitLangs = (d: Doc) => ({ lang: sourceLang(), has_translation: translationsSeen(d.id).some((x) => x.on) })

export function mockSearchDocs(q: string): Record<string, unknown>[] {
  seed()
  const words = String(q || '').toLowerCase().split(/\s+/).filter((w) => w && !w.includes(':'))
  const tags = tagTerms(q)
  if (tags.length) return mockTaggedDocs(tags, words)
  if (!words.length) return []
  const mark = (t: string) => words.flatMap((w) => {
    const i = t.toLowerCase().indexOf(w)
    return i < 0 ? [] : [[i, i + w.length]]
  })
  const out: Record<string, unknown>[] = []
  for (const d of sources()) {
    for (const it of d.items.values()) {
      const top = !it.parent
      const title = top ? d.title : it.title
      if (!words.every((w) => `${title} ${it.body}`.toLowerCase().includes(w))) continue
      out.push({ doc_id: d.id, item_id: it.id, top, doc_title: { text: d.title, highlights: mark(d.title) },
        title: { text: title, highlights: mark(title) }, snippet: { text: it.body, highlights: mark(it.body) }, updated_at: d.updated, ...hitLangs(d) })
    }
  }
  return out
}

/** tag: on docs, as the hub's docLeaf: one hit per document carrying every tag (its root), the free words on its title */
function mockTaggedDocs(tags: string[], words: string[]): Record<string, unknown>[] {
  const out: Record<string, unknown>[] = []
  for (const d of sources()) {
    if (!tags.every((s) => s && (d.tags ?? []).includes(s))) continue
    if (!words.every((w) => d.title.toLowerCase().includes(w))) continue
    const top = d.items.get(d.root)
    out.push({ doc_id: d.id, item_id: d.root, top: true, doc_title: { text: d.title, highlights: [] },
      title: { text: d.title, highlights: [] }, snippet: { text: top?.body ?? '', highlights: [] }, updated_at: d.updated, ...hitLangs(d) })
  }
  return out
}

/** test hook (mock only): another writer commits a structural op, so the
    page's doc rev goes stale and its next structural op answers 412 */
export function mockDocTreeBumpRev(doc: string): number {
  const d = docs.get(doc)
  if (!d) return 0
  const rev = bump(d)
  save()
  return rev
}
