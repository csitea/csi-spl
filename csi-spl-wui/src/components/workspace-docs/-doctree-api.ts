/* The doctree hub client (spec 113 T004 routes, /v1/workspace/doctree): one
   call per op, the doc rev the page read as every structural op's
   precondition. The mock tenant answers from -doctree-mock.ts, loaded on its
   first call. The `-` prefix keeps Nuxt from registering this file as a
   component. */
import { ref, type Ref } from 'vue'
import { useSpoolApi } from '~/composables/useSpoolApi'
import type { PointMenuItem } from '~/components/UiPointMenu.vue'
import { docFetchTimeoutMs } from '~/utils/fetch-timeouts.mjs'
import { readDataUrl } from '~/utils/file-preview'
import { docMediaQuery, type DocMediaKind } from './-doc-media'

export { DOC_MEDIA_DENY, DOC_MEDIA_MAX, DOC_MEDIA_TYPES, docMediaCheck, docMediaExecutable, type DocMediaKind } from './-doc-media'

/* restricted_to_human (spec 125 B8): the one human who reads it, '' = the workspace's; only that human ever reads it non-empty */
export type DocHead = { id: string, title: string, description?: string, rev: number, items: number, root: string, topic_id: string, updated_at: string, read_only?: boolean, restricted_to_human?: string }
  & DocHeadLang
/** its language side (spec 202 section 4.2): the source's id, the language served, fallback = the asked one has no text for this reader; an older hub sends none */
type DocHeadLang = { source_doc_id?: string, lang?: string, fallback?: boolean, translations?: DocTranslation[] }
/** a translation this reader may see; on = the workspace has its language turned on */
export type DocTranslation = { lang: string, state: string, made_by: string, confirmed: boolean, stale: boolean, on: boolean }
export type DocItem = { id: string, parent: string, ord: number, outline: string, depth: number, title: string, body: string, attrs: Record<string, unknown>, rev: number }
export type DocChildren = { doc: string, rev: number, parent: string, path: number[], outline: string, items: DocItem[] }
export type DocGrid = { doc: string, rev: number, total: number, items: DocItem[], facets?: Record<string, string[]> }
/** the grid's narrowing (SPL-7509): cols = contains per column (f.<col>), picks = equal values (level, a.<key>), facets = the keys whose present values to list */
export type GridFilters = { cols?: Record<string, string>, picks?: Record<string, string>, facets?: string[] }
/** one row of the Qto tree (spec 120): a folder, or a document (doc = its id; id '' = a document an older hub made without a node) */
/* restricted (SPL-9823): the document is locked to the reader; an older hub sends none (= not locked) */
export type DocNode = { id: string, kind: 'folder' | 'doc', name: string, title: string, description: string, doc: string, child_count: number, restricted?: boolean }
export type DocHit = { doc: string, item: string, title: string, rank: number }
export type DocWhere = 'sibling' | 'parent' | 'child'
export type DocMoveKind = 'indent' | 'outdent' | 'up' | 'down'
/** attrs is the item's JSON object as a string: its code block (src) and image (img_http_path, img_name) */
export type DocField = 'title' | 'body' | 'attrs'

/** the hub's own image route: an uploaded image's img_http_path starts with it */
export const HUB_IMAGE_PREFIX = '/v1/workspace/doctree/'

/** the image types the hub stores (no svg) and its size cap */
export const DOC_IMAGE_TYPES = ['image/png', 'image/jpeg', 'image/gif', 'image/webp']
export const DOC_IMAGE_MAX = 5 << 20

/** a media upload's answer (spec 190 C2): http_path is the token's path */
export type DocMediaUp = { name: string, bytes: number, kind: DocMediaKind, http_path: string }

/** a media file's signed URL (spec 190 C5): it works for anyone holding it until expires_at (RFC 3339 UTC), so it is
    only ever an element's src, never written into a doc, an export or a log */
export type DocMediaUrl = { url: string, expires_at: string }

/** A refused call: 412 stale (reload), 404 gone, 422 refused, 413 too large. */
export class DocTreeError extends Error {
  constructor(readonly status: number, readonly code: string, message: string, readonly body: Record<string, unknown> = {}) {
    super(message)
  }
}

type Mock = typeof import('./-doctree-mock')
let mockMod: Promise<Mock> | null = null

type SpoolApi = ReturnType<typeof useSpoolApi>

