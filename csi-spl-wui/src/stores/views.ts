import { defineStore } from 'pinia'
import { computed, ref } from 'vue'
import type { Ref } from 'vue'
import { useSpoolApi } from '~/composables/useSpoolApi'
import { useLive } from '~/composables/useLive'
import { withSessionRetry } from '~/utils/live-follow.mjs'
import { VIEWS_CAP, builtinFirst, storedViews } from '~/utils/saved-views'
import type { SavedView, SavedViewFields } from '~/types/spool'

type Refusal = { status?: number }

/**
 * The one reader and the one writer of the list. Writes run one after another,
 * so each rollback puts back exactly what its own optimistic change replaced.
 * An answer read while a write ran may predate it: it is dropped and the list
 * read again, so a slow GET never takes a just saved view off the screen.
 */
function listSync(list: Ref<SavedView[]>, loaded: Ref<boolean>, read: () => Promise<SavedView[]>) {
  let writes = 0 // queued or running
  let rev = 0 // moves on with every write
  let stale = false
  let reading: Promise<void> | null = null
  let last: Promise<unknown> = Promise.resolve()

  async function drain() {
    while (stale && !writes) {
      stale = false
      const at = rev
      const rows = await read()
      if (at !== rev || writes) {
        stale = true
        continue
      }
      list.value = rows
      loaded.value = true
    }
  }
  function load(): Promise<void> {
    stale = true
    reading ??= drain().finally(() => { reading = null })
    return reading
  }
  function reload() {
    void load().catch(() => {}) // offline: the held list stays; the next frame, reconnect or open reads again
  }

  async function run<T>(change: () => void, send: () => Promise<T>, settle: (out: T) => void): Promise<T> {
    const before = list.value
    rev++
    change()
    try {
      const out = await send()
      settle(out)
      return out
    } catch (e) {
      list.value = before
      stale = true // the refusal may say the list here is old (another tab wrote)
      throw e
    } finally {
      writes--
      if (!writes && (stale || !loaded.value)) reload()
    }
  }
  function write<T>(change: () => void, send: () => Promise<T>, settle: (out: T) => void): Promise<T> {
    writes++
    const mine = last.then(() => run(change, send, settle))
    last = mine.catch(() => {}) // the caller gets the refusal; the next write only waits for the end
    return mine
  }
  return { load, reload, write }
}

/**
 * Spec 209 4.8 (row W2, SPL-8767; owner HUM-10, t1 3d9033fa: "one shuld be
 * able to save any search as a view"): the person's saved searches in their
 * own order, over /v1/views. Every write shows at once and is taken back when
 * the hub refuses it; the refusal is thrown to the caller. A `views_changed`
 * frame (this person's other tab or phone) and a reconnect read the list again.
 * The hub's built-in view (4.9, `builtin`) stays first and is never written: no
 * PATCH, no DELETE, and no order names it.
 * Nothing is read until the Views section or a Save as view opens.
 */
export const useViewsStore = defineStore('views', () => {
  const api = useSpoolApi()
  const list = ref<SavedView[]>([])
  const loaded = ref(false)
  const sync = listSync(list, loaded, async () => builtinFirst(await withSessionRetry(api, () => api.views('list'))))
  const stored = computed(() => storedViews(list.value))
  const full = computed(() => stored.value.length >= VIEWS_CAP)

  const swap = (id: string, next: SavedView) => { list.value = list.value.map((v) => (v.view_id === id ? next : v)) }
  const isBuiltin = (id: string) => list.value.some((v) => v.builtin && v.view_id === id)
  const builtinRefusal = () => Promise.reject(Object.assign(new Error('built_in_view'), { status: 409, token: 'built_in_view' }))
  let temps = 0

  /** A new view, at the end; `pending` until the hub gave its id. */
  function save(f: SavedViewFields): Promise<SavedView> {
    const id = 'pending-' + ++temps
    return sync.write(
      () => { list.value = [...list.value, { sort: 'newest', types: null, ...f, view_id: id, pending: true }] },
      () => api.views('save', f),
      (v) => swap(id, v),
    )
  }
  function edit(id: string, f: Partial<SavedViewFields>): Promise<SavedView> {
    if (isBuiltin(id)) return builtinRefusal()
    return sync.write(
      () => { list.value = list.value.map((v) => (v.view_id === id ? { ...v, ...f } : v)) },
      () => api.views('edit', id, f),
      (v) => swap(id, v),
    )
  }
  const rename = (id: string, name: string) => edit(id, { name })
  function remove(id: string): Promise<unknown> {
    if (isBuiltin(id)) return builtinRefusal()
    return sync.write(
      () => { list.value = list.value.filter((v) => v.view_id !== id) },
      () => api.views('remove', id).catch((e: Refusal) => { if (e?.status !== 404) throw e }), // gone already: what was asked
      () => {},
    )
  }
  /** `ids`: every stored view, once, in the new order; the built-in one is left out. */
  function reorder(ids: readonly string[]): Promise<SavedView[]> {
    const order = ids.filter((id) => !isBuiltin(id))
    return sync.write(
      () => {
        const by = new Map(list.value.map((v) => [v.view_id, v]))
        list.value = [...list.value.filter((v) => v.builtin), ...order.map((id) => by.get(id)).filter((v): v is SavedView => Boolean(v))]
      },
      () => api.views('order', order),
      (rows) => { list.value = builtinFirst(rows) },
    )
  }

  if (import.meta.client) {
    const live = useLive()
    live.onViews(sync.reload)
    live.onReconnected(sync.reload)
  }

  return { list, stored, loaded, full, load: sync.load, save, rename, edit, remove, reorder }
})
