/* The page side of the Graphviz worker (SPL-7596): one worker per page,
   started by the first diagram drawn, shared by every DotDiagram on it. Each
   request carries an id; a worker that fails to load or start answers every
   waiting request with its error, and the next request starts a new one. */
export type Reply = { id: number, ok: true, svg: string } | { id: number, ok: false, errors: { level?: string, message: string }[] }

/* one worker per page, made on the first diagram; each request has its id */
let worker: Worker | null = null
let nextId = 0
const waiting = new Map<number, (r: Reply) => void>()

function failAll(message: string) {
  for (const [id, done] of waiting) done({ id, ok: false, errors: [{ level: 'error', message }] })
  waiting.clear()
  worker?.terminate()
  worker = null
}

/** the worker's answer for one dot text */
export function layout(src: string): Promise<Reply> {
  if (!worker) {
    worker = new Worker(new URL('./graphviz-worker.ts', import.meta.url), { type: 'module' })
    worker.onmessage = (e: MessageEvent<Reply>) => {
      const done = waiting.get(e.data.id)
      waiting.delete(e.data.id)
      done?.(e.data)
    }
    /* the script did not load or the engine could not start */
    worker.onerror = (e) => { e.preventDefault(); failAll(e.message || 'graphviz worker failed') }
  }
  const id = ++nextId
  return new Promise((resolve) => {
    waiting.set(id, resolve)
    worker!.postMessage({ id, src })
  })
}