/** the image half of the client: an image's src for an <img>, and the upload */
function docImages(api: SpoolApi, mock: () => Promise<Mock>) {
  /* an image's src: an https URL as is; a hub path (the upload's
     img_http_path) read with the session's credentials into a data: URL,
     since an <img> cannot send the Authorization header and every deployed
     CSP is img-src 'self' data: (a blob: object URL is blocked there).
     Cached per path. */
  const images = new Map<string, Promise<string>>()
  function imageSrc(path: string): Promise<string> {
    if (!path.startsWith(HUB_IMAGE_PREFIX)) return Promise.resolve(path.startsWith('https://') ? path : '')
    let p = images.get(path)
    if (!p) {
      p = api.mock
        ? mock().then((m) => m.mockDocTreeImageUrl(path))
        : fetch(`${api.base}${path}`, {
          headers: api.token ? { authorization: `Bearer ${api.token}` } : {},
          credentials: api.credentials,
          signal: AbortSignal.timeout(docFetchTimeoutMs('GET')),
        }).then(async (r) => (r.ok ? readDataUrl(await r.blob()) : ''))
      p = p.catch(() => '')
      images.set(path, p)
    }
    return p
  }

  /** POST the image's bytes as they are; the answer's img_http_path is the item's attrs value */
  async function uploadImage(doc: string, file: Blob): Promise<{ name: string, img_http_path: string }> {
    if (api.mock) {
      const r = (await mock()).mockDocTreeImage(doc, file)
      if (r.status !== 200) throw new DocTreeError(r.status, 'bad_image', 'refused image')
      return r.body as { name: string, img_http_path: string }
    }
    const headers: Record<string, string> = { 'content-type': file.type }
    if (api.token) headers.authorization = `Bearer ${api.token}`
    const r = await fetch(`${api.base}/v1/workspace/doctree/${encodeURIComponent(doc)}/images`, {
      method: 'POST', headers, credentials: api.credentials, body: file,
      signal: AbortSignal.timeout(docFetchTimeoutMs('POST')),
    })
    const out = await r.json().catch(() => ({})) as { error?: string, message?: string, name?: string, img_http_path?: string }
    if (!r.ok) throw new DocTreeError(r.status, out.error || 'error', out.message || `doctree ${r.status}`)
    return { name: out.name || '', img_http_path: out.img_http_path || '' }
  }
  /** POST a checked file's bytes to the media route (spec 190 C2) as `type`; a kind 'file' sends its name */
  async function uploadMedia(doc: string, file: File, kind: DocMediaKind, type: string): Promise<DocMediaUp> {
    if (api.mock) {
      const r = (await mock()).mockDocTreeMedia(doc, file, type)
      if (r.status !== 200 && r.status !== 201) throw new DocTreeError(r.status, String((r.body as { error?: string }).error || 'error'), 'refused file')
      return r.body as DocMediaUp
    }
    const headers: Record<string, string> = { 'content-type': type }
    if (api.token) headers.authorization = `Bearer ${api.token}`
    const r = await fetch(`${api.base}/v1/workspace/doctree/${encodeURIComponent(doc)}/media${docMediaQuery(kind, file.name)}`, {
      method: 'POST', headers, credentials: api.credentials, body: file,
      signal: AbortSignal.timeout(docFetchTimeoutMs('POST')),
    })
    const out = await r.json().catch(() => ({})) as Partial<DocMediaUp> & { error?: string, message?: string }
    if (!r.ok) throw new DocTreeError(r.status, out.error || 'error', out.message || `doctree ${r.status}`)
    return { name: out.name || '', bytes: out.bytes || 0, kind: out.kind || kind, http_path: out.http_path || '' }
  }
  return { imageSrc, uploadImage, uploadMedia }
}

/** the media read (spec 190 C5, row W2): ask the hub for a signed URL of one of the doc's files. The hub runs the
    doc read check on every call; a 404 is "not yours or no such file". A Dir store (lde, tests) signs a hub path,
    which is read from the hub's host. */
