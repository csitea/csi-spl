/* The page side of the Graphviz worker (SPL-7596): one worker per page,
   started by the first diagram drawn, shared by every DotDiagram on it. Each
   request carries an id; a worker that fails to load or start answers every
   waiting request with its error, and the next request starts a new one.

   A huge or slow graph never holds the page's diagrams (R7 W3): a source
   over MAX_DOT_CHARS fails at once without a layout, and a layout that runs
   past its time is failed, its worker terminated (with every request still
   waiting on it) and the next diagram starts a fresh one. */
import { MAX_DOT_CHARS } from '~/utils/dot-diagram'

export { MAX_DOT_CHARS }

export type Reply = { id: number, ok: true, svg: string } | { id: number, ok: false, errors: { level?: string, message: string }[] }

/** How long one layout may run (ms) before its worker is terminated. */
export const LAYOUT_TIMEOUT_MS = 15000

/** what layout() needs of a Worker */
export type WorkerLike = {
  onmessage: ((e: MessageEvent<Reply>) => void) | null
  onerror: ((e: ErrorEvent) => void) | null
  postMessage(m: { id: number, src: string }): void
  terminate(): void
}

/** A layout function over workers from `make` (the unit tests pass a stand-in). */
export function createLayout(make: () => WorkerLike, opts: { timeoutMs?: number } = {}) {
  const timeoutMs = opts.timeoutMs ?? LAYOUT_TIMEOUT_MS
  let worker: WorkerLike | null = null
  let nextId = 0
  const waiting = new Map<number, (r: Reply) => void>()

  const failed = (id: number, message: string): Reply => ({ id, ok: false, errors: [{ level: 'error', message }] })

  function failAll(message: string) {
    for (const [id, done] of waiting) done(failed(id, message))
    waiting.clear()
    worker?.terminate()
    worker = null
  }

  return function layout(src: string): Promise<Reply> {
    const id = ++nextId
    if (src.length > MAX_DOT_CHARS) {
      return Promise.resolve(failed(id, `graph too large: ${src.length} characters, at most ${MAX_DOT_CHARS}`))
    }
    if (!worker) {
      worker = make()
      worker.onmessage = (e) => {
        const done = waiting.get(e.data.id)
        waiting.delete(e.data.id)
        done?.(e.data)
      }
      /* the script did not load or the engine could not start */
      worker.onerror = (e) => { e.preventDefault(); failAll(e.message || 'graphviz worker failed') }
    }
    const w = worker
    return new Promise((resolve) => {
      const timer = setTimeout(() => {
        if (waiting.has(id) && worker === w) failAll(`graph layout took longer than ${timeoutMs / 1000} s`)
      }, timeoutMs)
      waiting.set(id, (r) => { clearTimeout(timer); resolve(r) })
      w.postMessage({ id, src })
    })
  }
}

/** the worker's answer for one dot text */
export const layout = createLayout(
  () => new Worker(new URL('./graphviz-worker.ts', import.meta.url), { type: 'module' }) as unknown as WorkerLike,
)