function docMediaUrls(api: SpoolApi, mock: () => Promise<Mock>) {
  async function mediaUrl(doc: string, name: string): Promise<DocMediaUrl> {
    let status: number
    let out: Partial<DocMediaUrl> & { error?: string, message?: string }
    if (api.mock) {
      const r = await (await mock()).mockDocTreeMediaUrl(doc, name)
      status = r.status
      out = r.body as typeof out
    } else {
      const headers: Record<string, string> = api.token ? { authorization: `Bearer ${api.token}` } : {}
      const r = await fetch(`${api.base}/v1/workspace/doctree/${encodeURIComponent(doc)}/media/${encodeURIComponent(name)}/url`, {
        method: 'POST', headers, credentials: api.credentials, cache: 'no-store',
        signal: AbortSignal.timeout(docFetchTimeoutMs('POST')),
      })
      status = r.status
      out = await r.json().catch(() => ({}))
    }
    if (status !== 200 || !out.url) throw new DocTreeError(status, out.error || 'error', out.message || `doctree ${status}`)
    return { url: out.url.startsWith('/') && !api.mock ? `${api.base}${out.url}` : out.url, expires_at: out.expires_at || '' }
  }
  return { mediaUrl }
}

type DocCall = <T>(method: string, path: string, body?: Record<string, unknown>) => Promise<T>

/** one hub call, or the mock tenant's answer: the body as off the wire, a non-2xx thrown as DocTreeError */
function docCall(api: SpoolApi, mock: () => Promise<Mock>): DocCall {
  return async function call<T>(method: string, path: string, body?: Record<string, unknown>): Promise<T> {
    let status: number
    let out: unknown
    if (api.mock) {
      const r = (await mock()).mockDocTree(method, path, body)
      status = r.status
      out = JSON.parse(JSON.stringify(r.body)) /* a copy, as off the wire */
    } else {
      const headers: Record<string, string> = {}
      if (api.token) headers.authorization = `Bearer ${api.token}`
      if (body) headers['content-type'] = 'application/json'
      const r = await fetch(`${api.base}/v1/workspace/doctree${path}`, {
        method, headers, credentials: api.credentials, cache: 'no-cache',
        body: body ? JSON.stringify(body) : undefined,
        signal: AbortSignal.timeout(docFetchTimeoutMs(method)),
      })
      status = r.status
      out = await r.json().catch(() => ({}))
    }
    if (status < 200 || status > 299) {
      const e = (out || {}) as { error?: string, message?: string }
      throw new DocTreeError(status, e.error || 'error', e.message || `doctree ${status}`, e as Record<string, unknown>)
    }
    return out as T
  }
}

/** the tree half of the client (spec 120 section 7): the Qto tree's levels, a new document in a folder, the + New folder, a folder's rename and delete */
function docFolders(call: DocCall) {
  const enc = encodeURIComponent
  return {
    /** description is the meta description (rdb 0164), '' = none; folder is the folder node it lands in ('' = the top) */
    create: (title: string, description = '', folder = '') => call<{ id: string, root: string, rev: number }>('POST', '', folder ? { title, description, parent: folder } : { title, description }),
    /** one folder of the Qto tree ('' = the top): its folders, then its documents, each in the folder's order */
    nodes: (parent = '') => call<{ parent: string, nodes: DocNode[] }>('GET', `/nodes${parent ? '?parent=' + enc(parent) : ''}`),
    /** a folder as the last child of parent ('' = the top); 409 name_taken when a sibling has the name */
    createFolder: (parent: string, name: string) => call<{ id: string, name: string, parent: string }>('POST', '/folders', parent ? { parent, name } : { name }),
    /** a folder (with its subtree) or a document node under parent ('' = the top): last, or before / after
        a child of parent, a re-order in its own folder too (SPL-1873); 409 move_into_own_subtree / name_taken / not_a_sibling */
    moveNode: (node: string, parent: string, place: { before?: string, after?: string } = {}) =>
      call<{ id: string, parent: string }>('POST', `/nodes/${enc(node)}/move`, { parent, ...place }),
    /** rename a folder; 409 name_taken when a sibling has the name */
    renameFolder: (folder: string, name: string) => call<{ id: string, name: string }>('PATCH', `/folders/${enc(folder)}`, { name }),
    /** delete a folder; one that holds anything answers 409 folder_not_empty {folders, documents} unless recursive */
    removeFolder: (folder: string, recursive: boolean) => call<{ id: string, deleted: boolean, folders: number, documents: number }>('DELETE', `/folders/${enc(folder)}${recursive ? '?recursive=1' : ''}`),
  }
}

/** the head of the document to read in lang, the /<lang>/ prefix ('' = none): the translation served (its id is the one
    to read) or, with fallback, the source; a language the workspace has not turned on reads the source too.
    plain = the language of an address with no prefix: a source written in another one is read in it once translated */
const docHead = (call: DocCall) => async (doc: string, lang = '', plain = ''): Promise<DocHead> => {
  const path = `/${encodeURIComponent(doc)}`
  if (!lang) {
    const h = await call<DocHead>('GET', path)
    const other = plain && h.source_doc_id === doc && h.lang !== plain && h.translations?.some((x) => x.on && x.lang === plain)
    return other ? docHead(call)(doc, plain) : h
  }
  try {
    return await call<DocHead>('GET', `${path}?locale=${encodeURIComponent(lang)}`)
  } catch (e) {
    if (!(e instanceof DocTreeError) || e.code !== 'locale_not_on') throw e
    return { ...await call<DocHead>('GET', path), fallback: true }
  }
}

export function useDocTree() {
  const api = useSpoolApi()
  const mock = () => (mockMod ??= import('./-doctree-mock').catch((e) => {
    mockMod = null /* a chunk that failed to load (a deploy in between) is asked again next time */
    throw e
  }))
  const call = docCall(api, mock)

  const { imageSrc, uploadImage, uploadMedia } = docImages(api, mock)
  const { mediaUrl } = docMediaUrls(api, mock)

  const enc = encodeURIComponent
  return {
    imageSrc,
    uploadImage,
    uploadMedia,
    mediaUrl,
    /** rename the document under the doc rev read; '' gives the default title */
    rename: (doc: string, rev: number, title: string) => call<{ rev: number, title: string }>('PATCH', `/${enc(doc)}`, { title, rev }),
    /** lock the document to the reader (true) or lift the lock (false), under the doc rev read (SPL-9823) */
    lock: (doc: string, rev: number, restricted: boolean) => call<{ doc: string, rev: number, restricted_to_human: string }>('PUT', `/${enc(doc)}/lock`, { restricted, rev }),
    /** delete the whole document under the doc rev read: its items and rev log go with it */
    removeDoc: (doc: string, rev: number) => call<{ rev: number, doc: string, deleted: boolean }>('DELETE', `/${enc(doc)}?rev=${rev}`),
    list: () => call<{ docs: DocHead[] }>('GET', '').then((r) => r.docs),
    ...docFolders(call),
    head: docHead(call),
    /** the lazy unit: one node's children ('' = the top level) */
    children: (doc: string, parent = '') => call<DocChildren>('GET', `/${enc(doc)}/children${parent ? '?parent=' + enc(parent) : ''}`),
    /** the item and everything under it, in document order; no item = the whole document (the doc view, print) */
    subtree: (doc: string, item = '') => call<{ rev: number, items: DocItem[] }>('GET', `/${enc(doc)}/subtree${item ? '?item=' + enc(item) : ''}`),
    /** f: the column filters, value pickers and facets (GridFilters); a blank filter or pick is left out */
    grid: (doc: string, q: string, sort: string, desc: boolean, f: GridFilters = {}) => {
      const p = new URLSearchParams()
      if (q.trim()) p.set('q', q.trim())
      for (const [c, v] of Object.entries(f.cols ?? {})) if (v.trim()) p.set('f.' + c, v.trim())
      for (const [k, v] of Object.entries(f.picks ?? {})) if (v.trim()) p.set(k === 'level' ? k : 'a.' + k, v.trim())
      if (f.facets?.length) p.set('facets', f.facets.join(','))
      if (sort !== 'outline') p.set('sort', sort)
      if (desc) p.set('desc', '1')
      const qs = p.toString()
      return call<DocGrid>('GET', `/${enc(doc)}/grid${qs ? '?' + qs : ''}`)
    },
    add: (doc: string, rev: number, anchor: string, where: DocWhere, title: string) =>
      call<{ rev: number, item: string }>('POST', `/${enc(doc)}/items`, { rev, anchor, where, ord: 0, title, body: '' }),
    /** ord is the final position under parent, 0 = last */
    move: (doc: string, rev: number, item: string, parent: string, ord: number) =>
      call<{ rev: number }>('POST', `/${enc(doc)}/items/${enc(item)}/move`, { rev, parent, ord }),
    remove: (doc: string, rev: number, item: string) =>
      call<{ rev: number }>('DELETE', `/${enc(doc)}/items/${enc(item)}?rev=${rev}`),
    edit: (doc: string, item: string, field: DocField, value: string, rev: number) =>
      call<{ item_rev: number }>('PATCH', `/${enc(doc)}/items/${enc(item)}`, { field, value, rev }),
    /** the document's workspace tags (spec 196 section 9), sorted */
    tags: (doc: string) => call<{ tags: string[] }>('GET', `/${enc(doc)}/tags`).then((r) => r.tags),
    /** add one tag (typed freely: the hub makes it a slug); answers the tags after it */
    addTag: (doc: string, tag: string) => call<{ tags: string[], added: string }>('POST', `/${enc(doc)}/tags`, { tag }),
    removeTag: (doc: string, slug: string) => call<{ tags: string[], removed: string }>('DELETE', `/${enc(doc)}/tags/${enc(slug)}`),
    /** Qto's search on Enter: the items of every document (doc '' ) or one, best first */
    search: (q: string, doc = '') => call<{ hits: DocHit[] }>('GET', `/search?q=${enc(q.trim())}${doc ? '&doc=' + enc(doc) : ''}`).then((r) => r.hits),
    /** test hook (mock only): another writer's raw call, behind the page's back */
    async callForTest(method: string, path: string, body?: Record<string, unknown>): Promise<unknown> {
      return api.mock ? call(method, path, body) : null
    },
    /** test hook (mock only): another writer moves the doc rev on */
    async bumpForTest(doc: string): Promise<number> {
      return api.mock ? (await mock()).mockDocTreeBumpRev(doc) : 0
    },
  }
}

export type DocTreeClient = ReturnType<typeof useDocTree>

/** the Qto explorer's current folder node ('' = the top): its + New folder and the page's + New document create there */
export function useQtoFolder() {
  return useState<string>('qto-folder', () => '')
}

/**
 * indent / outdent / up / down as one move: prev is the item's previous
 * sibling, parent its parent item (undefined at the top level), count the
 * number of its siblings including itself (0 = unknown). null = not possible.
 */
export function moveTarget(kind: DocMoveKind, it: DocItem, prev: DocItem | undefined, parent: DocItem | undefined, count: number): { parent: string, ord: number } | null {
  switch (kind) {
    case 'indent': return prev ? { parent: prev.id, ord: 0 } : null
    case 'outdent': return parent ? { parent: parent.parent, ord: parent.ord + 1 } : null
    case 'up': return it.ord > 1 ? { parent: it.parent, ord: it.ord - 1 } : null
    case 'down': return count === 0 || it.ord < count ? { parent: it.parent, ord: it.ord + 1 } : null
  }
}

/**
 * One open document: the client, the doc rev both views send as the
 * structural precondition, and the outcome of the last op. A 412 sets stale
 * (the page shows its reload prompt); 404 / 422 / 413 / anything else set
 * error to the i18n key that says it.
 */
export type DocSession = {
  client: DocTreeClient
  /** the document read and edited: the translation, when one is shown */
  doc: string
  /** the source document (= doc when no translation is shown): links, tags, pictures and files are its own */
  source: string
  rev: Ref<number>
  stale: Ref<boolean>
  error: Ref<string>
  run: <T>(fn: () => Promise<T>) => Promise<T | null>
}

export function createDocSession(client: DocTreeClient, doc: string): DocSession {
  const rev = ref(0)
  const stale = ref(false)
  const error = ref('')
  async function run<T>(fn: () => Promise<T>): Promise<T | null> {
    error.value = ''
    try {
      return await fn()
    } catch (e) {
      const status = e instanceof DocTreeError ? e.status : 0
      if (status === 412) stale.value = true
      else error.value = status === 404 ? 'ws_doctree.err_gone' : status === 422 ? 'ws_doctree.err_refused' : status === 413 ? 'ws_doctree.err_too_large' : 'ws_doctree.err_failed'
      return null
    }
  }
  return { client, doc, source: doc, rev, stale, error, run }
}

export type DocMenuId = 'add_sibling' | 'add_child' | 'add_parent' | DocMoveKind | 'print' | 'delete'

/** The item menu both views open (a row's ... button or right-click). */
export function docMenuItems(can: Record<DocMoveKind, boolean>): PointMenuItem[] {
  const off = (k: DocMoveKind) => (can[k] ? {} : { disabled: true, hintKey: 'ws_doctree.menu.cannot_' + k })
  return [
    { id: 'add_sibling', icon: 'plus', labelKey: 'ws_doctree.menu.add_sibling' },
    { id: 'add_child', icon: 'subtask-add', labelKey: 'ws_doctree.menu.add_child' },
    { id: 'add_parent', icon: 'parent', labelKey: 'ws_doctree.menu.add_parent' },
    { id: 'indent', icon: 'chevron-right', labelKey: 'ws_doctree.menu.indent', ...off('indent') },
    { id: 'outdent', icon: 'chevron-left', labelKey: 'ws_doctree.menu.outdent', ...off('outdent') },
    { id: 'up', icon: 'chevron-up', labelKey: 'ws_doctree.menu.up', ...off('up') },
    { id: 'down', icon: 'chevron-down', labelKey: 'ws_doctree.menu.down', ...off('down') },
    { id: 'print', icon: 'file-text', labelKey: 'ws_doctree.menu.print' },
    { id: 'delete', icon: 'delete', labelKey: 'ws_doctree.menu.delete', danger: true },
  ]
}

/** Where an item sits: its previous sibling, its parent item (none at the
    top level) and how many siblings it has, itself included. */
export type DocShape = { prev?: DocItem, parent?: DocItem, count: number }

/**
 * A menu op other than print and delete, through the session: an add
 * (titled untitled) or a move. Returns the new item's id and the item to
 * expand so the result stays in view, or null when it did not commit.
 */
export async function runDocOp(s: DocSession, op: Exclude<DocMenuId, 'print' | 'delete'>, it: DocItem, shape: DocShape, untitled: string): Promise<{ item?: string, expand?: string } | null> {
  if (op === 'add_sibling' || op === 'add_child' || op === 'add_parent') {
    const where = op.slice(4) as DocWhere
    const r = await s.run(() => s.client.add(s.doc, s.rev.value, it.id, where, untitled))
    if (!r) return null
    s.rev.value = r.rev
    return { item: r.item, expand: where === 'child' ? it.id : where === 'parent' ? r.item : undefined }
  }
  const to = moveTarget(op, it, shape.prev, shape.parent, shape.count)
  if (!to) return null
  const r = await s.run(() => s.client.move(s.doc, s.rev.value, it.id, to.parent, to.ord))
  if (!r) return null
  s.rev.value = r.rev
  return { expand: op === 'indent' ? to.parent : undefined }
}

/**
 * The starter outline of a new document (the owner, t1 519a4ee9: a document
 * never starts from nothing): headings 1, 1.1 and 1.1.1, every level the
 * view draws; the view shows a paragraph placeholder under levels 2 and 3
 * only (owner msg 9debc0df). Titles and texts are empty, so the view shows
 * them as placeholders the user types over. Best effort: a
 * refused add leaves the document as far as it got.
 */
export async function seedStarterDoc(client: DocTreeClient, doc: string, rev: number): Promise<void> {
  let r = rev
  const add = async (anchor: string, where: DocWhere) => {
    const out = await client.add(doc, r, anchor, where, '')
    r = out.rev
    return out.item
  }
  try {
    const h1 = await add('', 'child')
    const h11 = await add(h1, 'child')
    await add(h11, 'child')
  } catch { /* the document opens with what was added */ }
}

/** delete branch: the item and everything under it. */
export async function removeDocItem(s: DocSession, it: DocItem): Promise<boolean> {
  const r = await s.run(() => s.client.remove(s.doc, s.rev.value, it.id))
  if (r) s.rev.value = r.rev
  return Boolean(r)
}

/**
 * set (a string, or false) or drop ('') attrs keys of an item, the others
 * kept, as one attrs edit under the item's rev; the item is updated in place.
 */
export async function editDocAttrs(s: DocSession, it: DocItem, set: Record<string, string | false>): Promise<boolean> {
  const next: Record<string, unknown> = { ...(it.attrs || {}) }
  for (const [k, v] of Object.entries(set)) {
    if (v === '') delete next[k]
    else next[k] = v
  }
  const value = JSON.stringify(next)
  if (value === JSON.stringify(it.attrs || {})) return true
  const r = await s.run(() => s.client.edit(s.doc, it.id, 'attrs', value, it.rev))
  if (!r) return false
  it.attrs = next
  it.rev = r.item_rev
  return true
}

/** the heading's Numbered switch (spec 137 T019 gap): off stores
    attrs.numbered = false, on drops the key (absent = numbered, T012a) */
export function setDocNumbered(s: DocSession, it: DocItem, on: boolean): Promise<boolean> {
  return editDocAttrs(s, it, { numbered: on ? '' : false })
}

/** a text edit under the item's own rev; the item is updated in place. */
export async function editDocItem(s: DocSession, it: DocItem, field: 'title' | 'body', value: string): Promise<boolean> {
  if (it[field] === value) return true
  const r = await s.run(() => s.client.edit(s.doc, it.id, field, value, it.rev))
  if (!r) return false
  it[field] = value
  it.rev = r.item_rev
  return true
}
